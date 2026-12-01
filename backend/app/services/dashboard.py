"""Dashboard aggregation service.

Net worth and the asset-class/country breakdowns only count each
account's *latest* snapshot (by `taken_at`, tie-broken by `created_at`
and then `id`) — an account's current state is its latest snapshot,
never a sum across snapshots (the "current state is a merge" rule
from the spec: a later snapshot supersedes, it doesn't add to, an
earlier one).

`trend` applies that same rule at every point in time: for each
distinct `taken_at` across all of the user's snapshots, the point's
value is the sum, over every account, of that account's latest snapshot
with `taken_at <= that date` (same tie-break). An account's value
carries forward until it's superseded; an account with no snapshot yet
as of a date contributes 0 to that point. Multiple snapshots for the
same account on the same date never double-count — only the latest one
counts.

All aggregation happens in USD (via each holding's locked `value_usd`)
and is converted to `display_currency` with a single USD->display rate
fetched once per `build_dashboard` call, never re-deriving a holding's
USD value from a current rate.
"""

from collections import defaultdict
from datetime import date as Date

from sqlalchemy.orm import Session, joinedload

from app.models import Account, Snapshot
from app.schemas.dashboard import (
    AccountSummary,
    AttributionItem,
    AttributionOut,
    DashboardOut,
    GroupedTrendOut,
    LargestHolding,
    RiskOut,
    TrendPoint,
    TrendSeries,
    TrendSeriesPoint,
)
from app.services import fx
from app.services.fx import FXRateProvider

USD = "USD"


def _snapshot_order_key(snapshot: Snapshot) -> tuple:
    # `created_at` only has second resolution on SQLite, so `id` is the
    # final, always-unique tie-breaker.
    return (snapshot.taken_at, snapshot.created_at, snapshot.id)


def _latest_snapshot(account: Account) -> Snapshot | None:
    if not account.snapshots:
        return None
    return max(account.snapshots, key=_snapshot_order_key)


def _snapshot_total_usd(snapshot: Snapshot) -> float:
    return sum(h.value_usd for h in snapshot.holdings)


def _snapshot_breakdown_usd(snapshot: Snapshot, group_by: str, account_name: str) -> dict[str, float]:
    """This account's contribution, broken down by `group_by`, for one
    snapshot. `"none"`/`"account"` never split within an account (one
    key each); `"asset_class"`/`"currency"` split by that holding field."""
    if group_by == "none":
        return {"Total": _snapshot_total_usd(snapshot)}
    if group_by == "account":
        return {account_name: _snapshot_total_usd(snapshot)}
    if group_by == "asset_class":
        breakdown: dict[str, float] = defaultdict(float)
        for holding in snapshot.holdings:
            breakdown[holding.asset_class] += holding.value_usd
        return dict(breakdown)
    if group_by == "currency":
        breakdown = defaultdict(float)
        for holding in snapshot.holdings:
            breakdown[holding.currency] += holding.value_usd
        return dict(breakdown)
    raise ValueError(f"Unsupported group_by: {group_by}")


def _build_grouped_trend_usd(accounts: list[Account], group_by: str) -> list[tuple[Date, dict[str, float]]]:
    """Same carry-forward sweep as the old `_build_trend_usd`, generalized
    to carry forward each account's latest *breakdown* dict (not just its
    total) and sum those dicts per date, per key."""
    # For each account, its breakdown dict *on* each date it has
    # snapshots for. Iterating in ascending order means the last write
    # per date wins, i.e. the latest snapshot on that date.
    per_account_by_date: list[dict[Date, dict[str, float]]] = []
    all_dates: set[Date] = set()
    for account in accounts:
        by_date: dict[Date, dict[str, float]] = {}
        for snapshot in sorted(account.snapshots, key=_snapshot_order_key):
            by_date[snapshot.taken_at] = _snapshot_breakdown_usd(snapshot, group_by, account.name)
        per_account_by_date.append(by_date)
        all_dates.update(by_date)

    # Sweep dates in order; each account's "current" breakdown is its
    # breakdown on the most recent date <= the sweep date ({} before
    # its first).
    current: list[dict[str, float]] = [{} for _ in per_account_by_date]
    trend: list[tuple[Date, dict[str, float]]] = []
    for day in sorted(all_dates):
        for index, by_date in enumerate(per_account_by_date):
            if day in by_date:
                current[index] = by_date[day]
        combined: dict[str, float] = defaultdict(float)
        for breakdown in current:
            for key, value in breakdown.items():
                combined[key] += value
        trend.append((day, dict(combined)))
    return trend


def _build_trend_usd(accounts: list[Account]) -> list[tuple[Date, float]]:
    """Per-date net worth in USD, carrying each account's latest value
    forward (see module docstring)."""
    return [(day, groups.get("Total", 0.0)) for day, groups in _build_grouped_trend_usd(accounts, "none")]


