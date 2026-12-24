import Foundation

/// What a file or folder looked like: its size, modification date and file number. The Downloads
/// watcher uses it to check each download once, and to leave alone only the exact files GitStrip
/// wrote or the person moved back.
///
/// Size and date alone are not enough: an archive can be padded to any size, and wget, curl -R and
/// some browsers give a download the server's Last-Modified date, so a second download saved under
/// the same name can match the first. A new download is always a new file, with a new file number.
public struct FileFingerprint: Codable, Hashable, Sendable {
    public var size: Int64
    public var modified: Double
    /// The file system's number for the item (its inode). Missing from fingerprints saved by
    /// GitStrip 2.4.4 and earlier; the watcher fills it in the first time such a file is seen
    /// unchanged in size and date.
    public var file: UInt64?

    public init(size: Int64, modified: Double, file: UInt64?) {
        self.size = size
        self.modified = modified
        self.file = file
    }

    /// The item as it is now, or nil if it is not there. A folder's size counts the files inside it.
    public static func of(_ url: URL) -> FileFingerprint? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        let isDir = attrs[.type] as? FileAttributeType == .typeDirectory
        let size = isDir ? folderSize(url) : ((attrs[.size] as? NSNumber)?.int64Value ?? 0)
        return FileFingerprint(size: size, modified: (attrs[.modificationDate] as? Date ?? .distantPast).timeIntervalSince1970,
                               file: (attrs[.systemFileNumber] as? NSNumber)?.uint64Value)
    }

    /// The total size of a folder's files plus their number (up to 50,000 files), so that adding an
    /// empty file changes it too.
    public static func folderSize(_ url: URL) -> Int64 {
        var total: Int64 = 0, count = 0
        let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey], options: [], errorHandler: { _, _ in true })
        while let item = e?.nextObject() as? URL, count < 50_000 {
            total += Int64((try? item.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            count += 1
        }
        return total + Int64(count)
    }
}
