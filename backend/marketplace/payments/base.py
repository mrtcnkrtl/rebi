"""
Sağlayıcıdan bağımsız Pazaryeri Ödeme & Havuz (Escrow) Sözleşmesi.

6493 sayılı Kanun gereği tahsilat, havuzda tutma, komisyon ayrıştırma ve alt üye
işyerine dağıtım TCMB lisanslı ödeme kuruluşu (iyzico Pazaryeri / PayTR Pazaryeri)
üzerinden yapılır.
"""

from __future__ import annotations

import os
from dataclasses import dataclass
from typing import Callable, Optional, Protocol


@dataclass(frozen=True)
class SubMerchantPayload:
    merchant_id: str
    legal_name: str
    display_name: str
    sub_merchant_type: str  # PRIVATE_COMPANY | LIMITED_OR_JOINT_STOCK_COMPANY
    tax_no: str
    tax_office: str
    iban: str
    email: str
    phone: str
    address: str


@dataclass(frozen=True)
class SplitBasketItem:
    item_id: str
    name: str
    category: str
    gross_price_minor: int
    sub_merchant_key: Optional[str]  # 1P ürünlerde None olabilir (ana üye işyerinde kalır)
    sub_merchant_price_minor: int


@dataclass(frozen=True)
class CheckoutSessionResult:
    provider: str
    provider_payment_id: str
    checkout_url: str
    item_transaction_ids: dict[str, str]  # sub_order_item_id -> paymentTransactionId
    auto_paid_in_sandbox: bool = False


@dataclass(frozen=True)
class CheckoutRetrieveResult:
    """Ödeme sayfasının sonucu, sağlayıcıya sunucudan sorularak alınır (istemci/bildirim beyanına güvenilmez).

    status: paid | failed | pending (ör. 3D doğrulama sürüyor, sahtekârlık incelemesinde).
    """

    status: str
    paid_minor: int
    currency: str
    basket_id: str
    provider_payment_id: str
    item_transaction_ids: dict[str, str]
    detail: str = ""


@dataclass(frozen=True)
class ApprovalResult:
    ok: bool
    provider_transaction_id: str
    detail: str = ""


@dataclass(frozen=True)
class RefundResult:
    ok: bool
    provider_refund_id: str
    refunded_minor: int
    detail: str = ""


class MarketplacePaymentProvider(Protocol):
    name: str

    def create_sub_merchant(self, payload: SubMerchantPayload) -> str: ...

    def init_checkout(
        self,
        *,
        order_id: str,
        order_no: str,
        user_id: str,
        buyer_name: str,
        buyer_email: str,
        buyer_phone: str,
        buyer_ip: str,
        shipping_address: dict,
        basket_items: list[SplitBasketItem],
        grand_total_minor: int,
        currency: str,
        return_url: str,
    ) -> CheckoutSessionResult: ...

    def retrieve_checkout(self, *, token: str, conversation_id: str) -> CheckoutRetrieveResult: ...

    def approve_item(self, *, provider_transaction_id: str) -> ApprovalResult: ...

    def disapprove_item(self, *, provider_transaction_id: str) -> ApprovalResult: ...

    def refund_item(self, *, provider_transaction_id: str, amount_minor: int, currency: str = "TRY") -> RefundResult: ...

    def verify_webhook(self, raw_body: bytes, signature: str) -> bool: ...


_REGISTRY: dict[str, Callable[[], MarketplacePaymentProvider]] = {}


def register_payment_provider(name: str, factory: Callable[[], MarketplacePaymentProvider]) -> None:
    _REGISTRY[name.strip().lower()] = factory


class PaymentProviderUnavailable(RuntimeError):
    """Ödeme sağlayıcısı yapılandırılmamış ya da bu ortamda kullanılamaz (uçlar 503 döner)."""


def get_payment_provider(name: Optional[str] = None) -> MarketplacePaymentProvider:
    from marketplace.config import mock_payments_allowed

    chosen = (name or os.getenv("MARKETPLACE_PAYMENT_PROVIDER") or "").strip().lower()
    if not chosen:
        if not mock_payments_allowed():
            raise PaymentProviderUnavailable("Pazaryeri ödeme sağlayıcısı yapılandırılmamış.")
        chosen = "mock"
    if chosen == "mock" and not mock_payments_allowed():
        raise PaymentProviderUnavailable("Sahte ödeme sağlayıcısı yalnız geliştirme ortamında kullanılabilir.")
    factory = _REGISTRY.get(chosen)
    if factory is None:
        raise PaymentProviderUnavailable(f"Bilinmeyen pazaryeri ödeme sağlayıcısı: {chosen}")
    return factory()
