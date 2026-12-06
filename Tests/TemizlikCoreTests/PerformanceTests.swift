import Foundation
import Testing
@testable import TemizlikCore

@Suite struct PerformansOlcumTestleri {
    @Test func surecleriUygulamaBazindaToplar() {
        let ps = """
          101  12.5  204800 /Applications/Browser.app/Contents/MacOS/Browser
          102   3.0  102400 /Applications/Browser.app/Contents/Frameworks/Browser Helper.app/Contents/MacOS/Browser Helper
          103   0.5   10240 /usr/libexec/logd
          104   1.0   51200 /System/Library/CoreServices/Finder.app/Contents/MacOS/Finder
          bozuk satır
        """
        let apps = PerformanceCollector.parseProcesses(ps)
        #expect(apps.count == 3)
        let browser = apps[0]
        #expect(browser.name == "Browser")
        #expect(browser.bundlePath == "/Applications/Browser.app")
        #expect(browser.processCount == 2)
        #expect(browser.memoryBytes == 307_200 * 1024)
        #expect(abs(browser.cpuPercent - 15.5) < 0.001)
        #expect(!browser.isSystem)
        #expect(apps.first { $0.name == "Finder" }?.isSystem == true)
        #expect(apps.first { $0.name == "logd" }?.isSystem == true)   // paket dışı süreç kapatılamaz
    }

    @Test func icIcePaketlerdeEnDistakiUygulamaSecilir() {
        #expect(PerformanceCollector.outermostApp(in: "/Applications/Tool.app/Contents/MacOS/Tool Desktop.app/Contents/MacOS/x")
                == "/Applications/Tool.app")
        #expect(PerformanceCollector.outermostApp(in: "/usr/bin/top") == nil)
    }

    @Test func bataryaOkunur() {
        let io = """
              "CycleCount" = 270
              "NominalChargeCapacity" = 4100
              "DesignCapacity" = 4563
        """
        let b = PerformanceCollector.parseIORegBattery(io)
        #expect(b?.cycleCount == 270)
        #expect(b?.maxCapacityPercent == 90)
        let sp = PerformanceCollector.parseSystemProfilerBattery("""
                  Cycle Count: 270
                  Condition: Normal
                  Maximum Capacity: %91
        """)
        #expect(sp.maxCapacity == 91)
        #expect(sp.condition == "Normal")
        #expect(PerformanceCollector.parseIORegBattery("masaüstü, batarya yok") == nil)
    }

    @Test func devreDisiEtiketlerOkunur() {
        let out = """
        disabled services = {
            "com.example.db" => disabled
            "com.example.on" => enabled
            "com.example.eski" => true
        }
        """
        #expect(PerformanceCollector.parseDisabled(out) == ["com.example.db", "com.example.eski"])
    }

    @Test func acilisOgeleriVeSahipsizlerBulunur() throws {
        let home = try FakeHome()
        let dir = try home.dir("Library/LaunchAgents")
        let program = try home.file("bin/aracim")
        func plist(_ name: String, _ dict: [String: Any]) throws {
            let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
            try data.write(to: dir.appendingPathComponent(name))
        }
        try plist("com.example.var.plist", ["Label": "com.example.var", "ProgramArguments": [program.path, "--arka"]])
        try plist("com.example.yok.plist", ["Label": "com.example.yok", "Program": "/Applications/Silinmis.app/Contents/MacOS/x"])
        try plist("com.example.kapali.plist", ["Label": "com.example.kapali", "Program": "/yok/x"])
        try "bozuk".write(to: dir.appendingPathComponent("bozuk.plist"), atomically: true, encoding: .utf8)

        let shell = Shell { _, args, _ in
            args.first == "print-disabled" ? ShellResult(status: 0, output: "\"com.example.kapali\" => disabled") : nil
        }
        let items = PerformanceCollector(home: home.url, shell: shell, launchDirectories: [(dir, .user)]).startupItems()
        #expect(items.count == 4)
        #expect(items.first { $0.label == "com.example.var" }?.isOrphan == false)
        #expect(items.first { $0.label == "com.example.yok" }?.isOrphan == true)
        let off = items.first { $0.label == "com.example.kapali" }
        #expect(off?.isDisabled == true && off?.isOrphan == true)
        #expect(items.first { $0.label == "bozuk" }?.isOrphan == false)   // okunamayan plist çökertmez
    }

    @Test func bekleyenGuncellemelerOkunur() throws {
        let home = try FakeHome()
        let url = home.url.appendingPathComponent("su.plist")
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["RecommendedUpdates": [["Display Name": "macOS 99.1"], ["Identifier": "adsiz"]]],
            format: .xml, options: 0)
        try data.write(to: url)
        #expect(PerformanceCollector.pendingUpdates(plist: url) == ["macOS 99.1"])
        #expect(PerformanceCollector.pendingUpdates(plist: home.url.appendingPathComponent("yok.plist")).isEmpty)
    }
}

