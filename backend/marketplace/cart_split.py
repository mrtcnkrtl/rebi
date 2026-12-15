"""
Çoklu Satıcılı Sepet Bölme (Split-Basket) ve Teslimat Fiyatlama Motoru.

Tek sepetteki ürünleri `(merchant_id, branch_id, fulfillment_type)` ekseninde bağımsız
alt sipariş gruplarına (sub-orders) ayırır:
  - Aynı sepette Hızlı Kurye (35–50 dk) + Rebi 1P Kargo + 3P Marka Kargo bir arada alınabilir.
  - Her alt sipariş için stok, SKT, şube açık/kapalı durumu, kurye menzili, minimum sepet
    tutarı, Rebi Plus kargo/kurye avantajı, ısı hassasiyeti (hava sıcaklığı ≥ 28°C → termal
    paket uyarısı) ve kuruş bazlı komisyon + %1 stopaj kırılımı hesaplanır.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import date
from typing import Any, Optional

from marketplace.buybox import evaluate_courier_eligibility
from marketplace.commission import (
    CommissionRule,
    ItemFinancialBreakdown,
    calculate_item_financials,
    select_commission_rule,
)
from marketplace.compliance import validate_offer_expiry
from marketplace.models import FulfillmentType, KycStatus, MarketplaceCartLineInput

# Varsayılan teslimat baremleri (kuruş cinsinden: 100 = 1 TL)
DEFAULT_CARGO_BUYER_FEE_MINOR = 5990        # ₺59,90
FREE_CARGO_THRESHOLD_MINOR = 75000          # ₺750,00 üzeri kargo alıcıya ücretsiz
MERCHANT_CARGO_CONTRACT_COST_MINOR = 5500   # ₺55,00 anlaşmalı kargo maliyeti

DEFAULT_COURIER_BASE_FEE_MINOR = 4990       # ₺49,90 taban kurye ücreti
DEFAULT_COURIER_PER_KM_MINOR = 600          # km başı ₺6,00
REBI_PLUS_COURIER_DISCOUNT_MINOR = 2000     # Rebi Plus üyelerine ₺20 kurye indirimi
MERCHANT_COURIER_SHARE_BPS = 2500           # Kurye maliyetinin %25'i (veya bareme göre) satıcı katkısı

HEAT_PROTECTION_TEMP_C = 28.0


@dataclass
class SplitSubOrderQuote:
    group_key: str
    merchant_id: str
    merchant_name: str
    is_first_party: bool
    tax_regime: str
    sub_merchant_key: Optional[str]
    branch_id: str
    branch_name: str
    fulfillment_type: str
    distance_m: Optional[int]
    eta_minutes: Optional[int]
    requires_thermal_packaging: bool
    requires_fragile_packaging: bool
    items: list[dict[str, Any]]
    financials: list[ItemFinancialBreakdown]
    items_subtotal_minor: int
    delivery_fee_buyer_minor: int
    delivery_fee_merchant_minor: int
    commission_total_minor: int
    commission_vat_minor: int
    withholding_tax_minor: int
    merchant_net_payout_minor: int


def _courier_fee_minor(distance_m: Optional[int], is_rebi_plus: bool) -> int:
    km = max(1, int((distance_m or 2000) / 1000))
    raw = DEFAULT_COURIER_BASE_FEE_MINOR + max(0, km - 2) * DEFAULT_COURIER_PER_KM_MINOR
    if is_rebi_plus:
        raw = max(1990, raw - REBI_PLUS_COURIER_DISCOUNT_MINOR)
    return int(raw)


def _allocate_proportionally(total_minor: int, weights: list[int]) -> list[int]:
    """Bir toplamı (ör. satıcı lojistik payı) satır ağırlıklarına kuruş kaybı olmadan dağıtır."""
    if total_minor <= 0 or not weights:
        return [0 for _ in weights]
    sum_w = sum(weights)
    if sum_w <= 0:
        return [0 for _ in weights]
    shares = [int(total_minor * w // sum_w) for w in weights]
    remainder = total_minor - sum(shares)
    for idx in range(remainder):
        shares[idx % len(shares)] += 1
    return shares


def quote_split_cart(
    *,
    lines: list[MarketplaceCartLineInput],
    offers_by_id: dict[str, dict],
    products_by_id: dict[str, dict],
    merchants_by_id: dict[str, dict],
    branches_by_id: dict[str, dict],
    commission_rules: list[CommissionRule],
    buyer_lat: Optional[float] = None,
    buyer_lng: Optional[float] = None,
    ambient_temp_c: Optional[float] = None,
    is_rebi_plus: bool = False,
    today: Optional[date] = None,
) -> dict[str, Any]:
    """
    Sepeti satıcı × şube × teslimat tipi bazında alt siparişlere böler ve doğrular.
    Satın alınamayan veya teslimat koşulunu sağlamayan satırlar `unavailable` içinde gerekçesiyle döner.
    """
    ref_today = today or date.today()
    unavailable: list[dict[str, Any]] = []

    # Aynı (offer_id, fulfillment_type) tekrarları birleştirilir
    merged: dict[tuple[str, str], int] = {}
    for line in lines:
        key = (line.offer_id, line.fulfillment_type.value)
        merged[key] = min(20, merged.get(key, 0) + int(line.quantity))

    # Grup anahtarı: (merchant_id, branch_id, fulfillment_type)
    buckets: dict[tuple[str, str, str], list[dict[str, Any]]] = {}
    bucket_meta: dict[tuple[str, str, str], dict[str, Any]] = {}

    for (offer_id, fulfillment_type), qty in merged.items():
        offer = offers_by_id.get(offer_id)
        if not offer or offer.get("status") != "active":
            unavailable.append({"offer_id": offer_id, "reason": "Teklif bulunamadı veya satışa kapalı."})
            continue

        product = products_by_id.get(offer.get("catalog_product_id") or "")
        merchant = merchants_by_id.get(offer.get("merchant_id") or "")
        branch = branches_by_id.get(offer.get("branch_id") or "")

        if not product or product.get("moderation_status") != "approved":
            unavailable.append({"offer_id": offer_id, "reason": "Ürün katalog onayından geçmemiş."})
            continue
        if not merchant or merchant.get("kyc_status") != KycStatus.APPROVED.value:
            unavailable.append({"offer_id": offer_id, "reason": "Satıcı aktif değil."})
            continue
        if not branch or not branch.get("is_active", True):
            unavailable.append({"offer_id": offer_id, "reason": "Satıcı şubesi aktif değil."})
            continue

        avail_stock = max(0, int(offer.get("stock_qty") or 0) - int(offer.get("reserved_qty") or 0))
        if avail_stock < qty:
            unavailable.append(
                {
                    "offer_id": offer_id,
                    "reason": f"Yetersiz stok (mevcut: {avail_stock}, istenen: {qty}).",
                }
            )
            continue

        exp_raw = offer.get("expiry_date")
        exp_date = date.fromisoformat(exp_raw[:10]) if isinstance(exp_raw, str) and len(exp_raw) >= 10 else exp_raw
        if isinstance(exp_date, date) and not validate_offer_expiry(exp_date, today=ref_today).ok:
            unavailable.append({"offer_id": offer_id, "reason": "Ürünün raf ömrü (SKT) satış standardının altında."})
            continue

        distance_m = None
        eta_minutes = None
        if fulfillment_type == FulfillmentType.COURIER.value:
            ok_c, distance_m, eta_minutes, err_c = evaluate_courier_eligibility(
                offer=offer,
                branch=branch,
                buyer_lat=buyer_lat,
                buyer_lng=buyer_lng,
            )
            if not ok_c:
                unavailable.append({"offer_id": offer_id, "reason": err_c or "Hızlı kurye uygun değil."})
                continue
        else:
            if FulfillmentType.CARGO.value not in (offer.get("fulfillment_modes") or []) or not branch.get("cargo_enabled", True):
                unavailable.append({"offer_id": offer_id, "reason": "Bu teklif kargo gönderimine açık değil."})
                continue

        gkey = (merchant["id"], branch["id"], fulfillment_type)
        buckets.setdefault(gkey, []).append(
            {
                "offer": offer,
                "product": product,
                "quantity": qty,
            }
        )
        bucket_meta[gkey] = {
            "merchant": merchant,
            "branch": branch,
            "distance_m": distance_m,
            "eta_minutes": eta_minutes,
        }

    sub_order_quotes: list[SplitSubOrderQuote] = []

    for gkey, entries in buckets.items():
        merchant_id, branch_id, fulfillment_type = gkey
        meta = bucket_meta[gkey]
        merchant = meta["merchant"]
        branch = meta["branch"]

        raw_subtotal = sum(int(e["offer"]["price_minor"]) * int(e["quantity"]) for e in entries)

        # Hızlı kurye minimum sepet kontrolü
        if fulfillment_type == FulfillmentType.COURIER.value:
            min_basket = int(branch.get("min_courier_basket_minor") or 0)
            if raw_subtotal < min_basket:
                for e in entries:
                    unavailable.append(
                        {
                            "offer_id": e["offer"]["id"],
                            "reason": f"{branch.get('name')} hızlı kurye minimum sepet tutarı ₺{min_basket / 100:.2f}.",
                        }
                    )
                continue

        # Teslimat bedeli & satıcı lojistik katkısı
        is_1p = bool(merchant.get("is_first_party"))
        if fulfillment_type == FulfillmentType.COURIER.value:
            total_courier_cost = _courier_fee_minor(meta["distance_m"], is_rebi_plus=is_rebi_plus)
            if is_1p:
                buyer_delivery = 0 if (is_rebi_plus and raw_subtotal >= FREE_CARGO_THRESHOLD_MINOR) else total_courier_cost
                merchant_delivery = 0
            else:
                merchant_delivery = int(round(total_courier_cost * MERCHANT_COURIER_SHARE_BPS / 10000))
                buyer_delivery = max(0, total_courier_cost - merchant_delivery)
        else:
            free_for_buyer = is_rebi_plus or raw_subtotal >= FREE_CARGO_THRESHOLD_MINOR
            if is_1p:
                buyer_delivery = 0 if free_for_buyer else DEFAULT_CARGO_BUYER_FEE_MINOR
                merchant_delivery = 0
            else:
                buyer_delivery = 0 if free_for_buyer else DEFAULT_CARGO_BUYER_FEE_MINOR
                # Alıcıya ücretsiz kargoda anlaşmalı kargo bedeli satıcı hak edişinden düşülür
                merchant_delivery = MERCHANT_CARGO_CONTRACT_COST_MINOR if free_for_buyer else 0

        line_weights = [int(e["offer"]["price_minor"]) * int(e["quantity"]) for e in entries]
        delivery_shares = _allocate_proportionally(merchant_delivery, line_weights)

        quote_items: list[dict[str, Any]] = []
        financials: list[ItemFinancialBreakdown] = []

        for e, m_deliv_share in zip(entries, delivery_shares):
            offer = e["offer"]
            product = e["product"]
            qty = int(e["quantity"])
            rule = select_commission_rule(
                commission_rules,
                merchant_id=merchant_id,
                brand_id=product.get("brand_id"),
                product_type=str(product.get("product_type") or "other"),
                fulfillment_type=fulfillment_type,
            )
            fin = calculate_item_financials(
                unit_price_minor=int(offer["price_minor"]),
                quantity=qty,
                vat_rate=float(offer.get("vat_rate") or 20.0),
                tax_regime=str(merchant.get("tax_regime") or "real_usulu"),
                is_first_party=is_1p,
                rule=rule,
                merchant_delivery_share_minor=m_deliv_share,
            )
            financials.append(fin)
            quote_items.append(
                {
                    "offer_id": offer["id"],
                    "catalog_product_id": product["id"],
                    "slug": product["slug"],
                    "name_tr": product["name_tr"],
                    "size_label": product.get("size_label"),
                    "gtin_ean13": product.get("gtin_ean13"),
                    "uts_notification_no": product.get("uts_notification_no"),
                    "expiry_date": offer.get("expiry_date"),
                    "batch_lot_no": offer.get("batch_lot_no"),
                    "quantity": qty,
                    "unit_price_minor": fin.unit_price_minor,
                    "line_gross_minor": fin.line_gross_minor,
                    "vat_rate": float(fin.vat_rate),
                    "line_net_excl_vat_minor": fin.line_net_excl_vat_minor,
                    "commission_rate_bps": fin.commission_rate_bps,
                    "commission_minor": fin.commission_gross_minor,
                    "withholding_tax_minor": fin.withholding_tax_minor,
                    "sub_merchant_payout_minor": fin.sub_merchant_payout_minor,
                    "temp_sensitive": bool(product.get("temp_sensitive")),
                    "fragile": bool(product.get("fragile", True)),
                }
            )

        requires_thermal = any(bool(e["product"].get("temp_sensitive")) for e in entries) and (
            ambient_temp_c is None or float(ambient_temp_c) >= HEAT_PROTECTION_TEMP_C
        )
        requires_fragile = any(bool(e["product"].get("fragile", True)) for e in entries)

        sub_order_quotes.append(
            SplitSubOrderQuote(
                group_key=f"{merchant_id}:{branch_id}:{fulfillment_type}",
                merchant_id=merchant_id,
                merchant_name=str(merchant.get("display_name") or ""),
                is_first_party=is_1p,
                tax_regime=str(merchant.get("tax_regime") or "real_usulu"),
                sub_merchant_key=merchant.get("sub_merchant_key"),
                branch_id=branch_id,
                branch_name=str(branch.get("name") or ""),
                fulfillment_type=fulfillment_type,
                distance_m=meta["distance_m"],
                eta_minutes=meta["eta_minutes"],
                requires_thermal_packaging=requires_thermal,
                requires_fragile_packaging=requires_fragile,
                items=quote_items,
                financials=financials,
                items_subtotal_minor=raw_subtotal,
                delivery_fee_buyer_minor=buyer_delivery,
                delivery_fee_merchant_minor=merchant_delivery,
                commission_total_minor=sum(f.commission_gross_minor for f in financials),
                commission_vat_minor=sum(f.commission_vat_minor for f in financials),
                withholding_tax_minor=sum(f.withholding_tax_minor for f in financials),
                merchant_net_payout_minor=sum(f.sub_merchant_payout_minor for f in financials),
            )
        )

    items_subtotal = sum(s.items_subtotal_minor for s in sub_order_quotes)
    delivery_total = sum(s.delivery_fee_buyer_minor for s in sub_order_quotes)

    return {
        "sub_orders": sub_order_quotes,
        "unavailable": unavailable,
        "items_subtotal_minor": items_subtotal,
        "delivery_total_minor": delivery_total,
        "grand_total_minor": items_subtotal + delivery_total,
        "currency": "TRY",
    }
