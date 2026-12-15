"""Geliştirme ve test ortamları için tam işlevli Mock Pazaryeri Ödeme & Havuz Adaptörü."""

from __future__ import annotations

import hashlib
import hmac
import os
import secrets
import uuid

from marketplace.payments.base import (
    ApprovalResult,
    CheckoutRetrieveResult,
    CheckoutSessionResult,
    RefundResult,
    SplitBasketItem,
    SubMerchantPayload,
)


# Depo herkese açık: sabit bir varsayılan anahtar herkesin geçerli imza üretmesine yol açar.
_PROCESS_SECRET = secrets.token_hex(32)
# Açılan sahte ödeme oturumları: token -> (sepet no, tutar, para birimi, kalem işlem kimlikleri).
_SESSIONS: dict[str, tuple[str, int, str, dict[str, str]]] = {}


class MockMarketplacePaymentProvider:
    name = "mock"

    def __init__(self) -> None:
        self._webhook_secret = os.getenv("MARKETPLACE_MOCK_WEBHOOK_SECRET", "").strip() or _PROCESS_SECRET

    def create_sub_merchant(self, payload: SubMerchantPayload) -> str:
        short = hashlib.sha256(f"{payload.merchant_id}:{payload.tax_no}".encode("utf-8")).hexdigest()[:16]
        return f"mock_sm_{short}"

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
    ) -> CheckoutSessionResult:
        payment_id = f"mock_pay_{uuid.uuid4().hex[:16]}"
        tx_map = {item.item_id: f"mock_tx_{uuid.uuid4().hex[:12]}" for item in basket_items}
        api_base = os.getenv("MARKETPLACE_PUBLIC_API_URL", "").strip().rstrip("/")
        if api_base:
            # Geliştirmede iyzico sayfası yerine: ödeme anında "tamamlandı" sayılır, gerçek dönüş akışı işler.
            checkout_url = f"{api_base}/marketplace/dev/mock-pay?token={payment_id}"
        else:
            sep = "&" if "?" in return_url else "?"
            checkout_url = f"{return_url}{sep}mock_payment_id={payment_id}&order_no={order_no}"
        _SESSIONS[payment_id] = (order_no, int(grand_total_minor), currency or "TRY", dict(tx_map))
        return CheckoutSessionResult(
            provider=self.name,
            provider_payment_id=payment_id,
            checkout_url=checkout_url,
            item_transaction_ids=tx_map,
            auto_paid_in_sandbox=False,
        )

    def approve_item(self, *, provider_transaction_id: str) -> ApprovalResult:
        return ApprovalResult(ok=True, provider_transaction_id=provider_transaction_id, detail="mock_approved")

    def disapprove_item(self, *, provider_transaction_id: str) -> ApprovalResult:
        return ApprovalResult(ok=True, provider_transaction_id=provider_transaction_id, detail="mock_disapproved")

    def refund_item(self, *, provider_transaction_id: str, amount_minor: int, currency: str = "TRY") -> RefundResult:
        return RefundResult(
            ok=True,
            provider_refund_id=f"mock_ref_{uuid.uuid4().hex[:12]}",
            refunded_minor=int(amount_minor),
            detail="mock_refunded",
        )

    def retrieve_checkout(self, *, token: str, conversation_id: str) -> CheckoutRetrieveResult:
        session = _SESSIONS.get(token)
        if session is None:
            return CheckoutRetrieveResult("failed", 0, "TRY", "", token, {}, "mock_unknown_token")
        basket_id, total, currency, tx_map = session
        status = os.getenv("MARKETPLACE_MOCK_RETRIEVE_STATUS", "paid").strip().lower() or "paid"
        return CheckoutRetrieveResult(status, total if status == "paid" else 0, currency, basket_id, token, tx_map)

    def sign_webhook(self, raw_body: bytes) -> str:
        return hmac.new(self._webhook_secret.encode("utf-8"), raw_body, hashlib.sha256).hexdigest()

    def verify_webhook(self, raw_body: bytes, signature: str) -> bool:
        if not signature:
            return False
        expected = self.sign_webhook(raw_body)
        return hmac.compare_digest(expected, signature.strip())
