import Foundation

public struct CleanFailure: Sendable, Identifiable, Hashable {
    public let id = UUID()
    public let title: String
    public let message: String
}

public struct CleanReport: Sendable {
    public var cleaned: [CleanItem] = []
    public var failures: [CleanFailure] = []

    public init() {}

    /// Tamamen temizlenen öğelerin tarama sırasındaki toplam boyutu.
    public var estimatedBytes: Int64 { cleaned.reduce(0) { $0 + $1.bytes } }
}

/// Seçilen öğeleri siler. Her yol silinmeden hemen önce `SafetyGuard` ile denetlenir.
public struct Cleaner: Sendable {
    public let safety: SafetyGuard
    public let shell: Shell
    public let trash: @Sendable (URL) throws -> Void

    public init(
        home: URL,
        shell: Shell = .system,
        trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) {
        safety = SafetyGuard(home: home)
        self.shell = shell
        self.trash = trash
    }

    public func clean(_ items: [CleanItem], progress: @Sendable (Int, CleanItem) -> Void = { _, _ in }) -> CleanReport {
        var report = CleanReport()
        for (index, item) in items.enumerated() {
            progress(index, item)
            let errors = perform(item.action)
            if errors.isEmpty {
                report.cleaned.append(item)
            } else {
                var message = errors.prefix(3).joined(separator: "\n")
                if errors.count > 3 { message += "\n… ve \(errors.count - 3) hata daha" }
                report.failures.append(CleanFailure(title: item.title, message: message))
            }
        }
        return report
    }

    func perform(_ action: CleanAction) -> [String] {
        let fm = FileManager.default
        var errors: [String] = []
        func attempt(_ label: String, _ body: () throws -> Void) {
            do { try body() } catch { errors.append("\(label): \(error.localizedDescription)") }
        }

        switch action {
        case .removeContents(let dirs):
            for dir in dirs {
                attempt(dir.lastPathComponent) {
                    try safety.checkContainer(dir)
                    // Alt öğeler tek tek silinir; içerideki bağlantılar hedefleri izlenmeden kaldırılır.
                    for child in try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                        attempt(child.lastPathComponent) { try fm.removeItem(at: child) }
                    }
                }
            }
        case .remove(let urls):
            for url in urls {
                attempt(url.lastPathComponent) {
                    try safety.checkItem(url)
                    try fm.removeItem(at: url)
                }
            }
        case .moveToTrash(let urls):
            for url in urls {
                attempt(url.lastPathComponent) {
                    try safety.checkItem(url)
                    try trash(url)
                }
            }
        case .command(let executable, let arguments):
            guard let result = shell.run(executable, arguments, 600) else {
                errors.append("Komut çalıştırılamadı ya da zaman aşımına uğradı.")
                break
            }
            if result.status != 0 {
                errors.append(String(result.output.trimmingCharacters(in: .whitespacesAndNewlines).suffix(300)))
            }
        }
        return errors
    }
}
