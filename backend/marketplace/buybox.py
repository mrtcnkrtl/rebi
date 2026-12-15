"""
Akıllı BuyBox, Coğrafi Hızlı Kurye Uygunluğu ve Rebi AI Rutin / INCI Uyum Kalkanı.

Bu modül Rebi'nin rakiplerden ayrıştığı çekirdek zekâyı içerir:
  1. Konum bazlı hızlı kurye mesafe & tahmini teslimat süresi (ETA) hesabı (Haversine + şube hazırlık süresi)
  2. Şeffaf 6563 ETK uyumlu ağırlıklı BuyBox sıralaması (fiyat, hız/mesafe, satıcı puanı, yetki/1P, SKT tazeliği)
  3. Kullanıcının aktif rutini & profiliyle INCI / aktif madde çakışma kalkanı
     (`skincare_absolute_rules` kırmızı çizgileriyle uyumlu)
  4. Rutin adımları ve Rafım'da biten ürünlerden (`shelf.py`) tek tıkla sepet önerisi
"""

from __future__ import annotations

import math
import re
from dataclasses import dataclass
from datetime import date
from typing import Any, Optional

from marketplace.compliance import validate_offer_expiry
from marketplace.models import FulfillmentType, KycStatus, MerchantType

EARTH_RADIUS_M = 6_371_000.0

# Aktif madde grup algılama kalıpları (skincare_absolute_rules.BIRLIKTE_KULLANILMAZ ile uyumlu)
_ACTIVE_GROUPS: dict[str, tuple[str, ...]] = {
    "retinoid": ("retinol", "retinal", "retinaldehyde", "retinoid", "granactive retinoid", "hydroxypinacolone"),
    "aha": ("glycolic", "glikolik", "lactic", "laktik", "mandelic", "mandelik", "aha"),
    "bha": ("salicylic", "salisilik", "bha"),
    "benzoyl": ("benzoyl", "benzoil"),
    "vitamin_c": ("ascorbic", "askorbik", "vitamin c", "c vitamini", "ethyl ascorbic"),
    "niacinamide": ("niacinamide", "niasinamid"),
    "azelaic": ("azelaic", "azelaik"),
    "spf": ("spf", "sunscreen", "güneş", "zinc oxide", "titanium dioxide"),
}

# Birlikte aynı zaman diliminde kullanılmaması gereken çiftler
_CONFLICT_PAIRS: tuple[tuple[str, str, str], ...] = (
    (
        "retinoid",
        "aha",
        "Mevcut rutininde retinoid/AHA ikilisi çakışıyor: aynı gece üst üste uygulamak bariyer tahrişi riskini artırır, farklı gecelere ayır.",
    ),
    (
        "retinoid",
        "bha",
        "Mevcut rutininde retinoid ile salisilik asit (BHA) çakışıyor: aynı akşam birlikte kullanma, dönüşümlü gecelerde uygula.",
    ),
    (
        "retinoid",
        "benzoyl",
        "Benzoil peroksit retinoid stabilitesini düşürebilir ve kuruluk riskini artırır: aynı seansta kullanma.",
    ),
    (
        "aha",
        "vitamin_c",
        "Yüzey asidi (AHA) ile düşük pH C vitamini aynı zaman diliminde tahriş yapabilir: C vitaminini sabah, asidi akşam kullan.",
    ),
    (
        "bha",
        "vitamin_c",
        "Salisilik asit (BHA) ile C vitamini aynı uygulamada hassasiyet yaratabilir: C vitaminini sabah, BHA'yı akşam tercih et.",
    ),
)


