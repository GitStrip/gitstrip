import Foundation

/// Markdown tables of every loophole and content rule, generated from the catalogue.
/// `gitstrip-scan --list-rules` prints this; paste it into the README between the RULES markers.
public enum RulesDocument {
    public static func markdown() -> String {
        var out = ""
        for group in LoopholeGroup.allCases {
            out += "\n### \(group.rawValue)\n\n| ID | What | Risk | GitStrip |\n|---|---|---|---|\n"
            for l in LoopholeCatalogue.group(group) {
                out += "| `\(l.id)` | **\(cell(l.title))** — \(cell(l.risk)) | \(l.severity.label) | **\(l.handling.rawValue).** \(cell(l.handlingDetail)) |\n"
            }
        }
        out += "\n### Content rules (risk ratings)\n\nPattern rules that rate what a hook, config or file contains. They only affect the rating; removal never depends on them.\n\n| ID | Flags | Severity |\n|---|---|---|\n"
        for rule in Heuristics.rules {
            out += "| `\(rule.id)` | **\(cell(rule.title))** — \(cell(rule.detail)) | \(rule.severity.label) |\n"
        }
        out += "| `hidden-characters` | **Contains invisible or direction-changing characters** | High risk |\n"
        return out
    }

    /// The same catalogue as JSON, so other tools (scanners on Linux or Windows, CI checks, editor
    /// extensions) can reuse GitStrip's rules. `gitstrip-scan --list-rules-json` prints it and
    /// Scripts/update-readme-rules.sh writes it to rules.json. Patterns use ICU regular-expression
    /// syntax and are matched case-insensitively.
    public static func json() -> String {
        struct LoopholeEntry: Encodable {
            let id, group, title, risk, severity, handling, handlingDetail: String
        }
        struct ContentRule: Encodable {
            let id, title, detail, severity: String
            let patterns: [String]
        }
        struct Document: Encodable {
            let schema = "gitstrip-rules/1"
            let generator: String
            let licence = "MIT"
            let loopholes: [LoopholeEntry]
            let contentRules: [ContentRule]
        }
        let doc = Document(
            generator: "GitStrip \(GitStripInfo.version)",
            loopholes: LoopholeCatalogue.all.map {
                LoopholeEntry(id: $0.id, group: $0.group.rawValue, title: $0.title, risk: $0.risk,
                              severity: $0.severity.label, handling: $0.handling.rawValue, handlingDetail: $0.handlingDetail)
            },
            contentRules: Heuristics.rules.map {
                ContentRule(id: $0.id, title: $0.title, detail: $0.detail, severity: $0.severity.label, patterns: $0.patterns.map(\.pattern))
            })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(doc)) ?? Data(), as: UTF8.self) + "\n"
    }

    private static func cell(_ s: String) -> String {
        s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
    }
}
