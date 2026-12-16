"""
Pazaryeri Orkestrasyon Servisi (Uçtan Uca İş Akışları).

Tüm pazaryeri iş kurallarını tek tutarlı akışta birleştirir:
  - Satıcı başvurusu (6197 eczane yasağı + VKN + TR IBAN) -> Admin KYC onayı -> iyzico Sub-Merchant
  - Şube & kurye/kargo tanımı, katalog önerisi (ÜTS/EAN-13/INCI), teklif & SKT (180 gün) doğrulama
  - Alıcı vitrini: BuyBox + konum bazlı hızlı kurye + AI rutin/INCI çakışma kalkanı + Rafım sepeti
  - Çoklu satıcılı sepet bölme, atomik stok kilidi, 3DS ödeme başlatma, idempotent webhook
  - Çift taraflı muhasebe defteri (komisyon + KDV + %1 stopaj + havuz)
  - Satıcı kabul/red (redde anında item-level kısmi iade!), kargo barkodu (Geliver) & hibrit kurye (3PL / kendi kuryesi)
  - 4 haneli teslimat PIN doğrulaması -> Escrow serbest bırakma (iyzico Approval API)
  - 6502 hijyen kuralı + sahte ürün otomatik blokajlı uyuşmazlık & hakemlik
  - Yalnızca doğrulanmış alıcılardan cilt tipi etiketli ürün değerlendirmesi
"""

from __future__ import annotations

import hashlib
import logging
import secrets
import uuid
from datetime import datetime, timezone
from typing import Any, Optional

from marketplace.buybox import (
    build_routine_basket_suggestions,
    evaluate_skin_compatibility,
    rank_product_offers,
)
from marketplace.cart_split import quote_split_cart
from marketplace.commission import CommissionRule, ItemFinancialBreakdown
from marketplace.compliance import (
    evaluate_return_eligibility,
    generate_delivery_pin,
    is_valid_slug,
    mask_phone,
    validate_cosmetic_product,
    validate_merchant_name,
    validate_offer_expiry,
    validate_tax_no,
    validate_turkish_iban,
    verify_delivery_pin,
)
from marketplace.ledger import (
    build_escrow_release_journal,
    build_refund_journal,
    build_sale_journal,
    summarize_merchant_ledger,
    summarize_platform_withholding_report,
)
from marketplace.logistics import get_cargo_provider, get_courier_orchestrator
from marketplace.logistics.cargo import SUPPORTED_CARRIERS, CargoProviderUnavailable
from marketplace.logistics.courier import courier_available
from marketplace.models import (
    DisputeReason,
    AdminCatalogModerationRequest,
    AdminCommissionRuleRequest,
    AdminKycDecisionRequest,
    CatalogProductProposalRequest,
    CourierCompleteRequest,
    CourierLocationUpdateRequest,
    DispatchLogisticsRequest,
    DisputeStatus,
    FulfillmentType,
    KycStatus,
    MarketplaceCheckoutRequest,
    MarketplaceQuoteRequest,
    MerchantApplicationRequest,
    MerchantBranchCreateRequest,
    MerchantOfferUpsertRequest,
    OpenDisputeRequest,
    ProductReviewCreateRequest,
    ResolveDisputeRequest,
    RoutineBasketRequest,
    SubOrderDecisionRequest,
    SubOrderStatus,
)
from marketplace.orders import assert_transition, compute_escrow_release_at, compute_paid_deadlines
from marketplace.payments import (
    MarketplacePaymentProvider,
    SplitBasketItem,
    SubMerchantPayload,
    get_payment_provider,
)
from marketplace.config import is_allowed_return_url
from marketplace.repository import InMemoryMarketplaceRepository


log = logging.getLogger(__name__)


class MarketplaceError(Exception):
    def __init__(self, message: str, status_code: int = 400, code: str = "marketplace_error") -> None:
        super().__init__(message)
        self.message = message
        self.status_code = status_code
        self.code = code


# 6502 m.12: ayıplı maldan sorumluluk teslimden itibaren iki yıl.
DEFECT_CLAIM_DAYS = 730


def is_own_return_photo(path: str, user_id: str, sub_order_id: str) -> bool:
    from marketplace.return_photos import is_own_path

    return is_own_path(path, user_id, sub_order_id)


def _full_address(branch: dict[str, Any]) -> str:
    """Şube adresi + ilçe/il; adres satırında zaten yazıyorsa tekrarlanmaz."""
    text = str(branch.get("address_text") or "").strip()
    tail = " / ".join(x for x in (str(branch.get("district") or "").strip(), str(branch.get("city") or "").strip()) if x)
    if not tail or all(part.casefold() in text.casefold() for part in tail.split(" / ")):
        return text
    return f"{text} {tail}"


