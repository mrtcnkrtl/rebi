"""
FastAPI Pazaryeri Router'ı.

5 yüzeyi tek temiz modülde sunar:
  - /marketplace/*         (Alıcı vitrini, AI rutin sepeti, split quote, checkout, sipariş, iade, yorum)
  - /merchant/*            (Satıcı başvurusu, şube, ürün önerisi, teklif, canlı sipariş, dispatch, finans)
  - /courier/*             (Kurye konum güncelleme & 4 haneli PIN teslim onayı)
  - /admin/marketplace/*   (KYC onay, katalog moderasyonu, komisyon kuralları, hakemlik, %1 stopaj raporu)
  - /webhooks/marketplace/* (İmzalı + idempotent ödeme ve kargo webhook'ları)
"""

from __future__ import annotations

import hmac
import json
import os
from typing import Optional

from fastapi import APIRouter, Depends, File, Header, HTTPException, Query, Request, UploadFile

from auth_deps import (
    decode_supabase_jwt_payload,
    enforce_supabase_user,
    insecure_auth_allowed,
    jwt_auth_enabled,
)
from marketplace.models import (
    AdminCatalogModerationRequest,
    AdminCommissionRuleRequest,
    AdminKycDecisionRequest,
    AdminMemberRequest,
    AdminOrderReviewRequest,
    MerchantDisputeResponse,
    MerchantOfferQuickUpdate,
    ShipmentStatusUpdate,
    CatalogProductProposalRequest,
    CourierCompleteRequest,
    CourierLocationUpdateRequest,
    DispatchLogisticsRequest,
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
)
from marketplace.payments.base import PaymentProviderUnavailable
from marketplace.repository import MarketplaceUnavailable, get_marketplace_repo
from marketplace.service import MarketplaceError, MarketplaceService
from rate_limit import LIMIT_STORE, LIMIT_STORE_CHECKOUT, get_client_ip, rate_limit_dependency

router = APIRouter()


def _repo():
    try:
        return get_marketplace_repo()
    except MarketplaceUnavailable:
        raise HTTPException(
            status_code=503,
            detail={"code": "marketplace_unavailable", "message": "Pazaryeri şu an kullanılamıyor."},
        )


def _service() -> MarketplaceService:
    return MarketplaceService(_repo())


def _handle(fn):
    try:
        return fn()
    except MarketplaceError as exc:
        raise HTTPException(status_code=exc.status_code, detail={"code": exc.code, "message": exc.message})
    except PaymentProviderUnavailable:
        raise HTTPException(
            status_code=503,
            detail={"code": "payments_unavailable", "message": "Ödeme şu an kullanılamıyor."},
        )
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc))


def _enforce_admin(request: Request) -> str:
    """Admin işlemleri fail-closed korunur (JWT rolü, ADMIN_USER_IDS veya X-Admin-Key)."""
    admin_key = os.getenv("MARKETPLACE_ADMIN_KEY", "").strip()
    supplied_key = (request.headers.get("X-Admin-Key") or "").strip()
    if admin_key and supplied_key and hmac.compare_digest(supplied_key.encode(), admin_key.encode()):
        return "admin_key"

    if not jwt_auth_enabled():
        if insecure_auth_allowed():
            return "dev_admin"
        raise HTTPException(status_code=503, detail="Admin kimlik doğrulaması yapılandırılmamış.")

    payload = decode_supabase_jwt_payload(request)
    if not payload:
        raise HTTPException(status_code=401, detail="Admin oturumu gerekli.")
    sub = str(payload.get("sub") or "")
    meta = payload.get("app_metadata") or {}
    allowed_ids = {x.strip() for x in os.getenv("MARKETPLACE_ADMIN_USER_IDS", "").split(",") if x.strip()}
    if meta.get("role") == "marketplace_admin" or sub in allowed_ids:
        return sub
    raise HTTPException(status_code=403, detail="Bu işlem için pazaryeri yöneticisi yetkisi gerekli.")


def _is_admin(request: Request) -> bool:
    try:
        _enforce_admin(request)
        return True
    except HTTPException:
        return False


def _session_user_id(request: Request) -> str:
    """Panel uçları: oturumdaki kullanıcı (geliştirmede `?user_id=`)."""
    if jwt_auth_enabled():
        payload = decode_supabase_jwt_payload(request)
        sub = str((payload or {}).get("sub") or "")
        if not sub:
            raise HTTPException(status_code=401, detail="Oturum gerekli.")
        return sub
    if insecure_auth_allowed():
        return str(request.query_params.get("user_id") or "")
    raise HTTPException(status_code=503, detail="Sunucu kimlik doğrulaması yapılandırılmamış.")


