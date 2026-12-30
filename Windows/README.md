# Vexa Geçit: Windows sürümü

Mac uygulamasının Windows karşılığı. Aynı motor, aynı profiller ve aynı ekranlar; C# ve Avalonia ile yazıldı. Mac kodundan ayrı durur, onu değiştirmez.

**Durum: Windows'ta henüz denenmedi.** Motor ve arayüz Mac'te gerçek Discord ve Roblox sunucularına karşı denendi. Windows'a özgü kısım (proxy ayarı, Discord ve Roblox'u açma, bildirim alanı) yalnızca derlendi. Deneme adımları: [DENEME-LISTESI.md](DENEME-LISTESI.md).

## Klasörler

| Yol | İçerik |
| --- | --- |
| `kaynak/Cekirdek/Temel` | Alan adları, PAC, TLS ayrıştırma, DNS iletileri |
| `kaynak/Cekirdek/Motor` | Yerel proxy, şifreli DNS, motor süreci |
| `kaynak/Cekirdek/Platform` | Windows proxy ayarı, Discord/Roblox, açılış kaydı; testler için benzetim |
| `kaynak/Cekirdek/Uygulama` | Durum, doğrulama, profil seçimi, ağ taraması, tanılama dosyası |
| `kaynak/Uygulama` | Avalonia arayüzü ve bildirim alanı simgesi |
| `testler` | Dış kütüphanesiz test çalıştırıcısı |
| `paket` | ZIP'e giren BENİOKU ve lisans metinleri |

## Komutlar

.NET SDK 10 bu klasörün içinde, `.araclar/dotnet` altında durur ve git'e girmez. Yeni bir bilgisayarda Microsoft'un `dotnet-install.sh` betiği `--install-dir .araclar/dotnet` ile çalıştırılır.

```sh
sh betikler/test.sh                  # yerel testler
sh betikler/test.sh --ag             # gerçek Discord ve Roblox sunucularına karşı
sh betikler/onizleme.sh /tmp/ekranlar  # bütün ekranları PNG'ye çizer
sh betikler/yayinla.sh               # dist/Vexa-Gecit-<sürüm>-windows-x64.zip
```

Mac'te çalıştırılan geliştirme sürümü gerçek ağ ayarlarına dokunmaz; proxy ayarı bellekte tutulur.

## Mac sürümünden farkları

- Yönetici yetkili yardımcı servis yok. Windows'ta kullanıcının kendi proxy ayarı yönetici izni olmadan değişir.
- Proxy ayarı değişmeden önce eski hâli diske yazılır. Uygulama çökerse motor süreci, bilgisayar kapanırsa bir sonraki açılış ayarı geri alır.
- Geçit açıkken Windows'un "Ayarları otomatik algıla" seçeneği kapatılır, Durdur'da eski hâline döner.
- `Tanılama › Tanılama dosyasını kaydet` günlükleri ve bilgisayara özgü denetimleri tek ZIP'te toplar.
- Komut satırı: `VexaGecit.exe --onar` proxy ayarını geri alır, `VexaGecit.exe --oz-denetim sonuc.txt` Windows'a özgü kısımları denetler.

## Yayınlama

Güncelleme denetimi, dosya adında `windows` geçen yayınları arar; adı değiştirme. Sürüm numarası `Directory.Build.props` ve `GecitInfo.cs` içinde aynı olmalı; betik denetler.
