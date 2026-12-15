from uuid import uuid4

import psycopg2
import psycopg2.extras
from flask import current_app, g


def get_conn():
    if "db_conn" not in g:
        g.db_conn = psycopg2.connect(current_app.config["DATABASE_URL"])
        g.db_conn.autocommit = False
    return g.db_conn


def close_conn(_=None):
    conn = g.pop("db_conn", None)
    if conn is not None:
        conn.close()


def init_app(app):
    app.teardown_appcontext(close_conn)
    with app.app_context():
        ensure_schema()


SCHEMA_SQL = """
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

CREATE TABLE IF NOT EXISTS catalog_stock_returns (
  shop_id TEXT NOT NULL,
  refund_id TEXT NOT NULL,
  original_sale_id TEXT,
  PRIMARY KEY (shop_id, refund_id)
);

CREATE TABLE IF NOT EXISTS daily_product_stats (
  shop_id TEXT NOT NULL,
  product_sku TEXT NOT NULL,
  business_date DATE NOT NULL,
  units_sold INTEGER,
  waste_units INTEGER NOT NULL DEFAULT 0,
  opening_stock INTEGER,
  closing_stock INTEGER,
  sold_out_early BOOLEAN DEFAULT FALSE,
  is_closed_day BOOLEAN DEFAULT FALSE,
  is_synthetic BOOLEAN DEFAULT FALSE,
  PRIMARY KEY (shop_id, product_sku, business_date)
);

CREATE TABLE IF NOT EXISTS shop_weekly_hours (
  shop_id TEXT NOT NULL,
  weekday INTEGER NOT NULL,
  is_closed BOOLEAN NOT NULL DEFAULT FALSE,
  open_time TEXT,
  close_time TEXT,
  PRIMARY KEY (shop_id, weekday)
);

CREATE TABLE IF NOT EXISTS calendar_days (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL,
  day_date DATE NOT NULL,
  status TEXT NOT NULL,
  open_time TEXT,
  close_time TEXT,
  closure_reason TEXT,
  reopen_date DATE,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE(shop_id, day_date)
);

CREATE TABLE IF NOT EXISTS calendar_notes (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL,
  day_date DATE NOT NULL,
  body TEXT NOT NULL,
  visibility TEXT NOT NULL,
  created_by TEXT,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS calendar_reminders (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL,
  title TEXT NOT NULL,
  audience TEXT NOT NULL,
  repeat_rule TEXT NOT NULL,
  due_date DATE NOT NULL,
  due_time TEXT,
  weekday INTEGER,
  active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS calendar_reminder_completions (
  id TEXT PRIMARY KEY,
  reminder_id TEXT NOT NULL REFERENCES calendar_reminders(id) ON DELETE CASCADE,
  occurrence_date DATE NOT NULL,
  completed_by TEXT,
  completed_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE(reminder_id, occurrence_date)
);

CREATE TABLE IF NOT EXISTS forecast_leftovers (
  shop_id TEXT NOT NULL,
  product_sku TEXT NOT NULL,
  leftover INTEGER NOT NULL,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (shop_id, product_sku)
);

CREATE TABLE IF NOT EXISTS sync_meta (
  shop_id TEXT PRIMARY KEY,
  last_received_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS catalog_products (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL,
  sku TEXT NOT NULL,
  name_en TEXT NOT NULL,
  name_si TEXT NOT NULL,
  category TEXT NOT NULL,
  stock_unit TEXT NOT NULL,
  image_key TEXT,
  kind TEXT NOT NULL DEFAULT 'sellable',
  base_unit TEXT NOT NULL DEFAULT 'piece',
  track_stock BOOLEAN NOT NULL DEFAULT TRUE,
  reorder_level INTEGER NOT NULL DEFAULT 10,
  is_sellable BOOLEAN NOT NULL DEFAULT TRUE,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE(shop_id, sku)
);

CREATE TABLE IF NOT EXISTS catalog_variants (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL,
  sellable_product_id TEXT NOT NULL REFERENCES catalog_products(id) ON DELETE CASCADE,
  name_en TEXT NOT NULL,
  name_si TEXT NOT NULL,
  flavour_label TEXT,
  size_label TEXT,
  scoop_count INTEGER NOT NULL DEFAULT 0,
  selling_price_cents INTEGER NOT NULL DEFAULT 0,
  is_default BOOLEAN NOT NULL DEFAULT FALSE,
  is_active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS catalog_recipe_ingredients (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL,
  variant_id TEXT,
  sellable_product_id TEXT NOT NULL REFERENCES catalog_products(id) ON DELETE CASCADE,
  stock_item_id TEXT NOT NULL REFERENCES catalog_products(id) ON DELETE CASCADE,
  qty_in_base_unit INTEGER NOT NULL,
  note TEXT
);

CREATE TABLE IF NOT EXISTS catalog_suppliers (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL,
  name TEXT NOT NULL,
  phone TEXT,
  note TEXT,
  is_active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS catalog_purchases (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL,
  supplier_id TEXT,
  delivery_ref TEXT,
  purchased_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  total_cost_cents INTEGER NOT NULL DEFAULT 0,
  note TEXT
);

CREATE TABLE IF NOT EXISTS catalog_batches (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL,
  product_id TEXT NOT NULL REFERENCES catalog_products(id) ON DELETE CASCADE,
  purchase_id TEXT,
  batch_code TEXT,
  qty_purchased INTEGER NOT NULL,
  qty_remaining INTEGER NOT NULL,
  cost_cents INTEGER NOT NULL DEFAULT 0,
  supplier_id TEXT,
  purchased_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  expiry_date DATE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS catalog_adjustments (
  id TEXT PRIMARY KEY,
  shop_id TEXT NOT NULL,
  product_id TEXT NOT NULL REFERENCES catalog_products(id) ON DELETE CASCADE,
  qty INTEGER NOT NULL,
  reason TEXT NOT NULL,
  note TEXT,
  operator_id TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS catalog_packs (
  id TEXT PRIMARY KEY,
  product_id TEXT NOT NULL REFERENCES catalog_products(id) ON DELETE CASCADE,
  label TEXT NOT NULL,
  label_si TEXT NOT NULL,
  units_per_pack INTEGER NOT NULL DEFAULT 1,
  selling_price_cents INTEGER NOT NULL DEFAULT 0,
  barcode TEXT,
  is_default_sell BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS catalog_stock (
  product_id TEXT PRIMARY KEY REFERENCES catalog_products(id) ON DELETE CASCADE,
  quantity INTEGER NOT NULL DEFAULT 0,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS catalog_scoop (
  product_id TEXT PRIMARY KEY REFERENCES catalog_products(id) ON DELETE CASCADE,
  scoop_grams INTEGER NOT NULL DEFAULT 60,
  empty_tub_tare_grams INTEGER NOT NULL DEFAULT 80
);
"""


