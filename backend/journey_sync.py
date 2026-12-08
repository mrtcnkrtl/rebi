"""Cilt yolculuğu (mobil hikâye modülü) senkronu ve analitiği.

İlerleme sunucuda **tek bir sürümlü JSON** olarak durur (`journey_progress`). Birleştirme telefonda yapılır, çünkü bölüm
içeriğini (puan, yaprak kuralları) yalnızca uygulama bilir: telefon sunucudaki sürümü çeker, kendi ilerlemesiyle birleştirir
ve `base_version` ile geri yazar. Arada başka bir cihaz yazdıysa 409 döner (iyimser eşzamanlılık); telefon güncel hâli alır,
yeniden birleştirir ve tekrar dener. Böylece iki cihazın ilerlemesi birbirini ezmez.

Olaylar (`journey_events`) ürün analitiği içindir: bölüm başladı/bitti/yarıda kaldı, görev, mühür, koç kartı, bildirim.
İçerik metni ya da kullanıcının cevapları gönderilmez; yalnızca kimlikler ve sayılar. Ad listesi ve özellikler sabittir.
Kişisel veridir: hesap silinince silinir, kullanıcı kendi satırlarını okuyabilir.

Bkz. `docs/MOBIL-HIKAYE-MODULU.md` Faz 6, `docs/MOBIL-API.md` → "Cilt yolculuğu".
"""

from __future__ import annotations

import json
import logging
import os
import re
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Optional

log = logging.getLogger("rebi.journey")

# Sıkıştırılmamış ilerleme JSON'unun üst sınırı (gerçekte birkaç KB; 60 gün + görevler + cevaplar).
MAX_PROGRESS_BYTES = 64 * 1024

# Tek istekte en çok olay (telefon kuyruğunu parça parça gönderir).
MAX_EVENTS_PER_REQUEST = 50

JOURNEY_EVENT_NAMES = frozenset(
    {
        "chapter_started",
        "chapter_completed",
        "chapter_quit",
        "quest_accepted",
        "quest_completed",
        "seal_earned",
        "coach_shown",
        "coach_tapped",
        "nudge_opened",
        "nudges_toggled",
        "focus_chosen",
    }
)

# İzin verilen özellikler ve türleri. Bilinmeyen anahtar sessizce düşer; metinler kısaltılır.
_PROP_TYPES: dict[str, type] = {
    "chapter": str,
    "quest": str,
    "seal": str,
    "kind": str,
    "trigger": str,
    "correct": int,
    "total": int,
    "step": int,
    "leaves": int,
    "streak": int,
    "auto": bool,
    "on": bool,
    "replay": bool,
}
_MAX_PROP_TEXT = 64
_ID_RE = re.compile(r"^[A-Za-z0-9_.:\-]{1,64}$")

# Supabase yokken (ya da demo kullanıcıda): kullanıcı → (ilerleme, sürüm) ve olaylar.
_MEM_PROGRESS: dict[str, tuple[dict, int]] = {}
_MEM_EVENTS: dict[str, list[dict]] = {}


class ProgressConflict(Exception):
    """Sunucudaki sürüm, istemcinin bildiği sürümden yeni."""

    def __init__(self, progress: Optional[dict], version: int):
        super().__init__("journey progress conflict")
        self.progress = progress
        self.version = version


def validate_progress(raw: Any) -> dict:
    """İlerleme bir JSON nesnesi olmalı ve boyut sınırını aşmamalı. Hatalıysa ValueError."""
    if not isinstance(raw, dict):
        raise ValueError("İlerleme bir nesne olmalı.")
    size = len(json.dumps(raw, ensure_ascii=False, separators=(",", ":")).encode("utf-8"))
    if size > MAX_PROGRESS_BYTES:
        raise ValueError(f"İlerleme çok büyük ({size} bayt; en çok {MAX_PROGRESS_BYTES}).")
    return raw


