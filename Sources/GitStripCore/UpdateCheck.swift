import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Tells the person when a newer GitStrip exists. Scammers change tricks, and new rules arrive in new
/// releases, so an out-of-date copy protects less.
///
/// Deliberately simple and safe: GitStrip fetches one small JSON file over HTTPS (sending nothing
/// about the person or their files) and, if it names a newer version, shows the download page. It
/// never downloads or installs anything by itself, so a compromised feed cannot push code onto the
/// Mac — the person still downloads a signed, notarised app from the website.
///
/// The feed (written by Scripts/release.sh):
///     {"version": "2.1.0", "url": "https://…/download", "notes": "What changed", "published": "2026-12-22"}
public enum UpdateCheck {
    /// latest.json is attached to every GitHub release; this address always serves the newest one.
    public static let feedURL = "https://github.com/GitStrip/gitstrip/releases/latest/download/latest.json"

    /// The only pages the feed may send people to. A tampered feed then cannot point the Download
    /// button at a look-alike site.
    public static let allowedPagePrefix = "https://github.com/GitStrip/"

    public static var isConfigured: Bool { !feedURL.contains("[") && URL(string: feedURL) != nil }

    public struct Release: Codable, Sendable, Equatable {
        public let version: String
        public let url: String
        public let notes: String?
        public let published: String?
    }

    public static func isAllowedPage(_ page: String) -> Bool {
        guard let url = URL(string: page), url.scheme == "https", url.host == "github.com", url.user == nil else { return false }
        return page.hasPrefix(allowedPagePrefix) && !page.contains("..")
    }

    /// Compares dotted version numbers: "2.10.0" is newer than "2.9.1".
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        let b = current.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    public enum Outcome: Sendable, Equatable {
        case newer(Release)
        case upToDate
        /// The feed could not be fetched or read, or named a page outside GitStrip's own.
        case couldNotCheck(String)
    }

    /// The newer release, or nil when up to date, not configured or unreachable.
    public static func check(feed: String = feedURL, current: String = GitStripInfo.version) async -> Release? {
        if case .newer(let release) = await checkOutcome(feed: feed, current: current) { return release }
        return nil
    }

    public static func checkOutcome(feed: String = feedURL, current: String = GitStripInfo.version) async -> Outcome {
        guard !feed.contains("["), let url = URL(string: feed), url.scheme == "https" else { return .couldNotCheck(loc("No update address is set.")) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("GitStrip/\(current)", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch {
            return .couldNotCheck(loc("Could not reach the update address: \(error.localizedDescription)"))
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { return .couldNotCheck(loc("The update address answered with HTTP \(status).")) }
        guard data.count < 64 * 1024, let release = try? JSONDecoder().decode(Release.self, from: data) else {
            return .couldNotCheck(loc("The update file could not be read."))
        }
        guard isAllowedPage(release.url) else { return .couldNotCheck(loc("The update file points outside \(allowedPagePrefix), so it was ignored.")) }
        return isNewer(release.version, than: current) ? .newer(release) : .upToDate
    }
}
