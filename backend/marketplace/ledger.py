"""
Append-Only Çift Taraflı Muhasebe Defteri (Double-Entry Ledger).

Her mali olay (satış tahsilatı, havuz serbest bırakma, satıcı hak ediş aktarımı, tam/kısmi iade)
tek bir `journal_id` altında dengeli (`SUM(debit) == SUM(credit)`) satırlar üretir.
Mevcut kayıtlar asla silinmez veya değiştirilmez; iptal/iade için ters yevmiye yazılır.
"""

from __future__ import annotations

import uuid
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Iterable, Optional

from marketplace.commission import ItemFinancialBreakdown


@dataclass(frozen=True)
class LedgerEntry:
    id: str
    journal_id: str
    sub_order_id: str
    merchant_id: str
    account_code: str
    direction: str  # "debit" | "credit"
    amount_minor: int
    currency: str
    description: str
    created_at: str


@dataclass(frozen=True)
class JournalBatch:
    journal_id: str
    entries: list[LedgerEntry] = field(default_factory=list)

    def assert_balanced(self) -> None:
        debit_total = sum(e.amount_minor for e in self.entries if e.direction == "debit")
        credit_total = sum(e.amount_minor for e in self.entries if e.direction == "credit")
        if debit_total <= 0 or debit_total != credit_total:
            raise ValueError(
                f"Yevmiye dengesiz (journal={self.journal_id}): borç={debit_total}, alacak={credit_total}"
            )


def _line(
    *,
    journal_id: str,
    sub_order_id: str,
    merchant_id: str,
    account_code: str,
    direction: str,
    amount_minor: int,
    currency: str,
    description: str,
    created_at: str,
) -> Optional[LedgerEntry]:
    if amount_minor <= 0:
        return None
    return LedgerEntry(
        id=str(uuid.uuid4()),
        journal_id=journal_id,
        sub_order_id=sub_order_id,
        merchant_id=merchant_id,
        account_code=account_code,
        direction=direction,
        amount_minor=int(amount_minor),
        currency=currency,
        description=description,
        created_at=created_at,
    )


def build_sale_journal(
    *,
    sub_order_id: str,
    merchant_id: str,
    items: list[ItemFinancialBreakdown],
    buyer_delivery_fee_minor: int = 0,
    currency: str = "TRY",
) -> JournalBatch:
    """
    Ödeme başarılı olduğunda alt sipariş için dengeli çift taraflı yevmiye üretir.

    3P Satış:
      DEBIT  buyer_clearing               = ürün brüt + alıcı teslimat bedeli
      CREDIT platform_commission_rev      = net komisyon
      CREDIT platform_vat_payable         = komisyon KDV (%20)
      CREDIT withholding_tax_payable      = %1 e-ticaret stopajı (9284 CB Kararı)
      CREDIT logistics_clearing           = alıcı teslimat bedeli + satıcı lojistik payı
      CREDIT merchant_escrow_payable      = satıcı net hak edişi (havuzda)

    1P Satış (Rebi Resmi Mağazası):
      DEBIT  buyer_clearing               = ürün brüt + alıcı teslimat bedeli
      CREDIT first_party_revenue          = ürün KDV hariç satış geliri
      CREDIT first_party_vat_payable      = ürün KDV
      CREDIT logistics_clearing           = alıcı teslimat bedeli
    """
    journal_id = str(uuid.uuid4())
    now_iso = datetime.now(timezone.utc).isoformat()
    entries: list[LedgerEntry] = []

    gross_items = sum(i.line_gross_minor for i in items)
    total_buyer_paid = gross_items + max(0, buyer_delivery_fee_minor)
    is_1p = all(i.is_first_party for i in items)

    def add(account: str, direction: str, amount: int, desc: str) -> None:
        entry = _line(
            journal_id=journal_id,
            sub_order_id=sub_order_id,
            merchant_id=merchant_id,
            account_code=account,
            direction=direction,
            amount_minor=amount,
            currency=currency,
            description=desc,
            created_at=now_iso,
        )
        if entry:
            entries.append(entry)

    add("buyer_clearing", "debit", total_buyer_paid, "Alıcı tahsilatı (ödeme havuzu)")

    if is_1p:
        net_rev = sum(i.line_net_excl_vat_minor for i in items)
        vat_1p = sum(i.line_product_vat_minor for i in items)
        add("first_party_revenue", "credit", net_rev, "Rebi 1P ürün satış geliri (KDV hariç)")
        add("first_party_vat_payable", "credit", vat_1p, "Rebi 1P ürün KDV")
        add("logistics_clearing", "credit", buyer_delivery_fee_minor, "Alıcı teslimat/kargo tahsilatı")
    else:
        comm_net = sum(i.commission_net_minor for i in items)
        comm_vat = sum(i.commission_vat_minor for i in items)
        withholding = sum(i.withholding_tax_minor for i in items)
        merchant_logistics = sum(i.merchant_delivery_share_minor for i in items)
        escrow_payable = sum(i.sub_merchant_payout_minor for i in items)

        add("platform_commission_rev", "credit", comm_net, "Pazaryeri net komisyon geliri")
        add("platform_vat_payable", "credit", comm_vat, "Komisyon KDV (%20)")
        add("withholding_tax_payable", "credit", withholding, "%1 e-ticaret stopajı (9284 CB Kararı)")
        add(
            "logistics_clearing",
            "credit",
            buyer_delivery_fee_minor + merchant_logistics,
            "Anlaşmalı kargo / kurye lojistik hesabı",
        )
        add("merchant_escrow_payable", "credit", escrow_payable, "Satıcı havuz hak edişi (onay bekliyor)")

    batch = JournalBatch(journal_id=journal_id, entries=entries)
    batch.assert_balanced()
    return batch


