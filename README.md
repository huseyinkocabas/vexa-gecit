# Geçit 0.3.1

macOS 14+ için Discord ve Roblox erişim uygulaması. Ana ekrandaki **Discord** ve **Roblox** anahtarları hangi hizmetlerin yönlendirileceğini seçer; kapatılan hizmetin adları PAC'e girmez ve motor tarafından taşınmaz. Roblox açıkken Başlat, kurulu Roblox Player'ı kendisine özel proxy ortamıyla açar. Roblox zaten açıksa mevcut sürecin ortamı değiştirilemez: Roblox'tan normal biçimde çıkıp Roblox satırındaki **Aç** düğmesini kullanın.

## Arayüz

Tek ekran, kaydırma yok: durum halkanın renginden okunur (gri kapalı, turuncu bağlanıyor veya kısmi, yeşil bağlı, kırmızı hata). Ölçümler, kapsam ve **Ağ ayarlarını onar** (onay ister) **Tanılama** ekranındadır. Profil, şifreli DNS, motor sayaçları, ayrıntılı motor kaydı ve yardımcı servis dişli simgesindeki **Ayarlar** ekranındadır.

Menü çubuğundaki kalkan simgesi aynı işleri, simgenin altında ortalanan oklu bir balonda açar (360 × 560 pt). Panelin üstünde **Durum · Tanılama · Ayarlar** sekmeleri vardır. Durum sekmesinde:
- **Durum kartı:** rengi duruma göre değişir; Başlat, Durdur ve Tekrar dene buradadır.
- **Hizmet kartları:** Discord ve Roblox için birer kart: anahtar, ölçülen gecikme ve bağlıyken **Aç** düğmesi.
- **Son kontrol satırı:** son ölçümün zamanı ve **Test et** düğmesi.
- **En alt satır:** **Pencereyi aç**, ortada Vexa Media logosu ve sürüm, **Çık** (ayarları geri alır, ⌘Q).

Vexa Media logosu ana pencerenin alt satırında da yer alır. Koyu temada beyaz, açık temada siyah logo kullanılır. Logo dosyaları `Packaging/Marka/` klasöründedir; paketleme betiği bunları uygulamaya ekler.

## Discord masaüstü ve sesli görüşme

Sesli görüşmenin çalıştığı doğrulanan düzen, PAC adresinin Discord'a başlatırken doğrudan verildiği düzendir (11 Aralık 2026: ses sunucusu `*.discord.media` bağlantısı motor üzerinden kuruldu, görüşme çalıştı). Bağlıyken Discord satırındaki **Aç** düğmesi Discord'u bu biçimde açar; Discord açıksa önce onay alıp kapatır. Aynı işi terminalden `sh Scripts/discord-gecit-ile-ac.sh` yapar. Discord'un yalnızca sistem PAC'iyle normal açılışında sesin çalışıp çalışmadığı ayrıca doğrulanmadı. Ses akışı (UDP) doğrudan gider; motor UDP taşımaz.

## Bu değişikliğin teşhisi

23 Kasım 2026 tarihli yerel Player günlüğünde uygulama başlatma kaydı bulunuyor. İlk hata oturum açma ve oyuna katılmadan önce, başlangıç ayarlarında `HttpError: TlsVerificationFail`; sürüm isteğinde de `clientsettingscdn.roblox.com` için HTTP `-1` var. Installer'ın kurulumu tamamlaması ve tarayıcının açılması Player'ın aynı bağlantı yolunu kullandığını göstermiyor.

Ayrı ölçümde sistem DNS'i başlangıç alanına `195.175.254.2` döndürürken doğrulanmış HTTPS üzerinden şifreli DNS farklı CDN adresleri döndürdü. Doğrudan TLS isteği zaman aşımına uğradı. Eski PAC motoru üzerinden başlangıç HTTPS isteği başarılıydı. Kurulu Roblox binary'si libcurl ve `https_proxy`/`HTTPS_PROXY` desteği içeriyor. Sürece özel proxy ile yapılan ilk kısa gerçek Player denemesinde başlangıçtaki TLS hataları görülmedi ve uygulama ileri aşamaya geçti. Bu bulgular Player'ın tarayıcı PAC yoluna otomatik katılmadığını ve native HTTP istemcisinin açıkça yönlendirilmesi gerektiğini destekliyor.