# Satıcıya gönderilecek paketin adresi gerekir; ödenmemiş/başarısız siparişler satıcıya hiç gösterilmez.
_MERCHANT_HIDDEN_STATUSES = frozenset({"pending_payment", "payment_failed"})
_ADDRESS_VISIBLE_STATUSES = frozenset({"paid", "accepted", "preparing", "ready_for_pickup", "in_transit"})


def _enforce_merchant_member(request: Request, merchant_id: str) -> str:
    """Satıcı işlemlerinde JWT `sub` bilgisinin aktif satıcı üyesi olmasını zorunlu kılar."""
    if not jwt_auth_enabled():
        if insecure_auth_allowed():
            return "dev_merchant"
        raise HTTPException(status_code=503, detail="Sunucu kimlik doğrulaması yapılandırılmamış.")
    payload = decode_supabase_jwt_payload(request)
    if not payload or not payload.get("sub"):
        raise HTTPException(status_code=401, detail="Satıcı oturumu gerekli.")
    sub = str(payload["sub"])
    if not _repo().is_merchant_member(merchant_id, sub):
        raise HTTPException(status_code=403, detail="Bu satıcı hesabı üzerinde yetkiniz yok.")
    return sub


# ── Alıcı Uçları (/marketplace/*) ────────────────────────────────────────────


# Alıcıya gösterilmeyen ticari iç alanlar (satıcı komisyonu, stopaj, satıcıya ödenecek tutar, parti no).
_INTERNAL_SUB_FIELDS = frozenset(
    {
        "commission_total_minor",
        "commission_vat_minor",
        "withholding_tax_minor",
        "merchant_net_payout_minor",
        "delivery_fee_merchant_minor",
        "group_key",
    }
)
_INTERNAL_ITEM_FIELDS = frozenset(
    {
        "commission_rate_bps",
        "commission_minor",
        "commission_net_minor",
        "commission_vat_minor",
        "withholding_tax_minor",
        "sub_merchant_payout_minor",
        "merchant_delivery_share_minor",
        "provider_payment_transaction_id",
        "batch_lot_no",
    }
)
_INTERNAL_ORDER_FIELDS = frozenset(
    {"buyer_email", "idempotency_key", "sales_contract_snapshot", "payment_mismatch", "provider_payment_id", "provider_payment_ref"}
)


def _buyer_item(item: dict) -> dict:
    out = {k: v for k, v in item.items() if k not in _INTERNAL_ITEM_FIELDS}
    snap = out.get("product_snapshot")
    if isinstance(snap, dict):
        out["product_snapshot"] = {k: v for k, v in snap.items() if k not in _INTERNAL_ITEM_FIELDS}
    return out


def _buyer_sub_order(sub) -> dict:
    data = sub if isinstance(sub, dict) else (sub.model_dump() if hasattr(sub, "model_dump") else dict(vars(sub)))
    out = {k: v for k, v in data.items() if k not in _INTERNAL_SUB_FIELDS and k != "financials"}
    if isinstance(out.get("items"), list):
        out["items"] = [_buyer_item(i) if isinstance(i, dict) else i for i in out["items"]]
    return out


def _photo_links(repo, paths) -> list[str]:
    from marketplace.return_photos import get_photo_store, signed_urls

    return signed_urls(get_photo_store(repo), paths) if paths else []


def _attach_photo_links(repo, rows: list[dict], raw: list[dict]) -> None:
    by_id = {d.get("id"): d for d in raw}
    for row in rows:
        row["photos"] = _photo_links(repo, (by_id.get(row["id"]) or {}).get("evidence_photos"))


def _buyer_dispute(d: dict) -> dict:
    """Alıcının kendi talebi: durum ve sonuç; iç alanlar (politika kodu, teklif dondurma) gösterilmez."""
    out = {
        k: d.get(k)
        for k in ("id", "sub_order_item_id", "reason", "status", "hygiene_seal_intact", "created_at", "resolution_note", "refunded_minor")
    }
    # Satıcının notu yalnız iade kargosu talimatıyken alıcıya gider (itiraz notu Rebi içindir).
    out["return_instructions"] = d.get("merchant_note") if d.get("status") == "return_shipping" else None
    out["photo_count"] = len(d.get("evidence_photos") or [])
    return out


