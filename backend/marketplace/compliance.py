"""
Türkiye Mevzuatı, Kozmetik Güvenliği ve KVKK Uyum Motoru.

Uygulanan temel kurallar:
  1. 6197 sayılı Eczacılar ve Eczaneler Hakkında Kanun md. 24:
     Eczane / eczacı unvanıyla online kozmetik satışı ve mağaza açılışı yasaktır.
  2. 5324 sayılı Kozmetik Kanunu & TİTCK / ÜTS:
     Reçeteli/ilaç sınıfı etkenler (tretinoin, adapalen, izotretinoin, antibiyotik vb.) yasaktır;
     GTIN/EAN-13 barkod doğrulama ve minimum 180 gün raf ömrü (SKT) uygulanır.
  3. 6502 sayılı TKHK & Mesafeli Sözleşmeler Yönetmeliği md. 15/ç:
     Koruyucu bandı açılmış kozmetikte keyfi cayma hakkı yoktur; hasarlı, yanlış, SKT geçmiş,
     eksik veya sahte ürün şüphesinde alıcı koşulsuz korunur.
  4. KVKK: Telefon maskeleme ve tuzlanmış 4 haneli teslimat PIN doğrulaması.
"""

from __future__ import annotations

import hashlib
import hmac
import os
import re
import secrets
from dataclasses import dataclass
from datetime import date, timedelta
from typing import Optional

from marketplace.models import DisputeReason

MIN_SHELF_LIFE_DAYS = 180

_SLUG_RE = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")

# 6197 sayılı Kanun md. 24: Eczane unvanı ve ilaç satış çağrışımı yasağı.
_FORBIDDEN_MERCHANT_PATTERNS = (
    re.compile(r"(?i)\beczan[ea]s?[ıi]?\b"),
    re.compile(r"(?i)\becz\.\s*"),
    re.compile(r"(?i)\bpharmac(y|ie|ist)\b"),
    re.compile(r"(?i)\bapotheke\b"),
    re.compile(r"(?i)\bila[çc]\b"),
)

# 5324 Kozmetik Kanunu kapsamı dışı: Beşeri tıbbi ürün / reçeteli dermatoloji etkenleri.
_FORBIDDEN_DRUG_PATTERNS = (
    re.compile(r"(?i)\btretinoin\b"),
    re.compile(r"(?i)\badapalen[e]?\b"),
    re.compile(r"(?i)\bizotretinoin\b|\bisotretinoin\b"),
    re.compile(r"(?i)\btazaroten[e]?\b"),
    re.compile(r"(?i)\bhidrokinon\b|\bhydroquinone\b"),
    re.compile(r"(?i)\bklindamisin\b|\bclindamycin\b"),
    re.compile(r"(?i)\beritromisin\b|\berythromycin\b"),
    re.compile(r"(?i)\bmupirosin\b|\bmupirocin\b"),
    re.compile(r"(?i)\bkortizon\b|\bhidrokortizon\b|\bhydrocortisone\b|\bmometazon\b|\bbetametazon\b"),
    re.compile(r"(?i)\bre[çc]eteli\b"),
)

_PIN_PEPPER = os.getenv("MARKETPLACE_PIN_PEPPER", "rebi-marketplace-pin-pepper-v1").encode("utf-8")


@dataclass(frozen=True)
class ComplianceResult:
    ok: bool
    code: str
    message: str


def is_valid_slug(value: str) -> bool:
    return isinstance(value, str) and 2 <= len(value) <= 100 and bool(_SLUG_RE.match(value))


def validate_merchant_name(display_name: str, legal_name: str) -> ComplianceResult:
    """6197 sayılı Kanun md. 24 gereği eczane/ilaç unvanlı satıcıları engeller."""
    combined = f"{display_name or ''} {legal_name or ''}".strip()
    if len(combined) < 4:
        return ComplianceResult(False, "invalid_name", "Satıcı adı ve ticari unvan zorunludur.")
    for pattern in _FORBIDDEN_MERCHANT_PATTERNS:
        if pattern.search(combined):
            return ComplianceResult(
                False,
                "pharmacy_prohibited_6197",
                "6197 sayılı Kanun md. 24 uyarınca eczane unvanı veya ilaç ibaresi ile çevrimiçi satış yapılamaz. "
                "Yalnızca kozmetik ticaret şirketleri başvurabilir.",
            )
    return ComplianceResult(True, "ok", "Satıcı unvanı mevzuata uygundur.")