def _clean_props(raw: Any) -> dict:
    if not isinstance(raw, dict):
        return {}
    out: dict[str, Any] = {}
    for key, kind in _PROP_TYPES.items():
        value = raw.get(key)
        if value is None:
            continue
        if kind is bool:
            if isinstance(value, bool):
                out[key] = value
        elif kind is int:
            if isinstance(value, int) and not isinstance(value, bool) and -1_000_000 <= value <= 1_000_000:
                out[key] = value
        elif isinstance(value, str) and value:
            out[key] = value[:_MAX_PROP_TEXT]
    return out


def _parse_time(raw: Any) -> Optional[str]:
    if not isinstance(raw, str):
        return None
    try:
        at = datetime.fromisoformat(raw.replace("Z", "+00:00"))
    except ValueError:
        return None
    if at.tzinfo is None:
        at = at.replace(tzinfo=timezone.utc)
    return at.astimezone(timezone.utc).isoformat()


def sanitize_events(raw: Any, *, user_id: str, now: Optional[datetime] = None) -> list[dict]:
    """İstemci olaylarını tabloya yazılacak satırlara çevirir. Bilinmeyen ad, bozuk kimlik ya da zaman düşer."""
    if not isinstance(raw, list):
        return []
    received = (now or datetime.now(timezone.utc)).isoformat()
    rows: list[dict] = []
    seen: set[str] = set()
    for item in raw[:MAX_EVENTS_PER_REQUEST]:
        if not isinstance(item, dict):
            continue
        name = item.get("name")
        client_id = item.get("id")
        if name not in JOURNEY_EVENT_NAMES or not isinstance(client_id, str) or not _ID_RE.match(client_id):
            continue
        if client_id in seen:
            continue
        seen.add(client_id)
        rows.append(
            {
                "user_id": user_id,
                "client_event_id": client_id,
                "name": name,
                "props": _clean_props(item.get("props")),
                "occurred_at": _parse_time(item.get("at")) or received,
            }
        )
    return rows


def load_progress(supabase, user_id: str, *, use_db: bool) -> tuple[Optional[dict], int]:
    """Kayıtlı ilerleme ve sürümü; kayıt yoksa (None, 0)."""
    if not use_db:
        progress, version = _MEM_PROGRESS.get(user_id, (None, 0))
        return progress, version
    rows = (
        supabase.table("journey_progress")
        .select("progress, version")
        .eq("user_id", user_id)
        .limit(1)
        .execute()
    ).data or []
    if not rows:
        return None, 0
    row = rows[0]
    progress = row.get("progress")
    return (progress if isinstance(progress, dict) else None), int(row.get("version") or 0)


def save_progress(supabase, user_id: str, progress: dict, base_version: int, *, use_db: bool) -> int:
    """`base_version` sunucudakiyle aynıysa yazar ve yeni sürümü döndürür; değilse ProgressConflict."""
    if not use_db:
        current, version = _MEM_PROGRESS.get(user_id, (None, 0))
        if version != base_version:
            raise ProgressConflict(current, version)
        _MEM_PROGRESS[user_id] = (progress, version + 1)
        return version + 1

    current, version = load_progress(supabase, user_id, use_db=True)
    if version != base_version:
        raise ProgressConflict(current, version)
    now = datetime.now(timezone.utc).isoformat()
    next_version = version + 1
    if version == 0:
        # İlk kayıt: aynı anda iki cihaz ilk kez yazarsa birincil anahtar ikinciyi durdurur (insert hata verir → çakışma).
        try:
            supabase.table("journey_progress").insert(
                {"user_id": user_id, "progress": progress, "version": next_version, "updated_at": now}
            ).execute()
        except Exception:
            current, version = load_progress(supabase, user_id, use_db=True)
            if version == 0:
                raise
            raise ProgressConflict(current, version)
        return next_version
    # Koşullu güncelleme: sürüm arada değiştiyse hiçbir satır eşleşmez.
    written = (
        supabase.table("journey_progress")
        .update({"progress": progress, "version": next_version, "updated_at": now})
        .eq("user_id", user_id)
        .eq("version", version)
        .execute()
    ).data or []
    if not written:
        current, version = load_progress(supabase, user_id, use_db=True)
        raise ProgressConflict(current, version)
    return next_version


