"""Satıcı ve yönetim paneli uçları: yetki, görünürlük (adres yalnız ödenmiş pakette), elle kargo, hızlı fiyat/stok."""

from __future__ import annotations

import pytest

from marketplace.payments.base import CheckoutRetrieveResult
from marketplace.payments.mock import MockMarketplacePaymentProvider
from marketplace.repository import get_marketplace_repo
from marketplace.seed_marketplace import REBI_1P_MERCHANT_ID
from tests.test_marketplace import _auth_header, client  # noqa: F401
from tests.test_marketplace_iyzico import BUYER, _callback, _checkout

OPS = "rebi-1p-ops"
ADMIN = "11111111-2222-4333-8444-555555555555"


def _paid_order(client, key):  # noqa: F811
    order = _checkout(client, key=key)["order"]
    assert _callback(client, order["provider_payment_id"]).status_code == 303
    return order


def _merchant_subs(client, user=OPS):  # noqa: F811
    return client.get(f"/merchant/{REBI_1P_MERCHANT_ID}/sub-orders", headers=_auth_header(user))


def test_merchant_me_lists_memberships_and_admin_flag(client):  # noqa: F811
    me = client.get("/merchant/me", headers=_auth_header(OPS)).json()
    assert [m["id"] for m in me["merchants"]] == [REBI_1P_MERCHANT_ID]
    assert me["merchants"][0]["is_first_party"] is True and me["is_admin"] is False

    stranger = client.get("/merchant/me", headers=_auth_header("someone")).json()
    assert stranger == {"merchants": [], "is_admin": False}
    assert client.get("/merchant/me", headers=_auth_header(ADMIN, role="marketplace_admin")).json()["is_admin"] is True
    assert client.get("/merchant/me").status_code == 401


def test_merchant_sees_only_paid_packages_with_ship_to_address(client):  # noqa: F811
    unpaid = _checkout(client, key="idem-panel-unpaid")["order"]
    paid = _paid_order(client, "idem-panel-paid")
    subs = _merchant_subs(client).json()["sub_orders"]
    order_ids = {s["order_id"] for s in subs}
    assert paid["id"] in order_ids and unpaid["id"] not in order_ids
    sub = next(s for s in subs if s["order_id"] == paid["id"])
    assert sub["ship_to"]["recipient_name"] == "Ayşe Yılmaz"
    assert sub["ship_to"]["address_line"].startswith("Bahariye")
    assert "tax_info" not in sub["ship_to"] and "lat" not in sub["ship_to"]

    assert _merchant_subs(client, user="intruder").status_code == 403


def test_manual_cargo_flow_reaches_buyer(client, monkeypatch):  # noqa: F811
    monkeypatch.setenv("MARKETPLACE_CARGO_PROVIDER", "none")
    paid = _paid_order(client, "idem-panel-ship")
    sub = next(s for s in _merchant_subs(client).json()["sub_orders"] if s["order_id"] == paid["id"])
    base = f"/merchant/{REBI_1P_MERCHANT_ID}/sub-orders/{sub['id']}"
    h = _auth_header(OPS)

    assert client.post(f"{base}/decision", json={"accept": True}, headers=h).status_code == 200
    # Entegrasyon yok ve takip numarası verilmedi: uydurma numara üretilmez.
    no_tracking = client.post(f"{base}/dispatch", json={"carrier_code": "yurtici"}, headers=h)
    assert no_tracking.status_code == 409 and no_tracking.json()["detail"]["code"] == "tracking_number_required"
    bad_carrier = client.post(f"{base}/dispatch", json={"carrier_code": "uydurma", "tracking_number": "ABC123456"}, headers=h)
    assert bad_carrier.status_code == 422

    sent = client.post(f"{base}/dispatch", json={"carrier_code": "yurtici", "tracking_number": "yk-1234567"}, headers=h)
    assert sent.status_code == 200, sent.text
    assert sent.json()["sub_order"]["status"] == "in_transit"

    detail = client.get(f"/marketplace/orders/{paid['id']}", params={"user_id": BUYER}, headers=_auth_header(BUYER)).json()
    cargo = next(s for s in detail["order"]["sub_orders"] if s["id"] == sub["id"])["cargo"]
    assert cargo["carrier_code"] == "yurtici" and cargo["tracking_number"] == "YK-1234567"

    done = client.post(f"{base}/shipment-status", json={"status": "delivered"}, headers=h)
    assert done.status_code == 200 and done.json()["sub_order"]["status"] == "delivered"
    assert client.post(f"{base}/shipment-status", json={"status": "delivered"}, headers=_auth_header("intruder")).status_code == 403


