import Foundation

public enum GitState: Sendable, Equatable {
    /// Git deposu değil.
    case none
    /// Git deposu ama hiçbir yere gönderilmemiş.
    case noRemote
    /// Uzak depoyla aynı (son `git fetch`e göre).
    case synced(remote: String)
    /// Commit'lenmemiş ya da gönderilmemiş iş var.
    case pending(remote: String, uncommitted: Int, unpushed: Int)

    public var summary: String {
        switch self {
        case .none: "git yok"
        case .noRemote: "GitHub'da YOK"
        case .synced(let r): "GitHub'da güncel (\(r))"
        case .pending(let r, let c, let p):
            "GitHub'da EKSİK (\(r)): \(c) commitlenmemiş, \(p) gönderilmemiş"
        }
    }
}

public struct ProjectInfo: Sendable {
    public let url: URL
    public let bytes: Int64
    public let dependencyDirs: [URL]
    public let dependencyBytes: Int64
    /// Bağımlılıklar ve .git hariç en son değişen dosyanın tarihi.
    public let lastModified: Date?
    public let git: GitState

    public var name: String { url.lastPathComponent }
}

public enum ProjectInventory {
    static let markers = [
        ".git", "package.json", "pyproject.toml", "requirements.txt", "Package.swift",
        "go.mod", "Cargo.toml", "docker-compose.yml", "compose.yaml", "project.yml",
    ]
    static let dependencyNames: Set<String> = [
        "node_modules", ".venv", "venv", "env", ".build", "DerivedData", "build", "dist", ".next",
        "__pycache__", ".pytest_cache", ".gradle", "Pods", "target",
    ]
    static let skippedHomeFolders: Set<String> = [
        "Applications", "Desktop", "Documents", "Downloads", "Library", "Movies", "Music",
        "Pictures", "Public", "Sites",
    ]

    /// Ev klasöründeki projeleri bulur (iki seviyeye kadar: ~/proje ve ~/klasör/proje).
    public static func find(home: URL, shell: Shell, git: URL) -> [ProjectInfo] {
        var found: [URL] = []
        func isProject(_ dir: URL) -> Bool {
            if markers.contains(where: { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0).path) }) {
                return true
            }
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            return names.contains { $0.hasSuffix(".xcodeproj") }
        }
        for dir in subdirectories(home) where !dir.lastPathComponent.hasPrefix(".")
            && !skippedHomeFolders.contains(dir.lastPathComponent) {
            if isProject(dir) {
                found.append(dir)
            } else {
                found += subdirectories(dir).filter { !$0.lastPathComponent.hasPrefix(".") && isProject($0) }
            }
        }
        return found.map { inspect($0, shell: shell, git: git) }.sorted { $0.bytes > $1.bytes }
    }

    public static func inspect(_ dir: URL, shell: Shell, git: URL) -> ProjectInfo {
        var deps: [URL] = []
        var newest: Date?
        if let walker = FileManager.default.enumerator(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [], errorHandler: { _, _ in true }
        ) {
            for case let item as URL in walker {
                let name = item.lastPathComponent
                let values = try? item.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey])
                if values?.isDirectory == true {
                    if name == ".git" { walker.skipDescendants(); continue }
                    if dependencyNames.contains(name) { deps.append(item); walker.skipDescendants(); continue }
                } else if name != ".DS_Store", let d = values?.contentModificationDate, d > (newest ?? .distantPast) {
                    newest = d
                }
            }
        }
        return ProjectInfo(
            url: dir,
            bytes: DiskSize.allocated(dir),
            dependencyDirs: deps,
            dependencyBytes: deps.reduce(Int64(0)) { $0 + DiskSize.allocated($1) },
            lastModified: newest,
            git: gitState(dir, shell: shell, git: git)
        )
    }

    /// Ağ kullanmaz: uzak depoyla karşılaştırma son `git fetch`e göredir.
    static func gitState(_ dir: URL, shell: Shell, git: URL) -> GitState {
        guard FileManager.default.fileExists(atPath: dir.appendingPathComponent(".git").path) else { return .none }
        func run(_ args: [String]) -> String? {
            guard let r = shell.run(git, ["-C", dir.path] + args, 15), r.status == 0 else { return nil }
            return r.output.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let remote = run(["remote", "get-url", "origin"]), !remote.isEmpty else { return .noRemote }
        let short = remote
            .replacingOccurrences(of: #"^.*github\.com[:/]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: ".git", with: "")
        let uncommitted = (run(["status", "--porcelain"]) ?? "").split(separator: "\n").count
        let unpushed = Int(run(["rev-list", "--count", "@{u}..HEAD"]) ?? "") ?? 0
        return uncommitted == 0 && unpushed == 0
            ? .synced(remote: short)
            : .pending(remote: short, uncommitted: uncommitted, unpushed: unpushed)
    }

    private static func subdirectories(_ dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? [])
            .filter {
                let v = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                return v?.isDirectory == true && v?.isSymbolicLink != true && $0.pathExtension != "app"
            }
    }
}

