# Full system test results

Date: 2026-12-02 (host)

## Passed

| Suite | Result |
|---|---|
| Flutter `flutter test` (stock_math + acceptance + ui_layout = 29) | PASS — shop exercise open 1300 / sell 350 / change 150 / expected 1650; legacy QR out of drawer; cash-only UI; restock sort; refund non-restock; sync idempotent |
| Backend `pytest` (5) | PASS — forecast synthetic / closed days / MAE / insufficient data |
| `scripts/full_system_test.py` (12) | PASS — health, forecast, sync idempotency, login page, dashboard auth |
| Acceptance math script | PASS |
| Owner web login → dashboard/forecast | PASS |
| Docker Postgres | Running (`cools_spot_db`, port 5433) |
| Flask API | Running at http://127.0.0.1:5000 |

## Blocked (needs you)

| Check | Status |
|---|---|
| Windows POS UI (`flutter run -d windows`) | **Blocked** — Developer Mode / symlink privilege |
| Android APK install on device | Not run (same symlink + physical device) |
| Physical camera scan | Device verification needed |
| Physical thermal printer | Device verification needed |

## Re-run commands

```powershell
cd c:\Users\Admin\Desktop\Shop
docker compose up -d
cd backend; python wsgi.py   # if not running

# other terminal
flutter test
cd backend; pytest -q
python scripts\full_system_test.py
```
