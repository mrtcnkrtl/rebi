"""Pazaryeri uçtan uca testlerinin Supabase deposu üzerinde yeniden koşulması (E3).

`tests/test_marketplace.py` içindeki API senaryoları burada aynen çalışır; tek fark `client` fikstürünün bellek deposu
yerine `SupabaseMarketplaceRepository` + migration'a sadık sahte veritabanı kullanmasıdır.
"""

from __future__ import annotations

import pytest
from fastapi.testclient import TestClient

import main
from marketplace.repository import get_marketplace_repo, repo_backend, set_marketplace_repo, MarketplaceUnavailable
from marketplace.repository_supabase import COLUMNS, SupabaseMarketplaceRepository
from marketplace.seed_marketplace import REBI_1P_MERCHANT_ID, seed_rebi_first_party
from tests import test_marketplace as base
from tests.marketplace_pg_fake import MarketplacePgFake, migration_columns

# API senaryoları (bellek deposuna özgü olmayanlar) yeniden toplanır.
test_pharmacy_merchant_application_rejected_at_api = base.test_pharmacy_merchant_application_rejected_at_api
test_buybox_courier_proximity_and_skin_compatibility_guard = base.test_buybox_courier_proximity_and_skin_compatibility_guard
test_e2e_split_order_courier_pin_cargo_escrow_and_verified_review = (
    base.test_e2e_split_order_courier_pin_cargo_escrow_and_verified_review
)
test_partial_merchant_rejection_reverses_ledger_and_restores_stock = (
    base.test_partial_merchant_rejection_reverses_ledger_and_restores_stock
)
test_6502_hygiene_seal_rule_and_counterfeit_auto_freeze = base.test_6502_hygiene_seal_rule_and_counterfeit_auto_freeze

# Panel ve ödeme dönüşü uçları da gerçek tablo şemasıyla (yabancı anahtar, NOT NULL) denenir.
from tests import test_marketplace_iyzico as iyz  # noqa: E402
from tests import test_marketplace_panel as panel  # noqa: E402

test_callback_pays_order_after_server_side_lookup = iyz.test_callback_pays_order_after_server_side_lookup
test_amount_mismatch_holds_order_for_review = iyz.test_amount_mismatch_holds_order_for_review
test_merchant_me_lists_memberships_and_admin_flag = panel.test_merchant_me_lists_memberships_and_admin_flag
test_merchant_sees_only_paid_packages_with_ship_to_address = panel.test_merchant_sees_only_paid_packages_with_ship_to_address
test_manual_cargo_flow_reaches_buyer = panel.test_manual_cargo_flow_reaches_buyer
test_admin_overview_shows_attention_orders_and_review_clears_them = (
    panel.test_admin_overview_shows_attention_orders_and_review_clears_them
)
test_buyer_opens_withdrawal_and_sees_its_status = panel.test_buyer_opens_withdrawal_and_sees_its_status
test_seller_accepts_withdrawal_then_refunds_on_return = panel.test_seller_accepts_withdrawal_then_refunds_on_return
test_escrow_auto_releases_after_window_without_buyer_confirmation = panel.test_escrow_auto_releases_after_window_without_buyer_confirmation
test_buyer_can_report_defect_after_confirming_delivery_once = panel.test_buyer_can_report_defect_after_confirming_delivery_once


@pytest.fixture()
def fake_db():
    return MarketplacePgFake()


@pytest.fixture()
def client(monkeypatch, fake_db):
    monkeypatch.setenv("SUPABASE_JWT_SECRET", base.TEST_JWT_SECRET)
    monkeypatch.setenv("MARKETPLACE_ADMIN_KEY", base.TEST_ADMIN_KEY)
    monkeypatch.setenv("MARKETPLACE_PAYMENT_PROVIDER", "mock")
    monkeypatch.setenv("MARKETPLACE_CARGO_PROVIDER", "mock")
    monkeypatch.setenv("MARKETPLACE_COURIER_PROVIDER", "mock")
    monkeypatch.setattr(main, "get_supabase", lambda: None)
    repo = SupabaseMarketplaceRepository(fake_db)
    seed_rebi_first_party(repo)
    repo.add_merchant_member(REBI_1P_MERCHANT_ID, "rebi-1p-ops", role="owner")
    set_marketplace_repo(repo)
    yield TestClient(main.app)
    set_marketplace_repo(None)


def test_repository_columns_match_migration():
    cols = migration_columns()
    for table, expected in COLUMNS.items():
        assert expected == cols[table] - {"extra", "location"}, table


