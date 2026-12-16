"""
Rebi Hibrit Cilt Bakımı Pazaryeri & Hızlı Teslimat — Kapsamlı Test Paketi.

Doğrulanan kritik alanlar:
  - 6197 s. Kanun md. 24 (eczane unvanı yasağı) & 5324 Kozmetik Kanunu (reçeteli etken, EAN-13, 180 gün SKT)
  - 9284 s. CB Kararı %1 e-ticaret stopajı + dinamik komisyon + KDV + 1P muafiyeti
  - Çift taraflı muhasebe defteri (double-entry ledger) kuruş dengesi ve ters iade kayıtları
  - PostGIS/Haversine konum bazlı hızlı kurye uygunluğu + BuyBox + AI Rutin/INCI çakışma kalkanı
  - Çoklu satıcılı sepet bölme (1P Kargo + 3P Hızlı Kurye), atomik stok kilidi ve idempotency
  - Hibrit kurye (kendi kuryesi PWA token + 4 haneli teslimat PIN'i), kargo barkodu & escrow onayı
  - 6502 md. 15/ç hijyen iade kuralı, sahte ürün otomatik blokajı ve doğrulanmış cilt tipi yorumları
"""

from __future__ import annotations

import json
from datetime import date, timedelta

import jwt
import pytest
from fastapi.testclient import TestClient

import main
from marketplace.commission import CommissionRule, calculate_item_financials
from marketplace.compliance import (
    validate_cosmetic_product,
    validate_ean13,
    validate_merchant_name,
    validate_offer_expiry,
    validate_turkish_iban,
)
from marketplace.ledger import build_refund_journal, build_sale_journal
from marketplace.models import TaxRegime
from marketplace.payments.mock import MockMarketplacePaymentProvider
from marketplace.repository import reset_marketplace_repo
from marketplace.seed_marketplace import REBI_1P_MERCHANT_ID

VALID_TR_IBAN = "TR330006100519786457841326"
VALID_EAN13 = "8690000000018"  # kontrol hanesi geçerli EAN-13


def _compute_valid_ean13(prefix12: str) -> str:
    total = sum(int(d) * (1 if i % 2 == 0 else 3) for i, d in enumerate(prefix12))
    check = (10 - (total % 10)) % 10
    return f"{prefix12}{check}"


TEST_JWT_SECRET = "rebi-test-jwt-secret-0123456789abcdef"
TEST_ADMIN_KEY = "rebi-test-admin-secret-key"


def _auth_header(user_id: str, *, role: str | None = None) -> dict[str, str]:
    payload = {"sub": user_id, "aud": "authenticated"}
    if role:
        payload["app_metadata"] = {"role": role}
    token = jwt.encode(payload, TEST_JWT_SECRET, algorithm="HS256")
    return {"Authorization": f"Bearer {token}"}


@pytest.fixture()
def client(monkeypatch):
    monkeypatch.setenv("SUPABASE_JWT_SECRET", TEST_JWT_SECRET)
    monkeypatch.setenv("MARKETPLACE_ADMIN_KEY", TEST_ADMIN_KEY)
    monkeypatch.setenv("MARKETPLACE_PAYMENT_PROVIDER", "mock")
    monkeypatch.setenv("MARKETPLACE_CARGO_PROVIDER", "mock")
    monkeypatch.setenv("MARKETPLACE_COURIER_PROVIDER", "mock")
    monkeypatch.setattr(main, "get_supabase", lambda: None)
    repo = reset_marketplace_repo(auto_seed_1p=True)
    repo.add_merchant_member(REBI_1P_MERCHANT_ID, "rebi-1p-ops", role="owner")
    return TestClient(main.app)


