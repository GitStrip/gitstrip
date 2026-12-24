import AppKit
import CoreText
import GitStripCore
import SwiftUI

/// GitStrip's look: the website's colours and its heading typeface, on top of standard macOS controls.
enum Theme {
    // MARK: Colours (light / dark)

    /// Deep navy for headings and the brand.
    static let ink = dynamic(light: 0x0F2D4A, dark: 0xE6EEF7)
    /// Danger: malicious files, critical findings.
    static let signal = dynamic(light: 0xC8322A, dark: 0xF0574D)
    /// Things that run by themselves: hooks, tasks, scripts.
    static let hook = dynamic(light: 0xC75A12, dark: 0xF08A3C)
    /// Safe, clean, done.
    static let safe = dynamic(light: 0x0B7D68, dark: 0x3CC4A6)
    /// The content background behind cards.
    static let paper = dynamic(light: 0xF4F7FB, dark: 0x111A24)
    /// Cards on the paper.
    static let card = dynamic(light: 0xFFFFFF, dark: 0x18232F)
    /// Hairlines and card borders.
    static let rule = dynamic(light: 0xD9E2EC, dark: 0x2A3846)
    /// The code panel (always dark, like a terminal: code reads as code, never as a document).
    static let codeBackground = Color(hex: 0x0D1822)
    static let codeText = Color(hex: 0xD5E1EC)
    static let codeGutter = Color(hex: 0x5E7387)

    /// Sidebar tiles, grouped by meaning: checking (blue), held danger (orange, as for things that run),
    /// records (indigo), after an incident (red, then green for the check that clears it), reading (grey).
    /// White symbols sit on them, so they are the same in light and dark mode.
    static let tileCheck = Color(hex: 0x2066B0)
    static let tileHolding = Color(hex: 0xD9661A)
    static let tileEvidence = Color(hex: 0x5A5FC8)
    static let tileIncident = Color(hex: 0xD23F35)
    static let tileMacCheck = Color(hex: 0x14907A)
    static let tileLearn = Color(hex: 0x6B7B8C)

    // MARK: Appearance

    /// GitStrip's own light or dark setting; `system` follows the Mac.
    enum Appearance: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }
        static let key = "appearance"

        static var current: Appearance {
            get { UserDefaults.standard.string(forKey: key).flatMap(Appearance.init(rawValue:)) ?? .system }
            set { UserDefaults.standard.set(newValue.rawValue, forKey: key); newValue.apply() }
        }

        func apply() {
            switch self {
            case .system: NSApp.appearance = nil
            case .light: NSApp.appearance = NSAppearance(named: .aqua)
            case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
            }
        }
    }

    static func verdict(_ risk: RiskLevel?) -> Color {
        switch risk {
        case .critical: return signal
        case .high: return hook
        case .caution: return dynamic(light: 0xA67C00, dark: 0xE0B84A)
        case .info, .none: return safe
        }
    }

    // MARK: Type

    /// Headings in Atkinson Hyperlegible, which the website uses; the system font fills in any script it
    /// does not cover (Cyrillic, Devanagari, Chinese, Japanese and Korean).
    static func display(_ size: CGFloat, bold: Bool = true) -> Font {
        fontsRegistered ? .custom(bold ? "AtkinsonHyperlegible-Bold" : "AtkinsonHyperlegible-Regular", size: size)
                        : .system(size: size, weight: bold ? .bold : .regular, design: .rounded)
    }

    private(set) static var fontsRegistered = false

    /// Loads the bundled fonts (Contents/Resources/Fonts, or the repository's copy under `swift run`).
    static func registerFonts() {
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
            URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Resources/Fonts"),
        ].compactMap { $0 }
        guard let folder = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        var any = false
        for file in files where file.pathExtension == "woff2" {
            if CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil) { any = true }
        }
        fontsRegistered = any
    }

    // MARK: Helpers

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
            return NSColor(hex: isDark ? dark : light)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}

/// A white card on the paper background, with a hairline border.
struct CardModifier: ViewModifier {
    var padding: CGFloat = 18
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.rule))
    }
}

extension View {
    func card(padding: CGFloat = 18) -> some View { modifier(CardModifier(padding: padding)) }
}

/// A page title and one line of explanation, used at the top of each sidebar page.
struct PageHeader: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    var symbol: String?
    var tint: Color = Theme.ink

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 34)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(Theme.display(28)).foregroundStyle(Theme.ink)
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: 760, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A small rounded label: a count, a state or a fact.
struct Chip: View {
    let text: String
    var symbol: String?
    var tint: Color = .secondary
    var filled = false

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(verbatim: text)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(filled ? AnyShapeStyle(tint) : AnyShapeStyle(tint.opacity(0.14))))
        .foregroundStyle(filled ? AnyShapeStyle(Color.white) : AnyShapeStyle(tint))
        .fixedSize()
    }
}

/// Lays its views out left to right and starts a new line when the next one would not fit, so a
/// row of chips wraps in a narrow window instead of pushing the whole page wider than the window.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                // A view wider than the whole line is offered the line's width, so text in it can truncate.
                let width = min(size.width, bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(width: width, height: size.height))
                x += width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let itemWidth = min(size.width, width)
            if !row.indices.isEmpty, row.width + spacing + itemWidth > width {
                rows.append(row)
                row = Row()
            }
            row.width += (row.indices.isEmpty ? 0 : spacing) + itemWidth
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}