**Giriş yapıldığı veya bir oyuna katılındığı doğrulanmadı.** Önceki hata UDP aşamasına ulaşmadan oluşuyor; bundan UDP engeli olduğu sonucu çıkarılmadı.

## Ağ yolları

| Trafik | Başlat etkin | Durdur / çıkış |
| --- | --- | --- |
| Discord | Mevcut PAC, DoH, TLS parçalama; çalışan profil korunur | Önceki PAC ayarları geri yüklenir |
| Roblox tarayıcı HTTPS | Mevcut PAC kapsamı | Önceki PAC ayarları geri yüklenir |
| Geçit ile açılmış Player HTTP/HTTPS | Yalnızca bu süreçte libcurl proxy ortamı; ayrı loopback köprü; Roblox adlarında DoH ve seçilen TLS profili | Köprü normal sistem DNS/TCP aktarımına geçer; kapalı port bırakılmaz |
| Player'ın kapsam dışı genel HTTP/HTTPS istekleri | Seçili DoH çözümleyicisi ve normal TCP/TLS; TLS parçalama uygulanmaz | Normal sistem DNS/TCP aktarımı |
| Player oyun UDP'si | Doğrudan; HTTP proxy içinden geçmez | Doğrudan |

Roblox köprüsü `127.0.0.1` üzerinde ayrı portta çalışır. Discord motorunun profili veya kabul kapsamı genişletilmez. Sürece `http_proxy`, `https_proxy` ve karşılık gelen büyük harfli değişkenler atanır; loopback adresleri hariç tutulur. Sistem geneli ortam (`launchctl setenv`), sistem DNS'i, sertifika güveni, rotalar ve güvenlik duvarı değiştirilmez. TLS doğrulaması kapatılmaz; TLS içeriği çözülmez.

0.3.1 düzeltmesi: Daha uzun Player izlemesinde, dinamik bölgesel API (`*.rover.na.roblox.net`) isteğinin kapsam dışı sayılıp sistem DNS'ine bırakıldığı ve engelleme adresine çözüldüğü görüldü. Aynı gözlenen sunucuda DoH ile normal TLS sertifika doğrulaması geçti. Sabit bir sunucu/IP/alan adı kuralı eklemek yerine yalnızca native köprünün genel ad çözümlemesi tutarlı hâle getirildi: etkin köprüde bütün genel adlar seçili DoH'yi kullanır; yalnızca mevcut hizmet kapsamı TLS parçalama alır. Yerel ve tek etiketli adlar sistem yolunda kalır. Durdur'da bütün native adlar tekrar sistem çözümleyicisini kullanır. DNS sağlayıcısı veya global DNS ayarı değiştirilmedi.

Ayrıca önceki Player günlüklerinin Başlat öncesinde yeni hata gibi tekrar yayımlanması önlendi. Çalışan kodun sürümü arayüzde ve `runtimeVersion` başlangıç kaydında gösterilir. Bir paket dosyasını yenilemek bellekteki eski uygulamayı güncellemez: eski Geçit oturumundan tam çıkış gerekir.

0.3.1 kontrolü: 62 otomatik test geçti. Gerçek Player'ın 45 saniyelik denemesinde native proxy kullanımı ve eşzamanlı dört Discord kontrolü doğrulandı; TLS doğrulama/el sıkışma hatası gözlenmedi (`build/roblox-native-probe-0.3.1.json`). Aşaması belirsiz bir zaman aşımı kaldı. Bu sonuç kullanıcı hesabında giriş veya oyuna katılma testi değildir.