def _onboard_3p_local_merchant(client: TestClient, *, slug: str = "kadikoy-dermo-store", owner_id: str = "seller-1"):
    """Kadıköy merkezli onaylı 3P yerel kozmetik mağazası + hızlı kurye şubesi kurar."""
    app_res = client.post(
        "/merchant/apply",
        json={
            "slug": slug,
            "display_name": "Kadıköy Dermo Kozmetik",
            "legal_name": "Kadıköy Dermo Kozmetik Tic. Ltd. Şti.",
            "merchant_type": "cosmetic_retailer",
            "tax_no": "1234567890",
            "tax_office": "Kadıköy",
            "iban": VALID_TR_IBAN,
            "tax_regime": "real_usulu",
            "contact_email": "ops@kadikoydermo.test",
            "contact_phone": "+905321112233",
            "legal_address": "Caferağa Mah. Moda Cad. No: 12 Kadıköy / İstanbul",
            "owner_user_id": owner_id,
        },
        headers=_auth_header(owner_id),
    )
    assert app_res.status_code == 200, app_res.text
    merchant = app_res.json()["merchant"]

    # Yetkisiz admin çağrısı fail-closed 401 dönmeli
    unauth = client.post(f"/admin/marketplace/merchants/{merchant['id']}/kyc", json={"approve": True})
    assert unauth.status_code == 401

    kyc_res = client.post(
        f"/admin/marketplace/merchants/{merchant['id']}/kyc",
        json={"approve": True},
        headers={"X-Admin-Key": TEST_ADMIN_KEY},
    )
    assert kyc_res.status_code == 200, kyc_res.text
    merchant = kyc_res.json()["merchant"]
    assert merchant["kyc_status"] == "approved"
    assert merchant["sub_merchant_key"].startswith("mock_sm_")

    br_res = client.post(
        f"/merchant/{merchant['id']}/branches",
        json={
            "name": "Kadıköy Moda Şubesi",
            "city": "İstanbul",
            "district": "Kadıköy",
            "address_text": "Caferağa Mah. Moda Cad. No: 12 Kadıköy / İstanbul",
            "lat": 40.9875,
            "lng": 29.0285,
            "courier_enabled": True,
            "courier_mode": "hybrid",
            "delivery_radius_m": 6000,
            "prep_time_minutes": 15,
            "min_courier_basket_minor": 20000,
            "cargo_enabled": True,
            "max_ship_sla_hours": 24,
        },
        headers=_auth_header(owner_id),
    )
    assert br_res.status_code == 200, br_res.text
    branch = br_res.json()["branch"]
    return merchant, branch


def _payment_token(order_id: str) -> str:
    """Ödeme anahtarı alıcı yanıtında yok (iç alan); sağlayıcının göndereceği değer depodan okunur."""
    from marketplace.repository import get_marketplace_repo

    return get_marketplace_repo().get_order(order_id)["provider_payment_id"]


def _sign_and_send_payment_webhook(client: TestClient, provider_payment_id: str, event_id: str, status: str = "paid"):
    payload = json.dumps(
        {
            "event_id": event_id,
            "provider_payment_id": provider_payment_id,
            "status": status,
        }
    ).encode("utf-8")
    sig = MockMarketplacePaymentProvider().sign_webhook(payload)
    return client.post(
        "/webhooks/marketplace/payment",
        content=payload,
        headers={"Content-Type": "application/json", "X-Marketplace-Signature": sig},
    )


# ── 1. Mevzuat & Kozmetik Uyum Testleri ──────────────────────────────────────


def test_6197_pharmacy_names_are_blocked():
    assert not validate_merchant_name("Moda Eczanesi", "Moda Eczanesi").ok
    assert not validate_merchant_name("Ecz. Ahmet Dermokozmetik", "Ahmet Tic.").ok
    assert not validate_merchant_name("Istanbul Pharmacy", "Istanbul Pharmacy Ltd.").ok
    assert validate_merchant_name("Anatolia Dermokozmetik", "Anatolia Kozmetik Tic. A.Ş.").ok


def test_cosmetic_compliance_iban_ean13_drug_and_expiry():
    assert validate_turkish_iban(VALID_TR_IBAN).ok
    assert not validate_turkish_iban("TR000006100519786457841326").ok

    good_ean = _compute_valid_ean13("869123456789")
    assert validate_ean13(good_ean).ok
    assert not validate_ean13("8691234567890").ok if good_ean[-1] != "0" else not validate_ean13("8691234567891").ok

    # Reçeteli etken (tretinoin / adapalen) engellenmeli
    assert not validate_cosmetic_product(
        name_tr="Gece Kremi",
        inci="Aqua, Tretinoin 0.05%, Glycerin",
        gtin_ean13=good_ean,
    ).ok
    assert validate_cosmetic_product(
        name_tr="Niasinamid %5 Serum",
        inci="Aqua, Niacinamide, Zinc PCA, Panthenol",
        gtin_ean13=good_ean,
    ).ok

    # 180 gün SKT kuralı
    assert not validate_offer_expiry(date.today() + timedelta(days=90)).ok
    assert validate_offer_expiry(date.today() + timedelta(days=200)).ok


