from functools import wraps
from flask import request, jsonify, current_app
from . import db


def require_device(fn):
    @wraps(fn)
    def wrapper(*args, **kwargs):
        auth = request.headers.get("Authorization", "")
        token = auth.replace("Bearer ", "").strip()
        expected = current_app.config["DEVICE_TOKEN"]
        if token != expected and request.headers.get("X-Device-Token") != expected:
            # Allow demo without token on localhost for first milestone demos
            if request.remote_addr not in ("127.0.0.1", "::1"):
                return jsonify({"error": "unauthorized"}), 401
        return fn(*args, **kwargs)

    return wrapper


def register(app):
    @app.get("/api/health")
    def health():
        return jsonify({"ok": True, "service": "cools-spot"})

    @app.post("/api/sync/events")
    @require_device
    def sync_events():
        body = request.get_json(force=True, silent=True) or {}
        shop_id = body.get("shopId")
        device_id = body.get("deviceId")
        events = body.get("events") or []
        if not shop_id or not device_id:
            return jsonify({"error": "shopId and deviceId required"}), 400
        try:
            acked = db.apply_events(shop_id, device_id, events)
            return jsonify({"acked": acked})
        except Exception as e:
            return jsonify({"error": str(e)}), 500

    @app.get("/api/sync/status/<shop_id>")
    def sync_status(shop_id):
        conn = db.get_conn()
        with conn.cursor() as cur:
            cur.execute("SELECT last_received_at FROM sync_meta WHERE shop_id=%s", (shop_id,))
            row = cur.fetchone()
            cur.execute("SELECT COUNT(*) FROM sync_events WHERE shop_id=%s", (shop_id,))
            count = cur.fetchone()[0]
        return jsonify(
            {
                "shopId": shop_id,
                "lastReceivedAt": row[0].isoformat() if row and row[0] else None,
                "eventCount": count,
            }
        )
