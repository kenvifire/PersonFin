from datetime import date

from app.models import Account


def test_account_crud_scoped_to_user(client, auth_header_for):
    headers_a = auth_header_for("a@example.com")
    headers_b = auth_header_for("b@example.com")

    created = client.post(
        "/accounts",
        json={"name": "RBC RRSP", "institution": "RBC", "account_type": "rrsp"},
        headers=headers_a,
    ).json()
    account_id = created["id"]

    assert client.get(f"/accounts/{account_id}", headers=headers_a).status_code == 200
    assert client.get(f"/accounts/{account_id}", headers=headers_b).status_code == 404
    assert len(client.get("/accounts", headers=headers_a).json()) == 1
    assert client.delete(f"/accounts/{account_id}", headers=headers_a).status_code == 204
    assert client.get(f"/accounts/{account_id}", headers=headers_a).status_code == 404


def test_create_account_returns_created_fields(client, auth_header_for):
    headers = auth_header_for("create@example.com")

    response = client.post(
        "/accounts",
        json={"name": "TD Chequing", "institution": "TD", "account_type": "cash"},
        headers=headers,
    )

    assert response.status_code == 201
    body = response.json()
    assert body["name"] == "TD Chequing"
    assert body["institution"] == "TD"
    assert body["account_type"] == "cash"
    assert "id" in body
    assert "created_at" in body


def test_list_accounts_only_returns_own_accounts(client, auth_header_for):
    headers_a = auth_header_for("lista@example.com")
    headers_b = auth_header_for("listb@example.com")

    client.post(
        "/accounts",
        json={"name": "A1", "institution": "RBC", "account_type": "rrsp"},
        headers=headers_a,
    )
    client.post(
        "/accounts",
        json={"name": "B1", "institution": "TD", "account_type": "cash"},
        headers=headers_b,
    )

    response = client.get("/accounts", headers=headers_a)
    assert response.status_code == 200
    names = [account["name"] for account in response.json()]
    assert names == ["A1"]


def test_patch_account_updates_fields(client, auth_header_for):
    headers = auth_header_for("patch@example.com")
    created = client.post(
        "/accounts",
        json={"name": "Old Name", "institution": "RBC", "account_type": "rrsp"},
        headers=headers,
    ).json()

    response = client.patch(
        f"/accounts/{created['id']}",
        json={"name": "New Name", "institution": "RBC", "account_type": "rrsp"},
        headers=headers,
    )

    assert response.status_code == 200
    assert response.json()["name"] == "New Name"


def test_patch_another_users_account_returns_404(client, auth_header_for):
    headers_a = auth_header_for("patcha@example.com")
    headers_b = auth_header_for("patchb@example.com")
    created = client.post(
        "/accounts",
        json={"name": "A Account", "institution": "RBC", "account_type": "rrsp"},
        headers=headers_a,
    ).json()

    response = client.patch(
        f"/accounts/{created['id']}",
        json={"name": "Hijacked", "institution": "RBC", "account_type": "rrsp"},
        headers=headers_b,
    )

    assert response.status_code == 404


def test_delete_another_users_account_returns_404(client, auth_header_for):
    headers_a = auth_header_for("deletea@example.com")
    headers_b = auth_header_for("deleteb@example.com")
    created = client.post(
        "/accounts",
        json={"name": "A Account", "institution": "RBC", "account_type": "rrsp"},
        headers=headers_a,
    ).json()

    response = client.delete(f"/accounts/{created['id']}", headers=headers_b)

    assert response.status_code == 404
    # The account still exists for its owner.
    assert client.get(f"/accounts/{created['id']}", headers=headers_a).status_code == 200


def test_accounts_require_authentication(client):
    assert client.get("/accounts").status_code == 401
    assert client.post("/accounts", json={"name": "X", "institution": "Y", "account_type": "cash"}).status_code == 401


_SNAPSHOT = {"taken_at": "2026-11-08", "holdings": [{"label": "Cash", "asset_class": "cash", "quantity": None, "value": 100.0, "currency": "USD", "country": "CA"}]}