def haversine_meters(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    """İki koordinat arasındaki yüzey mesafesini metre cinsinden hesaplar."""
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlmb = math.radians(lng2 - lng1)
    a = math.sin(dphi / 2.0) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(dlmb / 2.0) ** 2
    return 2.0 * EARTH_RADIUS_M * math.atan2(math.sqrt(a), math.sqrt(max(0.0, 1.0 - a)))


def estimate_courier_eta_minutes(distance_m: float, prep_time_minutes: int) -> int:
    """Şube hazırlama süresi + şehir içi motorlu kurye ortalama hızı (~20 km/sa ≈ 333 m/dk) ile ETA."""
    travel_minutes = max(10, int(math.ceil(distance_m / 333.0)))
    return max(20, int(prep_time_minutes) + travel_minutes)


def evaluate_courier_eligibility(
    *,
    offer: dict,
    branch: dict,
    buyer_lat: Optional[float],
    buyer_lng: Optional[float],
) -> tuple[bool, Optional[int], Optional[int], Optional[str]]:
    """
    Şube + teklif için hızlı kurye uygunluğunu döndürür:
    `(eligible, distance_m, eta_minutes, reason_if_ineligible)`.
    """
    modes = offer.get("fulfillment_modes") or []
    if FulfillmentType.COURIER.value not in modes:
        return False, None, None, "Bu teklif yalnızca kargo ile gönderilir."
    if not branch.get("is_active") or not branch.get("courier_enabled"):
        return False, None, None, "Şube hızlı kurye teslimatına açık değil."
    if not branch.get("is_accepting_orders", True):
        return False, None, None, "Şube şu an hızlı kurye siparişi kabul etmiyor."
    if buyer_lat is None or buyer_lng is None:
        return False, None, None, "Hızlı kurye kontrolü için teslimat konumu (lat/lng) gerekli."

    b_lat = branch.get("lat")
    b_lng = branch.get("lng")
    if b_lat is None or b_lng is None:
        return False, None, None, "Şube konumu tanımlı değil."

    dist = int(round(haversine_meters(float(buyer_lat), float(buyer_lng), float(b_lat), float(b_lng))))
    radius = int(branch.get("delivery_radius_m") or 7000)
    if dist > radius:
        return False, dist, None, f"Şube hızlı kurye menzili ({radius / 1000:.1f} km) dışında."

    eta = estimate_courier_eta_minutes(dist, int(branch.get("prep_time_minutes") or 15))
    return True, dist, eta, None


def _available_stock(offer: dict) -> int:
    return max(0, int(offer.get("stock_qty") or 0) - int(offer.get("reserved_qty") or 0))


def score_offer_buybox(
    *,
    offer: dict,
    merchant: dict,
    branch: dict,
    min_price_minor: int,
    buyer_lat: Optional[float] = None,
    buyer_lng: Optional[float] = None,
    today: Optional[date] = None,
) -> dict:
    """
    Teklif için 0–100 arası şeffaf BuyBox skoru ve teslimat metrikleri hesaplar:
      - Fiyat rekabeti:      %30
      - Hız / Mesafe:        %25
      - Satıcı Puan & SLA:   %20
      - Yetkili Satıcı / 1P: %15
      - SKT Tazeliği:        %10
    """
    price = max(1, int(offer.get("price_minor") or 1))
    price_ratio = min(1.0, max(0.0, float(min_price_minor) / float(price)))
    price_score = price_ratio * 100.0

    courier_ok, distance_m, eta_min, _ = evaluate_courier_eligibility(
        offer=offer,
        branch=branch,
        buyer_lat=buyer_lat,
        buyer_lng=buyer_lng,
    )
    cargo_ok = FulfillmentType.CARGO.value in (offer.get("fulfillment_modes") or []) and bool(branch.get("cargo_enabled", True))

    if courier_ok and eta_min is not None:
        # 25 dk -> 100 puan, 90 dk -> ~60 puan
        speed_score = max(55.0, min(100.0, 115.0 - (eta_min * 0.6)))
    elif cargo_ok:
        sla_h = int(branch.get("max_ship_sla_hours") or 48)
        speed_score = 52.0 if sla_h <= 24 else 40.0
    else:
        speed_score = 0.0

    rating = float(merchant.get("rating_avg") or 5.0)
    sla = float(merchant.get("sla_score") or 100.0)
    cancel_rate = float(merchant.get("cancel_rate") or 0.0)
    seller_score = max(0.0, min(100.0, ((rating / 5.0) * 60.0) + (sla * 0.40) - (cancel_rate * 100.0)))

    mtype = str(merchant.get("merchant_type") or "")
    if merchant.get("is_first_party") or mtype == MerchantType.FIRST_PARTY.value:
        auth_score = 100.0
    elif mtype == MerchantType.BRAND_OWNER.value:
        auth_score = 95.0
    elif mtype == MerchantType.AUTHORIZED_DISTRIBUTOR.value:
        auth_score = 88.0
    else:
        auth_score = 75.0

    ref_today = today or date.today()
    exp_raw = offer.get("expiry_date")
    exp_date = date.fromisoformat(exp_raw[:10]) if isinstance(exp_raw, str) and len(exp_raw) >= 10 else exp_raw
    if isinstance(exp_date, date):
        days_left = (exp_date - ref_today).days
        # 180 gün -> 50 puan, 540+ gün -> 100 puan
        freshness_score = max(0.0, min(100.0, 50.0 + ((days_left - 180) / 360.0) * 50.0))
    else:
        freshness_score = 80.0

    total = round(
        (0.30 * price_score)
        + (0.25 * speed_score)
        + (0.20 * seller_score)
        + (0.15 * auth_score)
        + (0.10 * freshness_score),
        2,
    )

    return {
        "offer_id": offer["id"],
        "catalog_product_id": offer["catalog_product_id"],
        "merchant_id": merchant["id"],
        "merchant_name": merchant.get("display_name"),
        "merchant_type": mtype,
        "is_first_party": bool(merchant.get("is_first_party")),
        "merchant_rating": round(rating, 2),
        "branch_id": branch["id"],
        "branch_name": branch.get("name"),
        "branch_city": branch.get("city"),
        "branch_district": branch.get("district"),
        "price_minor": price,
        "compare_at_minor": offer.get("compare_at_minor"),
        "currency": offer.get("currency") or "TRY",
        "vat_rate": float(offer.get("vat_rate") or 20.0),
        "available_stock": _available_stock(offer),
        "expiry_date": exp_date.isoformat() if isinstance(exp_date, date) else None,
        "courier_eligible": courier_ok,
        "cargo_eligible": cargo_ok,
        "distance_m": distance_m,
        "eta_minutes": eta_min,
        "ship_sla_hours": int(branch.get("max_ship_sla_hours") or 48),
        "buybox_score": total,
    }


def rank_product_offers(
    *,
    offers: list[dict],
    merchants_by_id: dict[str, dict],
    branches_by_id: dict[str, dict],
    buyer_lat: Optional[float] = None,
    buyer_lng: Optional[float] = None,
    today: Optional[date] = None,
) -> dict:
    """
    Bir canonical ürünün tüm geçerli satıcı tekliflerini sıralar:
      - `buybox_winner`: Genel en yüksek skorlu teklif
      - `fastest_courier`: Konuma hızlı kurye ile ulaşan en hızlı teklif (varsa)
      - `cheapest_cargo`: En uygun fiyatlı ulusal kargo teklifi (varsa)
      - `offers`: Tüm aktif teklifler (skor azalan)
    """
    ref_today = today or date.today()
    eligible: list[tuple[dict, dict, dict]] = []

    for o in offers or []:
        if o.get("status") != "active":
            continue
        if _available_stock(o) <= 0:
            continue
        exp_raw = o.get("expiry_date")
        exp_date = date.fromisoformat(exp_raw[:10]) if isinstance(exp_raw, str) and len(exp_raw) >= 10 else exp_raw
        if isinstance(exp_date, date) and not validate_offer_expiry(exp_date, today=ref_today).ok:
            continue
        m = merchants_by_id.get(o.get("merchant_id") or "")
        b = branches_by_id.get(o.get("branch_id") or "")
        if not m or not b:
            continue
        if m.get("kyc_status") != KycStatus.APPROVED.value:
            continue
        if not b.get("is_active", True):
            continue
        eligible.append((o, m, b))

    if not eligible:
        return {
            "buybox_winner": None,
            "fastest_courier": None,
            "cheapest_cargo": None,
            "offers": [],
        }

    min_price = min(int(o["price_minor"]) for o, _, _ in eligible)
    scored = [
        score_offer_buybox(
            offer=o,
            merchant=m,
            branch=b,
            min_price_minor=min_price,
            buyer_lat=buyer_lat,
            buyer_lng=buyer_lng,
            today=ref_today,
        )
        for o, m, b in eligible
    ]
    scored.sort(key=lambda x: (-x["buybox_score"], x["price_minor"], x["offer_id"]))

    courier_list = [s for s in scored if s["courier_eligible"]]
    courier_list.sort(key=lambda x: (x["eta_minutes"] or 999, x["price_minor"]))

    cargo_list = [s for s in scored if s["cargo_eligible"]]
    cargo_list.sort(key=lambda x: (x["price_minor"], -x["buybox_score"]))

    return {
        "buybox_winner": scored[0],
        "fastest_courier": courier_list[0] if courier_list else None,
        "cheapest_cargo": cargo_list[0] if cargo_list else None,
        "offers": scored,
    }


# ── AI Rutin & INCI Çakışma Kalkanı ──────────────────────────────────────────


def _detect_active_groups(text: str) -> set[str]:
    low = (text or "").casefold()
    found: set[str] = set()
    for group, keywords in _ACTIVE_GROUPS.items():
        if any(kw in low for kw in keywords):
            found.add(group)
    return found


@dataclass(frozen=True)
class SkinCompatibilityReport:
    level: str  # "compatible" | "caution" | "avoid"
    warnings: list[str]
    detected_groups: list[str]


def evaluate_skin_compatibility(
    *,
    product: dict,
    active_ingredients_in_routine: list[str] | None = None,
    pregnancy_or_breastfeeding: bool = False,
) -> SkinCompatibilityReport:
    """
    Ürünün INCI + adını kullanıcının mevcut aktif rutini ve gebelik/emzirme durumuyla
    karşılaştırarak anlık güvenlik kalkanı döndürür.
    """
    product_text = " ".join(
        str(product.get(k) or "")
        for k in ("name_tr", "name_en", "inci", "size_label", "slug")
    )
    dose_key = str((product.get("external_ref") or {}).get("dose_key") or "")
    product_groups = _detect_active_groups(f"{product_text} {dose_key}")

    warnings: list[str] = []
    level = "compatible"

    if pregnancy_or_breastfeeding:
        if "retinoid" in product_groups:
            level = "avoid"
            warnings.append(
                "Profilinde gebelik/emzirme işaretli: retinoid (retinol/retinal) içeren ürünler bu dönemde önerilmez."
            )
        if "bha" in product_groups and level != "avoid":
            level = "caution"
            warnings.append(
                "Gebelik/emzirme döneminde salisilik asit (BHA) kullanımını düşük sıklıkta tut veya hekimine danış."
            )

    routine_groups: set[str] = set()
    for item in active_ingredients_in_routine or []:
        routine_groups |= _detect_active_groups(str(item))

    for g_a, g_b, msg in _CONFLICT_PAIRS:
        if (g_a in product_groups and g_b in routine_groups) or (g_b in product_groups and g_a in routine_groups):
            if level == "compatible":
                level = "caution"
            if msg not in warnings:
                warnings.append(msg)

    return SkinCompatibilityReport(
        level=level,
        warnings=warnings,
        detected_groups=sorted(product_groups),
    )


def _norm_text(s: object) -> str:
    return re.sub(r"\s+", " ", str(s or "").casefold()).strip()


def build_routine_basket_suggestions(
    *,
    routine_steps: list[dict],
    products_out: list[dict],
    catalog_products: list[dict],
    offers_by_product: dict[str, list[dict]],
    merchants_by_id: dict[str, dict],
    branches_by_id: dict[str, dict],
    preference: str = "fastest",
    buyer_lat: Optional[float] = None,
    buyer_lng: Optional[float] = None,
    pregnancy_or_breastfeeding: bool = False,
    active_ingredients_in_routine: list[str] | None = None,
) -> dict:
    """
    Kullanıcının AI rutin adımlarını ve Rafım'da biten ürünlerini canonical pazaryeri
    kataloğuyla eşleştirip tek tıkla sepete eklenebilecek en iyi teklifleri seçer.
    """
    targets: list[dict[str, Any]] = []
    for p in products_out or []:
        name = str(p.get("product") or "").strip()
        if name:
            targets.append({"source": "shelf_restock", "query": name, "step_order": p.get("step_order")})
    for s in routine_steps or []:
        if str(s.get("category") or "") in ("Zihin", "Yaşam", "Beslenme"):
            continue
        text = f"{s.get('action') or ''} {s.get('detail') or ''}".strip()
        if text:
            targets.append({"source": "routine_step", "query": text, "step_order": s.get("step_order")})

    suggestions: list[dict] = []
    seen_product_ids: set[str] = set()

    for target in targets:
        q = _norm_text(target["query"])
        step_order = target.get("step_order")
        best_prod: Optional[dict] = None
        best_score = 0

        for prod in catalog_products:
            if prod.get("moderation_status") != "approved":
                continue
            label = _norm_text(prod.get("size_label"))
            name_tr = _norm_text(prod.get("name_tr"))
            base = name_tr.split("·", 1)[0].strip() if "·" in name_tr else name_tr
            dose_key = _norm_text((prod.get("external_ref") or {}).get("dose_key"))
            score = 0
            if label and label in q:
                score += 3
            if base and (base in q or any(len(tok) > 3 and tok in q for tok in base.replace("/", " ").split())):
                score += 2
            if dose_key and dose_key.replace("_", " ") in q:
                score += 2
            if isinstance(step_order, int) and prod.get("step_order") == step_order:
                score += 1
            if score >= 3 and score > best_score:
                best_score = score
                best_prod = prod

        if not best_prod or best_prod["id"] in seen_product_ids:
            continue

        compat = evaluate_skin_compatibility(
            product=best_prod,
            active_ingredients_in_routine=active_ingredients_in_routine,
            pregnancy_or_breastfeeding=pregnancy_or_breastfeeding,
        )
        if compat.level == "avoid":
            continue

        ranked = rank_product_offers(
            offers=offers_by_product.get(best_prod["id"], []),
            merchants_by_id=merchants_by_id,
            branches_by_id=branches_by_id,
            buyer_lat=buyer_lat,
            buyer_lng=buyer_lng,
        )

        chosen: Optional[dict] = None
        chosen_fulfillment = FulfillmentType.CARGO.value
        if preference == "fastest" and ranked["fastest_courier"]:
            chosen = ranked["fastest_courier"]
            chosen_fulfillment = FulfillmentType.COURIER.value
        elif preference == "cheapest" and ranked["cheapest_cargo"]:
            chosen = ranked["cheapest_cargo"]
            chosen_fulfillment = FulfillmentType.CARGO.value
        elif ranked["buybox_winner"]:
            chosen = ranked["buybox_winner"]
            chosen_fulfillment = (
                FulfillmentType.COURIER.value
                if (chosen["courier_eligible"] and preference != "cheapest")
                else FulfillmentType.CARGO.value
            )

        if not chosen:
            continue

        seen_product_ids.add(best_prod["id"])
        suggestions.append(
            {
                "source": target["source"],
                "matched_query": target["query"],
                "catalog_product_id": best_prod["id"],
                "slug": best_prod["slug"],
                "name_tr": best_prod["name_tr"],
                "size_label": best_prod.get("size_label"),
                "recommended_offer": chosen,
                "recommended_fulfillment_type": chosen_fulfillment,
                "compatibility": {
                    "level": compat.level,
                    "warnings": compat.warnings,
                },
            }
        )

    return {
        "preference": preference,
        "suggestions": suggestions,
        "ready_cart_items": [
            {
                "offer_id": s["recommended_offer"]["offer_id"],
                "quantity": 1,
                "fulfillment_type": s["recommended_fulfillment_type"],
            }
            for s in suggestions
        ],
    }
