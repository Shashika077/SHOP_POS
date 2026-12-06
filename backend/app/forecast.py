"""Next-day demand forecast — weekday baseline + Ridge with honest model selection."""

from __future__ import annotations

from dataclasses import dataclass, asdict
from typing import Optional
import datetime as dt
import numpy as np
import pandas as pd
from sklearn.linear_model import Ridge

# ML may be recommended only after enough real comparison days, and only when
# it clearly beats the weekday estimate. Elapsed calendar time alone is never enough.
MIN_ML_COMPARISONS = 8
ML_REVIEW_COMPARISONS = 12
ML_MARGIN = 0.05  # must beat baseline by ~5% MAE to switch


@dataclass
class ForecastResult:
    product_sku: str
    target_date: str
    predicted_units: Optional[float]
    baseline_units: Optional[float]
    model_units: Optional[float]
    mae_baseline: Optional[float]
    mae_model: Optional[float]
    basis: str
    message_si: str
    message_en: str
    carryover: float
    order_suggestion: Optional[float]
    stage: str = "collecting"
    trading_days: int = 0
    latest_record_date: Optional[str] = None
    comparable_weekdays: int = 0
    sold_out_days: int = 0
    comparison_days: int = 0
    recommended: str = "weekday_baseline"
    carryover_missing: bool = False
    next_action_si: str = ""
    next_action_en: str = ""

    def to_dict(self) -> dict:
        return asdict(self)


def _eligible(df: pd.DataFrame) -> pd.DataFrame:
    """Exclude closed days and missing records."""
    out = df.copy()
    out = out[~out["is_closed_day"].fillna(False)]
    out = out[out["units_sold"].notna()]
    return out.sort_values("business_date")


def _before_target(df: pd.DataFrame, target_date: str) -> pd.DataFrame:
    """Use only records dated strictly before the forecast date."""
    target = pd.to_datetime(target_date)
    out = df.copy()
    out["business_date"] = pd.to_datetime(out["business_date"])
    return out[out["business_date"] < target]


def weekday_baseline(history: pd.DataFrame, weekday: int, k: int = 4) -> Optional[float]:
    same = history[history["weekday"] == weekday]
    usable = same[~same["sold_out_early"].fillna(False)]
    if usable.empty:
        usable = same
    if usable.empty:
        return None
    return float(usable.tail(k)["units_sold"].mean())


def calendar_lag(history: pd.DataFrame, as_of: pd.Timestamp, days: int) -> Optional[float]:
    """Look up units sold on as_of − days by calendar date (not row shift)."""
    want = (as_of - pd.Timedelta(days=days)).normalize()
    rows = history[history["business_date"].dt.normalize() == want]
    if rows.empty or rows["units_sold"].isna().all():
        return None
    return float(rows.iloc[-1]["units_sold"])


def ridge_predict(
    history: pd.DataFrame, weekday: int, target_ts: pd.Timestamp
) -> tuple[Optional[float], Optional[float], Optional[float], int]:
    """Returns (prediction, mae_baseline, mae_model, comparison_count)."""
    df = history.copy()
    df = df[~df["sold_out_early"].fillna(False)]
    if len(df) < 8:
        return None, None, None, 0

    # Calendar-correct lags (closures must not shift weekday alignment).
    lags1, lags7 = [], []
    for ts in df["business_date"]:
        lags1.append(calendar_lag(df, ts, 1))
        lags7.append(calendar_lag(df, ts, 7))
    df = df.assign(lag1=lags1, lag7=lags7).dropna(subset=["lag1", "lag7", "units_sold"])
    if len(df) < 6:
        return None, None, None, 0

    X = df[["weekday", "lag1", "lag7"]].values
    y = df["units_sold"].values

    preds_base, preds_model, actuals = [], [], []
    for i in range(4, len(df)):
        X_train, y_train = X[:i], y[:i]
        X_test, y_test = X[i : i + 1], y[i]
        model = Ridge(alpha=1.0)
        model.fit(X_train, y_train)
        pred = float(model.predict(X_test)[0])
        train_df = df.iloc[:i]
        base = weekday_baseline(train_df, int(X_test[0][0]))
        if base is None:
            continue
        preds_model.append(pred)
        preds_base.append(base)
        actuals.append(float(y_test))

    if not actuals:
        return None, None, None, 0

    mae_m = float(np.mean(np.abs(np.array(preds_model) - np.array(actuals))))
    mae_b = float(np.mean(np.abs(np.array(preds_base) - np.array(actuals))))
    comparisons = len(actuals)

    model = Ridge(alpha=1.0)
    model.fit(X, y)
    lag1 = calendar_lag(df, target_ts, 1)
    lag7 = calendar_lag(df, target_ts, 7)
    if lag1 is None:
        lag1 = float(df["units_sold"].iloc[-1])
    if lag7 is None:
        lag7 = lag1
    pred = float(model.predict([[weekday, lag1, lag7]])[0])
    return pred, mae_b, mae_m, comparisons


