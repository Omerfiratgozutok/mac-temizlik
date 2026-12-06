import Foundation
import Testing
@testable import TemizlikCore

/// Her test kendi geçici ev klasöründe çalışır; gerçek diske dokunulmaz.
final class FakeHome {
    let url: URL
    let outside: URL

    init() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("mac-temizlik-test-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        url = base.appendingPathComponent("home")
        outside = base.appendingPathComponent("disarisi")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    @discardableResult
    func file(_ relative: String, bytes: Int = 8_192, modified: Date? = nil, in root: URL? = nil) throws -> URL {
        let target = (root ?? url).appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 7, count: bytes).write(to: target)
        if let modified {
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: target.path)
        }
        return target
    }

    func dir(_ relative: String) throws -> URL {
        let target = url.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        return target
    }

    func link(_ relative: String, to destination: URL) throws -> URL {
        let target = url.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: destination)
        return target
    }

    func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func scanner(docker: Shell? = nil, dockerPath: URL? = nil, now: Date = Date(), xcrun: URL? = nil) -> DiskScanner {
        DiskScanner(
            home: url,
            options: ScanOptions(minimumBytes: 1, installerAgeDays: 7, now: now),
            appName: { $0 == "com.example.player" ? "Player" : nil },
            shell: docker ?? Shell { _, _, _ in nil },
            dockerCandidates: dockerPath.map { [$0] } ?? [],
            appDirectories: [url.appendingPathComponent("Applications")],
            xcrun: xcrun
        )
    }

    /// Sahte bir .app paketi kurar.
    func installApp(_ name: String, id: String) throws {
        let plist = url.appendingPathComponent("Applications/\(name).app/Contents/Info.plist")
        try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0)
        try data.write(to: plist)
    }

    /// Bir klasördeki her şeyin tarihini geriye alır.
    func age(_ relative: String, days: Double) throws {
        let root = url.appendingPathComponent(relative)
        let date = Date().addingTimeInterval(-days * 86_400)
        var all = [root]
        if let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) {
            for case let u as URL in walker { all.append(u) }
        }
        for u in all.reversed() {
            try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: u.path)
        }
    }

    func cleaner(shell: Shell = Shell { _, _, _ in nil }, trash: @escaping @Sendable (URL) throws -> Void = { _ in }) -> Cleaner {
        Cleaner(home: url, shell: shell, trash: trash)
    }
}

// MARK: - Güvenlik

@Suite struct GuvenlikTestleri {
    @Test func evKlasoruVeAnaKlasorlerReddedilir() throws {
        let home = try FakeHome()
        let safety = SafetyGuard(home: home.url)
        for relative in ["", "Documents", "Desktop", "Downloads", "Library", "Library/Caches", "Library/Application Support"] {
            #expect(throws: SafetyGuard.Violation.self) { try safety.checkContainer(home.url.appendingPathComponent(relative)) }
            #expect(throws: SafetyGuard.Violation.self) { try safety.checkItem(home.url.appendingPathComponent(relative)) }
        }
    }

    @Test func evDisiYollarReddedilir() throws {
        let home = try FakeHome()
        let safety = SafetyGuard(home: home.url)
        #expect(throws: SafetyGuard.Violation.self) { try safety.checkItem(home.outside.appendingPathComponent("x")) }
        #expect(throws: SafetyGuard.Violation.self) { try safety.checkItem(URL(fileURLWithPath: "/usr/bin")) }
        // ".." ile dışarı ya da korunan klasöre kaçış
        let escape = home.url.appendingPathComponent("Library/Caches/../../Documents")
        #expect(throws: SafetyGuard.Violation.self) { try safety.checkItem(escape) }
        let escapeOut = home.url.appendingPathComponent("Library/../../disarisi/x")
        #expect(throws: SafetyGuard.Violation.self) { try safety.checkItem(escapeOut) }
    }

    @Test func baglantiUzerindenDisariCikilamaz() throws {
        let home = try FakeHome()
        let safety = SafetyGuard(home: home.url)
        let link = try home.link("Library/Caches/kacak", to: home.outside)
        #expect(throws: SafetyGuard.Violation.symbolicLink(link.path)) { try safety.checkContainer(link) }
        // Bağlantının altındaki bir öğe aslında ev dışında
        #expect(throws: SafetyGuard.Violation.self) { try safety.checkItem(link.appendingPathComponent("dosya")) }
    }