def ensure_schema():
    """Create tables once. Gunicorn workers take an advisory lock so they do not race."""
    conn = get_conn()
    lock_key = 87423101
    with conn.cursor() as cur:
        cur.execute("SELECT pg_advisory_lock(%s)", (lock_key,))
    conn.commit()
    try:
        try:
            with conn.cursor() as cur:
                cur.execute(SCHEMA_SQL)
            conn.commit()
        except Exception as exc:
            conn.rollback()
            # Another process may have created the same type a moment earlier.
            msg = str(exc).lower()
            if "already exists" not in msg and "duplicate" not in msg:
                raise
        # Older installs may still have NOT NULL on units_sold.
        try:
            with conn.cursor() as cur:
                cur.execute(
                    "ALTER TABLE daily_product_stats ALTER COLUMN units_sold DROP NOT NULL"
                )
            conn.commit()
        except Exception:
            conn.rollback()
        # Additive columns for older catalog_products installs.
        alters = [
            "ALTER TABLE catalog_products ADD COLUMN IF NOT EXISTS kind TEXT NOT NULL DEFAULT 'sellable'",
            "ALTER TABLE catalog_products ADD COLUMN IF NOT EXISTS base_unit TEXT NOT NULL DEFAULT 'piece'",
            "ALTER TABLE catalog_products ADD COLUMN IF NOT EXISTS track_stock BOOLEAN NOT NULL DEFAULT TRUE",
            "ALTER TABLE catalog_products ADD COLUMN IF NOT EXISTS reorder_level INTEGER NOT NULL DEFAULT 10",
            "UPDATE catalog_products SET kind = CASE WHEN is_sellable = FALSE THEN 'stock' ELSE 'sellable' END WHERE kind IS NULL OR kind = ''",
            "UPDATE catalog_products SET base_unit = stock_unit WHERE base_unit IS NULL OR base_unit = ''",
        ]
        for sql in alters:
            try:
                with conn.cursor() as cur:
                    cur.execute(sql)
                conn.commit()
            except Exception:
                conn.rollback()
    finally:
        with conn.cursor() as cur:
            cur.execute("SELECT pg_advisory_unlock(%s)", (lock_key,))
        conn.commit()


