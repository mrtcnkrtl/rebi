"""E4: iyzico Checkout Form — imza, istek gövdesi, sonucun sunucudan sorulması ve dönüş akışı."""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
from urllib.parse import parse_qs, urlsplit

import pytest

from marketplace.payments import iyzico as iyz
from marketplace.payments.base import CheckoutRetrieveResult, SplitBasketItem
from marketplace.payments.mock import MockMarketplacePaymentProvider
from tests.test_marketplace import _auth_header, client  # noqa: F401  (fikstür yeniden kullanılır)

BUYER = "buyer-iyz-1"


# ── iyzico bağdaştırıcısı (HTTP taklidiyle) ──────────────────────────────────


class _FakeHttp:
    calls: list = []
    response: dict = {}

    def __init__(self, *a, **k):
        pass

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False

    def post(self, url, content, headers):
        _FakeHttp.calls.append((url, json.loads(content.decode("utf-8")), headers, content))

        class R:
            @staticmethod
            def json():
                return _FakeHttp.response

        return R()


@pytest.fixture
def iyzico(monkeypatch):
    monkeypatch.setenv("IYZICO_API_KEY", "sandbox-api-key")
    monkeypatch.setenv("IYZICO_SECRET_KEY", "sandbox-secret")
    monkeypatch.setenv("MARKETPLACE_PUBLIC_API_URL", "https://rebiovil.com/api")
    monkeypatch.setattr(iyz.httpx, "Client", _FakeHttp)
    _FakeHttp.calls = []
    _FakeHttp.response = {"status": "success", "token": "tok-1", "paymentPageUrl": "https://sandbox-cpp.iyzipay.com?t=1"}
    return iyz.IyzicoMarketplaceProvider()


def _items():
    return [
        SplitBasketItem("item-1", "C vitamini serum", "Skincare", 54990, None, 0),
        SplitBasketItem("item-2", "Nemlendirici", "Skincare", 39900, "sm-key-1", 33000),
        SplitBasketItem("delivery-x", "Teslimat ücreti", "Shipping", 4990, None, 0),
    ]


def _init(provider, **over):
    kw = dict(
        order_id="ord-1", order_no="RB-1", user_id="u1", buyer_name="Ayşe Yılmaz", buyer_email="ayse@example.com",
        buyer_phone="+905329998877", buyer_ip="1.2.3.4",
        shipping_address={"address_line": "Bahariye Cad. 40", "city": "İstanbul"},
        basket_items=_items(), grand_total_minor=99880, currency="TRY", return_url="https://rebiovil.com/siparis",
    )
    kw.update(over)
    return provider.init_checkout(**kw)


def test_iyzico_auth_header_is_valid_iyzwsv2(iyzico):
    _init(iyzico)
    url, body, headers, raw = _FakeHttp.calls[0]
    assert url == "https://sandbox-api.iyzipay.com/payment/iyzipos/checkoutform/initialize/auth/ecom"
    scheme, token = headers["Authorization"].split(" ", 1)
    assert scheme == "IYZWSv2"
    parts = dict(p.split(":", 1) for p in base64.b64decode(token).decode().split("&"))
    assert parts["apiKey"] == "sandbox-api-key" and parts["randomKey"] == headers["x-iyzi-rnd"]
    expected = hmac.new(
        b"sandbox-secret",
        (parts["randomKey"] + "/payment/iyzipos/checkoutform/initialize/auth/ecom" + raw.decode()).encode(),
        hashlib.sha256,
    ).hexdigest()
    assert parts["signature"] == expected


