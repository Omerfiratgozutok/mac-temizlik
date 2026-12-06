import Foundation

/// Silme işleminden hemen önce son kontrol: hiçbir şey ev klasörünün dışına,
/// kök klasörlere ya da sembolik bağlantı üzerinden başka bir yere uzanamaz.
public struct SafetyGuard: Sendable {
    public let home: URL
    private let protectedRoots: Set<String>

    /// Kendisi asla silinmeyen ve içi asla toptan boşaltılmayan klasörler.
    static let protectedRelativePaths = [
        "", "Library", "Library/Caches", "Library/Application Support", "Library/Containers",
        "Library/Group Containers", "Library/Developer", "Library/Developer/Xcode",
        "Library/Mobile Documents", "Library/Mail", "Library/Messages", "Library/Keychains",
        "Library/Preferences", "Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music",
        "Public", "Applications", ".ssh", ".gnupg", ".config", ".cache", ".local",
    ]

    public enum Violation: Error, Equatable, LocalizedError {
        case outsideHome(String)
        case protectedRoot(String)
        case symbolicLink(String)

        public var errorDescription: String? {
            switch self {
            case .outsideHome(let p): "Ev klasörünün dışında, dokunulmadı: \(p)"
            case .protectedRoot(let p): "Korunan ana klasör, dokunulmadı: \(p)"
            case .symbolicLink(let p): "Sembolik bağlantı, izlenmedi: \(p)"
            }
        }
    }

    public init(home: URL) {
        let resolved = home.standardizedFileURL.resolvingSymlinksInPath()
        self.home = resolved
        protectedRoots = Set(Self.protectedRelativePaths.map {
            $0.isEmpty ? resolved.path : resolved.appendingPathComponent($0).path
        })
    }

    /// İçi boşaltılacak bir klasörü denetler.
    public func checkContainer(_ url: URL) throws {
        let path = try resolve(url)
        let isLink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
        if isLink { throw Violation.symbolicLink(url.path) }
        try checkPath(path)
    }

    /// Silinecek ya da Çöp Kutusu'na taşınacak bir öğeyi denetler.
    public func checkItem(_ url: URL) throws {
        try checkPath(try resolve(url))
    }

    /// Üst klasörlerdeki bağlantıları çözer; son bileşen olduğu gibi kalır
    /// (bir bağlantıyı silmek, hedefine dokunmaz).
    private func resolve(_ url: URL) throws -> String {
        let std = url.standardizedFileURL
        let name = std.lastPathComponent
        guard !name.isEmpty, name != "/", name != "..", name != "." else {
            throw Violation.protectedRoot(url.path)
        }
        return std.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(name).path
    }

    private func checkPath(_ path: String) throws {
        guard path.hasPrefix(home.path + "/") else { throw Violation.outsideHome(path) }
        if protectedRoots.contains(path) { throw Violation.protectedRoot(path) }
    }
}
