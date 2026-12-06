# Mac Temizlik

macOS için açık kaynak, **sormadan hiçbir şey silmeyen** disk temizleme uygulaması.
Diski tarar, nelerin ne kadar yer kapladığını gösterir; neyin silineceğine siz karar verirsiniz.

*An open-source macOS disk cleaner that never deletes anything without asking. UI is in Turkish.*

## Aylar sonra temizlik: iki yol

| Yol | Ne zaman | Nasıl |
|---|---|---|
| **Uygulama** | Hızlı, rutin temizlik (önbellekler, artıklar, eski bağımlılıklar) | *Mac Temizlik*'i aç → **Tara** |
| **Claude Code ile kapsamlı temizlik** | Disk doldu, neyin ne olduğunu hatırlamıyorsun | Bu klasörde `claude` → `/temizlik` |

`/temizlik` önce diskin tam haritasını çıkarır, sonra her öğeyi **tek tek, tek bir evet/hayır sorusuyla**
sorar: ne olduğu, boyutu, son kullanımı, silinirse ne gideceği. Projeleri silmeden önce GitHub'da
güncel olduklarını doğrular. Süreç ve öğrenilmiş dersler: [`docs/rehber.md`](docs/rehber.md).

Diskin tam haritası (hiçbir şey silmez):

```bash
swift run MacTemizlik --rapor
```

Uygulamalar (son kullanım tarihiyle), ev klasörünün en büyükleri, projeler ve GitHub durumları,
Docker, kabuk ayarlarındaki bozuk satırlar ve temizlenebilir öğelerin toplamını listeler.

## Nasıl çalışır

1. **Tara**: Ev klasörünüz genel kurallarla taranır. Hiçbir şey silinmez.
2. **Seç**: Bulunanlar gruplar halinde boyutlarıyla listelenir.
   - **Güvenli**: Kendiliğinden yeniden oluşur, veri kaybı olmaz. Varsayılan olarak seçilidir.
   - **Dikkat**: Yeniden indirme gerekebilir ya da veri içerebilir. Siz seçmezseniz silinmez.
3. **Onayla**: Seçilenlerin tamamı tek tek gösterilir, onayınızla temizlenir.
4. **Sonuç**: Diskte gerçekte ne kadar yer açıldığı ve temizlenemeyenler gösterilir.

Bir öğeye sağ tıklayıp **Koru** derseniz bir daha seçilemez. Bu tercihler yalnızca sizin Mac'inizde saklanır.

## Neleri bulur

| Grup | Örnekler | Risk |
|---|---|---|
| Uygulama önbellekleri | `~/Library/Caches` altındaki her uygulama (macOS'un kendi önbellekleri hariç) | Güvenli |
| Uygulama içi önbellekler | Electron/Chromium uygulamalarının `Cache`, `Code Cache`, `GPUCache` klasörleri | Güvenli |
| Paket yöneticileri | npm, uv, pip, Yarn, Homebrew, CocoaPods, Go, Gradle | Güvenli |
| | pnpm deposu, Playwright tarayıcıları, Hugging Face modelleri | Dikkat |
| Geliştirici araçları | Xcode DerivedData, simülatör önbellekleri | Güvenli |
| | Xcode arşivleri, cihaz desteği dosyaları (sürüm başına ayrı) | Dikkat |
| iOS simülatörleri | Sürümü silinmiş, açılamayan cihazlar | Güvenli |
| | Simülatör sürümleri (son kullanım tarihiyle) | Dikkat |
| Docker | Build önbelleği | Güvenli |
| | Kullanılmayan image, durdurulmuş container, sahipsiz volume | Dikkat |
| Kaldırılmış uygulama artıkları | Uygulaması silinmiş, 30 gündür dokunulmamış veri klasörleri (kimliğe göre gruplanır) | Dikkat |
| | Var olmayan programı başlatmaya çalışan oturum açılış öğeleri | Güvenli |
| Eski projelerin bağımlılıkları | 60 gündür değişmemiş projelerde `node_modules`, `.venv`, `build`… (kod silinmez) | Dikkat |
| Günlük dosyaları | `~/Library/Logs` | Güvenli |
| Eski kurulum dosyaları | İndirilenler'de 7 günden eski `.dmg`, `.pkg`, `.iso`, `.xip` (Çöp Kutusu'na taşınır) | Dikkat |
| Çöp Kutusu | Boşaltma | Dikkat |

## Performans sekmesi

Mac'in neden yavaş olabileceğini **ölçer ve önerir**; kendiliğinden hiçbir şeyi değiştirmez.

