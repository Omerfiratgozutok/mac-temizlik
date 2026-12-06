# Kapsamlı temizlik rehberi

Bu rehber, 245 GB'lık bir Mac'te diski **8,7 GB boştan 110 GB boşa** çıkaran gerçek bir
temizlikten çıkarıldı. Uygulama sık birikenleri kendisi bulur; bu rehber ise uygulamanın
karar veremeyeceği şeyler için: projeler, uygulamalar, simülatörler, gizli klasörler.

Claude Code'da `/temizlik` komutu bu rehberi adım adım uygular.

## Nasıl ilerlenir

- **Tek tek, tek soru.** Birden çok seçenek kafa karıştırır. Her mesajda bir öğe, bir evet/hayır.
- **Her öğe için:** ne olduğu · boyutu · son kullanım · silinirse ne gider · geri gelir mi.
- **Önce rapor:** `MacTemizlik --rapor` diskin tam haritasını çıkarır, hiçbir şey silmez.

### Örnek soru

> **Eski iOS 26.2 simülatörü — 8 GB**
> Uygulamaları Mac'te iPhone gibi denemeye yarayan sanal telefon. Son kullanım 24 Ağustos;
> şu an 26.5 sürümünü kullanıyorsun. Silinirse içindeki test uygulamaları da gider;
> gerekirse Xcode tek tıkla yeniden indirir.
> **Silelim mi?**

## Disk nereye gidiyor (tipik tablo)

| Kalem | Tipik boyut | Not |
|---|---|---|
| macOS'un kendisi (Sistem, Preboot, VM, güncellemeler) | 50–60 GB | Dokunulmaz. Güncelleme kurulunca artıkları temizlenir |
| iOS geliştirme (Xcode + simülatör + cihaz desteği) | 15–25 GB | Kullanılan sürüm kalır, eskiler gider |
| Yapay zekâ masaüstü uygulamalarının sanal makineleri | 5–15 GB | Uygulama kullanılıyorsa kalır |
| Uygulamalar | 10–20 GB | Kullanılmayanlar sorulur |
| Docker | değişken | `Docker.raw` gerçek kullanımdan büyük görünebilir (aşağıya bak) |
| Projeler ve bağımlılıkları | değişken | GitHub durumu kontrol edilir |
| Önbellekler | 2–15 GB | Kendiliğinden yeniden oluşur |

Not: "Kullanılan alan" rakamı Finder, Sistem Ayarları ve `df` arasında farklı görünür
(silinebilir alan, APFS anlık görüntüleri). Ölçüm için hep `df -h /System/Volumes/Data` kullan.

## Adımlar ve öğrenilmiş dersler

### 1. Önbellekler (güvenli)
Uygulamanın ✓ işaretli öğeleri. Tek soruda topluca önerilebilir.
- `npm cache clean --force` kullan, klasörü elle silme.
- `~/.npm/_npx/<hash>` klasörlerinden **çalışan bir MCP sunucusuna ait olanı silme**
  (`ps aux | grep _npx` ile kontrol et). Diğerleri silinebilir.

### 2. iOS simülatörleri ve cihaz desteği
```bash
xcrun simctl runtime list           # sürümler, boyut, son kullanım
xcrun simctl list devices           # cihazlar
xcrun simctl delete unavailable     # sürümü silinmiş cihazlar (zararsız)
xcrun simctl runtime delete <id>    # bir sürümü sil
```
- Kullanıcıya hangi simülatörde **hangi uygulamaların** kurulu olduğunu da göster
  (`~/Library/Developer/CoreSimulator/Devices/*/data/Containers/Bundle/Application`).
- Bir uygulamayı simülatörden kaldırmak için cihaz açık olmalı: `boot` → `uninstall` → `shutdown`.
- `~/Library/Developer/Xcode/iOS DeviceSupport`: bağlanan her iPhone sürümü için ~6 GB.
  Yalnızca güncel telefon sürümü kalsın.

### 3. Docker
```bash
docker system df            # gerçek kullanım
docker ps -a                # container'lar (compose projesi etiketiyle)
docker image prune -a       # kullanılmayan image'lar
```
- Container silmeden önce: hangi projeye ait, volume'da veri var mı (ör. veritabanı)? Sor.
- `~/Library/Containers/com.docker.docker/.../Docker.raw` silinen veriden sonra küçülmez.
  Küçültmek için:
  `docker run --privileged --pid=host --rm alpine nsenter -t 1 -m -u -i -n fstrim /var/lib`
- Docker güncellemesi yarım kalırsa `com.docker.install` klasöründe GB'larca artık kalır;
  güncellemeyi tamamlamak temizler.

