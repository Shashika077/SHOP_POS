# Cools Spot — project report

## Problem
Paper records at a small ice cream/snack counter make cash and stock differences hard to explain and tomorrow’s orders hard to plan. Staff need simple Sinhala controls; the counter must keep selling offline.

## Architecture
- **POS:** Flutter shared models/UI for Windows desktop and Android tablet; Drift/SQLite local ledger; event queue in the same DB transaction as business changes.
- **Server:** Flask + PostgreSQL for authenticated sync, owner reports, CSV export, forecasting.
- **Offline:** Counter is source of truth during outages; server applies events idempotently by event ID.

```mermaid
flowchart LR
  POS[Flutter POS SQLite]
  Q[Sync event queue]
  API[Flask API]
  PG[(PostgreSQL)]
  Dash[Owner dashboard]
  POS --> Q
  Q -->|batch push| API
  API --> PG
  Dash --> PG
```

## Database relationships (local)
Shop → Users, Devices, Products → Packs → BarcodeMaps; StockBalances; Sales → SaleLines; StockReceipts → Lines; Shifts → CashMovements; SyncEvents; JuiceBatches; StockCounts.

## Shop workflows
Receive (scan/manual) → preview base units → confirm once. Sell with recipe deductions (scoops in grams, juice in mL). Shift open/close with cash expected vs counted. Refunds separate money from stock returns.

## ML evaluation
Same-weekday baseline (up to 4 comparable weekdays) vs Ridge (weekday, lag1, lag7). Chronological walk-forward MAE. Closed days and missing rows excluded; early sell-outs flagged/preferred-excluded. Synthetic fish-bun history clearly labelled — not shop performance.

## Acceptance results
See `flutter test` and `pytest` — calculations for +150 toffee, 2080/30g ice cream variance, 1500 mL juice, LKR 7000 drawer, idempotent sale/sync, refund non-restock, printer-failure keeps sale.

## Limitations
- Physical camera/printer checks pending hardware.
- Android APK requires JDK 17 + SDK components on this host.
- ESC/POS adapter is a software path until a paired XP-P502A (or equivalent) is verified.
- Single active counter enforced in v1.
