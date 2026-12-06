import Foundation

public struct ScanOptions: Sendable {
    /// Bundan küçük önbellekler listelenmez.
    public var minimumBytes: Int64
    /// İndirilenler'de bu kadar günden eski kurulum dosyaları önerilir.
    public var installerAgeDays: Int
    /// Kurulu uygulaması olmayan veri bu kadar gün dokunulmamışsa "artık" sayılır.
    public var leftoverQuietDays: Int
    /// Proje bu kadar gün değişmemişse bağımlılık klasörleri önerilir.
    public var staleProjectDays: Int
    public var now: Date

    public init(
        minimumBytes: Int64 = 10_000_000, installerAgeDays: Int = 7, leftoverQuietDays: Int = 30,
        staleProjectDays: Int = 60, now: Date = Date()
    ) {
        self.minimumBytes = minimumBytes
        self.installerAgeDays = installerAgeDays
        self.leftoverQuietDays = leftoverQuietDays
        self.staleProjectDays = staleProjectDays
        self.now = now
    }
}

/// Ev klasörünü genel kurallarla tarar ve silinebilecek öğeleri listeler.
/// Hiçbir şeyi silmez.
public struct DiskScanner: Sendable {
    public let home: URL
    public let options: ScanOptions
    /// Bundle kimliğinden uygulama adı bulur (ör. "com.example.app" → "Example").
    public let appName: @Sendable (String) -> String?
    public let shell: Shell
    public let dockerCandidates: [URL]
    /// Simülatörler için; yoksa o bölüm atlanır.
    public let xcrun: URL?
    public let git: URL
    /// Kurulu uygulamaların kimlikleri (artık tespiti için).
    public let installedAppIDs: Set<String>

    public init(
        home: URL,
        options: ScanOptions = ScanOptions(),
        appName: @escaping @Sendable (String) -> String? = { _ in nil },
        shell: Shell = .system,
        dockerCandidates: [URL]? = nil,
        appDirectories: [URL] = InstalledApps.defaultDirectories,
        xcrun: URL? = URL(fileURLWithPath: "/usr/bin/xcrun"),
        git: URL = URL(fileURLWithPath: "/usr/bin/git")
    ) {
        self.home = home
        self.options = options
        self.appName = appName
        self.shell = shell
        self.xcrun = xcrun
        self.git = git
        self.installedAppIDs = InstalledApps.bundleIDs(in: appDirectories)
        self.dockerCandidates = dockerCandidates ?? [
            "/usr/local/bin/docker",
            "/opt/homebrew/bin/docker",
            "/Applications/Docker.app/Contents/Resources/bin/docker",
            home.appendingPathComponent(".docker/bin/docker").path,
        ].map { URL(fileURLWithPath: $0) }
    }

    public func scan() -> [CleanItem] {
        let all = packageCaches() + appCaches() + appDataCaches() + developerItems() + simulatorItems()
            + dockerItems() + leftoverItems() + orphanLaunchAgentItems() + projectDependencyItems()
            + logItems() + oldInstallers() + trashItems()
        return all.sorted {
            $0.category != $1.category ? $0.category < $1.category : $0.bytes > $1.bytes
        }
    }

    // MARK: - Kurallar

    struct Known: Sendable {
        let path: String
        let title: String
        let risk: Risk
        let detail: String
    }

