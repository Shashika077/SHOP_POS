-- Applied automatically by backend/app/db.py ensure_schema().
-- Kept here for documentation and manual ops.

CREATE TABLE IF NOT EXISTS shops (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  mode TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS devices (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL REFERENCES shops(id),
  label TEXT NOT NULL,
  platform TEXT,
  is_active_counter BOOLEAN DEFAULT FALSE
);

CREATE TABLE IF NOT EXISTS sync_events (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL,
  device_id TEXT NOT NULL,
  sequence BIGINT NOT NULL,
  event_type TEXT NOT NULL,
  payload JSONB NOT NULL,
  created_at TIMESTAMPTZ NOT NULL,
  applied_at TIMESTAMPTZ,
  UNIQUE(shop_id, device_id, id)
);

CREATE TABLE IF NOT EXISTS sales_mirror (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL,
  bill_number TEXT,
  total_cents INTEGER NOT NULL,
  payment_type TEXT NOT NULL,
  business_date DATE NOT NULL,
  payload JSONB NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS daily_product_stats (
  shop_id TEXT NOT NULL,
  product_sku TEXT NOT NULL,
  business_date DATE NOT NULL,
  units_sold INTEGER NOT NULL DEFAULT 0,
  waste_units INTEGER NOT NULL DEFAULT 0,
  opening_stock INTEGER,
  closing_stock INTEGER,
  sold_out_early BOOLEAN DEFAULT FALSE,
  is_closed_day BOOLEAN DEFAULT FALSE,
  is_synthetic BOOLEAN DEFAULT FALSE,
  PRIMARY KEY (shop_id, product_sku, business_date)
);

CREATE TABLE IF NOT EXISTS sync_meta (
  shop_id TEXT PRIMARY KEY,
  last_received_at TIMESTAMPTZ
);