def test_iyzico_init_body_uses_backend_callback_and_balanced_basket(iyzico):
    session = _init(iyzico)
    body = _FakeHttp.calls[0][1]
    assert body["callbackUrl"] == "https://rebiovil.com/api/webhooks/marketplace/iyzico/callback"
    assert body["price"] == body["paidPrice"] == "998.80"
    assert body["basketId"] == "RB-1" and body["conversationId"] == "ord-1"
    assert body["buyer"]["email"] == "ayse@example.com"
    sub = next(i for i in body["basketItems"] if i["id"] == "item-2")
    assert sub["subMerchantKey"] == "sm-key-1" and sub["subMerchantPrice"] == "330.00"
    assert "subMerchantKey" not in next(i for i in body["basketItems"] if i["id"] == "delivery-x")
    assert session.provider_payment_id == "tok-1" and session.checkout_url.startswith("https://sandbox-cpp")


def test_iyzico_refuses_unbalanced_basket_missing_email_or_callback(iyzico, monkeypatch):
    with pytest.raises(RuntimeError):
        _init(iyzico, grand_total_minor=100000)
    with pytest.raises(RuntimeError):
        _init(iyzico, buyer_email="")
    monkeypatch.setenv("MARKETPLACE_PUBLIC_API_URL", "http://insecure.example")
    with pytest.raises(RuntimeError):
        _init(iyzico)
    assert _FakeHttp.calls == []


@pytest.mark.parametrize(
    "payment_status,fraud,expected",
    [("SUCCESS", 1, "paid"), ("SUCCESS", 0, "pending"), ("SUCCESS", -1, "failed"), ("FAILURE", None, "failed"),
     ("INIT_THREEDS", None, "pending")],
)
def test_iyzico_retrieve_maps_status(iyzico, payment_status, fraud, expected):
    _FakeHttp.response = {
        "status": "success", "paymentStatus": payment_status, "fraudStatus": fraud, "paidPrice": 998.8,
        "currency": "TRY", "basketId": "RB-1", "paymentId": "pay-9",
        "itemTransactions": [{"itemId": "item-2", "paymentTransactionId": "tx-2"}],
    }
    res = iyzico.retrieve_checkout(token="tok-1", conversation_id="ord-1")
    assert res.status == expected
    assert res.paid_minor == 99880 and res.basket_id == "RB-1"
    assert res.item_transaction_ids == {"item-2": "tx-2"}
    assert _FakeHttp.calls[0][0].endswith("/payment/iyzipos/checkoutform/auth/ecom/detail")
    assert _FakeHttp.calls[0][1]["token"] == "tok-1"


def test_iyzico_never_accepts_signed_push_as_payment_proof(iyzico):
    assert iyzico.verify_webhook(b"{}", "anything") is False


# ── Uçtan uca: ödeme sayfası → callback → sunucu sorgusu → yönlendirme ─────


def _checkout(client, *, key="idem-iyz-0001", user=BUYER, extra=None):  # noqa: F811
    prods = client.get("/marketplace/products").json()["products"]
    offer_id = next(p for p in prods if p.get("buybox_winner"))["buybox_winner"]["offer_id"]
    body = {
        "user_id": user,
        "items": [{"offer_id": offer_id, "quantity": 1, "fulfillment_type": "cargo"}],
        "shipping_address": {"recipient_name": "Ayşe Yılmaz", "phone": "+905329998877", "city": "İstanbul",
                             "district": "Kadıköy", "address_line": "Bahariye Cad. No: 40"},
        "return_url": "https://rebiovil.com/magaza/siparis",
        "pre_info_accepted": True,
        "distance_contract_accepted": True,
        "idempotency_key": key,
        **(extra or {}),
    }
    res = client.post("/marketplace/checkout", json=body, headers=_auth_header(user))
    assert res.status_code == 200, res.text
    data = res.json()
    # Ödeme anahtarı alıcıya gösterilmez; testte iyzico'nun geri POST edeceği değeri depodan alırız.
    assert "provider_payment_id" not in data["order"]
    from marketplace.repository import get_marketplace_repo

    token = get_marketplace_repo().get_order(data["order"]["id"])["provider_payment_id"]
    data["order"] = {**data["order"], "provider_payment_id": token}
    return data