    @Test func normalOnbellekKabulEdilir() throws {
        let home = try FakeHome()
        let safety = SafetyGuard(home: home.url)
        let cache = try home.dir("Library/Caches/com.example.app")
        try safety.checkContainer(cache)
        try safety.checkContainer(try home.dir(".Trash"))
        try safety.checkItem(home.url.appendingPathComponent("Downloads/kurulum.dmg"))
    }
}

// MARK: - Tarama

@Suite struct TaramaTestleri {
    @Test func uygulamaVePaketOnbellekleriAyriVeTekrarsiz() throws {
        let home = try FakeHome()
        try home.file("Library/Caches/com.example.player/a.bin")
        try home.file("Library/Caches/com.other.tool/b.bin")
        try home.file("Library/Caches/pip/c.bin")
        try home.file(".npm/_cacache/d.bin")

        let items = home.scanner().scan()
        let pip = items.filter { $0.id.hasSuffix("Library/Caches/pip") }
        #expect(pip.count == 1)
        #expect(pip.first?.category == .packageCaches)
        #expect(items.contains { $0.title == "npm önbelleği" && $0.risk == .safe })

        let appCaches = items.filter { $0.category == .appCaches }
        #expect(Set(appCaches.map(\.title)) == ["Player", "Other Tool"])
        #expect(appCaches.allSatisfy { $0.risk == .safe })
    }

    @Test func sistemOnbellekleriAtlanirXcodeKalir() throws {
        let home = try FakeHome()
        try home.file("Library/Caches/com.apple.bird/x")
        try home.file("Library/Caches/CloudKit/x")
        try home.file("Library/Caches/com.apple.dt.Xcode/x")
        let titles = home.scanner().scan().map(\.id)
        #expect(!titles.contains { $0.hasSuffix("com.apple.bird") })
        #expect(!titles.contains { $0.hasSuffix("CloudKit") })
        #expect(titles.contains { $0.hasSuffix("com.apple.dt.Xcode") })
    }

    @Test func uygulamaIciOnbelleklerToplanirAyarlarDahilEdilmez() throws {
        let home = try FakeHome()
        try home.file("Library/Application Support/Editor/Cache/a", bytes: 1_000)
        try home.file("Library/Application Support/Editor/Code Cache/b", bytes: 1_000)
        try home.file("Library/Application Support/Editor/settings.json", bytes: 50_000)
        try home.file("Library/Application Support/Notes/notes.db", bytes: 50_000)

        let items = home.scanner().scan().filter { $0.category == .appDataCaches }
        #expect(items.count == 1)
        let editor = try #require(items.first)
        #expect(editor.title == "Editor")
        #expect(editor.action.urls.map(\.lastPathComponent).sorted() == ["Cache", "Code Cache"])
        #expect(editor.bytes < 50_000)
    }

    @Test func yalnizcaEskiKurulumDosyalariOnerilir() throws {
        let home = try FakeHome()
        let now = Date()
        let old = now.addingTimeInterval(-30 * 86_400)
        try home.file("Downloads/eski.dmg", modified: old)
        try home.file("Downloads/Eski.PKG", modified: old)
        try home.file("Downloads/yeni.dmg", modified: now.addingTimeInterval(-86_400))
        try home.file("Downloads/belge.pdf", modified: old)

        let items = home.scanner(now: now).scan().filter { $0.category == .downloads }
        #expect(Set(items.map(\.title)) == ["eski.dmg", "Eski.PKG"])
        #expect(items.allSatisfy { $0.risk == .caution })
        #expect(items.allSatisfy { if case .moveToTrash = $0.action { true } else { false } })
    }

    @Test func cihazDestegiSurumBasinaAyriVeDikkatli() throws {
        let home = try FakeHome()
        try home.file("Library/Developer/Xcode/iOS DeviceSupport/iPhone 17.0/a")
        try home.file("Library/Developer/Xcode/iOS DeviceSupport/iPhone 18.0/a")
        try home.file("Library/Developer/Xcode/DerivedData/Proje/a")

        let dev = home.scanner().scan().filter { $0.category == .developer }
        let support = dev.filter { $0.title.hasPrefix("iOS cihaz desteği") }
        #expect(support.count == 2)
        #expect(support.allSatisfy { $0.risk == .caution })
        #expect(dev.contains { $0.title.contains("DerivedData") && $0.risk == .safe })
    }

