"""End-to-end software acceptance checks for Cools Spot API + forecast + sync."""
from __future__ import annotations

import json
import sys
import uuid
from datetime import date, timedelta

import requests

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://127.0.0.1:5000"
TOKEN = "demo-device-token"
results: list[tuple[str, bool, str]] = []


def check(name: str, ok: bool, detail: str = ""):
    results.append((name, ok, detail))
    mark = "PASS" if ok else "FAIL"
    print(f"[{mark}] {name}" + (f" — {detail}" if detail else ""))


def main():
    # Health
    r = requests.get(f"{BASE}/api/health", timeout=5)
    check("API health", r.status_code == 200 and r.json().get("ok") is True, r.text)

    # Forecast synthetic (no future leak / reproducible)
    r1 = requests.get(f"{BASE}/api/forecast/fish_bun", params={"synthetic": "1", "carryover": 10}, timeout=10)
    r2 = requests.get(f"{BASE}/api/forecast/fish_bun", params={"synthetic": "1", "carryover": 10}, timeout=10)
    j1, j2 = r1.json(), r2.json()
    check("Forecast returns basis", "basis" in j1 and j1.get("predicted_units") is not None, j1.get("basis", ""))
    check("Forecast labelled synthetic", "SYNTHETIC" in (j1.get("label") or "").upper(), j1.get("label", ""))
    check("Forecast reproducible", j1.get("predicted_units") == j2.get("predicted_units"), str(j1.get("predicted_units")))
    pred = float(j1["predicted_units"])
    order = float(j1["order_suggestion"])
    check("Order = demand − carryover", abs(order - max(0.0, pred - 10)) < 1e-6, f"order={order}")

    # Sync idempotency: same event id twice → one ack, no duplicate apply
    shop_id = str(uuid.uuid4())
    device_id = str(uuid.uuid4())
    event_id = str(uuid.uuid4())
    sale_id = str(uuid.uuid4())
    payload = {
        "shopId": shop_id,
        "deviceId": device_id,
        "events": [
            {
                "id": event_id,
                "sequence": 1,
                "eventType": "sale",
                "payload": {
                    "saleId": sale_id,
                    "billNumber": "CS-TEST-1",
                    "totalCents": 15000,
                    "paymentType": "cash",
                },
                "createdAt": date.today().isoformat() + "T10:00:00",
            }
        ],
    }
    headers = {"Authorization": f"Bearer {TOKEN}", "Content-Type": "application/json"}
    a = requests.post(f"{BASE}/api/sync/events", headers=headers, data=json.dumps(payload), timeout=10)
    b = requests.post(f"{BASE}/api/sync/events", headers=headers, data=json.dumps(payload), timeout=10)
    check("Sync first batch 200", a.status_code == 200, a.text)
    check("Sync retry 200 (idempotent)", b.status_code == 200, b.text)
    acked_a = set(a.json().get("acked") or [])
    acked_b = set(b.json().get("acked") or [])
    check("Event acked both times", event_id in acked_a and event_id in acked_b, str(acked_b))

    st = requests.get(f"{BASE}/api/sync/status/{shop_id}", timeout=5)
    check("Sync status reachable", st.status_code == 200, st.text)
    check("Exactly one event stored", st.json().get("eventCount") == 1, str(st.json()))

    # Owner login page
    login = requests.get(f"{BASE}/login", timeout=5)
    check("Owner login page", login.status_code == 200 and ("Cools Spot" in login.text or "කූල්ස්" in login.text))

    # Dashboard requires auth — expect redirect
    dash = requests.get(f"{BASE}/dashboard", allow_redirects=False, timeout=5)
    check("Dashboard protected", dash.status_code in (301, 302, 303, 307, 308), str(dash.status_code))

    failed = [n for n, ok, _ in results if not ok]
    print("\n=== SUMMARY ===")
    print(f"Passed: {sum(1 for _, ok, _ in results if ok)} / {len(results)}")
    if failed:
        print("Failed:", ", ".join(failed))
        sys.exit(1)
    print("All API/system software checks passed.")
    tomorrow = (date.today() + timedelta(days=1)).isoformat()
    print(f"Forecast target used: {j1.get('target_date', tomorrow)}")


if __name__ == "__main__":
    main()
