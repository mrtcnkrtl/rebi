"""Pazaryeri veri sözleşmeleri, sabitler ve Pydantic şemaları."""

from __future__ import annotations

from datetime import date, datetime
from enum import Enum
from typing import Annotated, Any, Optional

from pydantic import BaseModel, Field


class MerchantType(str, Enum):
    FIRST_PARTY = "first_party"
    BRAND_OWNER = "brand_owner"
    AUTHORIZED_DISTRIBUTOR = "authorized_distributor"
    COSMETIC_RETAILER = "cosmetic_retailer"


class TaxRegime(str, Enum):
    FIRST_PARTY = "first_party"
    REAL_USULU = "real_usulu"
    BASIT_USUL = "basit_usul"
    ESNAF_MUAF = "esnaf_muaf"


class KycStatus(str, Enum):
    DRAFT = "draft"
    PENDING_REVIEW = "pending_review"
    APPROVED = "approved"
    REJECTED = "rejected"
    SUSPENDED = "suspended"


class CourierMode(str, Enum):
    THREE_PL_ONLY = "3pl_only"
    OWN_COURIER = "own_courier"
    HYBRID = "hybrid"


class FulfillmentType(str, Enum):
    COURIER = "courier"
    CARGO = "cargo"


class SubOrderStatus(str, Enum):
    PENDING_PAYMENT = "pending_payment"
    PAID = "paid"
    PAYMENT_FAILED = "payment_failed"
    ACCEPTED = "accepted"
    AUTO_CANCELLED = "auto_cancelled"
    PREPARING = "preparing"
    READY_FOR_PICKUP = "ready_for_pickup"
    IN_TRANSIT = "in_transit"
    DELIVERED = "delivered"
    DELIVERY_FAILED = "delivery_failed"
    DISPUTE_OPENED = "dispute_opened"
    RETURNED_REFUNDED = "returned_refunded"
    COMPLETED = "completed"


class DisputeReason(str, Enum):
    UNOPENED_WITHDRAWAL = "unopened_withdrawal"
    DAMAGED_IN_TRANSIT = "damaged_in_transit"
    WRONG_ITEM = "wrong_item"
    EXPIRED_PRODUCT = "expired_product"
    COUNTERFEIT_SUSPECT = "counterfeit_suspect"
    MISSING_ITEM = "missing_item"


class DisputeStatus(str, Enum):
    OPENED = "opened"
    MERCHANT_REVIEW = "merchant_review"
    RETURN_SHIPPING = "return_shipping"
    ADMIN_ARBITRATION = "admin_arbitration"
    APPROVED_REFUND = "approved_refund"
    REJECTED = "rejected"


# ── Satıcı Onboarding & Yönetim Şemaları ─────────────────────────────────────


class MerchantApplicationRequest(BaseModel):
    slug: str = Field(min_length=2, max_length=80)
    display_name: str = Field(min_length=2, max_length=120)
    legal_name: str = Field(min_length=2, max_length=180)
    merchant_type: MerchantType = MerchantType.COSMETIC_RETAILER
    tax_no: str = Field(min_length=10, max_length=11)
    tax_office: str = Field(min_length=2, max_length=80)
    mersis_no: Optional[str] = Field(default=None, max_length=32)
    kep_address: Optional[str] = Field(default=None, max_length=120)
    iban: str = Field(min_length=26, max_length=34)
    tax_regime: TaxRegime = TaxRegime.REAL_USULU
    sub_merchant_type: str = Field(default="LIMITED_OR_JOINT_STOCK_COMPANY")
    contact_email: str = Field(min_length=5, max_length=160)
    contact_phone: Optional[str] = Field(default=None, max_length=32)
    # Vergi levhası / ticaret sicilindeki açık adres: alıcıya ön bilgilendirmede gösterilir (Mesafeli Sözleşmeler Yön. m.5).
    legal_address: str = Field(min_length=10, max_length=300)
    owner_user_id: Optional[str] = None


class MerchantBranchCreateRequest(BaseModel):
    name: str = Field(min_length=2, max_length=120)
    city: str = Field(min_length=2, max_length=60)
    district: str = Field(min_length=2, max_length=60)
    neighborhood: Optional[str] = Field(default=None, max_length=80)
    address_text: str = Field(min_length=5, max_length=300)
    lat: float = Field(ge=-90.0, le=90.0)
    lng: float = Field(ge=-180.0, le=180.0)
    courier_enabled: bool = False
    courier_mode: CourierMode = CourierMode.HYBRID
    delivery_radius_m: int = Field(default=7000, ge=500, le=50000)
    prep_time_minutes: int = Field(default=15, ge=5, le=180)
    min_courier_basket_minor: int = Field(default=25000, ge=0)
    working_hours: dict[str, Any] = Field(default_factory=dict)
    cargo_enabled: bool = True
    cargo_cutoff_hour: int = Field(default=15, ge=0, le=23)
    max_ship_sla_hours: int = Field(default=48)


