from sqlalchemy import text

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
    """One connection's `sync_connection` call failing with a real
    SQLAlchemy-level error (e.g. an `IntegrityError` during a commit/flush
    — something outside the narrow `(BankSyncError, InvalidToken)` /
    `(ValidationError, FXRateUnavailable)` catches inside
    `sync_connection` itself) leaves the shared `Session` needing a
    rollback. This must not stop the script from attempting the next
    connection, AND the next connection's own DB work must actually
    succeed — not merely be attempted — which only holds if `main()`
    rolls the session back before moving on."""
    import app.sync_connections as sync_connections_module

    user = _make_user(db_session)
    first = _make_connection(db_session, user)
    second = _make_connection(db_session, user)

    # main() opens its own `SessionLocal()` — point that at the same
    # session the test seeded data with/into, so main() sees the two
    # connections just created.
    monkeypatch.setattr(sync_connections_module, "SessionLocal", lambda: db_session)

    calls: list[int] = []
    second_connection_db_work_succeeded = False

    def fake_sync_connection(db, connection, provider, fx_provider):
        nonlocal second_connection_db_work_succeeded
        calls.append(connection.id)
        if connection.id == first.id:
            # A real DB-level failure during a flush/commit — not just a
            # bare exception — is what actually poisons the Session (puts
            # it in SQLAlchemy's "pending rollback" state) until
            # `db.rollback()` is called. A plain failed SELECT (e.g.
            # against a missing table) does NOT do this on SQLite, so the
            # test must trigger a real IntegrityError via a failed flush.
            db.add(User(google_sub=user.google_sub, email="duplicate@example.com"))
            db.commit()
        else:
            # If main() didn't roll back after the first connection's
            # failure, this ordinary query on the same session would
            # raise `PendingRollbackError` instead of succeeding.
            db.execute(text("select 1"))
            second_connection_db_work_succeeded = True

    monkeypatch.setattr(sync_connections_module, "sync_connection", fake_sync_connection)

    sync_connections_module.main()

    assert calls == [first.id, second.id]
    assert second_connection_db_work_succeeded
