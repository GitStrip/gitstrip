#if canImport(AppKit)
import AppKit
import ImageIO
import CoreText
import Foundation

/// Renders an evidence record as a paginated A4 PDF.
///
/// All text is real text, laid out with CoreText, so it can be selected, searched and copied.
/// Code is printed as numbered plain text; web and email addresses are defanged so nothing
/// in the report can be clicked. Decorations (coloured bands, rules, striped rows) are attached to
/// the text as attributes and drawn behind it page by page, so they follow the text across page breaks.
public enum PDFReport {
    static let page = CGRect(x: 0, y: 0, width: 595, height: 842)   // A4 in points
    static let margin: CGFloat = 46
    static let coverHeight: CGFloat = 182
    static let maxLinesPerFinding = 4000
    static let maxListing = 5000

    // MARK: Palette

    enum Palette {
        static let ink = NSColor(srgbRed: 0.10, green: 0.13, blue: 0.18, alpha: 1)
        static let navy = NSColor(srgbRed: 0.09, green: 0.20, blue: 0.36, alpha: 1)
        static let accent = NSColor(srgbRed: 0.05, green: 0.46, blue: 0.43, alpha: 1)
        static let accentLight = NSColor(srgbRed: 0.55, green: 0.88, blue: 0.84, alpha: 1)
        static let slate = NSColor(srgbRed: 0.33, green: 0.38, blue: 0.45, alpha: 1)
        static let muted = NSColor(srgbRed: 0.50, green: 0.54, blue: 0.60, alpha: 1)
        static let rule = NSColor(srgbRed: 0.84, green: 0.86, blue: 0.89, alpha: 1)
        static let stripe = NSColor(srgbRed: 0.955, green: 0.963, blue: 0.975, alpha: 1)
        static let codeFill = NSColor(srgbRed: 0.965, green: 0.97, blue: 0.98, alpha: 1)
        static let noteFill = NSColor(srgbRed: 0.93, green: 0.96, blue: 0.99, alpha: 1)
        static let clean = NSColor(srgbRed: 0.03, green: 0.46, blue: 0.28, alpha: 1)

        static func risk(_ r: RiskLevel?) -> NSColor {
            switch r {
            case .critical: return NSColor(srgbRed: 0.71, green: 0.14, blue: 0.09, alpha: 1)
            case .high: return NSColor(srgbRed: 0.77, green: 0.20, blue: 0.04, alpha: 1)
            case .caution: return NSColor(srgbRed: 0.71, green: 0.43, blue: 0.03, alpha: 1)
            case .info: return NSColor(srgbRed: 0.09, green: 0.36, blue: 0.83, alpha: 1)
            case nil: return clean
            }
        }
        static func tint(_ c: NSColor, _ amount: CGFloat = 0.10) -> NSColor {
            c.blended(withFraction: 1 - amount, of: .white) ?? c
        }
    }

    // MARK: Decorations carried as text attributes

    static let decorationKey = NSAttributedString.Key("GitStripDecoration")

    /// Consecutive lines carrying the same Decoration object are treated as one block.
    final class Decoration: NSObject {
        enum Kind { case fill, fillWithBar, ruleBelow, hairlineBelow }
        let kind: Kind
        let colour: NSColor
        let bar: NSColor?
        init(_ kind: Kind, _ colour: NSColor, bar: NSColor? = nil) { self.kind = kind; self.colour = colour; self.bar = bar }
    }

    /// Page-break hints gathered while the text is built.
    struct Layout {
        /// Text positions that must start a new page.
        var breaks: [Int] = []
        /// Positions (headings) that must not sit in the bottom `distance` points of a page.
        var keepWithNext: [Int: CGFloat] = [:]
        /// Ranges that should not be split across pages, unless taller than a page.
        var groups: [NSRange] = []
    }

    // MARK: - Rendering

    /// `screenshots` loads a screenshot's PNG bytes (EvidenceStore.screenshotLoader, which decrypts them).
    /// `region` is used for the "Where to report" section when the record does not name a country.
    public static func render(_ record: EvidenceRecord, screenshots: ((IncidentDetails.Screenshot) -> Data?)? = nil,
                              region: String? = nil) -> Data {
        let data = NSMutableData()
        var box = page
        let info: [CFString: Any] = [
            kCGPDFContextTitle: loc("GitStrip evidence report — \(record.source.name)"),
            kCGPDFContextCreator: "GitStrip \(record.toolVersion) — \(GitStripInfo.homepage)",
            kCGPDFContextSubject: loc("Suspicious archive analysis"),
        ]
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, info as CFDictionary) else { return Data() }

        // Lay the text out; if the last page would hold only a few stray lines of the archive listing,
        // tighten the listing slightly and lay it out again, so the report does not end on an almost empty page.
        var (body, layout) = build(record, region: region, compactListing: false)
        var (framesetter, ranges) = paginate(body, layout)
        if ranges.count > 1, !record.archiveEntries.isEmpty, let last = ranges.last,
           usedHeight(framesetter, last) < textRect(1).height * 0.2 {
            let (tighterBody, tighterLayout) = build(record, region: region, compactListing: true)
            let (tighterSetter, tighterRanges) = paginate(tighterBody, tighterLayout)
            if tighterRanges.count < ranges.count {
                (body, layout, framesetter, ranges) = (tighterBody, tighterLayout, tighterSetter, tighterRanges)
            }
        }
        let shots = screenshotImages(record, screenshots)
        let total = ranges.count + shots.count
        let generated = shortDate(Date())