def _buyer_order(order: dict) -> dict:
    out = {k: v for k, v in order.items() if k not in _INTERNAL_ORDER_FIELDS}
    snap = order.get("sales_contract_snapshot") or {}
    if isinstance(snap, dict) and snap.get("pre_info"):
        # Alıcı onayladığı ön bilgileri sonradan da görebilmeli; IP özeti gibi kayıt alanları gösterilmez.
        out["sales_contract"] = {
            "version": snap.get("version"),
            "accepted_at": snap.get("accepted_at"),
            "pre_info": snap.get("pre_info"),
        }
    if isinstance(out.get("sub_orders"), list):
        out["sub_orders"] = [_buyer_sub_order(s) for s in out["sub_orders"]]
    return out


def _buyer_is_plus(request: Request) -> bool:
    """Plus ücretsiz teslimatı istemcinin beyanına değil, imzalı oturumdaki abonelik bilgisine dayanır."""
    from store_subscription import active_store_tier

    payload = decode_supabase_jwt_payload(request) or {}
    try:
        return active_store_tier(payload.get("app_metadata") or {}) is not None
    except Exception:
        return False


@router.get(
    "/marketplace/products",
    tags=["marketplace"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def marketplace_products(
    buyer_lat: Optional[float] = Query(None, ge=-90.0, le=90.0),
    buyer_lng: Optional[float] = Query(None, ge=-180.0, le=180.0),
    concern: Optional[str] = Query(None, max_length=32),
    product_type: Optional[str] = Query(None, max_length=32),
    step_band: Optional[str] = Query(None, max_length=16),
    q: Optional[str] = Query(None, max_length=80),
    courier_only: bool = Query(False),
    pregnancy_or_breastfeeding: bool = Query(False),
    routine_actives: Optional[str] = Query(None, max_length=300),
):
    actives = [x.strip() for x in (routine_actives or "").split(",") if x.strip()]
    return _handle(
        lambda: {
            "products": _service().list_storefront_products(
                buyer_lat=buyer_lat,
                buyer_lng=buyer_lng,
                concern=concern,
                product_type=product_type,
                step_band=step_band,
                q=q,
                courier_only=courier_only,
                pregnancy_or_breastfeeding=pregnancy_or_breastfeeding,
                routine_actives=actives,
            )
        }
    )


@router.get(
    "/marketplace/products/{slug}",
    tags=["marketplace"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def marketplace_product_detail(
    slug: str,
    buyer_lat: Optional[float] = Query(None, ge=-90.0, le=90.0),
    buyer_lng: Optional[float] = Query(None, ge=-180.0, le=180.0),
    skin_type: Optional[str] = Query(None, max_length=40),
    pregnancy_or_breastfeeding: bool = Query(False),
    routine_actives: Optional[str] = Query(None, max_length=300),
):
    actives = [x.strip() for x in (routine_actives or "").split(",") if x.strip()]
    return _handle(
        lambda: _service().get_storefront_product_detail(
            slug,
            buyer_lat=buyer_lat,
            buyer_lng=buyer_lng,
            skin_type_filter=skin_type,
            pregnancy_or_breastfeeding=pregnancy_or_breastfeeding,
            routine_actives=actives,
        )
    )


@router.post(
    "/marketplace/routine-basket",
    tags=["marketplace"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def marketplace_routine_basket(req: RoutineBasketRequest):
    return _handle(lambda: _service().build_routine_basket(req))


@router.post(
    "/marketplace/quote",
    tags=["marketplace"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def marketplace_quote(request: Request, req: MarketplaceQuoteRequest):
    req = req.model_copy(update={"is_rebi_plus": _buyer_is_plus(request)})
    quote = _handle(lambda: _service().quote_cart(req))
    if isinstance(quote, dict) and isinstance(quote.get("sub_orders"), list):
        quote = {**quote, "sub_orders": [_buyer_sub_order(s) for s in quote["sub_orders"]]}
    return quote


@router.post(
    "/marketplace/checkout",
    tags=["marketplace"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE_CHECKOUT))],
)
def marketplace_checkout(request: Request, req: MarketplaceCheckoutRequest):
    enforce_supabase_user(request, req.user_id)
    ip = get_client_ip(request)
    payload = decode_supabase_jwt_payload(request) or {}
    req = req.model_copy(update={"is_rebi_plus": _buyer_is_plus(request)})
    email = str(payload.get("email") or "").strip()
    out = _handle(lambda: _service().checkout(req, buyer_ip=ip, buyer_email=email))
    return {
        **out,
        "order": _buyer_order(out.get("order") or {}),
        "sub_orders": [_buyer_sub_order(s) for s in out.get("sub_orders") or []],
    }


@router.get(
    "/marketplace/orders",
    tags=["marketplace"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def marketplace_list_orders(request: Request, user_id: str = Query(..., min_length=2)):
    enforce_supabase_user(request, user_id)
    repo = _repo()
    orders = repo.list_orders_for_user(user_id)
    out = []
    for o in orders:
        subs = repo.list_sub_orders(order_id=o["id"])
        for sub in subs:
            sub["items"] = repo.list_sub_order_items(sub["id"])
            sub["cargo"] = repo.get_cargo_shipment(sub["id"])
        sub["disputes"] = [_buyer_dispute(d) for d in repo.list_disputes_for_sub(sub["id"])]
        out.append(_buyer_order({**o, "sub_orders": subs}))
    out.sort(key=lambda o: str(o.get("created_at") or ""), reverse=True)
    return {"orders": out}


@router.post(
    "/marketplace/sub-orders/{sub_order_id}/confirm-delivery",
    tags=["marketplace"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def marketplace_confirm_delivery(request: Request, sub_order_id: str, user_id: str = Query(..., min_length=2)):
    enforce_supabase_user(request, user_id)
    return _handle(lambda: _service().confirm_delivery_and_release_escrow(sub_order_id, user_id))


@router.post(
    "/marketplace/sub-orders/{sub_order_id}/disputes",
    tags=["marketplace"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def marketplace_open_dispute(request: Request, sub_order_id: str, req: OpenDisputeRequest):
    enforce_supabase_user(request, req.user_id)
    return _handle(lambda: _service().open_dispute(sub_order_id, req))


@router.post(
    "/marketplace/sub-orders/{sub_order_id}/return-photos",
    tags=["marketplace"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def marketplace_upload_return_photo(request: Request, sub_order_id: str, user_id: str, file: UploadFile = File(...)):
    """İade talebine eklenecek fotoğraf: dönen `path` talep açılırken `evidence_photos` içinde gönderilir."""
    from marketplace.return_photos import MAX_BYTES

    enforce_supabase_user(request, user_id)
    # Sınırdan bir bayt fazla okunur: büyük dosya tamamen belleğe alınmadan reddedilir.
    contents = file.file.read(MAX_BYTES + 1)
    return _handle(lambda: _service().upload_return_photo(sub_order_id, user_id, file.filename or "", contents))


@router.post(
    "/marketplace/reviews",
    tags=["marketplace"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def marketplace_create_review(request: Request, req: ProductReviewCreateRequest):
    enforce_supabase_user(request, req.user_id)
    return _handle(lambda: _service().create_verified_review(req))


# ── Satıcı Portalı Uçları (/merchant/*) ──────────────────────────────────────


@router.post(
    "/merchant/apply",
    tags=["merchant"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def merchant_apply(request: Request, req: MerchantApplicationRequest):
    if jwt_auth_enabled():
        payload = decode_supabase_jwt_payload(request)
        actor = str((payload or {}).get("sub") or "")
        if not actor:
            raise HTTPException(status_code=401, detail="Satıcı başvurusu için oturum gerekli.")
    elif insecure_auth_allowed():
        actor = str(req.owner_user_id or "") or None
    else:
        raise HTTPException(status_code=503, detail="Sunucu kimlik doğrulaması yapılandırılmamış.")
    return _handle(lambda: {"merchant": _service().apply_merchant(req, actor_user_id=actor)})


@router.post(
    "/merchant/{merchant_id}/branches",
    tags=["merchant"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def merchant_create_branch(request: Request, merchant_id: str, req: MerchantBranchCreateRequest):
    _enforce_merchant_member(request, merchant_id)
    return _handle(lambda: {"branch": _service().create_branch(merchant_id, req)})


@router.post(
    "/merchant/{merchant_id}/catalog/propose",
    tags=["merchant"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def merchant_propose_product(request: Request, merchant_id: str, req: CatalogProductProposalRequest):
    _enforce_merchant_member(request, merchant_id)
    return _handle(lambda: {"product": _service().propose_catalog_product(merchant_id, req)})


@router.post(
    "/merchant/{merchant_id}/offers",
    tags=["merchant"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def merchant_upsert_offer(request: Request, merchant_id: str, req: MerchantOfferUpsertRequest):
    _enforce_merchant_member(request, merchant_id)
    return _handle(lambda: {"offer": _service().upsert_merchant_offer(merchant_id, req)})


@router.get(
    "/merchant/{merchant_id}/sub-orders",
    tags=["merchant"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def merchant_list_sub_orders(request: Request, merchant_id: str):
    _enforce_merchant_member(request, merchant_id)
    repo = _repo()
    out = []
    for s in repo.list_sub_orders(merchant_id=merchant_id):
        if s.get("status") in _MERCHANT_HIDDEN_STATUSES:
            continue
        row = {**s, "items": repo.list_sub_order_items(s["id"]), "cargo_shipment": repo.get_cargo_shipment(s["id"])}
        row["disputes"] = [
            {
                k: d.get(k)
                for k in (
                    "id", "sub_order_item_id", "reason", "status", "hygiene_seal_intact", "description", "created_at",
                    "merchant_note", "resolution_note", "refunded_minor",
                )
            }
            for d in repo.list_disputes_for_sub(s["id"])
        ]
        _attach_photo_links(repo, row["disputes"], repo.list_disputes_for_sub(s["id"]))
        if s.get("status") in _ADDRESS_VISIBLE_STATUSES:
            order = repo.get_order(s["order_id"]) or {}
            addr = order.get("shipping_address_snapshot") or {}
            # Gönderim için gereken alanlar; fatura/vergi bilgisi ve konum satıcıya gitmez.
            row["ship_to"] = {
                k: addr.get(k)
                for k in ("recipient_name", "phone", "city", "district", "neighborhood", "address_line", "building_floor_apt", "delivery_note")
            }
        out.append(row)
    out.sort(key=lambda r: str(r.get("created_at") or ""), reverse=True)
    return {"sub_orders": out}


@router.post(
    "/merchant/{merchant_id}/disputes/{dispute_id}/respond",
    tags=["merchant"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def merchant_respond_dispute(request: Request, merchant_id: str, dispute_id: str, req: MerchantDisputeResponse):
    _enforce_merchant_member(request, merchant_id)
    return _handle(lambda: {"dispute": _service().merchant_respond_dispute(merchant_id, dispute_id, req.accept, req.note)})


@router.post(
    "/merchant/{merchant_id}/disputes/{dispute_id}/return-received",
    tags=["merchant"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def merchant_return_received(request: Request, merchant_id: str, dispute_id: str):
    _enforce_merchant_member(request, merchant_id)
    return _handle(lambda: {"dispute": _service().merchant_return_received(merchant_id, dispute_id)})


@router.post("/admin/marketplace/escrow/release-due", tags=["admin"])
def admin_release_due_escrow(request: Request):
    """İtiraz süresi dolan teslimatları elle tamamlatır (otomatik tur da aynı işi yapar)."""
    _enforce_admin(request)
    return _handle(lambda: _service().release_due_escrow())


@router.get("/merchant/me", tags=["merchant"], dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))])
def merchant_me(request: Request):
    """Panel girişi: oturumdaki kullanıcının satıcı hesapları ve yöneticilik bilgisi."""
    uid = _session_user_id(request)
    repo = _repo()
    merchants = []
    for m in repo.list_memberships(uid) if uid else []:
        merchant = repo.get_merchant(m["merchant_id"])
        if merchant:
            merchants.append(
                {
                    "id": merchant["id"],
                    "display_name": merchant.get("display_name"),
                    "kyc_status": merchant.get("kyc_status"),
                    "is_first_party": bool(merchant.get("is_first_party")),
                    "role": m.get("role"),
                }
            )
    return {"merchants": merchants, "is_admin": _is_admin(request)}


@router.get("/merchant/{merchant_id}/offers", tags=["merchant"], dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))])
def merchant_list_offers(request: Request, merchant_id: str):
    _enforce_merchant_member(request, merchant_id)
    repo = _repo()
    products = {p["id"]: p for p in repo.list_catalog_products()}
    out = []
    for o in repo.list_offers(merchant_id=merchant_id):
        p = products.get(o.get("catalog_product_id")) or {}
        out.append(
            {
                "id": o["id"],
                "product_name": p.get("name_tr") or "",
                "size_label": p.get("size_label") or "",
                "price_minor": o.get("price_minor"),
                "stock_qty": o.get("stock_qty"),
                "reserved_qty": o.get("reserved_qty") or 0,
                "status": o.get("status"),
                "expiry_date": o.get("expiry_date"),
            }
        )
    out.sort(key=lambda r: r["product_name"])
    return {"offers": out}


@router.patch(
    "/merchant/{merchant_id}/offers/{offer_id}", tags=["merchant"], dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))]
)
def merchant_quick_update_offer(request: Request, merchant_id: str, offer_id: str, req: MerchantOfferQuickUpdate):
    _enforce_merchant_member(request, merchant_id)
    return _handle(lambda: {"offer": _service().merchant_update_offer(merchant_id, offer_id, req)})


@router.post(
    "/merchant/{merchant_id}/sub-orders/{sub_order_id}/shipment-status",
    tags=["merchant"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def merchant_shipment_status(request: Request, merchant_id: str, sub_order_id: str, req: ShipmentStatusUpdate):
    _enforce_merchant_member(request, merchant_id)
    return _handle(lambda: _service().merchant_update_shipment(merchant_id, sub_order_id, req.status))


@router.post(
    "/merchant/{merchant_id}/sub-orders/{sub_order_id}/decision",
    tags=["merchant"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def merchant_decide_sub_order(
    request: Request,
    merchant_id: str,
    sub_order_id: str,
    req: SubOrderDecisionRequest,
):
    _enforce_merchant_member(request, merchant_id)
    return _handle(lambda: {"sub_order": _service().merchant_decide_sub_order(merchant_id, sub_order_id, req)})


@router.post(
    "/merchant/{merchant_id}/sub-orders/{sub_order_id}/dispatch",
    tags=["merchant"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def merchant_dispatch_sub_order(
    request: Request,
    merchant_id: str,
    sub_order_id: str,
    req: DispatchLogisticsRequest,
):
    _enforce_merchant_member(request, merchant_id)
    return _handle(lambda: _service().dispatch_sub_order_logistics(merchant_id, sub_order_id, req))


@router.get(
    "/merchant/{merchant_id}/finance/summary",
    tags=["merchant"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def merchant_finance_summary(request: Request, merchant_id: str):
    _enforce_merchant_member(request, merchant_id)
    return _handle(lambda: _service().merchant_finance_summary(merchant_id))


# ── Kurye Takip & Teslimat PIN Uçları (/courier/*) ───────────────────────────


@router.post(
    "/courier/deliveries/{delivery_id}/location",
    tags=["courier"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def courier_update_location(
    delivery_id: str,
    req: CourierLocationUpdateRequest,
    x_courier_token: Optional[str] = Header(default=None),
):
    return _handle(lambda: {"delivery": _service().update_courier_location(delivery_id, req, courier_token=x_courier_token)})


@router.post(
    "/courier/deliveries/{delivery_id}/complete",
    tags=["courier"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def courier_complete_delivery(
    delivery_id: str,
    req: CourierCompleteRequest,
    x_courier_token: Optional[str] = Header(default=None),
):
    return _handle(lambda: _service().complete_courier_delivery(delivery_id, req, courier_token=x_courier_token))


# ── Rebi Admin Operasyon Uçları (/admin/marketplace/*) ───────────────────────


@router.post("/admin/marketplace/merchants/{merchant_id}/kyc", tags=["admin-marketplace"])
def admin_merchant_kyc(request: Request, merchant_id: str, req: AdminKycDecisionRequest):
    admin_id = _enforce_admin(request)
    return _handle(lambda: {"merchant": _service().admin_decide_kyc(merchant_id, req, admin_id=admin_id)})


@router.post("/admin/marketplace/catalog/{product_id}/moderate", tags=["admin-marketplace"])
def admin_moderate_catalog(request: Request, product_id: str, req: AdminCatalogModerationRequest):
    admin_id = _enforce_admin(request)
    return _handle(lambda: {"product": _service().admin_moderate_catalog(product_id, req, admin_id=admin_id)})


@router.post("/admin/marketplace/commission-rules", tags=["admin-marketplace"])
def admin_add_commission_rule(request: Request, req: AdminCommissionRuleRequest):
    admin_id = _enforce_admin(request)
    return _handle(lambda: {"rule": _service().add_commission_rule(req, admin_id=admin_id)})


@router.post("/admin/marketplace/disputes/{dispute_id}/resolve", tags=["admin-marketplace"])
def admin_resolve_dispute(request: Request, dispute_id: str, req: ResolveDisputeRequest):
    admin_id = _enforce_admin(request)
    return _handle(lambda: {"dispute": _service().admin_resolve_dispute(dispute_id, req, admin_id=admin_id)})


@router.get("/admin/marketplace/overview", tags=["admin-marketplace"])
def admin_overview(request: Request):
    """Yönetim paneli: incelenmesi gerekenler (sorunlu sipariş, bekleyen başvuru, açık iade) ve son siparişler."""
    _enforce_admin(request)
    repo = _repo()
    recent = repo.list_recent_orders(200)
    attention = [o for o in recent if o.get("needs_attention") or o.get("stock_shortfall")]
    subs_by_order = {}
    for o in recent[:50]:
        subs_by_order[o["id"]] = [
            {k: s.get(k) for k in ("id", "sub_order_no", "merchant_name", "status", "fulfillment_type")}
            for s in repo.list_sub_orders(order_id=o["id"])
        ]

    def brief(o: dict) -> dict:
        return {
            "id": o["id"],
            "order_no": o.get("order_no"),
            "created_at": o.get("created_at"),
            "payment_status": o.get("payment_status"),
            "grand_total_minor": o.get("grand_total_minor"),
            "currency": o.get("currency") or "TRY",
            "needs_attention": bool(o.get("needs_attention")),
            "stock_shortfall": bool(o.get("stock_shortfall")),
            "payment_mismatch": o.get("payment_mismatch") or [],
            "attention_note": o.get("attention_note"),
            "sub_orders": subs_by_order.get(o["id"], []),
        }

    disputes = []
    for d in repo.list_disputes(["opened", "merchant_review", "return_shipping", "admin_arbitration"]):
        sub = repo.get_sub_order(d["sub_order_id"]) or {}
        disputes.append(
            {
                "id": d["id"],
                "created_at": d.get("created_at"),
                "status": d.get("status"),
                "reason": d.get("reason"),
                "hygiene_seal_intact": bool(d.get("hygiene_seal_intact")),
                "description": d.get("description"),
                "merchant_note": d.get("merchant_note"),
                "photos": _photo_links(repo, d.get("evidence_photos")),
                "sub_order_no": sub.get("sub_order_no"),
                "merchant_name": sub.get("merchant_name"),
            }
        )
    pending = [
        {
            k: m.get(k)
            for k in (
                "id", "display_name", "legal_name", "legal_address", "tax_no", "tax_office", "mersis_no",
                "contact_email", "contact_phone", "created_at", "kyc_status",
            )
        }
        for m in repo.list_merchants()
        if m.get("kyc_status") == "pending_review"
    ]
    return {
        "attention_orders": [brief(o) for o in attention],
        "pending_merchants": pending,
        "open_disputes": disputes,
        "recent_orders": [brief(o) for o in recent[:50]],
    }


@router.post("/admin/marketplace/orders/{order_id}/review", tags=["admin-marketplace"])
def admin_review_order(request: Request, order_id: str, req: AdminOrderReviewRequest):
    admin_id = _enforce_admin(request)
    return _handle(lambda: {"order": _service().admin_review_order(order_id, req.note, admin_id)})


@router.post("/admin/marketplace/merchants/{merchant_id}/members", tags=["admin-marketplace"])
def admin_add_merchant_member(request: Request, merchant_id: str, req: AdminMemberRequest):
    admin_id = _enforce_admin(request)
    return _handle(lambda: {"member": _service().admin_add_member(merchant_id, req.user_id, req.role, admin_id)})


@router.get("/admin/marketplace/finance/withholding-report", tags=["admin-marketplace"])
def admin_withholding_report(request: Request):
    _enforce_admin(request)
    return _handle(lambda: _service().platform_withholding_report())


# ── Webhook Uçları (/webhooks/marketplace/*) ─────────────────────────────────


async def _read_raw_body(request: Request) -> bytes:
    """Ham gövdeyi olay döngüsünde okur; uç noktanın kendisi iş parçacığı havuzunda (sync) çalışır."""
    return await request.body()


@router.post("/webhooks/marketplace/payment", tags=["webhooks"])
def webhook_marketplace_payment(
    raw_body: bytes = Depends(_read_raw_body),
    x_marketplace_signature: str = Header(default=""),
):
    svc = _service()
    try:
        provider = svc.payment_provider
    except PaymentProviderUnavailable:
        raise HTTPException(status_code=503, detail="Ödeme sağlayıcısı yapılandırılmamış.")
    if not provider.verify_webhook(raw_body, x_marketplace_signature):
        raise HTTPException(status_code=401, detail="Geçersiz webhook imzası.")
    try:
        data = json.loads(raw_body.decode("utf-8"))
    except Exception:
        raise HTTPException(status_code=400, detail="Geçersiz JSON gövdesi.")

    event_id = str(data.get("event_id") or "").strip()
    payment_id = str(data.get("provider_payment_id") or "").strip()
    status = str(data.get("status") or "").strip().lower()
    if not event_id or not payment_id or status not in ("paid", "failed"):
        raise HTTPException(status_code=400, detail="Eksik webhook alanları.")

    return _handle(
        lambda: svc.handle_payment_webhook(
            provider=svc.payment_provider.name,
            provider_event_id=event_id,
            provider_payment_id=payment_id,
            status=status,
            item_transaction_ids=data.get("item_transaction_ids"),
        )
    )


def _order_return_redirect(order: Optional[dict], status: str):
    """Kullanıcıyı sipariş sırasında verdiği (izinli) dönüş adresine götürür."""
    from urllib.parse import urlencode

    from fastapi.responses import RedirectResponse

    from marketplace.config import is_allowed_return_url

    target = str((order or {}).get("return_url") or "")
    if not is_allowed_return_url(target):
        target = "https://rebiovil.com/magaza"
    query = {"status": status}
    if order and order.get("id"):
        query["order"] = order["id"]
    sep = "&" if "?" in target else "?"
    return RedirectResponse(f"{target}{sep}{urlencode(query)}", status_code=303)


@router.post(
    "/webhooks/marketplace/iyzico/callback",
    tags=["webhooks"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE_CHECKOUT))],
)
def webhook_iyzico_callback(raw_body: bytes = Depends(_read_raw_body)):
    """iyzico ödeme sayfası sonrası tarayıcıyla gelen POST (yalnız `token`). Sonuç sunucudan sorulur."""
    from urllib.parse import parse_qs

    token = (parse_qs(raw_body.decode("utf-8", "replace")).get("token") or [""])[0]
    svc = _service()
    try:
        out = svc.reconcile_checkout(token)
    except MarketplaceError as exc:
        return _order_return_redirect(None, "error" if exc.status_code != 404 else "unknown")
    except PaymentProviderUnavailable:
        return _order_return_redirect(None, "error")
    except Exception:
        return _order_return_redirect(None, "error")
    return _order_return_redirect(out.get("order"), str(out.get("payment_status") or "pending"))


@router.get("/marketplace/dev/mock-pay", tags=["webhooks"], include_in_schema=False)
def marketplace_dev_mock_pay(token: str = Query(..., min_length=4, max_length=200)):
    """Yalnız geliştirme: sahte ödeme sayfası. Canlıda (sahte ödeme kapalı) 404."""
    from marketplace.config import mock_payments_allowed

    if not mock_payments_allowed() or getattr(_service().payment_provider, "name", "") != "mock":
        raise HTTPException(status_code=404, detail="Not found")
    try:
        out = _service().reconcile_checkout(token)
    except MarketplaceError:
        return _order_return_redirect(None, "unknown")
    return _order_return_redirect(out.get("order"), str(out.get("payment_status") or "pending"))


@router.post(
    "/webhooks/marketplace/iyzico",
    tags=["webhooks"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE_CHECKOUT))],
)
def webhook_iyzico_notification(payload: dict):
    """iyzico bildirimi: içeriğine güvenilmez, yalnız `token` alınıp sonuç sunucudan yeniden sorulur."""
    token = str(payload.get("token") or "").strip()
    if not token:
        raise HTTPException(status_code=400, detail="token zorunludur.")
    out = _handle(lambda: _service().reconcile_checkout(token))
    return {"ok": True, "payment_status": out.get("payment_status")}


@router.get(
    "/marketplace/orders/{order_id}",
    tags=["marketplace"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def marketplace_order_detail(request: Request, order_id: str, user_id: str = Query(..., min_length=2)):
    """Ödeme dönüş sayfası ve Siparişlerim için tek sipariş (yalnız sahibine)."""
    enforce_supabase_user(request, user_id)
    repo = _repo()
    order = repo.get_order(order_id)
    if not order or str(order.get("user_id")) != str(user_id):
        raise HTTPException(status_code=404, detail="Sipariş bulunamadı.")
    subs = repo.list_sub_orders(order_id=order_id)
    for sub in subs:
        sub["items"] = repo.list_sub_order_items(sub["id"])
        sub["cargo"] = repo.get_cargo_shipment(sub["id"])
        sub["disputes"] = [_buyer_dispute(d) for d in repo.list_disputes_for_sub(sub["id"])]
    return {"order": _buyer_order({**order, "sub_orders": subs})}


@router.post("/webhooks/marketplace/cargo", tags=["webhooks"])
def webhook_marketplace_cargo(
    request: Request,
    payload: dict,
):
    _enforce_admin(request)
    sub_order_id = str(payload.get("sub_order_id") or "").strip()
    status = str(payload.get("status") or "").strip().lower()
    if not sub_order_id or not status:
        raise HTTPException(status_code=400, detail="sub_order_id ve status zorunludur.")
    return _handle(lambda: _service().handle_cargo_webhook(sub_order_id=sub_order_id, status=status))
