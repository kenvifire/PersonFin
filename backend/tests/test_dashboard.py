from datetime import date

import pytest

from app.models import Account, Connection, User
from app.schemas.dashboard import AttributionItem
from app.services.dashboard import build_attribution
from conftest import FailingFXRateProvider, FakeFXRateProvider


def _cash_snapshot(taken_at: str, value: float, currency: str = "USD") -> dict:
    return {
        "taken_at": taken_at,
        "holdings": [
            {"label": "Cash", "asset_class": "cash", "quantity": None, "value": value, "currency": currency, "country": "CA"}
        ],
    }


def _create_account(client, headers, name: str) -> int:
    response = client.post("/accounts", json={"name": name, "institution": name, "account_type": "cash"}, headers=headers)
    assert response.status_code == 201
    return response.json()["id"]


def _post_snapshot(client, headers, account_id: int, payload: dict) -> None:
    response = client.post(f"/accounts/{account_id}/snapshots", json=payload, headers=headers)
    assert response.status_code == 201, response.text


def test_dashboard_for_new_user_is_empty(client, auth_header_for):
    headers = auth_header_for("new@example.com")
    response = client.get("/dashboard?currency=USD", headers=headers)
    assert response.status_code == 200
    body = response.json()
    assert body["net_worth"] == 0.0
    assert body["by_asset_class"] == {}
    assert body["accounts"] == []


def test_dashboard_sums_latest_snapshot_per_account(client, auth_header_for):
    headers = auth_header_for("a@example.com")
    account_id = client.post("/accounts", json={"name": "RBC", "institution": "RBC", "account_type": "cash"}, headers=headers).json()["id"]
    client.post(f"/accounts/{account_id}/snapshots", json={"taken_at": "2026-10-01", "holdings": [{"label": "Cash", "asset_class": "cash", "quantity": None, "value": 500.0, "currency": "USD", "country": "CA"}]}, headers=headers)
    client.post(f"/accounts/{account_id}/snapshots", json={"taken_at": "2026-11-08", "holdings": [{"label": "Cash", "asset_class": "cash", "quantity": None, "value": 800.0, "currency": "USD", "country": "CA"}]}, headers=headers)

    response = client.get("/dashboard?currency=USD", headers=headers)
    body = response.json()
    assert body["net_worth"] == 800.0  # latest snapshot only, not summed across both
    assert len(body["trend"]) == 2


def test_dashboard_rejects_unsupported_currency(client, auth_header_for):
    headers = auth_header_for("a@example.com")
    response = client.get("/dashboard?currency=XYZ", headers=headers)
    assert response.status_code == 422


def test_trend_carries_each_accounts_latest_value_forward(client, auth_header_for):
    """Two accounts updated on different dates: an account's latest
    value as of each date carries forward, and an account with no
    snapshot yet contributes 0."""
    headers = auth_header_for("trend@example.com")
    bank = _create_account(client, headers, "Bank")
    broker = _create_account(client, headers, "Broker")

    _post_snapshot(client, headers, bank, _cash_snapshot("2026-10-01", 1000.0))
    _post_snapshot(client, headers, broker, _cash_snapshot("2026-10-15", 500.0))
    _post_snapshot(client, headers, bank, _cash_snapshot("2026-11-01", 1200.0))

    body = client.get("/dashboard?currency=USD", headers=headers).json()

    assert [(point["taken_at"], point["net_worth"]) for point in body["trend"]] == [
        ("2026-10-01", 1000.0),  # broker doesn't exist yet -> contributes 0
        ("2026-10-15", 1500.0),  # bank's 1000 carries forward + broker 500
        ("2026-11-01", 1700.0),  # bank's new 1200 + broker's 500 carried forward
    ]
    # The latest trend point is the current net worth.
    assert body["trend"][-1]["net_worth"] == body["net_worth"]