        for (index, range) in ranges.enumerated() {
            ctx.beginPDFPage(nil)
            ctx.textMatrix = .identity
            if index == 0 { drawCover(record, in: ctx) } else { drawHeader(record, in: ctx) }
            drawFooter(page: index + 1, of: total, generated: generated, version: record.toolVersion, in: ctx)
            let rect = textRect(index)
            let frame = CTFramesetterCreateFrame(framesetter, range, CGPath(rect: rect, transform: nil), nil)
            drawDecorations(frame, in: rect, ctx: ctx)
            CTFrameDraw(frame, ctx)
            ctx.endPDFPage()
        }

        // Screenshots, one per page, scaled to fit.
        for (offset, item) in shots.enumerated() {
            let (index, shot, image) = item
            ctx.beginPDFPage(nil)
            ctx.textMatrix = .identity
            drawHeader(record, in: ctx)
            drawFooter(page: ranges.count + offset + 1, of: total, generated: generated, version: record.toolVersion, in: ctx)
            let heading = NSMutableAttributedString()
            let deco = Decoration(.ruleBelow, Palette.accent)
            heading.append(NSAttributedString(string: loc("Screenshot \(index + 1) of \(record.incident.screenshots.count)") + "\n",
                                              attributes: Style.heading.attributes.merging([decorationKey: deco]) { $1 }))
            heading.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 6)]))
            if !shot.caption.isEmpty { heading.append(NSAttributedString(string: shot.caption + "\n", attributes: Style.body.attributes)) }
            heading.append(NSAttributedString(string: loc("Added \(format(shot.addedAt)) · \(shot.pixelWidth) × \(shot.pixelHeight) px") + "\nSHA-256 \(shot.sha256)\n",
                                              attributes: Style.small.attributes))
            let headRect = CGRect(x: margin, y: page.height - margin - 120, width: page.width - margin * 2, height: 98)
            let headFrame = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(heading), CFRange(), CGPath(rect: headRect, transform: nil), nil)
            drawDecorations(headFrame, in: headRect, ctx: ctx)
            CTFrameDraw(headFrame, ctx)

            let area = CGRect(x: margin, y: margin + 26, width: page.width - margin * 2, height: headRect.minY - margin - 36)
            let scale = min(area.width / CGFloat(image.width), area.height / CGFloat(image.height), 1)
            let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            let rect = CGRect(x: area.minX + (area.width - size.width) / 2, y: area.maxY - size.height, width: size.width, height: size.height)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 4, color: NSColor(white: 0, alpha: 0.18).cgColor)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(rect)
            ctx.restoreGState()
            ctx.draw(image, in: rect)
            ctx.setStrokeColor(Palette.rule.cgColor)
            ctx.stroke(rect, width: 0.75)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    private static func textRect(_ pageIndex: Int) -> CGRect {
        let top = pageIndex == 0 ? page.height - coverHeight - 22 : page.height - margin - 22
        let bottom = margin + 20
        return CGRect(x: margin, y: bottom, width: page.width - margin * 2, height: top - bottom)
    }


    /// Decides where each page starts, so footers can say "page x of y".
    private static func paginate(_ body: NSAttributedString, _ layout: Layout) -> (CTFramesetter, [CFRange]) {
        let framesetter = CTFramesetterCreateWithAttributedString(body as CFAttributedString)
        var ranges: [CFRange] = []
        var start = 0
        while start < body.length {
            let rect = textRect(ranges.count)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: start, length: 0), CGPath(rect: rect, transform: nil), nil)
            let visible = CTFrameGetVisibleStringRange(frame)
            if visible.length == 0 { break }
            var end = start + visible.length
            func cut(_ position: Int) { if position > start && position < end { end = position } }

            // Sections that always open a page.
            if let b = layout.breaks.first(where: { $0 > start && $0 < end }) { cut(b) }
            // Blocks that should not be split: move the whole block over, if it fits on one page.
            if end < body.length, let g = layout.groups.first(where: { $0.location > start && $0.location < end && NSMaxRange($0) > end }) {
                let size = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRange(location: g.location, length: g.length), nil,
                                                                        CGSize(width: rect.width, height: .greatestFiniteMagnitude), nil)
                if size.height < textRect(1).height { cut(g.location) }
            }
            // Headings too close to the bottom of the page go to the next one.
            if end < body.length, let lines = CTFrameGetLines(frame) as? [CTLine] {
                var origins = [CGPoint](repeating: .zero, count: lines.count)
                CTFrameGetLineOrigins(frame, CFRange(), &origins)
                for (i, line) in lines.enumerated() {
                    let location = CTLineGetStringRange(line).location
                    if location >= end { break }
                    if let distance = layout.keepWithNext[location], origins[i].y < distance { cut(location); break }
                }
            }
            ranges.append(CFRange(location: start, length: end - start))
            start = end
        }
        return (framesetter, ranges)
    }

    /// Height the text of `range` takes up on a page.
    private static func usedHeight(_ framesetter: CTFramesetter, _ range: CFRange) -> CGFloat {
        CTFramesetterSuggestFrameSizeWithConstraints(framesetter, range, nil,
                                                     CGSize(width: textRect(1).width, height: .greatestFiniteMagnitude), nil).height
    }

    private static func screenshotImages(_ r: EvidenceRecord, _ load: ((IncidentDetails.Screenshot) -> Data?)?) -> [(Int, IncidentDetails.Screenshot, CGImage)] {
        guard let load else { return [] }
        return r.incident.screenshots.enumerated().compactMap { index, shot in
            guard let data = load(shot), let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            return (index, shot, image)
        }
    }

    // MARK: Page furniture

    private static func verdict(_ r: EvidenceRecord) -> (String, NSColor) {
        if r.flaggedMalicious { return (loc("MALICIOUS"), Palette.risk(.critical)) }
        guard let risk = r.overallRisk else { return (loc("NOTHING FOUND"), Palette.clean) }
        return (risk.label.uppercased(), Palette.risk(risk))
    }

    private static func drawCover(_ r: EvidenceRecord, in ctx: CGContext) {
        let band = CGRect(x: 0, y: page.height - coverHeight, width: page.width, height: coverHeight)
        ctx.setFillColor(Palette.navy.cgColor)
        ctx.fill(band)
        let (label, colour) = verdict(r)
        ctx.setFillColor(colour.cgColor)
        ctx.fill(CGRect(x: 0, y: band.minY, width: page.width, height: 5))

        let white = NSColor.white
        let soft = NSColor(white: 1, alpha: 0.74)
        let width = page.width - margin * 2
        let top = page.height

        // Brand block: what GitStrip is, and where to get it.
        drawText("GitStrip", font: .systemFont(ofSize: 15, weight: .heavy), colour: white, at: CGPoint(x: margin, y: top - 38), in: ctx)
        drawText(loc("EVIDENCE REPORT"), font: .systemFont(ofSize: 8.5, weight: .semibold), colour: Palette.accentLight, kern: 1.6,
                 at: CGPoint(x: margin + 74, y: top - 37), in: ctx)
        drawText(GitStripInfo.tagline, font: .systemFont(ofSize: 8.5), colour: soft,
                 at: CGPoint(x: margin, y: top - 56), maxWidth: width, in: ctx)
        drawText(loc("Get GitStrip: \(GitStripInfo.homepage)"), font: .systemFont(ofSize: 8.5, weight: .semibold), colour: Palette.accentLight,
                 at: CGPoint(x: margin, y: top - 69), maxWidth: width, in: ctx)

        // Verdict pill, top right.
        let pillLine = line(label, font: .systemFont(ofSize: 10, weight: .bold), colour: white, kern: 1.2)
        let pillWidth = CGFloat(CTLineGetTypographicBounds(pillLine, nil, nil, nil)) + 24
        let pill = CGRect(x: page.width - margin - pillWidth, y: top - 46, width: pillWidth, height: 22)
        ctx.setFillColor(colour.cgColor)
        ctx.addPath(CGPath(roundedRect: pill, cornerWidth: 11, cornerHeight: 11, transform: nil))
        ctx.fillPath()
        ctx.textPosition = CGPoint(x: pill.minX + 12, y: pill.minY + 7)
        CTLineDraw(pillLine, ctx)

        ctx.setFillColor(NSColor(white: 1, alpha: 0.18).cgColor)
        ctx.fill(CGRect(x: margin, y: top - 82, width: width, height: 0.75))

        // The item.
        drawText(r.source.name, font: .systemFont(ofSize: 22, weight: .bold), colour: white,
                 at: CGPoint(x: margin, y: top - 114), maxWidth: width, in: ctx)
        drawText(r.source.isArchive ? loc("Analysis of a suspicious archive for git hooks and other code that runs by itself")
                                     : loc("Analysis of a suspicious folder for git hooks and other code that runs by itself"),
                 font: .systemFont(ofSize: 10.5), colour: soft, at: CGPoint(x: margin, y: top - 134), maxWidth: width, in: ctx)
        let facts = loc("Analysed \(shortDate(r.createdAt))   ·   \(r.findings.count) finding(s)   ·   Record \(r.id)")
        drawText(facts, font: .systemFont(ofSize: 8.5), colour: soft, at: CGPoint(x: margin, y: top - 160), maxWidth: width, in: ctx)
    }

    private static func drawHeader(_ r: EvidenceRecord, in ctx: CGContext) {
        let y = page.height - margin + 4
        drawText(loc("GitStrip evidence report"), font: .systemFont(ofSize: 8, weight: .semibold), colour: Palette.navy, at: CGPoint(x: margin, y: y), in: ctx)
        let (label, colour) = verdict(r)
        let font = NSFont.systemFont(ofSize: 8)
        let right = line(r.source.name + "  ·  " + label, font: font, colour: Palette.muted)
        let width = CGFloat(CTLineGetTypographicBounds(right, nil, nil, nil))
        let maxWidth = page.width - margin * 2 - 140
        let shown = width > maxWidth ? (CTLineCreateTruncatedLine(right, Double(maxWidth), .middle, line("…", font: font, colour: Palette.muted)) ?? right) : right
        ctx.textPosition = CGPoint(x: page.width - margin - min(width, maxWidth), y: y)
        CTLineDraw(shown, ctx)
        ctx.setFillColor(colour.cgColor)
        ctx.fill(CGRect(x: margin, y: y - 8, width: 36, height: 1.5))
        ctx.setFillColor(Palette.rule.cgColor)
        ctx.fill(CGRect(x: margin + 36, y: y - 7.75, width: page.width - margin * 2 - 36, height: 0.75))
    }

    private static func drawFooter(page number: Int, of total: Int, generated: String, version: String, in ctx: CGContext) {
        let y = margin - 8
        ctx.setFillColor(Palette.rule.cgColor)
        ctx.fill(CGRect(x: margin, y: y + 12, width: page.width - margin * 2, height: 0.75))
        drawText(loc("Generated \(generated) by GitStrip \(version) · Get it: \(GitStripInfo.homepage)"),
                 font: .systemFont(ofSize: 7), colour: Palette.muted, at: CGPoint(x: margin, y: y), maxWidth: page.width - margin * 2 - 70, in: ctx)
        drawText(loc("Contains personal details given by the person reporting — share only with those handling the case."),
                 font: .systemFont(ofSize: 7), colour: Palette.muted, at: CGPoint(x: margin, y: y - 9), maxWidth: page.width - margin * 2 - 70, in: ctx)
        let pageLine = line(loc("Page \(number) of \(total)"), font: .systemFont(ofSize: 7.5, weight: .semibold), colour: Palette.slate)
        let width = CGFloat(CTLineGetTypographicBounds(pageLine, nil, nil, nil))
        ctx.textPosition = CGPoint(x: page.width - margin - width, y: y)
        CTLineDraw(pageLine, ctx)
    }

    /// Draws the bands, bars and rules attached to the text in this frame, behind the text.
    private static func drawDecorations(_ frame: CTFrame, in rect: CGRect, ctx: CGContext) {
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { return }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(), &origins)

        var blocks: [(Decoration, CGRect)] = []
        for (i, ln) in lines.enumerated() {
            let runs = CTLineGetGlyphRuns(ln) as? [CTRun] ?? []
            guard let first = runs.first,
                  let deco = (CTRunGetAttributes(first) as NSDictionary)[decorationKey] as? Decoration else { continue }
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            CTLineGetTypographicBounds(ln, &ascent, &descent, &leading)
            let y = rect.minY + origins[i].y
            let lineRect = CGRect(x: rect.minX, y: y - descent, width: rect.width, height: ascent + descent)
            if let last = blocks.last, last.0 === deco {
                blocks[blocks.count - 1].1 = last.1.union(lineRect)
            } else {
                blocks.append((deco, lineRect))
            }
        }
        for (deco, r) in blocks {
            switch deco.kind {
            case .fill, .fillWithBar:
                let box = r.insetBy(dx: 0, dy: -3)
                ctx.setFillColor(deco.colour.cgColor)
                ctx.addPath(CGPath(roundedRect: box, cornerWidth: 3, cornerHeight: 3, transform: nil))
                ctx.fillPath()
                if let bar = deco.bar {
                    ctx.setFillColor(bar.cgColor)
                    ctx.fill(CGRect(x: box.minX, y: box.minY, width: 3, height: box.height))
                }
            case .ruleBelow:
                ctx.setFillColor(deco.colour.cgColor)
                ctx.fill(CGRect(x: r.minX, y: r.minY - 5, width: 30, height: 2))
                ctx.setFillColor(Palette.rule.cgColor)
                ctx.fill(CGRect(x: r.minX + 30, y: r.minY - 4.5, width: r.width - 30, height: 0.75))
            case .hairlineBelow:
                ctx.setFillColor(deco.colour.cgColor)
                ctx.fill(CGRect(x: r.minX, y: r.minY - 4, width: r.width, height: 0.5))
            }
        }
    }

    // MARK: - Content

    private static func build(_ r: EvidenceRecord, region regionID: String?, compactListing: Bool) -> (NSAttributedString, Layout) {
        let out = NSMutableAttributedString()
        var layout = Layout()
        var sectionNumber = 0
        /// Where the latest heading began: the next block is kept on the same page as it.
        var headingStart: Int?
        /// Keeps everything `body` adds on one page where possible (with the heading before it, if any).
        func keep(_ body: () -> Void) {
            let start = headingStart ?? out.length
            headingStart = nil
            body()
            if out.length > start { layout.groups.append(NSRange(location: start, length: out.length - start)) }
        }

        func add(_ text: String, _ style: Style, _ deco: Decoration? = nil, colour: NSColor? = nil) {
            var attrs = style.attributes
            if let deco { attrs[decorationKey] = deco }
            if let colour { attrs[.foregroundColor] = colour }
            out.append(NSAttributedString(string: text + "\n", attributes: attrs))
        }
        func spacer(_ height: CGFloat = 6) {
            let p = NSMutableParagraphStyle()
            p.minimumLineHeight = height; p.maximumLineHeight = height
            out.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 2), .paragraphStyle: p]))
        }
        func heading(_ title: String, newPage: Bool = false) {
            if newPage && out.length > 0 { layout.breaks.append(out.length) }
            layout.keepWithNext[out.length] = 70
            headingStart = out.length
            sectionNumber += 1
            let deco = Decoration(.ruleBelow, Palette.accent)
            let s = NSMutableAttributedString(string: "\(sectionNumber)   ", attributes: Style.heading.attributes.merging([.foregroundColor: Palette.accent, decorationKey: deco]) { $1 })
            s.append(NSAttributedString(string: title + "\n", attributes: Style.heading.attributes.merging([decorationKey: deco]) { $1 }))
            out.append(s)
            spacer(10)
        }
        func subheading(_ title: String) {
            layout.keepWithNext[out.length] = 60
            if headingStart == nil { headingStart = out.length }
            add(title, .subheading)
        }
        /// A table of label/value rows with alternate rows shaded.
        func table(_ rows: [(String, String)], mono: Bool = false, valueColours: [String: NSColor] = [:]) {
            let start = headingStart ?? out.length
            headingStart = nil
            defer { layout.groups.append(NSRange(location: start, length: out.length - start)) }
            for (n, row) in rows.enumerated() {
                let deco = Decoration(.fill, n % 2 == 0 ? Palette.stripe : .white)
                let s = NSMutableAttributedString(string: row.0 + "\t", attributes: Style.label.attributes.merging([decorationKey: deco]) { $1 })
                var valueAttrs = (mono ? Style.tableMono : Style.tableValue).attributes
                valueAttrs[decorationKey] = deco
                if let c = valueColours[row.0] { valueAttrs[.foregroundColor] = c; valueAttrs[.font] = NSFont.systemFont(ofSize: 9.5, weight: .bold) }
                s.append(NSAttributedString(string: row.1.replacingOccurrences(of: "\n", with: "\u{2028}") + "\n", attributes: valueAttrs))
                out.append(s)
            }
            spacer(12)
        }
        func note(_ text: String, colour: NSColor = Palette.noteFill, bar: NSColor = Palette.navy) {
            keep { add(text, .note, Decoration(.fillWithBar, colour, bar: bar)) }
            spacer(12)
        }

        // Opening statement.
        add(loc("This report was produced by GitStrip \(r.toolVersion), which reads files without running them. Code is reproduced as plain text, with invisible characters shown as ⟦U+XXXX⟧ markers. Web and email addresses are written in defanged form (hxxps://example[.]com) so they cannot be clicked."), .intro)
        spacer(12)

        if r.flaggedMalicious {
            let red = Palette.risk(.critical)
            add(loc("GitStrip treated this file as malicious: it contains code or tricks that would run on the recipient's computer without their knowledge."),
                .banner, Decoration(.fillWithBar, Palette.tint(red, 0.12), bar: red), colour: red.blended(withFraction: 0.25, of: .black))
            spacer(14)
        }

        heading(loc("Summary"))
        let counts = Dictionary(grouping: r.findings, by: \.risk)
        let breakdown = RiskLevel.allCases.reversed().map { loc("\(counts[$0]?.count ?? 0) \($0.label.lowercased())") }.joined(separator: ", ")
        let overallRating = loc("Overall rating")
        var summary: [(String, String)] = [
            (loc("Item checked"), r.source.name),
            (loc("Location"), r.source.path),
        ]
        if let link = r.fetchedFrom {
            summary.append((loc("Downloaded by GitStrip from"), IndicatorExtractor.defang(link)))
            summary.append((loc("Branch, tag or commit"), r.fetchedRef ?? loc("The repository's default branch")))
        }
        summary += [
            (loc("Type"), r.source.isArchive ? loc("Archive") : loc("Folder")),
            (loc("Size"), loc("\(ByteCountFormatter.string(fromByteCount: r.source.byteSize, countStyle: .file)) (\(r.source.byteSize) bytes)")),
            (loc("Last modified"), r.source.modified.map(format) ?? loc("Unknown")),
            (loc("Analysed"), format(r.createdAt)),
            (loc("Record kept until"), r.expiresAt.map(format) ?? loc("Kept until the person reporting deletes it")),
            (loc("Files scanned"), "\(r.scannedFileCount)"),
            (loc("Git repositories"), r.repositories.isEmpty ? loc("None") : r.repositories.joined(separator: "\n")),
            (loc("Nested archives"), "\(r.nestedArchives.count)"),
            (loc("Findings"), loc("\(r.findings.count) in total: \(breakdown)")),
            (overallRating, r.overallRisk?.label ?? loc("Nothing found")),
        ]
        table(summary, valueColours: [overallRating: Palette.risk(r.overallRisk)])

        if let d = r.source.digests {
            heading(loc("File hashes"))
            table([("MD5", d.md5), ("SHA-1", d.sha1), ("SHA-256", d.sha256)], mono: true)
        }

        if !r.nestedArchives.isEmpty {
            heading(loc("Nested archives"))
            table(r.nestedArchives.enumerated().map { k, n in (loc("Archive \(k + 1)"), loc("\(n.chain) (\(n.entryCount) entries)") + (n.digests.map { "\nSHA-256 \($0.sha256)" } ?? "")) })
        }

        // The person's account: every question, with the answer given.
        heading(loc("Account from the person reporting"), newPage: true)
        let i = r.incident
        if i.isEmpty && r.notes.isEmpty {
            note(loc("The person reporting has not added any details in GitStrip's report form."))
        } else {
            note(loc("Answers given by the person who received the file, in their own words. GitStrip has not verified them."))
            for section in IncidentQuestions.sections(i, notes: r.notes) {
                subheading(section.title)
                for item in section.items {
                    let deco = Decoration(.hairlineBelow, Palette.rule)
                    keep {
                        add(item.question, .question, deco)
                        if let answer = item.answer { add(answer, .answer, deco) } else { add(loc("Not answered"), .unanswered, deco) }
                    }
                    spacer(9)
                }
                spacer(4)
            }
            if !i.screenshots.isEmpty {
                subheading(loc("Screenshots"))
                add(loc("\(i.screenshots.count) screenshot(s) supplied, each on its own page at the end of this report:"), .body)
                for (n, s) in i.screenshots.enumerated() {
                    let caption = s.caption.isEmpty ? loc("No caption") : s.caption
                    add(loc("\(n + 1). \(caption) — added \(shortDate(s.addedAt))"), .bullet)
                }
                spacer(8)
            }
        }

        let region = ReportingRegion.region(i.country ?? regionID)
        heading(loc("Where to report this"))
        add(loc("For someone living in: \(region.name)"), .intro)
        spacer(8)
        for c in region.contacts {
            let deco = Decoration(.fillWithBar, Palette.stripe, bar: Palette.accent)
            keep {
                add(c.name, .contactName, deco)
                add(c.what, .contactBody, deco)
                let reach = [c.displayURL, c.phone.map { loc("Phone \($0)") }].compactMap { $0 }.joined(separator: "   ·   ")
                if !reach.isEmpty { add(reach, .contactReach, deco) }
            }
            spacer(12)
        }
        subheading(loc("Wherever they live"))
        keep {
        for c in ReportingRegion.everywhere {
            let b = NSMutableAttributedString(string: "●  ", attributes: Style.bullet.attributes.merging([.foregroundColor: Palette.accent]) { $1 })
            b.append(NSAttributedString(string: c.name + ". ", attributes: Style.bullet.attributes.merging([.font: NSFont.systemFont(ofSize: 9.5, weight: .semibold)]) { $1 }))
            b.append(NSAttributedString(string: c.what + "\n", attributes: Style.bullet.attributes))
            out.append(b)
        }
        spacer(4)
        add(loc("Emergency: \(region.emergency). Contact details checked \(ReportingRegion.checked); services change, so check the official website."), .small)
        }
        spacer(12)

        let takedown = Takedown.relevant(for: r)
        if !takedown.isEmpty {
            heading(loc("Getting it taken down"))
            add(loc("Reports to the platforms involved get the repository, account or advert removed before it reaches the next person. Addresses checked \(Takedown.checked)."), .intro)
            spacer(8)
            for d in takedown {
                let deco = Decoration(.fillWithBar, Palette.stripe, bar: Palette.navy)
                keep {
                    add(d.name, .contactName, deco)
                    add(d.what, .contactBody, deco)
                    add(d.url, .contactReach, deco)
                }
                spacer(10)
            }
        }

        if let check = r.macCheck {
            heading(loc("Check of the reporter's Mac"))
            add(loc("GitStrip looked for traces of the malware families known from fake-interview scams on \(format(check.ranAt)). It reads files, programs and connections only; it is not an antivirus and cannot prove a computer is clean."), .intro)
            spacer(8)
            let colour: NSColor = check.worst == .known ? Palette.risk(.critical) : check.worst == .review ? Palette.risk(.caution) : Palette.risk(.info)
            note(check.summary, colour: Palette.tint(colour, 0.12), bar: colour)
            for item in check.items {
                let deco = Decoration(.fillWithBar, Palette.stripe, bar: item.level == .known ? Palette.risk(.critical) : item.level == .review ? Palette.risk(.caution) : Palette.muted)
                keep {
                    add(item.level.label.uppercased(), .findingRisk, deco, colour: item.level == .known ? Palette.risk(.critical) : Palette.slate)
                    add(item.title, .contactName, deco)
                    add(item.detail, .contactBody, deco)
                    if let path = item.path { add(path, .contactReach, deco) }
                }
                spacer(8)
            }
            subheading(loc("What was checked"))
            keep { for c in check.checks { add("●  " + c, .bullet) } }
            spacer(12)
        }

        if let q = r.quarantine {
            heading(loc("Original file"))
            let status = loc("Status")
            switch q.status {
            case .held:
                table([(status, loc("In GitStrip's holding area")), (loc("Moved from"), q.originalPath), (loc("Moved on"), format(q.movedAt))],
                      valueColours: [status: Palette.risk(.caution)])
            case .restored:
                table([(status, loc("Moved back by the user")), (loc("Location"), q.originalPath), (loc("Moved to holding area"), format(q.movedAt)),
                       (loc("Moved back"), q.changedAt.map(format) ?? loc("Unknown"))], valueColours: [status: Palette.risk(.high)])
            case .deleted:
                table([(status, loc("Permanently deleted by the user")), (loc("Was at"), q.originalPath), (loc("Moved to holding area"), format(q.movedAt)),
                       (loc("Deleted"), q.changedAt.map(format) ?? loc("Unknown"))], valueColours: [status: Palette.clean])
            }
        }

        if !r.indicators.isEmpty {
            heading(loc("Indicators of compromise"))
            add(loc("Addresses found in the files, defanged. Investigators can use these to link this case to others."), .intro)
            spacer(6)
            // The last value says whether to defang: browser extension IDs are not addresses.
            let groups: [(String, [String], Bool)] = [
                (loc("Domains"), r.indicators.domains, true), (loc("URLs"), r.indicators.urls, true),
                (loc("IP addresses"), r.indicators.ipAddresses, true), (loc("Email addresses"), r.indicators.emailAddresses, true),
                (loc("Browser extension IDs"), r.indicators.browserExtensionIDs, false),
            ]
            for (title, values, defang) in groups where !values.isEmpty {
                subheading(loc("\(title) (\(values.count))"))
                let deco = Decoration(.fill, Palette.codeFill)
                keep { for v in values.prefix(500) { add(defang ? IndicatorExtractor.defang(v) : v, .codeBlock, deco) } }
                spacer(10)
            }
        }

        if let o = r.outcome {
            heading(loc("Action taken"))
            let verification = loc("Verification")
            table([
                (loc("Cleaned copy"), o.cleanedCopy),
                (loc("Completed"), format(o.completedAt)),
                (verification, o.verifiedClean ? loc("Passed: re-opened from scratch, nothing left to strip") : loc("Items remained after stripping")),
                (loc("Removed"), loc("\(o.removed.count) item(s)")),
                (loc("Kept by the user"), o.kept.isEmpty ? loc("Nothing") : o.kept.joined(separator: "\n")),
            ], valueColours: [verification: o.verifiedClean ? Palette.clean : Palette.risk(.critical)])
        }

        heading(loc("Findings"), newPage: true)
        if r.findings.isEmpty { add(loc("No hooks or code that runs by itself were found."), .body) }
        for (index, f) in r.findings.enumerated() {
            layout.keepWithNext[out.length] = 200
            let findingStart = headingStart ?? out.length
            headingStart = nil
            let colour = Palette.risk(f.risk)
            let head = Decoration(.fillWithBar, Palette.tint(colour, 0.10), bar: colour)
            let s = NSMutableAttributedString(string: f.risk.label.uppercased() + "    ",
                                              attributes: Style.findingRisk.attributes.merging([.foregroundColor: colour, decorationKey: head]) { $1 })
            s.append(NSAttributedString(string: "\(index + 1). \(f.location)\n", attributes: Style.findingTitle.attributes.merging([decorationKey: head]) { $1 }))
            out.append(s)
            add(f.loopholeTitle, .findingSub, head)
            spacer(9)
            var facts = [(loc("Type"), FindingKind(rawValue: f.kind)?.label ?? f.kind), (loc("Runs on"), f.trigger),
                         (loc("Size"), f.isExecutable ? loc("\(f.byteSize) bytes, executable") : loc("\(f.byteSize) bytes"))]
            if let t = f.symlinkTarget { facts.append((loc("Link to"), IndicatorExtractor.defang(t))) }
            if !f.sha256.isEmpty { facts.append(("SHA-256", f.sha256)) }
            table(facts)
            add(f.summary, .body)
            spacer(5)
            for ind in f.indicators {
                let lines = ind.lines.prefix(20).map(String.init).joined(separator: ", ")
                let b = NSMutableAttributedString(string: "●  ", attributes: Style.bullet.attributes.merging([.foregroundColor: Palette.risk(ind.severity)]) { $1 })
                b.append(NSAttributedString(string: (lines.isEmpty ? ind.title : loc("\(ind.title)  (line \(lines))")) + "\n", attributes: Style.bullet.attributes))
                out.append(b)
            }
            layout.groups.append(NSRange(location: findingStart, length: out.length - findingStart))
            spacer(8)
            layout.keepWithNext[out.length] = 80
            add(loc("Contents, as plain text"), .label)
            spacer(6)
            let code = Decoration(.fillWithBar, Palette.codeFill, bar: Palette.rule)
            let lines = f.content.components(separatedBy: "\n")
            let width = String(min(lines.count, maxLinesPerFinding)).count
            for (n, text) in lines.prefix(maxLinesPerFinding).enumerated() {
                let shown = text.count > 2000 ? String(text.prefix(2000)) + loc(" … [\(text.count - 2000) more characters]") : text
                let number = String(repeating: " ", count: max(0, width - String(n + 1).count)) + "\(n + 1)  "
                let ln = NSMutableAttributedString(string: number, attributes: Style.codeBlock.attributes.merging([.foregroundColor: Palette.muted, decorationKey: code]) { $1 })
                ln.append(NSAttributedString(string: shown + "\n", attributes: Style.codeBlock.attributes.merging([decorationKey: code]) { $1 }))
                out.append(ln)
            }
            if lines.count > maxLinesPerFinding || f.contentTruncated {
                add(loc("[Contents truncated in this report. The full text is in the evidence record.]"), .small)
            }
            spacer(20)
        }

        if !r.archiveEntries.isEmpty {
            heading(loc("Appendix: archive listing"), newPage: true)
            add(r.archiveEntriesTruncated ? loc("\(r.archiveEntries.count) entries (truncated), as listed by the archive itself.")
                                           : loc("\(r.archiveEntries.count) entries, as listed by the archive itself."), .intro)
            spacer(8)
            let deco = Decoration(.fill, Palette.codeFill)
            var listing = Style.codeBlock.attributes
            listing[decorationKey] = deco
            if compactListing {
                // Slightly smaller type and tighter lines, used only when that saves a nearly empty last page.
                listing[.font] = NSFont.monospacedSystemFont(ofSize: 7, weight: .regular)
                let p = (listing[.paragraphStyle] as! NSParagraphStyle).mutableCopy() as! NSMutableParagraphStyle
                p.maximumLineHeight = 8.6
                listing[.paragraphStyle] = p
            }
            for e in r.archiveEntries.prefix(maxListing) { out.append(NSAttributedString(string: e + "\n", attributes: listing)) }
            if r.archiveEntries.count > maxListing { add(loc("[\(r.archiveEntries.count - maxListing) more entries in the evidence record.]"), .small) }
        }
        layout.groups.sort { $0.location < $1.location }
        return (out, layout)
    }

    // MARK: - Styles

    private enum Style {
        case intro, banner, heading, subheading, body, note, small, label, tableValue, tableMono
        case question, answer, unanswered, bullet, contactName, contactBody, contactReach
        case findingRisk, findingTitle, findingSub, codeBlock

        var attributes: [NSAttributedString.Key: Any] {
            let p = NSMutableParagraphStyle()
            p.lineBreakMode = .byWordWrapping
            var font = NSFont.systemFont(ofSize: 9.5)
            var colour = Palette.ink
            let inset: CGFloat = 10
            let column: CGFloat = 128
            func boxed() { p.firstLineHeadIndent = inset; p.headIndent = inset; p.tailIndent = -inset }
            switch self {
            case .intro: font = .systemFont(ofSize: 9); colour = Palette.slate; p.lineSpacing = 1.5
            case .banner: font = .systemFont(ofSize: 10.5, weight: .bold); boxed(); p.lineSpacing = 2
            case .heading: font = .systemFont(ofSize: 14, weight: .bold); colour = Palette.navy; p.paragraphSpacingBefore = 8
            case .subheading: font = .systemFont(ofSize: 10.5, weight: .bold); colour = Palette.accent; p.paragraphSpacingBefore = 4; p.paragraphSpacing = 6
            case .body: p.lineSpacing = 1.5
            case .note: font = .systemFont(ofSize: 9); colour = Palette.slate; boxed(); p.lineSpacing = 1.5
            case .small: font = .systemFont(ofSize: 8); colour = Palette.muted
            case .label: font = .systemFont(ofSize: 8.5, weight: .semibold); colour = Palette.slate
                p.tabStops = [NSTextTab(textAlignment: .left, location: column)]; p.headIndent = column; p.firstLineHeadIndent = 6; p.tailIndent = -6; p.paragraphSpacing = 7
            case .tableValue: p.paragraphSpacing = 7; p.headIndent = column; p.tabStops = [NSTextTab(textAlignment: .left, location: column)]; p.tailIndent = -6
            case .tableMono: font = .monospacedSystemFont(ofSize: 8.5, weight: .regular); p.paragraphSpacing = 7; p.headIndent = column; p.lineBreakMode = .byCharWrapping
                p.tabStops = [NSTextTab(textAlignment: .left, location: column)]; p.tailIndent = -6
            case .question: font = .systemFont(ofSize: 8.5, weight: .semibold); colour = Palette.slate; p.paragraphSpacing = 2
            case .answer: font = .systemFont(ofSize: 10); p.firstLineHeadIndent = 12; p.headIndent = 12; p.lineSpacing = 1.5
            case .unanswered: font = NSFontManager.shared.convert(.systemFont(ofSize: 9.5), toHaveTrait: .italicFontMask); colour = Palette.muted
                p.firstLineHeadIndent = 12; p.headIndent = 12
            case .bullet: p.firstLineHeadIndent = 6; p.headIndent = 20; p.paragraphSpacing = 4; p.lineSpacing = 1
            case .contactName: font = .systemFont(ofSize: 10.5, weight: .bold); colour = Palette.navy; boxed(); p.paragraphSpacing = 1
            case .contactBody: font = .systemFont(ofSize: 9); boxed(); p.lineSpacing = 1
            case .contactReach: font = .systemFont(ofSize: 9, weight: .semibold); colour = Palette.accent; boxed(); p.paragraphSpacingBefore = 2
            case .findingRisk: font = .systemFont(ofSize: 8.5, weight: .heavy); boxed()
            case .findingTitle: font = .systemFont(ofSize: 10.5, weight: .bold); boxed(); p.headIndent = inset + 14; p.lineBreakMode = .byCharWrapping
            case .findingSub: font = .systemFont(ofSize: 8.5); colour = Palette.slate; boxed()
            case .codeBlock: font = .monospacedSystemFont(ofSize: 7.5, weight: .regular); boxed(); p.headIndent = inset + 22; p.lineBreakMode = .byCharWrapping
            }
            return [.font: font, .foregroundColor: colour, .paragraphStyle: p]
        }
    }

    // MARK: - Helpers

    private static func line(_ text: String, font: NSFont, colour: NSColor, kern: CGFloat = 0) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: colour, .kern: kern]))
    }

    private static func drawText(_ text: String, font: NSFont, colour: NSColor, kern: CGFloat = 0, at point: CGPoint,
                                 maxWidth: CGFloat? = nil, in ctx: CGContext) {
        var l = line(text, font: font, colour: colour, kern: kern)
        if let maxWidth, CGFloat(CTLineGetTypographicBounds(l, nil, nil, nil)) > maxWidth {
            l = CTLineCreateTruncatedLine(l, Double(maxWidth), .middle, line("…", font: font, colour: colour)) ?? l
        }
        ctx.textPosition = point
        CTLineDraw(l, ctx)
    }

    /// The language the report is written in: the app's language, or British English.
    private static var reportLanguage: String? {
        guard Localisation.isEnabled, let language = Bundle.main.preferredLocalizations.first,
              !language.hasPrefix("en"), language != "Base" else { return nil }
        return language
    }

    /// Dates in English keep their fixed British form; in another language they follow its conventions.
    private static func dateFormatter(english: String, template: String) -> DateFormatter {
        let f = DateFormatter()
        if let language = reportLanguage {
            f.locale = Locale(identifier: language)
            f.setLocalizedDateFormatFromTemplate(template)
        } else {
            f.locale = Locale(identifier: "en_GB")
            f.dateFormat = english
        }
        return f
    }

    static func shortDate(_ date: Date) -> String {
        dateFormatter(english: "d MMMM yyyy, HH:mm zzz", template: "dMMMMyyyyHHmmzzz").string(from: date)
    }

    static func format(_ date: Date) -> String {
        let f = dateFormatter(english: "d MMM yyyy HH:mm:ss zzz", template: "dMMMyyyyHHmmsszzz")
        let utc = ISO8601DateFormatter().string(from: date)
        return "\(f.string(from: date)) (\(utc))"
    }
}
#endif
