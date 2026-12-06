from functools import wraps
from flask import (
    render_template,
    request,
    redirect,
    url_for,
    session,
    current_app,
    Response,
)
from . import db
import csv
import io
from datetime import date, timedelta


def login_required(fn):
    @wraps(fn)
    def wrapper(*args, **kwargs):
        if not session.get("owner"):
            return redirect(url_for("login"))
        return fn(*args, **kwargs)

    return wrapper


def _lkr(cents):
    return (cents or 0) / 100.0


def register(app):
    @app.get("/")
    def index():
        if session.get("owner"):
            return redirect(url_for("dashboard"))
        return redirect(url_for("login"))

    @app.route("/login", methods=["GET", "POST"])
    def login():
        error = None
        if request.method == "POST":
            user = request.form.get("username", "")
            password = request.form.get("password", "")
            if (
                user == current_app.config["OWNER_USER"]
                and password == current_app.config["OWNER_PASSWORD"]
            ):
                session["owner"] = True
                return redirect(url_for("dashboard"))
            error = "Login failed"
        return render_template("login.html", error=error)

    @app.get("/logout")
    def logout():
        session.clear()
        return redirect(url_for("login"))

    @app.get("/dashboard")
    @login_required
    def dashboard():
        conn = db.get_conn()
        today = date.today()
        week_ago = today - timedelta(days=6)
        with conn.cursor() as cur:
            cur.execute(
                "SELECT COALESCE(SUM(total_cents),0), COUNT(*) FROM sales_mirror WHERE payment_type='cash'"
            )
            cash_sum, cash_count = cur.fetchone()
            cur.execute(
                "SELECT COALESCE(SUM(total_cents),0), COUNT(*) FROM sales_mirror WHERE payment_type='qr'"
            )
            qr_sum, qr_count = cur.fetchone()
            cur.execute(
                """
                SELECT COALESCE(SUM(total_cents),0), COUNT(*)
                FROM sales_mirror WHERE business_date = %s
                """,
                (today,),
            )
            today_sum, today_count = cur.fetchone()
            cur.execute(
                """
                SELECT COALESCE(SUM(total_cents),0), COUNT(*)
                FROM sales_mirror WHERE business_date >= %s
                """,
                (week_ago,),
            )
            week_sum, week_count = cur.fetchone()
            cur.execute(
                """
                SELECT business_date,
                       COALESCE(SUM(total_cents),0),
                       COUNT(*),
                       COALESCE(SUM(CASE WHEN payment_type='cash' THEN total_cents ELSE 0 END),0),
                       COALESCE(SUM(CASE WHEN payment_type='qr' THEN total_cents ELSE 0 END),0)
                FROM sales_mirror
                WHERE business_date >= %s
                GROUP BY business_date
                ORDER BY business_date DESC
                """,
                (week_ago,),
            )
            by_day = cur.fetchall()
            cur.execute(
                """
                SELECT bill_number, total_cents, payment_type, business_date, created_at
                FROM sales_mirror
                ORDER BY created_at DESC
                LIMIT 30
                """
            )
            recent = cur.fetchall()
            cur.execute(
                """
                SELECT event_type, COUNT(*)
                FROM sync_events
                GROUP BY event_type
                ORDER BY COUNT(*) DESC
                """
            )
            sync_types = cur.fetchall()
            cur.execute("SELECT COUNT(*) FROM sync_events")
            sync_total = cur.fetchone()[0]
            cur.execute("SELECT last_received_at FROM sync_meta LIMIT 1")
            sync_row = cur.fetchone()
            cur.execute(
                """
                SELECT COALESCE(payload->>'productSku', payload->>'sku', '—') AS sku,
                       COUNT(*) AS n
                FROM sync_events
                WHERE event_type IN ('sale', 'sale_commit')
                GROUP BY 1
                ORDER BY n DESC
                LIMIT 8
                """
            )
            top_skus = cur.fetchall()

        max_day = max((r[1] for r in by_day), default=1) or 1
        day_bars = [
            {
                "date": str(r[0]),
                "total": r[1],
                "count": r[2],
                "cash": r[3],
                "qr": r[4],
                "pct": int(round((r[1] / max_day) * 100)) if max_day else 0,
            }
            for r in by_day
        ]

        return render_template(
            "dashboard.html",
            cash_sum=cash_sum or 0,
            cash_count=cash_count or 0,
            qr_sum=qr_sum or 0,
            qr_count=qr_count or 0,
            today_sum=today_sum or 0,
            today_count=today_count or 0,
            week_sum=week_sum or 0,
            week_count=week_count or 0,
            day_bars=day_bars,
            recent=recent,
            sync_types=sync_types,
            sync_total=sync_total or 0,
            top_skus=top_skus,
            last_sync=sync_row[0] if sync_row else None,
            today=str(today),
        )

    @app.get("/sales")
    @login_required
    def sales_page():
        conn = db.get_conn()
        q = (request.args.get("q") or "").strip()
        pay = (request.args.get("pay") or "").strip()
        day = (request.args.get("day") or "").strip()
        clauses = []
        params = []
        if q:
            clauses.append("bill_number ILIKE %s")
            params.append(f"%{q}%")
        if pay in ("cash", "qr"):
            clauses.append("payment_type = %s")
            params.append(pay)
        if day:
            clauses.append("business_date = %s")
            params.append(day)
        where = ("WHERE " + " AND ".join(clauses)) if clauses else ""
        with conn.cursor() as cur:
            cur.execute(
                f"""
                SELECT bill_number, total_cents, payment_type, business_date, created_at
                FROM sales_mirror
                {where}
                ORDER BY created_at DESC
                LIMIT 200
                """,
                params,
            )
            rows = cur.fetchall()
            cur.execute(
                f"SELECT COALESCE(SUM(total_cents),0), COUNT(*) FROM sales_mirror {where}",
                params,
            )
            total, count = cur.fetchone()
        return render_template(
            "sales.html",
            rows=rows,
            total=total or 0,
            count=count or 0,
            q=q,
            pay=pay,
            day=day,
        )

    @app.get("/export/sales.csv")
    @login_required
    def export_sales():
        conn = db.get_conn()
        output = io.StringIO()
        writer = csv.writer(output)
        writer.writerow(["bill_number", "total_cents", "payment_type", "business_date"])
        with conn.cursor() as cur:
            cur.execute(
                "SELECT bill_number, total_cents, payment_type, business_date FROM sales_mirror ORDER BY business_date"
            )
            for row in cur.fetchall():
                writer.writerow(row)
        return Response(
            output.getvalue(),
            mimetype="text/csv",
            headers={"Content-Disposition": "attachment; filename=sales.csv"},
        )