    @Test func kucukOgelerEsikAltindaListelenmez() throws {
        let home = try FakeHome()
        try home.file("Library/Caches/com.small.app/a", bytes: 100)
        try home.file("Library/Caches/com.big.app/a", bytes: 2_000_000)
        let scanner = DiskScanner(home: home.url, options: ScanOptions(minimumBytes: 1_000_000),
                              shell: Shell { _, _, _ in nil }, dockerCandidates: [],
                              appDirectories: [], xcrun: nil)
        let ids = scanner.scan().map(\.id)
        #expect(ids.contains { $0.hasSuffix("com.big.app") })
        #expect(!ids.contains { $0.hasSuffix("com.small.app") })
    }

    @Test func bosEvdeHicbirSeyBulunmaz() throws {
        #expect(try FakeHome().scanner().scan().isEmpty)
    }

    @Test func dockerCiktisiOkunur() throws {
        let home = try FakeHome()
        let docker = try home.file("bin/docker", bytes: 10)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: docker.path)
        let output = """
        {"Active":"8","Reclaimable":"0B (0%)","Size":"7.991GB","TotalCount":"8","Type":"Images"}
        {"Active":"9","Reclaimable":"2.5GB (86%)","Size":"773.5MB","TotalCount":"11","Type":"Containers"}
        {"Active":"0","Reclaimable":"1.573GB","Size":"1.888GB","TotalCount":"63","Type":"Build Cache"}
        """
        let shell = Shell { exe, args, _ in
            exe == docker && args.prefix(2) == ["system", "df"] ? ShellResult(status: 0, output: output) : nil
        }
        let items = home.scanner(docker: shell, dockerPath: docker).scan().filter { $0.category == .docker }
        #expect(Set(items.map(\.id)) == ["docker:build-cache", "docker:containers"])
        #expect(items.first { $0.id == "docker:build-cache" }?.bytes == 1_573_000_000)
        #expect(items.first { $0.id == "docker:containers" }?.risk == .caution)
    }

    @Test func dockerKapaliysaSessizceAtlanir() throws {
        let home = try FakeHome()
        let docker = try home.file("bin/docker", bytes: 10)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: docker.path)
        let shell = Shell { _, _, _ in ShellResult(status: 1, output: "Cannot connect to the Docker daemon") }
        #expect(home.scanner(docker: shell, dockerPath: docker).scan().isEmpty)
    }

    @Test(arguments: [
        ("1.573GB", Int64(1_573_000_000)), ("734.7MB (38%)", 734_700_000), ("0B", 0),
        ("12kB", 12_000), ("2TB", 2_000_000_000_000),
    ])
    func dockerBoyutlari(text: String, expected: Int64) {
        #expect(DockerDiskUsage.bytes(text) == expected)
    }

    @Test func dockerBoyutuAnlamsizsaNil() {
        #expect(DockerDiskUsage.bytes("abc") == nil)
        #expect(DockerDiskUsage.bytes("12XB") == nil)
    }

    @Test func adlarOkunurHaleGelir() {
        #expect(DiskScanner.prettify("com.example.music-player") == "Example Music-player")
        #expect(DiskScanner.prettify("Notes") == "Notes")
        #expect(DiskScanner.prettify("tool-git-2.53.0-4") == "tool-git-2.53.0-4")
        #expect(DiskScanner.prettify("io.vendor.app") == "Vendor App")
        #expect(DiskScanner.prettify("com.evernote.Evernote") == "Evernote")
    }
}

// MARK: - Temizlik

