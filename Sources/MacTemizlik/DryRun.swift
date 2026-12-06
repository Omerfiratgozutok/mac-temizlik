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

    /// Performans ölçümü ve öneriler. Hiçbir şeyi değiştirmez.
    static func printPerformance() {
        let cpu = CPUSampler()
        _ = cpu.sample()
        Thread.sleep(forTimeInterval: 1)
        let s = PerformanceCollector(home: FileManager.default.homeDirectoryForCurrentUser).snapshot(cpu: cpu)
        print("== Performans")
        if let m = s.memory {
            print("Bellek: \(DiskSize.formatMemory(m.used)) / \(DiskSize.formatMemory(m.total)) kullanımda · baskı: \(m.pressure.label) · swap: \(DiskSize.formatMemory(m.swapUsed))")
            print("        uygulama \(DiskSize.formatMemory(m.app)) · sabit \(DiskSize.formatMemory(m.wired)) · sıkıştırılmış \(DiskSize.formatMemory(m.compressed)) · önbellek \(DiskSize.formatMemory(m.cached))")
        }
        print("İşlemci: %\(Int(s.cpuPercent ?? 0)) · yük \(String(format: "%.2f", s.loadAverage)) / \(s.cpuCores) çekirdek")
        print("Isı: \(s.thermal.label) · Düşük Güç Modu: \(s.lowPowerMode ? "açık" : "kapalı") · açık kalma: \(Int(s.uptime / 3600)) saat")
        if let d = s.disk { print("Disk: \(DiskSize.format(d.available)) boş / \(DiskSize.format(d.total))") }
        if let b = s.battery { print("Batarya: %\(b.maxCapacityPercent) kapasite · \(b.cycleCount) döngü · \(b.condition ?? "?")") }
        print("\n== En çok bellek kullananlar")
        for app in s.apps.prefix(10) {
            let mem = DiskSize.formatMemory(app.memoryBytes).padding(toLength: 10, withPad: " ", startingAt: 0)
            print("  \(mem) %\(String(format: "%5.1f", app.cpuPercent))  \(app.name)\(app.processCount > 1 ? " (\(app.processCount) süreç)" : "")")
        }
        print("\n== Açılışta başlayanlar")
        for item in s.startupItems {
            let tags = [item.isDisabled ? "kapalı" : nil, item.isOrphan ? "SAHİPSİZ" : nil].compactMap { $0 }
            print("  [\(item.scope.rawValue)] \(item.label)\(tags.isEmpty ? "" : " — " + tags.joined(separator: ", "))")
        }
        print("\n== Öneriler")
        let advice = PerformanceAdvisor.advice(for: s)
        if advice.isEmpty { print("  ✓ Her şey yolunda, yapılacak bir şey yok.") }
        for a in advice { print("  \(a.severity == .warning ? "!" : "•") \(a.title)\n      \(a.detail)") }
    }
}
