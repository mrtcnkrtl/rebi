"""
Hibrit Hızlı Kurye Orkestratörü (Yemeksepeti / Uber Eats Modu).

İki modu aynı sözleşmede birleştirir:
  1. 3. Parti Hızlı Kurye API'leri (Vigo -> Paket Taxi -> Banabikurye otomatik fallback zinciri)
  2. Satıcının Kendi Kuryesi (`OwnCourierProvider`): Uygulama kurulumu gerektirmeden tek
     kullanımlık güvenli PWA/web takip linki üretir (GPS güncelleme + 4 haneli PIN + teslim foto).
"""

from __future__ import annotations

import hashlib
import os
import secrets
from dataclasses import dataclass
from typing import Optional, Protocol

import httpx

from marketplace.compliance import mask_phone


@dataclass(frozen=True)
class CourierDispatchResult:
    dispatch_mode: str  # "3pl" | "own_courier"
    provider: str  # "vigo" | "pakettaxi" | "banabikurye" | "own_courier" | "mock"
    external_job_id: str
    quoted_fee_minor: int
    eta_minutes: int
    courier_name: Optional[str] = None
    courier_masked_phone: Optional[str] = None
    own_courier_token: Optional[str] = None
    own_courier_token_hash: Optional[str] = None


class CourierProvider(Protocol):
    name: str
    dispatch_mode: str

    def dispatch(
        self,
        *,
        sub_order_no: str,
        pickup_branch: dict,
        dropoff_address: dict,
        eta_minutes: int,
        courier_name: Optional[str] = None,
        courier_phone: Optional[str] = None,
    ) -> CourierDispatchResult: ...


class MockCourierProvider:
    name = "mock"
    dispatch_mode = "3pl"

    def dispatch(
        self,
        *,
        sub_order_no: str,
        pickup_branch: dict,
        dropoff_address: dict,
        eta_minutes: int,
        courier_name: Optional[str] = None,
        courier_phone: Optional[str] = None,
    ) -> CourierDispatchResult:
        return CourierDispatchResult(
            dispatch_mode="3pl",
            provider="mock",
            external_job_id=f"mock_job_{secrets.token_hex(6)}",
            quoted_fee_minor=5990,
            eta_minutes=max(20, int(eta_minutes or 35)),
            courier_name="Rebi Test Kurye",
            courier_masked_phone="+90 5** *** 00 01",
        )


class OwnCourierProvider:
    """Satıcının kendi kuryesi için tek kullanımlık güvenli web/PWA teslimat token'ı üretir."""

    name = "own_courier"
    dispatch_mode = "own_courier"

    def dispatch(
        self,
        *,
        sub_order_no: str,
        pickup_branch: dict,
        dropoff_address: dict,
        eta_minutes: int,
        courier_name: Optional[str] = None,
        courier_phone: Optional[str] = None,
    ) -> CourierDispatchResult:
        raw_token = secrets.token_urlsafe(24)
        token_hash = hashlib.sha256(raw_token.encode("utf-8")).hexdigest()
        return CourierDispatchResult(
            dispatch_mode="own_courier",
            provider="own_courier",
            external_job_id=f"own_{sub_order_no}",
            quoted_fee_minor=0,
            eta_minutes=max(15, int(eta_minutes or 30)),
            courier_name=(courier_name or "Mağaza Kuryesi").strip()[:80],
            courier_masked_phone=mask_phone(courier_phone or ""),
            own_courier_token=raw_token,
            own_courier_token_hash=token_hash,
        )


class VigoCourierProvider:
    """Vigo API hızlı kurye bağdaştırıcısı (VIGO_API_KEY / VIGO_BASE_URL)."""

    name = "vigo"
    dispatch_mode = "3pl"

    def __init__(self) -> None:
        self.api_key = os.getenv("VIGO_API_KEY", "").strip()
        self.base_url = os.getenv("VIGO_BASE_URL", "https://api.vigo.ist/v1").strip().rstrip("/")

    def dispatch(
        self,
        *,
        sub_order_no: str,
        pickup_branch: dict,
        dropoff_address: dict,
        eta_minutes: int,
        courier_name: Optional[str] = None,
        courier_phone: Optional[str] = None,
    ) -> CourierDispatchResult:
        if not self.api_key:
            raise RuntimeError("VIGO_API_KEY tanımlı değil.")
        body = {
            "externalOrderId": sub_order_no,
            "pickup": {
                "lat": pickup_branch["lat"],
                "lng": pickup_branch["lng"],
                "address": pickup_branch["address_text"],
            },
            "dropoff": {
                "lat": dropoff_address["lat"],
                "lng": dropoff_address["lng"],
                "address": dropoff_address["address_line"],
                "recipientName": dropoff_address["recipient_name"],
            },
        }
        with httpx.Client(timeout=15.0) as client:
            res = client.post(f"{self.base_url}/orders", json=body, headers={"X-API-Key": self.api_key})
            res.raise_for_status()
            data = res.json()
        return CourierDispatchResult(
            dispatch_mode="3pl",
            provider="vigo",
            external_job_id=str(data.get("orderId") or sub_order_no),
            quoted_fee_minor=int(round(float(data.get("price") or 59.90) * 100)),
            eta_minutes=int(data.get("etaMinutes") or eta_minutes or 35),
            courier_name=data.get("courierName"),
            courier_masked_phone=mask_phone(data.get("courierPhone") or ""),
        )


