"""
Pazaryeri Veri Deposu Katmanı (InMemory + Supabase PostgreSQL).

- Üretimde (`MARKETPLACE_USE_SUPABASE=1` ve `SUPABASE_URL` aktifken) Supabase PostgreSQL +
  atomik `marketplace_reserve_stock` / `marketplace_consume_reservation` RPC'leri kullanılır.
- Yerel geliştirme ve otomatik `pytest` paketinde tam eşdeğer, thread-safe (`RLock`)
  `InMemoryMarketplaceRepository` çalışır; mevcut Rebi 1P kataloğu otomatik tohumlanır.
"""

from __future__ import annotations

import copy
import os
import threading
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Optional

from marketplace.commission import CommissionRule
from marketplace.ledger import JournalBatch, LedgerEntry


class InMemoryMarketplaceRepository:
    """Atomik stok kilidi, idempotency ve append-only yevmiye destekli bellek içi depo."""

    def __init__(self) -> None:
        self._lock = threading.RLock()
        self.merchants: dict[str, dict[str, Any]] = {}
        self.merchant_members: list[dict[str, Any]] = []
        self.branches: dict[str, dict[str, Any]] = {}
        self.brands: dict[str, dict[str, Any]] = {}
        self.catalog_products: dict[str, dict[str, Any]] = {}
        self.offers: dict[str, dict[str, Any]] = {}
        self.reservations: dict[str, dict[str, Any]] = {}  # key: f"{session}:{offer_id}"
        self.orders: dict[str, dict[str, Any]] = {}
        self.orders_by_idempotency: dict[str, str] = {}
        self.sub_orders: dict[str, dict[str, Any]] = {}
        self.sub_order_items: dict[str, dict[str, Any]] = {}
        self.cargo_shipments: dict[str, dict[str, Any]] = {}  # key: sub_order_id
        self.courier_deliveries: dict[str, dict[str, Any]] = {}  # key: delivery_id
        self.courier_by_sub_order: dict[str, str] = {}
        self.commission_rules: list[CommissionRule] = [
            CommissionRule(
                id="default-global",
                name="Varsayılan 3P Kozmetik Komisyonu (%15)",
                priority=1000,
                rate_bps=1500,
                fixed_fee_minor=0,
                is_active=True,
            )
        ]
        self.ledger_entries: list[LedgerEntry] = []
        self.disputes: dict[str, dict[str, Any]] = {}
        self.reviews: dict[str, dict[str, Any]] = {}
        self.review_by_item: dict[str, str] = {}
        self.webhook_events: set[tuple[str, str]] = set()
        self.audit_logs: list[dict[str, Any]] = []

    # ── Satıcı & Şube ────────────────────────────────────────────────────────

    def save_merchant(self, row: dict[str, Any]) -> dict[str, Any]:
        with self._lock:
            row = copy.deepcopy(row)
            if not row.get("id"):
                row["id"] = str(uuid.uuid4())
            self.merchants[row["id"]] = row
            return copy.deepcopy(row)

    def get_merchant(self, merchant_id: str) -> Optional[dict[str, Any]]:
        with self._lock:
            m = self.merchants.get(merchant_id)
            return copy.deepcopy(m) if m else None

    def get_merchant_by_slug(self, slug: str) -> Optional[dict[str, Any]]:
        with self._lock:
            for m in self.merchants.values():
                if m.get("slug") == slug:
                    return copy.deepcopy(m)
            return None

    def list_merchants(self) -> list[dict[str, Any]]:
        with self._lock:
            return [copy.deepcopy(m) for m in self.merchants.values()]

    def add_merchant_member(self, merchant_id: str, user_id: str, role: str = "owner") -> None:
        with self._lock:
            for m in self.merchant_members:
                if m["merchant_id"] == merchant_id and m["user_id"] == user_id:
                    m["role"] = role
                    m["is_active"] = True
                    return
            self.merchant_members.append(
                {"merchant_id": merchant_id, "user_id": user_id, "role": role, "is_active": True}
            )

    def list_memberships(self, user_id: str) -> list[dict[str, Any]]:
        with self._lock:
            return [copy.deepcopy(m) for m in self.merchant_members if m["user_id"] == user_id and m["is_active"]]

    def list_disputes(self, statuses: Optional[list[str]] = None) -> list[dict[str, Any]]:
        with self._lock:
            out = [copy.deepcopy(d) for d in self.disputes.values() if not statuses or d.get("status") in statuses]
            out.sort(key=lambda r: str(r.get("created_at") or ""), reverse=True)
            return out

    def list_disputes_for_sub(self, sub_order_id: str) -> list[dict[str, Any]]:
        with self._lock:
            out = [copy.deepcopy(d) for d in self.disputes.values() if d.get("sub_order_id") == sub_order_id]
            out.sort(key=lambda r: str(r.get("created_at") or ""))
            return out

    def list_recent_orders(self, limit: int = 200) -> list[dict[str, Any]]:
        with self._lock:
            out = sorted(self.orders.values(), key=lambda r: str(r.get("created_at") or ""), reverse=True)
            return [copy.deepcopy(o) for o in out[:limit]]

    def is_merchant_member(self, merchant_id: str, user_id: str) -> bool:
        with self._lock:
            return any(
                m["merchant_id"] == merchant_id and m["user_id"] == user_id and m["is_active"]
                for m in self.merchant_members
            )

    def save_branch(self, row: dict[str, Any]) -> dict[str, Any]:
        with self._lock:
            row = copy.deepcopy(row)
            if not row.get("id"):
                row["id"] = str(uuid.uuid4())
            self.branches[row["id"]] = row
            return copy.deepcopy(row)

    def get_branch(self, branch_id: str) -> Optional[dict[str, Any]]:
        with self._lock:
            b = self.branches.get(branch_id)
            return copy.deepcopy(b) if b else None

    def list_branches(self, merchant_id: Optional[str] = None) -> list[dict[str, Any]]:
        with self._lock:
            out = list(self.branches.values())
            if merchant_id:
                out = [b for b in out if b.get("merchant_id") == merchant_id]
            return [copy.deepcopy(b) for b in out]

    # ── Marka, Canonical Katalog ve Teklifler ────────────────────────────────

    def save_brand(self, row: dict[str, Any]) -> dict[str, Any]:
        with self._lock:
            row = copy.deepcopy(row)
            if not row.get("id"):
                row["id"] = str(uuid.uuid4())
            self.brands[row["id"]] = row
            return copy.deepcopy(row)

    def get_brand_by_slug(self, slug: str) -> Optional[dict[str, Any]]:
        with self._lock:
            for b in self.brands.values():
                if b.get("slug") == slug:
                    return copy.deepcopy(b)
            return None

    def save_catalog_product(self, row: dict[str, Any]) -> dict[str, Any]:
        with self._lock:
            row = copy.deepcopy(row)
            if not row.get("id"):
                row["id"] = str(uuid.uuid4())
            self.catalog_products[row["id"]] = row
            return copy.deepcopy(row)

    def get_catalog_product(self, product_id: str) -> Optional[dict[str, Any]]:
        with self._lock:
            p = self.catalog_products.get(product_id)
            return copy.deepcopy(p) if p else None

    def get_catalog_product_by_slug(self, slug: str) -> Optional[dict[str, Any]]:
        with self._lock:
            for p in self.catalog_products.values():
                if p.get("slug") == slug:
                    return copy.deepcopy(p)
            return None

    def list_catalog_products(self) -> list[dict[str, Any]]:
        with self._lock:
            rows = [copy.deepcopy(p) for p in self.catalog_products.values()]
            rows.sort(key=lambda r: (int(r.get("sort_order") or 100), str(r.get("name_tr") or "")))
            return rows

    def upsert_offer(self, row: dict[str, Any]) -> dict[str, Any]:
        with self._lock:
            row = copy.deepcopy(row)
            # UNIQUE (catalog_product_id, branch_id)
            existing_id = None
            for oid, existing in self.offers.items():
                if (
                    existing["catalog_product_id"] == row["catalog_product_id"]
                    and existing["branch_id"] == row["branch_id"]
                ):
                    existing_id = oid
                    break
            if existing_id:
                row["id"] = existing_id
                row.setdefault("reserved_qty", self.offers[existing_id].get("reserved_qty", 0))
            elif not row.get("id"):
                row["id"] = str(uuid.uuid4())
                row.setdefault("reserved_qty", 0)
            self.offers[row["id"]] = row
            return copy.deepcopy(row)

    def get_offer(self, offer_id: str) -> Optional[dict[str, Any]]:
        with self._lock:
            o = self.offers.get(offer_id)
            return copy.deepcopy(o) if o else None

    def list_offers(self, catalog_product_id: Optional[str] = None, merchant_id: Optional[str] = None) -> list[dict[str, Any]]:
        with self._lock:
            out = list(self.offers.values())
            if catalog_product_id:
                out = [o for o in out if o.get("catalog_product_id") == catalog_product_id]
            if merchant_id:
                out = [o for o in out if o.get("merchant_id") == merchant_id]
            return [copy.deepcopy(o) for o in out]

    # ── Atomik Stok Rezervasyonu ─────────────────────────────────────────────

    def _expire_reservations_locked(self, offer_id: Optional[str] = None, now: Optional[datetime] = None) -> None:
        ref = now or datetime.now(timezone.utc)
        for res in self.reservations.values():
            if res["status"] != "held":
                continue
            if offer_id and res["offer_id"] != offer_id:
                continue
            exp = datetime.fromisoformat(res["expires_at"])
            if exp < ref:
                res["status"] = "expired"
                offer = self.offers.get(res["offer_id"])
                if offer:
                    offer["reserved_qty"] = max(0, int(offer.get("reserved_qty") or 0) - int(res["quantity"]))

    def reserve_stock_batch(
        self,
        *,
        user_id: str,
        checkout_session_id: str,
        items: list[tuple[str, int]],
        ttl_seconds: int = 600,
    ) -> tuple[bool, Optional[str]]:
        """
        Tüm sepet kalemleri için ya hep ya hiç (all-or-nothing) atomik stok rezervasyonu.
        Aynı milisaniyede son 1 ürün için yarışan 2 alıcıdan yalnız 1'i başarılı olur.
        """
        now = datetime.now(timezone.utc)
        expires_at = (now + timedelta(seconds=max(60, ttl_seconds))).isoformat()
        with self._lock:
            self._expire_reservations_locked(now=now)
            for offer_id, qty in items:
                offer = self.offers.get(offer_id)
                if not offer or offer.get("status") != "active":
                    return False, f"Teklif satışa kapalı ({offer_id})."
                avail = int(offer.get("stock_qty") or 0) - int(offer.get("reserved_qty") or 0)
                if avail < qty:
                    return False, f"Yetersiz stok (mevcut: {max(0, avail)}, istenen: {qty})."

            for offer_id, qty in items:
                offer = self.offers[offer_id]
                offer["reserved_qty"] = int(offer.get("reserved_qty") or 0) + qty
                rkey = f"{checkout_session_id}:{offer_id}"
                self.reservations[rkey] = {
                    "id": str(uuid.uuid4()),
                    "offer_id": offer_id,
                    "user_id": user_id,
                    "checkout_session_id": checkout_session_id,
                    "quantity": qty,
                    "status": "held",
                    "expires_at": expires_at,
                }
            return True, None

    def consume_reservations(self, checkout_session_id: str) -> int:
        with self._lock:
            count = 0
            for res in self.reservations.values():
                if res["checkout_session_id"] != checkout_session_id or res["status"] != "held":
                    continue
                offer = self.offers.get(res["offer_id"])
                if offer:
                    offer["stock_qty"] = max(0, int(offer.get("stock_qty") or 0) - int(res["quantity"]))
                    offer["reserved_qty"] = max(0, int(offer.get("reserved_qty") or 0) - int(res["quantity"]))
                    if offer["stock_qty"] == 0:
                        offer["status"] = "out_of_stock"
                res["status"] = "consumed"
                count += 1
            return count

    def release_reservations(self, checkout_session_id: str) -> int:
        with self._lock:
            count = 0
            for res in self.reservations.values():
                if res["checkout_session_id"] != checkout_session_id or res["status"] != "held":
                    continue
                offer = self.offers.get(res["offer_id"])
                if offer:
                    offer["reserved_qty"] = max(0, int(offer.get("reserved_qty") or 0) - int(res["quantity"]))
                res["status"] = "released"
                count += 1
            return count

    def restore_stock_for_item(self, offer_id: str, quantity: int) -> None:
        with self._lock:
            offer = self.offers.get(offer_id)
            if not offer:
                return
            offer["stock_qty"] = int(offer.get("stock_qty") or 0) + int(quantity)
            if offer.get("status") == "out_of_stock" and offer["stock_qty"] > 0:
                offer["status"] = "active"

    # ── Siparişler, Alt Siparişler, Lojistik ─────────────────────────────────

    def save_order(self, order: dict[str, Any]) -> dict[str, Any]:
        with self._lock:
            order = copy.deepcopy(order)
            self.orders[order["id"]] = order
            if order.get("idempotency_key"):
                self.orders_by_idempotency[order["idempotency_key"]] = order["id"]
            return copy.deepcopy(order)

    def get_order(self, order_id: str) -> Optional[dict[str, Any]]:
        with self._lock:
            o = self.orders.get(order_id)
            return copy.deepcopy(o) if o else None

    def get_order_by_idempotency(self, key: str) -> Optional[dict[str, Any]]:
        with self._lock:
            oid = self.orders_by_idempotency.get(key)
            return copy.deepcopy(self.orders[oid]) if oid and oid in self.orders else None

    def get_order_by_provider_payment_id(self, provider_payment_id: str) -> Optional[dict[str, Any]]:
        with self._lock:
            for o in self.orders.values():
                if o.get("provider_payment_id") == provider_payment_id:
                    return copy.deepcopy(o)
            return None

    def list_orders_for_user(self, user_id: str) -> list[dict[str, Any]]:
        with self._lock:
            out = [copy.deepcopy(o) for o in self.orders.values() if o.get("user_id") == user_id]
            out.sort(key=lambda r: str(r.get("created_at") or ""), reverse=True)
            return out

    def save_sub_order(self, sub: dict[str, Any]) -> dict[str, Any]:
        with self._lock:
            sub = copy.deepcopy(sub)
            self.sub_orders[sub["id"]] = sub
            return copy.deepcopy(sub)

    def get_sub_order(self, sub_order_id: str) -> Optional[dict[str, Any]]:
        with self._lock:
            s = self.sub_orders.get(sub_order_id)
            return copy.deepcopy(s) if s else None

    def list_sub_orders(
        self, *, order_id: Optional[str] = None, merchant_id: Optional[str] = None, status: Optional[str] = None
    ) -> list[dict[str, Any]]:
        with self._lock:
            out = list(self.sub_orders.values())
            if order_id:
                out = [s for s in out if s.get("order_id") == order_id]
            if merchant_id:
                out = [s for s in out if s.get("merchant_id") == merchant_id]
            if status:
                out = [s for s in out if s.get("status") == status]
            out = [copy.deepcopy(s) for s in out]
            out.sort(key=lambda r: str(r.get("created_at") or ""), reverse=True)
            return out

    def save_sub_order_item(self, item: dict[str, Any]) -> dict[str, Any]:
        with self._lock:
            item = copy.deepcopy(item)
            self.sub_order_items[item["id"]] = item
            return copy.deepcopy(item)

    def get_sub_order_item(self, item_id: str) -> Optional[dict[str, Any]]:
        with self._lock:
            i = self.sub_order_items.get(item_id)
            return copy.deepcopy(i) if i else None

    def list_sub_order_items(self, sub_order_id: str) -> list[dict[str, Any]]:
        with self._lock:
            return [copy.deepcopy(i) for i in self.sub_order_items.values() if i.get("sub_order_id") == sub_order_id]

    def save_cargo_shipment(self, row: dict[str, Any]) -> dict[str, Any]:
        with self._lock:
            row = copy.deepcopy(row)
            self.cargo_shipments[row["sub_order_id"]] = row
            return copy.deepcopy(row)

    def get_cargo_shipment(self, sub_order_id: str) -> Optional[dict[str, Any]]:
        with self._lock:
            c = self.cargo_shipments.get(sub_order_id)
            return copy.deepcopy(c) if c else None

    def save_courier_delivery(self, row: dict[str, Any]) -> dict[str, Any]:
        with self._lock:
            row = copy.deepcopy(row)
            if not row.get("id"):
                row["id"] = str(uuid.uuid4())
            self.courier_deliveries[row["id"]] = row
            self.courier_by_sub_order[row["sub_order_id"]] = row["id"]
            return copy.deepcopy(row)

    def get_courier_delivery(self, delivery_id: str) -> Optional[dict[str, Any]]:
        with self._lock:
            d = self.courier_deliveries.get(delivery_id)
            return copy.deepcopy(d) if d else None

    def get_courier_delivery_by_sub_order(self, sub_order_id: str) -> Optional[dict[str, Any]]:
        with self._lock:
            did = self.courier_by_sub_order.get(sub_order_id)
            return copy.deepcopy(self.courier_deliveries[did]) if did and did in self.courier_deliveries else None

    # ── Komisyon, Ledger, Uyuşmazlık, Yorum, Webhook, Audit ──────────────────

    def add_commission_rule(self, rule: CommissionRule) -> CommissionRule:
        with self._lock:
            self.commission_rules.append(rule)
            return rule

    def list_commission_rules(self) -> list[CommissionRule]:
        with self._lock:
            return list(self.commission_rules)

    def append_ledger_batch(self, batch: JournalBatch) -> None:
        batch.assert_balanced()
        with self._lock:
            self.ledger_entries.extend(batch.entries)

    def list_ledger_entries(self, merchant_id: Optional[str] = None, sub_order_id: Optional[str] = None) -> list[LedgerEntry]:
        with self._lock:
            out = list(self.ledger_entries)
            if merchant_id:
                out = [e for e in out if e.merchant_id == merchant_id]
            if sub_order_id:
                out = [e for e in out if e.sub_order_id == sub_order_id]
            return out

    def save_dispute(self, row: dict[str, Any]) -> dict[str, Any]:
        with self._lock:
            row = copy.deepcopy(row)
            if not row.get("id"):
                row["id"] = str(uuid.uuid4())
            self.disputes[row["id"]] = row
            return copy.deepcopy(row)

    def get_dispute(self, dispute_id: str) -> Optional[dict[str, Any]]:
        with self._lock:
            d = self.disputes.get(dispute_id)
            return copy.deepcopy(d) if d else None

    def save_review(self, row: dict[str, Any]) -> dict[str, Any]:
        with self._lock:
            row = copy.deepcopy(row)
            if not row.get("id"):
                row["id"] = str(uuid.uuid4())
            self.reviews[row["id"]] = row
            self.review_by_item[row["sub_order_item_id"]] = row["id"]
            return copy.deepcopy(row)

    def has_review_for_item(self, sub_order_item_id: str) -> bool:
        with self._lock:
            return sub_order_item_id in self.review_by_item

    def list_reviews_for_product(self, catalog_product_id: str, skin_type: Optional[str] = None) -> list[dict[str, Any]]:
        with self._lock:
            out = [
                copy.deepcopy(r)
                for r in self.reviews.values()
                if r.get("catalog_product_id") == catalog_product_id and r.get("moderation_status") == "approved"
            ]
            if skin_type:
                want = skin_type.strip().casefold()
                out = [r for r in out if str(r.get("buyer_skin_type") or "").casefold() == want]
            out.sort(key=lambda r: str(r.get("created_at") or ""), reverse=True)
            return out

    def record_webhook_once(self, provider: str, provider_event_id: str) -> bool:
        """İlk kez görülüyorsa True, tekrarlanan webhook ise False döndürür (idempotency)."""
        with self._lock:
            key = (provider, provider_event_id)
            if key in self.webhook_events:
                return False
            self.webhook_events.add(key)
            return True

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
        with self._lock:
            self.audit_logs.append(
                {
                    "id": str(uuid.uuid4()),
                    "actor_id": actor_id,
                    "actor_role": actor_role,
                    "action": action,
                    "entity_type": entity_type,
                    "entity_id": entity_id,
                    "meta": copy.deepcopy(meta or {}),
                    "created_at": datetime.now(timezone.utc).isoformat(),
                }
            )