    static let packageCacheList: [Known] = [
        Known(path: "Library/Caches/Homebrew", title: "Homebrew indirmeleri", risk: .safe,
              detail: "Eski paket arşivleri. Gerekirse brew yeniden indirir."),
        Known(path: ".npm/_cacache", title: "npm önbelleği", risk: .safe,
              detail: "Bir sonraki npm install sırasında yeniden indirilir."),
        Known(path: ".cache/uv", title: "uv (Python) önbelleği", risk: .safe,
              detail: "Bir sonraki uv sync sırasında yeniden indirilir."),
        Known(path: "Library/Caches/pip", title: "pip önbelleği", risk: .safe,
              detail: "Bir sonraki pip install sırasında yeniden indirilir."),
        Known(path: "Library/Caches/Yarn", title: "Yarn önbelleği", risk: .safe,
              detail: "Bir sonraki yarn install sırasında yeniden indirilir."),
        Known(path: "Library/Caches/CocoaPods", title: "CocoaPods önbelleği", risk: .safe,
              detail: "Bir sonraki pod install sırasında yeniden indirilir."),
        Known(path: "Library/Caches/go-build", title: "Go derleme önbelleği", risk: .safe,
              detail: "Bir sonraki go build sırasında yeniden oluşturulur."),
        Known(path: ".gradle/caches", title: "Gradle önbelleği", risk: .safe,
              detail: "Bir sonraki derlemede yeniden indirilir."),
        Known(path: "Library/pnpm/store", title: "pnpm deposu", risk: .caution,
              detail: "Projeler bir sonraki pnpm install sırasında paketleri yeniden indirir."),
        Known(path: "Library/Caches/ms-playwright", title: "Playwright tarayıcıları", risk: .caution,
              detail: "Testler için tarayıcıların yeniden kurulması gerekir (npx playwright install)."),
        Known(path: "Library/Caches/ms-playwright-go", title: "Playwright (Go) tarayıcıları", risk: .caution,
              detail: "Testler için tarayıcıların yeniden kurulması gerekir."),
        Known(path: ".cache/huggingface", title: "Hugging Face modelleri", risk: .caution,
              detail: "İndirilmiş yapay zekâ modelleri. Yeniden indirmek uzun sürebilir."),
    ]

    /// Paket önbelleği olarak ayrıca listelendiği için uygulama önbelleklerinde tekrar gösterilmeyenler.
    static let packageNamesInLibraryCaches: Set<String> = Set(packageCacheList.compactMap {
        let prefix = "Library/Caches/"
        guard $0.path.hasPrefix(prefix) else { return nil }
        return String($0.path.dropFirst(prefix.count))
    })

    func packageCaches() -> [CleanItem] {
        Self.packageCacheList.compactMap { known($0, category: .packageCaches) }
    }

    func appCaches() -> [CleanItem] {
        children(at("Library/Caches")).compactMap { dir in
            let name = dir.lastPathComponent
            guard isRealDirectory(dir),
                  !Self.packageNamesInLibraryCaches.contains(name),
                  !Self.isSystemCache(name) else { return nil }
            let bytes = DiskSize.allocated(dir)
            guard bytes >= options.minimumBytes else { return nil }
            return CleanItem(
                id: dir.path,
                title: displayName(name),
                detail: "Uygulama önbelleği, gerektiğinde yeniden oluşturulur. Uygulama açıksa yeniden başlatın.",
                category: .appCaches, risk: .safe, bytes: bytes,
                action: .removeContents([dir])
            )
        }
    }

    /// macOS'un kendi önbellekleri: çoğu korumalıdır, silmek iCloud gibi servisleri bozabilir.
    static func isSystemCache(_ name: String) -> Bool {
        if name.hasPrefix("com.apple.dt.") { return false } // Xcode
        if name.hasPrefix("com.apple.") { return true }
        return ["CloudKit", "FamilyCircle", "GeoServices", "PassKit", "SiriTTS"].contains(name)
    }

    /// Electron/Chromium tabanlı uygulamaların Application Support içindeki önbellek klasörleri.
    static let embeddedCacheFolders = [
        "Cache", "Code Cache", "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache", "Service Worker/CacheStorage",
    ]

    func appDataCaches() -> [CleanItem] {
        children(at("Library/Application Support")).compactMap { app in
            guard isRealDirectory(app) else { return nil }
            let dirs = Self.embeddedCacheFolders
                .map { app.appendingPathComponent($0, isDirectory: true) }
                .filter(isRealDirectory)
            guard !dirs.isEmpty else { return nil }
            let bytes = dirs.reduce(Int64(0)) { $0 + DiskSize.allocated($1) }
            guard bytes >= options.minimumBytes else { return nil }
            let names = dirs.map(\.lastPathComponent).joined(separator: ", ")
            return CleanItem(
                id: app.path + "#önbellek",
                title: displayName(app.lastPathComponent),
                detail: "Uygulamanın kendi önbellek klasörleri (\(names)). Ayarlar ve oturumlar silinmez; uygulamayı yeniden başlatın.",
                category: .appDataCaches, risk: .safe, bytes: bytes,
                action: .removeContents(dirs)
            )
        }
    }