def _choose_method(
    baseline: Optional[float],
    model_u: Optional[float],
    mae_b: Optional[float],
    mae_m: Optional[float],
    comparisons: int,
) -> tuple[str, str, str, str]:
    """Pick recommended method. Never enable ML from elapsed time alone."""
    if baseline is None and model_u is None:
        return (
            "insufficient",
            "weekday_baseline",
            "තව දත්ත අවශ්‍යයි",
            "Need more sales data",
        )
    if model_u is None or mae_m is None or mae_b is None:
        return (
            "weekday_baseline",
            "weekday_baseline",
            "සමාන සතියේ දින පදනම",
            "Weekday estimate",
        )
    if comparisons < MIN_ML_COMPARISONS:
        return (
            "weekday_baseline",
            "weekday_baseline",
            f"තවම සසඳන දින {comparisons}ක් පමණි — සතියේ දින ඇස්තමේන්තුව භාවිතා කරමු",
            f"Only {comparisons} comparison days so far — keeping the weekday estimate",
        )
    # Clearly better ML
    if mae_m < mae_b * (1.0 - ML_MARGIN):
        return (
            "ml_model",
            "ml_model",
            f"ML වඩා හොඳයි (දෝෂය {mae_m:.1f} vs {mae_b:.1f}, දින {comparisons})",
            f"ML has performed better (error {mae_m:.1f} vs {mae_b:.1f} over {comparisons} days)",
        )
    # Too close or worse — keep weekday
    return (
        "weekday_baseline",
        "weekday_baseline",
        f"සතියේ දින ඇස්තමේන්තුව තබමු (දෝෂය {mae_b:.1f} vs ML {mae_m:.1f})",
        f"Keeping the weekday estimate (error {mae_b:.1f} vs ML {mae_m:.1f})",
    )


def _stage_for(
    trading_days: int,
    comparable: int,
    comparisons: int,
    recommended: str,
) -> str:
    if trading_days < 4 or comparable < 2:
        return "collecting"
    if comparisons >= MIN_ML_COMPARISONS:
        return "recommended" if recommended else "checking_accuracy"
    if comparable >= 2:
        if comparisons > 0:
            return "checking_accuracy"
        return "weekday_ready"
    return "collecting"


