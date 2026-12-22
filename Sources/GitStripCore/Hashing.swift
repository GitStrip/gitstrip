#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto   // swift-crypto on Linux: the same API
#endif
import Foundation

public struct FileDigests: Sendable, Codable, Equatable {
    public let md5: String
    public let sha1: String
    public let sha256: String
}

/// File hashes for findings and evidence reports. MD5 and SHA-1 are included only because
/// investigators and threat-intelligence services still look files up by them.
public enum Hashing {
    public static func digests(of url: URL) -> FileDigests? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var md5 = Insecure.MD5()
        var sha1 = Insecure.SHA1()
        var sha256 = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            md5.update(data: chunk)
            sha1.update(data: chunk)
            sha256.update(data: chunk)
        }
        return FileDigests(md5: hex(md5.finalize()), sha1: hex(sha1.finalize()), sha256: hex(sha256.finalize()))
    }

    public static func sha256(of url: URL) -> String { digests(of: url)?.sha256 ?? "" }

    public static func sha256(_ data: Data) -> String { hex(SHA256.hash(data: data)) }

    private static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
