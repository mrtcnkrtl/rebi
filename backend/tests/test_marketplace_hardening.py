"""Pazaryeri canlıya çıkmadan önceki güvenlik sertleştirmeleri (docs/PAZARYERI-INCELEME.md E1, E2, Y1, Y2)."""

import hashlib
import hmac
import re
from pathlib import Path

import pytest

from marketplace.config import is_allowed_return_url, marketplace_enabled
from marketplace.payments import MockMarketplacePaymentProvider, PaymentProviderUnavailable, get_payment_provider

MIGRATION = Path(__file__).resolve().parents[2] / "supabase" / "migrations" / "20261210100000_marketplace_core.sql"


@pytest.fixture
def production_env(monkeypatch):
    monkeypatch.delenv("API_ALLOW_INSECURE_AUTH", raising=False)
    monkeypatch.delenv("MARKETPLACE_ALLOW_MOCK_PAYMENTS", raising=False)
    monkeypatch.delenv("MARKETPLACE_PAYMENT_PROVIDER", raising=False)


def test_marketplace_is_off_unless_enabled(monkeypatch):
    monkeypatch.delenv("MARKETPLACE_ENABLED", raising=False)
    assert marketplace_enabled() is False
    monkeypatch.setenv("MARKETPLACE_ENABLED", "1")
    assert marketplace_enabled() is True


def test_no_provider_configured_fails_closed_in_production(production_env):
    with pytest.raises(PaymentProviderUnavailable):
        get_payment_provider()


def test_mock_provider_refused_in_production(production_env, monkeypatch):
    monkeypatch.setenv("MARKETPLACE_PAYMENT_PROVIDER", "mock")
    with pytest.raises(PaymentProviderUnavailable):
        get_payment_provider()
    with pytest.raises(PaymentProviderUnavailable):
        get_payment_provider("mock")


def test_mock_provider_needs_explicit_opt_in(production_env, monkeypatch):
    monkeypatch.setenv("MARKETPLACE_ALLOW_MOCK_PAYMENTS", "1")
    assert get_payment_provider().name == "mock"


def test_unknown_provider_fails_closed(production_env):
    with pytest.raises(PaymentProviderUnavailable):
        get_payment_provider("nope")


def test_mock_webhook_secret_is_not_the_old_public_default(monkeypatch):
    monkeypatch.delenv("MARKETPLACE_MOCK_WEBHOOK_SECRET", raising=False)
    body = b'{"event_id":"e1","provider_payment_id":"p1","status":"paid"}'
    forged = hmac.new(b"rebi-mock-webhook-secret", body, hashlib.sha256).hexdigest()
    provider = MockMarketplacePaymentProvider()
    assert provider.verify_webhook(body, forged) is False
    assert provider.verify_webhook(body, provider.sign_webhook(body)) is True


def test_payment_webhook_returns_503_without_provider(client, production_env):
    res = client.post(
        "/webhooks/marketplace/payment",
        content=b"{}",
        headers={"X-Marketplace-Signature": "x"},
    )
    assert res.status_code == 503


@pytest.mark.parametrize(
    "url,ok",
    [
        ("https://rebiovil.com/siparis", True),
        ("https://www.rebiovil.com/siparis?x=1", True),
        ("http://rebiovil.com/siparis", False),
        ("https://evil.com/rebiovil.com", False),
        ("https://rebiovil.com.evil.com/", False),
        ("https://rebiovil.com@evil.com/", False),
        ("https://rebiovil.com:8443/", False),
        ("https://rebiovil.com/ a", False),
        ("javascript:alert(1)", False),
        (None, False),
    ],
)
def test_return_url_allowlist(url, ok):
    assert is_allowed_return_url(url) is ok


def test_stock_functions_are_not_callable_by_clients():
    sql = MIGRATION.read_text(encoding="utf-8")
    definers = re.findall(
        r"create or replace function public\.(\w+)\([^)]*\)[^$]*?security definer", sql, flags=re.S | re.I
    )
    assert set(definers) == {
        "marketplace_reserve_stock",
        "marketplace_consume_reservation",
        "marketplace_release_reservation",
        "marketplace_restore_stock",
    }
    for fn in definers:
        assert re.search(
            rf"revoke execute on function public\.{fn}\([^)]*\)\s+from public, anon, authenticated", sql
        ), fn
        assert re.search(rf"grant execute on function public\.{fn}\([^)]*\) to service_role", sql), fn


def test_every_function_pins_search_path():
    sql = MIGRATION.read_text(encoding="utf-8")
    blocks = re.findall(r"create or replace function public\.(\w+)\(.*?as \$\$", sql, flags=re.S | re.I)
    assert blocks
    for m in re.finditer(r"create or replace function public\.(\w+)\((.*?)as \$\$", sql, flags=re.S | re.I):
        assert "set search_path" in m.group(2), m.group(1)
