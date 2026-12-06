import Foundation

/// Kurulu uygulamaların bundle kimlikleri.
public enum InstalledApps {
    public static let defaultDirectories: [URL] = [
        "/Applications", "/System/Applications", "/System/Library/CoreServices",
        NSHomeDirectory() + "/Applications",
    ].map { URL(fileURLWithPath: $0) }

    /// Klasörlerdeki `.app` paketlerinin kimliklerini (küçük harfle) toplar; alt klasörlere iki seviye iner.
    public static func bundleIDs(in directories: [URL]) -> Set<String> {
        var ids = Set<String>()
        func visit(_ dir: URL, depth: Int) {
            guard depth >= 0,
                  let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            else { return }
            for item in items {
                if item.pathExtension == "app" {
                    let plist = item.appendingPathComponent("Contents/Info.plist")
                    if let data = try? Data(contentsOf: plist),
                       let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                       let id = info["CFBundleIdentifier"] as? String {
                        ids.insert(id.lowercased())
                    }
                } else if (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    visit(item, depth: depth - 1)
                }
            }
        }
        directories.forEach { visit($0, depth: 2) }
        return ids
    }
}

extension DiskScanner {
    /// Uygulamaların veri bıraktığı, adı bundle kimliği olan klasörler.
    static let leftoverLocations = [
        "Library/Application Support", "Library/Containers", "Library/Group Containers",
        "Library/Caches", "Library/HTTPStorages", "Library/WebKit", "Library/Saved Application State",
        "Library/Preferences", "Library/Application Scripts",
    ]

    /// "UBF8T346G9.com.vendor.app.plist" → "com.vendor.app"
    static func bundleID(fromItemName name: String) -> String? {
        var id = name
        for suffix in [".plist", ".savedState", ".binarycookies"] where id.hasSuffix(suffix) {
            id = String(id.dropLast(suffix.count))
        }
        var parts = id.split(separator: ".").map(String.init)
        // Group Containers önüne 10 karakterlik takım kimliği gelir.
        if let first = parts.first, first.count == 10, first.allSatisfy({ $0.isUppercase || $0.isNumber }) {
            parts.removeFirst()
        }
        if parts.first == "group" { parts.removeFirst() }
        let tlds: Set<String> = ["com", "org", "io", "net", "ai", "app", "dev", "co", "me", "us", "de", "tr", "ru"]
        guard parts.count >= 3, let tld = parts.first?.lowercased(), tlds.contains(tld) else { return nil }
        let normalized = parts.joined(separator: ".").lowercased()
        return normalized.hasPrefix("com.apple.") ? nil : normalized
    }

    /// Kimlik kurulu bir uygulamanın kendisi, yardımcısı ya da üst kimliği mi?
    static func belongsToInstalled(_ id: String, installed: Set<String>) -> Bool {
        installed.contains { app in id == app || id.hasPrefix(app + ".") || app.hasPrefix(id + ".") }
    }

    /// Kurulu uygulaması olmayan ve bir süredir dokunulmamış veri klasörleri, kimliğe göre gruplanmış.
    func leftoverItems() -> [CleanItem] {
        let installed = installedAppIDs
        let quietSince = options.now.addingTimeInterval(-Double(options.leftoverQuietDays) * 86_400)
        var groups: [String: [URL]] = [:]

        for location in Self.leftoverLocations {
            for item in children(at(location)) {
                guard let id = Self.bundleID(fromItemName: item.lastPathComponent),
                      !Self.belongsToInstalled(id, installed: installed),
                      appName(id) == nil else { continue }
                groups[id, default: []].append(item)
            }
        }

        return groups.compactMap { id, urls in
            // Yakın zamanda değişen bir şey varsa bir şey hâlâ kullanıyordur: dokunma.
            guard !urls.contains(where: { Self.modified($0, after: quietSince) }) else { return nil }
            let bytes = urls.reduce(Int64(0)) { $0 + DiskSize.allocated($1) }
            guard bytes >= options.minimumBytes else { return nil }
            return CleanItem(
                id: "artık:" + id,
                title: Self.prettify(id),
                detail: "\(id) kimlikli kurulu bir uygulama bulunamadı ve \(options.leftoverQuietDays) gündür dokunulmamış (\(urls.count) klasör/dosya). Uygulama yeniden kurulursa ayarları sıfırdan başlar.",
                category: .leftovers, risk: .caution, bytes: bytes,
                action: .remove(urls)
            )
        }
    }

    /// Var olmayan bir programı başlatmaya çalışan oturum açılış öğeleri.
    func orphanLaunchAgentItems() -> [CleanItem] {
        children(at("Library/LaunchAgents")).compactMap { plist in
            guard plist.pathExtension == "plist",
                  let data = try? Data(contentsOf: plist),
                  let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { return nil }
            let program = (info["Program"] as? String) ?? (info["ProgramArguments"] as? [String])?.first
            guard let program, program.hasPrefix("/"),
                  !FileManager.default.fileExists(atPath: program) else { return nil }
            let label = info["Label"] as? String ?? plist.deletingPathExtension().lastPathComponent
            return CleanItem(
                id: plist.path,
                title: "Sahipsiz başlangıç öğesi: \(label)",
                detail: "Her oturum açılışında artık var olmayan bir programı başlatmaya çalışıyor: \(program). Kaydı silmek zararsızdır; etkisi bir sonraki oturumda görülür.",
                category: .leftovers, risk: .safe, bytes: DiskSize.allocated(plist),
                action: .remove([plist])
            )
        }
    }

    /// Klasör ya da içindeki herhangi bir dosya verilen tarihten sonra değişmiş mi? İlk bulguda durur.
    static func modified(_ url: URL, after date: Date) -> Bool {
        let key: Set<URLResourceKey> = [.contentModificationDateKey]
        if let d = try? url.resourceValues(forKeys: key).contentModificationDate, d > date { return true }
        guard let walker = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: Array(key), options: [], errorHandler: { _, _ in true }
        ) else { return false }
        for case let file as URL in walker {
            if let d = try? file.resourceValues(forKeys: key).contentModificationDate, d > date { return true }
        }
        return false
    }
}
