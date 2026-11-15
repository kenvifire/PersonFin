"""HTTP layer for the dashboard summary. Thin by design: validates the
requested display currency and delegates all aggregation to
`services.dashboard.build_dashboard`.
"""

from fastapi import APIRouter, Depends, HTTPException, Query, status
from sqlalchemy.orm import Session

from app.auth.dependencies import get_current_user
from app.db import get_db
from app.models import User
from app.schemas.dashboard import DashboardOut, GroupedTrendOut
from app.services import fx
from app.services.dashboard import build_dashboard, build_grouped_trend

router = APIRouter(prefix="/dashboard", tags=["dashboard"])

GROUP_BY_VALUES = {"none", "account", "asset_class", "currency"}


@router.get("", response_model=DashboardOut)
def get_dashboard(
    currency: str = Query(..., description="ISO currency code to display amounts in"),
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
    fx_provider: fx.FXRateProvider = Depends(fx.get_fx_provider),
) -> DashboardOut:
    if currency not in fx.SUPPORTED_CURRENCIES:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=f"Unsupported currency: {currency}",
        )
    return build_dashboard(db, current_user.id, currency, fx_provider)


@router.get("/trend", response_model=GroupedTrendOut)
def get_dashboard_trend(
    currency: str = Query(..., description="ISO currency code to display amounts in"),
    group_by: str = Query(..., description="One of none|account|asset_class|currency"),
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
    fx_provider: fx.FXRateProvider = Depends(fx.get_fx_provider),
) -> GroupedTrendOut:
    if currency not in fx.SUPPORTED_CURRENCIES:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=f"Unsupported currency: {currency}",
        )
    if group_by not in GROUP_BY_VALUES:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail=f"Unsupported group_by: {group_by}",
        )
    return build_grouped_trend(db, current_user.id, currency, group_by, fx_provider)