def apply_events(shop_id, device_id, events):
    """Idempotent apply: each event id committed once."""
    conn = get_conn()
    acked = []
    try:
        with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
            cur.execute(
                # Live POS sync creates a live shop; demo shops are seeded separately.
                "INSERT INTO shops(id, name, mode) VALUES (%s,%s,%s) ON CONFLICT DO NOTHING",
                (shop_id, "Cools Spot", "live"),
            )
            for ev in events:
                eid = ev["id"]
                cur.execute(
                    """
                    INSERT INTO sync_events(id, shop_id, device_id, sequence, event_type, payload, created_at, applied_at)
                    VALUES (%s,%s,%s,%s,%s,%s::jsonb,%s, NOW())
                    ON CONFLICT (id) DO NOTHING
                    """,
                    (
                        eid,
                        shop_id,
                        device_id,
                        ev["sequence"],
                        ev["eventType"],
                        psycopg2.extras.Json(ev.get("payload") or {}),
                        ev.get("createdAt"),
                    ),
                )
                if cur.rowcount:
                    _mirror_event(cur, shop_id, ev)
                acked.append(eid)
            cur.execute(
                """
                INSERT INTO sync_meta(shop_id, last_received_at) VALUES (%s, NOW())
                ON CONFLICT (shop_id) DO UPDATE SET last_received_at = EXCLUDED.last_received_at
                """,
                (shop_id,),
            )
        conn.commit()
        return acked
    except Exception:
        conn.rollback()
        raise


def _mirror_event(cur, shop_id, ev):
    payload = ev.get("payload") or {}
    etype = ev.get("eventType")
    if etype == "sale":
        # Prefer the original shop business date from the POS payload.
        biz = payload.get("businessDate")
        if not biz:
            from datetime import datetime, timezone, timedelta

            # Sri Lanka / Colombo = UTC+5:30
            biz = (
                datetime.now(timezone.utc) + timedelta(hours=5, minutes=30)
            ).date().isoformat()
        cur.execute(
            """
            INSERT INTO sales_mirror(id, shop_id, bill_number, total_cents, payment_type, business_date, payload)
            VALUES (%s,%s,%s,%s,%s,%s,%s::jsonb)
            ON CONFLICT (id) DO NOTHING
            """,
            (
                payload.get("saleId"),
                shop_id,
                payload.get("billNumber"),
                payload.get("totalCents") or 0,
                payload.get("paymentType") or "cash",
                biz,
                psycopg2.extras.Json(payload),
            ),
        )
        # A retried checkout can have a fresh event ID but the same sale ID.
        if cur.rowcount:
            _apply_stock_changes(cur, shop_id, payload.get("stockDeductions"), -1)
            _rollup_sale_lines(cur, shop_id, payload, biz)
    elif etype == "refund":
        returns = payload.get("stockReturns")
        if returns is None:
            returns = [
                {"productId": pid, "qty": qty}
                for pid, qty in (payload.get("returnToStock") or {}).items()
            ]
        if not returns:
            return
        cur.execute(
            """
            INSERT INTO catalog_stock_returns(shop_id, refund_id, original_sale_id)
            VALUES (%s,%s,%s) ON CONFLICT DO NOTHING
            """,
            (shop_id, payload.get("refundId") or ev["id"], payload.get("originalSaleId")),
        )
        if cur.rowcount:
            _apply_stock_changes(cur, shop_id, returns, 1)
    elif etype == "product_create":
        _upsert_product_from_payload(cur, shop_id, payload, create=True)
    elif etype == "recipe_set":
        _apply_recipe_set(cur, shop_id, payload)
    elif etype == "stock_receive":
        for i, line in enumerate(payload.get("lines", [payload])):
            receipt = payload.get("receiptId") or payload.get("purchaseId")
            _apply_stock_receive(cur, shop_id, {
                **line,
                "purchaseId": line.get("purchaseId") or receipt,
                "batchId": line.get("batchId") or f"{receipt or ev['id']}:{i}",
            })
    elif etype in ("stock_waste", "waste"):
        _apply_stock_waste(cur, shop_id, payload)
    elif etype == "product_update":
        _upsert_product_from_payload(cur, shop_id, payload, create=False)
    elif etype == "stock_adjust":
        pid = payload.get("productId")
        if not _has_product(cur, shop_id, pid):
            return
        if "set" in payload and payload.get("set") is not None:
            qty = int(payload["set"])
        else:
            cur.execute("SELECT quantity FROM catalog_stock WHERE product_id=%s", (pid,))
            row = cur.fetchone()
            base = row["quantity"] if row else 0
            qty = base + int(payload.get("delta") or 0)
        cur.execute(
            """
            INSERT INTO catalog_stock(product_id, quantity, updated_at)
            VALUES (%s,%s,NOW())
            ON CONFLICT (product_id) DO UPDATE
              SET quantity = EXCLUDED.quantity, updated_at = NOW()
            """,
            (pid, max(0, qty)),
        )
    elif etype == "calendar_upsert":
        _apply_calendar_payload(cur, shop_id, payload)
    elif etype == "calendar_task_done":
        _apply_calendar_task_done(cur, payload)
    elif etype == "forecast_leftover":
        sku = payload.get("sku") or "fish_bun"
        leftover = int(payload.get("leftover") or 0)
        cur.execute(
            """
            INSERT INTO forecast_leftovers(shop_id, product_sku, leftover, updated_at)
            VALUES (%s,%s,%s,NOW())
            ON CONFLICT (shop_id, product_sku) DO UPDATE
              SET leftover = EXCLUDED.leftover, updated_at = NOW()
            """,
            (shop_id, sku, leftover),
        )


