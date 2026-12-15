"""Pazaryeri migration'ına sadık sahte Supabase: Supabase deposunu veritabanı olmadan sınamak için.

- Tablo sütunları doğrudan migration dosyasından okunur; bilinmeyen sütuna yazmak hata verir.
- Yazılan her satır JSON'a çevrilip geri okunur (PostgREST gibi): datetime/Decimal gibi taşınamayan değerler yakalanır.
- Sütun varsayılanları (id, created_at, extra, ...) ve tekil kısıtlar (upsert on_conflict) taklit edilir.
- `marketplace_*` stok RPC'leri SQL'deki mantıkla Python'da çalışır.
"""

from __future__ import annotations

import json
import re
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path

from tests.fake_supabase import FakeSupabase, FakeTable, Result

MIGRATION = Path(__file__).resolve().parents[2] / "supabase" / "migrations" / "20261210100000_marketplace_core.sql"

_EXTRA_TABLES = {
    "merchants", "merchant_branches", "brands", "catalog_products", "merchant_offers", "orders", "sub_orders",
    "sub_order_items", "cargo_shipments", "courier_deliveries", "return_disputes", "product_reviews",
}


def migration_columns() -> dict[str, set[str]]:
    sql = MIGRATION.read_text(encoding="utf-8")
    out: dict[str, set[str]] = {}
    for m in re.finditer(r"create table if not exists public\.(\w+) \((.*?)\n\);", sql, flags=re.S):
        cols = set()
        for line in m.group(2).splitlines():
            line = line.strip()
            word = line.split(" ", 1)[0] if line else ""
            if not word or word.startswith("--") or word in ("unique", "check", "primary", "constraint"):
                continue
            if re.match(r"^[a-z_][a-z0-9_]*$", word) and len(line.split()) > 1:
                cols.add(word)
        out[m.group(1)] = cols
    for t in _EXTRA_TABLES:
        assert "add column if not exists extra" in sql
        out[t].add("extra")
    return out


def _now() -> str:
    return datetime.now(timezone.utc).isoformat()


_DEFAULTS = {
    "extra": lambda: {},
    "created_at": _now,
    "updated_at": _now,
}


class _Table(FakeTable):
    def __init__(self, name: str, columns: set[str]):
        super().__init__()
        self.name = name
        self.columns = columns

    def _normalize(self, row: dict) -> dict:
        unknown = set(row) - self.columns
        if unknown:
            raise RuntimeError(f'column(s) {sorted(unknown)} of relation "{self.name}" does not exist')
        return json.loads(json.dumps(row))

    def execute(self) -> Result:
        if self._op in ("insert", "upsert") and self._payload is not None:
            rows = self._payload if isinstance(self._payload, list) else [self._payload]
            fixed = []
            for r in rows:
                r = self._normalize(r)
                if self._op == "insert" or not any(
                    self._conflict_key(e) == self._conflict_key(r) for e in self.rows
                ):
                    if "id" in self.columns:
                        r.setdefault("id", str(uuid.uuid4()))
                    for col, fn in _DEFAULTS.items():
                        if col in self.columns:
                            r.setdefault(col, fn())
                fixed.append(r)
            self._payload = fixed
        elif self._op == "update" and isinstance(self._payload, dict):
            self._payload = self._normalize(self._payload)
        return super().execute()


class MarketplacePgFake(FakeSupabase):
    def __init__(self) -> None:
        super().__init__()
        cols = migration_columns()
        self.tables = {name: _Table(name, c) for name, c in cols.items()}
        self.tables["payment_webhook_events"].unique_on = ("provider", "provider_event_id")
        # Migration'daki varsayılan küresel komisyon kuralı.
        self.tables["commission_rules"].rows.append(
            {
                "id": str(uuid.uuid4()),
                "name": "Varsayılan 3P Kozmetik Komisyonu (%15)",
                "priority": 1000,
                "merchant_id": None,
                "brand_id": None,
                "product_type": None,
                "fulfillment_type": None,
                "rate_bps": 1500,
                "fixed_fee_minor": 0,
                "effective_from": _now(),
                "effective_to": None,
                "is_active": True,
                "created_at": _now(),
            }
        )
        self.rpc_handlers = {
            "marketplace_reserve_stock": self._reserve,
            "marketplace_consume_reservation": self._consume,
            "marketplace_release_reservation": self._release,
            "marketplace_restore_stock": self._restore,
        }

    def table(self, name: str):
        if name not in self.tables:
            raise RuntimeError(f'relation "public.{name}" does not exist')
        return self.tables[name]._reset()

    # ── SQL fonksiyonlarının Python karşılıkları ──
    def _offer(self, offer_id):
        return next((o for o in self.tables["merchant_offers"].rows if o["id"] == offer_id), None)

    def _reserve(self, p):
        if p["p_quantity"] <= 0:
            return False
        now = datetime.now(timezone.utc)
        offer = self._offer(p["p_offer_id"])
        for r in self.tables["stock_reservations"].rows:
            if r["offer_id"] == p["p_offer_id"] and r["status"] == "held" and datetime.fromisoformat(r["expires_at"]) < now:
                r["status"] = "expired"
                if offer:
                    offer["reserved_qty"] = max(0, offer["reserved_qty"] - r["quantity"])
        if not offer or offer.get("status") != "active":
            return False
        if offer["stock_qty"] - offer["reserved_qty"] < p["p_quantity"]:
            return False
        offer["reserved_qty"] += p["p_quantity"]
        exp = (now + timedelta(seconds=max(60, p.get("p_ttl_seconds", 600)))).isoformat()
        rows = self.tables["stock_reservations"].rows
        hit = next(
            (r for r in rows if r["checkout_session_id"] == p["p_checkout_session_id"] and r["offer_id"] == p["p_offer_id"]),
            None,
        )
        if hit:
            hit.update(quantity=p["p_quantity"], status="held", expires_at=exp)
        else:
            rows.append(
                {
                    "id": str(uuid.uuid4()),
                    "offer_id": p["p_offer_id"],
                    "user_id": p["p_user_id"],
                    "checkout_session_id": p["p_checkout_session_id"],
                    "quantity": p["p_quantity"],
                    "status": "held",
                    "expires_at": exp,
                    "created_at": _now(),
                }
            )
        return True

    def _held(self, session):
        return [
            r for r in self.tables["stock_reservations"].rows
            if r["checkout_session_id"] == session and r["status"] == "held"
        ]

    def _consume(self, p):
        n = 0
        for r in self._held(p["p_checkout_session_id"]):
            o = self._offer(r["offer_id"])
            new_stock = max(0, o["stock_qty"] - r["quantity"])
            o["reserved_qty"] = max(0, o["reserved_qty"] - r["quantity"])
            if new_stock == 0:
                o["status"] = "out_of_stock"
            o["stock_qty"] = new_stock
            r["status"] = "consumed"
            n += 1
        return n

    def _release(self, p):
        n = 0
        for r in self._held(p["p_checkout_session_id"]):
            o = self._offer(r["offer_id"])
            o["reserved_qty"] = max(0, o["reserved_qty"] - r["quantity"])
            r["status"] = "released"
            n += 1
        return n

    def _restore(self, p):
        o = self._offer(p["p_offer_id"])
        if o and p["p_quantity"] > 0:
            o["stock_qty"] += p["p_quantity"]
            if o["status"] == "out_of_stock":
                o["status"] = "active"
        return None
