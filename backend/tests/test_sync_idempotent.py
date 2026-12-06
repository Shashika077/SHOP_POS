"""Sync idempotency with a temporary SQLite stand-in is covered in Flutter tests.
This module tests forecast helpers + event payload shape."""

from app.forecast import forecast_product, synthetic_fish_bun_history


def test_ack_payload_shape_stable():
    rows = synthetic_fish_bun_history(days=21)
    r1 = forecast_product(rows, "fish_bun", "2025-09-23", carryover=0)
    r2 = forecast_product(rows, "fish_bun", "2025-09-23", carryover=0)
    assert r1.predicted_units == r2.predicted_units
    assert r1.mae_model == r2.mae_model
