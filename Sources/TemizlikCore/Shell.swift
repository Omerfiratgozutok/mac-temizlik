import Foundation

public struct ShellResult: Sendable, Equatable {
    public let status: Int32
    public let output: String

    public init(status: Int32, output: String) {
        self.status = status
        self.output = output
    }
}

/// Komut çalıştırıcı. Testlerde sahtesiyle değiştirilir.
public struct Shell: Sendable {
    /// Komut başlatılamazsa ya da süre aşılırsa `nil` döner.
    public let run: @Sendable (_ executable: URL, _ arguments: [String], _ timeout: TimeInterval) -> ShellResult?

    public init(run: @escaping @Sendable (URL, [String], TimeInterval) -> ShellResult?) {
        self.run = run
    }

    public static let system = Shell { executable, arguments, timeout in
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        // Finder'dan açılan uygulamalarda PATH kısa olur; docker yardımcıları için genişlet.
        env["PATH"] = [env["PATH"], "/usr/local/bin", "/opt/homebrew/bin", "/usr/bin", "/bin"]
            .compactMap { $0 }.joined(separator: ":")
        process.environment = env

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }

        let buffer = OutputBuffer()
        let readDone = DispatchSemaphore(value: 0)
        do { try process.run() } catch { return nil }
        DispatchQueue.global().async {
            buffer.set(pipe.fileHandleForReading.readDataToEndOfFile())
            readDone.signal()
        }

        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return nil
        }
        _ = readDone.wait(timeout: .now() + 5)
        return ShellResult(status: process.terminationStatus, output: buffer.string)
    }
}

private final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func set(_ new: Data) { lock.withLock { data = new } }
    var string: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
}