class CatalogProductProposalRequest(BaseModel):
    slug: str = Field(min_length=2, max_length=100)
    brand_slug: Optional[str] = None
    brand_name: Optional[str] = None
    gtin_ean13: Optional[str] = Field(default=None, max_length=14)
    uts_notification_no: Optional[str] = Field(default=None, max_length=64)
    name_tr: str = Field(min_length=2, max_length=160)
    name_en: Optional[str] = Field(default=None, max_length=160)
    summary_tr: Optional[str] = Field(default=None, max_length=300)
    description_tr: Optional[str] = Field(default=None, max_length=4000)
    usage_tr: Optional[str] = Field(default=None, max_length=1000)
    inci: str = Field(min_length=3, max_length=4000)
    size_label: Optional[str] = Field(default=None, max_length=64)
    product_type: str = Field(default="serum")
    step_order: Optional[int] = Field(default=20, ge=1, le=99)
    ingredient_ids: list[str] = Field(default_factory=list)
    concerns: list[str] = Field(default_factory=list)
    dose_key: Optional[str] = None
    desi: float = Field(default=1.0, gt=0, le=100)
    weight_grams: int = Field(default=150, gt=0, le=20000)
    temp_sensitive: bool = False
    fragile: bool = True
    hygiene_sealed: bool = True
    images: list[dict[str, str]] = Field(default_factory=list)


class MerchantOfferUpsertRequest(BaseModel):
    catalog_product_id: str
    branch_id: str
    sku_code: Optional[str] = Field(default=None, max_length=64)
    price_minor: int = Field(gt=0)
    compare_at_minor: Optional[int] = Field(default=None, gt=0)
    vat_rate: float = Field(default=20.0, ge=0.0, le=100.0)
    stock_qty: int = Field(ge=0, le=100000)
    expiry_date: Optional[date] = None
    batch_lot_no: Optional[str] = Field(default=None, max_length=64)
    fulfillment_modes: list[FulfillmentType] = Field(default_factory=lambda: [FulfillmentType.CARGO])
    status: str = Field(default="active")


# ── Alıcı Sepet, Adres, Checkout ve Sipariş Şemaları ─────────────────────────


class BuyerAddressInput(BaseModel):
    label: str = Field(default="Ev", max_length=40)
    recipient_name: str = Field(min_length=2, max_length=120)
    phone: str = Field(min_length=10, max_length=24)
    city: str = Field(min_length=2, max_length=60)
    district: str = Field(min_length=2, max_length=60)
    neighborhood: Optional[str] = Field(default=None, max_length=80)
    address_line: str = Field(min_length=5, max_length=300)
    building_floor_apt: Optional[str] = Field(default=None, max_length=80)
    delivery_note: Optional[str] = Field(default=None, max_length=240)
    lat: Optional[float] = Field(default=None, ge=-90.0, le=90.0)
    lng: Optional[float] = Field(default=None, ge=-180.0, le=180.0)
    invoice_type: str = Field(default="individual")
    tax_info: dict[str, Any] = Field(default_factory=dict)


class MarketplaceCartLineInput(BaseModel):
    offer_id: str
    quantity: int = Field(ge=1, le=20)
    fulfillment_type: FulfillmentType = FulfillmentType.CARGO


class MarketplaceQuoteRequest(BaseModel):
    user_id: Optional[str] = None
    items: list[MarketplaceCartLineInput] = Field(min_length=1, max_length=30)
    buyer_lat: Optional[float] = Field(default=None, ge=-90.0, le=90.0)
    buyer_lng: Optional[float] = Field(default=None, ge=-180.0, le=180.0)
    ambient_temp_c: Optional[float] = None
    is_rebi_plus: bool = False


class MarketplaceCheckoutRequest(BaseModel):
    user_id: str
    items: list[MarketplaceCartLineInput] = Field(min_length=1, max_length=30)
    shipping_address: BuyerAddressInput
    billing_address: Optional[BuyerAddressInput] = None
    return_url: str = Field(min_length=8, max_length=2000)
    idempotency_key: str = Field(min_length=8, max_length=128)
    # Fiziksel ürün ön bilgilendirme + mesafeli satış metinlerinin sürümü (web/mobil /urun-* sayfaları).
    sales_contract_version: str = Field(default="goods-v1", pattern=r"^[a-z0-9.\-]{2,32}$")
    pre_info_accepted: bool = False
    distance_contract_accepted: bool = False
    ambient_temp_c: Optional[float] = None
    is_rebi_plus: bool = False


