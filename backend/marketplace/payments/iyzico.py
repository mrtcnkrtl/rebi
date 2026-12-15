"""
iyzico Pazaryeri (Marketplace) Ödeme & Havuz Adaptörü (IYZWSv2).

Ortam değişkenleri:
  - IYZICO_API_KEY, IYZICO_SECRET_KEY
  - IYZICO_BASE_URL (varsayılan: https://sandbox-api.iyzipay.com; canlı: https://api.iyzipay.com)
  - MARKETPLACE_PUBLIC_API_URL: iyzico'nun ödeme sonrası POST edeceği backend kökü (ör. https://rebiovil.com/api)

Ödeme sonucu: iyzico, ödeme sayfasından sonra `callbackUrl`'e yalnız `token` POST eder. Sonuç her zaman sunucudan
`checkoutform/auth/ecom/detail` ile sorulur; tutar ve sepet numarası siparişle karşılaştırılır. Bu yüzden imzalı bir
"ödendi" bildirimi beklenmez ve genel `/webhooks/marketplace/payment` ucu iyzico için kullanılmaz.

Kullanılan iyzico Pazaryeri uçları:
  - POST /onboarding/submerchant
  - POST /payment/iyzipos/checkoutform/initialize/auth/ecom
  - POST /payment/iyzipos/checkoutform/auth/ecom/detail
  - POST /payment/iyzipos/item/approve
  - POST /payment/iyzipos/item/disapprove
  - POST /payment/refund
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import uuid
from typing import Any

import httpx

from marketplace.payments.base import (
    ApprovalResult,
    CheckoutRetrieveResult,
    CheckoutSessionResult,
    RefundResult,
    SplitBasketItem,
    SubMerchantPayload,
)


def _format_try(minor: int) -> str:
    return f"{minor / 100:.2f}"


def _to_minor(value: Any) -> int:
    from decimal import ROUND_HALF_UP, Decimal

    return int((Decimal(str(value)) * 100).quantize(Decimal("1"), rounding=ROUND_HALF_UP))


CALLBACK_PATH = "/webhooks/marketplace/iyzico/callback"


def callback_url() -> str:
    base = os.getenv("MARKETPLACE_PUBLIC_API_URL", "").strip().rstrip("/")
    if not base.startswith("https://"):
        raise RuntimeError("MARKETPLACE_PUBLIC_API_URL (https) tanımlı değil.")
    return f"{base}{CALLBACK_PATH}"


class IyzicoMarketplaceProvider:
    name = "iyzico"

    def __init__(self) -> None:
        self.api_key = os.getenv("IYZICO_API_KEY", "").strip()
        self.secret_key = os.getenv("IYZICO_SECRET_KEY", "").strip()
        self.base_url = os.getenv("IYZICO_BASE_URL", "https://sandbox-api.iyzipay.com").strip().rstrip("/")

    def _require_credentials(self) -> None:
        if not self.api_key or not self.secret_key:
            raise RuntimeError("IYZICO_API_KEY ve IYZICO_SECRET_KEY tanımlı değil.")

    def _auth_headers(self, uri_path: str, payload_json: str) -> dict[str, str]:
        """iyzico IYZWSv2 HMAC-SHA256 yetkilendirme başlığı."""
        random_key = uuid.uuid4().hex
        msg = f"{random_key}{uri_path}{payload_json}".encode("utf-8")
        signature = hmac.new(self.secret_key.encode("utf-8"), msg, hashlib.sha256).hexdigest()
        token_raw = f"apiKey:{self.api_key}&randomKey:{random_key}&signature:{signature}"
        encoded = base64.b64encode(token_raw.encode("utf-8")).decode("ascii")
        return {
            "Authorization": f"IYZWSv2 {encoded}",
            "x-iyzi-rnd": random_key,
            "Content-Type": "application/json",
        }

    def _post(self, uri_path: str, body: dict[str, Any]) -> dict[str, Any]:
        self._require_credentials()
        payload_json = json.dumps(body, ensure_ascii=False, separators=(",", ":"))
        headers = self._auth_headers(uri_path, payload_json)
        with httpx.Client(timeout=20.0) as client:
            res = client.post(f"{self.base_url}{uri_path}", content=payload_json.encode("utf-8"), headers=headers)
            data = res.json()
        if data.get("status") != "success":
            raise RuntimeError(f"iyzico hatası ({data.get('errorCode')}): {data.get('errorMessage')}")
        return data

    def create_sub_merchant(self, payload: SubMerchantPayload) -> str:
        body: dict[str, Any] = {
            "locale": "tr",
            "conversationId": payload.merchant_id,
            "subMerchantExternalId": payload.merchant_id,
            "subMerchantType": payload.sub_merchant_type,
            "address": payload.address,
            "taxOffice": payload.tax_office,
            "legalCompanyTitle": payload.legal_name,
            "email": payload.email,
            "gsmNumber": payload.phone,
            "name": payload.display_name,
            "iban": payload.iban,
            "currency": "TRY",
        }
        if payload.sub_merchant_type == "PRIVATE_COMPANY":
            body["identityNumber"] = payload.tax_no
        else:
            body["taxNumber"] = payload.tax_no
        data = self._post("/onboarding/submerchant", body)
        key = str(data.get("subMerchantKey") or "").strip()
        if not key:
            raise RuntimeError("iyzico subMerchantKey döndürmedi.")
        return key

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
        if not buyer_email:
            raise RuntimeError("Alıcı e-postası yok (iyzico makbuzu bu adrese gider).")
        if sum(i.gross_price_minor for i in basket_items) != int(grand_total_minor):
            raise RuntimeError("Sepet kalemlerinin toplamı ödenecek tutara eşit değil.")
        parts = (buyer_name or "Rebi Kullanici").strip().split(" ", 1)
        first_name = parts[0]
        last_name = parts[1] if len(parts) > 1 else "Kullanici"

        iyzi_items = []
        for item in basket_items:
            row: dict[str, Any] = {
                "id": item.item_id,
                "name": item.name[:120],
                "category1": item.category or "Skincare",
                "itemType": "PHYSICAL",
                "price": _format_try(item.gross_price_minor),
            }
            if item.sub_merchant_key:
                row["subMerchantKey"] = item.sub_merchant_key
                row["subMerchantPrice"] = _format_try(item.sub_merchant_price_minor)
            iyzi_items.append(row)

        addr_line = str(shipping_address.get("address_line") or "Adres")
        city = str(shipping_address.get("city") or "Istanbul")
        body = {
            "locale": "tr",
            "conversationId": order_id,
            "price": _format_try(sum(i.gross_price_minor for i in basket_items)),
            "paidPrice": _format_try(grand_total_minor),
            "currency": currency or "TRY",
            "basketId": order_no,
            "paymentGroup": "PRODUCT",
            # iyzico sonucu tarayıcı üzerinden backend'e POST eder; kullanıcı oradan `return_url`'e yönlendirilir.
            "callbackUrl": callback_url(),
            "buyer": {
                "id": user_id,
                "name": first_name,
                "surname": last_name,
                "gsmNumber": buyer_phone or "+905000000000",
                "email": buyer_email,
                # T.C. kimlik no toplanmıyor; iyzico bu durumda 11 haneli yer tutucuyu kabul eder.
                "identityNumber": "11111111111",
                "registrationAddress": addr_line,
                "ip": buyer_ip or "127.0.0.1",
                "city": city,
                "country": "Turkey",
            },
            "shippingAddress": {
                "contactName": buyer_name or "Alıcı",
                "city": city,
                "country": "Turkey",
                "address": addr_line,
            },
            "billingAddress": {
                "contactName": buyer_name or "Alıcı",
                "city": city,
                "country": "Turkey",
                "address": addr_line,
            },
            "basketItems": iyzi_items,
        }
        data = self._post("/payment/iyzipos/checkoutform/initialize/auth/ecom", body)
        token = str(data.get("token") or "")
        url = str(data.get("paymentPageUrl") or "")
        if not token or not url:
            raise RuntimeError("iyzico checkout bağlantısı üretilemedi.")
        return CheckoutSessionResult(
            provider=self.name,
            provider_payment_id=token,
            checkout_url=url,
            item_transaction_ids={},
            auto_paid_in_sandbox=False,
        )

    def retrieve_checkout(self, *, token: str, conversation_id: str) -> CheckoutRetrieveResult:
        data = self._post(
            "/payment/iyzipos/checkoutform/auth/ecom/detail",
            {"locale": "tr", "conversationId": conversation_id, "token": token},
        )
        payment_status = str(data.get("paymentStatus") or "").upper()
        fraud = data.get("fraudStatus")
        if payment_status == "SUCCESS" and fraud in (1, "1", None):
            status = "paid"
        elif payment_status == "SUCCESS" and fraud in (0, "0"):
            status = "pending"  # iyzico sahtekârlık incelemesinde; sonuç bildirimle gelir
        elif payment_status in ("FAILURE",) or fraud in (-1, "-1"):
            status = "failed"
        else:
            status = "pending"
        tx_map = {
            str(t.get("itemId")): str(t.get("paymentTransactionId"))
            for t in (data.get("itemTransactions") or [])
            if t.get("itemId") and t.get("paymentTransactionId")
        }
        return CheckoutRetrieveResult(
            status=status,
            paid_minor=_to_minor(data.get("paidPrice") or 0),
            currency=str(data.get("currency") or ""),
            basket_id=str(data.get("basketId") or ""),
            provider_payment_id=str(data.get("paymentId") or token),
            item_transaction_ids=tx_map,
            detail=f"{payment_status}/{fraud}",
        )

    def approve_item(self, *, provider_transaction_id: str) -> ApprovalResult:
        self._post(
            "/payment/iyzipos/item/approve",
            {
                "locale": "tr",
                "conversationId": provider_transaction_id,
                "paymentTransactionId": provider_transaction_id,
            },
        )
        return ApprovalResult(ok=True, provider_transaction_id=provider_transaction_id, detail="iyzico_approved")

    def disapprove_item(self, *, provider_transaction_id: str) -> ApprovalResult:
        self._post(
            "/payment/iyzipos/item/disapprove",
            {
                "locale": "tr",
                "conversationId": provider_transaction_id,
                "paymentTransactionId": provider_transaction_id,
            },
        )
        return ApprovalResult(ok=True, provider_transaction_id=provider_transaction_id, detail="iyzico_disapproved")

    def refund_item(self, *, provider_transaction_id: str, amount_minor: int, currency: str = "TRY") -> RefundResult:
        data = self._post(
            "/payment/refund",
            {
                "locale": "tr",
                "conversationId": provider_transaction_id,
                "paymentTransactionId": provider_transaction_id,
                "price": _format_try(amount_minor),
                "currency": currency or "TRY",
            },
        )
        return RefundResult(
            ok=True,
            provider_refund_id=str(data.get("paymentId") or provider_transaction_id),
            refunded_minor=int(amount_minor),
            detail="iyzico_refunded",
        )

    def verify_webhook(self, raw_body: bytes, signature: str) -> bool:
        """iyzico için imzalı genel bildirim kabul edilmez; sonuç `retrieve_checkout` ile sunucudan sorulur."""
        return False
