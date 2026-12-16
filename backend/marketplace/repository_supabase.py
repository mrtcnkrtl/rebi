"""
Pazaryeri Supabase deposu: `InMemoryMarketplaceRepository` ile aynı arayüz, kalıcı PostgreSQL.

- Satırlar tablo sütunlarına yazılır; servisin tuttuğu ve tabloda sütunu olmayan alanlar (ör. `checkout_url`,
  `branch_name`) `extra` jsonb sütununda saklanır ve okurken geri açılır. Böylece servis kodu iki depoda aynı çalışır.
- Stok rezervasyonu / düşümü / iadesi yalnız atomik RPC'lerle yapılır (`marketplace_*_stock` fonksiyonları).
  Teklif kaydı (`upsert_offer`) mevcut bir teklifte `reserved_qty`'ye dokunmaz; rezervasyonu yalnız RPC'ler değiştirir.
- Yevmiye (`ledger_entries`) yalnız eklenir; veritabanı tetikleyicisi güncelleme ve silmeyi engeller.
"""

from __future__ import annotations

import copy
import uuid
from datetime import datetime, timezone
from typing import Any, Iterable, Optional

from marketplace.commission import CommissionRule
from marketplace.ledger import JournalBatch, LedgerEntry

PAGE = 1000

# Migration'daki sütunlar (`extra` hariç). tests/test_marketplace_supabase.py migration'la eşleştiğini sınar.
COLUMNS: dict[str, frozenset[str]] = {
    "merchants": frozenset(
        "id slug display_name legal_name merchant_type is_first_party tax_no tax_office mersis_no kep_address iban "
        "tax_regime payment_provider sub_merchant_key sub_merchant_type sub_merchant_status kyc_status "
        "kyc_rejection_reason commission_tier rating_avg rating_count cancel_rate sla_score contact_email "
        "contact_phone created_at updated_at".split()
    ),
    "merchant_branches": frozenset(
        "id merchant_id name city district neighborhood address_text lat lng courier_enabled courier_mode "
        "delivery_radius_m prep_time_minutes min_courier_basket_minor working_hours is_accepting_orders "
        "cargo_enabled cargo_sender_address_id cargo_cutoff_hour max_ship_sla_hours is_active created_at "
        "updated_at".split()
    ),
    "brands": frozenset("id slug name uts_firm_no is_verified requires_auth_letter created_at".split()),
    "catalog_products": frozenset(
        "id store_product_id brand_id slug gtin_ean13 uts_notification_no name_tr name_en summary_tr summary_en "
        "description_tr description_en usage_tr usage_en inci size_label product_type step_order ingredient_ids "
        "images external_ref desi weight_grams temp_sensitive fragile hygiene_sealed moderation_status "
        "moderation_note created_by_merchant_id sort_order created_at updated_at".split()
    ),
    "merchant_offers": frozenset(
        "id catalog_product_id merchant_id branch_id sku_code price_minor compare_at_minor vat_rate currency "
        "stock_qty reserved_qty expiry_date batch_lot_no fulfillment_modes status buybox_score created_at "
        "updated_at".split()
    ),
    "orders": frozenset(
        "id order_no user_id shipping_address_snapshot billing_address_snapshot items_subtotal_minor "
        "delivery_total_minor platform_fee_minor discount_total_minor grand_total_minor currency payment_status "
        "payment_provider provider_payment_id idempotency_key sales_contract_snapshot created_at updated_at".split()
    ),
    "sub_orders": frozenset(
        "id sub_order_no order_id merchant_id branch_id fulfillment_type status accept_deadline_at "
        "ship_deadline_at escrow_release_at items_subtotal_minor delivery_fee_buyer_minor "
        "delivery_fee_merchant_minor commission_total_minor commission_vat_minor withholding_tax_minor "
        "merchant_net_payout_minor cancel_reason accepted_at ready_at delivered_at completed_at created_at "
        "updated_at".split()
    ),
    "sub_order_items": frozenset(
        "id sub_order_id offer_id catalog_product_id product_snapshot quantity unit_price_minor line_gross_minor "
        "vat_rate line_net_excl_vat_minor commission_rate_bps commission_minor withholding_tax_minor "
        "sub_merchant_payout_minor provider_payment_transaction_id escrow_status created_at".split()
    ),
    "cargo_shipments": frozenset(
        "id sub_order_id provider carrier_code external_shipment_id campaign_barcode tracking_number "
        "label_pdf_url desi actual_cost_minor status events created_at updated_at".split()
    ),
    "courier_deliveries": frozenset(
        "id sub_order_id dispatch_mode provider external_job_id quoted_fee_minor actual_fee_minor courier_name "
        "courier_masked_phone last_lat last_lng last_location_at eta_minutes delivery_pin_hash proof_photo_url "
        "own_courier_token_hash status events created_at updated_at".split()
    ),
    "return_disputes": frozenset(
        "id sub_order_id sub_order_item_id buyer_id reason hygiene_seal_intact description evidence_photos "
        "return_cargo_code status resolution_note refunded_minor created_at updated_at".split()
    ),
    "product_reviews": frozenset(
        "id catalog_product_id merchant_id sub_order_item_id user_id product_rating seller_rating "
        "delivery_rating buyer_skin_type buyer_concerns comment photos moderation_status created_at".split()
    ),
}