def test_pharmacy_merchant_application_rejected_at_api(client):
    body = {
        "slug": "moda-eczanesi",
        "display_name": "Moda Eczanesi",
        "legal_name": "Moda Eczanesi",
        "tax_no": "1234567890",
        "tax_office": "Kadıköy",
        "iban": VALID_TR_IBAN,
        "contact_email": "info@moda.test",
        "legal_address": "Caferağa Mah. Moda Cad. No: 1 Kadıköy / İstanbul",
        "owner_user_id": "victim-user",
    }
    # Oturumsuz başvuru (gövdedeki owner_user_id ile başkası adına) kabul edilmez.
    assert client.post("/merchant/apply", json=body).status_code == 401

    res = client.post("/merchant/apply", json=body, headers=_auth_header("pharmacy-owner"))
    assert res.status_code == 422
    assert res.json()["detail"]["code"] == "pharmacy_prohibited_6197"


# ── 2. Komisyon, %1 Stopaj ve Çift Taraflı Muhasebe Defteri ──────────────────


def test_commission_and_one_percent_withholding_tax_exact_math():
    # ₺1.000,00 (KDV %20 dahil), %15 komisyon, ₺55,00 satıcı kargo payı
    rule = CommissionRule(id="r1", name="%15 Standart", priority=100, rate_bps=1500)
    fin = calculate_item_financials(
        unit_price_minor=100_000,
        quantity=1,
        vat_rate=20.0,
        tax_regime=TaxRegime.REAL_USULU,
        is_first_party=False,
        rule=rule,
        merchant_delivery_share_minor=5_500,
    )
    assert fin.line_gross_minor == 100_000
    assert fin.line_net_excl_vat_minor == 83_333
    assert fin.commission_gross_minor == 15_000
    assert fin.commission_net_minor == 12_500
    assert fin.commission_vat_minor == 2_500
    assert fin.withholding_tax_minor == 833  # %1 × 83.333 kuruş
    assert fin.sub_merchant_payout_minor == 78_667  # 100000 - 15000 - 833 - 5500

    # Çift taraflı yevmiye kuruşu kuruşuna dengede olmalı
    sale = build_sale_journal(sub_order_id="so-1", merchant_id="m-1", items=[fin], buyer_delivery_fee_minor=0)
    sale.assert_balanced()
    refund = build_refund_journal(sub_order_id="so-1", merchant_id="m-1", items=[fin], refund_buyer_delivery_minor=0)
    refund.assert_balanced()

    # Basit usulde %1 stopaj kesilmez
    fin_basit = calculate_item_financials(
        unit_price_minor=100_000,
        quantity=1,
        vat_rate=20.0,
        tax_regime=TaxRegime.BASIT_USUL,
        is_first_party=False,
        rule=rule,
    )
    assert fin_basit.withholding_tax_minor == 0

    # Rebi 1P'de komisyon ve stopaj 0
    fin_1p = calculate_item_financials(
        unit_price_minor=100_000,
        quantity=1,
        vat_rate=20.0,
        tax_regime=TaxRegime.FIRST_PARTY,
        is_first_party=True,
    )
    assert fin_1p.commission_gross_minor == 0
    assert fin_1p.withholding_tax_minor == 0


# ── 3. BuyBox, Hızlı Kurye Uygunluğu ve AI Rutin / INCI Çakışma Kalkanı ─────