class RoutineBasketRequest(BaseModel):
    user_id: Optional[str] = None
    routine_steps: list[dict[str, Any]] = Field(default_factory=list)
    products_out: list[dict[str, Any]] = Field(default_factory=list)
    preference: str = Field(default="fastest")  # fastest | cheapest | balanced
    buyer_lat: Optional[float] = Field(default=None, ge=-90.0, le=90.0)
    buyer_lng: Optional[float] = Field(default=None, ge=-180.0, le=180.0)
    pregnancy_or_breastfeeding: bool = False
    active_ingredients_in_routine: list[str] = Field(default_factory=list)


class SubOrderDecisionRequest(BaseModel):
    accept: bool
    reason: Optional[str] = Field(default=None, max_length=240)


class DispatchLogisticsRequest(BaseModel):
    carrier_code: Optional[str] = Field(default=None, max_length=40)  # cargo için: yurtici, aras, mng, kolaygelsin
    # Satıcı kendi kargo anlaşmasıyla gönderdiyse takip numarasını elle girer (entegrasyon yokken tek yol).
    tracking_number: Optional[str] = Field(default=None, min_length=6, max_length=40, pattern=r"^[A-Za-z0-9\-]+$")
    courier_provider: Optional[str] = Field(default=None, max_length=40)  # courier için: vigo, pakettaxi, banabikurye, own_courier
    own_courier_name: Optional[str] = Field(default=None, max_length=80)
    own_courier_phone: Optional[str] = Field(default=None, max_length=24)


class CourierCompleteRequest(BaseModel):
    pin: str = Field(min_length=4, max_length=6)
    proof_photo_url: Optional[str] = Field(default=None, max_length=500)


class CourierLocationUpdateRequest(BaseModel):
    lat: float = Field(ge=-90.0, le=90.0)
    lng: float = Field(ge=-180.0, le=180.0)
    eta_minutes: Optional[int] = Field(default=None, ge=1, le=240)


class OpenDisputeRequest(BaseModel):
    user_id: str
    sub_order_item_id: Optional[str] = None
    reason: DisputeReason
    hygiene_seal_intact: bool = False
    description: Optional[str] = Field(default=None, max_length=1000)
    # Kanıt bağlantıları (yükleme gelene kadar alıcı fotoğrafı e-postayla da gönderebilir); yalnız https, en çok 5.
    # Yalnız `/marketplace/sub-orders/{id}/return-photos` ile yüklenmiş, alıcının kendi klasöründeki yollar (servis denetler).
    evidence_photos: list[Annotated[str, Field(max_length=200, pattern=r"^[A-Za-z0-9_/-]+\.[a-z]{3,4}$")]] = Field(
        default_factory=list, max_length=5
    )


class MerchantOfferQuickUpdate(BaseModel):
    price_minor: Optional[int] = Field(default=None, gt=0, le=10_000_000)
    stock_qty: Optional[int] = Field(default=None, ge=0, le=100000)
    status: Optional[str] = Field(default=None, pattern=r"^(active|paused)$")


class ShipmentStatusUpdate(BaseModel):
    status: str = Field(pattern=r"^(in_transit|delivered)$")


class AdminOrderReviewRequest(BaseModel):
    note: str = Field(min_length=3, max_length=500)


class AdminMemberRequest(BaseModel):
    user_id: str = Field(min_length=36, max_length=36)
    role: str = Field(default="operator", pattern=r"^(owner|manager|operator|finance)$")


class MerchantDisputeResponse(BaseModel):
    accept: bool
    note: str = Field(min_length=3, max_length=500)


class ResolveDisputeRequest(BaseModel):
    approve_refund: bool
    resolution_note: str = Field(min_length=3, max_length=1000)


class ProductReviewCreateRequest(BaseModel):
    user_id: str
    sub_order_item_id: str
    product_rating: int = Field(ge=1, le=5)
    seller_rating: int = Field(ge=1, le=5)
    delivery_rating: int = Field(ge=1, le=5)
    buyer_skin_type: Optional[str] = Field(default=None, max_length=40)
    buyer_concerns: list[str] = Field(default_factory=list)
    comment: Optional[str] = Field(default=None, max_length=1500)


class AdminKycDecisionRequest(BaseModel):
    approve: bool
    reason: Optional[str] = Field(default=None, max_length=400)


class AdminCatalogModerationRequest(BaseModel):
    approve: bool
    note: Optional[str] = Field(default=None, max_length=400)


class AdminCommissionRuleRequest(BaseModel):
    name: str = Field(min_length=2, max_length=120)
    priority: int = Field(default=100, ge=1, le=10000)
    merchant_id: Optional[str] = None
    brand_id: Optional[str] = None
    product_type: Optional[str] = None
    fulfillment_type: Optional[FulfillmentType] = None
    rate_bps: int = Field(ge=0, le=5000)
    fixed_fee_minor: int = Field(default=0, ge=0)
    effective_from: Optional[datetime] = None
    effective_to: Optional[datetime] = None
