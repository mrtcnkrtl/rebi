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


def test_merchant_application_requires_and_shows_legal_address(client):  # noqa: F811
    from tests.test_marketplace import _onboard_3p_local_merchant

    merchant, _branch = _onboard_3p_local_merchant(client)
    repo = get_marketplace_repo()
    assert repo.get_merchant(merchant["id"])["legal_address"].startswith("Caferağa")
    # Ön bilgilendirmede şube değil yasal adres gösterilir.
    from marketplace.repository import get_marketplace_repo as _r
    from marketplace.service import MarketplaceService

    identity = MarketplaceService(_r())._seller_identity(repo.get_merchant(merchant["id"]))
    assert identity["address"] == "Caferağa Mah. Moda Cad. No: 12 Kadıköy / İstanbul"

    body = {"slug": "adres-yok", "display_name": "Adres Yok", "legal_name": "Adres Yok Ltd.", "tax_no": "1234567890",
            "tax_office": "Kadıköy", "iban": "TR330006100519786457841326", "contact_email": "a@b.test"}
    assert client.post("/merchant/apply", json=body, headers=_auth_header("new-seller")).status_code == 422


def _open_dispute(client, sub_id, reason="unopened_withdrawal", **extra):  # noqa: F811
    from tests.test_marketplace_iyzico import BUYER as buyer

    body = {"user_id": buyer, "reason": reason, "hygiene_seal_intact": True, **extra}
    if reason != "unopened_withdrawal":
        body.setdefault("description", "Kutu ezik geldi, şişe çatlak.")
    res = client.post(f"/marketplace/sub-orders/{sub_id}/disputes", json=body, headers=_auth_header(buyer))
    assert res.status_code == 200, res.text
    return res.json()["id"]


def _seller_sub(client, sub_id):  # noqa: F811
    return next(s for s in _merchant_subs(client).json()["sub_orders"] if s["id"] == sub_id)


def test_seller_accepts_withdrawal_then_refunds_on_return(client):  # noqa: F811
    _paid, sub = _delivered_sub(client, "idem-panel-sw")
    did = _open_dispute(client, sub["id"])
    base = f"/merchant/{REBI_1P_MERCHANT_ID}/disputes/{did}"
    h = _auth_header(OPS)

    seen = _seller_sub(client, sub["id"])
    assert seen["status"] == "dispute_opened" and seen["disputes"][0]["status"] == "merchant_review"

    # Ürün gelmeden "geri ulaştı" denemez.
    assert client.post(f"{base}/return-received", headers=h).status_code == 409
    acc = client.post(f"{base}/respond", json={"accept": True, "note": "Anlaşmalı kargo kodu: 123"}, headers=h)
    assert acc.status_code == 200 and acc.json()["dispute"]["status"] == "return_shipping"
    assert client.post(f"{base}/respond", json={"accept": True, "note": "tekrar"}, headers=h).status_code == 409

    done = client.post(f"{base}/return-received", headers=h)
    assert done.status_code == 200, done.text
    assert done.json()["dispute"]["status"] == "approved_refund" and done.json()["dispute"]["refunded_minor"] > 0
    assert _seller_sub(client, sub["id"])["status"] == "returned_refunded"
    # Sonuçlanmış talep yönetimden yeniden çözülemez.
    admin = _auth_header(ADMIN, role="marketplace_admin")
    again = client.post(f"/admin/marketplace/disputes/{did}/resolve", json={"approve_refund": False, "resolution_note": "geç"}, headers=admin)
    assert again.status_code == 409


def test_seller_accepting_defect_refunds_immediately(client):  # noqa: F811
    _paid, sub = _delivered_sub(client, "idem-panel-sd")
    did = _open_dispute(client, sub["id"], reason="damaged_in_transit")
    res = client.post(f"/merchant/{REBI_1P_MERCHANT_ID}/disputes/{did}/respond", json={"accept": True, "note": "Özür dileriz."},
                      headers=_auth_header(OPS))
    assert res.status_code == 200 and res.json()["dispute"]["status"] == "approved_refund"


