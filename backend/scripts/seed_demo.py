"""Seed Postgres with full demo catalog + sales for the owner web dashboard."""
from __future__ import annotations

import os
import sys
import uuid
from datetime import date, datetime, timedelta, timezone

import psycopg2
import psycopg2.extras

DATABASE_URL = os.getenv(
    "DATABASE_URL", "postgresql://cools:cools@127.0.0.1:5433/cools_spot"
)
SHOP_ID = "demo-shop-cools-spot"


def uid() -> str:
    return str(uuid.uuid4())


def main() -> int:
    conn = psycopg2.connect(DATABASE_URL)
    conn.autocommit = False
    try:
        with conn.cursor() as cur:
            # Wipe previous demo mirrors (safe for client demo)
            cur.execute("DELETE FROM sales_mirror WHERE shop_id=%s", (SHOP_ID,))
            cur.execute("DELETE FROM daily_product_stats WHERE shop_id=%s", (SHOP_ID,))
            cur.execute(
                """
                DELETE FROM catalog_scoop WHERE product_id IN
                  (SELECT id FROM catalog_products WHERE shop_id=%s)
                """,
                (SHOP_ID,),
            )
            cur.execute(
                """
                DELETE FROM catalog_stock WHERE product_id IN
                  (SELECT id FROM catalog_products WHERE shop_id=%s)
                """,
                (SHOP_ID,),
            )
            cur.execute(
                """
                DELETE FROM catalog_packs WHERE product_id IN
                  (SELECT id FROM catalog_products WHERE shop_id=%s)
                """,
                (SHOP_ID,),
            )
            cur.execute("DELETE FROM catalog_products WHERE shop_id=%s", (SHOP_ID,))
            cur.execute(
                "INSERT INTO shops(id, name, mode) VALUES (%s,%s,%s) ON CONFLICT (id) DO UPDATE SET name=EXCLUDED.name, mode=EXCLUDED.mode",
                (SHOP_ID, "Cools Spot Demo", "demo"),
            )

            items = [
                # sellable, sku, name_en, name_si, category, unit, qty, price_cents, image, barcode, scoop
                (True, "toffee", "Milk toffee", "කිරි ටොෆී", "toffee", "piece", 320, 2000, "toffee", "4791000123457", None),
                (True, "choco_toffee", "Chocolate toffee", "චොකලට් ටොෆී", "toffee", "piece", 180, 2500, "toffee", "CS-CHOCO-TOFFEE", None),
                (False, "vanilla", "Vanilla ice cream", "වැනිලා අයිස්ක්‍රීම්", "ice_cream", "g", 4200, 0, "vanilla", "CS-VANILLA-TUB", 60),
                (False, "chocolate", "Chocolate ice cream", "චොකලට් අයිස්ක්‍රීම්", "ice_cream", "g", 3100, 0, "chocolate", "CS-CHOCO-TUB", 60),
                (False, "strawberry", "Strawberry ice cream", "ස්ට්‍රෝබෙරි අයිස්ක්‍රීම්", "ice_cream", "g", 2600, 0, "strawberry", "CS-STRAW-TUB", 60),
                (False, "mango_ice", "Mango ice cream", "අඹ අයිස්ක්‍රීම්", "ice_cream", "g", 2200, 0, "mango", "CS-MANGO-TUB", 60),
                (True, "scoop_single", "Single scoop", "තනි ස්කූප්", "ice_cream", "piece", 0, 15000, "icecream", None, None),
                (True, "scoop_double", "Double scoop", "දෙක ස්කූප්", "ice_cream", "piece", 0, 25000, "icecream", None, None),
                (True, "fish_bun", "Fish bun", "මාළු බනිස්", "short_eat", "piece", 96, 8000, "bun", "CS-FISHBUN-TRAY", None),
                (True, "veg_bun", "Vegetable bun", "එළවළු බනිස්", "short_eat", "piece", 48, 7000, "bun", "CS-VEGBUN", None),
                (True, "mango_juice", "Mango juice", "අඹ යුෂ", "juice", "ml", 4500, 18000, "juice", "CS-MANGO-JUICE", None),
                (True, "lime_juice", "Lime juice", "දෙහි යුෂ", "juice", "ml", 3200, 15000, "juice", "CS-LIME-JUICE", None),
                (True, "mixed_juice", "Mixed fruit juice", "මිශ්‍ර පලතුරු යුෂ", "juice", "ml", 2800, 20000, "juice", "CS-MIX-JUICE", None),
                (True, "snack_mix", "Evening snack pack", "සවස් කෙටි කෑම", "short_eat", "piece", 60, 12000, "snack", "CS-SNACK-MIX", None),
                (False, "mango_fruit", "Mango fruit", "අඹ", "ingredient", "g", 8000, 0, "mango", None, None),
            ]

            product_ids: dict[str, str] = {}
            for sellable, sku, en, si, cat, unit, qty, price, image, barcode, scoop in items:
                pid = uid()
                product_ids[sku] = pid
                cur.execute(
                    """
                    INSERT INTO catalog_products
                      (id, shop_id, sku, name_en, name_si, category, stock_unit, image_key, is_sellable, is_active)
                    VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,TRUE)
                    """,
                    (pid, SHOP_ID, sku, en, si, cat, unit, image, sellable),
                )
                cur.execute(
                    """
                    INSERT INTO catalog_packs
                      (id, product_id, label, label_si, units_per_pack, selling_price_cents, barcode, is_default_sell)
                    VALUES (%s,%s,%s,%s,%s,%s,%s,TRUE)
                    """,
                    (uid(), pid, en, si, 1, price, barcode),
                )
                cur.execute(
                    """
                    INSERT INTO catalog_stock(product_id, quantity, updated_at)
                    VALUES (%s,%s,NOW())
                    """,
                    (pid, qty),
                )
                if scoop:
                    cur.execute(
                        """
                        INSERT INTO catalog_scoop(product_id, scoop_grams, empty_tub_tare_grams)
                        VALUES (%s,%s,80)
                        """,
                        (pid, scoop),
                    )

            # 7 days of sales for dashboard charts
            bill = 1001
            today = date.today()
            for day_ago in range(6, -1, -1):
                biz = today - timedelta(days=day_ago)
                samples = [
                    ("cash", [("fish_bun", 3, 8000), ("toffee", 4, 2000)], 50000),
                    ("qr" if day_ago % 2 == 0 else "cash", [("scoop_single", 2, 15000), ("mango_juice", 1, 18000)], 100000),
                    ("cash", [("scoop_double", 1, 25000), ("veg_bun", 2, 7000), ("lime_juice", 1, 15000)], 200000),
                ]
                for pay, lines, tendered in samples:
                    total = sum(q * p for _, q, p in lines)
                    sid = uid()
                    payload = {
                        "saleId": sid,
                        "billNumber": f"CS-{bill}",
                        "totalCents": total,
                        "paymentType": pay,
                        "tenderedCents": tendered if pay == "cash" else 0,
                        "lines": [
                            {"sku": sku, "qty": q, "unitPriceCents": p, "name": sku}
                            for sku, q, p in lines
                        ],
                    }
                    cur.execute(
                        """
                        INSERT INTO sales_mirror
                          (id, shop_id, bill_number, total_cents, payment_type, business_date, payload, created_at)
                        VALUES (%s,%s,%s,%s,%s,%s,%s::jsonb,%s)
                        """,
                        (
                            sid,
                            SHOP_ID,
                            f"CS-{bill}",
                            total,
                            pay,
                            biz.isoformat(),
                            psycopg2.extras.Json(payload),
                            datetime(
                                biz.year, biz.month, biz.day, 12, 0, tzinfo=timezone.utc
                            ),
                        ),
                    )
                    # fish bun stats for forecast page context
                    fish_qty = sum(q for sku, q, _ in lines if sku == "fish_bun")
                    if fish_qty:
                        cur.execute(
                            """
                            INSERT INTO daily_product_stats
                              (shop_id, product_sku, business_date, units_sold, is_synthetic)
                            VALUES (%s,'fish_bun',%s,%s,FALSE)
                            ON CONFLICT (shop_id, product_sku, business_date)
                            DO UPDATE SET units_sold = daily_product_stats.units_sold + EXCLUDED.units_sold
                            """,
                            (SHOP_ID, biz.isoformat(), fish_qty),
                        )
                    bill += 1

            cur.execute(
                """
                INSERT INTO sync_meta(shop_id, last_received_at) VALUES (%s, NOW())
                ON CONFLICT (shop_id) DO UPDATE SET last_received_at = NOW()
                """,
                (SHOP_ID,),
            )
        conn.commit()
        print("DEMO_SEED_OK shop=", SHOP_ID, "bills_up_to=CS-", bill - 1, sep="")
        return 0
    except Exception as e:
        conn.rollback()
        print("DEMO_SEED_FAIL", e, file=sys.stderr)
        return 1
    finally:
        conn.close()


if __name__ == "__main__":
    raise SystemExit(main())
