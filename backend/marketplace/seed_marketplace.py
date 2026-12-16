"""
Rebi Resmi Mağazası (1P — A3 Biyoteknoloji A.Ş.) Pazaryeri Tohumlayıcısı.

Mevcut `seed_store_catalog.build_catalog_rows()` ürünlerini canonical pazaryeri
kataloğuna (`catalog_products`) dönüştürür ve A3 Biyoteknoloji A.Ş.'yi onaylı
birinci taraf (`is_first_party=True`) satıcı olarak kaydeder.
"""

from __future__ import annotations

import uuid
from datetime import date, datetime, timedelta, timezone

from marketplace.models import CourierMode, FulfillmentType, KycStatus, MerchantType, TaxRegime
from marketplace.repository import InMemoryMarketplaceRepository

REBI_1P_MERCHANT_ID = "00000000-0000-4000-9000-000000000001"
REBI_1P_BRANCH_ID = "00000000-0000-4000-9000-000000000002"
REBI_BRAND_ID = "00000000-0000-4000-9000-000000000003"

# İlk 1P örnek fiyatlar (kuruş): gerçek lansman fiyatları DB'den güncellenir.
_DEFAULT_PRICE_BY_TYPE = {
    "cleanser": 39900,
    "toner": 42900,
    "serum": 54900,
    "moisturizer": 49900,
    "sunscreen": 59900,
    "mask": 45900,
    "other": 44900,
}

# Isıya duyarlı aktifler (hava ≥ 28°C iken termal poşet uyarısı tetikler)
_TEMP_SENSITIVE_DOSES = {"vitamin_c", "retinol", "undereye_vitc", "benzoil_peroksit"}


def seed_rebi_first_party(repo: InMemoryMarketplaceRepository, *, with_initial_offers: bool = True) -> dict:
    """Rebi 1P satıcı, Gebze merkez depo, Rebi markası ve canonical ürünleri yükler."""
    now_iso = datetime.now(timezone.utc).isoformat()
    merchant = repo.save_merchant(
        {
            "id": REBI_1P_MERCHANT_ID,
            "slug": "rebi-resmi-magaza",
            "display_name": "Rebi Resmi Mağazası",
            "legal_name": "A3 Biyoteknoloji A.Ş.",
            "merchant_type": MerchantType.FIRST_PARTY.value,
            "is_first_party": True,
            "tax_no": "0012270154",
            "tax_office": "Uluçınar",
            "mersis_no": "",
            "kep_address": "",
            "iban": "TR330006100519786457841326",
            "tax_regime": TaxRegime.FIRST_PARTY.value,
            "payment_provider": "mock",
            "sub_merchant_key": None,
            "sub_merchant_type": "LIMITED_OR_JOINT_STOCK_COMPANY",
            "sub_merchant_status": "active",
            "kyc_status": KycStatus.APPROVED.value,
            "commission_tier": "first_party",
            "rating_avg": 5.0,
            "rating_count": 0,
            "cancel_rate": 0.0,
            "sla_score": 100.0,
            "contact_email": "sosyal@rebiovil.com",
            "legal_address": "Hacıhalil Mah. 1207. Sk. No: 1 İç Kapı No: 5 Gebze / Kocaeli",
            "contact_phone": "",
            "created_at": now_iso,
        }
    )

    branch = repo.save_branch(
        {
            "id": REBI_1P_BRANCH_ID,
            "merchant_id": REBI_1P_MERCHANT_ID,
            "name": "Rebi Gebze Merkez Depo",
            "city": "Kocaeli",
            "district": "Gebze",
            "neighborhood": "Hacıhalil",
            "address_text": "Hacıhalil Mah. 1207. Sk. No: 1 İç Kapı No: 5 Gebze / Kocaeli",
            "lat": 40.8027,
            "lng": 29.4307,
            "courier_enabled": True,
            "courier_mode": CourierMode.HYBRID.value,
            "delivery_radius_m": 12000,
            "prep_time_minutes": 15,
            "min_courier_basket_minor": 25000,
            "working_hours": {"mon_sun": "09:00-21:00"},
            "is_accepting_orders": True,
            "cargo_enabled": True,
            "cargo_sender_address_id": "rebi-gebze-01",
            "cargo_cutoff_hour": 16,
            "max_ship_sla_hours": 24,
            "is_active": True,
            "created_at": now_iso,
        }
    )

    brand = repo.save_brand(
        {
            "id": REBI_BRAND_ID,
            "slug": "rebi",
            "name": "Rebi",
            "uts_firm_no": "UTS-A3-BIYOTEKNOLOJI",
            "is_verified": True,
            "requires_auth_letter": True,
            "created_at": now_iso,
        }
    )

    from seed_store_catalog import build_catalog_rows

    rows = build_catalog_rows()
    default_expiry = (date.today() + timedelta(days=540)).isoformat()
    seeded_products = 0

    for row in rows:
        slug = row["slug"]
        pid = str(uuid.uuid5(uuid.NAMESPACE_DNS, f"rebi.catalog.{slug}"))
        ref = row.get("external_ref") or {}
        dose_key = str(ref.get("dose_key") or "")
        prod_type = row.get("product_type") or "other"

        repo.save_catalog_product(
            {
                "id": pid,
                "brand_id": REBI_BRAND_ID,
                "slug": slug,
                "gtin_ean13": None,
                "uts_notification_no": None,
                "name_tr": row.get("name_tr") or slug,
                "name_en": row.get("name_en"),
                "summary_tr": row.get("summary_tr"),
                "summary_en": row.get("summary_en"),
                "description_tr": row.get("description_tr"),
                "description_en": row.get("description_en"),
                "usage_tr": row.get("usage_tr"),
                "usage_en": row.get("usage_en"),
                "inci": row.get("inci") or f"Aqua, {row.get('name_en') or slug}",
                "size_label": row.get("size_label"),
                "product_type": prod_type,
                "step_order": row.get("step_order"),
                "ingredient_ids": row.get("ingredient_ids") or [],
                "images": row.get("images") or [],
                "external_ref": ref,
                "desi": 1.0,
                "weight_grams": 150,
                "temp_sensitive": dose_key in _TEMP_SENSITIVE_DOSES,
                "fragile": prod_type in ("serum", "toner"),
                "hygiene_sealed": True,
                "moderation_status": "approved",
                "created_by_merchant_id": REBI_1P_MERCHANT_ID,
                "sort_order": row.get("sort_order", 100),
                "created_at": now_iso,
            }
        )
        seeded_products += 1

        if with_initial_offers:
            price = row.get("price_minor") or _DEFAULT_PRICE_BY_TYPE.get(prod_type, 44900)
            repo.upsert_offer(
                {
                    "id": str(uuid.uuid5(uuid.NAMESPACE_DNS, f"rebi.offer.1p.{slug}")),
                    "catalog_product_id": pid,
                    "merchant_id": REBI_1P_MERCHANT_ID,
                    "branch_id": REBI_1P_BRANCH_ID,
                    "sku_code": f"REBI-{slug[:24].upper()}",
                    "price_minor": int(price),
                    "compare_at_minor": None,
                    "vat_rate": 20.0,
                    "currency": "TRY",
                    "stock_qty": 100,
                    "reserved_qty": 0,
                    "expiry_date": default_expiry,
                    "batch_lot_no": "REBI-2026-B01",
                    "fulfillment_modes": [FulfillmentType.CARGO.value, FulfillmentType.COURIER.value],
                    "status": "active",
                    "created_at": now_iso,
                }
            )

    return {
        "merchant": merchant,
        "branch": branch,
        "brand": brand,
        "seeded_products": seeded_products,
    }