def validate_tax_no(tax_no: str) -> ComplianceResult:
    """10 haneli VKN veya 11 haneli TCKN biçimini doğrular."""
    digits = re.sub(r"\D", "", str(tax_no or ""))
    if len(digits) not in (10, 11):
        return ComplianceResult(False, "invalid_tax_no", "Vergi numarası 10 haneli VKN veya 11 haneli TCKN olmalıdır.")
    if len(set(digits)) == 1:
        return ComplianceResult(False, "invalid_tax_no", "Geçersiz vergi/kimlik numarası.")
    return ComplianceResult(True, "ok", "Geçerli.")


def validate_turkish_iban(iban: str) -> ComplianceResult:
    """TR IBAN uzunluğu (26 karakter) ve ISO 7064 MOD-97 kontrol basamağını doğrular."""
    cleaned = re.sub(r"\s+", "", str(iban or "")).upper()
    if not re.match(r"^TR\d{24}$", cleaned):
        return ComplianceResult(False, "invalid_iban", "Geçerli bir 26 haneli Türkiye IBAN numarası giriniz (TR...).")
    rearranged = cleaned[4:] + cleaned[:4]
    numeric = "".join(str(ord(ch) - 55) if ch.isalpha() else ch for ch in rearranged)
    if int(numeric) % 97 != 1:
        return ComplianceResult(False, "invalid_iban_checksum", "IBAN kontrol basamağı geçersiz.")
    return ComplianceResult(True, "ok", "Geçerli IBAN.")


def validate_ean13(gtin: Optional[str]) -> ComplianceResult:
    """EAN-13 / GTIN-13 barkod kontrol basamağını doğrular (boşsa geçer, doluysa tam doğrular)."""
    if not gtin:
        return ComplianceResult(True, "ok", "Barkod belirtilmedi.")
    digits = re.sub(r"\D", "", str(gtin))
    if len(digits) != 13:
        return ComplianceResult(False, "invalid_ean13", "Barkod 13 haneli geçerli bir EAN-13/GTIN olmalıdır.")
    total = sum(int(d) * (1 if i % 2 == 0 else 3) for i, d in enumerate(digits[:12]))
    expected = (10 - (total % 10)) % 10
    if int(digits[12]) != expected:
        return ComplianceResult(False, "invalid_ean13_checksum", "EAN-13 barkod kontrol hanesi hatalı.")
    return ComplianceResult(True, "ok", "Geçerli EAN-13.")


def validate_cosmetic_product(
    *,
    name_tr: str,
    inci: str,
    description_tr: Optional[str] = None,
    gtin_ean13: Optional[str] = None,
) -> ComplianceResult:
    """Reçeteli ilaç etkenlerini engeller, INCI ve barkodu doğrular."""
    ean_check = validate_ean13(gtin_ean13)
    if not ean_check.ok:
        return ean_check
    if not inci or len(inci.strip()) < 3:
        return ComplianceResult(False, "missing_inci", "Kozmetik ürünlerde tam INCI içerik listesi zorunludur.")
    haystack = " ".join(x for x in (name_tr, inci, description_tr) if x)
    for pattern in _FORBIDDEN_DRUG_PATTERNS:
        hit = pattern.search(haystack)
        if hit:
            return ComplianceResult(
                False,
                "prescription_substance_prohibited",
                f"Beşeri tıbbi ürün / reçeteli etken ({hit.group(0)}) pazaryerinde satılamaz.",
            )
    return ComplianceResult(True, "ok", "Kozmetik uyumluluk doğrulandı.")


def validate_offer_expiry(expiry_date: Optional[date], today: Optional[date] = None) -> ComplianceResult:
    """Son kullanma tarihine 180 günden az kalan ürünlerin satışını engeller."""
    if expiry_date is None:
        return ComplianceResult(True, "ok", "SKT belirtilmedi.")
    ref = today or date.today()
    min_allowed = ref + timedelta(days=MIN_SHELF_LIFE_DAYS)
    if expiry_date < min_allowed:
        return ComplianceResult(
            False,
            "short_expiry_prohibited",
            f"Raf ömrü en az {MIN_SHELF_LIFE_DAYS} gün ({min_allowed.isoformat()} ve sonrası) olmalıdır.",
        )
    return ComplianceResult(True, "ok", "SKT uygun.")


