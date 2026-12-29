# ESP32 Haberleşme Protokolü (`ESP32_Ustoz_AP`)

Cim Enerji Termal Analiz mobil uygulaması, robot üzerindeki ESP32 kontrolcüsüyle
yerel Wi-Fi SoftAP ağı üzerinden HTTP/JSON ile haberleşir.

## 1. Varsayılan Ağ Bilgileri
- **Wi-Fi SSID:** `ESP32_Ustoz_AP`
- **Varsayılan IP:** `192.168.4.1`
- **Port:** `80`
- **İnternetsiz Yönlendirme:** Android uygulaması `bindProcessToNetwork` ile yerel trafiği doğrudan ESP32 Wi-Fi ağına yönlendirir.

## 2. Lazer Mesafe Sensör Kuralları
| Sensör | Eşik | Davranış |
| --- | --- | --- |
| 1. Sensör (Sayım Sensörü) | `1.0 cm – 2.0 cm` | İki panel arası boşluk algılanır, `+1 panel` sayılır. |
| 2. Sensör (Ön Güvenlik Sensörü) | `>= 2.5 cm` | Sıra sonu boşluğu / düşme tehlikesi! Robot derhal durur. |

## 3. 5 Saniye Güvenlik Kuralı (Watchdog)
Uygulama tarama sırasında her `1.5 sn` bir `GET /ping` isteği gönderir.
ESP32 `5 sn` boyunca canlılık sinyali almazsa (telefon şarjı bitmesi, uygulama kapanması vb.) güvenlik amacıyla motorları durdurmalıdır.

## 4. REST Uç Noktaları

### `GET /ping`
Watchdog canlılık kontrolü.
- Yanıt: `200 OK` (`{"ok": true}`)

### `GET /status`
Canlı sensör ve tarama verisi yoklaması (uygulama her 2 sn çağırır).
```json
{
  "state": "scanning",
  "sensor1_cm": 1.4,
  "sensor2_cm": 0.9,
  "battery": 84,
  "sdPending": 0,
  "currentPanel": 4,
  "events": [
    {
      "row": 1,
      "panel": 4,
      "status": "faulty",
      "temperatureC": 71.4,
      "ambientTempC": 34.2,
      "hotspotZone": "upper",
      "thermalMatrix": [[34.0, 35.1], [68.2, 71.4]],
      "timestamp": "2026-12-29T14:22:10Z"
    }
  ]
}
```
> **Not:** `thermalMatrix` yerine hazır küçük PNG adresi için `"thermalUrl": "/thermal/r1_p4.png"` gönderilebilir.

### `POST /start`
Robotu seçilen sıra, başlangıç paneli ve yönde başlatır.
```json
{
  "row": 1,
  "startPanel": 20,
  "totalPanels": 20,
  "direction": "rtl"
}
```
- `direction`: `"ltr"` (Soldan Sağa) veya `"rtl"` (Sağdan Sola)

### `POST /stop`
Robotu durdurur.

### `POST /sync` (SD Kart Eksik Veri Tamamlama)
Wi-Fi kopması sırasında gri/eksik kalan panel kayıtlarını SD karttan ister.
- İstek:
```json
{
  "missing": [
    { "row": 1, "panel": 3 },
    { "row": 1, "panel": 4 },
    { "row": 1, "panel": 5 }
  ]
}
```
- Yanıt:
```json
{
  "records": [
    {
      "row": 1,
      "panel": 3,
      "status": "ok",
      "temperatureC": 36.2,
      "fromSd": true
    }
  ]
}
```

### `GET /thermal/<dosya>.png` (İsteğe Bağlı)
ESP32 SD kartındaki arızalı panel termal `.png` dosyasını döndürür.

## 5. Termal Yönlendirme Kuralı
Uygulama, `direction == "rtl"` (sağdan-sola) iken gelen `thermalMatrix` dizisini isteğe bağlı olarak **yalnızca yatay** çevirir. Dikey eksen (`upper` / `middle` / `lower` — Üst / Orta / Alt) hiçbir zaman ters dönmez.

## 6. Veri Doğruluğu Kuralı
PDF raporuna yalnızca ESP32 üzerinden gelen veriler (`fromEsp32: true`) yazılır.
