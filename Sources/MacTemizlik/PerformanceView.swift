import SwiftUI
import TemizlikCore

enum AppTab: Hashable { case disk, performance }

struct RootView: View {
    @State private var tab: AppTab = .disk

    var body: some View {
        TabView(selection: $tab) {
            ContentView()
                .tabItem { Label("Disk", systemImage: "internaldrive") }
                .tag(AppTab.disk)
            PerformanceView(tab: $tab)
                .tabItem { Label("Performans", systemImage: "gauge.with.dots.needle.33percent") }
                .tag(AppTab.performance)
        }
    }
}

struct PerformanceView: View {
    @Environment(PerformanceModel.self) private var model
    @Binding var tab: AppTab
    @State private var quitting: (path: String, name: String)?

    var body: some View {
        Group {
            if model.loaded {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        MetricGrid(snapshot: model.snapshot)
                        AdviceSection(advice: model.advice, perform: perform)
                        AppsSection(quit: { quitting = ($0, $1) })
                        StartupSection()
                    }
                    .padding(16)
                }
            } else {
                ProgressView("Ölçülüyor…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // Sekme açıkken 3 saniyede bir ölçer; sekmeden çıkınca durur.
        .task {
            while !Task.isCancelled {
                await model.refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .confirmationDialog(
            "\(quitting?.name ?? "") kapatılsın mı?",
            isPresented: Binding(get: { quitting != nil }, set: { if !$0 { quitting = nil } }),
            presenting: quitting
        ) { target in
            Button("Kapat") { Task { await model.quit(bundlePath: target.path) } }
            Button("Vazgeç", role: .cancel) {}
        } message: { _ in
            Text("Uygulama ⌘Q ile kapatılmış gibi kapanır; kaydedilmemiş işiniz varsa kendisi sorar. Hiçbir şey silinmez.")
        }
    }

    private func perform(_ action: Advice.Action) {
        switch action {
        case .quitApp(let path, let name): quitting = (path, name)
        case .reveal(let path): model.reveal(path: path)
        case .openSettings(let url, _): model.open(settings: url)
        case .showDiskTab: tab = .disk
        }
    }
}

// MARK: - Ölçüm kartları

struct MetricGrid: View {
    let snapshot: PerformanceSnapshot

    var body: some View {
        let s = snapshot
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 12)], spacing: 12) {
            if let m = s.memory {
                MetricCard(title: "Bellek", symbol: "memorychip",
                           value: "\(DiskSize.formatMemory(m.used)) / \(DiskSize.formatMemory(m.total))",
                           detail: "Baskı: \(m.pressure.label) · Swap: \(DiskSize.formatMemory(m.swapUsed))",
                           fraction: Double(m.used) / Double(max(m.total, 1)),
                           level: m.pressure == .critical || m.swapUsed > 2 << 30 ? .bad : m.pressure == .warning ? .warn : .good,
                           help: "Kullanılan bellek = uygulamalar + sabit + sıkıştırılmış. Yüksek olması tek başına sorun değildir; "
                               + "asıl gösterge bellek baskısı ve swap'tır.")
            }
            MetricCard(title: "İşlemci", symbol: "cpu",
                       value: s.cpuPercent.map { "%\(Int($0))" } ?? "…",
                       detail: "Yük: \(String(format: "%.1f", s.loadAverage)) / \(s.cpuCores) çekirdek",
                       fraction: (s.cpuPercent ?? 0) / 100,
                       level: (s.cpuPercent ?? 0) > 85 ? .warn : .good,
                       help: "Tüm çekirdeklerin ortalaması.")
            MetricCard(title: "Isı", symbol: "thermometer.medium", value: s.thermal.label,
                       detail: s.lowPowerMode ? "Düşük Güç Modu açık" : "Yavaşlatma yok",
                       fraction: nil,
                       level: s.thermal >= .serious ? .bad : s.thermal == .fair ? .warn : .good,
                       help: "macOS'un ısı durumu. 'Sıcak' olduğunda işlemci kendini yavaşlatır.")
            if let d = s.disk {
                MetricCard(title: "Disk", symbol: "internaldrive", value: "\(DiskSize.format(d.available)) boş",
                           detail: "Toplam \(DiskSize.format(d.total))", fraction: d.usedFraction,
                           level: d.usedFraction > 0.9 ? .bad : d.usedFraction > 0.8 ? .warn : .good, help: nil)
            }
            if let b = s.battery {
                MetricCard(title: "Batarya", symbol: "battery.75percent", value: "%\(b.maxCapacityPercent) kapasite",
                           detail: "\(b.cycleCount) şarj döngüsü · \(b.condition ?? "")", fraction: nil,
                           level: b.maxCapacityPercent < 80 || !b.isNormal ? .warn : .good,
                           help: "Yeniyken tutabildiği şarjın yüzdesi. %80'in altı servis gerektirebilir.")
            }
            MetricCard(title: "Açık kalma", symbol: "clock", value: Self.uptime(s.uptime),
                       detail: "Son yeniden başlatmadan beri", fraction: nil,
                       level: s.uptime > 7 * 86_400 ? .warn : .good, help: nil)
        }
    }