@Suite struct TemizlikTestleri {
    @Test func klasorIciBosaltilirKlasorKalir() throws {
        let home = try FakeHome()
        let cache = try home.dir("Library/Caches/com.example.app")
        try home.file("Library/Caches/com.example.app/a/b/c.bin")
        try home.file("Library/Caches/com.example.app/.gizli")
        let item = CleanItem(id: "x", title: "x", detail: "", category: .appCaches, risk: .safe, bytes: 1,
                             action: .removeContents([cache]))

        let report = home.cleaner().clean([item])
        #expect(report.failures.isEmpty)
        #expect(report.cleaned.count == 1)
        #expect(home.exists(cache))
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.path).isEmpty)
    }

    @Test func icerdekiBaglantininHedefineDokunulmaz() throws {
        let home = try FakeHome()
        let precious = try home.file("onemli.txt", in: home.outside)
        let cache = try home.dir("Library/Caches/com.example.app")
        _ = try home.link("Library/Caches/com.example.app/kisayol", to: home.outside)
        let item = CleanItem(id: "x", title: "x", detail: "", category: .appCaches, risk: .safe, bytes: 1,
                             action: .removeContents([cache]))

        #expect(home.cleaner().clean([item]).failures.isEmpty)
        #expect(home.exists(precious))
    }

    @Test func korunanKlasorTemizlenmezHataRaporlanir() throws {
        let home = try FakeHome()
        let doc = try home.file("Documents/tez.docx")
        let item = CleanItem(id: "x", title: "Belgeler", detail: "", category: .appCaches, risk: .safe, bytes: 1,
                             action: .removeContents([home.url.appendingPathComponent("Documents")]))

        let report = home.cleaner().clean([item])
        #expect(report.cleaned.isEmpty)
        #expect(report.failures.first?.title == "Belgeler")
        #expect(home.exists(doc))
    }

    @Test func kurulumDosyasiCopeTasinir() throws {
        let home = try FakeHome()
        let dmg = try home.file("Downloads/a.dmg")
        let moved = Box()
        let item = CleanItem(id: dmg.path, title: "a.dmg", detail: "", category: .downloads, risk: .caution, bytes: 1,
                             action: .moveToTrash([dmg]))

        let report = home.cleaner(trash: { moved.append($0) }).clean([item])
        #expect(report.failures.isEmpty)
        #expect(moved.urls == [dmg])
    }

    @Test func cihazDestegiSilinir() throws {
        let home = try FakeHome()
        let version = try home.dir("Library/Developer/Xcode/iOS DeviceSupport/iPhone 17.0")
        try home.file("Library/Developer/Xcode/iOS DeviceSupport/iPhone 17.0/a")
        let item = CleanItem(id: "x", title: "x", detail: "", category: .developer, risk: .caution, bytes: 1,
                             action: .remove([version]))
        #expect(home.cleaner().clean([item]).failures.isEmpty)
        #expect(!home.exists(version))
    }

    @Test func basarisizKomutRaporlanir() throws {
        let home = try FakeHome()
        let shell = Shell { _, _, _ in ShellResult(status: 1, output: "daemon not running\n") }
        let ok = CleanItem(id: "a", title: "a", detail: "", category: .docker, risk: .safe, bytes: 5,
                           action: .command(executable: URL(fileURLWithPath: "/bin/echo"), arguments: []))
        let report = home.cleaner(shell: shell).clean([ok])
        #expect(report.cleaned.isEmpty)
        #expect(report.failures.first?.message == "daemon not running")
    }

    @Test func gercekKabukCalisir() {
        let result = Shell.system.run(URL(fileURLWithPath: "/bin/echo"), ["merhaba"], 5)
        #expect(result == ShellResult(status: 0, output: "merhaba\n"))
        #expect(Shell.system.run(URL(fileURLWithPath: "/bin/sleep"), ["5"], 0.3) == nil)
    }

    @Test func raporBoyutuTopler() throws {
        let home = try FakeHome()
        let a = try home.dir("Library/Caches/a")
        let b = try home.dir("Library/Caches/b")
        let items = [a, b].map {
            CleanItem(id: $0.path, title: "", detail: "", category: .appCaches, risk: .safe, bytes: 100,
                      action: .removeContents([$0]))
        }
        #expect(home.cleaner().clean(items).estimatedBytes == 200)
    }
}

// MARK: - Yeni taramalar