### 4. Proje silme
Kullanıcının tercihi: **GitHub'da duruyorsa yerelde kalmasın.** Silmeden önce mutlaka:
```bash
git -C <proje> status --porcelain        # boş olmalı
git -C <proje> fetch
git -C <proje> rev-parse HEAD @{u}       # ikisi aynı olmalı
git -C <proje> stash list                # boş olmalı
git -C <proje> branch -vv                # gönderilmemiş dal var mı
git -C <proje> status --ignored --short  # gitignore'daki veri (PDF, model, .env) — GitHub'da YOK
```
- Gitignore'daki büyük veriyi kullanıcıya söyle: yeniden üretilebilir mi (ör. indirme betiği)?
- `.env` gibi dosyalarda API anahtarı varsa söyle: proje silinince iptal etmesini öner.
- GitHub'da yoksa ya da eksikse sor: **"önce GitHub'a göndereyim mi, komple silelim mi?"**
  Eski/deneme projeler çoğunlukla kaydedilmeden silinir.
- Gönderirken: varsayılan **private** repo; push reddedilirse `git pull --rebase` sonra push.
- Masaüstündeki bir prototip GitHub'daki bir projenin eski sürümüyse, onu o reponun
  `arsiv/` klasörüne commit'leyip silmek iyi bir yol.
- Silinen projeyi Claude hafızasına "SİLİNDİ, GitHub'da şurada" diye not et.
- Silinen klasör içinde duran kabuk "klasör yok" hatası verir; komutları `~` içinden çalıştır.

### 5. Uygulamalar
Rapordaki "son kullanım" tarihine göre sor. İş değişikliği gibi durumlar (artık kullanılmayan
kurumsal uygulamalar: Teams, Office, Slack…) en büyük kazançlardandır.
- Kaldırırken **artıklarını da** sil: `~/Library/Application Support/<ad>`, `Caches`,
  `Containers/<bundle-id>`, `Group Containers/*<bundle-id>`, `Preferences/<bundle-id>.plist`,
  `Saved Application State`, `HTTPStorages`, `WebKit`, `LaunchAgents`.
  Bundle kimliği: `mdls -name kMDItemCFBundleIdentifier /Applications/X.app`
- **Root sahipli uygulamalar** (raporda "yönetici şifresi ister"): `sudo` Claude'un kabuğunda
  çalışmaz (terminal yok). Bunun yerine şifre penceresi açan yol:
  ```bash
  osascript -e 'do shell script "rm -rf \"/Applications/X.app\"" with administrator privileges'
  ```
- Arka plan servisi varsa: `launchctl remove <label>`.
- Kullanıcı "verilerini de sil" derse tarayıcı profilleri dahil her şey gider; sormadan değil.

### 6. Gizli klasörler (`~/.xxx`) ve kabuk ayarları
- `~/.cache`, `~/.local`, araçların kendi klasörleri (`~/.codex`, `~/.cursor`…): ne olduğunu
  ve son kullanımını söyle; kaldırılmış bir aracınsa sor.
- Kaldırılan araçların `~/.zshrc` satırları (PATH, `_HOME=`): rapor bunları gösterir.
  Önce yedek al (`cp ~/.zshrc ~/.zshrc.yedek-$(date +%F)`), sonra satırı sil.

### 7. Medya ve diğerleri
- Hareketli duvar kâğıtları: `~/Library/Application Support/com.apple.wallpaper/aerials/videos`
  (her biri yüzlerce MB). Silinirse kullanıcı **sabit bir duvar kâğıdı seçmeli**, yoksa geri iner.
- İndirilenler: eski `.dmg/.pkg` uygulama bulur; büyük video/arşivleri tek tek sor.
- Bilgisayarın tamamında bir kopyası kalıp kalmadığını sorarsa `mdfind` ve Çöp Kutusu'na bak.

## Dokunma listesi (sormadan asla)

- macOS sistem klasörleri, `com.apple.*` veriler.
- Kullanıcının **şu an kullandığı** simülatör sürümü ve telefonunun cihaz desteği.
- Kullanılan yapay zekâ uygulamalarının sanal makine dosyaları (silinirse yeniden iner, uygulama bozulabilir).
- Çalışan süreçlerin klasörleri (MCP sunucuları, açık uygulamalar).
- `Documents`, `Desktop`, `Pictures` içindeki kişisel dosyalar (yalnızca sor, toplu önerme).

## Sonda kullanıcıya hatırlat

- Bekleyen macOS güncellemesi (eski güncelleme artıklarını da temizler).
- Temizlik için verilen izinler (ör. Terminal'e Tam Disk Erişimi) artık gerekmiyorsa geri alınsın.
- Silinen projelerde açıkta duran API anahtarları iptal edilsin.
- `~/.zshrc` yedeği, her şey yolundaysa silinebilir.
- Birkaç ayda bir: `/temizlik` ya da uygulamada **Tara**.