def build_escrow_release_journal(
    *,
    sub_order_id: str,
    merchant_id: str,
    amount_minor: int,
    currency: str = "TRY",
) -> JournalBatch:
    """Alıcı onayı veya escrow süresi dolduğunda havuzdaki hak edişi serbest bakiyeye geçirir."""
    journal_id = str(uuid.uuid4())
    now_iso = datetime.now(timezone.utc).isoformat()
    entries = [
        e
        for e in (
            _line(
                journal_id=journal_id,
                sub_order_id=sub_order_id,
                merchant_id=merchant_id,
                account_code="merchant_escrow_payable",
                direction="debit",
                amount_minor=amount_minor,
                currency=currency,
                description="Escrow onayı — havuzdan çıkış",
                created_at=now_iso,
            ),
            _line(
                journal_id=journal_id,
                sub_order_id=sub_order_id,
                merchant_id=merchant_id,
                account_code="merchant_available_balance",
                direction="credit",
                amount_minor=amount_minor,
                currency=currency,
                description="Satıcı serbest hak ediş bakiyesi",
                created_at=now_iso,
            ),
        )
        if e
    ]
    batch = JournalBatch(journal_id=journal_id, entries=entries)
    batch.assert_balanced()
    return batch


def build_refund_journal(
    *,
    sub_order_id: str,
    merchant_id: str,
    items: list[ItemFinancialBreakdown],
    refund_buyer_delivery_minor: int = 0,
    already_released_from_escrow: bool = False,
    currency: str = "TRY",
) -> JournalBatch:
    """Tam veya kısmi iade durumunda satış yevmiyesinin kuruşu kuruşuna ters kaydını üretir."""
    journal_id = str(uuid.uuid4())
    now_iso = datetime.now(timezone.utc).isoformat()
    entries: list[LedgerEntry] = []

    gross_items = sum(i.line_gross_minor for i in items)
    total_refund = gross_items + max(0, refund_buyer_delivery_minor)
    is_1p = all(i.is_first_party for i in items)

    def add(account: str, direction: str, amount: int, desc: str) -> None:
        entry = _line(
            journal_id=journal_id,
            sub_order_id=sub_order_id,
            merchant_id=merchant_id,
            account_code=account,
            direction=direction,
            amount_minor=amount,
            currency=currency,
            description=desc,
            created_at=now_iso,
        )
        if entry:
            entries.append(entry)

    add("refund_clearing", "credit", total_refund, "Alıcıya kart iadesi")

    if is_1p:
        add("first_party_revenue", "debit", sum(i.line_net_excl_vat_minor for i in items), "1P satış iade ters kaydı")
        add("first_party_vat_payable", "debit", sum(i.line_product_vat_minor for i in items), "1P KDV iade ters kaydı")
        add("logistics_clearing", "debit", refund_buyer_delivery_minor, "Teslimat ücreti iadesi")
    else:
        add("platform_commission_rev", "debit", sum(i.commission_net_minor for i in items), "Komisyon iade ters kaydı")
        add("platform_vat_payable", "debit", sum(i.commission_vat_minor for i in items), "Komisyon KDV ters kaydı")
        add("withholding_tax_payable", "debit", sum(i.withholding_tax_minor for i in items), "%1 stopaj iade ters kaydı")
        add(
            "logistics_clearing",
            "debit",
            refund_buyer_delivery_minor + sum(i.merchant_delivery_share_minor for i in items),
            "Lojistik iade ters kaydı",
        )
        merchant_account = "merchant_available_balance" if already_released_from_escrow else "merchant_escrow_payable"
        add(
            merchant_account,
            "debit",
            sum(i.sub_merchant_payout_minor for i in items),
            "İade nedeniyle satıcı bakiyesinden ters kayıt",
        )

    batch = JournalBatch(journal_id=journal_id, entries=entries)
    batch.assert_balanced()
    return batch


