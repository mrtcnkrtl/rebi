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

from fastapi import APIRouter, Depends, Header, HTTPException, Query, Request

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
    return _handle(lambda: _service().quote_cart(req))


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
    return _handle(lambda: _service().checkout(req, buyer_ip=ip, buyer_email=email))


@router.get(
    "/marketplace/orders",
    tags=["marketplace"],
    dependencies=[Depends(rate_limit_dependency(LIMIT_STORE))],
)
def marketplace_list_orders(request: Request, user_id: str = Query(..., min_length=2)):
    enforce_supabase_user(request, user_id)
    repo = _repo()
    orders = repo.list_orders_for_user(user_id)
    return {
        "orders": [
            {
                **o,
                "sub_orders": repo.list_sub_orders(order_id=o["id"]),
            }
            for o in orders
        ]
    }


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
    subs = repo.list_sub_orders(merchant_id=merchant_id)
    return {
        "sub_orders": [
            {
                **s,
                "items": repo.list_sub_order_items(s["id"]),
                "cargo_shipment": repo.get_cargo_shipment(s["id"]),
            }
            for s in subs
        ]
    }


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
    order.pop("buyer_email", None)
    return {"order": {**order, "sub_orders": subs}}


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
