"""Owner web Shop Calendar — month view + upcoming list (SI/EN via data-si/data-en)."""

from __future__ import annotations

import datetime as dt
from functools import wraps

from flask import redirect, render_template, request, session, url_for

from . import db


def login_required(fn):
    @wraps(fn)
    def wrapper(*args, **kwargs):
        if not session.get("owner"):
            return redirect(url_for("login"))
        return fn(*args, **kwargs)

    return wrapper


def _colombo_today():
    return (dt.datetime.utcnow() + dt.timedelta(hours=5, minutes=30)).date()


def _shop_id():
    return request.args.get("shopId") or session.get("shop_id")


def _ensure_weekly(shop_id):
    if not shop_id:
        return
    conn = db.get_conn()
    with conn.cursor() as cur:
        cur.execute("SELECT COUNT(*) FROM shop_weekly_hours WHERE shop_id=%s", (shop_id,))
        row = cur.fetchone()
        count = row[0] if not isinstance(row, dict) else list(row.values())[0]
        if count:
            return
        for wd in range(7):
            sunday = wd == 6
            cur.execute(
                """
                INSERT INTO shop_weekly_hours(shop_id, weekday, is_closed, open_time, close_time)
                VALUES (%s,%s,%s,%s,%s)
                ON CONFLICT DO NOTHING
                """,
                (shop_id, wd, sunday, None if sunday else "09:00", None if sunday else "21:00"),
            )
    conn.commit()


def _day_status(shop_id, day: dt.date):
    conn = db.get_conn()
    with conn.cursor() as cur:
        cur.execute(
            "SELECT status, open_time, close_time, closure_reason FROM calendar_days WHERE shop_id=%s AND day_date=%s",
            (shop_id, day.isoformat()),
        )
        override = cur.fetchone()
        if override:
            if isinstance(override, dict):
                return override["status"], override
            return override[0], {
                "status": override[0],
                "open_time": override[1],
                "close_time": override[2],
                "closure_reason": override[3],
            }
        wd = day.weekday()
        cur.execute(
            "SELECT is_closed, open_time, close_time FROM shop_weekly_hours WHERE shop_id=%s AND weekday=%s",
            (shop_id, wd),
        )
        weekly = cur.fetchone()
        if weekly is None:
            closed = wd == 6
            return ("closed" if closed else "open"), None
        if isinstance(weekly, dict):
            return ("closed" if weekly["is_closed"] else "open"), weekly
        return ("closed" if weekly[0] else "open"), {
            "is_closed": weekly[0],
            "open_time": weekly[1],
            "close_time": weekly[2],
        }


def _notes(shop_id, day: dt.date):
    conn = db.get_conn()
    with conn.cursor() as cur:
        cur.execute(
            "SELECT id, body, visibility FROM calendar_notes WHERE shop_id=%s AND day_date=%s ORDER BY updated_at",
            (shop_id, day.isoformat()),
        )
        rows = cur.fetchall()
        out = []
        for r in rows:
            if isinstance(r, dict):
                out.append(r)
            else:
                out.append({"id": r[0], "body": r[1], "visibility": r[2]})
        return out


def _reminders(shop_id, day: dt.date):
    conn = db.get_conn()
    with conn.cursor() as cur:
        cur.execute(
            """
            SELECT r.id, r.title, r.due_time, r.repeat_rule,
                   EXISTS(
                     SELECT 1 FROM calendar_reminder_completions c
                     WHERE c.reminder_id=r.id AND c.occurrence_date=%s
                   ) AS done
            FROM calendar_reminders r
            WHERE r.shop_id=%s AND r.active AND r.due_date=%s
            """,
            (day.isoformat(), shop_id, day.isoformat()),
        )
        rows = cur.fetchall()
        out = []
        for r in rows:
            if isinstance(r, dict):
                out.append(r)
            else:
                out.append(
                    {
                        "id": r[0],
                        "title": r[1],
                        "due_time": r[2],
                        "repeat_rule": r[3],
                        "done": r[4],
                    }
                )
        return out


def register(app):
    @app.get("/calendar")
    @login_required
    def calendar_page():
        shop_id = _shop_id()
        if shop_id:
            _ensure_weekly(shop_id)
        today = _colombo_today()
        try:
            year = int(request.args.get("year") or today.year)
            month = int(request.args.get("month") or today.month)
        except ValueError:
            year, month = today.year, today.month
        month_start = dt.date(year, month, 1)
        if month == 12:
            next_month = dt.date(year + 1, 1, 1)
        else:
            next_month = dt.date(year, month + 1, 1)
        days_in_month = (next_month - month_start).days
        cells = []
        # Monday-first grid
        lead = month_start.weekday()  # Mon=0
        for _ in range(lead):
            cells.append(None)
        selected = request.args.get("date") or today.isoformat()
        try:
            selected_date = dt.date.fromisoformat(selected)
        except ValueError:
            selected_date = today
            selected = today.isoformat()

        for d in range(1, days_in_month + 1):
            day = dt.date(year, month, d)
            status = "open"
            if shop_id:
                status, _ = _day_status(shop_id, day)
            cells.append(
                {
                    "date": day.isoformat(),
                    "day": d,
                    "status": status,
                    "is_today": day == today,
                    "selected": day.isoformat() == selected,
                }
            )

        day_detail = {
            "date": selected,
            "status": "open",
            "notes": [],
            "reminders": [],
            "label": "Open",
        }
        if shop_id:
            status, meta = _day_status(shop_id, selected_date)
            day_detail["status"] = status
            day_detail["label"] = "Closed" if status == "closed" else "Open"
            day_detail["meta"] = meta
            day_detail["notes"] = _notes(shop_id, selected_date)
            day_detail["reminders"] = _reminders(shop_id, selected_date)

        upcoming = []
        for i in range(10):
            day = today + dt.timedelta(days=i)
            status = "open"
            notes = []
            reminders = []
            if shop_id:
                status, _ = _day_status(shop_id, day)
                notes = _notes(shop_id, day)
                reminders = _reminders(shop_id, day)
            upcoming.append(
                {
                    "date": day.isoformat(),
                    "status": status,
                    "label": "Closed" if status == "closed" else "Open",
                    "notes": notes,
                    "reminders": reminders,
                }
            )

        prev_month = month_start - dt.timedelta(days=1)
        return render_template(
            "calendar.html",
            year=year,
            month=month,
            cells=cells,
            day_detail=day_detail,
            upcoming=upcoming,
            today=today.isoformat(),
            shop_id=shop_id,
            prev_year=prev_month.year,
            prev_month=prev_month.month,
            next_year=next_month.year,
            next_month=next_month.month,
        )