def summarize_merchant_ledger(entries: Iterable[LedgerEntry], merchant_id: str) -> dict:
    """Satıcının havuzdaki, serbest ve ödenmiş bakiyesiyle kesilen komisyon/stopaj özetini döndürür."""
    escrow_credit = escrow_debit = 0
    avail_credit = avail_debit = 0
    commission_net = commission_vat = 0
    withholding_tax = 0
    first_party_rev = 0

    for e in entries:
        if e.merchant_id != merchant_id:
            continue
        sign = 1 if e.direction == "credit" else -1
        if e.account_code == "merchant_escrow_payable":
            if e.direction == "credit":
                escrow_credit += e.amount_minor
            else:
                escrow_debit += e.amount_minor
        elif e.account_code == "merchant_available_balance":
            if e.direction == "credit":
                avail_credit += e.amount_minor
            else:
                avail_debit += e.amount_minor
        elif e.account_code == "platform_commission_rev":
            commission_net += sign * e.amount_minor
        elif e.account_code == "platform_vat_payable":
            commission_vat += sign * e.amount_minor
        elif e.account_code == "withholding_tax_payable":
            withholding_tax += sign * e.amount_minor
        elif e.account_code == "first_party_revenue":
            first_party_rev += sign * e.amount_minor

    return {
        "merchant_id": merchant_id,
        "escrow_balance_minor": escrow_credit - escrow_debit,
        "available_balance_minor": avail_credit - avail_debit,
        "commission_net_minor": commission_net,
        "commission_vat_minor": commission_vat,
        "commission_total_minor": commission_net + commission_vat,
        "withholding_tax_minor": withholding_tax,
        "first_party_revenue_minor": first_party_rev,
    }


def summarize_platform_withholding_report(entries: Iterable[LedgerEntry]) -> dict:
    """A3 Biyoteknoloji A.Ş. Muhtasar beyannamesi için satıcı bazlı %1 e-ticaret stopaj raporu."""
    by_merchant: dict[str, int] = {}
    for e in entries:
        if e.account_code != "withholding_tax_payable":
            continue
        delta = e.amount_minor if e.direction == "credit" else -e.amount_minor
        by_merchant[e.merchant_id] = by_merchant.get(e.merchant_id, 0) + delta
    rows = [
        {"merchant_id": mid, "withholding_tax_minor": amt}
        for mid, amt in sorted(by_merchant.items())
        if amt != 0
    ]
    return {
        "total_withholding_tax_minor": sum(r["withholding_tax_minor"] for r in rows),
        "merchants": rows,
    }
