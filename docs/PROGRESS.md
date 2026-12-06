# Cools Spot — progress checklist

| Area | Status | Notes |
|---|---|---|
| Flutter SDK 3.50.1 | implemented | `C:\flutter` |
| Android cmdline-tools | implemented | SDK packages install may need JDK 17 |
| Docker Postgres | implemented | `docker compose up -d` |
| Phase 1 offline POS | implemented | demo seed, receive, scoops, cash, receipt PDF, count/variance |
| Phase 2 ops | implemented | camera (flutter_zxing), roles, refunds, juice prep, shifts, reports, printer adapters |
| Phase 3 server | implemented | Flask sync API + owner dashboard + backup helpers |
| Phase 4 forecast + docs | implemented | Ridge + baseline, synthetic history, README, Sinhala guide |
| Automated tests | tested | `flutter test`, `pytest` |
| Windows run / release | device verification needed | Enable **Developer Mode** then `flutter run -d windows` / `scripts\build_release.ps1` |
| Android APK | device verification needed | SDK installed; JDK 17 recommended; same Developer Mode for symlinks |
| Physical camera | device verification needed | Windows webcam + Android rear camera |
| Physical printer XP-P502A | device verification needed | BT/USB pairing; Sinhala raster path stubbed |
| Public cloud HTTPS | blocked | needs your explicit approval |

## Commands that passed on this host
- `flutter test` — 16 passed
- `pytest` (backend) — 5 passed
- Flask `/api/health` + `/api/forecast/fish_bun` smoke OK
- `docker compose up -d` (Postgres on host port **5433**)
- QR labels generated under `assets/labels/`

## Next action
1. Turn on Windows **Developer Mode** (Settings opened via `ms-settings:developers`)
2. `flutter run -d windows`
3. `.\scripts\build_release.ps1` for Windows bundle + APK
4. Walk `docs/DEMO_SCRIPT_SI.md`