def test_integrated_cargo_status_cannot_be_set_by_hand(client):  # noqa: F811
    paid = _paid_order(client, "idem-panel-mockcargo")
    sub = next(s for s in _merchant_subs(client).json()["sub_orders"] if s["order_id"] == paid["id"])
    base = f"/merchant/{REBI_1P_MERCHANT_ID}/sub-orders/{sub['id']}"
    h = _auth_header(OPS)
    client.post(f"{base}/decision", json={"accept": True}, headers=h)
    assert client.post(f"{base}/dispatch", json={"carrier_code": "aras"}, headers=h).status_code == 200
    res = client.post(f"{base}/shipment-status", json={"status": "delivered"}, headers=h)
    assert res.status_code == 409 and res.json()["detail"]["code"] == "shipment_not_manual"


def test_cargo_provider_fails_closed_in_production(monkeypatch):
    from marketplace.logistics.cargo import CargoProviderUnavailable, get_cargo_provider

    monkeypatch.delenv("MARKETPLACE_CARGO_PROVIDER", raising=False)
    monkeypatch.setenv("API_ALLOW_INSECURE_AUTH", "0")
    monkeypatch.delenv("MARKETPLACE_ALLOW_MOCK_PAYMENTS", raising=False)
    with pytest.raises(CargoProviderUnavailable):
        get_cargo_provider()
    monkeypatch.setenv("MARKETPLACE_CARGO_PROVIDER", "mock")
    with pytest.raises(CargoProviderUnavailable):
        get_cargo_provider()


def test_offer_quick_update_and_ownership(client):  # noqa: F811
    h = _auth_header(OPS)
    offers = client.get(f"/merchant/{REBI_1P_MERCHANT_ID}/offers", headers=h).json()["offers"]
    assert offers and {"product_name", "price_minor", "stock_qty", "status"} <= set(offers[0])
    oid = offers[0]["id"]
    res = client.patch(f"/merchant/{REBI_1P_MERCHANT_ID}/offers/{oid}", json={"price_minor": 61900, "stock_qty": 7}, headers=h)
    assert res.status_code == 200
    saved = get_marketplace_repo().get_offer(oid)
    assert saved["price_minor"] == 61900 and saved["stock_qty"] == 7
    assert client.patch(f"/merchant/{REBI_1P_MERCHANT_ID}/offers/{oid}", json={"status": "deleted"}, headers=h).status_code == 422
    assert client.patch(f"/merchant/{REBI_1P_MERCHANT_ID}/offers/{oid}", json={"price_minor": 1}, headers=_auth_header("intruder")).status_code == 403

    get_marketplace_repo().add_merchant_member("other-merchant-id", OPS)
    other = client.patch(f"/merchant/other-merchant-id/offers/{oid}", json={"price_minor": 1}, headers=h)
    assert other.status_code == 404, "başka satıcının teklifi değiştirilemez"


def test_admin_overview_shows_attention_orders_and_review_clears_them(client, monkeypatch):  # noqa: F811
    order = _checkout(client, key="idem-panel-mismatch")["order"]
    original = MockMarketplacePaymentProvider.retrieve_checkout

    def short_paid(self, *, token, conversation_id):
        r = original(self, token=token, conversation_id=conversation_id)
        return CheckoutRetrieveResult("paid", r.paid_minor - 100, r.currency, r.basket_id, token, r.item_transaction_ids)

    monkeypatch.setattr(MockMarketplacePaymentProvider, "retrieve_checkout", short_paid)
    _callback(client, order["provider_payment_id"])

    assert client.get("/admin/marketplace/overview", headers=_auth_header(OPS)).status_code == 403
    admin = _auth_header(ADMIN, role="marketplace_admin")
    ov = client.get("/admin/marketplace/overview", headers=admin).json()
    hit = next(o for o in ov["attention_orders"] if o["id"] == order["id"])
    assert hit["payment_mismatch"] == ["amount"]
    assert {"pending_merchants", "open_disputes", "recent_orders"} <= set(ov)

    assert client.post(f"/admin/marketplace/orders/{order['id']}/review", json={"note": "iyzico panelinden iade edildi"}, headers=admin).status_code == 200
    ov2 = client.get("/admin/marketplace/overview", headers=admin).json()
    assert order["id"] not in {o["id"] for o in ov2["attention_orders"]}