def test_trend_does_not_double_count_same_day_snapshots(client, auth_header_for):
    """One account uploading twice on the same date: only the later of
    the two counts for that date, never their sum."""
    headers = auth_header_for("sameday@example.com")
    bank = _create_account(client, headers, "Bank")
    broker = _create_account(client, headers, "Broker")

    _post_snapshot(client, headers, broker, _cash_snapshot("2026-10-01", 300.0))
    _post_snapshot(client, headers, bank, _cash_snapshot("2026-11-08", 100.0))
    _post_snapshot(client, headers, bank, _cash_snapshot("2026-11-08", 250.0))  # correction, same day

    body = client.get("/dashboard?currency=USD", headers=headers).json()

    assert [(point["taken_at"], point["net_worth"]) for point in body["trend"]] == [
        ("2026-10-01", 300.0),
        ("2026-11-08", 550.0),  # 250 (bank's latest that day) + 300 (broker), not 100 + 250 + 300
    ]
    assert body["net_worth"] == 550.0


def test_dashboard_converts_all_amounts_with_one_fx_lookup(client, auth_header_for, use_fx_provider):
    headers = auth_header_for("onefx@example.com")
    bank = _create_account(client, headers, "Bank")
    broker = _create_account(client, headers, "Broker")
    _post_snapshot(client, headers, bank, _cash_snapshot("2026-10-01", 720.0))
    _post_snapshot(client, headers, broker, _cash_snapshot("2026-10-15", 72.0))
    _post_snapshot(client, headers, bank, _cash_snapshot("2026-11-01", 144.0))

    provider = use_fx_provider(FakeFXRateProvider())
    response = client.get("/dashboard?currency=CAD", headers=headers)

    assert response.status_code == 200
    assert provider.calls == [("USD", "CAD")]
    body = response.json()
    assert body["net_worth"] == pytest.approx(300.0)  # (144 + 72) USD / 0.72
    assert [point["net_worth"] for point in body["trend"]] == pytest.approx([1000.0, 1100.0, 300.0])
    assert body["by_asset_class"] == {"cash": pytest.approx(300.0)}


def test_dashboard_returns_503_when_fx_is_unavailable(client, auth_header_for, use_fx_provider):
    headers = auth_header_for("fxdown@example.com")
    account_id = _create_account(client, headers, "Bank")
    _post_snapshot(client, headers, account_id, _cash_snapshot("2026-11-08", 100.0))

    use_fx_provider(FailingFXRateProvider())
    response = client.get("/dashboard?currency=CAD", headers=headers)

    assert response.status_code == 503
    assert response.json() == {"detail": "Exchange rate temporarily unavailable, try again shortly"}


def test_trend_group_by_none_matches_dashboard_trend_exactly(client, auth_header_for):
    headers = auth_header_for("groupnone@example.com")
    bank = _create_account(client, headers, "Bank")
    broker = _create_account(client, headers, "Broker")
    _post_snapshot(client, headers, bank, _cash_snapshot("2026-10-01", 1000.0))
    _post_snapshot(client, headers, broker, _cash_snapshot("2026-10-15", 500.0))

    dashboard = client.get("/dashboard?currency=USD", headers=headers).json()
    trend = client.get("/dashboard/trend?currency=USD&group_by=none", headers=headers).json()

    assert trend["series"] == [
        {
            "key": "Total",
            "points": [
                {"taken_at": point["taken_at"], "value": point["net_worth"]}
                for point in dashboard["trend"]
            ],
        }
    ]


def test_trend_group_by_asset_class_sums_each_classes_holdings_across_accounts(client, auth_header_for):
    headers = auth_header_for("groupasset@example.com")
    bank = _create_account(client, headers, "Bank")
    broker = _create_account(client, headers, "Broker")
    _post_snapshot(client, headers, bank, {
        "taken_at": "2026-10-01",
        "holdings": [{"label": "Cash", "asset_class": "cash", "quantity": None, "value": 500.0, "currency": "USD", "country": "CA"}],
    })
    _post_snapshot(client, headers, broker, {
        "taken_at": "2026-10-01",
        "holdings": [{"label": "VFV", "asset_class": "equity", "quantity": 1, "value": 300.0, "currency": "USD", "country": "CA"}],
    })

    body = client.get("/dashboard/trend?currency=USD&group_by=asset_class", headers=headers).json()
    series_by_key = {s["key"]: s["points"] for s in body["series"]}

    assert series_by_key["cash"] == [{"taken_at": "2026-10-01", "value": 500.0}]
    assert series_by_key["equity"] == [{"taken_at": "2026-10-01", "value": 300.0}]


