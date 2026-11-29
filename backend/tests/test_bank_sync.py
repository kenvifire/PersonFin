import base64
from datetime import date

import httpx
import pytest

from app.services.bank_sync import BankSyncError, ExternalBalance, SimpleFINProvider


def _client_with(handler):
    return httpx.Client(transport=httpx.MockTransport(handler))


def test_claim_decodes_setup_token_and_posts_to_it():
    posted_urls = []

    def handler(request):
        posted_urls.append(str(request.url))
        return httpx.Response(200, text="https://user:pass@bridge.simplefin.org/simplefin")

    setup_token = base64.b64encode(b"https://bridge.simplefin.org/simplefin/claim/demo").decode()
    provider = SimpleFINProvider(_client_with(handler))

    access_url = provider.claim(setup_token)

    assert access_url == "https://user:pass@bridge.simplefin.org/simplefin"
    assert posted_urls == ["https://bridge.simplefin.org/simplefin/claim/demo"]


def test_claim_raises_on_403():
    provider = SimpleFINProvider(_client_with(lambda r: httpx.Response(403)))
    setup_token = base64.b64encode(b"https://bridge.simplefin.org/simplefin/claim/demo").decode()

    with pytest.raises(BankSyncError) as exc_info:
        provider.claim(setup_token)
    assert exc_info.value.category == "auth"


def test_fetch_balances_parses_accounts():
    def handler(request):
        assert request.url.params["balances-only"] == "1"
        return httpx.Response(200, json={
            "accounts": [
                {"id": "acc-1", "name": "Chequing", "currency": "CAD", "balance": "1234.56", "balance-date": 1700000000},
            ],
            "errlist": [],
        })

    provider = SimpleFINProvider(_client_with(handler))
    balances, errors = provider.fetch_balances("https://user:pass@bridge.simplefin.org/simplefin")

    assert balances == [
        ExternalBalance(external_account_id="acc-1", name="Chequing", currency="CAD", balance=1234.56, balance_date=date.fromtimestamp(1700000000)),
    ]
    assert errors == []


def test_fetch_balances_surfaces_errlist_entries_as_readable_strings():
    """SimpleFIN's `errlist` reports problems that aren't tied to one
    specific balance (e.g. one linked institution needing re-auth) —
    these must never be silently dropped, even when every account in
    `accounts` parses fine."""

    def handler(request):
        return httpx.Response(200, json={
            "accounts": [
                {"id": "acc-1", "name": "Chequing", "currency": "CAD", "balance": "100.00", "balance-date": 1700000000},
            ],
            "errlist": [
                {"code": "bad-creds", "msg": "Re-authentication required for Example Bank"},
            ],
        })

    provider = SimpleFINProvider(_client_with(handler))
    balances, errors = provider.fetch_balances("https://user:pass@bridge.simplefin.org/simplefin")

    assert len(balances) == 1
    assert errors == ["bad-creds: Re-authentication required for Example Bank"]


def test_fetch_balances_raises_auth_error_on_403():
    provider = SimpleFINProvider(_client_with(lambda r: httpx.Response(403)))

    with pytest.raises(BankSyncError) as exc_info:
        provider.fetch_balances("https://user:pass@bridge.simplefin.org/simplefin")
    assert exc_info.value.category == "auth"


def test_fetch_balances_raises_payment_required_on_402():
    provider = SimpleFINProvider(_client_with(lambda r: httpx.Response(402)))

    with pytest.raises(BankSyncError) as exc_info:
        provider.fetch_balances("https://user:pass@bridge.simplefin.org/simplefin")
    assert exc_info.value.category == "payment_required"


def test_fetch_balances_raises_transport_on_network_error():
    def handler(request):
        raise httpx.ConnectError("boom", request=request)
    provider = SimpleFINProvider(_client_with(handler))

    with pytest.raises(BankSyncError) as exc_info:
        provider.fetch_balances("https://user:pass@bridge.simplefin.org/simplefin")
    assert exc_info.value.category == "transport"


def test_claim_raises_http_status_on_other_non_200():
    provider = SimpleFINProvider(_client_with(lambda r: httpx.Response(500)))
    setup_token = base64.b64encode(b"https://bridge.simplefin.org/simplefin/claim/demo").decode()

    with pytest.raises(BankSyncError) as exc_info:
        provider.claim(setup_token)
    assert exc_info.value.category == "http_status"


def test_claim_raises_transport_on_network_error():
    def handler(request):
        raise httpx.ConnectError("boom", request=request)

    provider = SimpleFINProvider(_client_with(handler))
    setup_token = base64.b64encode(b"https://bridge.simplefin.org/simplefin/claim/demo").decode()

    with pytest.raises(BankSyncError) as exc_info:
        provider.claim(setup_token)
    assert exc_info.value.category == "transport"


def test_fetch_balances_raises_http_status_on_other_non_200():
    provider = SimpleFINProvider(_client_with(lambda r: httpx.Response(500)))

    with pytest.raises(BankSyncError) as exc_info:
        provider.fetch_balances("https://user:pass@bridge.simplefin.org/simplefin")
    assert exc_info.value.category == "http_status"


def test_fetch_balances_raises_invalid_response_on_non_json_body():
    provider = SimpleFINProvider(_client_with(lambda r: httpx.Response(200, text="not json")))

    with pytest.raises(BankSyncError) as exc_info:
        provider.fetch_balances("https://user:pass@bridge.simplefin.org/simplefin")
    assert exc_info.value.category == "invalid_response"


def test_fetch_balances_raises_invalid_response_on_missing_accounts_key():
    provider = SimpleFINProvider(_client_with(lambda r: httpx.Response(200, json={"errlist": []})))

    with pytest.raises(BankSyncError) as exc_info:
        provider.fetch_balances("https://user:pass@bridge.simplefin.org/simplefin")
    assert exc_info.value.category == "invalid_response"


def test_claim_raises_invalid_response_on_malformed_setup_token():
    provider = SimpleFINProvider(_client_with(lambda r: httpx.Response(200)))

    with pytest.raises(BankSyncError) as exc_info:
        provider.claim("not-valid-base64!!!")
    assert exc_info.value.category == "invalid_response"


def test_fetch_balances_sends_basic_auth_and_hits_accounts_endpoint():
    seen_requests = []

    def handler(request):
        seen_requests.append(request)
        return httpx.Response(200, json={"accounts": [], "errlist": []})

    provider = SimpleFINProvider(_client_with(handler))
    provider.fetch_balances("https://user:pass@bridge.simplefin.org/simplefin")

    (request,) = seen_requests
    assert str(request.url.copy_with(query=None)) == "https://bridge.simplefin.org/simplefin/accounts"
    assert request.url.params["balances-only"] == "1"
    assert request.url.params["version"] == "2"
    auth_header = request.headers["Authorization"]
    assert auth_header.startswith("Basic ")
    decoded = base64.b64decode(auth_header.removeprefix("Basic ")).decode()
    assert decoded == "user:pass"