# Boş metin uuid sütununa yazılamaz; bu sütunlarda "" → NULL.
_UUID_COLUMNS = frozenset(
    "id merchant_id branch_id brand_id catalog_product_id offer_id order_id sub_order_id sub_order_item_id "
    "user_id buyer_id store_product_id created_by_merchant_id".split()
)


def _now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def _to_row(table: str, data: dict[str, Any]) -> dict[str, Any]:
    cols = COLUMNS[table]
    row: dict[str, Any] = {}
    extra: dict[str, Any] = {}
    for key, value in data.items():
        if key == "extra":
            continue
        if key in cols:
            row[key] = None if (key in _UUID_COLUMNS and value == "") else value
        else:
            extra[key] = value
    row["extra"] = extra
    return row


def _from_row(row: Optional[dict[str, Any]]) -> Optional[dict[str, Any]]:
    if not row:
        return None
    out = dict(row)
    extra = out.pop("extra", None) or {}
    for key, value in extra.items():
        out.setdefault(key, value)
    return out


def _is_invalid_input(exc: Exception) -> bool:
    """Postgres 22P02: ör. uuid sütununa uuid olmayan değer. Okumada "kayıt yok" anlamına gelir."""
    code = getattr(exc, "code", None)
    return code == "22P02" or "invalid input syntax" in str(exc)


def _parse_ts(value: Any) -> Optional[datetime]:
    if value in (None, ""):
        return None
    if isinstance(value, datetime):
        return value
    return datetime.fromisoformat(str(value).replace("Z", "+00:00"))


