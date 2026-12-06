---
description: Mac'te soru sorarak, tek tek ilerleyen kapsamlı disk temizliği
---

Kullanıcının Mac'inde kapsamlı bir disk temizliği yapacaksın. Ayrıntılı süreç ve
öğrenilmiş dersler `docs/rehber.md` içinde: **önce onu oku.** Aşağıdakiler değişmez kurallar.

## Kurallar

1. **Tek tek git.** Her mesajda **tek bir öğe** ve **tek bir evet/hayır sorusu**. Seçenek listesi,
   gruplar halinde toplu soru, A/B/C menüsü yok; kullanıcının kafası karışıyor.
   İstisna: kullanıcı açıkça "bunların hepsini sil" derse.
2. **Her öğe için aynı kalıp:** ne olduğu (sade Türkçe, teknik terimi açıkla) · boyutu ·
   son kullanım/değişiklik tarihi · silinirse ne kaybedilir · geri getirilebilir mi, nasıl.
   Sonra: **"Silelim mi?"**
3. **Sormadan silme yok.** "Kalsın" denen şeyi bir daha önerme.
4. **Proje silmeden önce GitHub'ı doğrula** (rehberdeki "Proje silme" adımları). Kullanıcının
   tercihi: GitHub'da duruyorsa yerelde kalmasın. GitHub'da olmayan ya da eksik olanı
   sorarken bunu açıkça söyle ve "önce GitHub'a göndereyim mi, yoksa komple silelim mi" diye sor.
5. Her silmeden sonra kısa doğrula (gerçekten gitti mi, ne kadar yer açıldı).
6. Bir öğe hakkında emin değilsen önce araştır (içine bak, git log, son tarih), sonra sor.
   Kullanıcı "bu ne, hatırlamıyorum" derse içeriğini özetle.

## Akış

1. Raporu al (hiçbir şey silmez):
   ```bash
   swift build -c release 2>/dev/null && .build/release/MacTemizlik --rapor
   ```
   `tercihler.local.md` varsa oku: önceki "kalsın" kararları orada.
2. Kullanıcıya **tek bir tablo** göster: disk ne kadar dolu, yer kimde (macOS, uygulamalar,
   geliştirme, projeler, önbellekler…). Kısa tut.
3. Önce zahmetsiz kazançlar: güvenli (✓) önbellekleri tek soruda öner ("hepsi kendiliğinden
   yeniden oluşur"). Bu, kuralın tek toplu istisnası.
4. Sonra büyükten küçüğe tek tek: simülatörler, Docker, eski projeler, kullanılmayan
   uygulamalar, kaldırılmış uygulama artıkları, gizli klasörler (`~/.xxx`), indirilenler.
5. Arada bir boş alanı söyle ("şu an X GB boş").
6. Bitince: başlangıç → son boş alan, silinenler, bilerek bırakılanlar ve kullanıcının
   kendi yapması gerekenler (macOS güncellemesi, izinleri geri alma, sızan anahtarları iptal vb.).
7. Kullanıcının "kalsın" kararlarını `tercihler.local.md`'ye yaz (gitignore'da, GitHub'a gitmez).