def _has_product(cur, shop_id, pid):
    # Demo products are seeded locally and may never have a product_create.
    if not pid:
        return False
    cur.execute(
        "SELECT 1 FROM catalog_products WHERE id=%s AND shop_id=%s",
        (pid, shop_id),
    )
    return cur.fetchone() is not None


def _apply_stock_changes(cur, shop_id, changes, direction):
    """Mirror the POS allocations, independent of later edits to a recipe."""
    for line in changes or []:
        pid = line.get("productId")
        qty = int(line.get("qty") or 0)
        if qty <= 0 or not _has_product(cur, shop_id, pid):
            continue
        delta = direction * qty
        # Flat legacy stock has no batch. Older opening batches may also only
        # exist on the counter. Both still change the item's total balance.
        if line.get("batchId"):
            cur.execute(
                """
                UPDATE catalog_batches SET qty_remaining = GREATEST(0, qty_remaining + %s)
                WHERE id=%s AND shop_id=%s AND product_id=%s
                """,
                (delta, line["batchId"], shop_id, pid),
            )
        cur.execute(
            """
            INSERT INTO catalog_stock(product_id, quantity) VALUES (%s, GREATEST(0, %s))
            ON CONFLICT (product_id) DO UPDATE
              SET quantity = GREATEST(0, catalog_stock.quantity + %s), updated_at = NOW()
            """,
            (pid, delta, delta),
        )