extension DiskScanner {
    /// Uzun süredir dokunulmamış projelerin yeniden kurulabilir bağımlılık klasörleri. Kod silinmez.
    func projectDependencyItems() -> [CleanItem] {
        let cutoff = options.now.addingTimeInterval(-Double(options.staleProjectDays) * 86_400)
        return ProjectInventory.find(home: home, shell: shell, git: git).compactMap { p in
            guard !p.dependencyDirs.isEmpty, p.dependencyBytes >= options.minimumBytes,
                  let last = p.lastModified, last < cutoff else { return nil }
            let days = Int(options.now.timeIntervalSince(last) / 86_400)
            let names = Set(p.dependencyDirs.map(\.lastPathComponent)).sorted().joined(separator: ", ")
            return CleanItem(
                id: "bağımlılık:" + p.url.path,
                title: "\(p.name): \(names)",
                detail: "Proje \(days) gündür değişmedi (\(p.git.summary)). Yalnızca yeniden kurulabilir paket klasörleri silinir, kod kalır; tekrar çalıştırmak için npm install / uv sync vb.",
                category: .projectDependencies, risk: .caution, bytes: p.dependencyBytes,
                action: .remove(p.dependencyDirs)
            )
        }
    }
}

/// Kabuk ayar dosyalarında artık var olmayan klasörleri gösteren satırlar (ör. kaldırılmış bir aracın PATH'i).
public enum ShellConfigCheck {
    public struct StaleLine: Sendable, Equatable {
        public let file: URL
        public let lineNumber: Int
        public let line: String
        public let missingPath: String
    }

    public static let files = [".zshrc", ".zprofile", ".bash_profile", ".bashrc", ".profile"]

    public static func staleLines(home: URL) -> [StaleLine] {
        let homePattern = NSRegularExpression.escapedPattern(for: home.path)
        let pattern = try! NSRegularExpression(pattern: #"(\$HOME|~|"# + homePattern + #"|/Users/[^/\s"':]+)(/[^\s"':$]+)"#)
        var result: [StaleLine] = []
        for name in files {
            let file = home.appendingPathComponent(name)
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.hasPrefix("#"),
                      trimmed.contains("PATH") || trimmed.hasPrefix("source") || trimmed.hasPrefix(".")
                        || trimmed.contains("_HOME=") else { continue }
                let range = NSRange(trimmed.startIndex..., in: trimmed)
                for match in pattern.matches(in: trimmed, range: range) {
                    guard let base = Range(match.range(at: 1), in: trimmed),
                          let rest = Range(match.range(at: 2), in: trimmed) else { continue }
                    let prefix = String(trimmed[base])
                    let path = (prefix == "$HOME" || prefix == "~" ? home.path : prefix) + trimmed[rest]
                    if !FileManager.default.fileExists(atPath: path) {
                        result.append(StaleLine(file: file, lineNumber: index + 1, line: trimmed, missingPath: path))
                        break
                    }
                }
            }
        }
        return result
    }
}