def build_dashboard(
    db: Session,
    user_id: int,
    display_currency: str,
    fx_provider: FXRateProvider,
) -> DashboardOut:
    accounts = (
        db.query(Account)
        .options(joinedload(Account.snapshots).joinedload(Snapshot.holdings))
        .filter(Account.user_id == user_id)
        .all()
    )

    # One rate lookup per call, reused for every bucket below.
    usd_to_display = fx.convert(1.0, USD, display_currency, fx_provider)

    def to_display(amount_usd: float) -> float:
        return amount_usd * usd_to_display

    net_worth_usd = 0.0
    by_asset_class_usd: dict[str, float] = defaultdict(float)
    by_country_usd: dict[str, float] = defaultdict(float)
    account_summaries: list[AccountSummary] = []

    for account in accounts:
        latest = _latest_snapshot(account)
        if latest is None:
            account_summaries.append(
                AccountSummary(account_id=account.id, name=account.name, as_of=None, value=0.0)
            )
            continue

        account_total_usd = _snapshot_total_usd(latest)
        net_worth_usd += account_total_usd
        for holding in latest.holdings:
            by_asset_class_usd[holding.asset_class] += holding.value_usd
            by_country_usd[holding.country] += holding.value_usd
        account_summaries.append(
            AccountSummary(
                account_id=account.id,
                name=account.name,
                as_of=latest.taken_at,
                value=to_display(account_total_usd),
            )
        )

    trend = [
        TrendPoint(taken_at=taken_at, net_worth=to_display(total_usd))
        for taken_at, total_usd in _build_trend_usd(accounts)
    ]

    return DashboardOut(
        net_worth=to_display(net_worth_usd),
        currency=display_currency,
        by_asset_class={
            asset_class: to_display(total_usd)
            for asset_class, total_usd in by_asset_class_usd.items()
        },
        by_country={
            country: to_display(total_usd)
            for country, total_usd in by_country_usd.items()
        },
        accounts=account_summaries,
        trend=trend,
    )


def build_grouped_trend(
    db: Session,
    user_id: int,
    display_currency: str,
    group_by: str,
    fx_provider: FXRateProvider,
) -> GroupedTrendOut:
    accounts = (
        db.query(Account)
        .options(joinedload(Account.snapshots).joinedload(Snapshot.holdings))
        .filter(Account.user_id == user_id)
        .all()
    )

    usd_to_display = fx.convert(1.0, USD, display_currency, fx_provider)

    def to_display(amount_usd: float) -> float:
        return amount_usd * usd_to_display

    grouped_trend = _build_grouped_trend_usd(accounts, group_by)

    points_by_key: dict[str, list[TrendSeriesPoint]] = {}
    for taken_at, groups in grouped_trend:
        for key, total_usd in groups.items():
            points_by_key.setdefault(key, []).append(
                TrendSeriesPoint(taken_at=taken_at, value=to_display(total_usd))
            )

    series = [TrendSeries(key=key, points=points) for key, points in points_by_key.items()]

    return GroupedTrendOut(series=series)


def build_attribution(
    db: Session,
    user_id: int,
    display_currency: str,
    group_by: str,
    start_date: Date,
    end_date: Date,
    fx_provider: FXRateProvider,
) -> AttributionOut:
    """Per-group change in net worth between two dates. Each group's
    start/end value is its carried-forward value as of that date (0 if
    nothing existed yet), so a group that disappears shows a negative
    change."""
    accounts = (
        db.query(Account)
        .options(joinedload(Account.snapshots).joinedload(Snapshot.holdings))
        .filter(Account.user_id == user_id)
        .all()
    )
    usd_to_display = fx.convert(1.0, USD, display_currency, fx_provider)

    def breakdown_as_of(trend: list[tuple[Date, dict[str, float]]], as_of: Date) -> dict[str, float]:
        # The trend is sorted by date and each entry is the full state on
        # that date, so the last entry on or before `as_of` is the answer.
        latest: dict[str, float] = {}
        for taken_at, groups in trend:
            if taken_at <= as_of:
                latest = groups
        return latest

    trend = _build_grouped_trend_usd(accounts, group_by)
    start_breakdown = breakdown_as_of(trend, start_date)
    end_breakdown = breakdown_as_of(trend, end_date)

    # "none" always has exactly one key, even when no snapshot exists yet.
    keys = {"Total"} if group_by == "none" else set(start_breakdown) | set(end_breakdown)
    items = [
        AttributionItem(
            key=key,
            start_value=start_breakdown.get(key, 0.0) * usd_to_display,
            end_value=end_breakdown.get(key, 0.0) * usd_to_display,
            change=(end_breakdown.get(key, 0.0) - start_breakdown.get(key, 0.0)) * usd_to_display,
        )
        for key in keys
    ]
    items.sort(key=lambda item: item.change, reverse=True)
    return AttributionOut(items=items)


def build_risk(
    db: Session,
    user_id: int,
    display_currency: str,
    fx_provider: FXRateProvider,
) -> RiskOut:
    """Raw concentration inputs: each currency's current total, and the
    single largest holding across all accounts as a share of net worth.
    Thresholds for what counts as risky live in the frontend."""
    accounts = (
        db.query(Account)
        .options(joinedload(Account.snapshots).joinedload(Snapshot.holdings))
        .filter(Account.user_id == user_id)
        .all()
    )
    usd_to_display = fx.convert(1.0, USD, display_currency, fx_provider)

    net_worth_usd = 0.0
    by_currency_usd: dict[str, float] = defaultdict(float)
    largest: tuple[str, str, float] | None = None  # (label, asset_class, value_usd)

    for account in accounts:
        latest = _latest_snapshot(account)
        if latest is None:
            continue
        net_worth_usd += _snapshot_total_usd(latest)
        for holding in latest.holdings:
            by_currency_usd[holding.currency] += holding.value_usd
            if largest is None or holding.value_usd > largest[2]:
                largest = (holding.label, holding.asset_class, holding.value_usd)

    largest_holding = None
    if largest is not None and net_worth_usd > 0:
        label, asset_class, value_usd = largest
        largest_holding = LargestHolding(
            label=label,
            asset_class=asset_class,
            value=value_usd * usd_to_display,
            pct_of_net_worth=value_usd / net_worth_usd * 100,
        )

    return RiskOut(
        by_currency={currency: total * usd_to_display for currency, total in by_currency_usd.items()},
        largest_holding=largest_holding,
    )
