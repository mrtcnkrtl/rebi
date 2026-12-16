"""
Alt Sipariş (Sub-Order) Durum Makinesi ve SLA Yönetimi.

Her alt sipariş kendi teslimat moduna (`courier` vs `cargo`) göre bağımsız yaşam döngüsüne sahiptir:
  - Hızlı Kurye: 5 dk satıcı kabul SLA'sı, 24 saat teslim sonrası itiraz/escrow penceresi
  - Ulusal Kargo: 12 saat kabul, 24/48 saat kargoya verme SLA'sı, 72 saat teslim sonrası escrow penceresi
"""

from __future__ import annotations

from datetime import datetime, timedelta, timezone
from typing import Optional

from marketplace.models import FulfillmentType, SubOrderStatus

COURIER_ACCEPT_SLA_MINUTES = 5
CARGO_ACCEPT_SLA_HOURS = 12
COURIER_ESCROW_WINDOW_HOURS = 24
CARGO_ESCROW_WINDOW_HOURS = 72

ALLOWED_TRANSITIONS: dict[SubOrderStatus, frozenset[SubOrderStatus]] = {
    SubOrderStatus.PENDING_PAYMENT: frozenset({SubOrderStatus.PAID, SubOrderStatus.PAYMENT_FAILED}),
    SubOrderStatus.PAID: frozenset({SubOrderStatus.ACCEPTED, SubOrderStatus.AUTO_CANCELLED}),
    SubOrderStatus.PAYMENT_FAILED: frozenset(),
    SubOrderStatus.ACCEPTED: frozenset({SubOrderStatus.PREPARING, SubOrderStatus.AUTO_CANCELLED}),
    SubOrderStatus.AUTO_CANCELLED: frozenset(),
    SubOrderStatus.PREPARING: frozenset({SubOrderStatus.READY_FOR_PICKUP, SubOrderStatus.AUTO_CANCELLED}),
    SubOrderStatus.READY_FOR_PICKUP: frozenset({SubOrderStatus.IN_TRANSIT, SubOrderStatus.AUTO_CANCELLED}),
    SubOrderStatus.IN_TRANSIT: frozenset({SubOrderStatus.DELIVERED, SubOrderStatus.DELIVERY_FAILED}),
    SubOrderStatus.DELIVERY_FAILED: frozenset({SubOrderStatus.RETURNED_REFUNDED}),
    SubOrderStatus.DELIVERED: frozenset({SubOrderStatus.COMPLETED, SubOrderStatus.DISPUTE_OPENED}),
    SubOrderStatus.DISPUTE_OPENED: frozenset({SubOrderStatus.RETURNED_REFUNDED, SubOrderStatus.COMPLETED}),
    SubOrderStatus.RETURNED_REFUNDED: frozenset(),
    # Teslim onayı tüketici haklarını bitirmez: cayma (14 gün) ve ayıplı mal (2 yıl) talebi açılabilir.
    SubOrderStatus.COMPLETED: frozenset({SubOrderStatus.DISPUTE_OPENED}),
}


def can_transition(current: SubOrderStatus | str, target: SubOrderStatus | str) -> bool:
    cur = current if isinstance(current, SubOrderStatus) else SubOrderStatus(str(current))
    nxt = target if isinstance(target, SubOrderStatus) else SubOrderStatus(str(target))
    return nxt in ALLOWED_TRANSITIONS.get(cur, frozenset())


def assert_transition(current: SubOrderStatus | str, target: SubOrderStatus | str) -> SubOrderStatus:
    cur = current if isinstance(current, SubOrderStatus) else SubOrderStatus(str(current))
    nxt = target if isinstance(target, SubOrderStatus) else SubOrderStatus(str(target))
    if not can_transition(cur, nxt):
        raise ValueError(f"Geçersiz sipariş durum geçişi: {cur.value} -> {nxt.value}")
    return nxt


def compute_paid_deadlines(
    *,
    fulfillment_type: FulfillmentType | str,
    ship_sla_hours: int = 48,
    now: Optional[datetime] = None,
) -> dict[str, Optional[str]]:
    """Ödeme alındığı anda kabul ve kargo SLA zaman sınırlarını üretir."""
    ref = now or datetime.now(timezone.utc)
    ft = fulfillment_type.value if isinstance(fulfillment_type, FulfillmentType) else str(fulfillment_type)
    if ft == FulfillmentType.COURIER.value:
        return {
            "accept_deadline_at": (ref + timedelta(minutes=COURIER_ACCEPT_SLA_MINUTES)).isoformat(),
            "ship_deadline_at": None,
        }
    return {
        "accept_deadline_at": (ref + timedelta(hours=CARGO_ACCEPT_SLA_HOURS)).isoformat(),
        "ship_deadline_at": (ref + timedelta(hours=max(24, int(ship_sla_hours)))).isoformat(),
    }


def compute_escrow_release_at(
    *,
    fulfillment_type: FulfillmentType | str,
    delivered_at: Optional[datetime] = None,
) -> str:
    """Teslim sonrası satıcı hak edişinin otomatik serbest kalacağı zaman damgasını üretir."""
    ref = delivered_at or datetime.now(timezone.utc)
    ft = fulfillment_type.value if isinstance(fulfillment_type, FulfillmentType) else str(fulfillment_type)
    hours = COURIER_ESCROW_WINDOW_HOURS if ft == FulfillmentType.COURIER.value else CARGO_ESCROW_WINDOW_HOURS
    return (ref + timedelta(hours=hours)).isoformat()