def _apply_calendar_payload(cur, shop_id, payload):
    kind = payload.get("kind") or ""
    if kind == "weekly_hours":
        cur.execute(
            """
            INSERT INTO shop_weekly_hours(shop_id, weekday, is_closed, open_time, close_time)
            VALUES (%s,%s,%s,%s,%s)
            ON CONFLICT (shop_id, weekday) DO UPDATE SET
              is_closed=EXCLUDED.is_closed,
              open_time=EXCLUDED.open_time,
              close_time=EXCLUDED.close_time
            """,
            (
                shop_id,
                int(payload.get("weekday") or 0),
                bool(payload.get("isClosed")),
                payload.get("openTime"),
                payload.get("closeTime"),
            ),
        )
    elif kind == "calendar_day":
        cur.execute(
            """
            INSERT INTO calendar_days(
              id, shop_id, day_date, status, open_time, close_time,
              closure_reason, reopen_date, updated_at
            ) VALUES (%s,%s,%s,%s,%s,%s,%s,%s,NOW())
            ON CONFLICT (shop_id, day_date) DO UPDATE SET
              status=EXCLUDED.status,
              open_time=EXCLUDED.open_time,
              close_time=EXCLUDED.close_time,
              closure_reason=EXCLUDED.closure_reason,
              reopen_date=EXCLUDED.reopen_date,
              updated_at=NOW()
            """,
            (
                payload.get("id"),
                shop_id,
                payload.get("dayDate"),
                payload.get("status") or "open",
                payload.get("openTime"),
                payload.get("closeTime"),
                payload.get("closureReason"),
                payload.get("reopenDate"),
            ),
        )
    elif kind == "calendar_note":
        cur.execute(
            """
            INSERT INTO calendar_notes(id, shop_id, day_date, body, visibility, updated_at)
            VALUES (%s,%s,%s,%s,%s,NOW())
            ON CONFLICT (id) DO UPDATE SET
              body=EXCLUDED.body,
              visibility=EXCLUDED.visibility,
              updated_at=NOW()
            """,
            (
                payload.get("id"),
                shop_id,
                payload.get("dayDate"),
                payload.get("body") or "",
                payload.get("visibility") or "staff",
            ),
        )
    elif kind == "calendar_note_update":
        cur.execute(
            """
            UPDATE calendar_notes
               SET body=%s, visibility=%s, updated_at=NOW()
             WHERE id=%s
            """,
            (
                payload.get("body") or "",
                payload.get("visibility") or "staff",
                payload.get("id"),
            ),
        )
    elif kind == "calendar_reminder":
        cur.execute(
            """
            INSERT INTO calendar_reminders(
              id, shop_id, title, audience, repeat_rule, due_date, due_time, weekday, active
            ) VALUES (%s,%s,%s,%s,%s,%s,%s,%s,TRUE)
            ON CONFLICT (id) DO UPDATE SET
              title=EXCLUDED.title,
              audience=EXCLUDED.audience,
              repeat_rule=EXCLUDED.repeat_rule,
              due_date=EXCLUDED.due_date,
              due_time=EXCLUDED.due_time,
              weekday=EXCLUDED.weekday
            """,
            (
                payload.get("id"),
                shop_id,
                payload.get("title") or "",
                payload.get("audience") or "both",
                payload.get("repeatRule") or "one_time",
                payload.get("dueDate"),
                payload.get("dueTime"),
                payload.get("weekday"),
            ),
        )
    elif kind == "calendar_task_done":
        _apply_calendar_task_done(cur, payload)


def _apply_calendar_task_done(cur, payload):
    reminder_id = payload.get("reminderId")
    occurrence = payload.get("occurrenceDate")
    if not reminder_id or not occurrence:
        return
    cur.execute(
        """
        INSERT INTO calendar_reminder_completions(id, reminder_id, occurrence_date, completed_at)
        VALUES (%s,%s,%s,NOW())
        ON CONFLICT (reminder_id, occurrence_date) DO NOTHING
        """,
        (payload.get("id") or f"{reminder_id}:{occurrence}", reminder_id, occurrence),
    )
    next_due = payload.get("nextDueDate")
    if next_due:
        cur.execute(
            "UPDATE calendar_reminders SET due_date=%s WHERE id=%s",
            (next_due, reminder_id),
        )


def _rollup_sale_lines(cur, shop_id, payload, business_date):
    """Aggregate POS line items into daily_product_stats (idempotent by sale lines).

    Demo/practice shops do not advance live forecast progress.
    Re-applying the same sale id does not change daily totals (sale mirror PK).
    """
    cur.execute("SELECT mode FROM shops WHERE id=%s", (shop_id,))
    shop = cur.fetchone()
    mode = (shop or {}).get("mode") if isinstance(shop, dict) else (shop[0] if shop else None)
    if mode == "demo":
        return

    lines = payload.get("lines") or []
    if not lines:
        return
    # Only roll up when this sale was newly inserted (avoids double count).
    # Caller already used ON CONFLICT DO NOTHING; check if row exists with our payload.
    sale_id = payload.get("saleId")
    if not sale_id:
        return
    # Sum quantities by product sku for this sale once via a sale_line_rollup marker.
    cur.execute(
        """
        CREATE TABLE IF NOT EXISTS sale_line_rollup (
            sale_id TEXT PRIMARY KEY,
            shop_id TEXT NOT NULL,
            applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
        )
        """
    )
    cur.execute(
        "INSERT INTO sale_line_rollup(sale_id, shop_id) VALUES (%s,%s) ON CONFLICT DO NOTHING",
        (sale_id, shop_id),
    )
    if cur.rowcount == 0:
        return

    by_sku = {}
    for line in lines:
        sku = (line.get("sku") or "").strip()
        if not sku:
            continue
        by_sku[sku] = by_sku.get(sku, 0) + int(line.get("quantity") or 0)

    for sku, qty in by_sku.items():
        if qty <= 0:
            continue
        cur.execute(
            """
            INSERT INTO daily_product_stats(
                shop_id, product_sku, business_date, units_sold,
                waste_units, opening_stock, closing_stock,
                sold_out_early, is_closed_day, is_synthetic
            )
            VALUES (%s,%s,%s,%s,0,0,0,FALSE,FALSE,FALSE)
            ON CONFLICT (shop_id, product_sku, business_date) DO UPDATE
              SET units_sold = daily_product_stats.units_sold + EXCLUDED.units_sold
            """,
            (shop_id, sku, business_date, qty),
        )


