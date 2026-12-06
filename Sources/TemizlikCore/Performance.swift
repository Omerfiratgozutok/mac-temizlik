import Darwin
import Foundation

// MARK: - Modeller

public enum MemoryPressure: Int, Sendable, Comparable {
    case normal = 1, warning = 2, critical = 4

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .normal: "Normal"
        case .warning: "Sıkışık"
        case .critical: "Kritik"
        }
    }
}

public struct MemoryStatus: Sendable, Equatable {
    public var total: Int64
    /// Etkinlik Monitörü'ndeki "Kullanılan bellek": uygulama + sabit (wired) + sıkıştırılmış.
    public var used: Int64
    public var app: Int64
    public var wired: Int64
    public var compressed: Int64
    /// Dosya önbelleği: gerektiğinde macOS hemen geri alır.
    public var cached: Int64
    public var swapUsed: Int64
    public var pressure: MemoryPressure

    public init(total: Int64, used: Int64, app: Int64, wired: Int64, compressed: Int64,
                cached: Int64, swapUsed: Int64, pressure: MemoryPressure) {
        self.total = total; self.used = used; self.app = app; self.wired = wired
        self.compressed = compressed; self.cached = cached; self.swapUsed = swapUsed; self.pressure = pressure
    }
}

public enum Thermal: Int, Sendable, Comparable {
    case nominal, fair, serious, critical

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .nominal: "Normal"
        case .fair: "Ilık"
        case .serious: "Sıcak, yavaşlatılıyor"
        case .critical: "Çok sıcak"
        }
    }

    init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .nominal
        }
    }
}

public struct BatteryStatus: Sendable, Equatable {
    public var cycleCount: Int
    /// Tasarım kapasitesine göre azami kapasite (%).
    public var maxCapacityPercent: Int
    /// macOS'un verdiği durum ("Normal", "Service Recommended"…). Okunamazsa nil.
    public var condition: String?

    public init(cycleCount: Int, maxCapacityPercent: Int, condition: String?) {
        self.cycleCount = cycleCount; self.maxCapacityPercent = maxCapacityPercent; self.condition = condition
    }

    public var isNormal: Bool { condition.map { $0.lowercased() == "normal" } ?? true }
}

/// Aynı uygulamaya ait süreçler (yardımcılar dahil) tek satırda toplanır.
public struct AppUsage: Sendable, Equatable, Identifiable {
    public var id: String { key }
    /// .app paketinin yolu ya da paket dışı süreçlerde çalıştırılabilir dosyanın adı.
    public let key: String
    public let name: String
    public let bundlePath: String?
    public var cpuPercent: Double
    public var memoryBytes: Int64
    public var processCount: Int

    public init(key: String, name: String, bundlePath: String?, cpuPercent: Double, memoryBytes: Int64, processCount: Int) {
        self.key = key; self.name = name; self.bundlePath = bundlePath
        self.cpuPercent = cpuPercent; self.memoryBytes = memoryBytes; self.processCount = processCount
    }

    public var isSystem: Bool {
        bundlePath.map { $0.hasPrefix("/System/") } ?? true
    }
}

public struct StartupItem: Sendable, Equatable, Identifiable {
    public enum Scope: String, Sendable { case user = "Kullanıcı", allUsers = "Tüm kullanıcılar", system = "Sistem servisi" }

    public var id: String { plistPath }
    public let label: String
    public let plistPath: String
    public let programPath: String?
    public let scope: Scope
    /// Çalıştırdığı program artık yok: kaldırılmış bir uygulamadan kalma.
    public let isOrphan: Bool
    /// `launchctl` ile devre dışı bırakılmış.
    public let isDisabled: Bool

    public init(label: String, plistPath: String, programPath: String?, scope: Scope, isOrphan: Bool, isDisabled: Bool) {
        self.label = label; self.plistPath = plistPath; self.programPath = programPath
        self.scope = scope; self.isOrphan = isOrphan; self.isDisabled = isDisabled
    }
}

public struct PerformanceSnapshot: Sendable {
    public var memory: MemoryStatus?
    /// Tüm çekirdeklerin ortalama kullanımı (0…100). İlk ölçümde nil.
    public var cpuPercent: Double?
    public var cpuCores: Int
    public var loadAverage: Double
    public var thermal: Thermal
    public var lowPowerMode: Bool
    public var uptime: TimeInterval
    public var disk: DiskStatus?
    public var battery: BatteryStatus?
    public var apps: [AppUsage]
    public var startupItems: [StartupItem]
    public var pendingUpdates: [String]