def record_events(supabase, user_id: str, rows: list[dict], *, use_db: bool) -> int:
    """Olayları yazar; aynı `client_event_id` ikinci kez yazılmaz (telefon yeniden gönderse de). Yazılan sayı."""
    if not rows:
        return 0
    if not use_db:
        bucket = _MEM_EVENTS.setdefault(user_id, [])
        known = {e["client_event_id"] for e in bucket}
        fresh = [r for r in rows if r["client_event_id"] not in known]
        bucket.extend(fresh)
        return len(fresh)
    supabase.table("journey_events").upsert(
        rows, on_conflict="user_id,client_event_id", ignore_duplicates=True
    ).execute()
    return len(rows)


# --- Uzak içerik -------------------------------------------------------------------------------------------------------
# Bölümler uygulamanın içinde gelir (`mobile/assets/stories/<dil>/journey.json`). Mağaza güncellemesi beklemeden düzeltme ya da
# yeni bölüm yayınlamak için aynı biçimdeki dosya `JOURNEY_CONTENT_DIR/<dil>.json` olarak konur; telefon yalnızca `revision`
# kendi elindekinden büyükse alır, doğrular ve önbelleğe yazar. Dosya yoksa uç 404 döner ve uygulama paketlenmiş içerikle sürer.

JOURNEY_CONTENT_LANGS = frozenset({"tr", "en"})
JOURNEY_CONTENT_SCHEMA = 1
MAX_CONTENT_BYTES = 512 * 1024

_CONTENT_CACHE: dict[str, tuple[float, Optional[dict[str, Any]]]] = {}


def journey_content_dir() -> Path:
    return Path(os.getenv("JOURNEY_CONTENT_DIR") or Path(__file__).resolve().parent / "journey_content")


def validate_content(data: Any) -> dict[str, Any]:
    """Telefonun okuyabileceği en az biçim: şema, sürüm ve bölümlü üniteler. Ayrıntılı kurallar uygulamadaki ayrıştırıcıda."""
    if not isinstance(data, dict):
        raise ValueError("İçerik bir nesne olmalı.")
    if data.get("schema") != JOURNEY_CONTENT_SCHEMA:
        raise ValueError("Bilinmeyen içerik şeması.")
    revision = data.get("revision")
    if not isinstance(revision, int) or isinstance(revision, bool) or revision < 1:
        raise ValueError("revision pozitif bir tam sayı olmalı.")
    units = data.get("units")
    if not isinstance(units, list) or not units:
        raise ValueError("units boş olamaz.")
    for u in units:
        if not isinstance(u, dict) or not isinstance(u.get("id"), str) or not isinstance(u.get("chapters"), list) or not u["chapters"]:
            raise ValueError("Her ünitenin kimliği ve en az bir bölümü olmalı.")
    return data


def load_content(lang: str) -> Optional[dict[str, Any]]:
    """`<dil>.json` dosyasını okur (değişiklik zamanına göre bellekte tutulur). Yoksa ya da geçersizse None."""
    if lang not in JOURNEY_CONTENT_LANGS:
        return None
    path = journey_content_dir() / f"{lang}.json"
    try:
        stat = path.stat()
    except OSError:
        return None
    cached = _CONTENT_CACHE.get(lang)
    if cached and cached[0] == stat.st_mtime:
        return cached[1]
    content: Optional[dict[str, Any]] = None
    try:
        if stat.st_size > MAX_CONTENT_BYTES:
            raise ValueError("İçerik dosyası çok büyük.")
        content = validate_content(json.loads(path.read_text(encoding="utf-8")))
    except (OSError, ValueError) as e:
        log.error("Yolculuk içeriği okunamadı (%s): %s", lang, e)
    _CONTENT_CACHE[lang] = (stat.st_mtime, content)
    return content