@dataclass(frozen=True)
class ReturnPolicyDecision:
    eligible: bool
    auto_freeze_merchant_offer: bool
    route_to_admin: bool
    code: str
    explanation: str


def evaluate_return_eligibility(
    *,
    reason: DisputeReason,
    hygiene_seal_intact: bool,
    days_since_delivery: int,
) -> ReturnPolicyDecision:
    """
    6502 sayılı TKHK ve Mesafeli Sözleşmeler Yönetmeliği md. 15/ç uyumu:
      - Hasarlı, yanlış, SKT geçmiş, eksik, sahte şüpheli ürün: her zaman inceleme/iade hakkı vardır.
      - Sahte ürün şüphesinde ilgili satıcı teklifi anında askıya alınır ve Admin hakemliğine düşer.
      - Keyfi cayma hakkı (unopened_withdrawal): teslimden itibaren 14 gün içinde VE hijyen bandı açılmamışsa geçerlidir.
    """
    if reason == DisputeReason.COUNTERFEIT_SUSPECT:
        return ReturnPolicyDecision(
            eligible=True,
            auto_freeze_merchant_offer=True,
            route_to_admin=True,
            code="counterfeit_priority_arbitration",
            explanation="Sahte ürün bildirimi yüksek öncelikle işleme alındı; teklif askıya alınarak Rebi denetimine aktarıldı.",
        )

    if reason in (
        DisputeReason.DAMAGED_IN_TRANSIT,
        DisputeReason.WRONG_ITEM,
        DisputeReason.EXPIRED_PRODUCT,
        DisputeReason.MISSING_ITEM,
    ):
        return ReturnPolicyDecision(
            eligible=True,
            auto_freeze_merchant_offer=(reason == DisputeReason.EXPIRED_PRODUCT),
            route_to_admin=False,
            code="defective_or_fulfillment_error",
            explanation="Ayıplı/eksik/hasarlı teslimat kapsamında koşulsuz inceleme ve iade hakkı aktiftir.",
        )

    # Keyfi cayma hakkı (unopened_withdrawal)
    if days_since_delivery > 14:
        return ReturnPolicyDecision(
            eligible=False,
            auto_freeze_merchant_offer=False,
            route_to_admin=False,
            code="withdrawal_window_expired",
            explanation="14 günlük yasal cayma hakkı süresi dolmuştur.",
        )
    if not hygiene_seal_intact:
        return ReturnPolicyDecision(
            eligible=False,
            auto_freeze_merchant_offer=False,
            route_to_admin=False,
            code="hygiene_seal_broken_15c",
            explanation="Mesafeli Sözleşmeler Yönetmeliği md. 15/ç uyarınca koruyucu bandı açılmış kozmetik ürünlerde cayma hakkı kullanılamaz.",
        )
    return ReturnPolicyDecision(
        eligible=True,
        auto_freeze_merchant_offer=False,
        route_to_admin=False,
        code="withdrawal_eligible",
        explanation="Ambalajı ve koruyucu bandı açılmamış ürün için 14 günlük cayma hakkı uygundur.",
    )


def mask_phone(phone: str) -> str:
    """KVKK gereği telefon numarasını maskeler (+90 5** *** 45 67)."""
    digits = re.sub(r"\D", "", str(phone or ""))
    if len(digits) < 7:
        return "***"
    return f"+{digits[:2]} {digits[2:3]}** *** {digits[-4:-2]} {digits[-2:]}" if digits.startswith("90") and len(digits) >= 12 else f"{digits[:3]}***{digits[-4:]}"


def generate_delivery_pin() -> tuple[str, str]:
    """4 haneli tekil teslimat PIN kodu ve tuzlanmış SHA-256 özetini üretir."""
    pin = f"{secrets.randbelow(9000) + 1000}"
    salt = secrets.token_hex(8)
    digest = hashlib.sha256(_PIN_PEPPER + f"{salt}:{pin}".encode("utf-8")).hexdigest()
    return pin, f"{salt}${digest}"


def verify_delivery_pin(pin: str, stored_hash: str) -> bool:
    """Kuryenin girdiği 4 haneli teslimat PIN kodunu sabit zamanlı doğrular."""
    if not pin or not stored_hash or "$" not in stored_hash:
        return False
    salt, expected = stored_hash.split("$", 1)
    candidate = hashlib.sha256(_PIN_PEPPER + f"{salt}:{pin.strip()}".encode("utf-8")).hexdigest()
    return hmac.compare_digest(candidate, expected)
