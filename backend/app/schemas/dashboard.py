"""Pydantic schemas for the `GET /dashboard` summary API."""

from datetime import date

from pydantic import BaseModel


class AccountSummary(BaseModel):
    account_id: int
    name: str
    as_of: date | None
    value: float


class TrendPoint(BaseModel):
    taken_at: date
    net_worth: float


class DashboardOut(BaseModel):
    net_worth: float
    currency: str
    by_asset_class: dict[str, float]
    by_country: dict[str, float]
    accounts: list[AccountSummary]
    trend: list[TrendPoint]


class TrendSeriesPoint(BaseModel):
    taken_at: date
    value: float


class TrendSeries(BaseModel):
    key: str
    points: list[TrendSeriesPoint]


class GroupedTrendOut(BaseModel):
    series: list[TrendSeries]


class AttributionItem(BaseModel):
    key: str
    start_value: float
    end_value: float
    change: float


class AttributionOut(BaseModel):
    items: list[AttributionItem]


class LargestHolding(BaseModel):
    label: str
    asset_class: str
    value: float
    pct_of_net_worth: float


class RiskOut(BaseModel):
    by_currency: dict[str, float]
    largest_holding: LargestHolding | None