@Suite struct ArtikTestleri {
    @Test func kimlikAdlariCozulur() {
        #expect(DiskScanner.bundleID(fromItemName: "com.vendor.app") == "com.vendor.app")
        #expect(DiskScanner.bundleID(fromItemName: "com.vendor.App.plist") == "com.vendor.app")
        #expect(DiskScanner.bundleID(fromItemName: "UBF8T346G9.com.vendor.app") == "com.vendor.app")
        #expect(DiskScanner.bundleID(fromItemName: "group.com.vendor.app") == "com.vendor.app")
        #expect(DiskScanner.bundleID(fromItemName: "com.vendor.app.savedState") == "com.vendor.app")
        #expect(DiskScanner.bundleID(fromItemName: "com.apple.Safari") == nil)
        #expect(DiskScanner.bundleID(fromItemName: "Spotify") == nil)
        #expect(DiskScanner.bundleID(fromItemName: "com.vendor") == nil)
    }

    @Test func kaldirilmisUygulamaninArtiklariTekOgedeToplanir() throws {
        let home = try FakeHome()
        try home.installApp("Kept", id: "com.vendor.kept")
        try home.file("Library/Application Support/com.vendor.gone/db", bytes: 50_000)
        try home.file("Library/Caches/com.vendor.gone/c", bytes: 20_000)
        try home.file("Library/Preferences/com.vendor.gone.plist", bytes: 100)
        try home.file("Library/Group Containers/ABCDE12345.com.vendor.gone/g", bytes: 100)
        // Kurulu uygulamanın yardımcısı: artık sayılmaz
        try home.file("Library/Caches/com.vendor.kept.helper/c", bytes: 20_000)
        try home.file("Library/Application Support/com.apple.something/x", bytes: 20_000)
        try home.age("Library", days: 90)

        let items = home.scanner().scan().filter { $0.category == .leftovers }
        #expect(items.count == 1)
        let gone = try #require(items.first)
        #expect(gone.id == "artık:com.vendor.gone")
        #expect(gone.action.urls.count == 4)
        #expect(gone.risk == .caution)
    }

    @Test func yakindaKullanilanVeriArtikSayilmaz() throws {
        let home = try FakeHome()
        try home.file("Library/Application Support/com.vendor.gone/db", bytes: 50_000)
        try home.age("Library", days: 90)
        try home.file("Library/Application Support/com.vendor.gone/yeni.log", bytes: 100) // bugün
        #expect(home.scanner().scan().filter { $0.category == .leftovers }.isEmpty)
    }

    @Test func sahipsizBaslangicOgesiBulunur() throws {
        let home = try FakeHome()
        let agents = try home.dir("Library/LaunchAgents")
        let missing = ["Label": "com.gone.updater", "ProgramArguments": ["/Applications/Gone.app/helper"]] as [String: Any]
        let alive = ["Label": "com.ok.agent", "Program": "/bin/ls"] as [String: Any]
        for (name, plist) in [("com.gone.updater", missing), ("com.ok.agent", alive)] {
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: agents.appendingPathComponent(name + ".plist"))
        }
        let items = home.scanner().scan().filter { $0.title.hasPrefix("Sahipsiz başlangıç") }
        #expect(items.map(\.title) == ["Sahipsiz başlangıç öğesi: com.gone.updater"])
    }
}

@Suite struct SimulatorTestleri {
    static let runtimes = """
    {"A1":{"identifier":"A1","version":"26.2","platformIdentifier":"com.apple.platform.iphonesimulator","sizeBytes":8000000000,"lastUsedAt":"2026-08-24T16:34:17Z","deletable":true},
     "B2":{"identifier":"B2","version":"26.5","platformIdentifier":"com.apple.platform.iphonesimulator","sizeBytes":8500000000,"deletable":true}}
    """
    static let devices = """
    {"devices":{"r1":[{"name":"iPhone","isAvailable":false,"dataPathSize":17000000},{"name":"iPad","isAvailable":false,"dataPathSize":3000000}],
                "r2":[{"name":"iPhone 17","isAvailable":true,"dataPathSize":900000000}]}}
    """