def test_delete_account_with_snapshots_is_409_and_keeps_history(client, auth_header_for, db_session):
    from app.models import Holding, Snapshot

    headers = auth_header_for("history@example.com")
    account_id = client.post("/accounts", json={"name": "RBC", "institution": "RBC", "account_type": "cash"}, headers=headers).json()["id"]
    assert client.post(f"/accounts/{account_id}/snapshots", json=_SNAPSHOT, headers=headers).status_code == 201

    response = client.delete(f"/accounts/{account_id}", headers=headers)

    assert response.status_code == 409
    assert client.get(f"/accounts/{account_id}", headers=headers).status_code == 200
    db_session.expire_all()
    assert db_session.query(Snapshot).filter(Snapshot.account_id == account_id).count() == 1
    assert db_session.query(Holding).count() == 1
    assert client.get("/dashboard?currency=USD", headers=headers).json()["net_worth"] == 100.0


def test_delete_account_without_snapshots_is_204(client, auth_header_for):
    headers = auth_header_for("mistake@example.com")
    account_id = client.post("/accounts", json={"name": "Oops", "institution": "RBC", "account_type": "cash"}, headers=headers).json()["id"]

    assert client.delete(f"/accounts/{account_id}", headers=headers).status_code == 204
    assert client.get(f"/accounts/{account_id}", headers=headers).status_code == 404


def test_patch_account_is_a_partial_update(client, auth_header_for):
    headers = auth_header_for("partial@example.com")
    created = client.post("/accounts", json={"name": "Old Name", "institution": "RBC", "account_type": "rrsp"}, headers=headers).json()

    response = client.patch(f"/accounts/{created['id']}", json={"name": "New Name"}, headers=headers)

    assert response.status_code == 200
    body = response.json()
    assert body["name"] == "New Name"
    assert body["institution"] == "RBC"
    assert body["account_type"] == "rrsp"

    # An empty patch changes nothing; an explicit null is rejected.
    assert client.patch(f"/accounts/{created['id']}", json={}, headers=headers).json()["name"] == "New Name"
    assert client.patch(f"/accounts/{created['id']}", json={"institution": None}, headers=headers).status_code == 422
    assert client.get(f"/accounts/{created['id']}", headers=headers).json()["institution"] == "RBC"


def test_account_out_includes_connection_id_and_country(client, auth_header_for):
    headers = auth_header_for("connfields@example.com")
    created = client.post(
        "/accounts", json={"name": "Manual", "institution": "RBC", "account_type": "cash"}, headers=headers
    ).json()

    response = client.get(f"/accounts/{created['id']}", headers=headers)

    assert response.status_code == 200
    body = response.json()
    assert body["connection_id"] is None
    assert body["country"] is None


def test_confirm_current_copies_the_latest_snapshot_forward(client, auth_header_for, db_session):
    from app.models import Holding, Snapshot

    headers = auth_header_for("confirm@example.com")
    account_id = client.post(
        "/accounts", json={"name": "RBC", "institution": "RBC", "account_type": "cash"}, headers=headers
    ).json()["id"]
    assert client.post(f"/accounts/{account_id}/snapshots", json=_SNAPSHOT, headers=headers).status_code == 201

    response = client.post(f"/accounts/{account_id}/confirm-current", headers=headers)

    assert response.status_code == 201
    body = response.json()
    assert body["taken_at"] == str(date.today())

    db_session.expire_all()
    snapshots = (
        db_session.query(Snapshot)
        .filter(Snapshot.account_id == account_id)
        .order_by(Snapshot.taken_at.asc())
        .all()
    )
    assert len(snapshots) == 2
    original, copy = snapshots
    assert copy.taken_at == date.today()

    original_holdings = db_session.query(Holding).filter(Holding.snapshot_id == original.id).all()
    copy_holdings = db_session.query(Holding).filter(Holding.snapshot_id == copy.id).all()
    assert len(original_holdings) == 1
    assert len(copy_holdings) == 1
    original_holding, copy_holding = original_holdings[0], copy_holdings[0]

    assert copy_holding.id != original_holding.id
    assert copy_holding.snapshot_id != original_holding.snapshot_id
    for field in (
        "label",
        "asset_class",
        "quantity",
        "value",
        "currency",
        "country",
        "value_usd",
        "fx_rate_to_usd",
    ):
        assert getattr(copy_holding, field) == getattr(original_holding, field), field