def test_seller_objection_goes_to_rebi_not_rejection(client):  # noqa: F811
    _paid, sub = _delivered_sub(client, "idem-panel-so")
    did = _open_dispute(client, sub["id"], reason="wrong_item")
    h = _auth_header(OPS)
    res = client.post(f"/merchant/{REBI_1P_MERCHANT_ID}/disputes/{did}/respond", json={"accept": False, "note": "Doğru ürün gönderildi, fotoğraf var."}, headers=h)
    assert res.status_code == 200 and res.json()["dispute"]["status"] == "admin_arbitration"
    assert client.post(f"/merchant/{REBI_1P_MERCHANT_ID}/disputes/{did}/respond", json={"accept": True, "note": "vazgeçtim"}, headers=h).status_code == 409

    admin = _auth_header(ADMIN, role="marketplace_admin")
    ov = client.get("/admin/marketplace/overview", headers=admin).json()
    d = next(x for x in ov["open_disputes"] if x["id"] == did)
    assert d["merchant_note"].startswith("Doğru ürün")

    # Başka satıcı ya da yetkisiz kullanıcı dokunamaz.
    get_marketplace_repo().add_merchant_member("other-merchant-id", OPS)
    assert client.post(f"/merchant/other-merchant-id/disputes/{did}/respond", json={"accept": True, "note": "xxx"}, headers=h).status_code == 404
    assert client.post(f"/merchant/{REBI_1P_MERCHANT_ID}/disputes/{did}/respond", json={"accept": True, "note": "xxx"},
                       headers=_auth_header("intruder")).status_code == 403


def test_buyer_can_report_defect_after_confirming_delivery_once(client):  # noqa: F811
    from tests.test_marketplace_iyzico import BUYER as buyer

    _paid, sub = _delivered_sub(client, "idem-panel-after")
    h = _auth_header(buyer)
    ok = client.post(f"/marketplace/sub-orders/{sub['id']}/confirm-delivery", params={"user_id": buyer}, headers=h)
    assert ok.status_code == 200, ok.text
    assert _seller_sub(client, sub["id"])["status"] == "completed"

    did = _open_dispute(client, sub["id"], reason="expired_product")
    d = get_marketplace_repo().get_dispute(did)
    assert d["after_completion"] is True
    # Tamamlanmış pakette kalemler aktarılmış kalır (iade satıcı bakiyesinden düşer).
    assert all(it["escrow_status"] == "approved" for it in get_marketplace_repo().list_sub_order_items(sub["id"]))

    admin = _auth_header(ADMIN, role="marketplace_admin")
    res = client.post(f"/admin/marketplace/disputes/{did}/resolve", json={"approve_refund": False, "resolution_note": "SKT uygun."}, headers=admin)
    assert res.status_code == 200
    assert _seller_sub(client, sub["id"])["status"] == "completed"
    again = client.post(f"/marketplace/sub-orders/{sub['id']}/disputes",
                        json={"user_id": buyer, "reason": "wrong_item", "description": "Yine yanlış ürün geldi bence."}, headers=h)
    assert again.status_code == 409 and again.json()["detail"]["code"] == "dispute_already_decided"



def test_refund_after_completion_reverses_released_balance(client, monkeypatch):  # noqa: F811
    from tests.test_marketplace_iyzico import BUYER as buyer
    import marketplace.service as svc

    seen = {}
    real = svc.build_refund_journal

    def spy(**kw):
        seen["released"] = kw["already_released_from_escrow"]
        return real(**kw)

    monkeypatch.setattr(svc, "build_refund_journal", spy)
    _paid, sub = _delivered_sub(client, "idem-panel-rel")
    client.post(f"/marketplace/sub-orders/{sub['id']}/confirm-delivery", params={"user_id": buyer}, headers=_auth_header(buyer))
    did = _open_dispute(client, sub["id"], reason="damaged_in_transit")
    res = client.post(f"/merchant/{REBI_1P_MERCHANT_ID}/disputes/{did}/respond", json={"accept": True, "note": "Özür dileriz."},
                      headers=_auth_header(OPS))
    assert res.status_code == 200 and res.json()["dispute"]["status"] == "approved_refund"
    assert seen["released"] is True, "aktarılmış para satıcının serbest bakiyesinden geri alınmalı"


def test_escrow_auto_releases_after_window_without_buyer_confirmation(client):  # noqa: F811
    from datetime import datetime, timedelta, timezone

    from marketplace.service import MarketplaceService

    repo = get_marketplace_repo()
    _paid, due = _delivered_sub(client, "idem-panel-due")
    _paid2, fresh = _delivered_sub(client, "idem-panel-fresh")
    _paid3, disputed = _delivered_sub(client, "idem-panel-disp")
    _open_dispute(client, disputed["id"], reason="wrong_item")

    past = (datetime.now(timezone.utc) - timedelta(hours=1)).isoformat()
    for sid in (due["id"], disputed["id"]):
        s = repo.get_sub_order(sid)
        s["escrow_release_at"] = past
        repo.save_sub_order(s)

    # Yetkisiz kullanıcı tetikleyemez; yönetici elle tetikler.
    assert client.post("/admin/marketplace/escrow/release-due", headers=_auth_header("intruder")).status_code == 403
    res = client.post("/admin/marketplace/escrow/release-due", headers=_auth_header(ADMIN, role="marketplace_admin"))
    assert res.status_code == 200, res.text
    assert due["id"] in res.json()["completed"]
    assert fresh["id"] not in res.json()["completed"], "süresi dolmayan paket beklemeli"
    assert disputed["id"] not in res.json()["completed"], "açık talepli paketin parası aktarılmaz"
    assert repo.get_sub_order(due["id"])["status"] == "completed"
    assert repo.get_sub_order(fresh["id"])["status"] == "delivered"
    assert repo.get_sub_order(disputed["id"])["status"] == "dispute_opened"
    assert all(it["escrow_status"] == "approved" for it in repo.list_sub_order_items(due["id"]))

    # Tekrar çalıştırmak bir şey değiştirmez.
    again = MarketplaceService(repo).release_due_escrow()
    assert due["id"] not in again["completed"] and again["failed"] == []


