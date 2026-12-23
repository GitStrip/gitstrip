#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto   // swift-crypto on Linux: the same API
#endif
import Foundation
#if canImport(Security)
import Security
#else
public typealias OSStatus = Int32
#endif

/// Encrypts evidence at rest. Records hold personal details — the reporter's own account and the
/// scammer's names, emails and phone numbers — so record.json and screenshots are sealed with
/// AES-256-GCM. The key is random, made on first use and kept in the login keychain
/// ("GitStrip evidence key"); it never leaves this Mac. Deleting that keychain item makes the
/// records unreadable, and they are then purged on the normal schedule.
///
/// Records written before encryption (plain JSON) are still read, and are encrypted the next time they are saved.
public enum EvidenceCrypto {
    static let magic = Data("GSE1".utf8)
    /// The app and the gitstrip-scan inside GitStrip.app share one key. Builds run from anywhere else
    /// (development builds) use their own, so they never create the shared key with the wrong access list.
    static var service: String { isInsideAppBundle ? "com.district5.gitstrip.evidence" : "com.district5.gitstrip.evidence.dev" }

    /// The running binary, with symbolic links (such as /usr/local/bin/gitstrip-scan) resolved.
    static var executable: URL {
        URL(fileURLWithPath: ProcessInfo.processInfo.arguments.first ?? "").resolvingSymlinksInPath()
    }

    static var isInsideAppBundle: Bool {
        executable.deletingLastPathComponent().path.hasSuffix("GitStrip.app/Contents/MacOS")
    }
    static let account = "evidence-key-v1"

    public enum Failure: LocalizedError {
        case keychain(OSStatus)
        case damaged

        public var errorDescription: String? {
            switch self {
            case .keychain(let status):
                #if canImport(Security)
                let message = SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
                #else
                let message = "error \(status)"
                #endif
                return loc("GitStrip could not use its evidence key in your keychain (\(message)).")
            case .damaged: return loc("This evidence file is damaged or was encrypted with a different key.")
            }
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: SymmetricKey?

    /// GITSTRIP_EVIDENCE_KEY (base64, 32 bytes) replaces the keychain key: used by the tests.
    static func key() throws -> SymmetricKey {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        if let env = ProcessInfo.processInfo.environment["GITSTRIP_EVIDENCE_KEY"], let data = Data(base64Encoded: env), data.count == 32 {
            cached = SymmetricKey(data: data)
            return cached!
        }
        #if canImport(Security)
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, data.count == 32 {
            cached = SymmetricKey(data: data)
            return cached!
        }
        guard status == errSecItemNotFound else { throw Failure.keychain(status) }

        let fresh = SymmetricKey(size: .bits256)
        var add = base
        add[kSecValueData as String] = fresh.withUnsafeBytes { Data($0) }
        add[kSecAttrLabel as String] = "GitStrip evidence key"
        add[kSecAttrDescription as String] = "Encrypts GitStrip's evidence records on this Mac"
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        if let access = trustedAccess() { add[kSecAttrAccess as String] = access }
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else { throw Failure.keychain(added) }
        cached = fresh
        return fresh
        #else
        // No keychain (Linux command-line use): a random key in a file only the user can read.
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"] ?? (NSHomeDirectory() + "/.config"))
            .appendingPathComponent("gitstrip", isDirectory: true)
        let file = dir.appendingPathComponent("evidence.key")
        if let data = FileManager.default.contents(atPath: file.path), data.count == 32 {
            cached = SymmetricKey(data: data)
            return cached!
        }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fresh = SymmetricKey(size: .bits256)
        guard FileManager.default.createFile(atPath: file.path, contents: fresh.withUnsafeBytes { Data($0) },
                                             attributes: [.posixPermissions: 0o600]) else { throw Failure.damaged }
        cached = fresh
        return fresh
        #endif
    }

    #if canImport(Security)
    /// An access list trusting GitStrip.app and the gitstrip-scan next to it, so whichever creates the
    /// key, the other can use it without a keychain password prompt. macOS matches these by code
    /// signature, so signed updates keep access. (This is the file-based keychain's API; the data
    /// protection keychain would need a provisioning profile.)
    private static func trustedAccess() -> SecAccess? {
        let folder = executable.deletingLastPathComponent()
        var paths = ["GitStrip", "gitstrip-scan"].map { folder.appendingPathComponent($0).path }
            .filter { FileManager.default.isExecutableFile(atPath: $0) }
        if paths.isEmpty { paths = [executable.path] }
        var apps: [SecTrustedApplication] = []
        for path in paths {
            var app: SecTrustedApplication?
            if SecTrustedApplicationCreateFromPath(path, &app) == errSecSuccess, let app { apps.append(app) }
        }
        var access: SecAccess?
        guard !apps.isEmpty, SecAccessCreate("GitStrip evidence key" as CFString, apps as CFArray, &access) == errSecSuccess else { return nil }
        return access
    }
    #endif

    public static func seal(_ plain: Data) throws -> Data {
        guard let combined = try AES.GCM.seal(plain, using: key()).combined else { throw Failure.damaged }
        return magic + combined
    }

    /// Decrypts sealed data; returns older, unencrypted files unchanged.
    public static func open(_ data: Data) throws -> Data {
        guard data.starts(with: magic) else { return data }
        do {
            let box = try AES.GCM.SealedBox(combined: data.dropFirst(magic.count))
            return try AES.GCM.open(box, using: key())
        } catch let error as Failure {
            throw error
        } catch {
            throw Failure.damaged
        }
    }

    public static func isSealed(_ data: Data) -> Bool { data.starts(with: magic) }
}
