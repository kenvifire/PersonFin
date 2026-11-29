from app.crypto import encrypt_token
from app.models import Connection, User


def _make_user(db_session, email="sync-script@example.com") -> User:
    user = User(google_sub=f"sub-{email}", email=email)
    db_session.add(user)
    db_session.commit()
    db_session.refresh(user)
    return user


def _make_connection(db_session, user: User) -> Connection:
    connection = Connection(
        user_id=user.id,
        provider="simplefin",
        access_token_encrypted=encrypt_token("https://u:p@example.com/simplefin"),
    )
    db_session.add(connection)
    db_session.commit()
    db_session.refresh(connection)
    return connection


def test_main_syncs_every_connection_independently(monkeypatch, db_session):
    """One connection raising out of `sync_connection` must not stop the
    script from attempting the next connection — this is the defense-in-depth
    try/except around each `sync_connection` call that the script adds on
    top of `sync_connection`'s own internal error handling."""
    import app.sync_connections as sync_connections_module

    user = _make_user(db_session)
    first = _make_connection(db_session, user)
    second = _make_connection(db_session, user)

    # main() opens its own `SessionLocal()` — point that at the same
    # session the test seeded data with/into, so main() sees the two
    # connections just created.
    monkeypatch.setattr(sync_connections_module, "SessionLocal", lambda: db_session)

    calls: list[int] = []

    def fake_sync_connection(db, connection, provider, fx_provider):
        calls.append(connection.id)
        if connection.id == first.id:
            raise RuntimeError("boom")

    monkeypatch.setattr(sync_connections_module, "sync_connection", fake_sync_connection)

    sync_connections_module.main()

    assert calls == [first.id, second.id]