def test_escrow_loop_is_off_when_disabled(monkeypatch):
    from marketplace import escrow_loop

    monkeypatch.setenv("MARKETPLACE_ESCROW_LOOP", "0")
    assert escrow_loop.start_escrow_loop() is False
    monkeypatch.setenv("MARKETPLACE_ESCROW_INTERVAL_SECONDS", "5")
    assert escrow_loop._interval_seconds() == 60


def test_return_photos_upload_and_reach_seller_only_as_signed_links(client):  # noqa: F811
    from tests.test_marketplace_iyzico import BUYER as buyer

    _paid, sub = _delivered_sub(client, "idem-panel-photo")
    h = _auth_header(buyer)
    url = f"/marketplace/sub-orders/{sub['id']}/return-photos"
    jpeg = b"\xff\xd8\xff\xe0" + b"0" * 64

    up = client.post(url, params={"user_id": buyer}, files={"file": ("kutu.jpg", jpeg, "image/jpeg")}, headers=h)
    assert up.status_code == 200, up.text
    path = up.json()["path"]
    assert path.startswith(f"{buyer}/{sub['id']}/")

    fake = client.post(url, params={"user_id": buyer}, files={"file": ("x.jpg", b"<html>", "image/jpeg")}, headers=h)
    assert fake.status_code == 400
    other = client.post(url, params={"user_id": "someone"}, files={"file": ("x.jpg", jpeg, "image/jpeg")},
                        headers=_auth_header("someone"))
    assert other.status_code == 404

    disputes = f"/marketplace/sub-orders/{sub['id']}/disputes"
    base = {"user_id": buyer, "reason": "damaged_in_transit", "description": "Kutu ezik geldi, şişe çatlak."}
    for bad in (["https://evil.test/a.jpg"], [f"someone/{sub['id']}/{'a' * 32}.jpg"]):
        res = client.post(disputes, json={**base, "evidence_photos": bad}, headers=h)
        assert res.status_code == 422, bad
    ok = client.post(disputes, json={**base, "evidence_photos": [path]}, headers=h)
    assert ok.status_code == 200, ok.text

    seen = _seller_sub(client, sub["id"])["disputes"][0]
    assert seen["photos"] == [f"memory://return-photos/{path}"]
    admin = _auth_header(ADMIN, role="marketplace_admin")
    ov = client.get("/admin/marketplace/overview", headers=admin).json()
    assert next(d for d in ov["open_disputes"] if d["id"] == ok.json()["id"])["photos"]
    mine = client.get("/marketplace/orders", params={"user_id": buyer}, headers=h).json()["orders"]
    d = next(d for o in mine for s in o["sub_orders"] for d in s.get("disputes", []) if s["id"] == sub["id"])
    assert d["photo_count"] == 1 and "evidence_photos" not in d


def test_account_deletion_removes_return_photos():
    from marketplace.return_photos import remove_user_photos

    class Bucket:
        def __init__(self):
            self.files = {"u1/s1/a.jpg", "u1/s2/b.jpg", "u2/s3/c.jpg"}
            self.removed = []

        def list(self, prefix, _opts):
            parts = prefix.split("/")
            if len(parts) == 1:
                return [{"name": n} for n in sorted({f.split("/")[1] for f in self.files if f.startswith(prefix + "/")})]
            return [{"name": f.split("/")[2]} for f in self.files if f.startswith(prefix + "/")]

        def remove(self, paths):
            self.removed += paths
            self.files -= set(paths)

    class Storage:
        def __init__(self):
            self.b = Bucket()

        def from_(self, _name):
            return self.b

    class Client:
        storage = Storage()

    c = Client()
    assert remove_user_photos(c, "u1", lambda e: False) == 2
    assert c.storage.b.files == {"u2/s3/c.jpg"}