def test_trend_group_by_account_gives_one_series_per_account(client, auth_header_for):
    headers = auth_header_for("groupaccount@example.com")
    bank = _create_account(client, headers, "Bank")
    _post_snapshot(client, headers, bank, _cash_snapshot("2026-10-01", 200.0))

    body = client.get("/dashboard/trend?currency=USD&group_by=account", headers=headers).json()

    assert body["series"] == [{"key": "Bank", "points": [{"taken_at": "2026-10-01", "value": 200.0}]}]


def test_trend_rejects_unsupported_group_by(client, auth_header_for):
    headers = auth_header_for("badgroup@example.com")
    response = client.get("/dashboard/trend?currency=USD&group_by=country", headers=headers)
    assert response.status_code == 422


def test_trend_rejects_unsupported_currency(client, auth_header_for):
    headers = auth_header_for("badcurrency@example.com")
    response = client.get("/dashboard/trend?currency=XYZ&group_by=none", headers=headers)
    assert response.status_code == 422


# --- Attribution (net-worth change over a period) ---------------------------

def _holding_snapshot(taken_at: str, asset_class: str, value: float) -> dict:
    return {
        "taken_at": taken_at,
        "holdings": [
            {"label": asset_class, "asset_class": asset_class, "quantity": None, "value": value, "currency": "USD", "country": "CA"}
        ],
    }


def _user_id(db_session, email: str) -> int:
    return db_session.query(User).filter(User.email == email).one().id


def test_attribution_diffs_two_dates_by_group(client, auth_header_for, db_session):
    headers = auth_header_for("attr-diff@example.com")
    account_a = _create_account(client, headers, "A")
    account_b = _create_account(client, headers, "B")
    _post_snapshot(client, headers, account_a, _holding_snapshot("2026-01-01", "equity", 1000.0))
    _post_snapshot(client, headers, account_b, _holding_snapshot("2026-01-15", "bond", 500.0))
    _post_snapshot(client, headers, account_a, _holding_snapshot("2026-02-01", "equity", 1500.0))

    result = build_attribution(
        db_session, _user_id(db_session, "attr-diff@example.com"), "USD", "asset_class",
        date(2026, 1, 1), date(2026, 2, 1), FakeFXRateProvider(),
    )

    items = {item.key: item for item in result.items}
    assert items["equity"].start_value == 1000
    assert items["equity"].end_value == 1500
    assert items["equity"].change == 500
    assert items["bond"].start_value == 0
    assert items["bond"].end_value == 500
    assert items["bond"].change == 500


def test_attribution_shows_negative_change_for_a_key_that_disappears(client, auth_header_for, db_session):
    headers = auth_header_for("attr-gone@example.com")
    account_a = _create_account(client, headers, "A")
    _post_snapshot(client, headers, account_a, _holding_snapshot("2026-01-01", "crypto", 1000.0))
    _post_snapshot(client, headers, account_a, _holding_snapshot("2026-02-01", "equity", 200.0))

    result = build_attribution(
        db_session, _user_id(db_session, "attr-gone@example.com"), "USD", "asset_class",
        date(2026, 1, 1), date(2026, 2, 1), FakeFXRateProvider(),
    )

    crypto = next(i for i in result.items if i.key == "crypto")
    assert crypto.start_value == 1000
    assert crypto.end_value == 0
    assert crypto.change == -1000