class SupabaseMarketplaceRepository:
    """Kalıcı pazaryeri deposu (service_role istemcisiyle)."""

    def __init__(self, client: Any) -> None:
        self.sb = client

    # ── Genel yardımcılar ────────────────────────────────────────────────────

    def _select(self, table: str, filters: Iterable[tuple[str, str, Any]] = (), order: Optional[str] = None,
                desc: bool = False) -> list[dict[str, Any]]:
        """Tüm eşleşen satırlar; PostgREST satır sınırına karşı sayfalı okur."""
        out: list[dict[str, Any]] = []
        start = 0
        while True:
            q = self.sb.table(table).select("*")
            for op, col, val in filters:
                q = q.in_(col, list(val)) if op == "in" else q.eq(col, val)
            if order:
                q = q.order(order, desc=desc)
            q = q.order("id")
            try:
                page = list(q.range(start, start + PAGE - 1).execute().data or [])
            except Exception as exc:
                if _is_invalid_input(exc):
                    return []
                raise
            out.extend(page)
            if len(page) < PAGE:
                return out
            start += PAGE

    def _one(self, table: str, **eq: Any) -> Optional[dict[str, Any]]:
        q = self.sb.table(table).select("*")
        for col, val in eq.items():
            q = q.eq(col, val)
        try:
            rows = q.limit(1).execute().data or []
        except Exception as exc:
            if _is_invalid_input(exc):
                return None
            raise
        return _from_row(rows[0]) if rows else None

    def _save(self, table: str, data: dict[str, Any], on_conflict: str = "id") -> dict[str, Any]:
        data = copy.deepcopy(data)
        if not data.get("id"):
            data["id"] = str(uuid.uuid4())
        row = _to_row(table, data)
        if "updated_at" in COLUMNS[table]:
            row["updated_at"] = _now_iso()
        res = self.sb.table(table).upsert(row, on_conflict=on_conflict).execute()
        saved = (res.data or [row])[0]
        return _from_row(saved) or data

    def _rpc(self, name: str, params: dict[str, Any]) -> Any:
        data = self.sb.rpc(name, params).execute().data
        if isinstance(data, list):
            return data[0] if len(data) == 1 and not isinstance(data[0], dict) else data
        return data

    # ── Satıcı & Şube ────────────────────────────────────────────────────────

    def save_merchant(self, row: dict[str, Any]) -> dict[str, Any]:
        return self._save("merchants", row)

    def get_merchant(self, merchant_id: str) -> Optional[dict[str, Any]]:
        return self._one("merchants", id=merchant_id)

    def get_merchant_by_slug(self, slug: str) -> Optional[dict[str, Any]]:
        return self._one("merchants", slug=slug)

    def list_merchants(self) -> list[dict[str, Any]]:
        return [_from_row(r) for r in self._select("merchants")]

    def add_merchant_member(self, merchant_id: str, user_id: str, role: str = "owner") -> None:
        self.sb.table("merchant_members").upsert(
            {"merchant_id": merchant_id, "user_id": user_id, "role": role, "is_active": True},
            on_conflict="merchant_id,user_id",
        ).execute()

    def list_memberships(self, user_id: str) -> list[dict[str, Any]]:
        rows = self._select("merchant_members", [("eq", "user_id", user_id)])
        return [r for r in rows if r.get("is_active")]

    def list_disputes(self, statuses: Optional[list[str]] = None) -> list[dict[str, Any]]:
        filters = [("in", "status", statuses)] if statuses else []
        return [_from_row(r) for r in self._select("return_disputes", filters, "created_at", True)]

    def list_disputes_for_sub(self, sub_order_id: str) -> list[dict[str, Any]]:
        return [_from_row(r) for r in self._select("return_disputes", [("eq", "sub_order_id", sub_order_id)], "created_at")]

    def list_recent_orders(self, limit: int = 200) -> list[dict[str, Any]]:
        """Yönetim görünümü: en yeni siparişler (tüm tabloyu okumadan)."""
        try:
            res = self.sb.table("orders").select("*").order("created_at", desc=True).limit(limit).execute()
        except Exception as exc:
            if _is_invalid_input(exc):
                return []
            raise
        return [_from_row(r) for r in (res.data or [])]

    def is_merchant_member(self, merchant_id: str, user_id: str) -> bool:
        row = self._one("merchant_members", merchant_id=merchant_id, user_id=user_id)
        return bool(row and row.get("is_active"))

    def save_branch(self, row: dict[str, Any]) -> dict[str, Any]:
        row = {k: v for k, v in row.items() if k != "location"}
        return self._save("merchant_branches", row)

    def get_branch(self, branch_id: str) -> Optional[dict[str, Any]]:
        b = self._one("merchant_branches", id=branch_id)
        if b:
            b.pop("location", None)
        return b

    def list_branches(self, merchant_id: Optional[str] = None) -> list[dict[str, Any]]:
        filters = [("eq", "merchant_id", merchant_id)] if merchant_id else []
        out = [_from_row(r) for r in self._select("merchant_branches", filters)]
        for b in out:
            b.pop("location", None)
        return out

    # ── Marka, Canonical Katalog ve Teklifler ────────────────────────────────

    def save_brand(self, row: dict[str, Any]) -> dict[str, Any]:
        return self._save("brands", row)

    def get_brand_by_slug(self, slug: str) -> Optional[dict[str, Any]]:
        return self._one("brands", slug=slug)

    def save_catalog_product(self, row: dict[str, Any]) -> dict[str, Any]:
        return self._save("catalog_products", row)

    def get_catalog_product(self, product_id: str) -> Optional[dict[str, Any]]:
        return self._one("catalog_products", id=product_id)

    def get_catalog_product_by_slug(self, slug: str) -> Optional[dict[str, Any]]:
        return self._one("catalog_products", slug=slug)

    def list_catalog_products(self) -> list[dict[str, Any]]:
        rows = [_from_row(r) for r in self._select("catalog_products")]
        rows.sort(key=lambda r: (int(r.get("sort_order") or 100), str(r.get("name_tr") or "")))
        return rows

    def upsert_offer(self, row: dict[str, Any]) -> dict[str, Any]:
        row = copy.deepcopy(row)
        existing = self._one(
            "merchant_offers", catalog_product_id=row["catalog_product_id"], branch_id=row["branch_id"]
        )
        if existing:
            row["id"] = existing["id"]
            # Rezervasyon sayacı yalnız RPC'lerle değişir; eski bir okumayla ezilmesin.
            row.pop("reserved_qty", None)
        else:
            row.setdefault("reserved_qty", 0)
        return self._save("merchant_offers", row)

    def get_offer(self, offer_id: str) -> Optional[dict[str, Any]]:
        return self._one("merchant_offers", id=offer_id)

    def list_offers(self, catalog_product_id: Optional[str] = None, merchant_id: Optional[str] = None) -> list[dict[str, Any]]:
        filters = []
        if catalog_product_id:
            filters.append(("eq", "catalog_product_id", catalog_product_id))
        if merchant_id:
            filters.append(("eq", "merchant_id", merchant_id))
        return [_from_row(r) for r in self._select("merchant_offers", filters)]

    # ── Atomik Stok Rezervasyonu (RPC) ───────────────────────────────────────

    def reserve_stock_batch(
        self,
        *,
        user_id: str,
        checkout_session_id: str,
        items: list[tuple[str, int]],
        ttl_seconds: int = 600,
    ) -> tuple[bool, Optional[str]]:
        """Ya hep ya hiç: bir kalem rezerve edilemezse oturumun tüm rezervasyonları bırakılır."""
        for offer_id, qty in items:
            ok = self._rpc(
                "marketplace_reserve_stock",
                {
                    "p_offer_id": offer_id,
                    "p_user_id": user_id,
                    "p_checkout_session_id": checkout_session_id,
                    "p_quantity": int(qty),
                    "p_ttl_seconds": int(ttl_seconds),
                },
            )
            if ok is not True:
                self.release_reservations(checkout_session_id)
                offer = self.get_offer(offer_id)
                if not offer or offer.get("status") != "active":
                    return False, f"Teklif satışa kapalı ({offer_id})."
                avail = int(offer.get("stock_qty") or 0) - int(offer.get("reserved_qty") or 0)
                return False, f"Yetersiz stok (mevcut: {max(0, avail)}, istenen: {qty})."
        return True, None

    def consume_reservations(self, checkout_session_id: str) -> int:
        return int(self._rpc("marketplace_consume_reservation", {"p_checkout_session_id": checkout_session_id}) or 0)

    def release_reservations(self, checkout_session_id: str) -> int:
        return int(self._rpc("marketplace_release_reservation", {"p_checkout_session_id": checkout_session_id}) or 0)

    def restore_stock_for_item(self, offer_id: str, quantity: int) -> None:
        self._rpc("marketplace_restore_stock", {"p_offer_id": offer_id, "p_quantity": int(quantity)})

    # ── Siparişler, Alt Siparişler, Lojistik ─────────────────────────────────

    def save_order(self, order: dict[str, Any]) -> dict[str, Any]:
        return self._save("orders", order)

    def get_order(self, order_id: str) -> Optional[dict[str, Any]]:
        return self._one("orders", id=order_id)

    def get_order_by_idempotency(self, key: str) -> Optional[dict[str, Any]]:
        return self._one("orders", idempotency_key=key)

    def get_order_by_provider_payment_id(self, provider_payment_id: str) -> Optional[dict[str, Any]]:
        return self._one("orders", provider_payment_id=provider_payment_id)

    def list_orders_for_user(self, user_id: str) -> list[dict[str, Any]]:
        return [_from_row(r) for r in self._select("orders", [("eq", "user_id", user_id)], "created_at", True)]

    def save_sub_order(self, sub: dict[str, Any]) -> dict[str, Any]:
        return self._save("sub_orders", sub)

    def get_sub_order(self, sub_order_id: str) -> Optional[dict[str, Any]]:
        return self._one("sub_orders", id=sub_order_id)

    def list_sub_orders(
        self, *, order_id: Optional[str] = None, merchant_id: Optional[str] = None, status: Optional[str] = None
    ) -> list[dict[str, Any]]:
        filters = []
        if order_id:
            filters.append(("eq", "order_id", order_id))
        if merchant_id:
            filters.append(("eq", "merchant_id", merchant_id))
        if status:
            filters.append(("eq", "status", status))
        return [_from_row(r) for r in self._select("sub_orders", filters, "created_at", True)]

    def save_sub_order_item(self, item: dict[str, Any]) -> dict[str, Any]:
        return self._save("sub_order_items", item)

    def get_sub_order_item(self, item_id: str) -> Optional[dict[str, Any]]:
        return self._one("sub_order_items", id=item_id)

    def list_sub_order_items(self, sub_order_id: str) -> list[dict[str, Any]]:
        return [_from_row(r) for r in self._select("sub_order_items", [("eq", "sub_order_id", sub_order_id)])]

    def save_cargo_shipment(self, row: dict[str, Any]) -> dict[str, Any]:
        row = copy.deepcopy(row)
        existing = self._one("cargo_shipments", sub_order_id=row["sub_order_id"])
        if existing:
            row["id"] = existing["id"]
        return self._save("cargo_shipments", row)

    def get_cargo_shipment(self, sub_order_id: str) -> Optional[dict[str, Any]]:
        return self._one("cargo_shipments", sub_order_id=sub_order_id)

    def save_courier_delivery(self, row: dict[str, Any]) -> dict[str, Any]:
        return self._save("courier_deliveries", row)

    def get_courier_delivery(self, delivery_id: str) -> Optional[dict[str, Any]]:
        return self._one("courier_deliveries", id=delivery_id)

    def get_courier_delivery_by_sub_order(self, sub_order_id: str) -> Optional[dict[str, Any]]:
        return self._one("courier_deliveries", sub_order_id=sub_order_id)

    # ── Komisyon, Ledger, Uyuşmazlık, Yorum, Webhook, Audit ──────────────────

    def add_commission_rule(self, rule: CommissionRule) -> CommissionRule:
        self.sb.table("commission_rules").insert(
            {
                "id": rule.id,
                "name": rule.name,
                "priority": rule.priority,
                "merchant_id": rule.merchant_id or None,
                "brand_id": rule.brand_id or None,
                "product_type": rule.product_type,
                "fulfillment_type": rule.fulfillment_type,
                "rate_bps": rule.rate_bps,
                "fixed_fee_minor": rule.fixed_fee_minor,
                "effective_from": (rule.effective_from or datetime.now(timezone.utc)).isoformat(),
                "effective_to": rule.effective_to.isoformat() if rule.effective_to else None,
                "is_active": rule.is_active,
            }
        ).execute()
        return rule

    def list_commission_rules(self) -> list[CommissionRule]:
        return [
            CommissionRule(
                id=str(r["id"]),
                name=str(r.get("name") or ""),
                priority=int(r.get("priority") or 100),
                rate_bps=int(r.get("rate_bps") or 0),
                fixed_fee_minor=int(r.get("fixed_fee_minor") or 0),
                merchant_id=r.get("merchant_id"),
                brand_id=r.get("brand_id"),
                product_type=r.get("product_type"),
                fulfillment_type=r.get("fulfillment_type"),
                effective_from=_parse_ts(r.get("effective_from")),
                effective_to=_parse_ts(r.get("effective_to")),
                is_active=bool(r.get("is_active", True)),
            )
            for r in self._select("commission_rules")
        ]

    def append_ledger_batch(self, batch: JournalBatch) -> None:
        batch.assert_balanced()
        if not batch.entries:
            return
        self.sb.table("ledger_entries").insert(
            [
                {
                    "id": e.id,
                    "journal_id": e.journal_id,
                    "sub_order_id": e.sub_order_id or None,
                    "merchant_id": e.merchant_id or None,
                    "account_code": e.account_code,
                    "direction": e.direction,
                    "amount_minor": int(e.amount_minor),
                    "currency": e.currency,
                    "description": e.description,
                    "created_at": e.created_at,
                }
                for e in batch.entries
            ]
        ).execute()

    def list_ledger_entries(self, merchant_id: Optional[str] = None, sub_order_id: Optional[str] = None) -> list[LedgerEntry]:
        filters = []
        if merchant_id:
            filters.append(("eq", "merchant_id", merchant_id))
        if sub_order_id:
            filters.append(("eq", "sub_order_id", sub_order_id))
        return [
            LedgerEntry(
                id=str(r["id"]),
                journal_id=str(r["journal_id"]),
                sub_order_id=str(r.get("sub_order_id") or ""),
                merchant_id=str(r.get("merchant_id") or ""),
                account_code=str(r["account_code"]),
                direction=str(r["direction"]),
                amount_minor=int(r["amount_minor"]),
                currency=str(r.get("currency") or "TRY"),
                description=str(r.get("description") or ""),
                created_at=str(r.get("created_at") or ""),
            )
            for r in self._select("ledger_entries", filters, "created_at")
        ]

    def save_dispute(self, row: dict[str, Any]) -> dict[str, Any]:
        return self._save("return_disputes", row)

    def get_dispute(self, dispute_id: str) -> Optional[dict[str, Any]]:
        return self._one("return_disputes", id=dispute_id)

    def save_review(self, row: dict[str, Any]) -> dict[str, Any]:
        return self._save("product_reviews", row)

    def has_review_for_item(self, sub_order_item_id: str) -> bool:
        return self._one("product_reviews", sub_order_item_id=sub_order_item_id) is not None

    def list_reviews_for_product(self, catalog_product_id: str, skin_type: Optional[str] = None) -> list[dict[str, Any]]:
        out = [
            _from_row(r)
            for r in self._select(
                "product_reviews",
                [("eq", "catalog_product_id", catalog_product_id), ("eq", "moderation_status", "approved")],
                "created_at",
                True,
            )
        ]
        if skin_type:
            want = skin_type.strip().casefold()
            out = [r for r in out if str(r.get("buyer_skin_type") or "").casefold() == want]
        return out

    def record_webhook_once(self, provider: str, provider_event_id: str) -> bool:
        """İlk kez görülüyorsa True; (provider, event) tekilliği veritabanında sağlanır."""
        res = (
            self.sb.table("payment_webhook_events")
            .upsert(
                {
                    "provider": provider,
                    "provider_event_id": provider_event_id,
                    "event_type": "payment",
                    "payload": {},
                },
                on_conflict="provider,provider_event_id",
                ignore_duplicates=True,
            )
            .execute()
        )
        return bool(res.data)

    def append_audit_log(
        self,
        *,
        actor_id: str,
        actor_role: str,
        action: str,
        entity_type: str,
        entity_id: str,
        meta: Optional[dict[str, Any]] = None,
    ) -> None:
        self.sb.table("marketplace_audit_logs").insert(
            {
                "actor_id": actor_id,
                "actor_role": actor_role,
                "action": action,
                "entity_type": entity_type,
                "entity_id": entity_id,
                "meta": copy.deepcopy(meta or {}),
            }
        ).execute()
