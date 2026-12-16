"""Hesap silmede pazaryeri kişisel verileri.

Sipariş ve muhasebe kayıtları yasal saklama yükümlülüğü (VUK, 6502 mesafeli satış) nedeniyle silinmez; içlerindeki
kişisel veri **anonimleştirilir**: alıcı adı, telefon, açık adres ve vergi bilgisi kaldırılır, yalnız il/ilçe kalır
(vergi/teslimat istatistiği için). Kayıtlı adresler, stok rezervasyonları ve ürün yorumları silinir; iade
başvurularının serbest metni ve fotoğrafları temizlenir.
"""

from __future__ import annotations

from typing import Any, Callable

ANONYMIZED = "anonim"


def anonymize_snapshot(snapshot: Any) -> dict[str, Any]:
    snap = snapshot if isinstance(snapshot, dict) else {}
    out: dict[str, Any] = {"anonymized": True}
    for key in ("city", "district"):
        if snap.get(key):
            out[key] = snap[key]
    return out


def anonymize_marketplace_user(supabase: Any, user_id: str, is_missing_table: Callable[[Exception], bool]) -> None:
    """Pazaryeri tabloları yoksa (migration uygulanmamış) sessizce geçer; diğer hatalar yükselir."""

    def run(fn) -> None:
        try:
            fn()
        except Exception as exc:  # noqa: BLE001
            if is_missing_table(exc):
                return
            raise

    def orders() -> None:
        rows = (
            supabase.table("orders")
            .select("id,shipping_address_snapshot,billing_address_snapshot")
            .eq("user_id", user_id)
            .execute()
            .data
            or []
        )
        for row in rows:
            supabase.table("orders").update(
                {
                    "shipping_address_snapshot": anonymize_snapshot(row.get("shipping_address_snapshot")),
                    "billing_address_snapshot": anonymize_snapshot(row.get("billing_address_snapshot")),
                }
            ).eq("id", row["id"]).execute()

    run(orders)
    run(lambda: supabase.table("buyer_addresses").delete().eq("user_id", user_id).execute())
    run(lambda: supabase.table("stock_reservations").delete().eq("user_id", user_id).execute())
    run(lambda: supabase.table("product_reviews").delete().eq("user_id", user_id).execute())
    run(
        lambda: supabase.table("return_disputes")
        .update({"description": None, "evidence_photos": []})
        .eq("buyer_id", user_id)
        .execute()
    )
    if hasattr(supabase, "storage"):
        from marketplace.return_photos import remove_user_photos

        remove_user_photos(supabase, user_id, is_missing_table)