    static func uptime(_ t: TimeInterval) -> String {
        let days = Int(t / 86_400), hours = Int(t.truncatingRemainder(dividingBy: 86_400) / 3600)
        return days > 0 ? "\(days) gün \(hours) saat" : "\(hours) saat \(Int(t.truncatingRemainder(dividingBy: 3600) / 60)) dk"
    }
}

enum Level { case good, warn, bad
    var color: Color { switch self { case .good: .green; case .warn: .orange; case .bad: .red } }
}

struct MetricCard: View {
    let title: String, symbol: String, value: String, detail: String
    let fraction: Double?
    let level: Level
    let help: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(title, systemImage: symbol).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Circle().fill(level.color).frame(width: 8, height: 8)
            }
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            if let fraction {
                ProgressView(value: min(max(fraction, 0), 1)).tint(level == .good ? .accentColor : level.color)
            }
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        .help(help ?? "")
    }
}

// MARK: - Öneriler

struct AdviceSection: View {
    let advice: [Advice]
    let perform: (Advice.Action) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Öneriler").font(.headline)
            if advice.isEmpty {
                Label("Her şey yolunda. Şu an hızı artıracak bir şey görünmüyor.", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            ForEach(advice) { item in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: item.severity == .warning ? "exclamationmark.triangle.fill" : "lightbulb")
                        .foregroundStyle(item.severity == .warning ? .orange : .accentColor)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title).fontWeight(.medium)
                        Text(item.detail).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if let action = item.action {
                        Button(Self.title(action)) { perform(action) }
                    }
                }
                .padding(10)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
            }
            Text("\"RAM boşaltma\" gibi işlemler önerilmez: macOS belleği zaten kendisi yönetir, boşta duran bellek israftır.")
                .font(.caption).foregroundStyle(.tertiary)
        }
    }

    static func title(_ action: Advice.Action) -> String {
        switch action {
        case .quitApp: "Kapat…"
        case .reveal: "Finder'da göster"
        case .openSettings(_, let title): title
        case .showDiskTab: "Disk sekmesi"
        }
    }
}

// MARK: - Uygulamalar

struct AppsSection: View {
    @Environment(PerformanceModel.self) private var model
    let quit: (String, String) -> Void
    @State private var sortByCPU = false

    var body: some View {
        let apps = model.snapshot.apps
            .sorted { sortByCPU ? $0.cpuPercent > $1.cpuPercent : $0.memoryBytes > $1.memoryBytes }
            .prefix(12)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("En çok kaynak kullananlar").font(.headline)
                Spacer()
                Picker("", selection: $sortByCPU) {
                    Text("Bellek").tag(false)
                    Text("İşlemci").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 160)
            }
            VStack(spacing: 0) {
                ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                    HStack(spacing: 10) {
                        Text(app.name).lineLimit(1)
                        if app.processCount > 1 {
                            Text("\(app.processCount) süreç").font(.caption).foregroundStyle(.tertiary)
                        }
                        if app.isSystem {
                            Text("Sistem").font(.caption2).foregroundStyle(.secondary)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(.quaternary, in: Capsule())
                        }
                        Spacer()
                        Text(String(format: "%%%.1f", app.cpuPercent)).monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 60, alignment: .trailing)
                        Text(DiskSize.formatMemory(app.memoryBytes)).monospacedDigit()
                            .frame(width: 80, alignment: .trailing)
                        Button("Kapat…") { quit(app.bundlePath!, app.name) }
                            .buttonStyle(.borderless)
                            .opacity(model.canQuit(app) ? 1 : 0)
                            .disabled(!model.canQuit(app))
                            .frame(width: 56)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(index.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.04))
                }
            }
            .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
            Text("Bellek, uygulamanın tüm yardımcı süreçlerinin toplamıdır (paylaşılan bellek nedeniyle yaklaşık). Sistem süreçleri kapatılamaz.")
                .font(.caption).foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Açılışta başlayanlar

struct StartupSection: View {
    @Environment(PerformanceModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Arka plan ve açılış öğeleri").font(.headline)
                Spacer()
                Button("Giriş Öğeleri ayarları") {
                    model.open(settings: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
                }
            }
            if model.snapshot.startupItems.isEmpty {
                Text("Kayıtlı arka plan öğesi yok.").foregroundStyle(.secondary)
            }
            ForEach(model.snapshot.startupItems) { item in
                HStack(spacing: 8) {
                    Image(systemName: item.isOrphan ? "exclamationmark.circle" : "gearshape")
                        .foregroundStyle(item.isOrphan ? .orange : .secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.label).lineLimit(1)
                        Text(item.isOrphan ? "Programı yok: kaldırılmış bir uygulamadan kalma"
                                           : (item.programPath ?? "").replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    Text(item.isDisabled ? "Kapalı" : item.scope.rawValue).font(.caption).foregroundStyle(.secondary)
                    Button { model.reveal(path: item.plistPath) } label: { Image(systemName: "magnifyingglass") }
                        .buttonStyle(.borderless).help("Finder'da göster")
                }
                .opacity(item.isDisabled ? 0.55 : 1)
            }
            Text("Uygulamaların açılışta başlamasını ve arka planda çalışmasını Giriş Öğeleri ayarlarından kapatabilirsiniz.")
                .font(.caption).foregroundStyle(.tertiary)
        }
    }
}