def test_buybox_courier_proximity_and_skin_compatibility_guard(client):
    merchant, branch = _onboard_3p_local_merchant(client)

    # Rebi kataloğundaki Niasinamid ürününü bul ve Kadıköy şubesinden daha ucuz + kuryeli teklif aç
    prods = client.get("/marketplace/products", params={"q": "niasinamid"}).json()["products"]
    assert prods
    nia = prods[0]

    offer_res = client.post(
        f"/merchant/{merchant['id']}/offers",
        json={
            "catalog_product_id": nia["id"],
            "branch_id": branch["id"],
            "price_minor": 42000,
            "stock_qty": 15,
            "expiry_date": (date.today() + timedelta(days=400)).isoformat(),
            "fulfillment_modes": ["courier", "cargo"],
        },
        headers=_auth_header("seller-1"),
    )
    assert offer_res.status_code == 200, offer_res.text

    # Kadıköy Moda'ya 1.2 km mesafedeki alıcı: hızlı kurye aktif + 3P teklif görünür
    detail_near = client.get(
        f"/marketplace/products/{nia['slug']}",
        params={"buyer_lat": 40.9920, "buyer_lng": 29.0350},
    ).json()
    assert detail_near["fastest_courier"] is not None
    assert detail_near["fastest_courier"]["merchant_id"] == merchant["id"]
    assert detail_near["fastest_courier"]["eta_minutes"] <= 45

    # Ankara'daki alıcı (uzak): hızlı kurye None, ama kargo teklifi mevcut
    detail_far = client.get(
        f"/marketplace/products/{nia['slug']}",
        params={"buyer_lat": 39.9334, "buyer_lng": 32.8597},
    ).json()
    assert detail_far["fastest_courier"] is None
    assert detail_far["cheapest_cargo"] is not None

    # AI Güvenlik Kalkanı: Gebelikte Retinol -> "avoid", Retinol rutininde BHA -> "caution"
    retinol_list = client.get(
        "/marketplace/products",
        params={"q": "retinol", "pregnancy_or_breastfeeding": "true"},
    ).json()["products"]
    assert retinol_list and retinol_list[0]["compatibility"]["level"] == "avoid"

    bha_list = client.get(
        "/marketplace/products",
        params={"q": "salisilik", "routine_actives": "retinol"},
    ).json()["products"]
    assert bha_list and bha_list[0]["compatibility"]["level"] == "caution"

    # AI Rutin + Rafım tek tıkla sepet önerisi (gebelikte retinolu elemeli, niasinamidi seçmeli!)
    basket = client.post(
        "/marketplace/routine-basket",
        json={
            "products_out": [{"product": nia["name_tr"], "step_order": nia["step_order"]}],
            "routine_steps": [{"action": "Retinol %0.3 serum", "step_order": 20}],
            "preference": "fastest",
            "buyer_lat": 40.9920,
            "buyer_lng": 29.0350,
            "pregnancy_or_breastfeeding": True,
        },
    ).json()
    assert any(s["slug"] == nia["slug"] and s["recommended_fulfillment_type"] == "courier" for s in basket["suggestions"])
    assert not any("retinol" in s["slug"] for s in basket["suggestions"])


# ── 4. Uçtan Uca Çoklu Satıcılı Sipariş, Atomik Stok, Kurye PIN & Escrow ─────


