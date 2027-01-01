# Cim Enerji — Güneş Paneli Termal Analiz Robotu Mobil Uygulaması

**Teknik Şartnameye** uygun olarak **Flutter (Dart)** ile geliştirilmiş Android mobil uygulaması.

## Özellikler

- **Türkçe Karakter Desteği:** Uygulama arayüzü ve A4 PDF raporlarında sorunsuz Türkçe karakter gösterimi için `DejaVuSans.ttf` ve `DejaVuSans-Bold.ttf` paketlenmiş durumdadır.
- **Saha Dosyası Yüklenmeden Boş Ekran:** Uygulama açılışında örnek/varsayılan panel gösterilmez; yalnızca yüklediğiniz GES sahası / AutoCAD dosyasındaki paneller ve sıralar haritada yer alır.
- **AutoCAD / TürkÇizim ve Saha Dosyası Desteği:** **AutoCAD DXF (ASCII `.dxf`)**, **`.svg`**, **`.kml`**, **`.json`**, **`.csv`** ve **`.txt`** dosyaları desteklenir. DXF dosyalarında `LWPOLYLINE`, `POLYLINE`, `SOLID`/`3DFACE`, `LINE` kapalı dikdörtgenleri, `BLOCK`/`INSERT` ve `MINSERT` dizileri katman seçimiyle aktarılır. Türkçe Windows-1254 kodlaması desteklenir. İkili `.dwg` / `.ncz` dosyaları algılandığında DXF/SVG dönüşüm rehberi gösterilir.
- **Yakınlaştırılabilir / Kaydırılabilir Saha Haritası:** Yüklenen sahada sağlam paneller **yeşil**, hotspot/arızalı paneller **kırmızı**, Wi-Fi kopması nedeniyle eksik kalan aralıklar **gri** görünür.
- **2 Saniye Basılı Tutma (Jest Kontrolü):** Başlangıç paneline 2 saniye basılı tutularak parmak hareket yönüne (sola/sağa) sürüklenir; ayrı bir yön butonuna gerek kalmadan başlangıç noktası ve yön seçilir.
- **Masa ve Sıra Yapısı Tanımlama:** *"1 masa kaç sıralı?"* (`1, 2, 3 veya 4`) seçilebilir. Örnek: 2 sıralı masada 3. sıra otomatik olarak `2. Masa, 1. Sıra` şeklinde kaydedilir.
- **Numaralandırma Modu:** Hem sıra içi (`1, 2, 3...`) hem kümülatif (`21, 22...`) sayım desteklenir.
- **Anlık Termal İnceleme:** Kırmızı panele dokunulduğunda ölçülen sıcaklık, ortam farkı (`ΔT`), arıza bölgesi (**Üst / Orta / Alt**) ve diske kaydedilmiş termal `.png` görüntüsü açılır.
- **2 Lazer Mesafe Sensörü ve 5 sn Güvenlik Kuralı:**
  - `1. Sensör (Sayım)`: `1 cm – 2 cm` arası panel boşluğu → `+1 panel`
  - `2. Sensör (Ön Güvenlik)`: `2,5 cm` ve üzeri düşme tehlikesi → derhal durdur
  - `5 Saniye Kuralı`: Watchdog ping (`GET /ping`) takibi
- **Yerel Wi-Fi ve İnternetsiz ESP32 Yönlendirme:** Android native `WifiNetworkSpecifier` ve `bindProcessToNetwork` köprüsü ile `ESP32_Ustoz_AP` (`192.168.4.1`) ağına bağlanır.
- **Eksikleri Eşitle (Sync):** Wi-Fi kopmasında gri kalan panel aralıklarını ESP32 SD kartından otomatik tamamlar.
- **Anlık Oturum Kurtarma (SQLite):** Her panel sonucu anlık olarak yerel SQLite veritabanına yazılır. Uygulama yeniden açıldığında *"Yarım kalan tarama bulundu, devam edilsin mi?"* uyarısıyla kaldığı yerden geri yüklenir.
- **Otomatik Yedekli Sıfırlama:** *"Günlük Verileri Sıfırla"* → **Onayla / Reddet** penceresi açılır; **Onayla** seçildiğinde önce `.json` ve `.zip` (termal PNG'ler dahil) yedek alınır.
- **RAM Dostu Gün Sonu A4 PDF Raporu:** Özet ve başlık/tarih elle girilir; arızalı panellerin önceden diske kaydedilmiş küçük `.png` görselleri sayfa sayfa akış halinde A4 PDF'e gömülür. **Veri Doğruluğu Notu:** PDF raporuna yalnızca ESP32 donanımından gelen gerçek veriler işlenir.

## GitHub Üzerinden APK Alma

1. Bu projeyi GitHub deponuza yükleyin (`main` dalına push).
2. GitHub'da **Actions** sekmesini açın → **`Build Android APK`** iş akışı otomatik çalışacaktır.
3. İş akışı tamamlandığında sayfanın altındaki **Artifacts** bölümünden **`CimEnerji-Termal-Release-APK`** veya **`CimEnerji-Termal-Debug-APK`** dosyasını indirip Android cihazınıza kurabilirsiniz.
4. Sürüm yayınlamak için etiket (tag) gönderebilirsiniz:
   ```bash
   git tag v1.0.0
   git push origin v1.0.0
   ```
   Bu işlem otomatik olarak **GitHub Releases** altında indirilebilir APK oluşturur.

## Yerel Derleme

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

## Saha Dosyası Formatı

Hazır örnek şablon: [`assets/samples/ornek_ges_saha.json`](assets/samples/ornek_ges_saha.json)

ESP32 REST/JSON protokol ayrıntıları: [`docs/ESP32_PROTOKOL.md`](docs/ESP32_PROTOKOL.md)
