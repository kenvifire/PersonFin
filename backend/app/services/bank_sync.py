"""SimpleFIN-based bank account aggregation.

Mirrors `services.fx` and `services.insights`'s shape: one exception type
for every failure mode (`BankSyncError`), a `BankSyncProvider` protocol, a
real HTTP-based implementation (`SimpleFINProvider`) wrapping the SimpleFIN
wire protocol (https://www.simplefin.org/protocol.html, v2.0.0-draft), and a
`get_bank_sync_provider()` FastAPI dependency that yields the provider and
closes its `httpx.Client` in `finally`.

SimpleFIN's claim flow: a user pastes a base64-encoded "setup token" that
decodes to a one-time claim URL. POSTing to that URL (no body) returns the
long-lived access URL — `https://<username>:<password>@<host>/<path>` —
which embeds Basic Auth credentials for every subsequent call to that
bridge's `/accounts` endpoint.
"""

import base64
from collections.abc import Generator
from dataclasses import dataclass
from datetime import date
from typing import Protocol
from urllib.parse import urlsplit

import httpx


class BankSyncError(Exception):
    """The single exception type for every bank-sync failure (auth, rate
    limiting, bad status, transport error, malformed response).

    `category` is a short fixed label (e.g. "auth", "payment_required",
    "http_status", "transport", "invalid_response") that is safe to log:
    unlike the message, it never carries response content or credentials.
    """

    def __init__(self, message: str = "", category: str = "unknown"):
        super().__init__(message)
        self.category = category


@dataclass
class ExternalBalance:
    external_account_id: str
    name: str
    currency: str
    balance: float
    balance_date: date


class BankSyncProvider(Protocol):
    def claim(self, setup_token: str) -> str:
        """Exchanges a one-time setup token for a long-lived access
        credential (SimpleFIN's access URL, with Basic Auth embedded)."""
        ...

    def fetch_balances(self, credential: str) -> tuple[list[ExternalBalance], list[str]]:
        """Fetches current balances for every account visible to the
        given access credential, plus any provider-reported, per-item
        errors (SimpleFIN's `errlist` — e.g. one linked institution
        needing re-auth while the rest of the bridge is fine) that apply
        to this fetch as a whole rather than to one specific balance."""
        ...


class SimpleFINProvider:
    """Talks to a SimpleFIN bridge over HTTP."""

    def __init__(self, client: httpx.Client):
        self._client = client

    def claim(self, setup_token: str) -> str:
        try:
            claim_url = base64.b64decode(setup_token).decode()
        except Exception as exc:
            raise BankSyncError(
                f"Setup token could not be decoded: {type(exc).__name__}",
                category="invalid_response",
            ) from exc

        try:
            response = self._client.post(claim_url)
        except httpx.HTTPError as exc:
            raise BankSyncError(f"Claim request failed: {exc}", category="transport") from exc

        if response.status_code == 403:
            raise BankSyncError(
                "Setup token was already used or is compromised", category="auth"
            )
        if response.status_code != 200:
            raise BankSyncError(
                f"Claim request returned status {response.status_code}", category="http_status"
            )
        return response.text.strip()

    def fetch_balances(self, credential: str) -> tuple[list[ExternalBalance], list[str]]:
        parts = urlsplit(credential)
        host = parts.hostname or ""
        if parts.port:
            host = f"{host}:{parts.port}"
        base_url = f"{parts.scheme}://{host}{parts.path}"

        try:
            response = self._client.get(
                f"{base_url}/accounts",
                params={"balances-only": "1", "version": "2"},
                auth=(parts.username, parts.password),
            )
        except httpx.HTTPError as exc:
            raise BankSyncError(f"Accounts request failed: {exc}", category="transport") from exc

        if response.status_code == 403:
            raise BankSyncError("Access credential was rejected", category="auth")
        if response.status_code == 402:
            raise BankSyncError("Payment required for this SimpleFIN account", category="payment_required")
        if response.status_code != 200:
            raise BankSyncError(
                f"Accounts request returned status {response.status_code}", category="http_status"
            )

        try:
            body = response.json()
        except ValueError as exc:
            raise BankSyncError(f"Accounts response was not JSON: {exc}", category="invalid_response") from exc

        if not isinstance(body, dict) or "accounts" not in body:
            raise BankSyncError("Accounts response was missing 'accounts'", category="invalid_response")

        try:
            balances = [
                ExternalBalance(
                    external_account_id=account["id"],
                    name=account["name"],
                    currency=account["currency"],
                    balance=float(account["balance"]),
                    balance_date=date.fromtimestamp(account["balance-date"]),
                )
                for account in body["accounts"]
            ]
        except (KeyError, TypeError, ValueError) as exc:
            raise BankSyncError(
                f"Accounts response had a malformed account entry: {exc}", category="invalid_response"
            ) from exc

        # `errlist` carries provider-reported problems that aren't tied to
        # one specific balance in `accounts` above (e.g. one linked
        # institution needing re-auth while the rest of the bridge is
        # fine) — never silently dropped, so the caller can surface it
        # even when every account in `accounts` parsed fine.
        errors = [
            f"{entry['code']}: {entry['msg']}" for entry in body.get("errlist") or [] if entry
        ]

        return balances, errors


def get_bank_sync_provider() -> Generator[BankSyncProvider, None, None]:
    """FastAPI dependency used by routers that need a `BankSyncProvider`.

    Opens one `httpx.Client` per request and closes it once the request
    is done, so connections are never leaked.
    """
    client = httpx.Client()
    try:
        yield SimpleFINProvider(client)
    finally:
        client.close()