def _callback(client, token):  # noqa: F811
    return client.post(
        "/webhooks/marketplace/iyzico/callback",
        content=f"token={token}".encode(),
        headers={"Content-Type": "application/x-www-form-urlencoded"},
        follow_redirects=False,
    )


def _redirect_query(res):
    assert res.status_code == 303
    loc = urlsplit(res.headers["location"])
    return f"{loc.scheme}://{loc.netloc}{loc.path}", {k: v[0] for k, v in parse_qs(loc.query).items()}


def test_callback_pays_order_after_server_side_lookup(client):  # noqa: F811
    data = _checkout(client)
    order = data["order"]
    assert order["payment_status"] == "pending" and order["checkout_url"]

    target, q = _redirect_query(_callback(client, order["provider_payment_id"]))
    assert target == "https://rebiovil.com/magaza/siparis"
    assert q == {"status": "paid", "order": order["id"]}

    detail = client.get(f"/marketplace/orders/{order['id']}", params={"user_id": BUYER}, headers=_auth_header(BUYER))
    assert detail.status_code == 200
    got = detail.json()["order"]
    assert got["payment_status"] == "paid"
    assert all(s["status"] == "paid" for s in got["sub_orders"])
    assert "buyer_email" not in got and "provider_payment_id" not in got
    leaked = {"commission_minor", "sub_merchant_payout_minor", "merchant_net_payout_minor", "batch_lot_no"}
    assert not leaked & set(json.dumps(got).replace('"', " ").split())

    # Tarayıcı geri dönüşü ve iyzico bildirimi tekrar gelirse çift işlem olmaz.
    _, q2 = _redirect_query(_callback(client, order["provider_payment_id"]))
    assert q2["status"] == "paid"
    note = client.post("/webhooks/marketplace/iyzico", json={"token": order["provider_payment_id"]})
    assert note.status_code == 200 and note.json()["payment_status"] == "paid"


def test_order_detail_is_private(client):  # noqa: F811
    order = _checkout(client, key="idem-iyz-0002")["order"]
    other = client.get(
        f"/marketplace/orders/{order['id']}", params={"user_id": "someone-else"}, headers=_auth_header("someone-else")
    )
    assert other.status_code == 404


def test_amount_mismatch_holds_order_for_review(client, monkeypatch):  # noqa: F811
    order = _checkout(client, key="idem-iyz-0003")["order"]
    original = MockMarketplacePaymentProvider.retrieve_checkout

    def short_paid(self, *, token, conversation_id):
        r = original(self, token=token, conversation_id=conversation_id)
        return CheckoutRetrieveResult("paid", r.paid_minor - 1, r.currency, r.basket_id, token, r.item_transaction_ids)

    monkeypatch.setattr(MockMarketplacePaymentProvider, "retrieve_checkout", short_paid)
    _, q = _redirect_query(_callback(client, order["provider_payment_id"]))
    assert q["status"] == "review"
    got = client.get(
        f"/marketplace/orders/{order['id']}", params={"user_id": BUYER}, headers=_auth_header(BUYER)
    ).json()["order"]
    assert got["payment_status"] == "pending" and got["needs_attention"] is True
    assert "payment_mismatch" not in got  # iç ayrıntı alıcıya gösterilmez
    from marketplace.repository import get_marketplace_repo

    assert get_marketplace_repo().get_order(order["id"])["payment_mismatch"] == ["amount"]


def test_failed_payment_releases_stock(client, monkeypatch):  # noqa: F811
    order = _checkout(client, key="idem-iyz-0004")["order"]
    monkeypatch.setenv("MARKETPLACE_MOCK_RETRIEVE_STATUS", "failed")
    _, q = _redirect_query(_callback(client, order["provider_payment_id"]))
    assert q["status"] == "failed"
    from marketplace.repository import get_marketplace_repo

    held = [r for r in get_marketplace_repo().reservations.values() if r["checkout_session_id"] == order["id"]]
    assert held and all(r["status"] == "released" for r in held)