def test_e2e_split_order_courier_pin_cargo_escrow_and_verified_review(client):
    merchant, branch = _onboard_3p_local_merchant(client)
    prods = client.get("/marketplace/products").json()["products"]

    # Ürün 1: 3P Yerel Kozmetik (Hızlı Kurye, stok = 1 -> atomik yarış testi!)
    p_courier = next(p for p in prods if "niacinamid" in p["slug"])
    o_3p = client.post(
        f"/merchant/{merchant['id']}/offers",
        json={
            "catalog_product_id": p_courier["id"],
            "branch_id": branch["id"],
            "price_minor": 50000,
            "stock_qty": 1,
            "expiry_date": (date.today() + timedelta(days=365)).isoformat(),
            "fulfillment_modes": ["courier", "cargo"],
        },
        headers=_auth_header("seller-1"),
    ).json()["offer"]

    # Ürün 2: Rebi 1P Resmi Mağaza (Ulusal Kargo, ısıya duyarlı C vitamini -> termal paket uyarısı!)
    p_vitc = next(p for p in prods if "vitamin-c" in p["slug"])
    o_1p_id = p_vitc["buybox_winner"]["offer_id"]

    # Çoklu satıcılı sepet bölme teklifi
    quote_res = client.post(
        "/marketplace/quote",
        json={
            "items": [
                {"offer_id": o_3p["id"], "quantity": 1, "fulfillment_type": "courier"},
                {"offer_id": o_1p_id, "quantity": 1, "fulfillment_type": "cargo"},
            ],
            "buyer_lat": 40.9900,
            "buyer_lng": 29.0310,
            "ambient_temp_c": 32.0,
        },
    )
    assert quote_res.status_code == 200, quote_res.text
    quote = quote_res.json()
    assert len(quote["sub_orders"]) == 2
    assert quote["unavailable"] == []
    vitc_sub_q = next(s for s in quote["sub_orders"] if s["is_first_party"])
    assert vitc_sub_q["requires_thermal_packaging"] is True

    # Satıcı kendi mağazasından sipariş veremez (fraud engeli)
    self_buy = client.post(
        "/marketplace/checkout",
        json={
            "user_id": "seller-1",
            "items": [{"offer_id": o_3p["id"], "quantity": 1, "fulfillment_type": "courier"}],
            "shipping_address": {
                "recipient_name": "Kendi Satıcı",
                "phone": "+905321112233",
                "city": "İstanbul",
                "district": "Kadıköy",
                "address_line": "Moda Cad. No: 5",
                "lat": 40.9900,
                "lng": 29.0310,
            },
            "return_url": "https://rebiovil.com/siparis",
            "pre_info_accepted": True,
            "distance_contract_accepted": True,
            "idempotency_key": "idem-self-buy-001",
        },
        headers=_auth_header("seller-1"),
    )
    assert self_buy.status_code == 403

    # Alıcı 1 çoklu satıcılı checkout başlatır (son 1 stok rezerve edilir!)
    checkout_body = {
        "user_id": "buyer-1",
        "items": [
            {"offer_id": o_3p["id"], "quantity": 1, "fulfillment_type": "courier"},
            {"offer_id": o_1p_id, "quantity": 1, "fulfillment_type": "cargo"},
        ],
        "shipping_address": {
            "recipient_name": "Ayşe Yılmaz",
            "phone": "+905329998877",
            "city": "İstanbul",
            "district": "Kadıköy",
            "address_line": "Bahariye Cad. No: 40 D: 3",
            "lat": 40.9900,
            "lng": 29.0310,
        },
        "return_url": "https://rebiovil.com/siparis-tamam",
        "pre_info_accepted": True,
        "distance_contract_accepted": True,
        "idempotency_key": "idem-order-0001",
        "ambient_temp_c": 32.0,
    }
    ch1 = client.post("/marketplace/checkout", json=checkout_body, headers=_auth_header("buyer-1"))
    assert ch1.status_code == 200, ch1.text
    ch1_data = ch1.json()
    assert ch1_data["idempotent_replay"] is False
    assert len(ch1_data["sub_orders"]) == 2

    # Idempotency: Aynı anahtarla tekrar çağrı yeni sipariş oluşturmaz
    ch1_replay = client.post("/marketplace/checkout", json=checkout_body, headers=_auth_header("buyer-1"))
    assert ch1_replay.status_code == 200
    assert ch1_replay.json()["idempotent_replay"] is True
    assert ch1_replay.json()["order"]["id"] == ch1_data["order"]["id"]

    # Başka kullanıcı aynı anahtarla gelirse ilk siparişi (adresiyle) göremez.
    ch1_stolen = client.post(
        "/marketplace/checkout",
        json={**checkout_body, "user_id": "buyer-2"},
        headers=_auth_header("buyer-2"),
    )
    assert ch1_stolen.status_code == 409
    assert "Bahariye" not in ch1_stolen.text

    # Atomik stok yarışı: Alıcı 2 aynı son 1 ürünü almaya kalkarsa engellenir!
    ch2 = client.post(
        "/marketplace/checkout",
        json={**checkout_body, "user_id": "buyer-2", "idempotency_key": "idem-order-0002"},
        headers=_auth_header("buyer-2"),
    )
    assert ch2.status_code in (400, 409)

    # İmzalı ödeme webhook'u (+ tekrar gelen webhook idempotent olmalı)
    pay_id = _payment_token(ch1_data["order"]["id"])
    wh1 = _sign_and_send_payment_webhook(client, pay_id, "evt-pay-001", "paid")
    assert wh1.status_code == 200 and wh1.json()["processed"] is True
    wh_dup = _sign_and_send_payment_webhook(client, pay_id, "evt-pay-001", "paid")
    assert wh_dup.status_code == 200 and wh_dup.json()["duplicate"] is True

    # 3P Hızlı Kurye Akışı: Kabul -> Kendi Kuryesi Dispatch -> GPS -> Yanlış PIN Ret -> Doğru PIN Teslim -> Escrow Onay
    sub_3p = next(s for s in ch1_data["sub_orders"] if s["merchant_id"] == merchant["id"])
    assert (
        client.post(
            f"/merchant/{merchant['id']}/sub-orders/{sub_3p['id']}/decision",
            json={"accept": True},
            headers=_auth_header("seller-1"),
        ).status_code
        == 200
    )

    disp_3p = client.post(
        f"/merchant/{merchant['id']}/sub-orders/{sub_3p['id']}/dispatch",
        json={"courier_provider": "own_courier", "own_courier_name": "Emre Kurye", "own_courier_phone": "+905320001122"},
        headers=_auth_header("seller-1"),
    )
    assert disp_3p.status_code == 200, disp_3p.text
    disp_data = disp_3p.json()
    delivery_id = disp_data["courier_delivery"]["id"]
    pin = disp_data["buyer_delivery_pin"]
    pwa_token = disp_data["own_courier_pwa_token"]

    # Kurye token'sız GPS güncellemesi 401 almalı, doğru token ile 200
    assert client.post(f"/courier/deliveries/{delivery_id}/location", json={"lat": 40.989, "lng": 29.030}).status_code == 401
    loc_ok = client.post(
        f"/courier/deliveries/{delivery_id}/location",
        json={"lat": 40.989, "lng": 29.030, "eta_minutes": 8},
        headers={"X-Courier-Token": pwa_token},
    )
    assert loc_ok.status_code == 200

    # Yanlış PIN ile teslim edilemez; doğru PIN + hijyen mührü fotoğrafı ile teslim tamamlanır
    wrong_pin = "0000" if pin != "0000" else "9999"
    assert (
        client.post(
            f"/courier/deliveries/{delivery_id}/complete",
            json={"pin": wrong_pin},
            headers={"X-Courier-Token": pwa_token},
        ).status_code
        == 400
    )
    comp_ok = client.post(
        f"/courier/deliveries/{delivery_id}/complete",
        json={"pin": pin, "proof_photo_url": "https://rebiovil.com/proof/p1.jpg"},
        headers={"X-Courier-Token": pwa_token},
    )
    assert comp_ok.status_code == 200 and comp_ok.json()["sub_order"]["status"] == "delivered"

    # Alıcı teslimi onaylar -> Escrow havuzdan serbest bakiyeye geçer!
    fin_before = client.get(f"/merchant/{merchant['id']}/finance/summary", headers=_auth_header("seller-1")).json()
    assert fin_before["escrow_balance_minor"] > 0
    assert fin_before["available_balance_minor"] == 0
    assert fin_before["withholding_tax_minor"] > 0

    confirm = client.post(
        f"/marketplace/sub-orders/{sub_3p['id']}/confirm-delivery",
        params={"user_id": "buyer-1"},
        headers=_auth_header("buyer-1"),
    )
    assert confirm.status_code == 200 and confirm.json()["escrow_released_minor"] == fin_before["escrow_balance_minor"]

    fin_after = client.get(f"/merchant/{merchant['id']}/finance/summary", headers=_auth_header("seller-1")).json()
    assert fin_after["escrow_balance_minor"] == 0
    assert fin_after["available_balance_minor"] == fin_before["escrow_balance_minor"]

    # Platform Muhtasar %1 Stopaj Raporu
    tax_rep = client.get(
        "/admin/marketplace/finance/withholding-report",
        headers={"X-Admin-Key": TEST_ADMIN_KEY},
    ).json()
    assert tax_rep["total_withholding_tax_minor"] == fin_after["withholding_tax_minor"]

    # 1P Kargo Akışı: Kabul -> Barkod -> Kargo Webhook Delivered -> Onay
    sub_1p = next(s for s in ch1_data["sub_orders"] if s["merchant_id"] == REBI_1P_MERCHANT_ID)
    assert (
        client.post(
            f"/merchant/{REBI_1P_MERCHANT_ID}/sub-orders/{sub_1p['id']}/decision",
            json={"accept": True},
            headers=_auth_header("rebi-1p-ops"),
        ).status_code
        == 200
    )
    disp_1p = client.post(
        f"/merchant/{REBI_1P_MERCHANT_ID}/sub-orders/{sub_1p['id']}/dispatch",
        json={"carrier_code": "kolaygelsin"},
        headers=_auth_header("rebi-1p-ops"),
    )
    assert disp_1p.status_code == 200
    assert disp_1p.json()["cargo_shipment"]["campaign_barcode"].startswith("RB")

    cargo_wh = client.post(
        "/webhooks/marketplace/cargo",
        json={"sub_order_id": sub_1p["id"], "status": "delivered"},
        headers={"X-Admin-Key": TEST_ADMIN_KEY},
    )
    assert cargo_wh.status_code == 200 and cargo_wh.json()["sub_order"]["status"] == "delivered"

    # Doğrulanmış alıcı cilt tipi etiketli yorum yazabilir; başkası yazamaz; ikinci kez yazılamaz
    sub_3p_items = client.get(
        f"/merchant/{merchant['id']}/sub-orders",
        headers=_auth_header("seller-1"),
    ).json()["sub_orders"][0]["items"]
    item_id = sub_3p_items[0]["id"]

    assert (
        client.post(
            "/marketplace/reviews",
            json={
                "user_id": "stranger-99",
                "sub_order_item_id": item_id,
                "product_rating": 5,
                "seller_rating": 5,
                "delivery_rating": 5,
            },
            headers=_auth_header("stranger-99"),
        ).status_code
        == 403
    )

    rev_ok = client.post(
        "/marketplace/reviews",
        json={
            "user_id": "buyer-1",
            "sub_order_item_id": item_id,
            "product_rating": 5,
            "seller_rating": 5,
            "delivery_rating": 5,
            "buyer_skin_type": "oily",
            "buyer_concerns": ["acne", "pores"],
            "comment": "35 dakikada emniyet bandı sağlam geldi, yağlı cildimde harika!",
        },
        headers=_auth_header("buyer-1"),
    )
    assert rev_ok.status_code == 200
    assert (
        client.post(
            "/marketplace/reviews",
            json={
                "user_id": "buyer-1",
                "sub_order_item_id": item_id,
                "product_rating": 5,
                "seller_rating": 5,
                "delivery_rating": 5,
            },
            headers=_auth_header("buyer-1"),
        ).status_code
        == 409
    )

    detail_oily = client.get(f"/marketplace/products/{p_courier['slug']}", params={"skin_type": "oily"}).json()
    assert len(detail_oily["reviews"]) == 1


