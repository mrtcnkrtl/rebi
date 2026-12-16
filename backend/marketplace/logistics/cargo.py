"""
Ulusal Kargo Adaptörleri (Dolap / Trendyol Modu — Ön Ödemeli Otomatik Barkod & Etiket).

Birincil entegrasyon: **Geliver API** (tek API ile Yurtiçi, Aras, MNG, Kolay Gelsin, HepsiJET).
Geliştirme/test ortamı: `MockCargoProvider` (gerçekçi barkod, takip numarası ve etiket URL üretir).
"""

from __future__ import annotations

import os
import secrets
from dataclasses import dataclass
from typing import Any, Optional, Protocol

import httpx

SUPPORTED_CARRIERS = ("yurtici", "aras", "mng", "kolaygelsin", "hepsijet", "surat", "ptt")


@dataclass(frozen=True)
class CargoLabelResult:
    provider: str
    carrier_code: str
    external_shipment_id: str
    campaign_barcode: str
    tracking_number: str
    label_pdf_url: str
    estimated_cost_minor: int


class CargoProvider(Protocol):
    name: str

    def create_label(
        self,
        *,
        sub_order_no: str,
        carrier_code: str,
        sender_branch: dict,
        recipient_address: dict,
        desi: float,
        weight_grams: int,
    ) -> CargoLabelResult: ...


class MockCargoProvider:
    name = "mock"

    def create_label(
        self,
        *,
        sub_order_no: str,
        carrier_code: str,
        sender_branch: dict,
        recipient_address: dict,
        desi: float,
        weight_grams: int,
    ) -> CargoLabelResult:
        carrier = carrier_code if carrier_code in SUPPORTED_CARRIERS else "kolaygelsin"
        code = f"RB{secrets.randbelow(90000000) + 10000000}"
        tracking = f"{carrier[:3].upper()}{secrets.randbelow(9000000000) + 1000000000}"
        return CargoLabelResult(
            provider=self.name,
            carrier_code=carrier,
            external_shipment_id=f"mock_ship_{code}",
            campaign_barcode=code,
            tracking_number=tracking,
            label_pdf_url=f"https://rebiovil.com/api/labels/{code}.pdf",
            estimated_cost_minor=5500,
        )


class GeliverCargoProvider:
    """Geliver REST API kargo bağdaştırıcısı (GELIVER_API_TOKEN ortam değişkeniyle çalışır)."""

    name = "geliver"

    def __init__(self) -> None:
        self.api_token = os.getenv("GELIVER_API_TOKEN", "").strip()
        self.base_url = os.getenv("GELIVER_BASE_URL", "https://api.geliver.io/api/v1").strip().rstrip("/")

    def create_label(
        self,
        *,
        sub_order_no: str,
        carrier_code: str,
        sender_branch: dict,
        recipient_address: dict,
        desi: float,
        weight_grams: int,
    ) -> CargoLabelResult:
        if not self.api_token:
            raise RuntimeError("GELIVER_API_TOKEN tanımlı değil.")
        headers = {"Authorization": f"Bearer {self.api_token}", "Content-Type": "application/json"}
        payload: dict[str, Any] = {
            "test": os.getenv("GELIVER_TEST_MODE", "1").strip().lower() in ("1", "true", "yes"),
            "senderAddressID": sender_branch.get("cargo_sender_address_id") or "",
            "recipientAddress": {
                "name": recipient_address.get("recipient_name"),
                "phone": recipient_address.get("phone"),
                "address1": recipient_address.get("address_line"),
                "cityName": recipient_address.get("city"),
                "districtName": recipient_address.get("district"),
                "countryCode": "TR",
            },
            "length": "20",
            "width": "15",
            "height": "10",
            "weight": str(max(0.1, round(weight_grams / 1000.0, 2))),
            "distanceUnit": "cm",
            "massUnit": "kg",
            "order": {"orderNumber": sub_order_no},
        }
        with httpx.Client(timeout=20.0) as client:
            res = client.post(f"{self.base_url}/shipments", json=payload, headers=headers)
            res.raise_for_status()
            data = res.json().get("data") or {}

        offers = data.get("offers", {}).get("list") or []
        chosen = next((o for o in offers if carrier_code in str(o.get("providerCode") or "").lower()), offers[0] if offers else {})
        return CargoLabelResult(
            provider=self.name,
            carrier_code=str(chosen.get("providerCode") or carrier_code or "kolaygelsin").lower(),
            external_shipment_id=str(data.get("id") or sub_order_no),
            campaign_barcode=str(data.get("barcode") or sub_order_no),
            tracking_number=str(data.get("trackingNumber") or data.get("barcode") or ""),
            label_pdf_url=str(data.get("labelURL") or ""),
            estimated_cost_minor=int(round(float(chosen.get("amount") or 55.0) * 100)),
        )


class CargoProviderUnavailable(RuntimeError):
    """Etiket kesecek kargo entegrasyonu yok: satıcı takip numarasını elle girmeli."""


def get_cargo_provider(name: Optional[str] = None) -> CargoProvider:
    chosen = (name or os.getenv("MARKETPLACE_CARGO_PROVIDER") or "").strip().lower()
    if chosen == "geliver":
        return GeliverCargoProvider()
    from marketplace.config import mock_payments_allowed

    # Sahte kargo uydurma takip numarası üretir; yalnız geliştirmede.
    if chosen in ("", "mock") and mock_payments_allowed():
        return MockCargoProvider()
    raise CargoProviderUnavailable("Kargo entegrasyonu yapılandırılmamış.")
