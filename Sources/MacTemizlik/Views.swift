import SwiftUI
import TemizlikCore

struct ContentView: View {
    @Environment(CleanerModel.self) private var model
    @State private var confirming = false
    @State private var showingProtected = false

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            HeaderView()
            Divider()
            content
            Divider()
            FooterView(confirming: $confirming, showingProtected: $showingProtected)
        }
        .sheet(isPresented: $confirming) { ConfirmView() }
        .sheet(isPresented: $showingProtected) { ProtectedView() }
        .sheet(item: $model.result) { ResultView(result: $0) }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .idle:
            ContentUnavailableView {
                Label("Taramaya hazır", systemImage: "sparkles")
            } description: {
                Text("Neyin silinebileceğini görmek için Tara'ya basın.\nOnayınız olmadan hiçbir şey silinmez.")
            } actions: {
                Button("Tara") { Task { await model.scan() } }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .scanning:
            ProgressView("Taranıyor…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .cleaning(let current):
            VStack(spacing: 8) {
                ProgressView("Temizleniyor…")
                Text(current).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready where model.items.isEmpty:
            ContentUnavailableView("Temizlenecek bir şey bulunamadı", systemImage: "checkmark.seal",
                                   description: Text("Diskiniz tertemiz görünüyor."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .ready:
            ItemList()
        }
    }
}

struct HeaderView: View {
    @Environment(CleanerModel.self) private var model

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "internaldrive")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                if let disk = model.disk {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(DiskSize.format(disk.available)) boş").font(.title2.weight(.semibold))
                        Text("/ \(DiskSize.format(disk.total))").foregroundStyle(.secondary)
                    }
                    ProgressView(value: disk.usedFraction)
                        .tint(disk.usedFraction > 0.9 ? .red : disk.usedFraction > 0.75 ? .orange : .accentColor)
                        .frame(maxWidth: 360)
                } else {
                    Text("Disk bilgisi okunamadı").foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button {
                Task { await model.scan() }
            } label: {
                Label(model.phase == .idle ? "Tara" : "Yeniden tara", systemImage: "arrow.clockwise")
            }
            .disabled(model.isBusy)
        }
        .padding(16)
    }
}

struct ItemList: View {
    @Environment(CleanerModel.self) private var model

    var body: some View {
        List {
            ForEach(model.groups, id: \.category) { group in
                Section {
                    ForEach(group.items) { ItemRow(item: $0) }
                } header: {
                    GroupHeader(category: group.category, items: group.items)
                }
            }
        }
        .listStyle(.inset(alternatesRowBackgrounds: true))
    }
}

struct GroupHeader: View {
    @Environment(CleanerModel.self) private var model
    let category: TemizlikCore.Category
    let items: [CleanItem]

    var body: some View {
        let selectable = items.filter { !model.isProtected($0) }
        let allSelected = !selectable.isEmpty && selectable.allSatisfy { model.selection.contains($0.id) }
        HStack {
            Label(category.title, systemImage: category.symbol).font(.headline)
            Spacer()
            Text(DiskSize.format(selectable.reduce(0) { $0 + $1.bytes }))
                .monospacedDigit().foregroundStyle(.secondary)
            Button(allSelected ? "Hiçbirini seçme" : "Tümünü seç") {
                model.setAll(in: category, selected: !allSelected)
            }
            .buttonStyle(.link)
            .disabled(selectable.isEmpty)
        }
        .padding(.vertical, 4)
    }
}

struct ItemRow: View {
    @Environment(CleanerModel.self) private var model
    let item: CleanItem

    var body: some View {
        let isProtected = model.isProtected(item)
        HStack(spacing: 10) {
            if isProtected {
                Image(systemName: "lock.fill").foregroundStyle(.secondary).frame(width: 16)
                    .help("Korunuyor: bir daha önerilmez")
            } else {
                Toggle("", isOn: Binding(get: { model.selection.contains(item.id) }, set: { _ in model.toggle(item) }))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).fontWeight(.medium).lineLimit(1)
                Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 12)
            RiskBadge(risk: item.risk)
            Text(DiskSize.format(item.bytes))
                .monospacedDigit()
                .frame(width: 80, alignment: .trailing)
        }
        .padding(.vertical, 3)
        .opacity(isProtected ? 0.5 : 1)
        .contentShape(Rectangle())
        .onTapGesture { model.toggle(item) }
        .contextMenu {
            if isProtected {
                Button("Korumayı kaldır") { model.setProtected(item, false) }
            } else {
                Button("Koru (bir daha önerme)") { model.setProtected(item, true) }
            }
            if item.revealURL != nil {
                Button("Finder'da göster") { model.reveal(item) }
            }
        }
    }
}

struct RiskBadge: View {
    let risk: Risk

