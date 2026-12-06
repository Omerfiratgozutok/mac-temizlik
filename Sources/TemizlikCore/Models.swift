import Foundation

/// Bir öğeyi silmenin ne kadar risksiz olduğu.
public enum Risk: String, Sendable, Hashable {
    /// Kendiliğinden yeniden oluşur; veri kaybı yok. Varsayılan olarak seçilir.
    case safe
    /// Yeniden indirme/kurulum gerektirir ya da kullanıcı verisi olabilir. Varsayılan olarak seçilmez.
    case caution

    public var label: String {
        switch self {
        case .safe: "Güvenli"
        case .caution: "Dikkat"
        }
    }
}

public enum Category: Int, CaseIterable, Sendable, Hashable, Comparable {
    case appCaches
    case appDataCaches
    case packageCaches
    case developer
    case simulators
    case docker
    case leftovers
    case projectDependencies
    case logs
    case downloads
    case trash

    public static func < (lhs: Category, rhs: Category) -> Bool { lhs.rawValue < rhs.rawValue }

    public var title: String {
        switch self {
        case .appCaches: "Uygulama önbellekleri"
        case .appDataCaches: "Uygulama içi önbellekler"
        case .packageCaches: "Paket yöneticileri"
        case .developer: "Geliştirici araçları"
        case .simulators: "iOS simülatörleri"
        case .docker: "Docker"
        case .leftovers: "Kaldırılmış uygulama artıkları"
        case .projectDependencies: "Eski projelerin bağımlılıkları"
        case .logs: "Günlük dosyaları"
        case .downloads: "Eski kurulum dosyaları"
        case .trash: "Çöp Kutusu"
        }
    }

    /// SF Symbols adı.
    public var symbol: String {
        switch self {
        case .appCaches: "archivebox"
        case .appDataCaches: "square.stack.3d.up"
        case .packageCaches: "shippingbox"
        case .developer: "hammer"
        case .simulators: "iphone"
        case .docker: "cube"
        case .leftovers: "questionmark.folder"
        case .projectDependencies: "folder.badge.minus"
        case .logs: "doc.text"
        case .downloads: "arrow.down.circle"
        case .trash: "trash"
        }
    }
}

public enum CleanAction: Sendable, Hashable {
    /// Klasörlerin içini boşaltır, klasörün kendisini bırakır.
    case removeContents([URL])
    /// Öğeleri kalıcı olarak siler.
    case remove([URL])
    /// Öğeleri Çöp Kutusu'na taşır.
    case moveToTrash([URL])
    /// Bir komut çalıştırır (ör. `docker builder prune`).
    case command(executable: URL, arguments: [String])

    public var urls: [URL] {
        switch self {
        case .removeContents(let u), .remove(let u), .moveToTrash(let u): u
        case .command: []
        }
    }
}

public struct CleanItem: Identifiable, Sendable, Hashable {
    public let id: String
    public let title: String
    public let detail: String
    public let category: Category
    public let risk: Risk
    public let bytes: Int64
    public let action: CleanAction

    public init(id: String, title: String, detail: String, category: Category, risk: Risk, bytes: Int64, action: CleanAction) {
        self.id = id
        self.title = title
        self.detail = detail
        self.category = category
        self.risk = risk
        self.bytes = bytes
        self.action = action
    }

    /// Finder'da gösterilecek konum.
    public var revealURL: URL? { action.urls.first }
}