- **Ölçümler** (sekme açıkken 3 sn'de bir): bellek (kullanılan, bellek baskısı, swap), işlemci,
  ısı durumu, disk, batarya sağlığı (azami kapasite, şarj döngüsü), açık kalma süresi.
- **En çok kaynak kullananlar**: süreçler uygulama bazında toplanır (yardımcı süreçler dahil),
  bellek ya da işlemciye göre sıralanır. Sistem dışı uygulamalar onayınızla, ⌘Q gibi normal yoldan
  kapatılabilir; zorla kapatma yoktur.
- **Arka plan ve açılış öğeleri**: LaunchAgent/LaunchDaemon kayıtları; programı silinmiş
  (sahipsiz) ve devre dışı olanlar işaretlenir.
- **Öneriler**, yalnızca gerçekten fark yaratanlar: bellek baskısı ve swap, arka planda bellek
  tutan sanallaştırma/container uygulamaları, takılmış (işlemciyi sömüren) uygulama, ısınma
  nedeniyle yavaşlatma, dolu disk, Düşük Güç Modu, uzun süredir yeniden başlatılmama, yıpranmış
  batarya, bekleyen macOS güncellemesi, sahipsiz açılış öğeleri.

"RAM boşalt" türü işlemler bilerek yoktur: macOS belleği kendisi yönetir, boş duran bellek israftır.

Aynı ölçümler terminalden (hiçbir şeyi değiştirmez):

```bash
swift run MacTemizlik --performans
```

## Güvenlik

- Yalnızca ev klasörünüzün içinde çalışır; `Belgeler`, `Masaüstü`, `İndirilenler`, `Library` gibi ana klasörler asla silinmez ya da toptan boşaltılmaz.
- Her yol, silinmeden hemen önce yeniden denetlenir: `..` ile ya da sembolik bağlantı üzerinden ev klasörünün dışına çıkılamaz, bağlantıların hedeflerine dokunulmaz.
- Önbellek klasörlerinin yalnızca **içi** boşaltılır, klasörün kendisi kalır.
- Kullanıcı dosyaları (kurulum dosyaları) kalıcı silinmez, Çöp Kutusu'na taşınır.
- Ağ bağlantısı, telemetri ya da analiz yoktur.

## Kurulum

Gereken: macOS 14 veya üstü, Xcode ya da Swift 6 araç zinciri.

```bash
git clone <bu depo>
cd mac-temizlik
scripts/build-app.sh            # build/Mac Temizlik.app
scripts/build-app.sh --install  # /Applications içine de kopyalar
```

Uygulama yerel olarak (ad-hoc) imzalanır. İlk açılışta macOS uyarı verirse uygulamaya sağ tıklayıp **Aç** deyin.

### Terminalden deneme (hiçbir şey silmez)

```bash
swift run MacTemizlik --tara
```

```
== Paket yöneticileri (1,91 GB)
  !  834,7 MB   Playwright tarayıcıları
  ✓  46,5 MB    Homebrew indirmeleri
...
Toplam: 11,11 GB · Güvenli (✓): 3,16 GB · Dikkat (!): 7,95 GB
```

## Tam Disk Erişimi

macOS bazı klasörleri izinsiz okutmaz ya da sildirmez:

- **Çöp Kutusu**: izin yoksa listede görünmez.
- **App Store uygulamalarının veri klasörleri** (`~/Library/Containers/...`): kaldırılmış bir uygulamanın artıkları
  "erişme izniniz olmadığı için silinemedi" hatası verebilir.

Bu durumda **Sistem Ayarları → Gizlilik ve Güvenlik → Tam Disk Erişimi** bölümüne *Mac Temizlik*'i ekleyin
ya da klasörü Finder'dan Çöp Kutusu'na sürükleyin. İzin vermeden de uygulamanın geri kalanı çalışır.

Uygulama yerel olarak imzalandığı için yeniden derlendiğinde macOS onu yeni bir uygulama sayar;
izni yeniden vermeniz gerekebilir. İşiniz bitince izni aynı yerden kapatabilirsiniz.

## Geliştirme

```bash
swift test      # çekirdek kütüphane testleri (geçici sahte ev klasöründe çalışır)
```

| Klasör | İçerik |
|---|---|
| `Sources/TemizlikCore` | Tarama kuralları (`DiskScanner`, `Leftovers`, `Simulators`, `Projects`), rapor (`Report`), güvenlik denetimi (`SafetyGuard`), silme (`Cleaner`) |
| `Sources/MacTemizlik` | SwiftUI arayüzü |
| `Tests/TemizlikCoreTests` | Güvenlik, tarama ve temizlik testleri |
| `.claude/commands/temizlik.md` | Claude Code `/temizlik` komutu |
| `docs/rehber.md` | Kapsamlı temizlik süreci ve öğrenilmiş dersler |

Yeni bir kural eklemek için `DiskScanner.swift` içindeki listelere bir satır eklemeniz yeterli.