Durdur/çıkış Roblox'u kapatmaz. Köprü yeni bağlantıları normal ağ yoluna geçirir ve o Roblox süreci kapandığında kendisi de kapanır. Geçit beklenmedik biçimde kapanırsa sahip süreç gözetimi aynı geçişi yapar. Sonraki Geçit oturumunda hâlâ açık olan Roblox için yeniden açma bilgisi gösterilir; çalışan sürece ortam enjekte edilmez. Paketlenmiş köprünün süreç adı `gecit-roblox-bridge` olduğundan eski Discord motoru temizliği onu sonlandırmaz.

Roblox veya başka bir oyun hizmeti UDP'de de engelleniyorsa bu sürüm o engeli aşmaz. Roblox'un resmî belgesi oyun başlatmada proxy sınırlaması, UDP 49152–65535 ve değişken oyun sunucusu IP'leri belirtir. Böyle bir sorun ancak oyuna katılma denemesindeki kanıtla ayrıca teşhis edilir; UDP taşıyan tünel gereksinimi varsa yerel HTTP proxy bunun yerine geçmez. Rastgele DNS/port/IP kuralları eklenmedi.

## Durumlar ve gizlilik

Web/API kontrolleri ile gerçek Player'ın köprü kullanımı ayrı gösterilir. Proxy'ye native istek gelmesi yalnızca bu yolun kullanıldığını gösterir; oturum açma veya oyuna katılmayı kanıtlamaz. Bu aşamalar **doğrulanmadı** kalır. Public kontrol listesi artık Player'ın `/v2/client-version/MacPlayer` başlangıç isteğini de içerir.

Player günlüklerinden yalnızca aşama, taşıma türü, sabit hata sınıfı ve varsa sayısal hata kodu çıkarılır. Ham satırlar, URL yolları/sorguları, parola, çerez, kullanıcı/oturum kimliği ve erişim belirteçleri Geçit günlüğüne kopyalanmaz. Paralel günlüklerde aşaması belli olmayan hata önceki başka bir isteğe atfedilmez. Önceki çalışmanın kayıtları arayüzde ayrı etiketlenir. Kurulum ve CrashHandler günlükleri Player oturumu sayılmaz.

Geçit günlüğü: `~/Library/Logs/Gecit/gecit.log`. Yeni native kayıt biçimi: `Roblox native stage=bootstrap transport=tcpTLS cause=tlsVerificationFailed`.

## Derleme ve tanılama

```sh
bash Scripts/test.sh
bash Scripts/build-app.sh
```

Çıktılar: `build/Geçit.app`, `dist/Gecit-0.3.1-arm64.zip`. Yerel ad-hoc imzalıdır; Network Extension yetkisi gerektirmez.

Sistem ayarlarını değiştirmeyen kontroller:

```sh
swift build --product gecit-engine
swift run gecit-probe
swift run gecit-probe --roblox-logs
```

`--roblox-logs` ham günlük yerine paylaşılabilir, sabit alanlardan oluşan tanılama JSON'u verir. İsteğe bağlı aşağıdaki test yeni bir Player sürecini 45 saniye gözler ve sonunda yalnızca testin açtığı Player'dan çıkmasını ister; giriş yapmaz. Roblox zaten açıksa testi atlar. Dinamik sunucu etiketleri tanılama çıktısına taşınmaz; yalnızca `regionalAPI` hizmet sınıfı kaydedilir.

```sh
swift run gecit-probe --native-smoke
```

Otomatik testler Discord kapsamı/profil ayrımı, PAC geri alma, native doğrudan moda geçiş, sahip süreç ölümü, Roblox süreciyle köprünün kapanması, aşama sınıflandırması, yarım yazılmış günlük satırları ve gizli bilgilerin tanılama çıktısına taşınmamasını denetler. Gerçek kullanıcı oturumu, oyun ve ayrıcalıklı SystemConfiguration uygulama/geri alma bu testlerin kapsamına girmez.

