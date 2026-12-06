# Cools Spot

Offline-first POS (Flutter: Windows + Android) with Flask/PostgreSQL sync, owner dashboard, and fish-bun demand forecasting for a Sri Lankan ice cream & snack shop.

**Versions used on this host:** Flutter 3.50.1 / Dart 3.14.0 · Python 3.11.8 · Flask 3.0.0 · scikit-learn 1.5.2 · PostgreSQL 16 (Docker) · Drift 2.35 · flutter_zxing 4.0

## Quick start (Windows)

### 1. Database
```powershell
cd c:\Users\Admin\Desktop\Shop
docker compose up -d
```

### 2. Backend
```powershell
cd backend
copy .env.example .env
pip install -r requirements.txt
python wsgi.py
```
Dashboard: http://127.0.0.1:5000 — `owner` / `demo-owner-pass`

### 3. POS (Windows)
Enable **Developer Mode** first (Settings → System → For developers) so Flutter can create plugin symlinks. A settings page may already be open from setup.

```powershell
$env:Path = "C:\flutter\bin;" + $env:Path
cd c:\Users\Admin\Desktop\Shop
flutter pub get
flutter run -d windows
```
Demo PINs: owner `1234`, cashier `0000`

### 4. Tests
```powershell
flutter test
cd backend
pytest -q
```

### 5. Sample QR labels
```powershell
pip install qrcode[pil]
python backend/scripts/generate_labels.py
```

## Android
1. Install Android SDK (`ANDROID_HOME=%LOCALAPPDATA%\Android\Sdk`). Prefer **JDK 17** for `sdkmanager` / Gradle.
2. Enable Windows Developer Mode (Settings → Privacy & security → For developers) for plugin symlinks.
3. Accept licenses: `flutter doctor --android-licenses`
4. Device on same Wi-Fi: set API URL in app Settings to `http://<PC-LAN-IP>:5000`
5. Build: `flutter build apk --release` → `build\app\outputs\flutter-apk\app-release.apk`

## Windows release bundle
```powershell
flutter build windows --release
```
Output: `build\windows\x64\runner\Release\`

## Printer (candidate XPrinter XP-P502A 58mm)
- Android: Bluetooth pairing; enter MAC in Settings → Printer test path.
- Windows: USB driver from vendor; set address/port in Settings.
- Sinhala: PDF/raster path used when printer lacks Sinhala glyphs.
- **Physical print not verified on this host** until hardware is paired.

## Counter handover
1. Sync all pending events.
2. Owner backup.
3. Do not handover with unsent transactions.
4. Activate the new device only after restore.

## Production HTTPS
Public deployment and paid resources require your explicit approval. For production later: reverse proxy (Caddy/Nginx) with TLS, rotate `FLASK_SECRET_KEY` / `DEVICE_TOKEN` / owner password, restrict DB ports.

## Docs
- [Progress checklist](docs/PROGRESS.md)
- [5-minute demo script](docs/DEMO_SCRIPT_SI.md)
- [Owner/cashier guide (SI)](docs/OWNER_CASHIER_GUIDE_SI.md)
- [Project report](docs/PROJECT_REPORT.md)
- [Presentation outline](docs/PRESENTATION_OUTLINE.md)