    @Test func surumlerVeKullanilamayanCihazlarListelenir() throws {
        let home = try FakeHome()
        let xcrun = try home.file("bin/xcrun", bytes: 10)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: xcrun.path)
        let shell = Shell { _, args, _ in
            if args.starts(with: ["simctl", "runtime", "list"]) { return ShellResult(status: 0, output: Self.runtimes) }
            if args.starts(with: ["simctl", "list", "devices"]) { return ShellResult(status: 0, output: Self.devices) }
            return nil
        }
        let items = home.scanner(docker: shell, xcrun: xcrun).scan().filter { $0.category == .simulators }
        #expect(Set(items.map(\.title)) == ["iOS 26.2 simülatörü", "iOS 26.5 simülatörü", "Kullanılamayan simülatör cihazları (2)"])
        let old = try #require(items.first { $0.title.contains("26.2") })
        #expect(old.risk == .caution && old.bytes == 8_000_000_000)
        #expect(old.action == .command(executable: xcrun, arguments: ["simctl", "runtime", "delete", "A1"]))
        let dead = try #require(items.first { $0.title.hasPrefix("Kullanılamayan") })
        #expect(dead.risk == .safe && dead.bytes == 20_000_000)
    }

    @Test func mdlsTarihiOkunur() {
        #expect(DiskReport.parseMdlsDate("2026-12-06 18:19:21 +0000") != nil)
        #expect(DiskReport.parseMdlsDate("(null)") == nil)
    }

    @Test func xcodeYoksaAtlanir() throws {
        #expect(try FakeHome().scanner(xcrun: URL(fileURLWithPath: "/yok/xcrun")).scan().isEmpty)
    }
}

@Suite struct ProjeTestleri {
    static func git(_ dir: URL, _ args: String...) {
        _ = Shell.system.run(URL(fileURLWithPath: "/usr/bin/git"), ["-C", dir.path] + args, 20)
    }

    @Test func eskiProjeninBagimliliklariOnerilirYenisininOnerilmez() throws {
        let home = try FakeHome()
        try home.file("eski/package.json", bytes: 100)
        try home.file("eski/node_modules/lib/index.js", bytes: 40_000)
        try home.file("eski/src/app.js", bytes: 500)
        try home.age("eski", days: 200)
        try home.file("yeni/pyproject.toml", bytes: 100)
        try home.file("yeni/.venv/lib/x.py", bytes: 40_000)

        let items = DiskScanner(home: home.url, options: ScanOptions(minimumBytes: 1), shell: .system,
                                dockerCandidates: [], appDirectories: [], xcrun: nil)
            .scan().filter { $0.category == .projectDependencies }
        #expect(items.count == 1)
        let eski = try #require(items.first)
        #expect(eski.action.urls.map(\.lastPathComponent) == ["node_modules"])
        #expect(eski.detail.contains("git yok"))
    }

    @Test func gitDurumuOkunur() throws {
        let home = try FakeHome()
        let repo = try home.dir("proje")
        Self.git(repo, "init", "-q")
        #expect(ProjectInventory.gitState(repo, shell: .system, git: URL(fileURLWithPath: "/usr/bin/git")) == .noRemote)
        Self.git(repo, "remote", "add", "origin", "https://github.com/ornek/proje.git")
        try home.file("proje/a.txt", bytes: 10)
        let state = ProjectInventory.gitState(repo, shell: .system, git: URL(fileURLWithPath: "/usr/bin/git"))
        #expect(state == .pending(remote: "ornek/proje", uncommitted: 1, unpushed: 0))
    }

    @Test func projelerIkiSeviyeyeKadarBulunur() throws {
        let home = try FakeHome()
        try home.file("tek/package.json", bytes: 10)
        try home.file("kutu/ic/Package.swift", bytes: 10)
        try home.file("Documents/belge/package.json", bytes: 10)
        try home.file(".gizli/package.json", bytes: 10)
        let names = ProjectInventory.find(home: home.url, shell: .system, git: URL(fileURLWithPath: "/usr/bin/git")).map(\.name)
        #expect(Set(names) == ["tek", "ic"])
    }

    @Test func bozukKabukSatirlariBulunur() throws {
        let home = try FakeHome()
        try home.dir("var/bin")
        let rc = """
        export PATH="$HOME/var/bin:$PATH"
        export PATH="$HOME/silinmis/arac/bin:$PATH"
        # export PATH="$HOME/yorum/bin:$PATH"
        export ARAC_HOME="\(home.url.path)/yok-klasor"
        alias ll='ls -la'
        """
        try rc.write(to: home.url.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        let stale = ShellConfigCheck.staleLines(home: home.url)
        #expect(stale.map(\.lineNumber) == [2, 4])
    }
}

final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [URL] = []
    func append(_ url: URL) { lock.withLock { stored.append(url) } }
    var urls: [URL] { lock.withLock { stored } }
}
