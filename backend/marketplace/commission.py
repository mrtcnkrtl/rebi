"""
Dinamik Komisyon, KDV ve %1 E-Ticaret Stopajı Hesaplama Motoru.

Tüm tutarlar tamsayı kuruş (`minor`, 1 TL = 100 kuruş) cinsinden hesaplanır; kayan nokta
yuvarlama kayması yoktur.

Yasal dayanaklar:
  - 7524 sayılı Kanun & 9284 sayılı Cumhurbaşkanı Kararı (1 Ocak 2025 yürürlük, 2026 güncel):
    Elektronik ticaret aracı hizmet sağlayıcıları (ETAHS), gerçek usulde vergiye tabi satıcılara
    yapılan ödemelerde KDV hariç brüt satış bedeli üzerinden %1 gelir/kurumlar vergisi tevkifatı
    (stopaj) keser. Komisyon ve kargo bedeli stopaj matrahından düşülmez.
  - Platform komisyonu: `commission_rules` tablosundan öncelik sırasıyla seçilir (KDV dahil %20).
  - 1P (Rebi Resmi Mağazası): Komisyon 0, aracı stopajı 0.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timezone
from decimal import Decimal, ROUND_HALF_UP
from typing import Optional

from marketplace.models import FulfillmentType, TaxRegime

DEFAULT_COMMISSION_RATE_BPS = 1500  # %15.00 (KDV dahil)
PLATFORM_COMMISSION_VAT_RATE = Decimal("20.00")
ECOMMERCE_WITHHOLDING_BPS = 100  # %1.00 (9284 s. CB Kararı)


def _round_half_up(value: Decimal) -> int:
    return int(value.quantize(Decimal("1"), rounding=ROUND_HALF_UP))


@dataclass(frozen=True)
class CommissionRule:
    id: str
    name: str
    priority: int
    rate_bps: int
    fixed_fee_minor: int = 0
    merchant_id: Optional[str] = None
    brand_id: Optional[str] = None
    product_type: Optional[str] = None
    fulfillment_type: Optional[str] = None
    effective_from: Optional[datetime] = None
    effective_to: Optional[datetime] = None
    is_active: bool = True


@dataclass(frozen=True)
class ItemFinancialBreakdown:
    quantity: int
    unit_price_minor: int
    line_gross_minor: int
    vat_rate: Decimal
    line_net_excl_vat_minor: int
    line_product_vat_minor: int
    commission_rule_name: str
    commission_rate_bps: int
    commission_gross_minor: int
    commission_net_minor: int
    commission_vat_minor: int
    withholding_tax_minor: int
    merchant_delivery_share_minor: int
    sub_merchant_payout_minor: int
    is_first_party: bool


def select_commission_rule(
    rules: list[CommissionRule],
    *,
    merchant_id: str,
    brand_id: Optional[str],
    product_type: str,
    fulfillment_type: FulfillmentType | str,
    now: Optional[datetime] = None,
) -> CommissionRule:
    """
    Öncelik sırasına (`priority` küçük olan daha yüksek öncelikli) göre en uygun aktif kuralı seçer.
    Kuralda belirli bir alan None ise joker (tümü) sayılır.
    """
    ref = now or datetime.now(timezone.utc)
    ft = fulfillment_type.value if isinstance(fulfillment_type, FulfillmentType) else str(fulfillment_type)
    pt = str(product_type or "other").strip().lower()

    candidates: list[CommissionRule] = []
    for r in rules or []:
        if not r.is_active:
            continue
        if r.effective_from and r.effective_from > ref:
            continue
        if r.effective_to and r.effective_to < ref:
            continue
        if r.merchant_id and r.merchant_id != merchant_id:
            continue
        if r.brand_id and r.brand_id != brand_id:
            continue
        if r.product_type and r.product_type.lower() != pt:
            continue
        if r.fulfillment_type and r.fulfillment_type.lower() != ft:
            continue
        candidates.append(r)

    if not candidates:
        return CommissionRule(
            id="default-global",
            name="Varsayılan 3P Kozmetik Komisyonu (%15)",
            priority=9999,
            rate_bps=DEFAULT_COMMISSION_RATE_BPS,
            fixed_fee_minor=0,
        )

    candidates.sort(key=lambda r: (r.priority, r.id))
    return candidates[0]


def calculate_item_financials(
    *,
    unit_price_minor: int,
    quantity: int,
    vat_rate: float | Decimal,
    tax_regime: TaxRegime | str,
    is_first_party: bool,
    rule: Optional[CommissionRule] = None,
    merchant_delivery_share_minor: int = 0,
) -> ItemFinancialBreakdown:
    """
    Tek bir sipariş satırı için kuruşu kuruşuna finans kırılımı hesaplar:
      - KDV hariç satış matrahı
      - Komisyon (KDV dahil + net + %20 KDV)
      - %1 E-ticaret stopajı (9284 CB Kararı — KDV hariç brüt satış bedeli × %1)
      - Satıcıya iyzico üzerinden aktarılacak net hak ediş (`subMerchantPrice`)
    """
    if unit_price_minor <= 0 or quantity <= 0:
        raise ValueError("Birim fiyat ve adet pozitif olmalıdır.")
    if merchant_delivery_share_minor < 0:
        raise ValueError("Lojistik payı negatif olamaz.")

    vat_dec = Decimal(str(vat_rate if vat_rate is not None else 20))
    line_gross = int(unit_price_minor) * int(quantity)
    # KDV hariç matrah: brüt / (1 + KDV/100)
    divisor = Decimal("1") + (vat_dec / Decimal("100"))
    line_net_excl_vat = _round_half_up(Decimal(line_gross) / divisor)
    line_product_vat = line_gross - line_net_excl_vat

    regime = tax_regime.value if isinstance(tax_regime, TaxRegime) else str(tax_regime)

    if is_first_party or regime == TaxRegime.FIRST_PARTY.value:
        return ItemFinancialBreakdown(
            quantity=quantity,
            unit_price_minor=unit_price_minor,
            line_gross_minor=line_gross,
            vat_rate=vat_dec,
            line_net_excl_vat_minor=line_net_excl_vat,
            line_product_vat_minor=line_product_vat,
            commission_rule_name="Rebi 1P Resmi Mağaza (%0)",
            commission_rate_bps=0,
            commission_gross_minor=0,
            commission_net_minor=0,
            commission_vat_minor=0,
            withholding_tax_minor=0,
            merchant_delivery_share_minor=merchant_delivery_share_minor,
            sub_merchant_payout_minor=max(0, line_gross - merchant_delivery_share_minor),
            is_first_party=True,
        )

    eff_rule = rule or CommissionRule(
        id="default-global",
        name="Varsayılan 3P Kozmetik Komisyonu (%15)",
        priority=9999,
        rate_bps=DEFAULT_COMMISSION_RATE_BPS,
        fixed_fee_minor=0,
    )

    # Komisyon KDV dahil hesaplanır ve net + %20 KDV olarak ayrıştırılır.
    pct_commission = _round_half_up(Decimal(line_gross) * Decimal(eff_rule.rate_bps) / Decimal("10000"))
    commission_gross = pct_commission + (eff_rule.fixed_fee_minor * quantity)
    comm_divisor = Decimal("1") + (PLATFORM_COMMISSION_VAT_RATE / Decimal("100"))
    commission_net = _round_half_up(Decimal(commission_gross) / comm_divisor)
    commission_vat = commission_gross - commission_net

    # %1 E-Ticaret Stopajı: yalnızca gerçek usul (real_usulu) vergi mükelleflerinde,
    # KDV hariç brüt satış bedeli üzerinden (komisyon ve kargo düşülmeden) hesaplanır.
    if regime == TaxRegime.REAL_USULU.value:
        withholding_tax = _round_half_up(Decimal(line_net_excl_vat) * Decimal(ECOMMERCE_WITHHOLDING_BPS) / Decimal("10000"))
    else:
        withholding_tax = 0

    total_deductions = commission_gross + withholding_tax + merchant_delivery_share_minor
    sub_merchant_payout = line_gross - total_deductions
    if sub_merchant_payout < 0:
        raise ValueError(
            f"Satıcı kesintileri ({total_deductions} kuruş) ürün tutarını ({line_gross} kuruş) aşıyor."
        )

    return ItemFinancialBreakdown(
        quantity=quantity,
        unit_price_minor=unit_price_minor,
        line_gross_minor=line_gross,
        vat_rate=vat_dec,
        line_net_excl_vat_minor=line_net_excl_vat,
        line_product_vat_minor=line_product_vat,
        commission_rule_name=eff_rule.name,
        commission_rate_bps=eff_rule.rate_bps,
        commission_gross_minor=commission_gross,
        commission_net_minor=commission_net,
        commission_vat_minor=commission_vat,
        withholding_tax_minor=withholding_tax,
        merchant_delivery_share_minor=merchant_delivery_share_minor,
        sub_merchant_payout_minor=sub_merchant_payout,
        is_first_party=False,
    )