    var body: some View {
        Text(risk.label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(risk == .safe ? Color.green : Color.orange)
            .background((risk == .safe ? Color.green : Color.orange).opacity(0.15), in: Capsule())
            .help(risk == .safe ? "Kendiliğinden yeniden oluşur, veri kaybı yok."
                                : "Yeniden indirme gerekebilir ya da veri içerebilir. Silmeden önce açıklamayı okuyun.")
    }
}

struct FooterView: View {
    @Environment(CleanerModel.self) private var model
    @Binding var confirming: Bool
    @Binding var showingProtected: Bool

    var body: some View {
        HStack {
            Button {
                showingProtected = true
            } label: {
                Label("Korunanlar (\(model.protectedIDs.count))", systemImage: "lock")
            }
            .buttonStyle(.borderless)
            Spacer()
            if model.phase == .ready, !model.items.isEmpty {
                Text("Seçili: \(model.selectedItems.count) öğe · \(DiskSize.format(model.selectedBytes))")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Button("Temizle…") { confirming = true }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(model.selectedItems.isEmpty || model.isBusy)
        }
        .padding(12)
    }
}

/// Silmeden önce seçilenlerin tamamını gösterip onay ister.
struct ConfirmView: View {
    @Environment(CleanerModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let items = model.selectedItems
        let cautious = items.filter { $0.risk == .caution }
        VStack(alignment: .leading, spacing: 14) {
            Text("\(items.count) öğe temizlensin mi?").font(.title2.weight(.semibold))
            Text("Toplam \(DiskSize.format(model.selectedBytes)). Bu işlem geri alınamaz; İndirilenler'deki kurulum dosyaları ise Çöp Kutusu'na taşınır.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if !cautious.isEmpty {
                Label("\(cautious.count) öğe \"Dikkat\" olarak işaretli. Açıklamalarını okuduğunuzdan emin olun.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }

            List(items) { item in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(item.title).lineLimit(1)
                        Spacer()
                        if item.risk == .caution { RiskBadge(risk: .caution) }
                        Text(DiskSize.format(item.bytes)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    if item.risk == .caution {
                        Text(item.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .frame(minHeight: 220)

            HStack {
                Spacer()
                Button("Vazgeç", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("\(DiskSize.format(model.selectedBytes)) temizle", role: .destructive) {
                    dismiss()
                    Task { await model.clean() }
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
        }
        .padding(20)
        .frame(width: 560, height: 480)
    }
}

struct ResultView: View {
    @Environment(CleanerModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let result: CleanerModel.Result

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(result.report.failures.isEmpty ? "Temizlik tamamlandı" : "Temizlik kısmen tamamlandı",
                  systemImage: result.report.failures.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.title2.weight(.semibold))
                .foregroundStyle(result.report.failures.isEmpty ? .green : .orange)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    Text("Diskte açılan alan").foregroundStyle(.secondary)
                    Text(DiskSize.format(result.freedOnDisk)).fontWeight(.semibold).monospacedDigit()
                }
                GridRow {
                    Text("Temizlenen öğeler").foregroundStyle(.secondary)
                    Text("\(result.report.cleaned.count) öğe · \(DiskSize.format(result.report.estimatedBytes))").monospacedDigit()
                }
                if let disk = model.disk {
                    GridRow {
                        Text("Şimdi boş").foregroundStyle(.secondary)
                        Text(DiskSize.format(disk.available)).monospacedDigit()
                    }
                }
            }

            if result.report.cleaned.contains(where: { $0.category == .docker || $0.category == .downloads }) {
                Text("Docker'ın ve Çöp Kutusu'na taşınan dosyaların yeri diske hemen yansımayabilir: Docker alanı zamanla geri verir, Çöp Kutusu'ndakiler boşaltılınca silinir.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !result.report.failures.isEmpty {
                Text("Temizlenemeyenler").font(.headline)
                List(result.report.failures) { failure in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(failure.title)
                        Text(failure.message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                .listStyle(.bordered)
                .frame(minHeight: 120)
                Text("Bazı klasörler macOS tarafından korunur. Uygulamaya Tam Disk Erişimi vermek ya da ilgili uygulamayı kapatıp yeniden denemek yardımcı olabilir.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("Tamam") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}

struct ProtectedView: View {
    @Environment(CleanerModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Korunan öğeler").font(.title2.weight(.semibold))
            Text("Bunlar taramada görünür ama seçilemez ve silinmez. Bir öğeyi korumak için listede sağ tıklayın. Bu liste yalnızca bu Mac'te saklanır.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if model.protectedIDs.isEmpty {
                ContentUnavailableView("Korunan öğe yok", systemImage: "lock.open")
                    .frame(minHeight: 160)
            } else {
                List(model.protectedIDs.sorted(), id: \.self) { id in
                    HStack {
                        Text(id.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .lineLimit(1).truncationMode(.middle)
                            .textSelection(.enabled)
                        Spacer()
                        Button("Kaldır") { model.setProtected(id: id, false) }
                            .buttonStyle(.borderless)
                    }
                }
                .listStyle(.bordered)
                .frame(minHeight: 160)
            }
            HStack {
                Spacer()
                Button("Kapat") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520, height: 380)
    }
}