def test_extra_fields_round_trip_and_reserved_qty_not_clobbered(fake_db):
    repo = SupabaseMarketplaceRepository(fake_db)
    seed_rebi_first_party(repo)
    offer = repo.list_offers()[0]
    ok, err = repo.reserve_stock_batch(user_id="u1", checkout_session_id="s1", items=[(offer["id"], 2)])
    assert ok, err
    # Eski bir okumayla yapılan teklif güncellemesi rezervasyonu silmez.
    repo.upsert_offer({**offer, "price_minor": offer["price_minor"] + 100, "reserved_qty": 0})
    assert repo.get_offer(offer["id"])["reserved_qty"] == 2
    order = repo.save_order(
        {
            "id": "11111111-1111-4111-8111-111111111111",
            "order_no": "R-1",
            "user_id": "u1",
            "shipping_address_snapshot": {},
            "items_subtotal_minor": 100,
            "grand_total_minor": 100,
            "idempotency_key": "k-00000001",
            "checkout_url": "https://pay.example/x",
        }
    )
    assert repo.get_order(order["id"])["checkout_url"] == "https://pay.example/x"
    assert "checkout_url" in fake_db.tables["orders"].rows[0]["extra"]


def test_reserve_is_all_or_nothing(fake_db):
    repo = SupabaseMarketplaceRepository(fake_db)
    seed_rebi_first_party(repo)
    a, b = repo.list_offers()[:2]
    ok, err = repo.reserve_stock_batch(
        user_id="u1", checkout_session_id="s2", items=[(a["id"], 1), (b["id"], 10_000)]
    )
    assert not ok and "Yetersiz stok" in err
    assert repo.get_offer(a["id"])["reserved_qty"] == 0


def test_webhook_events_are_recorded_once(fake_db):
    repo = SupabaseMarketplaceRepository(fake_db)
    assert repo.record_webhook_once("iyzico", "evt-1") is True
    assert repo.record_webhook_once("iyzico", "evt-1") is False
    assert repo.record_webhook_once("iyzico", "evt-2") is True


def test_production_uses_supabase_and_never_memory(monkeypatch):
    monkeypatch.delenv("API_ALLOW_INSECURE_AUTH", raising=False)
    monkeypatch.delenv("MARKETPLACE_ALLOW_MOCK_PAYMENTS", raising=False)
    monkeypatch.delenv("MARKETPLACE_REPO", raising=False)
    assert repo_backend() == "supabase"
    monkeypatch.setenv("MARKETPLACE_REPO", "memory")
    with pytest.raises(MarketplaceUnavailable):
        repo_backend()


def test_marketplace_returns_503_without_database(monkeypatch):
    monkeypatch.delenv("API_ALLOW_INSECURE_AUTH", raising=False)
    monkeypatch.delenv("MARKETPLACE_REPO", raising=False)
    monkeypatch.setattr("supabase_client.get_shared_client", lambda: None)
    set_marketplace_repo(None)
    try:
        with pytest.raises(MarketplaceUnavailable):
            get_marketplace_repo()
        res = TestClient(main.app).get("/marketplace/products")
        assert res.status_code == 503
    finally:
        set_marketplace_repo(None)


def test_account_deletion_anonymizes_marketplace_personal_data(fake_db):
    from main import _anonymize_marketplace_data

    uid = "22222222-2222-4222-8222-222222222222"
    other = "33333333-3333-4333-8333-333333333333"
    snap = {"recipient_name": "Ayşe Yılmaz", "phone": "+905329998877", "city": "İstanbul", "district": "Kadıköy",
            "address_line": "Bahariye Cad. No: 40"}
    for i, owner in enumerate((uid, other)):
        fake_db.tables["orders"].rows.append(
            {"id": f"o{i}", "user_id": owner, "shipping_address_snapshot": dict(snap),
             "billing_address_snapshot": dict(snap), "idempotency_key": f"k{i}"}
        )
    fake_db.tables["buyer_addresses"].rows.append({"id": "a1", "user_id": uid})
    fake_db.tables["product_reviews"].rows.append({"id": "r1", "user_id": uid, "comment": "güzel"})
    fake_db.tables["return_disputes"].rows.append(
        {"id": "d1", "buyer_id": uid, "description": "kutu ezik, adresim ...", "evidence_photos": ["x.jpg"]}
    )

    _anonymize_marketplace_data(fake_db, uid)

    mine, theirs = fake_db.tables["orders"].rows
    assert mine["shipping_address_snapshot"] == {"anonymized": True, "city": "İstanbul", "district": "Kadıköy"}
    assert mine["billing_address_snapshot"]["anonymized"] is True
    assert "Ayşe" not in str(mine)
    assert theirs["shipping_address_snapshot"]["recipient_name"] == "Ayşe Yılmaz"
    assert fake_db.tables["buyer_addresses"].rows == []
    assert fake_db.tables["product_reviews"].rows == []
    assert fake_db.tables["return_disputes"].rows[0]["description"] is None
    assert fake_db.tables["return_disputes"].rows[0]["evidence_photos"] == []


def test_account_deletion_tolerates_missing_marketplace_tables():
    from main import _anonymize_marketplace_data
    from tests.fake_supabase import FakeSupabase

    class NoMarketplace(FakeSupabase):
        def table(self, name):
            raise RuntimeError(f"Could not find the table 'public.{name}' in the schema cache")

    _anonymize_marketplace_data(NoMarketplace(), "22222222-2222-4222-8222-222222222222")