def _apply_recipe_set(cur, shop_id, payload):
    sellable_id = payload.get("sellableProductId")
    if not sellable_id:
        return
    variant_id = payload.get("variantId")
    if variant_id:
        cur.execute(
            "DELETE FROM catalog_recipe_ingredients WHERE variant_id=%s",
            (variant_id,),
        )
    else:
        cur.execute(
            """
            DELETE FROM catalog_recipe_ingredients
            WHERE sellable_product_id=%s AND variant_id IS NULL
            """,
            (sellable_id,),
        )
    for line in payload.get("lines") or []:
        stock_id = line.get("stockItemId")
        qty = int(line.get("qty") or 0)
        if not stock_id or qty <= 0:
            continue
        cur.execute(
            """
            INSERT INTO catalog_recipe_ingredients(
              id, shop_id, variant_id, sellable_product_id, stock_item_id, qty_in_base_unit
            ) VALUES (%s,%s,%s,%s,%s,%s)
            """,
            (
                str(__import__("uuid").uuid4()),
                shop_id,
                variant_id,
                sellable_id,
                stock_id,
                qty,
            ),
        )


def _apply_stock_receive(cur, shop_id, payload):
    pid = payload.get("productId")
    qty = int(payload.get("baseQty") or payload.get("qty") or 0)
    if not pid or qty <= 0:
        return
    batch_id = payload.get("batchId") or str(__import__("uuid").uuid4())
    cur.execute(
        """
        INSERT INTO catalog_batches(
          id, shop_id, product_id, purchase_id, batch_code,
          qty_purchased, qty_remaining, purchased_at, expiry_date, created_at
        ) VALUES (%s,%s,%s,%s,%s,%s,%s,NOW(),%s,NOW())
        ON CONFLICT (id) DO NOTHING
        """,
        (
            batch_id,
            shop_id,
            pid,
            payload.get("purchaseId"),
            payload.get("batchCode"),
            qty,
            qty,
            payload.get("expiry"),
        ),
    )
    cur.execute(
        """
        INSERT INTO catalog_stock(product_id, quantity, updated_at)
        VALUES (%s,%s,NOW())
        ON CONFLICT (product_id) DO UPDATE
          SET quantity = catalog_stock.quantity + EXCLUDED.quantity,
              updated_at = NOW()
        """,
        (pid, qty),
    )


def _apply_stock_waste(cur, shop_id, payload):
    pid = payload.get("productId")
    qty = int(payload.get("qty") or 0)
    if not pid or qty <= 0:
        return
    adj_id = payload.get("adjustmentId") or payload.get("usageId") or str(
        __import__("uuid").uuid4()
    )
    cur.execute(
        """
        INSERT INTO catalog_adjustments(id, shop_id, product_id, qty, reason, note, created_at)
        VALUES (%s,%s,%s,%s,%s,%s,NOW())
        ON CONFLICT (id) DO NOTHING
        """,
        (
            adj_id,
            shop_id,
            pid,
            qty,
            payload.get("reason") or "waste",
            payload.get("note"),
        ),
    )
    # FEFO consume remaining batches
    remaining = qty
    cur.execute(
        """
        SELECT id, qty_remaining FROM catalog_batches
        WHERE product_id=%s AND qty_remaining > 0
          AND (expiry_date IS NULL OR expiry_date >= CURRENT_DATE)
        ORDER BY expiry_date NULLS LAST, created_at
        FOR UPDATE
        """,
        (pid,),
    )
    for row in cur.fetchall():
        if remaining <= 0:
            break
        take = min(remaining, int(row["qty_remaining"]))
        cur.execute(
            "UPDATE catalog_batches SET qty_remaining = qty_remaining - %s WHERE id=%s",
            (take, row["id"]),
        )
        remaining -= take
    cur.execute(
        """
        INSERT INTO catalog_stock(product_id, quantity, updated_at)
        VALUES (%s, GREATEST(0, %s), NOW())
        ON CONFLICT (product_id) DO UPDATE
          SET quantity = GREATEST(0, catalog_stock.quantity - %s),
              updated_at = NOW()
        """,
        (pid, 0, qty),
    )