def test_admin_adds_merchant_member(client):  # noqa: F811
    admin = _auth_header(ADMIN, role="marketplace_admin")
    new_user = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
    res = client.post(f"/admin/marketplace/merchants/{REBI_1P_MERCHANT_ID}/members", json={"user_id": new_user, "role": "operator"}, headers=admin)
    assert res.status_code == 200
    assert client.get("/merchant/me", headers=_auth_header(new_user)).json()["merchants"][0]["role"] == "operator"
    assert client.post(
        f"/admin/marketplace/merchants/{REBI_1P_MERCHANT_ID}/members", json={"user_id": new_user}, headers=_auth_header(OPS)
    ).status_code == 403


def test_quote_shows_seller_identity_and_order_keeps_pre_info(client):  # noqa: F811
    from tests.test_marketplace_iyzico import BUYER as buyer

    prods = client.get("/marketplace/products").json()["products"]
    offer_id = next(p for p in prods if p.get("buybox_winner"))["buybox_winner"]["offer_id"]
    quote = client.post(
        "/marketplace/quote", json={"items": [{"offer_id": offer_id, "quantity": 2, "fulfillment_type": "cargo"}]}
    ).json()
    seller = quote["sub_orders"][0]["seller"]
    assert seller["legal_name"] == "A3 Biyoteknoloji A.Ş." and "Gebze" in seller["address"]
    assert "tax_no" not in seller and "iban" not in seller

    paid = _paid_order(client, "idem-panel-preinfo")
    stored = get_marketplace_repo().get_order(paid["id"])["sales_contract_snapshot"]
    assert stored["version"] == "goods-v1"
    pre = stored["pre_info"]
    assert pre["grand_total_minor"] > 0 and pre["withdrawal_days"] == 14
    assert pre["packages"][0]["seller"]["legal_name"] == "A3 Biyoteknoloji A.Ş."
    assert pre["packages"][0]["items"][0]["name"]

    detail = client.get(f"/marketplace/orders/{paid['id']}", params={"user_id": buyer}, headers=_auth_header(buyer)).json()["order"]
    assert detail["sales_contract"]["pre_info"]["packages"][0]["seller"]["address"]
    assert "sales_contract_snapshot" not in detail and "buyer_ip_hash" not in str(detail)


def test_seller_address_does_not_repeat_district_and_city():
    from marketplace.service import _full_address

    assert _full_address({"address_text": "Hacıhalil Mah. No: 1 Gebze / Kocaeli", "district": "Gebze", "city": "Kocaeli"}) == (
        "Hacıhalil Mah. No: 1 Gebze / Kocaeli"
    )
    assert _full_address({"address_text": "Moda Cad. No: 3", "district": "Kadıköy", "city": "İstanbul"}) == "Moda Cad. No: 3 Kadıköy / İstanbul"


def _delivered_sub(client, key):  # noqa: F811
    """Ödenmiş, satıcının elle kargoladığı ve teslim edildi işaretlediği paket."""
    paid = _paid_order(client, key)
    sub = next(s for s in _merchant_subs(client).json()["sub_orders"] if s["order_id"] == paid["id"])
    base = f"/merchant/{REBI_1P_MERCHANT_ID}/sub-orders/{sub['id']}"
    h = _auth_header(OPS)
    client.post(f"{base}/decision", json={"accept": True}, headers=h)
    client.post(f"{base}/dispatch", json={"carrier_code": "aras", "tracking_number": "AR1234567"}, headers=h)
    assert client.post(f"{base}/shipment-status", json={"status": "delivered"}, headers=h).status_code == 200
    return paid, sub