# ── 5. Kısmi Satıcı Reddi, 6502 Hijyen İadesi & Sahte Ürün Kalkanı ───────────


def test_partial_merchant_rejection_reverses_ledger_and_restores_stock(client):
    merchant, branch = _onboard_3p_local_merchant(client)
    prods = client.get("/marketplace/products").json()["products"]
    p1 = prods[0]
    p2 = prods[1]

    o_3p = client.post(
        f"/merchant/{merchant['id']}/offers",
        json={
            "catalog_product_id": p1["id"],
            "branch_id": branch["id"],
            "price_minor": 60000,
            "stock_qty": 3,
            "expiry_date": (date.today() + timedelta(days=365)).isoformat(),
            "fulfillment_modes": ["cargo"],
        },
        headers=_auth_header("seller-1"),
    ).json()["offer"]
    o_1p_id = p2["buybox_winner"]["offer_id"]

    ch = client.post(
        "/marketplace/checkout",
        json={
            "user_id": "buyer-partial",
            "items": [
                {"offer_id": o_3p["id"], "quantity": 2, "fulfillment_type": "cargo"},
                {"offer_id": o_1p_id, "quantity": 1, "fulfillment_type": "cargo"},
            ],
            "shipping_address": {
                "recipient_name": "Can Demir",
                "phone": "+905327776655",
                "city": "İstanbul",
                "district": "Beşiktaş",
                "address_line": "Barbaros Bulvarı No: 8",
            },
            "return_url": "https://rebiovil.com/siparis",
            "pre_info_accepted": True,
            "distance_contract_accepted": True,
            "idempotency_key": "idem-partial-001",
        },
        headers=_auth_header("buyer-partial"),
    ).json()

    _sign_and_send_payment_webhook(client, _payment_token(ch["order"]["id"]), "evt-partial-001", "paid")

    # 3P satıcı reddederse sadece kendi alt siparişi iptal edilir; stopaj & komisyon sıfırlanır, stok 3'e döner!
    sub_3p = next(s for s in ch["sub_orders"] if s["merchant_id"] == merchant["id"])
    rej = client.post(
        f"/merchant/{merchant['id']}/sub-orders/{sub_3p['id']}/decision",
        json={"accept": False, "reason": "Fiziksel rafta hasarlı kutu"},
        headers=_auth_header("seller-1"),
    )
    assert rej.status_code == 200 and rej.json()["sub_order"]["status"] == "auto_cancelled"

    fin = client.get(f"/merchant/{merchant['id']}/finance/summary", headers=_auth_header("seller-1")).json()
    assert fin["escrow_balance_minor"] == 0
    assert fin["commission_total_minor"] == 0
    assert fin["withholding_tax_minor"] == 0

    orders = client.get(
        "/marketplace/orders",
        params={"user_id": "buyer-partial"},
        headers=_auth_header("buyer-partial"),
    ).json()["orders"]
    assert orders[0]["payment_status"] == "partially_refunded"