def test_confirm_current_rejects_a_synced_account(client, auth_header_for, db_session):
    from app.models import Connection

    headers = auth_header_for("syncedconfirm@example.com")
    created = client.post(
        "/accounts", json={"name": "Synced", "institution": "RBC", "account_type": "cash"}, headers=headers
    ).json()
    account = db_session.get(Account, created["id"])
    connection = Connection(
        user_id=account.user_id, provider="simplefin", access_token_encrypted="irrelevant"
    )
    db_session.add(connection)
    db_session.flush()
    account.connection_id = connection.id
    db_session.commit()

    response = client.post(f"/accounts/{created['id']}/confirm-current", headers=headers)

    assert response.status_code == 409


def test_confirm_current_rejects_an_account_with_no_snapshots(client, auth_header_for):
    headers = auth_header_for("nosnapshotconfirm@example.com")
    created = client.post(
        "/accounts", json={"name": "Fresh", "institution": "RBC", "account_type": "cash"}, headers=headers
    ).json()

    response = client.post(f"/accounts/{created['id']}/confirm-current", headers=headers)

    assert response.status_code == 409


def test_confirm_current_rejects_an_account_already_confirmed_today(client, auth_header_for):
    """The latest snapshot's `taken_at` already being today (whether from
    an earlier `confirm-current` call today, a same-day upload, or
    somehow a future date) means there's nothing to confirm forward —
    "nothing changed since today" isn't a meaningful statement to make
    twice in one day."""
    headers = auth_header_for("alreadytoday@example.com")
    created = client.post(
        "/accounts", json={"name": "RBC", "institution": "RBC", "account_type": "cash"}, headers=headers
    ).json()
    today_snapshot = {
        "taken_at": str(date.today()),
        "holdings": [
            {"label": "Cash", "asset_class": "cash", "quantity": None, "value": 100.0, "currency": "USD", "country": "CA"}
        ],
    }
    assert client.post(
        f"/accounts/{created['id']}/snapshots", json=today_snapshot, headers=headers
    ).status_code == 201

    response = client.post(f"/accounts/{created['id']}/confirm-current", headers=headers)

    assert response.status_code == 409


def test_confirm_current_tiebreaks_same_taken_at_snapshots_by_created_at(client, auth_header_for, db_session):
    """Two snapshots dated the same day must resolve "latest" by
    `created_at` (and `id` after that) — the exact tiebreak convention
    `services/dashboard.py`'s `_snapshot_order_key` already uses — not by
    whichever an unordered query happens to return first."""
    from datetime import datetime, timedelta

    from app.models import Holding, Snapshot

    headers = auth_header_for("tiebreak@example.com")
    account_id = client.post(
        "/accounts", json={"name": "RBC", "institution": "RBC", "account_type": "cash"}, headers=headers
    ).json()["id"]

    same_day = date.today() - timedelta(days=1)
    earlier = Snapshot(account_id=account_id, taken_at=same_day, created_at=datetime(2026, 1, 1, 9, 0, 0))
    db_session.add(earlier)
    db_session.flush()
    db_session.add(
        Holding(
            snapshot_id=earlier.id, label="Earlier", asset_class="cash", quantity=None,
            value=100.0, currency="USD", country="CA", value_usd=100.0, fx_rate_to_usd=1.0,
        )
    )
    later = Snapshot(account_id=account_id, taken_at=same_day, created_at=datetime(2026, 1, 1, 15, 0, 0))
    db_session.add(later)
    db_session.flush()
    db_session.add(
        Holding(
            snapshot_id=later.id, label="Later", asset_class="cash", quantity=None,
            value=999.0, currency="USD", country="CA", value_usd=999.0, fx_rate_to_usd=1.0,
        )
    )
    db_session.commit()

    response = client.post(f"/accounts/{account_id}/confirm-current", headers=headers)

    assert response.status_code == 201
    body = response.json()
    assert len(body["holdings"]) == 1
    assert body["holdings"][0]["label"] == "Later"
    assert body["holdings"][0]["value"] == 999.0