def test_buyer_opens_withdrawal_and_sees_its_status(client):  # noqa: F811
    from tests.test_marketplace_iyzico import BUYER as buyer

    paid, sub = _delivered_sub(client, "idem-panel-return")
    url = f"/marketplace/sub-orders/{sub['id']}/disputes"
    h = _auth_header(buyer)

    opened_seal = client.post(url, json={"user_id": buyer, "reason": "unopened_withdrawal", "hygiene_seal_intact": False}, headers=h)
    assert opened_seal.status_code == 422 and opened_seal.json()["detail"]["code"] == "hygiene_seal_broken_15c"
    vague = client.post(url, json={"user_id": buyer, "reason": "damaged_in_transit", "description": "kötü"}, headers=h)
    assert vague.status_code == 422 and vague.json()["detail"]["code"] == "description_required"
    foreign_item = client.post(
        url, json={"user_id": buyer, "reason": "unopened_withdrawal", "hygiene_seal_intact": True, "sub_order_item_id": "x"}, headers=h
    )
    assert foreign_item.status_code == 422
    not_mine = client.post(url, json={"user_id": "someone", "reason": "unopened_withdrawal", "hygiene_seal_intact": True},
                           headers=_auth_header("someone"))
    assert not_mine.status_code == 403
    bad_link = client.post(url, json={"user_id": buyer, "reason": "unopened_withdrawal", "hygiene_seal_intact": True,
                                      "evidence_photos": ["javascript:alert(1)"]}, headers=h)
    assert bad_link.status_code == 422

    ok = client.post(url, json={"user_id": buyer, "reason": "unopened_withdrawal", "hygiene_seal_intact": True}, headers=h)
    assert ok.status_code == 200, ok.text
    again = client.post(url, json={"user_id": buyer, "reason": "unopened_withdrawal", "hygiene_seal_intact": True}, headers=h)
    assert again.status_code == 409 and again.json()["detail"]["code"] == "dispute_already_open"

    detail = client.get(f"/marketplace/orders/{paid['id']}", params={"user_id": buyer}, headers=h).json()["order"]
    mine = next(s for s in detail["sub_orders"] if s["id"] == sub["id"])
    assert mine["status"] == "dispute_opened"
    assert [d["status"] for d in mine["disputes"]] == ["merchant_review"]
    assert "policy_code" not in mine["disputes"][0] and "auto_frozen_offer" not in mine["disputes"][0]

    # Yönetim iadeyi onaylar: alıcı sonucu görür.
    admin = _auth_header(ADMIN, role="marketplace_admin")
    did = mine["disputes"][0]["id"]
    assert client.post(f"/admin/marketplace/disputes/{did}/resolve", json={"approve_refund": True, "resolution_note": "Ürün geri ulaştı."},
                       headers=admin).status_code == 200
    after = client.get(f"/marketplace/orders/{paid['id']}", params={"user_id": buyer}, headers=h).json()["order"]
    d = next(s for s in after["sub_orders"] if s["id"] == sub["id"])["disputes"][0]
    assert d["status"] == "approved_refund" and d["resolution_note"] == "Ürün geri ulaştı."


def test_dispute_only_after_delivery(client):  # noqa: F811
    from tests.test_marketplace_iyzico import BUYER as buyer

    paid = _paid_order(client, "idem-panel-early")
    sub = next(s for s in _merchant_subs(client).json()["sub_orders"] if s["order_id"] == paid["id"])
    res = client.post(f"/marketplace/sub-orders/{sub['id']}/disputes",
                      json={"user_id": buyer, "reason": "unopened_withdrawal", "hygiene_seal_intact": True}, headers=_auth_header(buyer))
    assert res.status_code == 409 and res.json()["detail"]["code"] == "not_delivered"


def test_courier_is_refused_in_production_without_live_provider(client, monkeypatch):  # noqa: F811
    monkeypatch.setenv("API_ALLOW_INSECURE_AUTH", "0")
    monkeypatch.delenv("MARKETPLACE_ALLOW_MOCK_PAYMENTS", raising=False)
    monkeypatch.setenv("MARKETPLACE_COURIER_PROVIDER", "mock")
    prods = client.get("/marketplace/products").json()["products"]
    offer_id = next(p for p in prods if p.get("buybox_winner"))["buybox_winner"]["offer_id"]
    res = client.post("/marketplace/quote", json={"items": [{"offer_id": offer_id, "quantity": 1, "fulfillment_type": "courier"}]})
    assert res.status_code == 409 and res.json()["detail"]["code"] == "courier_unavailable"
    cargo = client.post("/marketplace/quote", json={"items": [{"offer_id": offer_id, "quantity": 1, "fulfillment_type": "cargo"}]})
    assert cargo.status_code == 200