def test_attribution_group_by_none_returns_one_total_item(client, auth_header_for, db_session):
    headers = auth_header_for("attr-none@example.com")
    account_a = _create_account(client, headers, "A")
    _post_snapshot(client, headers, account_a, _holding_snapshot("2026-01-01", "equity", 1000.0))
    _post_snapshot(client, headers, account_a, _holding_snapshot("2026-02-01", "equity", 1500.0))

    result = build_attribution(
        db_session, _user_id(db_session, "attr-none@example.com"), "USD", "none",
        date(2026, 1, 1), date(2026, 2, 1), FakeFXRateProvider(),
    )

    assert [item.key for item in result.items] == ["Total"]
    assert result.items[0].change == 500


def test_attribution_group_by_none_returns_total_even_with_no_data(client, auth_header_for, db_session):
    auth_header_for("attr-nodata@example.com")  # user exists, has zero snapshots

    result = build_attribution(
        db_session, _user_id(db_session, "attr-nodata@example.com"), "USD", "none",
        date(2026, 1, 1), date(2026, 2, 1), FakeFXRateProvider(),
    )

    assert result.items == [AttributionItem(key="Total", start_value=0.0, end_value=0.0, change=0.0)]


def test_attribution_start_date_before_any_data_treats_start_as_empty(client, auth_header_for, db_session):
    headers = auth_header_for("attr-early@example.com")
    account_a = _create_account(client, headers, "A")
    _post_snapshot(client, headers, account_a, _holding_snapshot("2026-02-01", "equity", 1500.0))

    result = build_attribution(
        db_session, _user_id(db_session, "attr-early@example.com"), "USD", "asset_class",
        date(2000, 1, 1), date(2026, 2, 1), FakeFXRateProvider(),
    )

    assert result.items
    assert all(item.start_value == 0 for item in result.items)


def test_attribution_is_unaffected_by_a_relink_between_the_two_dates(client, auth_header_for, db_session):
    headers = auth_header_for("attr-relink@example.com")
    account_a = _create_account(client, headers, "A")
    _post_snapshot(client, headers, account_a, _holding_snapshot("2026-01-01", "equity", 1000.0))

    user_id = _user_id(db_session, "attr-relink@example.com")
    connection = Connection(user_id=user_id, provider="fake", access_token_encrypted="x")
    db_session.add(connection)
    db_session.flush()
    db_session.query(Account).filter(Account.id == account_a).one().connection_id = connection.id
    db_session.commit()

    _post_snapshot(client, headers, account_a, _holding_snapshot("2026-02-01", "equity", 1500.0))

    result = build_attribution(
        db_session, user_id, "USD", "asset_class",
        date(2026, 1, 1), date(2026, 2, 1), FakeFXRateProvider(),
    )

    equity = next(i for i in result.items if i.key == "equity")
    assert equity.start_value == 1000
    assert equity.end_value == 1500
    assert equity.change == 500


def test_attribution_rejects_start_after_end(client, auth_header_for):
    headers = auth_header_for("attr-range@example.com")
    response = client.get(
        "/dashboard/attribution?currency=USD&group_by=asset_class&start_date=2026-02-01&end_date=2026-01-01",
        headers=headers,
    )
    assert response.status_code == 422
    assert response.json() == {"detail": "start_date must be on or before end_date"}


def test_attribution_rejects_unsupported_group_by(client, auth_header_for):
    headers = auth_header_for("attr-badgroup@example.com")
    response = client.get(
        "/dashboard/attribution?currency=USD&group_by=country&start_date=2026-01-01&end_date=2026-02-01",
        headers=headers,
    )
    assert response.status_code == 422


def test_attribution_rejects_unsupported_currency(client, auth_header_for):
    headers = auth_header_for("attr-badcurrency@example.com")
    response = client.get(
        "/dashboard/attribution?currency=XYZ&group_by=none&start_date=2026-01-01&end_date=2026-02-01",
        headers=headers,
    )
    assert response.status_code == 422


# --- Risk (concentration and currency exposure) -----------------------------

def _risk_snapshot(taken_at: str, holdings: list[tuple[str, str, float, str]]) -> dict:
    """holdings: (label, asset_class, value, currency) tuples."""
    return {
        "taken_at": taken_at,
        "holdings": [
            {"label": label, "asset_class": asset_class, "quantity": None, "value": value, "currency": currency, "country": "CA"}
            for label, asset_class, value, currency in holdings
        ],
    }