    public init(memory: MemoryStatus? = nil, cpuPercent: Double? = nil, cpuCores: Int = 8, loadAverage: Double = 0,
                thermal: Thermal = .nominal, lowPowerMode: Bool = false, uptime: TimeInterval = 0,
                disk: DiskStatus? = nil, battery: BatteryStatus? = nil, apps: [AppUsage] = [],
                startupItems: [StartupItem] = [], pendingUpdates: [String] = []) {
        self.memory = memory; self.cpuPercent = cpuPercent; self.cpuCores = cpuCores; self.loadAverage = loadAverage
        self.thermal = thermal; self.lowPowerMode = lowPowerMode; self.uptime = uptime; self.disk = disk
        self.battery = battery; self.apps = apps; self.startupItems = startupItems; self.pendingUpdates = pendingUpdates
    }
}

// MARK: - Ölçüm

/// İki ölçüm arasındaki işlemci kullanımını hesaplar.
public final class CPUSampler: @unchecked Sendable {
    private var last: (busy: UInt64, total: UInt64)?
    private let lock = NSLock()

    public init() {}

    public func sample() -> Double? {
        guard let now = Self.ticks() else { return nil }
        return lock.withLock {
            defer { last = now }
            guard let last, now.total > last.total else { return nil }
            return Double(now.busy - last.busy) / Double(now.total - last.total) * 100
        }
    }

    private static func ticks() -> (busy: UInt64, total: UInt64)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let user = UInt64(info.cpu_ticks.0), system = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        return (user + system + nice, user + system + idle + nice)
    }
}

public struct PerformanceCollector: Sendable {
    let home: URL
    let shell: Shell
    let launchDirectories: [(URL, StartupItem.Scope)]
    let softwareUpdatePlist: URL

    public init(home: URL, shell: Shell = .system,
                launchDirectories: [(URL, StartupItem.Scope)]? = nil,
                softwareUpdatePlist: URL = URL(fileURLWithPath: "/Library/Preferences/com.apple.SoftwareUpdate.plist")) {
        self.home = home
        self.shell = shell
        self.launchDirectories = launchDirectories ?? [
            (home.appendingPathComponent("Library/LaunchAgents"), .user),
            (URL(fileURLWithPath: "/Library/LaunchAgents"), .allUsers),
            (URL(fileURLWithPath: "/Library/LaunchDaemons"), .system),
        ]
        self.softwareUpdatePlist = softwareUpdatePlist
    }

    /// Hızlı ölçümler (bellek, işlemci, uygulamalar). Birkaç saniyede bir çağrılabilir.
    public func live(cpu: CPUSampler, into snapshot: inout PerformanceSnapshot) {
        let info = ProcessInfo.processInfo
        snapshot.memory = Self.memory()
        snapshot.cpuPercent = cpu.sample() ?? snapshot.cpuPercent
        snapshot.cpuCores = info.activeProcessorCount
        var load = [0.0, 0, 0]
        if getloadavg(&load, 3) > 0 { snapshot.loadAverage = load[0] }
        snapshot.thermal = Thermal(info.thermalState)
        snapshot.lowPowerMode = info.isLowPowerModeEnabled
        snapshot.uptime = info.systemUptime
        snapshot.disk = DiskStatus.current()
        if let ps = shell.run(URL(fileURLWithPath: "/bin/ps"), ["-Ao", "pid=,pcpu=,rss=,comm="], 10), ps.status == 0 {
            snapshot.apps = Self.parseProcesses(ps.output)
        }
    }

    /// Yavaş değişen ölçümler (batarya, açılış öğeleri, güncellemeler).
    public func slow(into snapshot: inout PerformanceSnapshot) {
        snapshot.battery = battery()
        snapshot.startupItems = startupItems()
        snapshot.pendingUpdates = Self.pendingUpdates(plist: softwareUpdatePlist)
    }

    public func snapshot(cpu: CPUSampler) -> PerformanceSnapshot {
        var s = PerformanceSnapshot()
        slow(into: &s)
        live(cpu: cpu, into: &s)
        return s
    }

    // MARK: Bellek

    static func memory() -> MemoryStatus? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let page = Int64(sysconf(_SC_PAGESIZE))
        let app = (Int64(stats.internal_page_count) - Int64(stats.purgeable_count)) * page
        let wired = Int64(stats.wire_count) * page
        let compressed = Int64(stats.compressor_page_count) * page
        let cached = (Int64(stats.external_page_count) + Int64(stats.purgeable_count)) * page

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        let swapUsed = sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 ? Int64(swap.xsu_used) : 0

