# ABOT Driver (Flutter)

Aplikasi Android pendamping perangkat ABOT untuk pengemudi ojek online. Aplikasi mencari tujuan,
menghitung rute, memandu perjalanan, lalu mengirim rute dan perintah ke ABOT. ABOT menampilkan
panah belok di layarnya dan menemani pengemudi dengan suara.

- Firmware perangkat: [AbotDevices](https://github.com/kambingalam/AbotDevices)
  (pairing lewat aplikasi butuh firmware 3.58.0 atau lebih baru)
- APK siap pasang: [Releases](https://github.com/kambingalam/AbotFlutter/releases/latest)
- Flutter 3.47.7, Dart 3, Android (JDK 17, AGP 9.1, Gradle 9.3.1)

## Fitur

- Peta (flutter_map + MapTiler, cadangan OSM/HOT) dengan cache tile.
- Pencarian tempat lewat teks atau suara (Photon/Nominatim), tempat favorit, dan riwayat perjalanan.
- Pratinjau rute OSRM (jarak dan perkiraan waktu), navigasi heading-up, dan simulasi perjalanan.
- Dock status ABOT di halaman Peta, termasuk lagu yang sedang diputar.
- Musik: lagu dari Audius dan radio dari Radio Browser diputar di speaker ABOT.
- Onboarding: pairing Bluetooth dengan kode 6 angka + tombol ACTION, lalu Wi-Fi dan API key Groq
  dikirim ke ABOT tanpa kabel. Bila Bluetooth putus di tengah jalan, aplikasi kembali ke langkah
  Hubungkan tanpa menghapus isian.
- Update firmware ABOT (OTA) berdasarkan `manifest.json` di repo firmware.
- Halaman BLE Diagnostic dan log perangkat.
- Layanan latar belakang supaya navigasi tetap berjalan saat layar mati.

## Arsitektur

```
lib/
  config/    konfigurasi aplikasi (URL layanan, UUID BLE, kunci dari --dart-define)
  models/    model data
  screens/   14 layar: beranda, cari, pratinjau, navigasi, musik, riwayat, pengaturan,
             onboarding, BLE diagnostic, log perangkat, dll.
  services/  29 layanan: MQTT, setup BLE, GPS, OSRM, pencarian, OTA, musik, latar belakang, dll.
  widgets/   komponen UI
  theme/     warna dan gaya
```

State dikelola dengan Provider (`ChangeNotifier`). Komunikasi dengan ABOT:

- **MQTT TLS** (port 8883) sebagai jalur utama. Topik unik per perangkat didapat saat pairing,
  dan setiap sesi diawali `{"t":"auth","token":"..."}`.
- **BLE Nordic UART** hanya untuk setup dan diagnostik.
- Pesan berupa JSON satu baris. Format rute dijelaskan di `FIRMWARE_ROUTE_SPEC.md`.

## Konfigurasi

Kunci MapTiler tidak disimpan di repo. Salin `dart_defines.example.json` menjadi
`dart_defines.json` (sudah masuk `.gitignore`), isi `MAPTILER_KEY`, lalu jalankan:

```
flutter run --dart-define-from-file=dart_defines.json
```

Token dan topik MQTT juga tidak ada di repo: keduanya dikirim ABOT saat pairing dan disimpan di HP.

## Build dan uji

```
flutter pub get
flutter analyze
flutter test
flutter build apk --release --dart-define-from-file=dart_defines.json
```

`flutter test` menjalankan 27 unit test: validasi MQTT, parsing protokol ABOT, katalog musik,
jarak tempat, dan pemangkasan rute sebelum dikirim ke ABOT.

## CI

Setiap push ke `main` menjalankan workflow **Build APK** (`.github/workflows/build.yml`):
`flutter analyze`, `flutter test`, lalu `flutter build apk --release`. APK bisa diunduh dari
artifact `app-release.apk` di tab Actions (perlu login GitHub). Kunci MapTiler untuk CI diambil
dari secret repo `MAPTILER_KEY`; jika secret itu belum diisi, APK hasil CI memakai peta
OpenStreetMap.

## Rilis

APK untuk dipasang ada di halaman [Releases](https://github.com/kambingalam/AbotFlutter/releases/latest)
(tanpa login). Versi aplikasi diambil dari `version` di `pubspec.yaml` dengan format `nama+kode`,
misalnya `1.0.0+2`. Saat dibuka, aplikasi membandingkan versinya dengan tag rilis terbaru
(`vX.Y.Z`) dan menawarkan pembaruan jika ada versi yang lebih baru.

Langkah merilis versi baru:

1. Naikkan `version` di `pubspec.yaml` (nama versi dan kode build).
2. Commit dan push ke `main`, lalu tunggu workflow **Build APK** lulus.
3. Build APK rilis dengan `dart_defines.json`, buat tag `vX.Y.Z`, lalu terbitkan Release berisi APK itu.

APK masih ditandatangani kunci debug, jadi pembaruan hanya terpasang mulus jika APK lama dan baru
dibuat di PC yang sama. Jika Android menolak pembaruan, hapus aplikasi lama terlebih dahulu
(pairing ABOT perlu diulang).

## Keamanan

Hasil audit dan catatan perbaikan ada di `SECURITY_AUDIT_AbotFlutter.md`.

## Lisensi

Belum ditentukan.
