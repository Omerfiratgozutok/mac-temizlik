import Foundation

public enum DiskSize {
    private static let keys: Set<URLResourceKey> = [
        .isRegularFileKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
    ]

    /// Bir dosyanın ya da klasörün diskte kapladığı alan. Sembolik bağlantıları izlemez.
    public static func allocated(_ url: URL) -> Int64 {
        guard let top = try? url.resourceValues(forKeys: keys.union([.isDirectoryKey])),
              top.isSymbolicLink != true else { return 0 }
        if top.isDirectory != true { return size(of: top) }

        guard let walker = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: [],
            errorHandler: { _, _ in true }
        ) else { return 0 }

        var total: Int64 = 0
        for case let file as URL in walker {
            if let values = try? file.resourceValues(forKeys: keys) { total += size(of: values) }
        }
        return total
    }

    private static func size(of values: URLResourceValues) -> Int64 {
        guard values.isRegularFile == true else { return 0 }
        return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
    }

    public static func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Bellek için 1024 tabanlı gösterim (16 GB RAM "17,18 GB" görünmesin).
    public static func formatMemory(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .memory)
    }
}

/// Başlangıç diskinin doluluk durumu.
public struct DiskStatus: Sendable, Equatable {
    public let total: Int64
    public let available: Int64
    public var used: Int64 { total - available }
    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    public init(total: Int64, available: Int64) {
        self.total = total
        self.available = available
    }

    public static func current(volume: URL = URL(fileURLWithPath: "/")) -> DiskStatus? {
        guard let v = try? volume.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]),
              let total = v.volumeTotalCapacity, let available = v.volumeAvailableCapacity else { return nil }
        return DiskStatus(total: Int64(total), available: Int64(available))
    }
}