def forecast_product(
    records: list[dict],
    product_sku: str,
    target_date: str,
    carryover: Optional[float] = None,
    carryover_provided: bool = False,
) -> ForecastResult:
    carryover_missing = not carryover_provided
    carry = float(carryover or 0)

    empty = ForecastResult(
        product_sku=product_sku,
        target_date=target_date,
        predicted_units=None,
        baseline_units=None,
        model_units=None,
        mae_baseline=None,
        mae_model=None,
        basis="insufficient",
        message_si="තව දත්ත අවශ්‍යයි",
        message_en="Need more sales data",
        carryover=carry,
        order_suggestion=None,
        stage="collecting",
        carryover_missing=carryover_missing,
        next_action_si="මාළු බනිස් විකුණුම් සටහන් කරගෙන යන්න",
        next_action_en="Keep recording fish bun sales each trading day",
    )

    df = pd.DataFrame(records)
    if df.empty:
        return empty

    # Exclude synthetic/demo rows from live forecasting.
    if "is_synthetic" in df.columns:
        df = df[~df["is_synthetic"].fillna(False)]
    df = _before_target(df, target_date)
    if df.empty:
        return empty

    df["business_date"] = pd.to_datetime(df["business_date"])
    df["weekday"] = df["business_date"].dt.weekday
    hist = _eligible(df)
    target_ts = pd.to_datetime(target_date)
    target_weekday = int(target_ts.weekday())

    trading_days = int(hist["business_date"].dt.date.nunique()) if not hist.empty else 0
    latest = (
        hist["business_date"].max().date().isoformat() if not hist.empty else None
    )
    same_wd = hist[hist["weekday"] == target_weekday] if not hist.empty else hist
    comparable = int(len(same_wd))
    sold_out_days = int(same_wd["sold_out_early"].fillna(False).sum()) if comparable else 0

    baseline = weekday_baseline(hist, target_weekday) if not hist.empty else None
    model_u, mae_b, mae_m, comparisons = (
        ridge_predict(hist, target_weekday, target_ts) if not hist.empty else (None, None, None, 0)
    )

    basis, recommended, msg_si, msg_en = _choose_method(
        baseline, model_u, mae_b, mae_m, comparisons
    )
    if basis == "insufficient":
        empty.trading_days = trading_days
        empty.latest_record_date = latest
        empty.comparable_weekdays = comparable
        empty.comparison_days = comparisons
        return empty

    predicted = model_u if recommended == "ml_model" else baseline
    stage = _stage_for(trading_days, comparable, comparisons, recommended)

    def _bun(value):
        if value is None:
            return None
        return int(round(float(value)))

    predicted = _bun(predicted)
    baseline = _bun(baseline)
    model_u = _bun(model_u)
    mae_b = None if mae_b is None else round(float(mae_b), 2)
    mae_m = None if mae_m is None else round(float(mae_m), 2)

    order = None
    next_si = msg_si
    next_en = msg_en
    if carryover_missing:
        next_si = "හෙටට ඉතිරි හොඳ බනිස් ගණන ඇතුල් කරන්න"
        next_en = "Enter how many buns are still good for tomorrow"
        order = None
    elif predicted is not None:
        order = max(0, predicted - int(carry))

    if stage == "collecting":
        next_si = f"සැබෑ වෙළඳ දින {trading_days}ක් සටහන් වී ඇත — තවත් දින එකතු කරන්න"
        next_en = f"{trading_days} real trading days recorded — keep collecting"
    elif stage == "weekday_ready":
        next_si = f"සටහන් වූ {comparable} {target_ts.strftime('%A')} දින ඇත — ඊළඟ {target_ts.strftime('%A')} ඇස්තමේන්තු කරන්න"
        next_en = f"We have {comparable} recorded comparable days to estimate this weekday"
        if sold_out_days:
            next_en += f" ({sold_out_days} day(s) sold out early)"
            next_si += f" (වේලාසනින් අවසන් වූ දින {sold_out_days})"
    elif stage == "checking_accuracy":
        next_si = f"පුරෝකථන දින {comparisons}ක් පරීක්ෂා කළා"
        next_en = f"Checked {comparisons} prediction day(s)"
        if mae_b is not None:
            next_en += f"; weekday avg error {mae_b} buns"
            next_si += f"; සතියේ දින සාමාන්‍ය දෝෂය {mae_b}"
        if mae_m is not None:
            next_en += f", ML avg error {mae_m} buns"
            next_si += f", ML සාමාන්‍ය දෝෂය {mae_m}"
    elif comparisons >= ML_REVIEW_COMPARISONS:
        next_en += f" (review point: {comparisons} comparison days)"
        next_si += f" (සමාලෝචනය: දින {comparisons})"

    return ForecastResult(
        product_sku=product_sku,
        target_date=target_date,
        predicted_units=predicted,
        baseline_units=baseline,
        model_units=model_u,
        mae_baseline=mae_b,
        mae_model=mae_m,
        basis=basis,
        message_si=msg_si,
        message_en=msg_en,
        carryover=int(carry),
        order_suggestion=order,
        stage=stage,
        trading_days=trading_days,
        latest_record_date=latest,
        comparable_weekdays=comparable,
        sold_out_days=sold_out_days,
        comparison_days=comparisons,
        recommended=recommended,
        carryover_missing=carryover_missing,
        next_action_si=next_si,
        next_action_en=next_en,
    )


def synthetic_fish_bun_history(days: int = 56, seed: int = 42) -> list[dict]:
    """Clearly labelled synthetic demo history — NOT real shop performance."""
    rng = np.random.default_rng(seed)
    start = pd.Timestamp("2025-09-01")
    rows = []
    for i in range(days):
        d = start + pd.Timedelta(days=i)
        wd = d.weekday()
        if wd == 6:
            rows.append(
                {
                    "product_sku": "fish_bun",
                    "business_date": d.date().isoformat(),
                    "units_sold": None,
                    "waste_units": 0,
                    "opening_stock": 0,
                    "closing_stock": 0,
                    "sold_out_early": False,
                    "is_closed_day": True,
                    "is_synthetic": True,
                }
            )
            continue
        base = {0: 28, 1: 30, 2: 32, 3: 35, 4: 40, 5: 45}[wd]
        sold = max(5, int(rng.normal(base, 4)))
        sold_out = sold >= base + 8
        rows.append(
            {
                "product_sku": "fish_bun",
                "business_date": d.date().isoformat(),
                "units_sold": sold,
                "waste_units": int(rng.integers(0, 3)),
                "opening_stock": sold + 5,
                "closing_stock": max(0, 5 - (3 if sold_out else 0)),
                "sold_out_early": bool(sold_out),
                "is_closed_day": False,
                "is_synthetic": True,
            }
        )
    return rows