@Suite struct PerformansOneriTestleri {
    static let gb: Int64 = 1 << 30

    func memory(pressure: MemoryPressure = .normal, swap: Int64 = 0) -> MemoryStatus {
        MemoryStatus(total: 16 * Self.gb, used: 8 * Self.gb, app: 5 * Self.gb, wired: 2 * Self.gb,
                     compressed: Self.gb, cached: 4 * Self.gb, swapUsed: swap, pressure: pressure)
    }

    func app(_ name: String, mem: Int64, cpu: Double = 0, system: Bool = false) -> AppUsage {
        AppUsage(key: name, name: name, bundlePath: system ? "/System/Applications/\(name).app" : "/Applications/\(name).app",
                 cpuPercent: cpu, memoryBytes: mem, processCount: 1)
    }

    func healthy() -> PerformanceSnapshot {
        PerformanceSnapshot(memory: memory(), cpuPercent: 10, cpuCores: 8, uptime: 3600,
                            disk: DiskStatus(total: 250 * Self.gb, available: 100 * Self.gb),
                            battery: BatteryStatus(cycleCount: 200, maxCapacityPercent: 91, condition: "Normal"),
                            apps: [app("Browser", mem: 2 * Self.gb)])
    }

    @Test func saglikliMacteOneriYok() {
        #expect(PerformanceAdvisor.advice(for: healthy()).isEmpty)
    }

    @Test func bellekSikisincaEnBuyukUygulamaKapatilmakIcinOnerilir() {
        var s = healthy()
        s.memory = memory(pressure: .warning, swap: 3 * Self.gb)
        s.apps = [app("WindowServer", mem: 3 * Self.gb, system: true), app("Browser", mem: 2 * Self.gb)]
        let a = PerformanceAdvisor.advice(for: s)
        #expect(a.first?.id == "bellek")
        #expect(a.first?.severity == .warning)
        #expect(a.first?.action == .quitApp(bundlePath: "/Applications/Browser.app", name: "Browser"))   // sistem süreci değil
    }

    @Test func agirArkaPlanUygulamasiYalnizcaGercektenYerTutuyorsaOnerilir() {
        var s = healthy()
        s.apps = [app("Docker", mem: 900 << 20)]
        #expect(PerformanceAdvisor.advice(for: s).map(\.id) == ["agir-Docker"])
        s.apps = [app("Docker", mem: 50 << 20)]
        #expect(PerformanceAdvisor.advice(for: s).isEmpty)
    }

    @Test func kendiUygulamamizKapatilmakIcinOnerilmez() {
        var s = healthy()
        s.memory = memory(pressure: .critical)
        s.apps = [app("Mac Temizlik", mem: 4 * Self.gb)]
        let a = PerformanceAdvisor.advice(for: s, ownBundlePath: "/Applications/Mac Temizlik.app")
        #expect(a.first?.action == nil)
    }

    @Test func isiDiskBataryaGuncellemeVeSahipsizOgeler() {
        var s = healthy()
        s.thermal = .serious
        s.disk = DiskStatus(total: 250 * Self.gb, available: 8 * Self.gb)
        s.battery = BatteryStatus(cycleCount: 1200, maxCapacityPercent: 74, condition: "Service Recommended")
        s.uptime = 10 * 86_400
        s.lowPowerMode = true
        s.pendingUpdates = ["macOS 99.1"]
        s.startupItems = [
            StartupItem(label: "eski", plistPath: "/x/eski.plist", programPath: "/yok", scope: .user, isOrphan: true, isDisabled: false),
            StartupItem(label: "kapali", plistPath: "/x/k.plist", programPath: "/yok", scope: .system, isOrphan: true, isDisabled: true),
        ]
        let a = PerformanceAdvisor.advice(for: s)
        #expect(Set(a.map(\.id)) == ["isi", "disk", "batarya", "yeniden-baslat", "dusuk-guc", "guncelleme", "yetim-eski"])
        #expect(a.prefix(3).allSatisfy { $0.severity == .warning })   // uyarılar önce
        #expect(a.first { $0.id == "disk" }?.action == .showDiskTab)
    }

    @Test func takilanUygulamaIslemciUyarisi() {
        var s = healthy()
        s.apps = [app("Editor", mem: Self.gb, cpu: 180)]
        #expect(PerformanceAdvisor.advice(for: s).map(\.id) == ["islemci-Editor"])
    }
}
