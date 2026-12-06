import AppKit
import Observation
import TemizlikCore

@Observable
@MainActor
final class CleanerModel {
    enum Phase: Equatable {
        case idle
        case scanning
        case ready
        case cleaning(current: String)
    }

    struct Result: Identifiable {
        let id = UUID()
        let report: CleanReport
        let freedOnDisk: Int64
    }

    var phase: Phase = .idle
    var items: [CleanItem] = []
    var selection: Set<String> = []
    var disk: DiskStatus? = DiskStatus.current()
    var result: Result?

    /// Kullanıcının "bunu bir daha önerme" dediği öğeler. Yalnızca bu Mac'te saklanır.
    private(set) var protectedIDs: Set<String> {
        didSet { UserDefaults.standard.set(Array(protectedIDs).sorted(), forKey: Self.protectedKey) }
    }

    private static let protectedKey = "korunanOgeler"
    private let home = FileManager.default.homeDirectoryForCurrentUser

    init() {
        protectedIDs = Set(UserDefaults.standard.stringArray(forKey: Self.protectedKey) ?? [])
    }

    // MARK: - Türetilmiş

    var groups: [(category: TemizlikCore.Category, items: [CleanItem])] {
        let byCategory = Dictionary(grouping: items, by: \.category)
        return TemizlikCore.Category.allCases.compactMap { c in
            guard let list = byCategory[c], !list.isEmpty else { return nil }
            // Korunanlar her grubun en altında
            return (c, list.sorted { a, b in
                let pa = isProtected(a), pb = isProtected(b)
                return pa != pb ? !pa : a.bytes > b.bytes
            })
        }
    }

    var selectedItems: [CleanItem] { items.filter { selection.contains($0.id) && !isProtected($0) } }
    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + $1.bytes } }
    var totalBytes: Int64 { items.filter { !isProtected($0) }.reduce(0) { $0 + $1.bytes } }
    var isBusy: Bool { phase == .scanning || { if case .cleaning = phase { true } else { false } }() }

    func isProtected(_ item: CleanItem) -> Bool { protectedIDs.contains(item.id) }

    // MARK: - Eylemler

    func refreshDisk() { disk = DiskStatus.current() }

    func scan() async {
        guard !isBusy else { return }
        phase = .scanning
        let scanner = DiskScanner(home: home, appName: AppNames.resolve)
        let found = await Task.detached(priority: .userInitiated) { scanner.scan() }.value
        items = found
        // Yalnızca "Güvenli" öğeler önceden seçilir; "Dikkat" olanları kullanıcı kendisi seçer.
        selection = Set(found.filter { $0.risk == .safe && !protectedIDs.contains($0.id) }.map(\.id))
        refreshDisk()
        phase = .ready
    }

    func clean() async {
        let chosen = selectedItems
        guard !chosen.isEmpty, !isBusy else { return }
        let before = DiskStatus.current()?.available ?? 0
        phase = .cleaning(current: chosen[0].title)

        let cleaner = Cleaner(home: home)
        let report = await Task.detached(priority: .userInitiated) {
            cleaner.clean(chosen) { _, item in
                Task { @MainActor [weak self] in self?.phase = .cleaning(current: item.title) }
            }
        }.value

        refreshDisk()
        let freed = max(0, (disk?.available ?? before) - before)
        let cleanedIDs = Set(report.cleaned.map(\.id))
        items.removeAll { cleanedIDs.contains($0.id) }
        selection.subtract(cleanedIDs)
        phase = .ready
        result = Result(report: report, freedOnDisk: freed)
    }

    func toggle(_ item: CleanItem) {
        guard !isProtected(item) else { return }
        if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
    }

    func setAll(in category: TemizlikCore.Category, selected: Bool) {
        let ids = items.filter { $0.category == category && !isProtected($0) }.map(\.id)
        if selected { selection.formUnion(ids) } else { selection.subtract(ids) }
    }

    func setProtected(_ item: CleanItem, _ value: Bool) {
        setProtected(id: item.id, value)
        if value { selection.remove(item.id) }
    }

    func setProtected(id: String, _ value: Bool) {
        if value { protectedIDs.insert(id) } else { protectedIDs.remove(id) }
    }

    func reveal(_ item: CleanItem) {
        guard let url = item.revealURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

enum AppNames {
    /// Önbellek klasörü bir bundle kimliğiyse kurulu uygulamanın adını döndürür.
    static let resolve: @Sendable (String) -> String? = { bundleID in
        guard bundleID.contains("."),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "")
    }
}
