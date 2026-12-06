import Foundation

/// `xcrun simctl` çıktılarını okur.
public enum SimulatorInventory {
    public struct Runtime: Sendable, Equatable {
        public let identifier: String
        public let name: String
        public let bytes: Int64
        public let lastUsed: Date?
        public let deletable: Bool
    }

    public struct UnavailableDevices: Sendable, Equatable {
        public let count: Int
        public let bytes: Int64
    }

    /// `xcrun simctl runtime list -j`
    public static func runtimes(json: String) -> [Runtime] {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { return [] }
        let iso = ISO8601DateFormatter()
        return root.values.compactMap { r in
            guard let id = r["identifier"] as? String else { return nil }
            let platform = (r["platformIdentifier"] as? String ?? "")
                .replacingOccurrences(of: "com.apple.platform.", with: "")
                .replacingOccurrences(of: "simulator", with: "")
            let label = ["iphone": "iOS", "appletv": "tvOS", "watch": "watchOS", "xr": "visionOS"][platform] ?? platform
            let version = r["version"] as? String ?? "?"
            return Runtime(
                identifier: id,
                name: "\(label) \(version)",
                bytes: (r["sizeBytes"] as? NSNumber)?.int64Value ?? 0,
                lastUsed: (r["lastUsedAt"] as? String).flatMap { iso.date(from: $0) },
                deletable: r["deletable"] as? Bool ?? false
            )
        }.sorted { $0.name < $1.name }
    }

    /// `xcrun simctl list devices -j`: sürümü silinmiş, artık açılamayan cihazlar.
    public static func unavailableDevices(json: String) -> UnavailableDevices {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let devices = root["devices"] as? [String: [[String: Any]]] else { return .init(count: 0, bytes: 0) }
        let dead = devices.values.flatMap { $0 }.filter { ($0["isAvailable"] as? Bool) == false }
        let bytes = dead.reduce(Int64(0)) { $0 + ((($1["dataPathSize"] as? NSNumber)?.int64Value) ?? 0) }
        return .init(count: dead.count, bytes: bytes)
    }
}

extension DiskScanner {
    func simulatorItems() -> [CleanItem] {
        guard let xcrun, FileManager.default.isExecutableFile(atPath: xcrun.path) else { return [] }
        var items: [CleanItem] = []

        if let r = shell.run(xcrun, ["simctl", "runtime", "list", "-j"], 30), r.status == 0 {
            for runtime in SimulatorInventory.runtimes(json: r.output) where runtime.deletable {
                let when = runtime.lastUsed.map { "Son kullanım: \($0.formatted(date: .abbreviated, time: .omitted))." }
                    ?? "Hiç kullanılmamış."
                items.append(CleanItem(
                    id: "simülatör:" + runtime.identifier,
                    title: "\(runtime.name) simülatörü",
                    detail: "\(when) Bu sürümdeki simülatör cihazları ve içlerine kurulu uygulamalar da gider. Gerekirse Xcode yeniden indirir.",
                    category: .simulators, risk: .caution, bytes: runtime.bytes,
                    action: .command(executable: xcrun, arguments: ["simctl", "runtime", "delete", runtime.identifier])
                ))
            }
        }

        if let r = shell.run(xcrun, ["simctl", "list", "devices", "-j"], 30), r.status == 0 {
            let dead = SimulatorInventory.unavailableDevices(json: r.output)
            if dead.count > 0 {
                items.append(CleanItem(
                    id: "simülatör:kullanılamayan-cihazlar",
                    title: "Kullanılamayan simülatör cihazları (\(dead.count))",
                    detail: "Sürümü silinmiş, artık açılamayan simülatör cihazları. Silmek zararsızdır.",
                    category: .simulators, risk: .safe, bytes: dead.bytes,
                    action: .command(executable: xcrun, arguments: ["simctl", "delete", "unavailable"])
                ))
            }
        }
        return items
    }
}
