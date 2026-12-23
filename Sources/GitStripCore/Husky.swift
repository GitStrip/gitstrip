import Foundation

/// Husky 9's generated hook runner (`.husky/_`), recognised byte for byte.
///
/// `npm install` makes husky point core.hooksPath at `.husky/_` and fill it with one-line wrappers that
/// all hand over to `_/h`, which runs the script of the same name one folder up (`.husky/pre-commit`).
/// Those generated files are the same in every project, so they are shown as one item; the scripts
/// they hand over to are what actually runs, and are reported as live hooks. A file that differs from
/// what husky writes by a single byte is not recognised, and is reported on its own as before.
enum Husky {
    /// The hooks husky 9 writes a wrapper for.
    static let hookNames: Set<String> = ["pre-commit", "pre-merge-commit", "prepare-commit-msg", "commit-msg", "post-commit",
                                         "applypatch-msg", "pre-applypatch", "post-applypatch", "pre-rebase", "post-rewrite",
                                         "post-checkout", "post-merge", "pre-push", "pre-auto-gc"]

    /// Exactly what husky 9 writes into every wrapper.
    static let wrapper = Data("#!/usr/bin/env sh\n. \"$(dirname \"$0\")/h\"".utf8)

    /// SHA-256 of `_/h` (the runner) and `_/husky.sh` (a deprecation notice) as husky 9.1.7 writes them.
    static let knownRunners: Set<String> = ["70200b200ca709b0622784f93839a5b2872333a917a09afddefd7dc2d8cdc680"]
    static let knownNotices: Set<String> = ["21122903fca7209a13c991e5be68780636e28f1b8f0ae7ea07ed0065dfe37268"]

    /// Whether `file`, inside a hooks folder called `_`, is one of husky's generated files, unchanged.
    static func isGenerated(_ file: URL) -> Bool {
        guard file.deletingLastPathComponent().lastPathComponent == "_",
              (try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]))
                .map({ $0.isRegularFile == true && $0.isSymbolicLink != true }) == true else { return false }
        let name = file.lastPathComponent
        let size = ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.intValue ?? -1
        guard size >= 0, size <= 4096, let data = try? Data(contentsOf: file) else { return false }
        switch name {
        case ".gitignore": return data == Data("*".utf8)
        case "h": return knownRunners.contains(Hashing.sha256(of: file))
        case "husky.sh": return knownNotices.contains(Hashing.sha256(of: file))
        default: return hookNames.contains(name) && data == wrapper
        }
    }
}
