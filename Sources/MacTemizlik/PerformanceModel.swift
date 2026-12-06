import AppKit
import Observation
import TemizlikCore

@Observable
@MainActor
final class PerformanceModel {
    var snapshot = PerformanceSnapshot()
    var advice: [Advice] = []
    var loaded = false
    var lastUpdate: Date?

    private let cpu = CPUSampler()
    private let collector = PerformanceCollector(home: FileManager.default.homeDirectoryForCurrentUser)
    private var slowLoaded: Date?

    /// Sekme açıkken her birkaç saniyede bir çağrılır.
    func refresh() async {
        let collector = collector, cpu = cpu
        let previous = snapshot
        // Batarya, açılış öğeleri ve güncellemeler yavaş değişir: 5 dakikada bir yeter.
        let needsSlow = slowLoaded.map { Date().timeIntervalSince($0) > 300 } ?? true
        let current = await Task.detached(priority: .utility) {
            var current = previous
            if needsSlow { collector.slow(into: &current) }
            collector.live(cpu: cpu, into: &current)
            return current
        }.value
        if needsSlow { slowLoaded = Date() }
        snapshot = current
        advice = PerformanceAdvisor.advice(for: current, ownBundlePath: Bundle.main.bundlePath)
        lastUpdate = Date()
        loaded = true
    }

    func forceRefresh() async {
        slowLoaded = nil
        await refresh()
    }

    /// Paketin içindeki ana ve iç içe uygulamalar (ör. Docker → Docker Desktop).
    func runningApps(for bundlePath: String) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { app in
            guard let path = app.bundleURL?.path, app.processIdentifier != ProcessInfo.processInfo.processIdentifier
            else { return false }
            return path == bundlePath || path.hasPrefix(bundlePath + "/")
        }
    }

    func canQuit(_ app: AppUsage) -> Bool {
        guard let path = app.bundlePath, !app.isSystem, path != Bundle.main.bundlePath else { return false }
        return !runningApps(for: path).isEmpty
    }

    /// ⌘Q gibi normal kapatma: kaydedilmemiş iş varsa uygulama kendisi sorar. Zorla kapatmaz.
    func quit(bundlePath: String) async {
        for app in runningApps(for: bundlePath) { app.terminate() }
        try? await Task.sleep(for: .seconds(3))
        await refresh()
    }

    func reveal(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func open(settings url: String) {
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }
}
