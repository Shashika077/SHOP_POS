from app.forecast import (
    forecast_product,
    synthetic_fish_bun_history,
    calendar_lag,
    _choose_method,
    MIN_ML_COMPARISONS,
)
import pandas as pd


def _live_history(**kwargs):
    """Synthetic shape, but marked as real shop records for engine tests."""
    rows = synthetic_fish_bun_history(**kwargs)
    for r in rows:
        r["is_synthetic"] = False
    return rows


def test_synthetic_labelled_and_reproducible():
    a = synthetic_fish_bun_history(seed=42)
    b = synthetic_fish_bun_history(seed=42)
    assert a == b
    assert all(r.get("is_synthetic") for r in a)
    assert any(r["is_closed_day"] for r in a)


def test_closed_days_not_zero_demand():
    rows = synthetic_fish_bun_history()
    closed = [r for r in rows if r["is_closed_day"]]
    assert closed
    assert all(r["units_sold"] is None for r in closed)


def test_forecast_no_future_leak_and_order_accounts_carryover():
    rows = _live_history()
    result = forecast_product(
        rows, "fish_bun", "2025-10-28", carryover=10, carryover_provided=True
    )
    assert result.predicted_units is not None
    assert isinstance(result.predicted_units, int)
    assert isinstance(result.order_suggestion, int)
    assert result.order_suggestion == max(0, result.predicted_units - 10)
    assert result.basis in ("weekday_baseline", "ml_model")


def test_leftover_32_minus_5_is_27():
    rows = []
    start = pd.Timestamp("2025-09-01")
    # Enough Mondays with ~32 sales so weekday estimate ≈ 32 for a Monday target.
    for i in range(56):
        d = start + pd.Timedelta(days=i)
        if d.weekday() == 6:
            continue
        units = 32 if d.weekday() == 0 else 20
        rows.append(
            {
                "product_sku": "fish_bun",
                "business_date": d.date().isoformat(),
                "units_sold": units,
                "waste_units": 0,
                "opening_stock": 40,
                "closing_stock": 5,
                "sold_out_early": False,
                "is_closed_day": False,
                "is_synthetic": False,
            }
        )
    # 2025-10-27 is a Monday
    result = forecast_product(
        rows, "fish_bun", "2025-10-27", carryover=5, carryover_provided=True
    )
    assert result.predicted_units == 32
    assert result.order_suggestion == 27


def test_missing_leftover_blocks_order_suggestion():
    rows = _live_history()
    result = forecast_product(rows, "fish_bun", "2025-10-28", carryover_provided=False)
    assert result.carryover_missing is True
    assert result.order_suggestion is None
    assert result.predicted_units is not None


def test_future_sales_do_not_change_past_target():
    rows = _live_history()
    thursday = "2025-10-23"  # prediction target saved as-of before Friday sales
    r1 = forecast_product(rows, "fish_bun", thursday, carryover=0, carryover_provided=True)
    # Add Friday sales after Thursday target — must not change Thursday prediction.
    extra = {
        "product_sku": "fish_bun",
        "business_date": "2025-10-24",
        "units_sold": 999,
        "waste_units": 0,
        "opening_stock": 0,
        "closing_stock": 0,
        "sold_out_early": False,
        "is_closed_day": False,
        "is_synthetic": False,
    }
    r2 = forecast_product(
        rows + [extra], "fish_bun", thursday, carryover=0, carryover_provided=True
    )
    assert r1.predicted_units == r2.predicted_units
    assert r1.baseline_units == r2.baseline_units


def test_calendar_lag_not_row_shift():
    rows = [
        {
            "business_date": pd.Timestamp("2025-10-13"),
            "units_sold": 10,
            "is_closed_day": False,
            "sold_out_early": False,
        },
        # 14th missing / closed — must not shift "last week" for the 20th
        {
            "business_date": pd.Timestamp("2025-10-20"),
            "units_sold": 22,
            "is_closed_day": False,
            "sold_out_early": False,
        },
    ]
    df = pd.DataFrame(rows)
    lag = calendar_lag(df, pd.Timestamp("2025-10-20"), 7)
    assert lag == 10.0


def test_ml_not_chosen_when_weekday_better():
    basis, recommended, _, msg = _choose_method(
        baseline=30,
        model_u=40,
        mae_b=3.0,
        mae_m=5.0,
        comparisons=MIN_ML_COMPARISONS,
    )
    assert recommended == "weekday_baseline"
    assert "weekday" in msg.lower() or "Keeping" in msg


def test_ml_not_chosen_with_too_few_comparisons():
    basis, recommended, _, _ = _choose_method(
        baseline=30,
        model_u=28,
        mae_b=5.0,
        mae_m=2.0,
        comparisons=3,
    )
    assert recommended == "weekday_baseline"


def test_insufficient_data_message():
    result = forecast_product([], "fish_bun", "2025-10-28")
    assert result.message_si == "තව දත්ත අවශ්‍යයි"


def test_demo_synthetic_excluded_from_live_path():
    live = [
        {
            "product_sku": "fish_bun",
            "business_date": "2025-10-01",
            "units_sold": 12,
            "waste_units": 0,
            "opening_stock": 0,
            "closing_stock": 0,
            "sold_out_early": False,
            "is_closed_day": False,
            "is_synthetic": True,
        }
    ]
    result = forecast_product(live, "fish_bun", "2025-10-28", carryover_provided=True)
    assert result.trading_days == 0
    assert result.predicted_units is None
