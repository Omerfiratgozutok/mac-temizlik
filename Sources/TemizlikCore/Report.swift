import Foundation

/// `--rapor`: diskin tam haritası. Hiçbir şeyi silmez. Claude Code'daki /temizlik akışı bununla başlar.
public struct DiskReport: Sendable {
    public let home: URL
    public let shell: Shell
    public let scanner: DiskScanner

    public init(home: URL, shell: Shell = .system, scanner: DiskScanner) {
        self.home = home
        self.shell = shell
        self.scanner = scanner
    }

    public func render() -> String {
        var out: [String] = []
        let f = DiskSize.format

        if let disk = DiskStatus.current() {
            out.append("# Disk: \(f(disk.available)) boş / \(f(disk.total)) (\(Int(disk.usedFraction * 100))% dolu)")
        }

        out.append(section("Uygulamalar (/Applications)", applications().map { app in
            let used = app.lastUsed.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "bilinmiyor"
            let admin = app.needsAdmin ? "  [silmek yönetici şifresi ister]" : ""
            return "\(pad(f(app.bytes))) \(app.name)  — son kullanım: \(used)\(admin)"
        }))

        out.append(section("Ev klasörü (Library hariç, gizliler dahil)", largest(in: home, top: 20, skip: ["Library"])))
        out.append(section("~/Library/Application Support", largest(in: home.appendingPathComponent("Library/Application Support"), top: 12)))
        out.append(section("~/Library/Containers", largest(in: home.appendingPathComponent("Library/Containers"), top: 8)))

        let projects = ProjectInventory.find(home: home, shell: shell, git: scanner.git)
        out.append(section("Projeler (GitHub durumu son git fetch'e göre)", projects.map { p in
            let last = p.lastModified.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "?"
            let deps = p.dependencyBytes > 0 ? " (bağımlılık \(f(p.dependencyBytes)))" : ""
            return "\(pad(f(p.bytes))) \(p.name)\(deps) — son değişiklik: \(last) — \(p.git.summary)"
        }))

        out.append(section("Docker", docker()))
        out.append(section("Kabuk ayarlarında var olmayan klasörü gösteren satırlar", ShellConfigCheck.staleLines(home: home).map {
            "\($0.file.lastPathComponent):\($0.lineNumber)  \($0.line)"
        }))

        let items = scanner.scan()
        out.append(section("Temizlenebilir öğeler (✓ güvenli, ! dikkat)", items.map {
            "\($0.risk == .safe ? "✓" : "!") \(pad(f($0.bytes))) [\($0.category.title)] \($0.title)"
        }))
        let total = items.reduce(Int64(0)) { $0 + $1.bytes }
        out.append("Toplam önerilebilir: \(f(total))")
        return out.joined(separator: "\n")
    }

    // MARK: - Bölümler

    struct App { let name: String; let bytes: Int64; let lastUsed: Date?; let needsAdmin: Bool }

    func applications() -> [App] {
        let dir = URL(fileURLWithPath: "/Applications")
        let apps = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "app" }
        let mdls = URL(fileURLWithPath: "/usr/bin/mdls")
        return apps.map { app in
            let raw = shell.run(mdls, ["-raw", "-name", "kMDItemLastUsedDate", app.path], 10)?.output ?? ""
            let owner = (try? FileManager.default.attributesOfItem(atPath: app.path))?[.ownerAccountName] as? String
            return App(
                name: app.deletingPathExtension().lastPathComponent,
                bytes: DiskSize.allocated(app),
                lastUsed: Self.parseMdlsDate(raw),
                needsAdmin: owner == "root"
            )
        }.filter { $0.bytes >= 1_000_000 }  // Safari gibi sistem kısayollarını ele
         .sorted { $0.bytes > $1.bytes }
    }

    /// "2026-12-06 18:19:21 +0000" → Date; "(null)" → nil
    static func parseMdlsDate(_ raw: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return f.date(from: raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func largest(in dir: URL, top: Int, skip: Set<String> = []) -> [String] {
        let items = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { !skip.contains($0.lastPathComponent) }
        return items.map { ($0.lastPathComponent, DiskSize.allocated($0)) }
            .filter { $0.1 >= 50_000_000 }
            .sorted { $0.1 > $1.1 }
            .prefix(top)
            .map { "\(pad(DiskSize.format($0.1))) \($0.0)" }
    }

    func docker() -> [String] {
        guard let exe = scanner.dockerCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            return ["Docker kurulu değil."]
        }
        guard let df = shell.run(exe, ["system", "df"], 15), df.status == 0 else {
            return ["Docker kurulu ama çalışmıyor; içini görmek için Docker'ı açıp raporu yeniden al."]
        }
        var lines = df.output.split(separator: "\n").map(String.init)
        if let ps = shell.run(exe, ["ps", "-a", "--format", "{{.Label \"com.docker.compose.project\"}}\t{{.Names}}\t{{.Status}}\t{{.Size}}"], 15),
           ps.status == 0, !ps.output.isEmpty {
            lines.append("Container'lar (proje, ad, durum, boyut):")
            lines += ps.output.split(separator: "\n").map { "  " + $0 }
        }
        return lines
    }

    private func section(_ title: String, _ lines: [String]) -> String {
        "\n## \(title)\n" + (lines.isEmpty ? "(yok)" : lines.joined(separator: "\n"))
    }

    private func pad(_ s: String) -> String { s.padding(toLength: 10, withPad: " ", startingAt: 0) }
}
