import AppKit
import SwiftUI

@main
struct MacTemizlikApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = CleanerModel()
    @State private var performance = PerformanceModel()

    init() {
        // `MacTemizlik --tara`: hiçbir şey silmeden bulunanları terminale yazar.
        // `MacTemizlik --performans`: bellek, işlemci, ısı, batarya ve öneriler.
        // `MacTemizlik --rapor`: diskin tam haritası (uygulamalar, projeler, Docker, simülatörler…).
        if CommandLine.arguments.contains("--tara") {
            DryRun.printScan()
            exit(0)
        }
        if CommandLine.arguments.contains("--performans") {
            DryRun.printPerformance()
            exit(0)
        }
        if CommandLine.arguments.contains("--rapor") {
            DryRun.printReport()
            exit(0)
        }
    }

    var body: some Scene {
        Window("Mac Temizlik", id: "ana") {
            RootView()
                .environment(model)
                .environment(performance)
                .frame(minWidth: 760, minHeight: 540)
        }
        .defaultSize(width: 860, height: 640)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Tara") { Task { await model.scan() } }
                    .keyboardShortcut("r")
                    .disabled(model.isBusy)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // `swift run` ile paketlenmeden çalışınca da pencere öne gelsin.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