class MarketplaceService:
    def __init__(
        self,
        repo: InMemoryMarketplaceRepository,
        payment_provider: Optional[MarketplacePaymentProvider] = None,
    ) -> None:
        self.repo = repo
        self._payment_provider = payment_provider

    @property
    def payment_provider(self) -> MarketplacePaymentProvider:
        return self._payment_provider or get_payment_provider()

    # ── 1. Satıcı Başvuru, KYC & Şube ────────────────────────────────────────

    def apply_merchant(self, req: MerchantApplicationRequest, actor_user_id: Optional[str] = None) -> dict[str, Any]:
        if not is_valid_slug(req.slug):
            raise MarketplaceError("Geçersiz satıcı kısa adı (slug).", 400, "invalid_slug")
        if self.repo.get_merchant_by_slug(req.slug):
            raise MarketplaceError("Bu mağaza kısa adı zaten kullanılıyor.", 409, "duplicate_slug")

        name_res = validate_merchant_name(req.display_name, req.legal_name)
        if not name_res.ok:
            raise MarketplaceError(name_res.message, 422, name_res.code)

        tax_res = validate_tax_no(req.tax_no)
        if not tax_res.ok:
            raise MarketplaceError(tax_res.message, 422, tax_res.code)

        iban_res = validate_turkish_iban(req.iban)
        if not iban_res.ok:
            raise MarketplaceError(iban_res.message, 422, iban_res.code)

        now_iso = datetime.now(timezone.utc).isoformat()
        merchant = self.repo.save_merchant(
            {
                "id": str(uuid.uuid4()),
                "slug": req.slug,
                "display_name": req.display_name.strip(),
                "legal_name": req.legal_name.strip(),
                "merchant_type": req.merchant_type.value,
                "is_first_party": False,
                "tax_no": req.tax_no.strip(),
                "tax_office": req.tax_office.strip(),
                "mersis_no": (req.mersis_no or "").strip() or None,
                "kep_address": (req.kep_address or "").strip() or None,
                "iban": req.iban.replace(" ", "").upper(),
                "tax_regime": req.tax_regime.value,
                "payment_provider": self.payment_provider.name,
                "sub_merchant_key": None,
                "sub_merchant_type": req.sub_merchant_type,
                "sub_merchant_status": "pending",
                "kyc_status": KycStatus.PENDING_REVIEW.value,
                "commission_tier": "standard",
                "rating_avg": 5.0,
                "rating_count": 0,
                "cancel_rate": 0.0,
                "sla_score": 100.0,
                "contact_email": req.contact_email.strip(),
                "contact_phone": (req.contact_phone or "").strip() or None,
                "legal_address": " ".join(req.legal_address.split()),
                "created_at": now_iso,
            }
        )
        owner_id = actor_user_id or req.owner_user_id
        if owner_id:
            self.repo.add_merchant_member(merchant["id"], owner_id, role="owner")

        self.repo.append_audit_log(
            actor_id=owner_id or "anonymous",
            actor_role="merchant",
            action="merchant_applied",
            entity_type="merchant",
            entity_id=merchant["id"],
            meta={"slug": merchant["slug"], "tax_regime": merchant["tax_regime"]},
        )
        return merchant

    def admin_decide_kyc(
        self,
        merchant_id: str,
        req: AdminKycDecisionRequest,
        admin_id: str = "admin",
    ) -> dict[str, Any]:
        merchant = self.repo.get_merchant(merchant_id)
        if not merchant:
            raise MarketplaceError("Satıcı bulunamadı.", 404, "merchant_not_found")

        if req.approve:
            # 6197 güvenlik kapısını onay anında yeniden doğrula
            name_res = validate_merchant_name(merchant["display_name"], merchant["legal_name"])
            if not name_res.ok:
                raise MarketplaceError(name_res.message, 422, name_res.code)

            if not merchant.get("is_first_party") and not merchant.get("sub_merchant_key"):
                sm_key = self.payment_provider.create_sub_merchant(
                    SubMerchantPayload(
                        merchant_id=merchant["id"],
                        legal_name=merchant["legal_name"],
                        display_name=merchant["display_name"],
                        sub_merchant_type=merchant.get("sub_merchant_type") or "LIMITED_OR_JOINT_STOCK_COMPANY",
                        tax_no=merchant["tax_no"],
                        tax_office=merchant["tax_office"],
                        iban=merchant["iban"],
                        email=merchant["contact_email"],
                        phone=merchant.get("contact_phone") or "+905000000000",
                        address=self._merchant_address(merchant),
                    )
                )
                merchant["sub_merchant_key"] = sm_key
                merchant["sub_merchant_status"] = "active"
            merchant["kyc_status"] = KycStatus.APPROVED.value
            merchant["kyc_rejection_reason"] = None
        else:
            merchant["kyc_status"] = KycStatus.REJECTED.value
            merchant["kyc_rejection_reason"] = req.reason or "KYC incelemesinden geçemedi."

        saved = self.repo.save_merchant(merchant)
        self.repo.append_audit_log(
            actor_id=admin_id,
            actor_role="admin",
            action="kyc_approved" if req.approve else "kyc_rejected",
            entity_type="merchant",
            entity_id=merchant_id,
            meta={"sub_merchant_key": saved.get("sub_merchant_key"), "reason": req.reason},
        )
        return saved

    def create_branch(self, merchant_id: str, req: MerchantBranchCreateRequest) -> dict[str, Any]:
        merchant = self.repo.get_merchant(merchant_id)
        if not merchant:
            raise MarketplaceError("Satıcı bulunamadı.", 404, "merchant_not_found")
        if req.max_ship_sla_hours not in (24, 48, 72):
            raise MarketplaceError("Kargo SLA süresi 24, 48 veya 72 saat olmalıdır.", 422, "invalid_sla")

        branch = self.repo.save_branch(
            {
                "id": str(uuid.uuid4()),
                "merchant_id": merchant_id,
                "name": req.name.strip(),
                "city": req.city.strip(),
                "district": req.district.strip(),
                "neighborhood": (req.neighborhood or "").strip() or None,
                "address_text": req.address_text.strip(),
                "lat": float(req.lat),
                "lng": float(req.lng),
                "courier_enabled": req.courier_enabled,
                "courier_mode": req.courier_mode.value,
                "delivery_radius_m": req.delivery_radius_m,
                "prep_time_minutes": req.prep_time_minutes,
                "min_courier_basket_minor": req.min_courier_basket_minor,
                "working_hours": req.working_hours,
                "is_accepting_orders": True,
                "cargo_enabled": req.cargo_enabled,
                "cargo_cutoff_hour": req.cargo_cutoff_hour,
                "max_ship_sla_hours": req.max_ship_sla_hours,
                "is_active": True,
                "created_at": datetime.now(timezone.utc).isoformat(),
            }
        )
        return branch

    # ── 2. Katalog Önerisi, Moderasyon ve Teklifler ──────────────────────────

    def propose_catalog_product(self, merchant_id: str, req: CatalogProductProposalRequest) -> dict[str, Any]:
        merchant = self.repo.get_merchant(merchant_id)
        if not merchant or merchant.get("kyc_status") != KycStatus.APPROVED.value:
            raise MarketplaceError("Yalnızca KYC onaylı satıcılar ürün önerebilir.", 403, "merchant_not_approved")
        if not is_valid_slug(req.slug):
            raise MarketplaceError("Geçersiz ürün kısa adı (slug).", 422, "invalid_slug")
        if self.repo.get_catalog_product_by_slug(req.slug):
            raise MarketplaceError("Bu ürün zaten canonical katalogda var; doğrudan teklif ekleyebilirsiniz.", 409, "duplicate_product")

        comp = validate_cosmetic_product(
            name_tr=req.name_tr,
            inci=req.inci,
            description_tr=req.description_tr,
            gtin_ean13=req.gtin_ean13,
        )
        if not comp.ok:
            raise MarketplaceError(comp.message, 422, comp.code)

        brand_id = None
        if req.brand_slug:
            existing_b = self.repo.get_brand_by_slug(req.brand_slug)
            if existing_b:
                brand_id = existing_b["id"]
            elif req.brand_name:
                b = self.repo.save_brand(
                    {
                        "id": str(uuid.uuid4()),
                        "slug": req.brand_slug,
                        "name": req.brand_name.strip(),
                        "is_verified": False,
                        "requires_auth_letter": False,
                    }
                )
                brand_id = b["id"]

        mod_status = "approved" if merchant.get("is_first_party") else "pending_review"
        return self.repo.save_catalog_product(
            {
                "id": str(uuid.uuid4()),
                "brand_id": brand_id,
                "slug": req.slug,
                "gtin_ean13": req.gtin_ean13,
                "uts_notification_no": req.uts_notification_no,
                "name_tr": req.name_tr.strip(),
                "name_en": req.name_en,
                "summary_tr": req.summary_tr,
                "description_tr": req.description_tr,
                "usage_tr": req.usage_tr,
                "inci": req.inci.strip(),
                "size_label": req.size_label,
                "product_type": req.product_type,
                "step_order": req.step_order,
                "ingredient_ids": req.ingredient_ids,
                "images": req.images,
                "external_ref": {
                    "dose_key": req.dose_key,
                    "concerns": req.concerns,
                },
                "desi": req.desi,
                "weight_grams": req.weight_grams,
                "temp_sensitive": req.temp_sensitive,
                "fragile": req.fragile,
                "hygiene_sealed": req.hygiene_sealed,
                "moderation_status": mod_status,
                "created_by_merchant_id": merchant_id,
                "sort_order": 100,
                "created_at": datetime.now(timezone.utc).isoformat(),
            }
        )

    def admin_moderate_catalog(
        self,
        product_id: str,
        req: AdminCatalogModerationRequest,
        admin_id: str = "admin",
    ) -> dict[str, Any]:
        prod = self.repo.get_catalog_product(product_id)
        if not prod:
            raise MarketplaceError("Katalog ürünü bulunamadı.", 404, "product_not_found")
        prod["moderation_status"] = "approved" if req.approve else "rejected"
        prod["moderation_note"] = req.note
        saved = self.repo.save_catalog_product(prod)
        self.repo.append_audit_log(
            actor_id=admin_id,
            actor_role="admin",
            action="catalog_approved" if req.approve else "catalog_rejected",
            entity_type="catalog_product",
            entity_id=product_id,
            meta={"note": req.note},
        )
        return saved

    def upsert_merchant_offer(self, merchant_id: str, req: MerchantOfferUpsertRequest) -> dict[str, Any]:
        merchant = self.repo.get_merchant(merchant_id)
        if not merchant or merchant.get("kyc_status") != KycStatus.APPROVED.value:
            raise MarketplaceError("Teklif açabilmek için satıcı KYC onaylı olmalıdır.", 403, "merchant_not_approved")
        branch = self.repo.get_branch(req.branch_id)
        if not branch or branch.get("merchant_id") != merchant_id:
            raise MarketplaceError("Şube bulunamadı veya bu satıcıya ait değil.", 404, "branch_not_found")
        prod = self.repo.get_catalog_product(req.catalog_product_id)
        if not prod or prod.get("moderation_status") != "approved":
            raise MarketplaceError("Yalnızca moderasyon onaylı canonical ürünlere teklif açılabilir.", 422, "product_not_approved")

        exp_check = validate_offer_expiry(req.expiry_date)
        if not exp_check.ok:
            raise MarketplaceError(exp_check.message, 422, exp_check.code)

        if req.compare_at_minor is not None and req.compare_at_minor < req.price_minor:
            raise MarketplaceError("İndirimsiz fiyat satış fiyatından düşük olamaz.", 422, "invalid_compare_price")

        modes = [m.value for m in req.fulfillment_modes]
        if FulfillmentType.COURIER.value in modes and not branch.get("courier_enabled"):
            raise MarketplaceError("Bu şubede hızlı kurye etkin değil.", 422, "branch_courier_disabled")

        return self.repo.upsert_offer(
            {
                "catalog_product_id": req.catalog_product_id,
                "merchant_id": merchant_id,
                "branch_id": req.branch_id,
                "sku_code": req.sku_code,
                "price_minor": req.price_minor,
                "compare_at_minor": req.compare_at_minor,
                "vat_rate": req.vat_rate,
                "currency": "TRY",
                "stock_qty": req.stock_qty,
                "expiry_date": req.expiry_date.isoformat() if req.expiry_date else None,
                "batch_lot_no": req.batch_lot_no,
                "fulfillment_modes": modes,
                "status": "out_of_stock" if req.stock_qty == 0 else req.status,
                "updated_at": datetime.now(timezone.utc).isoformat(),
            }
        )

    # ── 3. Alıcı Vitrini, BuyBox, AI Uyum & Rutin Sepeti ─────────────────────

    def _maps(self) -> tuple[dict[str, dict], dict[str, dict], dict[str, dict], dict[str, list[dict]]]:
        merchants = {m["id"]: m for m in self.repo.list_merchants()}
        branches = {b["id"]: b for b in self.repo.list_branches()}
        products = {p["id"]: p for p in self.repo.list_catalog_products()}
        offers_by_prod: dict[str, list[dict]] = {}
        for o in self.repo.list_offers():
            offers_by_prod.setdefault(o["catalog_product_id"], []).append(o)
        return merchants, branches, products, offers_by_prod

    def list_storefront_products(
        self,
        *,
        buyer_lat: Optional[float] = None,
        buyer_lng: Optional[float] = None,
        concern: Optional[str] = None,
        product_type: Optional[str] = None,
        step_band: Optional[str] = None,
        q: Optional[str] = None,
        courier_only: bool = False,
        pregnancy_or_breastfeeding: bool = False,
        routine_actives: Optional[list[str]] = None,
    ) -> list[dict[str, Any]]:
        merchants, branches, _, offers_by_prod = self._maps()
        out: list[dict[str, Any]] = []

        for prod in self.repo.list_catalog_products():
            if prod.get("moderation_status") != "approved":
                continue
            if product_type and str(prod.get("product_type") or "").lower() != product_type.strip().lower():
                continue
            ref = prod.get("external_ref") or {}
            concerns = [str(c).lower() for c in (ref.get("concerns") or [])]
            if concern and concern.strip().lower() not in concerns:
                continue
            if step_band:
                step = prod.get("step_order")
                if not isinstance(step, int):
                    continue
                b = step_band.strip().lower()
                if b == "cleanse" and not (step <= 15):
                    continue
                if b == "treat" and not (16 <= step <= 28):
                    continue
                if b == "moisturize" and not (29 <= step <= 35):
                    continue
                if b == "spf" and not (step >= 36):
                    continue
            if q:
                hay = " ".join(str(prod.get(k) or "") for k in ("name_tr", "name_en", "inci", "size_label", "slug")).casefold()
                if q.strip().casefold() not in hay:
                    continue

            ranked = rank_product_offers(
                offers=offers_by_prod.get(prod["id"], []),
                merchants_by_id=merchants,
                branches_by_id=branches,
                buyer_lat=buyer_lat,
                buyer_lng=buyer_lng,
            )
            if courier_only and not ranked["fastest_courier"]:
                continue

            compat = evaluate_skin_compatibility(
                product=prod,
                active_ingredients_in_routine=routine_actives,
                pregnancy_or_breastfeeding=pregnancy_or_breastfeeding,
            )
            out.append(
                {
                    "id": prod["id"],
                    "slug": prod["slug"],
                    "name_tr": prod["name_tr"],
                    "name_en": prod.get("name_en"),
                    "summary_tr": prod.get("summary_tr"),
                    "inci": prod.get("inci"),
                    "size_label": prod.get("size_label"),
                    "product_type": prod.get("product_type"),
                    "step_order": prod.get("step_order"),
                    "concerns": concerns,
                    "images": prod.get("images") or [],
                    "temp_sensitive": bool(prod.get("temp_sensitive")),
                    "fragile": bool(prod.get("fragile", True)),
                    "buybox_winner": ranked["buybox_winner"],
                    "fastest_courier": ranked["fastest_courier"],
                    "cheapest_cargo": ranked["cheapest_cargo"],
                    "offer_count": len(ranked["offers"]),
                    "compatibility": {
                        "level": compat.level,
                        "warnings": compat.warnings,
                        "detected_groups": compat.detected_groups,
                    },
                }
            )
        return out

    def get_storefront_product_detail(
        self,
        slug: str,
        *,
        buyer_lat: Optional[float] = None,
        buyer_lng: Optional[float] = None,
        skin_type_filter: Optional[str] = None,
        pregnancy_or_breastfeeding: bool = False,
        routine_actives: Optional[list[str]] = None,
    ) -> dict[str, Any]:
        prod = self.repo.get_catalog_product_by_slug(slug)
        if not prod or prod.get("moderation_status") != "approved":
            raise MarketplaceError("Ürün bulunamadı.", 404, "product_not_found")
        merchants, branches, _, offers_by_prod = self._maps()
        ranked = rank_product_offers(
            offers=offers_by_prod.get(prod["id"], []),
            merchants_by_id=merchants,
            branches_by_id=branches,
            buyer_lat=buyer_lat,
            buyer_lng=buyer_lng,
        )
        compat = evaluate_skin_compatibility(
            product=prod,
            active_ingredients_in_routine=routine_actives,
            pregnancy_or_breastfeeding=pregnancy_or_breastfeeding,
        )
        reviews = self.repo.list_reviews_for_product(prod["id"], skin_type=skin_type_filter)
        return {
            "product": prod,
            "buybox_winner": ranked["buybox_winner"],
            "fastest_courier": ranked["fastest_courier"],
            "cheapest_cargo": ranked["cheapest_cargo"],
            "offers": ranked["offers"],
            "compatibility": {
                "level": compat.level,
                "warnings": compat.warnings,
                "detected_groups": compat.detected_groups,
            },
            "reviews": reviews,
        }

    def build_routine_basket(self, req: RoutineBasketRequest) -> dict[str, Any]:
        merchants, branches, _, offers_by_prod = self._maps()
        return build_routine_basket_suggestions(
            routine_steps=req.routine_steps,
            products_out=req.products_out,
            catalog_products=self.repo.list_catalog_products(),
            offers_by_product=offers_by_prod,
            merchants_by_id=merchants,
            branches_by_id=branches,
            preference=req.preference,
            buyer_lat=req.buyer_lat,
            buyer_lng=req.buyer_lng,
            pregnancy_or_breastfeeding=req.pregnancy_or_breastfeeding,
            active_ingredients_in_routine=req.active_ingredients_in_routine,
        )

    # ── 4. Sepet Bölme, Atomik Checkout ve Ödeme Webhook ─────────────────────

    def _require_courier_available(self, lines: list[Any]) -> None:
        if any(getattr(line, "fulfillment_type", None) == FulfillmentType.COURIER for line in lines) and not courier_available():
            raise MarketplaceError("Hızlı kurye teslimatı şu an kullanılamıyor; kargo seçin.", 409, "courier_unavailable")

    def quote_cart(self, req: MarketplaceQuoteRequest) -> dict[str, Any]:
        self._require_courier_available(req.items)
        merchants, branches, products, _ = self._maps()
        offers = {o["id"]: o for o in self.repo.list_offers()}
        result = quote_split_cart(
            lines=req.items,
            offers_by_id=offers,
            products_by_id=products,
            merchants_by_id=merchants,
            branches_by_id=branches,
            commission_rules=self.repo.list_commission_rules(),
            buyer_lat=req.buyer_lat,
            buyer_lng=req.buyer_lng,
            ambient_temp_c=req.ambient_temp_c,
            is_rebi_plus=req.is_rebi_plus,
        )
        return {
            "sub_orders": [
                {
                    "group_key": s.group_key,
                    "merchant_id": s.merchant_id,
                    "merchant_name": s.merchant_name,
                    "seller": self._seller_identity(merchants.get(s.merchant_id) or {}),
                    "is_first_party": s.is_first_party,
                    "branch_id": s.branch_id,
                    "branch_name": s.branch_name,
                    "fulfillment_type": s.fulfillment_type,
                    "distance_m": s.distance_m,
                    "eta_minutes": s.eta_minutes,
                    "requires_thermal_packaging": s.requires_thermal_packaging,
                    "requires_fragile_packaging": s.requires_fragile_packaging,
                    "items": s.items,
                    "items_subtotal_minor": s.items_subtotal_minor,
                    "delivery_fee_buyer_minor": s.delivery_fee_buyer_minor,
                    "delivery_fee_merchant_minor": s.delivery_fee_merchant_minor,
                    "commission_total_minor": s.commission_total_minor,
                    "commission_vat_minor": s.commission_vat_minor,
                    "withholding_tax_minor": s.withholding_tax_minor,
                    "merchant_net_payout_minor": s.merchant_net_payout_minor,
                }
                for s in result["sub_orders"]
            ],
            "unavailable": result["unavailable"],
            "items_subtotal_minor": result["items_subtotal_minor"],
            "delivery_total_minor": result["delivery_total_minor"],
            "grand_total_minor": result["grand_total_minor"],
            "currency": result["currency"],
        }

    def _seller_identity(self, merchant: dict[str, Any]) -> dict[str, Any]:
        """Ön bilgilendirmede alıcıya gösterilen satıcı kimliği (Mesafeli Sözleşmeler Yönetmeliği m.5).

        Vergi numarası ve IBAN gösterilmez: şahıs satıcıda vergi no kimlik numarasıdır.
        """
        address = str(merchant.get("legal_address") or "").strip()
        # Eski kayıtlarda yasal adres yoksa ilk aktif şube adresi gösterilir.
        for b in (self.repo.list_branches(merchant.get("id")) if merchant.get("id") and not address else []):
            if b.get("is_active", True) and b.get("address_text"):
                address = _full_address(b)
                break
        return {
            "legal_name": merchant.get("legal_name") or "",
            "display_name": merchant.get("display_name") or "",
            "address": address,
            "mersis_no": merchant.get("mersis_no") or "",
            "kep_address": merchant.get("kep_address") or "",
            "email": merchant.get("contact_email") or "",
            "phone": merchant.get("contact_phone") or "",
            "is_first_party": bool(merchant.get("is_first_party")),
        }

    def _pre_info_snapshot(self, split: dict[str, Any], merchants: dict[str, dict], ship: Any) -> dict[str, Any]:
        """Sipariş anındaki ön bilgiler: satıcılar, ürünler, tutarlar, teslimat adresi. Kalıcı kayıt olarak saklanır."""
        return {
            "packages": [
                {
                    "seller": self._seller_identity(merchants.get(s.merchant_id) or {}),
                    "fulfillment_type": s.fulfillment_type,
                    "items": [
                        {
                            "name": it.get("name_tr"),
                            "size_label": it.get("size_label"),
                            "quantity": it.get("quantity"),
                            "unit_price_minor": it.get("unit_price_minor"),
                            "line_gross_minor": it.get("line_gross_minor"),
                            "vat_rate": it.get("vat_rate"),
                        }
                        for it in s.items
                    ],
                    "items_subtotal_minor": s.items_subtotal_minor,
                    "delivery_fee_minor": s.delivery_fee_buyer_minor,
                }
                for s in split["sub_orders"]
            ],
            "items_subtotal_minor": split["items_subtotal_minor"],
            "delivery_total_minor": split["delivery_total_minor"],
            "grand_total_minor": split["grand_total_minor"],
            "currency": split["currency"],
            "ship_to": {
                "recipient_name": ship.recipient_name,
                "city": ship.city,
                "district": ship.district,
                "address_line": ship.address_line,
            },
            "max_delivery_days": 30,
            "withdrawal_days": 14,
        }

    def _merchant_address(self, merchant: dict[str, Any]) -> str:
        """Alt üye işyeri adresi: yasal adres, yoksa ilk aktif şubenin açık adresi."""
        if str(merchant.get("legal_address") or "").strip():
            return str(merchant["legal_address"]).strip()
        for b in self.repo.list_branches(merchant["id"]):
            if b.get("is_active", True) and b.get("address_text"):
                return _full_address(b)
        # Şube henüz yoksa vergi dairesi bilgisi gider; iyzico gerçek adres ister (TODO: başvuruya adres alanı).
        return f"{merchant['tax_office']} / Türkiye"

    def _provider_tx_id(self, item: dict[str, Any]) -> str:
        """Kalemin ödeme kuruluşundaki işlem kimliği (onay/iade için). Sahte sağlayıcı dışında uydurulmaz."""
        tx = str(item.get("provider_payment_transaction_id") or "")
        if tx:
            return tx
        if self.payment_provider.name == "mock":
            return item["id"]
        raise MarketplaceError(
            "Ödeme işlem kaydı bulunamadı; işlem yönetim onayıyla yapılmalı.", 409, "payment_tx_missing"
        )

    def _fail_unstarted_order(self, order: dict[str, Any], sub_orders: list[dict[str, Any]]) -> None:
        """Ödeme sayfası açılamadı: stok bırakılır, sipariş ve alt siparişler başarısız olarak kapanır."""
        self.repo.release_reservations(order["id"])
        order["payment_status"] = "failed"
        self.repo.save_order(order)
        for sub in sub_orders:
            sub["status"] = assert_transition(sub["status"], SubOrderStatus.PAYMENT_FAILED).value
            self.repo.save_sub_order(sub)

    def checkout(
        self,
        req: MarketplaceCheckoutRequest,
        buyer_ip: str = "127.0.0.1",
        buyer_email: str = "",
    ) -> dict[str, Any]:
        if not req.pre_info_accepted or not req.distance_contract_accepted:
            raise MarketplaceError(
                "6502 sayılı Kanun gereği Ön Bilgilendirme ve Mesafeli Satış Sözleşmesi onayı zorunludur.",
                422,
                "sales_contract_required",
            )
        if not is_allowed_return_url(req.return_url):
            raise MarketplaceError("Geçersiz dönüş adresi.", 400, "invalid_return_url")
        self._require_courier_available(req.items)

        # Idempotency kontrolü: aynı anahtarla ikinci kez sipariş açılmaz.
        existing = self.repo.get_order_by_idempotency(req.idempotency_key)
        if existing:
            if str(existing.get("user_id")) != str(req.user_id):
                raise MarketplaceError("Bu sipariş anahtarı kullanılamaz.", 409, "idempotency_conflict")
            return {
                "order": existing,
                "sub_orders": self.repo.list_sub_orders(order_id=existing["id"]),
                "checkout_url": existing.get("checkout_url"),
                "idempotent_replay": True,
            }

        merchants, branches, products, _ = self._maps()
        offers = {o["id"]: o for o in self.repo.list_offers()}

        # Fraud kalkanı: satıcı üyesi kendi mağazasından sipariş veremez.
        for line in req.items:
            off = offers.get(line.offer_id)
            if off and self.repo.is_merchant_member(off["merchant_id"], req.user_id):
                raise MarketplaceError(
                    "Satıcı yetkilileri kendi mağazalarından sipariş veremez.",
                    403,
                    "self_purchase_prohibited",
                )

        split = quote_split_cart(
            lines=req.items,
            offers_by_id=offers,
            products_by_id=products,
            merchants_by_id=merchants,
            branches_by_id=branches,
            commission_rules=self.repo.list_commission_rules(),
            buyer_lat=req.shipping_address.lat,
            buyer_lng=req.shipping_address.lng,
            ambient_temp_c=req.ambient_temp_c,
            is_rebi_plus=req.is_rebi_plus,
        )
        if split["unavailable"] or not split["sub_orders"]:
            raise MarketplaceError(
                f"Sepette satın alınamayan ürün var: {split['unavailable']}",
                400,
                "cart_items_unavailable",
            )

        provider = self.payment_provider
        order_id = str(uuid.uuid4())
        order_no = f"RB-{datetime.now(timezone.utc).strftime('%Y%m%d')}-{secrets.token_hex(3).upper()}"

        # Atomik stok rezervasyonu (ya hep ya hiç)
        reserve_pairs: dict[str, int] = {}
        for sub in split["sub_orders"]:
            for it in sub.items:
                reserve_pairs[it["offer_id"]] = reserve_pairs.get(it["offer_id"], 0) + int(it["quantity"])

        ok_res, res_err = self.repo.reserve_stock_batch(
            user_id=req.user_id,
            checkout_session_id=order_id,
            items=list(reserve_pairs.items()),
            ttl_seconds=600,
        )
        if not ok_res:
            raise MarketplaceError(res_err or "Stok rezerve edilemedi.", 409, "stock_unavailable")

        now_iso = datetime.now(timezone.utc).isoformat()
        ship_snap = req.shipping_address.model_dump()
        ship_snap["phone_masked"] = mask_phone(req.shipping_address.phone)

        order_row = self.repo.save_order(
            {
                "id": order_id,
                "order_no": order_no,
                "user_id": req.user_id,
                "shipping_address_snapshot": ship_snap,
                "billing_address_snapshot": (req.billing_address.model_dump() if req.billing_address else ship_snap),
                "items_subtotal_minor": split["items_subtotal_minor"],
                "delivery_total_minor": split["delivery_total_minor"],
                "grand_total_minor": split["grand_total_minor"],
                "currency": split["currency"],
                "payment_status": "pending",
                "payment_provider": provider.name,
                "provider_payment_id": None,
                "checkout_url": None,
                "return_url": req.return_url,
                "buyer_email": buyer_email,
                "idempotency_key": req.idempotency_key,
                "sales_contract_snapshot": {
                    "version": req.sales_contract_version,
                    "pre_info_accepted": True,
                    "distance_contract_accepted": True,
                    "accepted_at": now_iso,
                    "buyer_ip_hash": hashlib.sha256(buyer_ip.encode("utf-8")).hexdigest()[:16],
                    "pre_info": self._pre_info_snapshot(split, merchants, req.shipping_address),
                },
                "created_at": now_iso,
            }
        )

        basket_items: list[SplitBasketItem] = []
        created_sub_orders: list[dict[str, Any]] = []
        created_items_by_id: dict[str, dict[str, Any]] = {}

        for idx, sub_q in enumerate(split["sub_orders"], start=1):
            sub_id = str(uuid.uuid4())
            sub_row = {
                "id": sub_id,
                "sub_order_no": f"{order_no}-{idx}",
                "order_id": order_id,
                "merchant_id": sub_q.merchant_id,
                "merchant_name": sub_q.merchant_name,
                "is_first_party": sub_q.is_first_party,
                "branch_id": sub_q.branch_id,
                "branch_name": sub_q.branch_name,
                "fulfillment_type": sub_q.fulfillment_type,
                "status": SubOrderStatus.PENDING_PAYMENT.value,
                "distance_m": sub_q.distance_m,
                "eta_minutes": sub_q.eta_minutes,
                "requires_thermal_packaging": sub_q.requires_thermal_packaging,
                "requires_fragile_packaging": sub_q.requires_fragile_packaging,
                "items_subtotal_minor": sub_q.items_subtotal_minor,
                "delivery_fee_buyer_minor": sub_q.delivery_fee_buyer_minor,
                "delivery_fee_merchant_minor": sub_q.delivery_fee_merchant_minor,
                "commission_total_minor": sub_q.commission_total_minor,
                "commission_vat_minor": sub_q.commission_vat_minor,
                "withholding_tax_minor": sub_q.withholding_tax_minor,
                "merchant_net_payout_minor": sub_q.merchant_net_payout_minor,
                "created_at": now_iso,
            }
            self.repo.save_sub_order(sub_row)
            created_sub_orders.append(sub_row)

            for item_dict, fin in zip(sub_q.items, sub_q.financials):
                item_id = str(uuid.uuid4())
                item_row = {
                    "id": item_id,
                    "sub_order_id": sub_id,
                    "offer_id": item_dict["offer_id"],
                    "catalog_product_id": item_dict["catalog_product_id"],
                    "product_snapshot": item_dict,
                    "quantity": fin.quantity,
                    "unit_price_minor": fin.unit_price_minor,
                    "line_gross_minor": fin.line_gross_minor,
                    "vat_rate": float(fin.vat_rate),
                    "line_net_excl_vat_minor": fin.line_net_excl_vat_minor,
                    "line_product_vat_minor": fin.line_product_vat_minor,
                    "commission_rate_bps": fin.commission_rate_bps,
                    "commission_minor": fin.commission_gross_minor,
                    "commission_net_minor": fin.commission_net_minor,
                    "commission_vat_minor": fin.commission_vat_minor,
                    "withholding_tax_minor": fin.withholding_tax_minor,
                    "merchant_delivery_share_minor": fin.merchant_delivery_share_minor,
                    "sub_merchant_payout_minor": fin.sub_merchant_payout_minor,
                    "is_first_party": fin.is_first_party,
                    "provider_payment_transaction_id": None,
                    "escrow_status": "held",
                    "created_at": now_iso,
                }
                self.repo.save_sub_order_item(item_row)
                created_items_by_id[item_id] = item_row

                basket_items.append(
                    SplitBasketItem(
                        item_id=item_id,
                        name=item_dict["name_tr"],
                        category="Skincare",
                        gross_price_minor=fin.line_gross_minor,
                        sub_merchant_key=None if sub_q.is_first_party else sub_q.sub_merchant_key,
                        sub_merchant_price_minor=fin.sub_merchant_payout_minor,
                    )
                )

            if int(sub_q.delivery_fee_buyer_minor or 0) > 0:
                basket_items.append(
                    SplitBasketItem(
                        item_id=f"delivery-{sub_id}",
                        name="Teslimat ücreti",
                        category="Shipping",
                        gross_price_minor=int(sub_q.delivery_fee_buyer_minor),
                        sub_merchant_key=None,
                        sub_merchant_price_minor=0,
                    )
                )

        basket_total = sum(i.gross_price_minor for i in basket_items)
        if basket_total != int(split["grand_total_minor"]):
            self._fail_unstarted_order(order_row, created_sub_orders)
            raise MarketplaceError("Sepet tutarı doğrulanamadı.", 500, "basket_total_mismatch")

        try:
            session = provider.init_checkout(
                order_id=order_id,
                order_no=order_no,
                user_id=req.user_id,
                buyer_name=req.shipping_address.recipient_name,
                buyer_email=buyer_email,
                buyer_phone=req.shipping_address.phone,
                buyer_ip=buyer_ip,
                shipping_address=ship_snap,
                basket_items=basket_items,
                grand_total_minor=split["grand_total_minor"],
                currency=split["currency"],
                return_url=req.return_url,
            )
        except Exception as exc:
            self._fail_unstarted_order(order_row, created_sub_orders)
            log.warning("Pazaryeri ödeme oturumu açılamadı: %s", type(exc).__name__)
            raise MarketplaceError("Ödeme oturumu başlatılamadı.", 502, "payment_init_failed")

        # Provider item transaction ID'lerini kaydet
        for item_id, tx_id in session.item_transaction_ids.items():
            if item_id in created_items_by_id:
                row = created_items_by_id[item_id]
                row["provider_payment_transaction_id"] = tx_id
                self.repo.save_sub_order_item(row)

        order_row["provider_payment_id"] = session.provider_payment_id
        order_row["checkout_url"] = session.checkout_url
        order_row = self.repo.save_order(order_row)

        return {
            "order": order_row,
            "sub_orders": created_sub_orders,
            "checkout_url": session.checkout_url,
            "idempotent_replay": False,
        }

    def _item_row_to_financials(self, row: dict[str, Any]) -> ItemFinancialBreakdown:
        from decimal import Decimal

        return ItemFinancialBreakdown(
            quantity=int(row["quantity"]),
            unit_price_minor=int(row["unit_price_minor"]),
            line_gross_minor=int(row["line_gross_minor"]),
            vat_rate=Decimal(str(row["vat_rate"])),
            line_net_excl_vat_minor=int(row["line_net_excl_vat_minor"]),
            line_product_vat_minor=int(row["line_product_vat_minor"]),
            commission_rule_name="recorded",
            commission_rate_bps=int(row["commission_rate_bps"]),
            commission_gross_minor=int(row["commission_minor"]),
            commission_net_minor=int(row["commission_net_minor"]),
            commission_vat_minor=int(row["commission_vat_minor"]),
            withholding_tax_minor=int(row["withholding_tax_minor"]),
            merchant_delivery_share_minor=int(row["merchant_delivery_share_minor"]),
            sub_merchant_payout_minor=int(row["sub_merchant_payout_minor"]),
            is_first_party=bool(row["is_first_party"]),
        )

    def reconcile_checkout(self, token: str) -> dict[str, Any]:
        """Ödeme sayfası sonucunu sağlayıcıdan sorar; tutar/sepet eşleşirse siparişi ödendi ya da başarısız yapar.

        Aynı token için tekrar çağrı (geri dönüş + bildirim) idempotenttir. Tutar veya sepet uyuşmazsa sipariş
        ilerletilmez, yönetim için işaretlenir.
        """
        token = (token or "").strip()
        if not token or len(token) > 200:
            raise MarketplaceError("Geçersiz ödeme anahtarı.", 400, "invalid_token")
        order = self.repo.get_order_by_provider_payment_id(token)
        if not order:
            raise MarketplaceError("Ödeme kaydına ait sipariş bulunamadı.", 404, "order_not_found")
        if order.get("payment_status") in ("paid", "failed", "refunded", "partially_refunded"):
            return {"order": order, "payment_status": order["payment_status"], "duplicate": True}

        provider = self.payment_provider
        result = provider.retrieve_checkout(token=token, conversation_id=order["id"])
        if result.status == "pending":
            return {"order": order, "payment_status": "pending"}

        mismatch = []
        if result.status == "paid":
            if int(result.paid_minor) != int(order["grand_total_minor"]):
                mismatch.append("amount")
            if result.basket_id and result.basket_id != order.get("order_no"):
                mismatch.append("basket")
            if result.currency and result.currency.upper() != str(order.get("currency") or "TRY").upper():
                mismatch.append("currency")
        if mismatch:
            order["needs_attention"] = True
            order["payment_mismatch"] = mismatch
            self.repo.save_order(order)
            self.repo.append_audit_log(
                actor_id="system",
                actor_role="system",
                action="payment_mismatch",
                entity_type="order",
                entity_id=order["id"],
                meta={"mismatch": mismatch, "paid_minor": result.paid_minor, "basket_id": result.basket_id},
            )
            return {"order": order, "payment_status": "review"}

        out = self.handle_payment_webhook(
            provider=provider.name,
            provider_event_id=f"checkout:{token}",
            provider_payment_id=token,
            status=result.status,
            item_transaction_ids=result.item_transaction_ids,
        )
        fresh = self.repo.get_order(order["id"]) or order
        if result.provider_payment_id and result.provider_payment_id != token:
            fresh["provider_payment_ref"] = result.provider_payment_id
            fresh = self.repo.save_order(fresh)
        return {"order": fresh, "payment_status": fresh.get("payment_status"), **{k: v for k, v in out.items() if k == "duplicate"}}

    def handle_payment_webhook(
        self,
        *,
        provider: str,
        provider_event_id: str,
        provider_payment_id: str,
        status: str,
        item_transaction_ids: Optional[dict[str, str]] = None,
    ) -> dict[str, Any]:
        """Idempotent ödeme onayı: stoğu düşer, alt siparişleri `paid` yapar ve çift taraflı yevmiye yazar."""
        if not self.repo.record_webhook_once(provider, provider_event_id):
            return {"processed": False, "duplicate": True}

        order = self.repo.get_order_by_provider_payment_id(provider_payment_id)
        if not order:
            raise MarketplaceError("Ödeme kaydına ait sipariş bulunamadı.", 404, "order_not_found")

        sub_orders = self.repo.list_sub_orders(order_id=order["id"])

        if status != "paid":
            self.repo.release_reservations(order["id"])
            order["payment_status"] = "failed"
            self.repo.save_order(order)
            for sub in sub_orders:
                sub["status"] = assert_transition(sub["status"], SubOrderStatus.PAYMENT_FAILED).value
                self.repo.save_sub_order(sub)
            return {"processed": True, "order_id": order["id"], "payment_status": "failed"}

        # Ödeme başarılı: stok rezervasyonlarını kesin düşüme çevir
        consumed = self.repo.consume_reservations(order["id"])
        reserved_offers = {
            it["offer_id"] for sub in sub_orders for it in self.repo.list_sub_order_items(sub["id"])
        }
        order["payment_status"] = "paid"
        if consumed < len(reserved_offers):
            # Rezervasyon süresi ödeme bitmeden dolmuş: para alındı ama stok ayrılmamış olabilir (fazla satış).
            # Sipariş sessizce ilerlemez; yönetim stok/iade kararı verene kadar işaretli kalır.
            order["stock_shortfall"] = len(reserved_offers) - consumed
            order["needs_attention"] = True
            self.repo.append_audit_log(
                actor_id="system",
                actor_role="system",
                action="payment_stock_shortfall",
                entity_type="order",
                entity_id=order["id"],
                meta={"expected": len(reserved_offers), "consumed": consumed},
            )
        self.repo.save_order(order)

        for sub in sub_orders:
            sub["status"] = assert_transition(sub["status"], SubOrderStatus.PAID).value
            branch = self.repo.get_branch(sub["branch_id"]) or {}
            deadlines = compute_paid_deadlines(
                fulfillment_type=sub["fulfillment_type"],
                ship_sla_hours=int(branch.get("max_ship_sla_hours") or 48),
            )
            sub.update(deadlines)
            self.repo.save_sub_order(sub)

            items = self.repo.list_sub_order_items(sub["id"])
            if item_transaction_ids:
                for it in items:
                    if it["id"] in item_transaction_ids:
                        it["provider_payment_transaction_id"] = item_transaction_ids[it["id"]]
                        self.repo.save_sub_order_item(it)

            fins = [self._item_row_to_financials(it) for it in items]
            journal = build_sale_journal(
                sub_order_id=sub["id"],
                merchant_id=sub["merchant_id"],
                items=fins,
                buyer_delivery_fee_minor=int(sub.get("delivery_fee_buyer_minor") or 0),
                currency=order.get("currency") or "TRY",
            )
            self.repo.append_ledger_batch(journal)

        return {"processed": True, "order_id": order["id"], "payment_status": "paid", "sub_orders_count": len(sub_orders)}

    # ── 5. Satıcı Kabul/Red & Çift Lojistik Dispatch ─────────────────────────

    def merchant_decide_sub_order(
        self,
        merchant_id: str,
        sub_order_id: str,
        req: SubOrderDecisionRequest,
    ) -> dict[str, Any]:
        sub = self.repo.get_sub_order(sub_order_id)
        if not sub or sub["merchant_id"] != merchant_id:
            raise MarketplaceError("Alt sipariş bulunamadı.", 404, "sub_order_not_found")

        if req.accept:
            sub["status"] = assert_transition(sub["status"], SubOrderStatus.ACCEPTED).value
            sub["accepted_at"] = datetime.now(timezone.utc).isoformat()
            return self.repo.save_sub_order(sub)

        # Red: Yalnızca bu alt sipariş iptal edilir, item-level iade + stok iadesi + ters yevmiye!
        sub["status"] = assert_transition(sub["status"], SubOrderStatus.AUTO_CANCELLED).value
        sub["cancel_reason"] = req.reason or "Satıcı tarafından reddedildi."
        self.repo.save_sub_order(sub)

        items = self.repo.list_sub_order_items(sub["id"])
        for it in items:
            self.repo.restore_stock_for_item(it["offer_id"], int(it["quantity"]))
            tx_id = self._provider_tx_id(it)
            self.payment_provider.refund_item(provider_transaction_id=tx_id, amount_minor=int(it["line_gross_minor"]))
            it["escrow_status"] = "refunded"
            self.repo.save_sub_order_item(it)

        fins = [self._item_row_to_financials(it) for it in items]
        rev_journal = build_refund_journal(
            sub_order_id=sub["id"],
            merchant_id=sub["merchant_id"],
            items=fins,
            refund_buyer_delivery_minor=int(sub.get("delivery_fee_buyer_minor") or 0),
            already_released_from_escrow=False,
        )
        self.repo.append_ledger_batch(rev_journal)
        self._refresh_parent_order_payment_status(sub["order_id"])
        return sub

    def dispatch_sub_order_logistics(
        self,
        merchant_id: str,
        sub_order_id: str,
        req: DispatchLogisticsRequest,
    ) -> dict[str, Any]:
        sub = self.repo.get_sub_order(sub_order_id)
        if not sub or sub["merchant_id"] != merchant_id:
            raise MarketplaceError("Alt sipariş bulunamadı.", 404, "sub_order_not_found")

        # accepted -> preparing -> ready_for_pickup
        if sub["status"] == SubOrderStatus.ACCEPTED.value:
            sub["status"] = assert_transition(sub["status"], SubOrderStatus.PREPARING).value
        sub["status"] = assert_transition(sub["status"], SubOrderStatus.READY_FOR_PICKUP).value
        sub["ready_at"] = datetime.now(timezone.utc).isoformat()

        order = self.repo.get_order(sub["order_id"])
        branch = self.repo.get_branch(sub["branch_id"]) or {}
        if not order:
            raise MarketplaceError("Üst sipariş bulunamadı.", 404, "order_not_found")

        if sub["fulfillment_type"] == FulfillmentType.CARGO.value and req.tracking_number:
            # Elle kargo: satıcı paketi kendi anlaşmasıyla verdi; paket yolda sayılır.
            carrier = (req.carrier_code or "").strip().lower()
            if carrier not in SUPPORTED_CARRIERS:
                raise MarketplaceError("Kargo firmasını seçin.", 422, "carrier_required")
            sub["status"] = assert_transition(sub["status"], SubOrderStatus.IN_TRANSIT).value
            shipment = self.repo.save_cargo_shipment(
                {
                    "id": str(uuid.uuid4()),
                    "sub_order_id": sub["id"],
                    "provider": "manual",
                    "carrier_code": carrier,
                    "tracking_number": req.tracking_number.strip().upper(),
                    "desi": 1.0,
                    "actual_cost_minor": 0,
                    "status": "in_transit",
                    "events": [{"status": "in_transit", "at": sub["ready_at"]}],
                }
            )
            self.repo.save_sub_order(sub)
            return {"sub_order": sub, "cargo_shipment": shipment}

        if sub["fulfillment_type"] == FulfillmentType.CARGO.value:
            try:
                cargo = get_cargo_provider()
            except CargoProviderUnavailable:
                raise MarketplaceError(
                    "Kargo entegrasyonu yok; kargo firmasını ve takip numarasını girin.", 409, "tracking_number_required"
                ) from None
            items = self.repo.list_sub_order_items(sub["id"])
            total_weight = sum(int((it["product_snapshot"].get("weight_grams") or 150)) * int(it["quantity"]) for it in items)
            label = cargo.create_label(
                sub_order_no=sub["sub_order_no"],
                carrier_code=req.carrier_code or "kolaygelsin",
                sender_branch=branch,
                recipient_address=order["shipping_address_snapshot"],
                desi=1.0,
                weight_grams=max(100, total_weight),
            )
            shipment = self.repo.save_cargo_shipment(
                {
                    "id": str(uuid.uuid4()),
                    "sub_order_id": sub["id"],
                    "provider": label.provider,
                    "carrier_code": label.carrier_code,
                    "external_shipment_id": label.external_shipment_id,
                    "campaign_barcode": label.campaign_barcode,
                    "tracking_number": label.tracking_number,
                    "label_pdf_url": label.label_pdf_url,
                    "desi": 1.0,
                    "actual_cost_minor": label.estimated_cost_minor,
                    "status": "label_created",
                    "events": [{"status": "label_created", "at": sub["ready_at"]}],
                }
            )
            self.repo.save_sub_order(sub)
            return {"sub_order": sub, "cargo_shipment": shipment}

        # Hızlı Kurye modu: Hibrit orkestratör + 4 haneli teslim PIN kodu
        orchestrator = get_courier_orchestrator()
        dispatch = orchestrator.dispatch_for_branch(
            sub_order_no=sub["sub_order_no"],
            pickup_branch=branch,
            dropoff_address=order["shipping_address_snapshot"],
            eta_minutes=int(sub.get("eta_minutes") or 35),
            requested_provider=req.courier_provider,
            own_courier_name=req.own_courier_name,
            own_courier_phone=req.own_courier_phone,
        )
        raw_pin, pin_hash = generate_delivery_pin()
        delivery = self.repo.save_courier_delivery(
            {
                "id": str(uuid.uuid4()),
                "sub_order_id": sub["id"],
                "dispatch_mode": dispatch.dispatch_mode,
                "provider": dispatch.provider,
                "external_job_id": dispatch.external_job_id,
                "quoted_fee_minor": dispatch.quoted_fee_minor,
                "actual_fee_minor": dispatch.quoted_fee_minor,
                "courier_name": dispatch.courier_name,
                "courier_masked_phone": dispatch.courier_masked_phone,
                "last_lat": branch.get("lat"),
                "last_lng": branch.get("lng"),
                "eta_minutes": dispatch.eta_minutes,
                "delivery_pin_hash": pin_hash,
                "own_courier_token_hash": dispatch.own_courier_token_hash,
                "status": "assigned",
                "events": [{"status": "assigned", "at": sub["ready_at"]}],
            }
        )
        # Kurye atandığı için doğrudan yola çıktıya geçebilir (veya pick-up webhook ile)
        sub["status"] = assert_transition(sub["status"], SubOrderStatus.IN_TRANSIT).value
        self.repo.save_sub_order(sub)

        res: dict[str, Any] = {
            "sub_order": sub,
            "courier_delivery": {k: v for k, v in delivery.items() if k not in ("delivery_pin_hash", "own_courier_token_hash")},
            # PIN yalnızca alıcıya gösterilir (burada sandbox/bildirim tetikleme için döner)
            "buyer_delivery_pin": raw_pin,
        }
        if dispatch.own_courier_token:
            res["own_courier_pwa_token"] = dispatch.own_courier_token
        return res

    # ── 6. Kurye Canlı Konum & 4 Haneli PIN Teslimat + Kargo Webhook ─────────

    def _verify_courier_token(self, delivery: dict[str, Any], token: Optional[str]) -> None:
        if delivery.get("dispatch_mode") == "own_courier" and delivery.get("own_courier_token_hash"):
            if not token:
                raise MarketplaceError("Kurye erişim anahtarı (X-Courier-Token) eksik.", 401, "courier_token_missing")
            candidate = hashlib.sha256(token.strip().encode("utf-8")).hexdigest()
            if candidate != delivery["own_courier_token_hash"]:
                raise MarketplaceError("Geçersiz kurye erişim anahtarı.", 403, "courier_token_invalid")

    def update_courier_location(
        self,
        delivery_id: str,
        req: CourierLocationUpdateRequest,
        courier_token: Optional[str] = None,
    ) -> dict[str, Any]:
        delivery = self.repo.get_courier_delivery(delivery_id)
        if not delivery:
            raise MarketplaceError("Kurye teslimatı bulunamadı.", 404, "delivery_not_found")
        self._verify_courier_token(delivery, courier_token)
        delivery["last_lat"] = req.lat
        delivery["last_lng"] = req.lng
        delivery["last_location_at"] = datetime.now(timezone.utc).isoformat()
        if req.eta_minutes is not None:
            delivery["eta_minutes"] = req.eta_minutes
        delivery["status"] = "picked_up"
        saved = self.repo.save_courier_delivery(delivery)
        return {k: v for k, v in saved.items() if k not in ("delivery_pin_hash", "own_courier_token_hash")}

    def complete_courier_delivery(
        self,
        delivery_id: str,
        req: CourierCompleteRequest,
        courier_token: Optional[str] = None,
    ) -> dict[str, Any]:
        delivery = self.repo.get_courier_delivery(delivery_id)
        if not delivery:
            raise MarketplaceError("Kurye teslimatı bulunamadı.", 404, "delivery_not_found")
        self._verify_courier_token(delivery, courier_token)
        if not verify_delivery_pin(req.pin, delivery["delivery_pin_hash"]):
            raise MarketplaceError("Teslimat PIN kodu hatalı! Paket teslim edilemez.", 400, "invalid_delivery_pin")

        now_iso = datetime.now(timezone.utc).isoformat()
        delivery["status"] = "delivered"
        delivery["proof_photo_url"] = req.proof_photo_url
        delivery["events"] = list(delivery.get("events") or []) + [{"status": "delivered", "at": now_iso}]
        self.repo.save_courier_delivery(delivery)

        sub = self.repo.get_sub_order(delivery["sub_order_id"])
        if not sub:
            raise MarketplaceError("Alt sipariş bulunamadı.", 404, "sub_order_not_found")
        sub["status"] = assert_transition(sub["status"], SubOrderStatus.DELIVERED).value
        sub["delivered_at"] = now_iso
        sub["escrow_release_at"] = compute_escrow_release_at(fulfillment_type=FulfillmentType.COURIER)
        self.repo.save_sub_order(sub)
        return {"sub_order": sub, "delivery_status": "delivered"}

    def merchant_update_shipment(self, merchant_id: str, sub_order_id: str, status: str) -> dict[str, Any]:
        """Elle girilen kargoda (entegrasyon bildirimi yok) satıcı teslimi işaretler."""
        sub = self.repo.get_sub_order(sub_order_id)
        if not sub or sub["merchant_id"] != merchant_id:
            raise MarketplaceError("Alt sipariş bulunamadı.", 404, "sub_order_not_found")
        shipment = self.repo.get_cargo_shipment(sub_order_id)
        if not shipment or shipment.get("provider") != "manual":
            raise MarketplaceError("Bu gönderinin durumu kargo firmasından gelir.", 409, "shipment_not_manual")
        return self.handle_cargo_webhook(sub_order_id=sub_order_id, status=status)

    def merchant_update_offer(self, merchant_id: str, offer_id: str, req: Any) -> dict[str, Any]:
        offer = self.repo.get_offer(offer_id)
        if not offer or offer.get("merchant_id") != merchant_id:
            raise MarketplaceError("Ürün teklifi bulunamadı.", 404, "offer_not_found")
        if req.price_minor is not None:
            offer["price_minor"] = int(req.price_minor)
        if req.stock_qty is not None:
            offer["stock_qty"] = int(req.stock_qty)
        if req.status is not None:
            offer["status"] = req.status
        saved = self.repo.upsert_offer(offer)
        self.repo.append_audit_log(
            actor_id=merchant_id,
            actor_role="merchant",
            action="offer_quick_update",
            entity_type="merchant_offer",
            entity_id=offer_id,
            meta={k: v for k, v in (("price_minor", req.price_minor), ("stock_qty", req.stock_qty), ("status", req.status)) if v is not None},
        )
        return saved

    def admin_review_order(self, order_id: str, note: str, admin_id: str) -> dict[str, Any]:
        order = self.repo.get_order(order_id)
        if not order:
            raise MarketplaceError("Sipariş bulunamadı.", 404, "order_not_found")
        order["needs_attention"] = False
        order["attention_note"] = note
        saved = self.repo.save_order(order)
        self.repo.append_audit_log(
            actor_id=admin_id, actor_role="admin", action="order_reviewed", entity_type="order", entity_id=order_id, meta={"note": note}
        )
        return saved

    def admin_add_member(self, merchant_id: str, user_id: str, role: str, admin_id: str) -> dict[str, Any]:
        if not self.repo.get_merchant(merchant_id):
            raise MarketplaceError("Satıcı bulunamadı.", 404, "merchant_not_found")
        self.repo.add_merchant_member(merchant_id, user_id, role)
        self.repo.append_audit_log(
            actor_id=admin_id, actor_role="admin", action="merchant_member_added", entity_type="merchant", entity_id=merchant_id,
            meta={"user_id": user_id, "role": role},
        )
        return {"merchant_id": merchant_id, "user_id": user_id, "role": role}

    def handle_cargo_webhook(self, *, sub_order_id: str, status: str) -> dict[str, Any]:
        sub = self.repo.get_sub_order(sub_order_id)
        shipment = self.repo.get_cargo_shipment(sub_order_id)
        if not sub or not shipment:
            raise MarketplaceError("Kargo gönderisi bulunamadı.", 404, "shipment_not_found")

        now_iso = datetime.now(timezone.utc).isoformat()
        shipment["status"] = status
        shipment["events"] = list(shipment.get("events") or []) + [{"status": status, "at": now_iso}]
        self.repo.save_cargo_shipment(shipment)

        if status in ("picked_up", "in_transit", "out_for_delivery") and sub["status"] == SubOrderStatus.READY_FOR_PICKUP.value:
            sub["status"] = assert_transition(sub["status"], SubOrderStatus.IN_TRANSIT).value
            self.repo.save_sub_order(sub)
        elif status == "delivered":
            if sub["status"] == SubOrderStatus.READY_FOR_PICKUP.value:
                sub["status"] = assert_transition(sub["status"], SubOrderStatus.IN_TRANSIT).value
            sub["status"] = assert_transition(sub["status"], SubOrderStatus.DELIVERED).value
            sub["delivered_at"] = now_iso
            sub["escrow_release_at"] = compute_escrow_release_at(fulfillment_type=FulfillmentType.CARGO)
            self.repo.save_sub_order(sub)

        return {"sub_order": sub, "cargo_shipment": shipment}

    # ── 7. Alıcı Teslim Onayı (Escrow Approval) & İade/Uyuşmazlık Hakemliği ──

    def confirm_delivery_and_release_escrow(self, sub_order_id: str, buyer_user_id: str) -> dict[str, Any]:
        sub = self.repo.get_sub_order(sub_order_id)
        if not sub:
            raise MarketplaceError("Alt sipariş bulunamadı.", 404, "sub_order_not_found")
        order = self.repo.get_order(sub["order_id"])
        if not order or order["user_id"] != buyer_user_id:
            raise MarketplaceError("Bu sipariş üzerinde işlem yetkiniz yok.", 403, "forbidden")

        return self._complete_and_release(sub)

    def _complete_and_release(self, sub: dict[str, Any]) -> dict[str, Any]:
        """Teslim edilen paketi tamamlar ve satıcı hak edişini havuzdan serbest bırakır."""
        sub["status"] = assert_transition(sub["status"], SubOrderStatus.COMPLETED).value
        sub["completed_at"] = datetime.now(timezone.utc).isoformat()
        self.repo.save_sub_order(sub)

        items = self.repo.list_sub_order_items(sub["id"])
        release_total = 0
        for it in items:
            if it.get("escrow_status") in ("approved", "refunded"):
                continue
            if not it.get("is_first_party"):
                tx_id = self._provider_tx_id(it)
                self.payment_provider.approve_item(provider_transaction_id=tx_id)
                release_total += int(it["sub_merchant_payout_minor"])
            it["escrow_status"] = "approved"
            self.repo.save_sub_order_item(it)

        if release_total > 0:
            batch = build_escrow_release_journal(
                sub_order_id=sub["id"],
                merchant_id=sub["merchant_id"],
                amount_minor=release_total,
            )
            self.repo.append_ledger_batch(batch)

        return {"sub_order": sub, "escrow_released_minor": release_total}

    def release_due_escrow(self, now: Optional[datetime] = None, limit: int = 200) -> dict[str, Any]:
        """Alıcı teslim onayı vermese de itiraz süresi (kargo 72 sa, kurye 24 sa) dolan paketleri tamamlar.

        Açık talebi olan paket `dispute_opened` durumundadır, buraya hiç düşmez. Bir paketteki hata (ör. ödeme
        kuruluşu geçici olarak yanıt vermedi) diğerlerini durdurmaz; sonraki turda yeniden denenir.
        """
        now = now or datetime.now(timezone.utc)
        released, failed, total = [], [], 0
        for sub in self.repo.list_sub_orders(status=SubOrderStatus.DELIVERED.value):
            if len(released) + len(failed) >= limit:
                break
            raw = sub.get("escrow_release_at")
            if not raw:
                continue
            try:
                due = datetime.fromisoformat(str(raw).replace("Z", "+00:00"))
            except ValueError:
                continue
            if due.tzinfo is None:
                due = due.replace(tzinfo=timezone.utc)
            if due > now:
                continue
            try:
                res = self._complete_and_release(sub)
            except Exception as exc:  # noqa: BLE001 — tek paket diğerlerini durdurmasın
                failed.append({"sub_order_id": sub["id"], "error": type(exc).__name__})
                continue
            released.append(sub["id"])
            total += int(res["escrow_released_minor"])
            self.repo.append_audit_log(
                actor_id="system", actor_role="system", action="escrow_auto_released", entity_type="sub_order",
                entity_id=sub["id"], meta={"released_minor": res["escrow_released_minor"]},
            )
        return {"completed": released, "failed": failed, "released_minor": total}

    def open_dispute(self, sub_order_id: str, req: OpenDisputeRequest) -> dict[str, Any]:
        sub = self.repo.get_sub_order(sub_order_id)
        if not sub:
            raise MarketplaceError("Alt sipariş bulunamadı.", 404, "sub_order_not_found")
        order = self.repo.get_order(sub["order_id"])
        if not order or order["user_id"] != req.user_id:
            raise MarketplaceError("Bu sipariş için uyuşmazlık açma yetkiniz yok.", 403, "forbidden")
        if sub["status"] == SubOrderStatus.DISPUTE_OPENED.value:
            raise MarketplaceError("Bu paket için açık bir talebin var; sonuçlanınca bildirilecek.", 409, "dispute_already_open")
        if sub["status"] not in (SubOrderStatus.DELIVERED.value, SubOrderStatus.COMPLETED.value):
            raise MarketplaceError("İade/uyuşmazlık yalnızca teslim edilmiş siparişlerde açılabilir.", 409, "not_delivered")
        after_completion = sub["status"] == SubOrderStatus.COMPLETED.value
        if after_completion and self.repo.list_disputes_for_sub(sub["id"]):
            # Karara bağlanmış talep yeniden açılmaz; itiraz tüketici hakem heyetine ya da destek e-postasına.
            raise MarketplaceError(
                "Bu paket için talebin sonuçlandı; yeni bir sorun için destek adresine yaz.", 409, "dispute_already_decided"
            )
        if req.sub_order_item_id and not any(it["id"] == req.sub_order_item_id for it in self.repo.list_sub_order_items(sub["id"])):
            raise MarketplaceError("Ürün bu pakette yok.", 422, "item_not_in_sub_order")
        if req.reason != DisputeReason.UNOPENED_WITHDRAWAL and len((req.description or "").strip()) < 10:
            raise MarketplaceError("Sorunu birkaç cümleyle anlatın.", 422, "description_required")
        if any(not is_own_return_photo(p, req.user_id, sub["id"]) for p in req.evidence_photos):
            raise MarketplaceError("Fotoğraflar bu paket için yüklenmiş olmalı.", 422, "invalid_evidence_photo")

        delivered_at = datetime.fromisoformat(sub["delivered_at"]) if sub.get("delivered_at") else datetime.now(timezone.utc)
        days_since = max(0, (datetime.now(timezone.utc) - delivered_at).days)
        if days_since > DEFECT_CLAIM_DAYS:
            raise MarketplaceError("Ayıplı ürün bildirimi için 2 yıllık süre dolmuş.", 422, "defect_claim_expired")

        decision = evaluate_return_eligibility(
            reason=req.reason,
            hygiene_seal_intact=req.hygiene_seal_intact,
            days_since_delivery=days_since,
        )
        if not decision.eligible:
            raise MarketplaceError(decision.explanation, 422, decision.code)

        # Havuzu dondur (disapprove) + durumu dispute_opened yap
        sub["status"] = assert_transition(sub["status"], SubOrderStatus.DISPUTE_OPENED).value
        self.repo.save_sub_order(sub)

        items = self.repo.list_sub_order_items(sub["id"])
        for it in items:
            if req.sub_order_item_id and it["id"] != req.sub_order_item_id:
                continue
            # Tamamlanmış pakette para satıcıya aktarılmıştır: havuz durumu korunur (iade satıcı bakiyesinden düşer).
            if not after_completion:
                it["escrow_status"] = "disputed"
                self.repo.save_sub_order_item(it)
            if decision.auto_freeze_merchant_offer:
                off = self.repo.get_offer(it["offer_id"])
                if off:
                    off["status"] = "suspended"
                    self.repo.upsert_offer(off)

        dispute = self.repo.save_dispute(
            {
                "id": str(uuid.uuid4()),
                "sub_order_id": sub_order_id,
                "sub_order_item_id": req.sub_order_item_id,
                "buyer_id": req.user_id,
                "reason": req.reason.value,
                "hygiene_seal_intact": req.hygiene_seal_intact,
                "description": req.description,
                "evidence_photos": req.evidence_photos,
                "status": (
                    DisputeStatus.ADMIN_ARBITRATION.value
                    if decision.route_to_admin
                    else DisputeStatus.MERCHANT_REVIEW.value
                ),
                "policy_code": decision.code,
                "after_completion": after_completion,
                "auto_frozen_offer": decision.auto_freeze_merchant_offer,
                "created_at": datetime.now(timezone.utc).isoformat(),
            }
        )
        return dispute

    _OPEN_DISPUTE = frozenset({"opened", "merchant_review", "return_shipping", "admin_arbitration"})

    def _merchant_dispute(self, merchant_id: str, dispute_id: str) -> tuple[dict[str, Any], dict[str, Any]]:
        dispute = self.repo.get_dispute(dispute_id)
        sub = self.repo.get_sub_order(dispute["sub_order_id"]) if dispute else None
        if not dispute or not sub or sub["merchant_id"] != merchant_id:
            raise MarketplaceError("İade talebi bulunamadı.", 404, "dispute_not_found")
        return dispute, sub

    def upload_return_photo(self, sub_order_id: str, user_id: str, filename: str, contents: bytes) -> dict[str, Any]:
        from marketplace import return_photos as rp

        sub = self.repo.get_sub_order(sub_order_id)
        order = self.repo.get_order(sub["order_id"]) if sub else None
        if not sub or not order or order.get("user_id") != user_id:
            raise MarketplaceError("Paket bulunamadı.", 404, "sub_order_not_found")
        if sub["status"] not in (SubOrderStatus.DELIVERED.value, SubOrderStatus.COMPLETED.value):
            raise MarketplaceError("Fotoğraf yalnız teslim edilmiş paket için yüklenir.", 409, "not_delivered")
        ext = filename.rsplit(".", 1)[-1].lower() if "." in (filename or "") else ""
        if ext not in rp.MIME:
            raise MarketplaceError("İzin verilen biçimler: jpeg, png, webp, heic.", 400, "photo_type")
        if len(contents) > rp.MAX_BYTES:
            raise MarketplaceError("Fotoğraf çok büyük (en fazla 5 MB).", 400, "photo_too_large")
        if not contents or not rp.content_matches(contents, ext):
            raise MarketplaceError("Dosya bir fotoğraf gibi görünmüyor.", 400, "photo_content")
        path = rp.build_path(user_id, sub_order_id, ext)
        try:
            rp.get_photo_store(self.repo).upload(path, contents, rp.MIME[ext])
        except Exception as exc:  # noqa: BLE001
            raise MarketplaceError("Fotoğraf yüklenemedi; biraz sonra yeniden dene.", 502, "photo_upload_failed") from exc
        return {"path": path}

    def merchant_respond_dispute(self, merchant_id: str, dispute_id: str, accept: bool, note: str) -> dict[str, Any]:
        """Satıcı yanıtı: kabul (cayma → iade kargosu beklenir; ayıplı → hemen iade) ya da itiraz (Rebi karar verir).

        Satıcı talebi kendisi reddedemez: alıcıyı korumak için ret yalnız yönetimden çıkar.
        """
        dispute, _sub = self._merchant_dispute(merchant_id, dispute_id)
        if dispute.get("status") != DisputeStatus.MERCHANT_REVIEW.value:
            raise MarketplaceError("Bu talep şu an satıcı yanıtı beklemiyor.", 409, "dispute_not_in_merchant_review")
        dispute["merchant_note"] = note
        if not accept:
            dispute["status"] = DisputeStatus.ADMIN_ARBITRATION.value
            saved = self.repo.save_dispute(dispute)
            self.repo.append_audit_log(
                actor_id=merchant_id, actor_role="merchant", action="dispute_objected", entity_type="return_dispute",
                entity_id=dispute_id, meta={},
            )
            return saved
        if dispute.get("reason") == DisputeReason.UNOPENED_WITHDRAWAL.value:
            dispute["status"] = DisputeStatus.RETURN_SHIPPING.value
            saved = self.repo.save_dispute(dispute)
            self.repo.append_audit_log(
                actor_id=merchant_id, actor_role="merchant", action="dispute_accepted_awaiting_return",
                entity_type="return_dispute", entity_id=dispute_id, meta={},
            )
            return saved
        self.repo.save_dispute(dispute)
        return self._settle_dispute(dispute_id, True, note, actor_id=merchant_id, actor_role="merchant")

    def merchant_return_received(self, merchant_id: str, dispute_id: str) -> dict[str, Any]:
        """Cayma: ürün satıcıya geri ulaştı → bedel iade edilir."""
        dispute, _sub = self._merchant_dispute(merchant_id, dispute_id)
        if dispute.get("status") != DisputeStatus.RETURN_SHIPPING.value:
            raise MarketplaceError("Bu talepte geri gönderim beklenmiyor.", 409, "dispute_not_awaiting_return")
        return self._settle_dispute(
            dispute_id, True, dispute.get("merchant_note") or "Ürün satıcıya ulaştı.", actor_id=merchant_id, actor_role="merchant"
        )

    def admin_resolve_dispute(
        self,
        dispute_id: str,
        req: ResolveDisputeRequest,
        admin_id: str = "admin",
    ) -> dict[str, Any]:
        return self._settle_dispute(dispute_id, req.approve_refund, req.resolution_note, actor_id=admin_id, actor_role="admin")

    def _settle_dispute(self, dispute_id: str, approve_refund: bool, resolution_note: str, *, actor_id: str, actor_role: str) -> dict[str, Any]:
        dispute = self.repo.get_dispute(dispute_id)
        if not dispute:
            raise MarketplaceError("Uyuşmazlık kaydı bulunamadı.", 404, "dispute_not_found")
        if dispute.get("status") not in self._OPEN_DISPUTE:
            raise MarketplaceError("Bu talep zaten sonuçlandı.", 409, "dispute_already_resolved")
        sub = self.repo.get_sub_order(dispute["sub_order_id"])
        if not sub:
            raise MarketplaceError("Alt sipariş bulunamadı.", 404, "sub_order_not_found")

        items = self.repo.list_sub_order_items(sub["id"])
        target_items = [
            it for it in items if not dispute.get("sub_order_item_id") or it["id"] == dispute["sub_order_item_id"]
        ]

        if approve_refund:
            # Para satıcıya aktarılmışsa (tamamlanmış paket) iade satıcının serbest bakiyesinden düşer.
            released = any(it.get("escrow_status") == "approved" for it in target_items)
            sub["status"] = assert_transition(sub["status"], SubOrderStatus.RETURNED_REFUNDED).value
            self.repo.save_sub_order(sub)
            refunded_total = 0
            for it in target_items:
                tx_id = self._provider_tx_id(it)
                self.payment_provider.refund_item(provider_transaction_id=tx_id, amount_minor=int(it["line_gross_minor"]))
                it["escrow_status"] = "refunded"
                self.repo.save_sub_order_item(it)
                refunded_total += int(it["line_gross_minor"])

            fins = [self._item_row_to_financials(it) for it in target_items]
            full_sub_refund = len(target_items) == len(items)
            rev = build_refund_journal(
                sub_order_id=sub["id"],
                merchant_id=sub["merchant_id"],
                items=fins,
                refund_buyer_delivery_minor=int(sub.get("delivery_fee_buyer_minor") or 0) if full_sub_refund else 0,
                already_released_from_escrow=released,
            )
            self.repo.append_ledger_batch(rev)
            dispute["status"] = DisputeStatus.APPROVED_REFUND.value
            dispute["refunded_minor"] = refunded_total
            self._refresh_parent_order_payment_status(sub["order_id"])
        else:
            # İtiraz reddedildi -> Escrow serbest bırakılır
            sub["status"] = assert_transition(sub["status"], SubOrderStatus.COMPLETED).value
            sub["completed_at"] = datetime.now(timezone.utc).isoformat()
            self.repo.save_sub_order(sub)
            release_total = 0
            for it in items:
                if it.get("escrow_status") in ("approved", "refunded"):
                    continue  # zaten aktarılmış ya da iade edilmiş kalem ikinci kez işlenmez
                if not it.get("is_first_party"):
                    tx_id = self._provider_tx_id(it)
                    self.payment_provider.approve_item(provider_transaction_id=tx_id)
                    release_total += int(it["sub_merchant_payout_minor"])
                it["escrow_status"] = "approved"
                self.repo.save_sub_order_item(it)
            if release_total > 0:
                self.repo.append_ledger_batch(
                    build_escrow_release_journal(
                        sub_order_id=sub["id"],
                        merchant_id=sub["merchant_id"],
                        amount_minor=release_total,
                    )
                )
            dispute["status"] = DisputeStatus.REJECTED.value

        dispute["resolution_note"] = resolution_note
        saved = self.repo.save_dispute(dispute)
        self.repo.append_audit_log(
            actor_id=actor_id,
            actor_role=actor_role,
            action="dispute_resolved",
            entity_type="return_dispute",
            entity_id=dispute_id,
            meta={"approve_refund": approve_refund, "refunded_minor": saved.get("refunded_minor", 0)},
        )
        return saved

    def _refresh_parent_order_payment_status(self, order_id: str) -> None:
        order = self.repo.get_order(order_id)
        if not order:
            return
        subs = self.repo.list_sub_orders(order_id=order_id)
        refunded_states = {SubOrderStatus.AUTO_CANCELLED.value, SubOrderStatus.RETURNED_REFUNDED.value}
        if subs and all(s["status"] in refunded_states for s in subs):
            order["payment_status"] = "refunded"
        elif any(s["status"] in refunded_states for s in subs):
            order["payment_status"] = "partially_refunded"
        self.repo.save_order(order)

    # ── 8. Doğrulanmış Alıcı Cilt Tipi Yorumları & Finans Raporları ──────────

    def create_verified_review(self, req: ProductReviewCreateRequest) -> dict[str, Any]:
        item = self.repo.get_sub_order_item(req.sub_order_item_id)
        if not item:
            raise MarketplaceError("Sipariş kalemi bulunamadı.", 404, "item_not_found")
        sub = self.repo.get_sub_order(item["sub_order_id"])
        order = self.repo.get_order(sub["order_id"]) if sub else None
        if not sub or not order or order["user_id"] != req.user_id:
            raise MarketplaceError("Yalnızca ürünü satın alan kullanıcı değerlendirme yapabilir.", 403, "not_verified_buyer")
        if sub["status"] not in (SubOrderStatus.DELIVERED.value, SubOrderStatus.COMPLETED.value):
            raise MarketplaceError("Değerlendirme yalnızca teslim edilmiş siparişler için açılır.", 409, "not_delivered")
        if self.repo.has_review_for_item(req.sub_order_item_id):
            raise MarketplaceError("Bu sipariş kalemi için zaten değerlendirme yapıldı.", 409, "duplicate_review")

        review = self.repo.save_review(
            {
                "id": str(uuid.uuid4()),
                "catalog_product_id": item["catalog_product_id"],
                "merchant_id": sub["merchant_id"],
                "sub_order_item_id": req.sub_order_item_id,
                "user_id": req.user_id,
                "product_rating": req.product_rating,
                "seller_rating": req.seller_rating,
                "delivery_rating": req.delivery_rating,
                "buyer_skin_type": req.buyer_skin_type,
                "buyer_concerns": req.buyer_concerns,
                "comment": req.comment,
                "moderation_status": "approved",
                "created_at": datetime.now(timezone.utc).isoformat(),
            }
        )

        # Satıcı ortalama puanını güncelle
        merchant = self.repo.get_merchant(sub["merchant_id"])
        if merchant:
            prev_n = int(merchant.get("rating_count") or 0)
            prev_avg = float(merchant.get("rating_avg") or 5.0)
            new_n = prev_n + 1
            merchant["rating_count"] = new_n
            merchant["rating_avg"] = round(((prev_avg * prev_n) + req.seller_rating) / new_n, 2)
            self.repo.save_merchant(merchant)

        return review

    def add_commission_rule(self, req: AdminCommissionRuleRequest, admin_id: str = "admin") -> dict[str, Any]:
        rule = CommissionRule(
            id=str(uuid.uuid4()),
            name=req.name,
            priority=req.priority,
            merchant_id=req.merchant_id,
            brand_id=req.brand_id,
            product_type=req.product_type,
            fulfillment_type=req.fulfillment_type.value if req.fulfillment_type else None,
            rate_bps=req.rate_bps,
            fixed_fee_minor=req.fixed_fee_minor,
            effective_from=req.effective_from,
            effective_to=req.effective_to,
            is_active=True,
        )
        self.repo.add_commission_rule(rule)
        self.repo.append_audit_log(
            actor_id=admin_id,
            actor_role="admin",
            action="commission_rule_added",
            entity_type="commission_rule",
            entity_id=rule.id,
            meta={"rate_bps": rule.rate_bps, "priority": rule.priority},
        )
        return {
            "id": rule.id,
            "name": rule.name,
            "priority": rule.priority,
            "rate_bps": rule.rate_bps,
            "fixed_fee_minor": rule.fixed_fee_minor,
        }

    def merchant_finance_summary(self, merchant_id: str) -> dict[str, Any]:
        if not self.repo.get_merchant(merchant_id):
            raise MarketplaceError("Satıcı bulunamadı.", 404, "merchant_not_found")
        return summarize_merchant_ledger(self.repo.list_ledger_entries(merchant_id=merchant_id), merchant_id)

    def platform_withholding_report(self) -> dict[str, Any]:
        return summarize_platform_withholding_report(self.repo.list_ledger_entries())