class PaketTaxiCourierProvider:
    """Paket Taxi API hızlı kurye bağdaştırıcısı (PAKET_TAXI_API_KEY)."""

    name = "pakettaxi"
    dispatch_mode = "3pl"

    def __init__(self) -> None:
        self.api_key = os.getenv("PAKET_TAXI_API_KEY", "").strip()
        self.base_url = os.getenv("PAKET_TAXI_BASE_URL", "https://api.pakettaxi.com/v1").strip().rstrip("/")

    def dispatch(
        self,
        *,
        sub_order_no: str,
        pickup_branch: dict,
        dropoff_address: dict,
        eta_minutes: int,
        courier_name: Optional[str] = None,
        courier_phone: Optional[str] = None,
    ) -> CourierDispatchResult:
        if not self.api_key:
            raise RuntimeError("PAKET_TAXI_API_KEY tanımlı değil.")
        body = {
            "orderCode": sub_order_no,
            "pickupLatitude": pickup_branch["lat"],
            "pickupLongitude": pickup_branch["lng"],
            "deliveryLatitude": dropoff_address["lat"],
            "deliveryLongitude": dropoff_address["lng"],
            "deliveryAddress": dropoff_address["address_line"],
        }
        with httpx.Client(timeout=15.0) as client:
            res = client.post(
                f"{self.base_url}/deliveries",
                json=body,
                headers={"Authorization": f"Bearer {self.api_key}"},
            )
            res.raise_for_status()
            data = res.json()
        return CourierDispatchResult(
            dispatch_mode="3pl",
            provider="pakettaxi",
            external_job_id=str(data.get("id") or sub_order_no),
            quoted_fee_minor=int(round(float(data.get("fee") or 59.90) * 100)),
            eta_minutes=int(data.get("etaMinutes") or eta_minutes or 35),
            courier_name=data.get("courierName"),
            courier_masked_phone=mask_phone(data.get("courierPhone") or ""),
        )


class CourierOrchestrator:
    """
    Şubenin `courier_mode` ayarına göre kendi kuryesini veya 3PL yedekli (fallback)
    kurye zincirini çalıştırır: bir 3PL kurye bulamazsa sıradaki 3PL denenir.
    """

    def __init__(self, three_pl_chain: list[CourierProvider], own_provider: OwnCourierProvider) -> None:
        self.three_pl_chain = three_pl_chain
        self.own_provider = own_provider

    def dispatch_for_branch(
        self,
        *,
        sub_order_no: str,
        pickup_branch: dict,
        dropoff_address: dict,
        eta_minutes: int,
        requested_provider: Optional[str] = None,
        own_courier_name: Optional[str] = None,
        own_courier_phone: Optional[str] = None,
    ) -> CourierDispatchResult:
        mode = str(pickup_branch.get("courier_mode") or "hybrid")

        if requested_provider == "own_courier" or mode == "own_courier":
            if mode == "3pl_only" and requested_provider == "own_courier":
                raise ValueError("Bu şube yalnızca 3. parti kurye moduna açıktır.")
            return self.own_provider.dispatch(
                sub_order_no=sub_order_no,
                pickup_branch=pickup_branch,
                dropoff_address=dropoff_address,
                eta_minutes=eta_minutes,
                courier_name=own_courier_name,
                courier_phone=own_courier_phone,
            )

        candidates = list(self.three_pl_chain)
        if requested_provider:
            prioritized = [p for p in candidates if p.name == requested_provider]
            others = [p for p in candidates if p.name != requested_provider]
            candidates = prioritized + others

        last_err: Optional[Exception] = None
        for provider in candidates:
            try:
                return provider.dispatch(
                    sub_order_no=sub_order_no,
                    pickup_branch=pickup_branch,
                    dropoff_address=dropoff_address,
                    eta_minutes=eta_minutes,
                )
            except Exception as exc:
                last_err = exc
                continue

        raise RuntimeError(f"Hiçbir kurye sağlayıcısı atama yapamadı: {last_err}")


def courier_available() -> bool:
    """Kurye teslimatı satılabilir mi? Sahte kurye (uydurma sürücü/takip) yalnız geliştirmede."""
    from marketplace.config import mock_payments_allowed

    mode = (os.getenv("MARKETPLACE_COURIER_PROVIDER") or "mock").strip().lower()
    return mode == "live" or mock_payments_allowed()


def get_courier_orchestrator() -> CourierOrchestrator:
    mode = (os.getenv("MARKETPLACE_COURIER_PROVIDER") or "mock").strip().lower()
    own = OwnCourierProvider()
    if mode == "live":
        chain: list[CourierProvider] = [VigoCourierProvider(), PaketTaxiCourierProvider()]
    else:
        chain = [MockCourierProvider()]
    return CourierOrchestrator(three_pl_chain=chain, own_provider=own)