    static let developerList: [Known] = [
        Known(path: "Library/Developer/Xcode/DerivedData", title: "Xcode derleme çıktıları (DerivedData)", risk: .safe,
              detail: "Projeler bir sonraki açılışta yeniden derlenir."),
        Known(path: "Library/Developer/CoreSimulator/Caches", title: "Simülatör önbellekleri", risk: .safe,
              detail: "Simülatör gerektiğinde yeniden oluşturur."),
        Known(path: "Library/Developer/Xcode/Archives", title: "Xcode arşivleri", risk: .caution,
              detail: "Yayınlanmış sürümlerin arşivleri ve hata ayıklama sembolleri. Çökme raporlarını okumak için gerekebilir."),
    ]

    func developerItems() -> [CleanItem] {
        var items = Self.developerList.compactMap { known($0, category: .developer) }
        for platform in ["iOS", "watchOS", "tvOS", "visionOS"] {
            for version in children(at("Library/Developer/Xcode/\(platform) DeviceSupport")) where isRealDirectory(version) {
                let bytes = DiskSize.allocated(version)
                guard bytes >= options.minimumBytes else { continue }
                let modified = (try? version.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                let when = modified.map { " Son kullanım: \($0.formatted(date: .abbreviated, time: .omitted))." } ?? ""
                items.append(CleanItem(
                    id: version.path,
                    title: "\(platform) cihaz desteği: \(version.lastPathComponent)",
                    detail: "Bu cihaz Xcode'a yeniden bağlanırsa tekrar indirilir.\(when)",
                    category: .developer, risk: .caution, bytes: bytes,
                    action: .remove([version])
                ))
            }
        }
        return items
    }

    func logItems() -> [CleanItem] {
        [Known(path: "Library/Logs", title: "Uygulama günlükleri", risk: .safe,
               detail: "Uygulamaların kayıt dosyaları ve eski çökme raporları.")]
            .compactMap { known($0, category: .logs) }
    }

    static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "iso", "xip"]

