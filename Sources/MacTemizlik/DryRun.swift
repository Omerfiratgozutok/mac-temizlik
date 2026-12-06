import Foundation
import TemizlikCore

enum DryRun {
    /// Taramayı yapar, sonucu düz metin olarak yazar. Hiçbir şeyi silmez.
    static func printScan() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let items = DiskScanner(home: home, appName: AppNames.resolve).scan()
        let protected = Set(UserDefaults.standard.stringArray(forKey: "korunanOgeler") ?? [])
        for category in TemizlikCore.Category.allCases {
            let group = items.filter { $0.category == category }
            guard !group.isEmpty else { continue }
            let total = group.reduce(Int64(0)) { $0 + $1.bytes }
            print("\n== \(category.title) (\(DiskSize.format(total)))")
            for item in group {
                let mark = protected.contains(item.id) ? "🔒" : (item.risk == .safe ? "✓ " : "! ")
                let size = DiskSize.format(item.bytes).padding(toLength: 10, withPad: " ", startingAt: 0)
                print("  \(mark) \(size) \(item.title)")
            }
        }
        let total = items.filter { !protected.contains($0.id) }.reduce(Int64(0)) { $0 + $1.bytes }
        let safe = items.filter { $0.risk == .safe && !protected.contains($0.id) }.reduce(Int64(0)) { $0 + $1.bytes }
        print("\nToplam: \(DiskSize.format(total)) · Güvenli (✓): \(DiskSize.format(safe)) · Dikkat (!): \(DiskSize.format(total - safe))")
        if let disk = DiskStatus.current() {
            print("Disk: \(DiskSize.format(disk.available)) boş / \(DiskSize.format(disk.total))")
        }
    }

    /// Tam disk haritası. Hiçbir şeyi silmez.
    static func printReport() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let scanner = DiskScanner(home: home, appName: AppNames.resolve)
        print(DiskReport(home: home, scanner: scanner).render())
    }
}