        var level: Int32 = 1
        var levelSize = MemoryLayout<Int32>.size
        _ = sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &levelSize, nil, 0)

        return MemoryStatus(
            total: Int64(ProcessInfo.processInfo.physicalMemory),
            used: app + wired + compressed, app: app, wired: wired, compressed: compressed,
            cached: cached, swapUsed: swapUsed, pressure: MemoryPressure(rawValue: Int(level)) ?? .normal
        )
    }

    // MARK: Süreçler

    /// `ps -Ao pid=,pcpu=,rss=,comm=` çıktısını uygulama bazında toplar (en çok bellek kullanan önce).
    static func parseProcesses(_ output: String) -> [AppUsage] {
        var byKey: [String: AppUsage] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count == 4, let cpu = Double(parts[1]), let rssKB = Int64(parts[2]) else { continue }
            let path = String(parts[3])
            let bundle = outermostApp(in: path)
            let key = bundle ?? (path as NSString).lastPathComponent
            let name = bundle.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? key
            var entry = byKey[key] ?? AppUsage(key: key, name: name, bundlePath: bundle, cpuPercent: 0, memoryBytes: 0, processCount: 0)
            entry.cpuPercent += cpu
            entry.memoryBytes += rssKB * 1024
            entry.processCount += 1
            byKey[key] = entry
        }
        return byKey.values.sorted { $0.memoryBytes > $1.memoryBytes }
    }

    static func outermostApp(in path: String) -> String? {
        guard let range = path.range(of: ".app/") ?? (path.hasSuffix(".app") ? path.range(of: ".app", options: .backwards) : nil)
        else { return nil }
        return String(path[..<range.lowerBound]) + ".app"
    }

    // MARK: Batarya

    func battery() -> BatteryStatus? {
        guard let io = shell.run(URL(fileURLWithPath: "/usr/sbin/ioreg"), ["-rn", "AppleSmartBattery"], 10),
              var status = Self.parseIORegBattery(io.output) else { return nil }
        // macOS'un Ayarlar'da gösterdiği kapasite ve durum system_profiler'dan gelir.
        if let sp = shell.run(URL(fileURLWithPath: "/usr/sbin/system_profiler"), ["SPPowerDataType"], 20) {
            let parsed = Self.parseSystemProfilerBattery(sp.output)
            if let percent = parsed.maxCapacity { status.maxCapacityPercent = percent }
            status.condition = parsed.condition
        }
        return status
    }

    static func parseIORegBattery(_ output: String) -> BatteryStatus? {
        func value(_ key: String) -> Int? {
            guard let line = output.split(separator: "\n").first(where: { $0.contains("\"\(key)\" = ") }),
                  let raw = line.split(separator: "=").last else { return nil }
            return Int(raw.trimmingCharacters(in: .whitespaces))
        }
        guard let cycles = value("CycleCount"), let design = value("DesignCapacity"), design > 0,
              let nominal = value("NominalChargeCapacity") ?? value("AppleRawMaxCapacity") else { return nil }
        return BatteryStatus(cycleCount: cycles, maxCapacityPercent: Int((Double(nominal) / Double(design) * 100).rounded()),
                             condition: nil)
    }

    static func parseSystemProfilerBattery(_ output: String) -> (maxCapacity: Int?, condition: String?) {
        var capacity: Int?, condition: String?
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            if parts[0] == "Maximum Capacity" { capacity = Int(parts[1].filter(\.isNumber)) }
            if parts[0] == "Condition" { condition = parts[1] }
        }
        return (capacity, condition)
    }

    // MARK: Açılışta başlayanlar

    func startupItems() -> [StartupItem] {
        let disabled = Self.parseDisabled(
            [shell.run(URL(fileURLWithPath: "/bin/launchctl"), ["print-disabled", "gui/\(getuid())"], 10)?.output,
             shell.run(URL(fileURLWithPath: "/bin/launchctl"), ["print-disabled", "system"], 10)?.output]
                .compactMap { $0 }.joined(separator: "\n"))
        let fm = FileManager.default
        var items: [StartupItem] = []
        for (dir, scope) in launchDirectories {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for file in files where file.pathExtension == "plist" {
                let plist = (try? Data(contentsOf: file))
                    .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] } ?? [:]
                let label = plist["Label"] as? String ?? file.deletingPathExtension().lastPathComponent
                let program = plist["Program"] as? String ?? (plist["ProgramArguments"] as? [String])?.first
                let orphan = program.map { $0.hasPrefix("/") && !fm.fileExists(atPath: $0) } ?? false
                let off = disabled.contains(label) || (plist["Disabled"] as? Bool ?? false)
                items.append(StartupItem(label: label, plistPath: file.path, programPath: program,
                                         scope: scope, isOrphan: orphan, isDisabled: off))
            }
        }
        return items.sorted { ($0.scope.rawValue, $0.label) < ($1.scope.rawValue, $1.label) }
    }

    /// `launchctl print-disabled` çıktısından devre dışı etiketleri.
    static func parseDisabled(_ output: String) -> Set<String> {
        var result: Set<String> = []
        for line in output.split(separator: "\n") where line.contains("=> disabled") || line.contains("=> true") {
            let parts = line.components(separatedBy: "\"")
            if parts.count >= 3, !parts[1].isEmpty { result.insert(parts[1]) }
        }
        return result
    }

    // MARK: Güncellemeler

    static func pendingUpdates(plist: URL) -> [String] {
        guard let data = try? Data(contentsOf: plist),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let list = dict["RecommendedUpdates"] as? [[String: Any]] else { return [] }
        return list.compactMap { $0["Display Name"] as? String }
    }
}
