"""Owner web catalogue management (items, flavours, stock). No billing."""
from __future__ import annotations

import re
import uuid

import psycopg2.extras
from flask import redirect, render_template, request, url_for

from . import db
from .dashboard import login_required


def _slug(name: str) -> str:
    base = re.sub(r"[^a-z0-9]+", "_", (name or "").lower()).strip("_") or "item"
    return f"{base}_{uuid.uuid4().hex[:6]}"


def _shop_id(cur) -> str:
    cur.execute("SELECT id FROM shops ORDER BY created_at NULLS LAST LIMIT 1")
    row = cur.fetchone()
    if row:
        return row[0]
    sid = str(uuid.uuid4())
    cur.execute(
        "INSERT INTO shops(id, name, mode) VALUES (%s,%s,%s)",
        (sid, "Cools Spot", "demo"),
    )
    return sid


def _money_to_cents(raw: str) -> int:
    raw = (raw or "0").strip()
    if not raw:
        return 0
    return int(round(float(raw) * 100))


def register(app):
    @app.get("/catalog")
    @login_required
    def catalog_page():
        conn = db.get_conn()
        tab = (request.args.get("tab") or "items").strip()
        with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
            if tab == "flavours":
                cur.execute(
                    """
                    SELECT p.id, p.sku, p.name_en, p.name_si, p.image_key, p.is_active,
                           COALESCE(s.quantity,0) AS quantity,
                           COALESCE(sc.scoop_grams,60) AS scoop_grams,
                           pk.selling_price_cents, pk.barcode
                    FROM catalog_products p
                    LEFT JOIN catalog_stock s ON s.product_id = p.id
                    LEFT JOIN catalog_scoop sc ON sc.product_id = p.id
                    LEFT JOIN catalog_packs pk ON pk.product_id = p.id AND pk.is_default_sell
                    WHERE p.category='ice_cream' AND p.is_sellable=FALSE
                    ORDER BY p.name_en
                    """
                )
            elif tab == "stock":
                cur.execute(
                    """
                    SELECT p.id, p.sku, p.name_en, p.name_si, p.category, p.stock_unit,
                           p.image_key, p.is_active, p.kind, p.base_unit, p.reorder_level,
                           COALESCE(s.quantity,0) AS quantity,
                           pk.selling_price_cents, pk.barcode
                    FROM catalog_products p
                    LEFT JOIN catalog_stock s ON s.product_id = p.id
                    LEFT JOIN catalog_packs pk ON pk.product_id = p.id AND pk.is_default_sell
                    WHERE (p.kind='stock' OR p.is_sellable=FALSE)
                      AND NOT (p.category='ice_cream' AND p.is_sellable=FALSE)
                    ORDER BY p.name_en
                    """
                )
            else:
                cur.execute(
                    """
                    SELECT p.id, p.sku, p.name_en, p.name_si, p.category, p.stock_unit,
                           p.image_key, p.is_active, p.kind,
                           COALESCE(s.quantity,0) AS quantity,
                           pk.selling_price_cents, pk.barcode
                    FROM catalog_products p
                    LEFT JOIN catalog_stock s ON s.product_id = p.id
                    LEFT JOIN catalog_packs pk ON pk.product_id = p.id AND pk.is_default_sell
                    WHERE p.is_sellable=TRUE OR p.kind='sellable'
                    ORDER BY p.name_en
                    """
                )
            rows = cur.fetchall()
            cur.execute(
                """
                SELECT COUNT(*) AS n FROM catalog_products
                WHERE (is_sellable=TRUE OR kind='sellable') AND is_active=TRUE
                """
            )
            sellable_n = cur.fetchone()["n"]
            cur.execute(
                """
                SELECT COUNT(*) AS n FROM catalog_products
                WHERE (kind='stock' OR is_sellable=FALSE)
                  AND NOT (category='ice_cream' AND is_sellable=FALSE)
                  AND is_active=TRUE
                """
            )
            stock_n = cur.fetchone()["n"]
            cur.execute(
                """
                SELECT COUNT(*) AS n FROM catalog_products
                WHERE category='ice_cream' AND is_sellable=FALSE AND is_active=TRUE
                """
            )
            flavour_n = cur.fetchone()["n"]
        return render_template(
            "catalog.html",
            tab=tab,
            rows=rows,
            sellable_n=sellable_n,
            stock_n=stock_n,
            flavour_n=flavour_n,
            flash_ok=request.args.get("ok"),
            flash_err=request.args.get("err"),
        )

    @app.route("/catalog/item/new", methods=["GET", "POST"])
    @login_required
    def catalog_item_new():
        if request.method == "GET":
            return render_template(
                "catalog_form.html",
                mode="item",
                item=None,
                title_si="නව භාණ්ඩය",
                title_en="New item",
                flash_err=None,
            )
        return _save_item(create=True)

    @app.route("/catalog/item/<product_id>/edit", methods=["GET", "POST"])
    @login_required
    def catalog_item_edit(product_id):
        conn = db.get_conn()
        if request.method == "GET":
            with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT p.*, COALESCE(s.quantity,0) AS qty,
                           pk.selling_price_cents, pk.barcode, pk.units_per_pack
                    FROM catalog_products p
                    LEFT JOIN catalog_stock s ON s.product_id=p.id
                    LEFT JOIN catalog_packs pk ON pk.product_id=p.id AND pk.is_default_sell
                    WHERE p.id=%s
                    """,
                    (product_id,),
                )
                item = cur.fetchone()
            if not item:
                return redirect(url_for("catalog_page", err="not_found"))
            return render_template(
                "catalog_form.html",
                mode="item",
                item=item,
                title_si="භාණ්ඩය සංස්කරණය",
                title_en="Edit item",
                flash_err=None,
            )
        return _save_item(create=False, product_id=product_id)

    @app.route("/catalog/flavour/new", methods=["GET", "POST"])
    @login_required
    def catalog_flavour_new():
        if request.method == "GET":
            return render_template(
                "catalog_form.html",
                mode="flavour",
                item=None,
                title_si="නව අයිස් රසය",
                title_en="New ice flavour",
                flash_err=None,
            )
        return _save_flavour(create=True)

    @app.route("/catalog/flavour/<product_id>/edit", methods=["GET", "POST"])
    @login_required
    def catalog_flavour_edit(product_id):
        conn = db.get_conn()
        if request.method == "GET":
            with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
                cur.execute(
                    """
                    SELECT p.*, COALESCE(s.quantity,0) AS qty,
                           pk.selling_price_cents, pk.barcode,
                           COALESCE(sc.scoop_grams,60) AS scoop_grams,
                           COALESCE(sc.empty_tub_tare_grams,80) AS tare
                    FROM catalog_products p
                    LEFT JOIN catalog_stock s ON s.product_id=p.id
                    LEFT JOIN catalog_packs pk ON pk.product_id=p.id AND pk.is_default_sell
                    LEFT JOIN catalog_scoop sc ON sc.product_id=p.id
                    WHERE p.id=%s
                    """,
                    (product_id,),
                )
                item = cur.fetchone()
            if not item:
                return redirect(url_for("catalog_page", tab="flavours", err="not_found"))
            return render_template(
                "catalog_form.html",
                mode="flavour",
                item=item,
                title_si="රසය සංස්කරණය",
                title_en="Edit flavour",
                flash_err=None,
            )
        return _save_flavour(create=False, product_id=product_id)

    @app.get("/stock")
    @login_required
    def stock_page():
        conn = db.get_conn()
        with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
            cur.execute(
                """
                SELECT p.id, p.name_en, p.name_si, p.category, p.stock_unit, p.image_key,
                       p.is_sellable, p.reorder_level, COALESCE(s.quantity,0) AS quantity
                FROM catalog_products p
                LEFT JOIN catalog_stock s ON s.product_id=p.id
                WHERE p.is_active=TRUE
                  AND (p.kind='stock' OR p.is_sellable=FALSE
                       OR NOT (p.is_sellable=TRUE AND p.category='ice_cream' AND p.stock_unit='piece'
                               AND p.sku LIKE 'scoop_%%'))
                ORDER BY p.category, p.name_en
                """
            )
            rows = cur.fetchall()
            cur.execute(
                """
                SELECT b.*, p.name_en, p.name_si
                FROM catalog_batches b
                JOIN catalog_products p ON p.id=b.product_id
                WHERE b.qty_remaining > 0
                  AND b.expiry_date IS NOT NULL
                  AND b.expiry_date < CURRENT_DATE
                ORDER BY b.expiry_date
                LIMIT 20
                """
            )
            expired = cur.fetchall()
            cur.execute(
                """
                SELECT b.*, p.name_en, p.name_si
                FROM catalog_batches b
                JOIN catalog_products p ON p.id=b.product_id
                WHERE b.qty_remaining > 0
                  AND b.expiry_date IS NOT NULL
                  AND b.expiry_date >= CURRENT_DATE
                  AND b.expiry_date <= CURRENT_DATE + INTERVAL '7 days'
                ORDER BY b.expiry_date
                LIMIT 20
                """
            )
            expiring = cur.fetchall()
        return render_template(
            "stock_web.html",
            rows=rows,
            expired=expired,
            expiring=expiring,
            flash_ok=request.args.get("ok"),
            flash_err=request.args.get("err"),
        )

    @app.post("/stock/<product_id>/waste")
    @login_required
    def stock_waste(product_id):
        try:
            qty = int(request.form.get("qty") or "0")
        except ValueError:
            return redirect(url_for("stock_page", err="bad_qty"))
        reason = (request.form.get("reason") or "damaged").strip()
        if qty <= 0:
            return redirect(url_for("stock_page", err="bad_qty"))
        if reason not in {
            "damaged",
            "expired",
            "dropped",
            "extra_usage",
            "internal",
            "correction",
        }:
            reason = "damaged"
        conn = db.get_conn()
        try:
            with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
                shop_id = _shop_id(cur)
                db._apply_stock_waste(
                    cur,
                    shop_id,
                    {
                        "productId": product_id,
                        "qty": qty,
                        "reason": reason,
                        "adjustmentId": str(uuid.uuid4()),
                    },
                )
            conn.commit()
        except Exception:
            conn.rollback()
            return redirect(url_for("stock_page", err="save_failed"))
        return redirect(url_for("stock_page", ok="waste"))

    @app.post("/stock/<product_id>/add")
    @login_required
    def stock_add(product_id):
        try:
            qty = int(request.form.get("qty") or "0")
        except ValueError:
            return redirect(url_for("stock_page", err="bad_qty"))
        if qty <= 0:
            return redirect(url_for("stock_page", err="bad_qty"))
        conn = db.get_conn()
        try:
            with conn.cursor() as cur:
                cur.execute(
                    """
                    INSERT INTO catalog_stock(product_id, quantity, updated_at)
                    VALUES (%s,%s,NOW())
                    ON CONFLICT (product_id) DO UPDATE
                      SET quantity = catalog_stock.quantity + EXCLUDED.quantity,
                          updated_at = NOW()
                    """,
                    (product_id, qty),
                )
            conn.commit()
        except Exception:
            conn.rollback()
            return redirect(url_for("stock_page", err="save_failed"))
        return redirect(url_for("stock_page", ok="added"))

    @app.post("/stock/<product_id>/set")
    @login_required
    def stock_set(product_id):
        try:
            qty = int(request.form.get("qty") or "0")
        except ValueError:
            return redirect(url_for("stock_page", err="bad_qty"))
        if qty < 0:
            return redirect(url_for("stock_page", err="bad_qty"))
        conn = db.get_conn()
        try:
            with conn.cursor() as cur:
                cur.execute(
                    """
                    INSERT INTO catalog_stock(product_id, quantity, updated_at)
                    VALUES (%s,%s,NOW())
                    ON CONFLICT (product_id) DO UPDATE
                      SET quantity = EXCLUDED.quantity, updated_at = NOW()
                    """,
                    (product_id, qty),
                )
            conn.commit()
        except Exception:
            conn.rollback()
            return redirect(url_for("stock_page", err="save_failed"))
        return redirect(url_for("stock_page", ok="set"))

    _ALLOWED_ICONS = {
        "icecream",
        "vanilla",
        "chocolate",
        "strawberry",
        "mango",
        "juice",
        "toffee",
        "bun",
        "snack",
        "bag",
    }

    def _save_item(create: bool, product_id: str | None = None):
        name_en = (request.form.get("name_en") or "").strip()
        name_si = (request.form.get("name_si") or "").strip() or name_en
        category = request.form.get("category") or "toffee"
        stock_unit = request.form.get("stock_unit") or "piece"
        image_key = (request.form.get("image_key") or "").strip()
        barcode = (request.form.get("barcode") or "").strip() or None
        active = request.form.get("is_active") == "on"
        try:
            price = _money_to_cents(request.form.get("price_rs") or "0")
            opening = int(request.form.get("opening_qty") or "0")
        except ValueError:
            return redirect(url_for("catalog_page", err="bad_input"))
        if not name_en:
            return redirect(url_for("catalog_page", err="name_required"))
        if image_key not in _ALLOWED_ICONS:
            return render_template(
                "catalog_form.html",
                mode="item",
                item=None if create else {"id": product_id, "name_en": name_en, "name_si": name_si, "category": category, "stock_unit": stock_unit, "image_key": image_key or None, "is_active": active, "selling_price_cents": price, "barcode": barcode},
                title_si="නව භාණ්ඩය" if create else "භාණ්ඩය සංස්කරණය",
                title_en="New item" if create else "Edit item",
                flash_err="Choose an icon / අයිකනයක් තෝරන්න",
            )

        conn = db.get_conn()
        try:
            with conn.cursor() as cur:
                shop_id = _shop_id(cur)
                if create:
                    product_id = str(uuid.uuid4())
                    pack_id = str(uuid.uuid4())
                    sku = _slug(name_en)
                    cur.execute(
                        """
                        INSERT INTO catalog_products(
                          id, shop_id, sku, name_en, name_si, category, stock_unit,
                          image_key, is_sellable, is_active
                        ) VALUES (%s,%s,%s,%s,%s,%s,%s,%s,TRUE,%s)
                        """,
                        (
                            product_id,
                            shop_id,
                            sku,
                            name_en,
                            name_si,
                            category,
                            stock_unit,
                            image_key,
                            active,
                        ),
                    )
                    cur.execute(
                        """
                        INSERT INTO catalog_packs(
                          id, product_id, label, label_si, units_per_pack,
                          selling_price_cents, barcode, is_default_sell
                        ) VALUES (%s,%s,%s,%s,1,%s,%s,TRUE)
                        """,
                        (pack_id, product_id, name_en, name_si, price, barcode),
                    )
                    cur.execute(
                        """
                        INSERT INTO catalog_stock(product_id, quantity)
                        VALUES (%s,%s)
                        """,
                        (product_id, max(0, opening)),
                    )
                else:
                    cur.execute(
                        """
                        UPDATE catalog_products SET
                          name_en=%s, name_si=%s, category=%s, stock_unit=%s,
                          image_key=%s, is_active=%s, updated_at=NOW()
                        WHERE id=%s
                        """,
                        (
                            name_en,
                            name_si,
                            category,
                            stock_unit,
                            image_key,
                            active,
                            product_id,
                        ),
                    )
                    cur.execute(
                        """
                        UPDATE catalog_packs SET
                          label=%s, label_si=%s, selling_price_cents=%s, barcode=%s
                        WHERE product_id=%s AND is_default_sell
                        """,
                        (name_en, name_si, price, barcode, product_id),
                    )
            conn.commit()
        except Exception:
            conn.rollback()
            return redirect(url_for("catalog_page", err="save_failed"))
        return redirect(url_for("catalog_page", ok="saved"))

    def _save_flavour(create: bool, product_id: str | None = None):
        name_en = (request.form.get("name_en") or "").strip()
        name_si = (request.form.get("name_si") or "").strip() or name_en
        image_key = (request.form.get("image_key") or "").strip()
        barcode = (request.form.get("barcode") or "").strip() or None
        active = request.form.get("is_active") == "on"
        try:
            scoop = int(request.form.get("scoop_grams") or "60")
            opening = int(request.form.get("opening_qty") or "0")
            price = _money_to_cents(request.form.get("price_rs") or "0")
        except ValueError:
            return redirect(url_for("catalog_page", tab="flavours", err="bad_input"))
        if not name_en:
            return redirect(url_for("catalog_page", tab="flavours", err="name_required"))
        if image_key not in _ALLOWED_ICONS:
            return render_template(
                "catalog_form.html",
                mode="flavour",
                item=None if create else {"id": product_id, "name_en": name_en, "name_si": name_si, "image_key": image_key or None, "is_active": active, "selling_price_cents": price, "barcode": barcode, "scoop_grams": scoop},
                title_si="නව අයිස් රසය" if create else "රසය සංස්කරණය",
                title_en="New ice flavour" if create else "Edit flavour",
                flash_err="Choose an icon / අයිකනයක් තෝරන්න",
            )

        conn = db.get_conn()
        try:
            with conn.cursor() as cur:
                shop_id = _shop_id(cur)
                if create:
                    product_id = str(uuid.uuid4())
                    pack_id = str(uuid.uuid4())
                    sku = _slug(name_en)
                    cur.execute(
                        """
                        INSERT INTO catalog_products(
                          id, shop_id, sku, name_en, name_si, category, stock_unit,
                          image_key, is_sellable, is_active
                        ) VALUES (%s,%s,%s,%s,%s,'ice_cream','g',%s,FALSE,%s)
                        """,
                        (product_id, shop_id, sku, name_en, name_si, image_key, active),
                    )
                    cur.execute(
                        """
                        INSERT INTO catalog_packs(
                          id, product_id, label, label_si, units_per_pack,
                          selling_price_cents, barcode, is_default_sell
                        ) VALUES (%s,%s,%s,%s,1,%s,%s,TRUE)
                        """,
                        (
                            pack_id,
                            product_id,
                            f"{name_en} tub",
                            f"{name_si} ටබ්",
                            price,
                            barcode,
                        ),
                    )
                    cur.execute(
                        "INSERT INTO catalog_stock(product_id, quantity) VALUES (%s,%s)",
                        (product_id, max(0, opening)),
                    )
                    cur.execute(
                        """
                        INSERT INTO catalog_scoop(product_id, scoop_grams, empty_tub_tare_grams)
                        VALUES (%s,%s,80)
                        """,
                        (product_id, scoop),
                    )
                else:
                    cur.execute(
                        """
                        UPDATE catalog_products SET
                          name_en=%s, name_si=%s, image_key=%s, is_active=%s, updated_at=NOW()
                        WHERE id=%s
                        """,
                        (name_en, name_si, image_key, active, product_id),
                    )
                    cur.execute(
                        """
                        UPDATE catalog_packs SET
                          label=%s, label_si=%s, selling_price_cents=%s, barcode=%s
                        WHERE product_id=%s AND is_default_sell
                        """,
                        (f"{name_en} tub", f"{name_si} ටබ්", price, barcode, product_id),
                    )
                    cur.execute(
                        """
                        INSERT INTO catalog_scoop(product_id, scoop_grams, empty_tub_tare_grams)
                        VALUES (%s,%s,80)
                        ON CONFLICT (product_id) DO UPDATE SET scoop_grams=EXCLUDED.scoop_grams
                        """,
                        (product_id, scoop),
                    )
            conn.commit()
        except Exception:
            conn.rollback()
            return redirect(url_for("catalog_page", tab="flavours", err="save_failed"))
        return redirect(url_for("catalog_page", tab="flavours", ok="saved"))