class MarketplaceUnavailable(RuntimeError):
    """Pazaryeri deposu bu ortamda kullanılamaz (uçlar 503 döner)."""


_SINGLETON_REPO: Optional[Any] = None
_REPO_LOCK = threading.Lock()


def repo_backend() -> str:
    """`memory` yalnız geliştirmede (tek işçi, kalıcı değil); canlıda her zaman `supabase`."""
    from marketplace.config import mock_payments_allowed

    choice = os.getenv("MARKETPLACE_REPO", "").strip().lower()
    dev = mock_payments_allowed()
    if choice == "memory" and not dev:
        raise MarketplaceUnavailable("Bellek deposu canlıda kullanılamaz (çok işçi, kalıcı değil).")
    if choice in ("memory", "supabase"):
        return choice
    return "memory" if dev else "supabase"


def get_marketplace_repo() -> Any:
    """Paylaşılan pazaryeri deposu.

    Bellek deposu ilk çağrıda Rebi 1P örnek kataloğunu tohumlar (geliştirme/test). Supabase deposu hiçbir şey
    tohumlamaz: örnek katalog uydurma fiyat ve stok içerir; canlı ürün ve teklifler yönetimden girilir.
    """
    global _SINGLETON_REPO
    if _SINGLETON_REPO is None:
        with _REPO_LOCK:
            if _SINGLETON_REPO is None:
                if repo_backend() == "supabase":
                    from marketplace.repository_supabase import SupabaseMarketplaceRepository
                    from supabase_client import get_shared_client

                    client = get_shared_client()
                    if client is None:
                        raise MarketplaceUnavailable("Pazaryeri veritabanı yapılandırılmamış.")
                    _SINGLETON_REPO = SupabaseMarketplaceRepository(client)
                else:
                    repo = InMemoryMarketplaceRepository()
                    if os.getenv("MARKETPLACE_AUTO_SEED_1P", "1").strip().lower() not in ("0", "false", "no"):
                        from marketplace.seed_marketplace import seed_rebi_first_party

                        seed_rebi_first_party(repo)
                    _SINGLETON_REPO = repo
    return _SINGLETON_REPO


def set_marketplace_repo(repo: Any) -> Any:
    """Testler için: paylaşılan depoyu verilen depoyla değiştirir."""
    global _SINGLETON_REPO
    with _REPO_LOCK:
        _SINGLETON_REPO = repo
        return repo


def reset_marketplace_repo(auto_seed_1p: bool = True) -> InMemoryMarketplaceRepository:
    """Testler için temiz bir pazaryeri deposu oluşturur."""
    global _SINGLETON_REPO
    with _REPO_LOCK:
        repo = InMemoryMarketplaceRepository()
        if auto_seed_1p:
            from marketplace.seed_marketplace import seed_rebi_first_party

            seed_rebi_first_party(repo)
        _SINGLETON_REPO = repo
        return repo