    func oldInstallers() -> [CleanItem] {
        let cutoff = options.now.addingTimeInterval(-Double(options.installerAgeDays) * 86_400)
        return children(at("Downloads")).compactMap { file in
            guard Self.installerExtensions.contains(file.pathExtension.lowercased()),
                  let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .isSymbolicLinkKey]),
                  values.isSymbolicLink != true,
                  let modified = values.contentModificationDate, modified < cutoff else { return nil }
            let bytes = DiskSize.allocated(file)
            guard bytes > 0 else { return nil }
            let days = Int(options.now.timeIntervalSince(modified) / 86_400)
            return CleanItem(
                id: file.path,
                title: file.lastPathComponent,
                detail: "Kurulum dosyası, \(days) gün önce indirildi. Çöp Kutusu'na taşınır; yer, Çöp Kutusu boşaltılınca açılır.",
                category: .downloads, risk: .caution, bytes: bytes,
                action: .moveToTrash([file])
            )
        }
    }

    func trashItems() -> [CleanItem] {
        let trash = at(".Trash")
        // Tam Disk Erişimi yoksa okunamaz; o zaman sessizce atlanır.
        guard let contents = try? FileManager.default.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil),
              !contents.isEmpty else { return [] }
        let bytes = contents.reduce(Int64(0)) { $0 + DiskSize.allocated($1) }
        guard bytes > 0 else { return [] }
        return [CleanItem(
            id: trash.path,
            title: "Çöp Kutusunu boşalt (\(contents.count) öğe)",
            detail: "Çöp Kutusu'ndaki her şey kalıcı olarak silinir.",
            category: .trash, risk: .caution, bytes: bytes,
            action: .removeContents([trash])
        )]
    }

    func dockerItems() -> [CleanItem] {
        guard let docker = dockerCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }),
              let result = shell.run(docker, ["system", "df", "--format", "{{json .}}"], 15),
              result.status == 0 else { return [] }
        let reclaimable = DockerDiskUsage.parse(result.output)
        let note = " Docker, boşalan alanı Mac'e zamanla geri verir."

        let rules: [(type: String, id: String, title: String, risk: Risk, detail: String, args: [String])] = [
            ("Build Cache", "docker:build-cache", "Docker build önbelleği", .safe,
             "Derleme ara katmanları. Sonraki derleme biraz daha uzun sürer.", ["builder", "prune", "-af"]),
            ("Images", "docker:images", "Kullanılmayan Docker image'ları", .caution,
             "Hiçbir container'ın kullanmadığı image'lar. Gerekirse yeniden indirilir.", ["image", "prune", "-af"]),
            ("Containers", "docker:containers", "Durdurulmuş Docker container'ları", .caution,
             "Container içinde (volume'a yazılmamış) duran veriler, ör. veritabanları, kalıcı olarak silinir.",
             ["container", "prune", "-f"]),
            ("Local Volumes", "docker:volumes", "Kullanılmayan Docker volume'ları", .caution,
             "Hiçbir container'a bağlı olmayan volume'lardaki veriler kalıcı olarak silinir.", ["volume", "prune", "-af"]),
        ]
        return rules.compactMap { rule in
            guard let bytes = reclaimable[rule.type], bytes >= options.minimumBytes else { return nil }
            return CleanItem(
                id: rule.id, title: rule.title, detail: rule.detail + note,
                category: .docker, risk: rule.risk, bytes: bytes,
                action: .command(executable: docker, arguments: rule.args)
            )
        }
    }

    // MARK: - Yardımcılar

    private func known(_ k: Known, category: Category) -> CleanItem? {
        let dir = at(k.path)
        guard isRealDirectory(dir) else { return nil }
        let bytes = DiskSize.allocated(dir)
        guard bytes >= options.minimumBytes else { return nil }
        return CleanItem(id: dir.path, title: k.title, detail: k.detail, category: category,
                         risk: k.risk, bytes: bytes, action: .removeContents([dir]))
    }

    func at(_ relative: String) -> URL {
        home.appendingPathComponent(relative, isDirectory: true)
    }

    func children(_ dir: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
    }

    private func isRealDirectory(_ url: URL) -> Bool {
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return v?.isDirectory == true && v?.isSymbolicLink != true
    }

    private func displayName(_ folder: String) -> String {
        appName(folder) ?? Self.prettify(folder)
    }

    /// Ters alan adı biçimindeki klasörleri okunur hale getirir:
    /// "com.example.music-player" → "Example Music-player". Diğer adlar (ör. "tool-2.5.0") olduğu gibi kalır.
    public static func prettify(_ name: String) -> String {
        let prefixes: Set<String> = ["com", "org", "io", "net", "app", "co", "dev"]
        let parts = name.split(separator: ".").map(String.init)
        guard parts.count >= 2, prefixes.contains(parts[0].lowercased()) else { return name }
        var words: [String] = []
        for part in parts.dropFirst() where words.last?.lowercased() != part.lowercased() {
            words.append(part.prefix(1).uppercased() + part.dropFirst())
        }
        return words.joined(separator: " ")
    }
}

/// `docker system df --format '{{json .}}'` çıktısını okur.
public enum DockerDiskUsage {
    /// Tür → geri kazanılabilir bayt.
    public static func parse(_ output: String) -> [String: Int64] {
        var result: [String: Int64] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            guard let data = line.data(using: .utf8),
                  let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = row["Type"] as? String,
                  let reclaimable = row["Reclaimable"] as? String,
                  let bytes = bytes(reclaimable) else { continue }
            result[type] = bytes
        }
        return result
    }

    /// "1.573GB", "734.7MB (38%)", "0B" → bayt (Docker ondalık birim kullanır).
    public static func bytes(_ text: String) -> Int64? {
        let token = text.split(separator: " ").first.map(String.init) ?? ""
        let digits = token.prefix { $0.isNumber || $0 == "." }
        guard let value = Double(digits) else { return nil }
        let units: [String: Double] = ["B": 1, "kB": 1e3, "KB": 1e3, "MB": 1e6, "GB": 1e9, "TB": 1e12]
        guard let multiplier = units[String(token.dropFirst(digits.count))] else { return nil }
        return Int64(value * multiplier)
    }
}
