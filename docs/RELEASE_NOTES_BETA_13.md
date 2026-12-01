# Fuin Mobile 1.0.0-Beta.13 — Sürüm Notları (Release Notes)

> **"Proton Pass İçe Aktarım, Proton Mail Autofill & İzin Sertleştirmesi"**  
> *Sürüm:* `1.0.0-beta.13`  
> *Yayın Tarihi:* Aralık 2026  
> *Mimari Standart:* Sıfır Bulut, Çevrimdışı-Öncelikli, P2P Eşitleme  

---

## 🌟 Beta 13 Neler Getiriyor?

Proton Pass CSV/JSON (`vaults`) içe aktarım desteği, `ch.protonmail.android` ve Compose ekranları için geliştirilmiş otomatik doldurma, gereksiz Android izinlerinin manifestten temizlenmesi, TOTP SHA-256/512 desteği ve Ayarlar destek kartı sunulur.

---

## 🛡️ Başlıca Değişiklikler ve İyileştirmeler

1. **Proton Pass CSV & JSON Tam İçe Aktarım (`src/services/importers/`):**
   - Proton Pass CSV dosyalarında `username` boşken `email` sütununun atlanması sorunu çözüldü; `vault` kategorileri, notlar, kredi kartları ve `data.json` formatı masaüstüyle birebir eşitlendi.

2. **Proton Mail Autofill & Minimum İzin Politikası (`AutofillDomainMatcher.kt`, `AutofillStructureParser.kt`, `app.json`):**
   - `ch.protonmail.android` gibi `.ch` uzantılı resmi uygulamalar, APK SHA-256 sertifika pinleme ve biyometrik doğrulama korunarak `proton.me` / `protonmail.com` alan adlarına eşlendi.
   - Jetpack Compose sanal metin/şifre alanlarının yakalanması güçlendirildi; `RECORD_AUDIO`, `SYSTEM_ALERT_WINDOW` ve depolama izinleri `tools:node="remove"` ile Android manifestinden kaldırıldı.

3. **TOTP SHA-256/512, Temiz Bağımlılıklar & Ayarlar Destek Kartı:**
   - TOTP motoruna SHA-256/SHA-512 desteği eklendi, üretim bağımlılıklarındaki `npm audit` uyarıları sıfırlandı ve Ayarlar en altına sade "Fuin'i Destekle" kartı eklendi.

---

## 🐞 Düzeltilen Hatalar
- Proton Pass CSV içe aktarımında kullanıcı adlarının boş kalması hatası giderildi.
- `ch.protonmail.android` uygulamasında `proton.me` kayıtlarının otomatik önerilmemesi sorunu çözüldü.

## ⚠️ Bilinen Sorunlar
- Uygulamaların kendi içinde Android Autofill Save sinyali göndermediği özel ekranlarda manuel olarak kutucuğa uzun basıp **"Otomatik Doldur → Fuin Kasasından Seç"** kullanılması gerekebilir (bir kez seçildiğinde otomatik olarak pinlenir).

## ⬆️ Güncelleme
- Kasa formatı değişti mi? Hayır, mevcut `.enc` kasaları ve masaüstü LAN P2P eşitlemesiyle tam uyumludur.

---

## 📦 Kurulum ve Bütünlük Doğrulama

| Platform | Dosya | Mimari |
|---|---|---|
| **Android** | [`Fuin-1.0.0-beta.13.apk`](https://github.com/Sombooo/FuinMobile/releases/download/v1.0.0-beta.13/Fuin-1.0.0-beta.13.apk) | Universal Android (arm64-v8a / armeabi-v7a / x86_64) |
| **Bütünlük** | [`SHA256SUMS.txt`](https://github.com/Sombooo/FuinMobile/releases/download/v1.0.0-beta.13/SHA256SUMS.txt) | SHA-256 Doğrulama |

```bash
sha256sum -c SHA256SUMS.txt
```