def _upsert_product_from_payload(cur, shop_id, payload, create=True):
    pid = payload.get("productId")
    if not pid:
        return
    sku = payload.get("sku") or f"sku_{pid[:8]}"
    name_en = payload.get("nameEn") or sku
    name_si = payload.get("nameSi") or name_en
    category = payload.get("category") or "ingredient"
    stock_unit = payload.get("stockUnit") or "piece"
    image_key = payload.get("imageKey")
    sellable = bool(payload.get("sellable", True))
    kind = payload.get("kind") or ("sellable" if sellable else "stock")
    base_unit = payload.get("baseUnit") or stock_unit
    track_stock = bool(payload.get("trackStock", True))
    reorder_level = int(payload.get("reorderLevel") or 10)
    active = bool(payload.get("isActive", True))
    pack_id = payload.get("packId") or f"pack_{pid}"
    price = int(payload.get("sellingPriceCents") or 0)
    units = int(payload.get("unitsPerPack") or 1)
    barcode = payload.get("barcode")
    opening = int(payload.get("openingQty") or 0)
    scoop = payload.get("scoopGrams")

    cur.execute(
        """
        INSERT INTO catalog_products(
          id, shop_id, sku, name_en, name_si, category, stock_unit, image_key,
          kind, base_unit, track_stock, reorder_level,
          is_sellable, is_active, updated_at
        ) VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,NOW())
        ON CONFLICT (id) DO UPDATE SET
          sku=EXCLUDED.sku,
          name_en=EXCLUDED.name_en,
          name_si=EXCLUDED.name_si,
          category=EXCLUDED.category,
          stock_unit=EXCLUDED.stock_unit,
          image_key=EXCLUDED.image_key,
          kind=EXCLUDED.kind,
          base_unit=EXCLUDED.base_unit,
          track_stock=EXCLUDED.track_stock,
          reorder_level=EXCLUDED.reorder_level,
          is_sellable=EXCLUDED.is_sellable,
          is_active=EXCLUDED.is_active,
          updated_at=NOW()
        """,
        (
            pid,
            shop_id,
            sku,
            name_en,
            name_si,
            category,
            stock_unit,
            image_key,
            kind,
            base_unit,
            track_stock,
            reorder_level,
            sellable,
            active,
        ),
    )
    cur.execute(
        """
        INSERT INTO catalog_packs(
          id, product_id, label, label_si, units_per_pack, selling_price_cents, barcode, is_default_sell
        ) VALUES (%s,%s,%s,%s,%s,%s,%s,TRUE)
        ON CONFLICT (id) DO UPDATE SET
          label=EXCLUDED.label,
          label_si=EXCLUDED.label_si,
          units_per_pack=EXCLUDED.units_per_pack,
          selling_price_cents=EXCLUDED.selling_price_cents,
          barcode=EXCLUDED.barcode
        """,
        (pack_id, pid, name_en, name_si, units, price, barcode),
    )
    if create or opening or payload.get("balance") is not None:
        qty = payload.get("balance")
        if qty is None:
            qty = opening
        cur.execute(
            """
            INSERT INTO catalog_stock(product_id, quantity, updated_at)
            VALUES (%s,%s,NOW())
            ON CONFLICT (product_id) DO UPDATE
              SET quantity = CASE
                WHEN %s THEN EXCLUDED.quantity
                ELSE catalog_stock.quantity
              END,
              updated_at = NOW()
            """,
            (pid, int(qty or 0), create),
        )
    if scoop is not None:
        cur.execute(
            """
            INSERT INTO catalog_scoop(product_id, scoop_grams, empty_tub_tare_grams)
            VALUES (%s,%s,%s)
            ON CONFLICT (product_id) DO UPDATE SET
              scoop_grams=EXCLUDED.scoop_grams,
              empty_tub_tare_grams=EXCLUDED.empty_tub_tare_grams
            """,
            (
                pid,
                int(scoop),
                int(payload.get("emptyTubTareGrams") or 80),
            ),
        )