def test_unknown_token_redirects_safely(client):  # noqa: F811
    target, q = _redirect_query(_callback(client, "nope"))
    assert target == "https://rebiovil.com/magaza" and q == {"status": "unknown"}


def test_buyer_cannot_claim_plus_for_free_delivery(client):  # noqa: F811
    prods = client.get("/marketplace/products").json()["products"]
    offer_id = next(p for p in prods if p.get("buybox_winner"))["buybox_winner"]["offer_id"]
    body = {"items": [{"offer_id": offer_id, "quantity": 1, "fulfillment_type": "cargo"}]}
    plain = client.post("/marketplace/quote", json=body).json()
    claimed = client.post("/marketplace/quote", json={**body, "is_rebi_plus": True}).json()
    assert claimed == plain
    assert plain["delivery_total_minor"] > 0
    flat = json.dumps(plain)
    assert "commission" not in flat and "payout" not in flat and "batch_lot_no" not in flat

    order = _checkout(client, key="idem-iyz-0005", extra={"is_rebi_plus": True})["order"]
    assert order["delivery_total_minor"] == plain["delivery_total_minor"]


@pytest.mark.parametrize(
    "url,ok",
    [
        ("com.rebiovil.rebi://shop-return", True),
        ("com.rebiovil.rebi://shop-return/", True),
        ("com.rebiovil.rebi://auth-callback", False),
        ("com.rebiovil.rebi://shop-return/evil", False),
        ("com.rebiovil.rebi://x@shop-return", False),
        ("com.other.app://shop-return", False),
    ],
)
def test_mobile_app_return_url(url, ok, monkeypatch):
    from marketplace.config import is_allowed_return_url

    monkeypatch.setenv("API_ALLOW_INSECURE_AUTH", "0")
    monkeypatch.delenv("MARKETPLACE_ALLOW_MOCK_PAYMENTS", raising=False)
    assert is_allowed_return_url(url) is ok


def test_callback_redirects_back_into_mobile_app(client):  # noqa: F811
    order = _checkout(client, key="idem-iyz-0007", extra={"return_url": "com.rebiovil.rebi://shop-return"})["order"]
    res = _callback(client, order["provider_payment_id"])
    assert res.status_code == 303
    assert res.headers["location"] == f"com.rebiovil.rebi://shop-return?status=paid&order={order['id']}"


def test_localhost_return_only_in_development(monkeypatch):
    from marketplace.config import is_allowed_return_url

    assert is_allowed_return_url("http://localhost:5173/magaza/siparis") is True
    monkeypatch.setenv("API_ALLOW_INSECURE_AUTH", "0")
    monkeypatch.delenv("MARKETPLACE_ALLOW_MOCK_PAYMENTS", raising=False)
    assert is_allowed_return_url("http://localhost:5173/magaza/siparis") is False
    assert is_allowed_return_url("https://localhost/magaza/siparis") is False
    assert is_allowed_return_url("https://rebiovil.com/magaza/siparis") is True


def test_dev_mock_pay_page_runs_real_return_flow(client, monkeypatch):  # noqa: F811
    monkeypatch.setenv("MARKETPLACE_PUBLIC_API_URL", "http://127.0.0.1:8000")
    order = _checkout(client, key="idem-iyz-0006")["order"]
    assert order["checkout_url"].startswith("http://127.0.0.1:8000/marketplace/dev/mock-pay?token=")
    res = client.get(order["checkout_url"].replace("http://127.0.0.1:8000", ""), follow_redirects=False)
    _, q = _redirect_query(res)
    assert q == {"status": "paid", "order": order["id"]}


def test_dev_mock_pay_page_is_closed_in_production(client, monkeypatch):  # noqa: F811
    monkeypatch.setenv("API_ALLOW_INSECURE_AUTH", "0")
    monkeypatch.delenv("MARKETPLACE_ALLOW_MOCK_PAYMENTS", raising=False)
    assert client.get("/marketplace/dev/mock-pay", params={"token": "mock_pay_x"}).status_code == 404
