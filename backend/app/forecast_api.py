from flask import jsonify, request, render_template, session, redirect, url_for
from .forecast import forecast_product, synthetic_fish_bun_history
from . import db
from functools import wraps
import datetime as dt


def login_required(fn):
    @wraps(fn)
    def wrapper(*args, **kwargs):
        if not session.get("owner"):
            return redirect(url_for("login"))
        return fn(*args, **kwargs)

    return wrapper


def _colombo_today():
    return (dt.datetime.utcnow() + dt.timedelta(hours=5, minutes=30)).date()


def _load_shop_records(shop_id=None, product_sku="fish_bun", before_date=None):
    conn = db.get_conn()
    with conn.cursor() as cur:
        sql = """
            SELECT d.product_sku, d.business_date, d.units_sold, d.waste_units,
                   d.opening_stock, d.closing_stock, d.sold_out_early,
                   d.is_closed_day, d.is_synthetic, d.shop_id
            FROM daily_product_stats d
            JOIN shops s ON s.id = d.shop_id
            WHERE d.product_sku=%s
              AND d.is_synthetic = FALSE
              AND COALESCE(s.mode, 'live') <> 'demo'
        """
        params = [product_sku]
        if shop_id:
            sql += " AND d.shop_id=%s"
            params.append(shop_id)
        if before_date:
            sql += " AND d.business_date < %s"
            params.append(before_date)
        sql += " ORDER BY d.business_date"
        cur.execute(sql, params)
        cols = [d[0] for d in cur.description]
        return [dict(zip(cols, r)) for r in cur.fetchall()]


def _is_closed_on(shop_id, day: dt.date) -> bool:
    """Date override wins; otherwise regular weekly hours (Sunday closed by default)."""
    if not shop_id:
        return False
    conn = db.get_conn()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """
                SELECT status FROM calendar_days
                WHERE shop_id=%s AND day_date=%s
                """,
                (shop_id, day.isoformat()),
            )
            row = cur.fetchone()
            if row:
                status = row[0] if not isinstance(row, dict) else row.get("status")
                return status == "closed"
            weekday = day.weekday()  # Mon=0
            cur.execute(
                """
                SELECT is_closed FROM shop_weekly_hours
                WHERE shop_id=%s AND weekday=%s
                """,
                (shop_id, weekday),
            )
            weekly = cur.fetchone()
            if weekly is None:
                return weekday == 6  # default: Sundays closed
            closed = weekly[0] if not isinstance(weekly, dict) else weekly.get("is_closed")
            return bool(closed)
    except Exception:
        return day.weekday() == 6


def _next_open_target(shop_id=None):
    day = _colombo_today() + dt.timedelta(days=1)
    skipped = []
    for _ in range(21):
        iso = day.isoformat()
        if not _is_closed_on(shop_id, day):
            return iso, skipped
        skipped.append(iso)
        day += dt.timedelta(days=1)
    return day.isoformat(), skipped


def register(app):
    @app.get("/api/forecast/fish_bun")
    def api_forecast():
        target = request.args.get("date")
        shop_id = request.args.get("shopId")
        carryover_raw = request.args.get("carryover")
        carryover_provided = carryover_raw is not None and carryover_raw != ""
        carryover = float(carryover_raw) if carryover_provided else 0.0
        use_synthetic = request.args.get("synthetic", "0") == "1"

        skipped_closed = []
        if not target:
            target, skipped_closed = _next_open_target(shop_id)

        if use_synthetic:
            records = synthetic_fish_bun_history()
            label = "SYNTHETIC demo history — not shop performance"
        else:
            records = _load_shop_records(shop_id=shop_id, before_date=target)
            label = "shop records"

        result = forecast_product(
            records,
            "fish_bun",
            target,
            carryover=carryover,
            carryover_provided=carryover_provided,
        )
        body = result.to_dict()
        body["label"] = label
        body["skipped_closed_dates"] = skipped_closed
        if skipped_closed:
            body["shop_closed_tomorrow"] = True
            body["next_action_en"] = (
                f"Shop closed tomorrow — forecasting next open day ({target})"
            )
            body["next_action_si"] = (
                f"හෙට වසා ඇත — ඊළඟ විවෘත දිනය ({target}) සඳහා අනාවැකිය"
            )
        return jsonify(body)

    @app.get("/forecast")
    @login_required
    def forecast_page():
        shop_id = request.args.get("shopId")
        carryover_raw = request.args.get("carryover")
        carryover_provided = carryover_raw is not None and carryover_raw != ""
        use_demo = request.args.get("synthetic", "0") == "1"
        target, skipped = _next_open_target(shop_id)
        if use_demo:
            records = synthetic_fish_bun_history()
            label = "SYNTHETIC"
        else:
            records = _load_shop_records(shop_id=shop_id, before_date=target)
            label = "LIVE"
            # Fall back to synthetic only when no live history yet (page preview).
            if not records:
                records = synthetic_fish_bun_history()
                label = "SYNTHETIC (no live fish bun days yet)"
                # Mark so they don't look like live progress in the engine.
        result = forecast_product(
            records if label.startswith("LIVE") else synthetic_fish_bun_history(),
            "fish_bun",
            target,
            carryover=float(carryover_raw) if carryover_provided else 0,
            carryover_provided=carryover_provided,
        )
        return render_template(
            "forecast.html",
            result=result,
            label=label,
            skipped_closed=skipped,
            carryover_provided=carryover_provided,
        )
