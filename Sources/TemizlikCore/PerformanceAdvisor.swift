import Foundation

public struct Advice: Sendable, Equatable, Identifiable {
    public enum Severity: Int, Sendable, Comparable {
        case info, warning
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    public enum Action: Sendable, Equatable {
        /// Uygulamayı normal yoldan (⌘Q gibi) kapatmayı önerir; kaydedilmemiş işi uygulama kendisi sorar.
        case quitApp(bundlePath: String, name: String)
        case reveal(path: String)
        case openSettings(url: String, title: String)
        case showDiskTab
    }

    public let id: String
    public let severity: Severity
    public let title: String
    public let detail: String
    public let action: Action?

    public init(id: String, severity: Severity, title: String, detail: String, action: Action? = nil) {
        self.id = id; self.severity = severity; self.title = title; self.detail = detail; self.action = action
    }
}

/// Ölçümlerden öneri çıkaran kurallar. Yalnızca gerçekten fark yaratacak şeyleri önerir:
/// "RAM boşalt" gibi macOS'un zaten kendisi yaptığı işleri önermez.
public enum PerformanceAdvisor {
    static let gb: Int64 = 1 << 30
    /// Arka planda çok bellek tutan, açık kaldığı unutulan uygulamalar.
    static let heavyBackgroundApps = ["Docker", "OrbStack", "Parallels Desktop", "VMware Fusion", "UTM", "Podman Desktop"]
    static let loginItemsSettings = "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
    static let softwareUpdateSettings = "x-apple.systempreferences:com.apple.Software-Update-Settings.extension"

    public static func advice(for s: PerformanceSnapshot, ownBundlePath: String? = nil) -> [Advice] {
        var out: [Advice] = []
        let quittable = s.apps.filter { !$0.isSystem && $0.bundlePath != nil && $0.bundlePath != ownBundlePath }

        if let m = s.memory {
            if m.pressure >= .warning || m.swapUsed > 2 * gb {
                let top = quittable.prefix(3).map { "\($0.name) (\(DiskSize.formatMemory($0.memoryBytes)))" }
                out.append(Advice(
                    id: "bellek", severity: .warning, title: "Bellek yetmiyor",
                    detail: "Bellek baskısı \(m.pressure.label.lowercased()), takas (swap) \(DiskSize.formatMemory(m.swapUsed)). "
                        + "Mac diske taşma yaptığında yavaşlar. En çok bellek kullananlar: \(top.joined(separator: ", ")). "
                        + "Kullanmadıklarınızı kapatın.",
                    action: quittable.first.map { .quitApp(bundlePath: $0.bundlePath!, name: $0.name) }))
            }
        }

        for app in quittable where heavyBackgroundApps.contains(app.name) && app.memoryBytes >= 200 * (1 << 20) {
            out.append(Advice(
                id: "agir-\(app.name)", severity: .info, title: "\(app.name) arka planda açık",
                detail: "\(DiskSize.formatMemory(app.memoryBytes)) bellek tutuyor. Şu an kullanmıyorsanız kapatmak belleği geri verir; "
                    + "hiçbir veri silinmez.",
                action: .quitApp(bundlePath: app.bundlePath!, name: app.name)))
        }

        if let hog = quittable.first(where: { $0.cpuPercent >= 150 }) {
            out.append(Advice(
                id: "islemci-\(hog.name)", severity: .warning, title: "\(hog.name) işlemciyi çok kullanıyor",
                detail: "Şu an %\(Int(hog.cpuPercent)) işlemci kullanıyor (100 = bir çekirdeğin tamamı). "
                    + "Takılmış olabilir; işiniz bittiyse kapatıp yeniden açmak çoğu zaman yeter.",
                action: .quitApp(bundlePath: hog.bundlePath!, name: hog.name)))
        }

        if let spotlight = s.apps.first(where: { $0.name == "mds_stores" }), spotlight.cpuPercent > 50 {
            out.append(Advice(id: "spotlight", severity: .info, title: "Spotlight dizin oluşturuyor",
                              detail: "Büyük temizlik ya da güncellemeden sonra normaldir ve kendiliğinden biter. Bir süre bekleyin."))
        }

        switch s.thermal {
        case .serious, .critical:
            out.append(Advice(id: "isi", severity: .warning, title: "Mac ısındığı için yavaşlatılıyor",
                              detail: "İşlemci kendini korumak için hızını düşürüyor. Havalandırmayı açık tutun, ağır işleri bitirin, "
                                  + "en çok işlemci kullanan uygulamaya bakın."))
        case .fair:
            out.append(Advice(id: "isi", severity: .info, title: "Mac ılık",
                              detail: "Henüz yavaşlatma yok; yoğun iş sürüyorsa normaldir."))
        case .nominal: break
        }

        if let d = s.disk, d.available < 15 * gb || d.usedFraction > 0.9 {
            out.append(Advice(id: "disk", severity: .warning, title: "Disk dolmak üzere",
                              detail: "\(DiskSize.format(d.available)) boş. Disk dolunca macOS takas ve önbellek için yer bulamaz, "
                                  + "her şey yavaşlar. Disk sekmesinden temizlik yapın.",
                              action: .showDiskTab))
        }

        if s.lowPowerMode {
            out.append(Advice(id: "dusuk-guc", severity: .info, title: "Düşük Güç Modu açık",
                              detail: "Pil ömrü için işlemci bilerek yavaşlatılıyor. Hız gerekiyorsa Pil ayarlarından kapatın.",
                              action: .openSettings(url: "x-apple.systempreferences:com.apple.Battery-Settings.extension",
                                                    title: "Pil ayarları")))
        }

        let days = Int(s.uptime / 86_400)
        if days >= 7 {
            out.append(Advice(id: "yeniden-baslat", severity: .info, title: "\(days) gündür yeniden başlatılmadı",
                              detail: "Uzun süre açık kalan sistemde sızıntı yapan süreçler birikebilir. Bir yeniden başlatma iyi gelir."))
        }

        if let b = s.battery, b.maxCapacityPercent < 80 || !b.isNormal {
            out.append(Advice(id: "batarya", severity: .warning, title: "Batarya yıpranmış",
                              detail: "Azami kapasite %\(b.maxCapacityPercent), durum: \(b.condition ?? "bilinmiyor"). "
                                  + "Pil zayıflayınca macOS işlemciyi yavaşlatabilir; değişim için servise danışın."))
        }

        if !s.pendingUpdates.isEmpty {
            out.append(Advice(id: "guncelleme", severity: .info, title: "Bekleyen macOS güncellemesi",
                              detail: s.pendingUpdates.joined(separator: ", ") + ". Güncellemeler hata ve performans düzeltmeleri içerir.",
                              action: .openSettings(url: softwareUpdateSettings, title: "Yazılım Güncelleme")))
        }

        for item in s.startupItems where item.isOrphan && !item.isDisabled {
            out.append(Advice(id: "yetim-\(item.label)", severity: .info, title: "Sahipsiz açılış öğesi: \(item.label)",
                              detail: "Çalıştırdığı program artık yok (kaldırılmış bir uygulamadan kalma). Her açılışta boşuna denenir; "
                                  + "dosyayı Çöp Kutusu'na atabilirsiniz.",
                              action: .reveal(path: item.plistPath)))
        }

        return out.sorted { $0.severity > $1.severity }
    }
}