23 Kasım 2026 doğrulama kayıtları: 60 otomatik test geçti. Public motor denemesinde dokuz kontrol başarılı (`build/service-probe-0.3.0.json`). Projedeki NSWorkspace başlatma kodunu kullanan gerçek Player denemesinde native köprü istekleri gözlendi; başlangıç ve giriş hizmetlerine ait istekler vardı, aynı anda dört Discord kontrolü başarılıydı (`build/roblox-native-probe.json`). Önceki `TlsVerificationFail`/`SslConnectFail` tekrarlanmadı. Aşaması belirlenemeyen bir zaman aşımı kaydı bulundu; buna uydurma bir neden atanmadı. Giriş yapılmadı, oyun başlatılmadı ve UDP oyun oturumu doğrulanmadı. Canlı sistem PAC geri yüklemesi bu denemelerde uygulanmadı.

## Mac üzerinde kısa kabul testi

1. Eski Geçit'ten ⌘Q ile çıkın ve yeni paketi açın. Önceki DNS/PAC/manuel proxy ayarlarınızı kaydedin. Roblox açıksa normal biçimde kapatın.
2. Roblox anahtarı açıkken Başlat'a basın. Discord erişimini ve otomatik açılan Roblox'u kontrol edin. Tanılama'daki Roblox uygulaması bölümünde proxy kullanımının görüldüğünü bekleyin; tarayıcı sonucunu native başarı saymayın.
3. Roblox uygulamasında kendiniz oturum açın. Oyun bilgilerini/içeriklerini yükleyin, bir oyuna Play ile katılın ve oyun içinde gerçekten hareket edebildiğinizi doğrulayın. Aynı sırada Discord'da mesaj gönderin; gerekiyorsa sesli görüşme de deneyin.
4. Durdur'a basın. DNS/PAC/manuel proxy değerlerinin öncekiyle aynı olduğunu ve Roblox'un kapalı bir yerel proxy nedeniyle takılmadığını kontrol edin. Yeniden Başlat ve ⌘Q akışını da aynı biçimde deneyin. Pencerenin kırmızı kapatma düğmesi önceki davranış gibi uygulamayı menü çubuğunda tutar; tam çıkış ⌘Q'dur.
5. Sorun varsa **hangi aşama**, ekrandaki **sayısal hata kodu**, deneme saati ve Tanılama'daki Roblox uygulaması bölümünde görünen hata nedenini paylaşın. Gerekirse `--roblox-logs` çıktısını ekleyin. Ham Roblox günlüğü, giriş bağlantısı, çerez veya belirteç paylaşmanız gerekmez. Giriş başarılı olup yalnızca oyuna katılma başarısızsa bunu özellikle belirtin; UDP yolu ayrıca incelenir.

## Resmî kaynaklar

23 Kasım 2026 tarihinde kontrol edildi:

- [Roblox — Troubleshooting Education Networks](https://en.help.roblox.com/hc/en-us/articles/115005744663-Troubleshooting-Education-Networks): HTTP/HTTPS alanları, oyun başlatmada proxy sınırlaması, UDP ve değişken IP'ler.
- [Roblox — General Connection Problems](https://en.help.roblox.com/hc/en-us/articles/203312880-General-Connection-Problems): UDP 49152–65535 ve oyun bağlantısı sorunları.
- [Creator Hub — ClientSettings API](https://create.roblox.com/docs/cloud/reference/domains/clientsettings): MacPlayer sürüm bilgisi ve başlangıç API'si. CDN alanı ayrıca kurulu Player'ın gerçek günlüğünden doğrulandı.
- [libcurl ortam değişkenleri](https://curl.se/libcurl/c/libcurl-env.html): süreçte proxy ve NO_PROXY davranışı; Roblox'un kurulu sürümünde ayrıca ölçüldü.
- [Apple — NSWorkspace.OpenConfiguration.environment](https://developer.apple.com/documentation/appkit/nsworkspace/openconfiguration/environment): yeni uygulama örneğine özel ortam; sandbox'lı çağırıcıda ortamın yok sayıldığı sınırlaması. Geçit App Sandbox kullanmıyor.
- [Creator Hub — Authentication](https://create.roblox.com/docs/cloud/reference/domains/auth), [Games](https://create.roblox.com/docs/cloud/reference/domains/games), [Asset Delivery](https://create.roblox.com/docs/cloud/reference/domains/assetdelivery): HTTPS hizmetleri ile gerçek oturum/oyun sunucusu bağlantısının ayrımı.