def test_risk_reports_by_currency_and_largest_holding(client, auth_header_for):
    headers = auth_header_for("risk-basic@example.com")
    account_a = _create_account(client, headers, "A")
    _post_snapshot(client, headers, account_a, _risk_snapshot("2026-01-01", [
        ("Big ETF", "equity", 800.0, "USD"),
        ("Savings", "cash", 200.0, "USD"),
    ]))

    response = client.get("/dashboard/risk?currency=USD", headers=headers)

    assert response.status_code == 200
    body = response.json()
    assert body["by_currency"] == {"USD": 1000.0}
    assert body["largest_holding"] == {
        "label": "Big ETF",
        "asset_class": "equity",
        "value": 800.0,
        "pct_of_net_worth": pytest.approx(80.0),
    }


def test_risk_largest_holding_is_across_all_accounts(client, auth_header_for):
    headers = auth_header_for("risk-multi@example.com")
    account_a = _create_account(client, headers, "A")
    account_b = _create_account(client, headers, "B")
    _post_snapshot(client, headers, account_a, _risk_snapshot("2026-01-01", [("Cash", "cash", 600.0, "USD")]))
    _post_snapshot(client, headers, account_b, _risk_snapshot("2026-01-01", [("Stock", "equity", 400.0, "USD")]))

    body = client.get("/dashboard/risk?currency=USD", headers=headers).json()

    assert body["largest_holding"]["label"] == "Cash"
    assert body["largest_holding"]["pct_of_net_worth"] == pytest.approx(60.0)


def test_risk_ignores_superseded_snapshots(client, auth_header_for):
    headers = auth_header_for("risk-latest@example.com")
    account_a = _create_account(client, headers, "A")
    _post_snapshot(client, headers, account_a, _risk_snapshot("2026-01-01", [("Old", "equity", 5000.0, "USD")]))
    _post_snapshot(client, headers, account_a, _risk_snapshot("2026-02-01", [("New", "equity", 100.0, "USD")]))

    body = client.get("/dashboard/risk?currency=USD", headers=headers).json()

    assert body["by_currency"] == {"USD": 100.0}
    assert body["largest_holding"]["label"] == "New"
    assert body["largest_holding"]["pct_of_net_worth"] == pytest.approx(100.0)


def test_risk_with_zero_net_worth_has_no_largest_holding(client, auth_header_for):
    headers = auth_header_for("risk-empty@example.com")
    _create_account(client, headers, "Empty")  # no snapshot at all

    response = client.get("/dashboard/risk?currency=USD", headers=headers)

    assert response.status_code == 200
    assert response.json() == {"by_currency": {}, "largest_holding": None}


def test_risk_converts_amounts_with_display_currency(client, auth_header_for, use_fx_provider):
    headers = auth_header_for("risk-fx@example.com")
    account_a = _create_account(client, headers, "A")
    _post_snapshot(client, headers, account_a, _risk_snapshot("2026-01-01", [
        ("Big ETF", "equity", 800.0, "USD"),
        ("Savings", "cash", 200.0, "USD"),
    ]))

    provider = use_fx_provider(FakeFXRateProvider())
    response = client.get("/dashboard/risk?currency=CAD", headers=headers)

    assert response.status_code == 200
    assert provider.calls == [("USD", "CAD")]
    body = response.json()
    # Keys stay the holding currency; amounts are scaled by USD->CAD (1 / 0.72).
    assert body["by_currency"] == {"USD": pytest.approx(1000.0 / 0.72)}
    assert body["largest_holding"]["value"] == pytest.approx(800.0 / 0.72)
    assert body["largest_holding"]["pct_of_net_worth"] == pytest.approx(80.0)


def test_risk_rejects_unsupported_currency(client, auth_header_for):
    headers = auth_header_for("risk-badcur@example.com")
    response = client.get("/dashboard/risk?currency=XYZ", headers=headers)
    assert response.status_code == 422