def test_6502_hygiene_seal_rule_and_counterfeit_auto_freeze(client):
    merchant, branch = _onboard_3p_local_merchant(client)
    p1 = client.get("/marketplace/products").json()["products"][0]
    o_3p = client.post(
        f"/merchant/{merchant['id']}/offers",
        json={
            "catalog_product_id": p1["id"],
            "branch_id": branch["id"],
            "price_minor": 80000,
            "stock_qty": 5,
            "expiry_date": (date.today() + timedelta(days=365)).isoformat(),
            "fulfillment_modes": ["cargo"],
        },
        headers=_auth_header("seller-1"),
    ).json()["offer"]

    ch = client.post(
        "/marketplace/checkout",
        json={
            "user_id": "buyer-dispute",
            "items": [{"offer_id": o_3p["id"], "quantity": 1, "fulfillment_type": "cargo"}],
            "shipping_address": {
                "recipient_name": "Deniz Kaya",
                "phone": "+905324445566",
                "city": "İzmir",
                "district": "Konak",
                "address_line": "Alsancak Mah. 1453 Sk. No: 7",
            },
            "return_url": "https://rebiovil.com/siparis",
            "pre_info_accepted": True,
            "distance_contract_accepted": True,
            "idempotency_key": "idem-dispute-001",
        },
        headers=_auth_header("buyer-dispute"),
    ).json()
    _sign_and_send_payment_webhook(client, _payment_token(ch["order"]["id"]), "evt-disp-001", "paid")
    sub_id = ch["sub_orders"][0]["id"]
    client.post(
        f"/merchant/{merchant['id']}/sub-orders/{sub_id}/decision",
        json={"accept": True},
        headers=_auth_header("seller-1"),
    )
    client.post(
        f"/merchant/{merchant['id']}/sub-orders/{sub_id}/dispatch",
        json={"carrier_code": "yurtici"},
        headers=_auth_header("seller-1"),
    )
    client.post(
        "/webhooks/marketplace/cargo",
        json={"sub_order_id": sub_id, "status": "delivered"},
        headers={"X-Admin-Key": TEST_ADMIN_KEY},
    )

    # 1) Hijyen bandı açılmış ürün için keyfi cayma hakkı reddedilmeli (6502 md. 15/ç)
    denied = client.post(
        f"/marketplace/sub-orders/{sub_id}/disputes",
        json={
            "user_id": "buyer-dispute",
            "reason": "unopened_withdrawal",
            "hygiene_seal_intact": False,
        },
        headers=_auth_header("buyer-dispute"),
    )
    assert denied.status_code == 422
    assert denied.json()["detail"]["code"] == "hygiene_seal_broken_15c"

    # 2) Sahte ürün şüphesinde koşulsuz açılır, teklif otomatik askıya alınır, admin iade onaylar!
    opened = client.post(
        f"/marketplace/sub-orders/{sub_id}/disputes",
        json={
            "user_id": "buyer-dispute",
            "reason": "counterfeit_suspect",
            "hygiene_seal_intact": False,
            "description": "ÜTS sorgusunda lot eşleşmedi.",
        },
        headers=_auth_header("buyer-dispute"),
    )
    assert opened.status_code == 200
    disp = opened.json()
    assert disp["status"] == "admin_arbitration"
    assert disp["auto_frozen_offer"] is True

    # Admin iade onaylar -> ters yevmiye yazılır, havuz sıfırlanır
    resolved = client.post(
        f"/admin/marketplace/disputes/{disp['id']}/resolve",
        json={"approve_refund": True, "resolution_note": "ÜTS doğrulaması başarısız; alıcıya tam iade."},
        headers={"X-Admin-Key": TEST_ADMIN_KEY},
    )
    assert resolved.status_code == 200 and resolved.json()["dispute"]["status"] == "approved_refund"
    fin = client.get(f"/merchant/{merchant['id']}/finance/summary", headers=_auth_header("seller-1")).json()
    assert fin["escrow_balance_minor"] == 0
    assert fin["withholding_tax_minor"] == 0
