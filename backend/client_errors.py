"""Mobil uygulamanın hata ve çökme raporları (Firebase Crashlytics yerine).

Uygulama yakaladığı Flutter/Dart hatalarını `POST /client/errors` ile gönderir; kayıtlar Supabase'teki
`app_error_reports` tablosuna yazılır (yalnızca backend yazar ve okur, RLS politikası yok). Kişisel veri
sızmasın diye kullanıcı kimliği, e-posta ya da IP saklanmaz: yalnızca hata türü, kısaltılmış ileti, yığın,
platform ve uygulama sürümü. İnceleme Supabase panelinden (Table Editor) yapılır; eski kayıtlar
`purge_old_reports` ile silinir.
"""

from __future__ import annotations

import logging
import re
from datetime import datetime, timedelta, timezone
from typing import Any, Optional

from pydantic import BaseModel, Field

log = logging.getLogger("client_errors")

TABLE = "app_error_reports"
MAX_BATCH = 10
MAX_TYPE = 120
MAX_MESSAGE = 300
MAX_STACK = 4000
MAX_LIBRARY = 120
RETENTION_DAYS = 90

PLATFORMS = frozenset({"android", "ios", "web", "other"})
_VERSION_RE = re.compile(r"^[0-9A-Za-z.+\-]{1,40}$")
_EMAIL_RE = re.compile(r"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}")
_JWT_RE = re.compile(r"eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}")

# Supabase yoksa (yerel geliştirme, testler) son kayıtlar bellekte tutulur.
_MEM: list[dict] = []
_MEM_LIMIT = 500


class ClientErrorItem(BaseModel):
    type: str = Field(min_length=1, max_length=500)
    message: str = Field(default="", max_length=2000)
    stack: str = Field(default="", max_length=20000)
    fatal: bool = False
    library: Optional[str] = Field(default=None, max_length=500)


class ClientErrorsRequest(BaseModel):
    platform: str = Field(min_length=1, max_length=20)
    app_version: str = Field(min_length=1, max_length=40)
    os_version: Optional[str] = Field(default=None, max_length=80)
    errors: list[ClientErrorItem] = Field(min_length=1, max_length=MAX_BATCH)


def _scrub(text: str, limit: int) -> str:
    """E-posta ve oturum belirteci gibi kişisel/gizli parçaları maskeler, sonra kısaltır."""
    clean = _JWT_RE.sub("[token]", _EMAIL_RE.sub("[email]", text or ""))
    return clean if len(clean) <= limit else clean[:limit] + "…"


def sanitize(req: ClientErrorsRequest, *, now: Optional[datetime] = None) -> list[dict[str, Any]]:
    platform = req.platform.strip().lower()
    if platform not in PLATFORMS:
        platform = "other"
    version = req.app_version.strip()
    if not _VERSION_RE.match(version):
        raise ValueError("invalid_app_version")
    os_version = _scrub(req.os_version.strip(), 80) if req.os_version else None
    created = (now or datetime.now(timezone.utc)).isoformat()
    rows = []
    for item in req.errors[:MAX_BATCH]:
        rows.append(
            {
                "platform": platform,
                "app_version": version,
                "os_version": os_version,
                "error_type": _scrub(item.type.strip(), MAX_TYPE) or "Unknown",
                "message": _scrub(item.message, MAX_MESSAGE),
                "stack": _scrub(item.stack, MAX_STACK),
                "fatal": bool(item.fatal),
                "library": _scrub(item.library.strip(), MAX_LIBRARY) if item.library else None,
                "created_at": created,
            }
        )
    return rows


def record_reports(supabase, rows: list[dict]) -> int:
    """Kayıtları yazar; yazılan sayıyı döndürür. Supabase yoksa bellekte tutar."""
    if not rows:
        return 0
    if supabase is None:
        _MEM.extend(rows)
        del _MEM[: max(0, len(_MEM) - _MEM_LIMIT)]
        return len(rows)
    supabase.table(TABLE).insert(rows).execute()
    return len(rows)


def purge_old_reports(supabase, *, now: Optional[datetime] = None, days: int = RETENTION_DAYS) -> None:
    """Saklama süresi dolan raporları siler (hata yutulur; raporlama asla ana işi bozmamalı)."""
    if supabase is None:
        return
    cutoff = ((now or datetime.now(timezone.utc)) - timedelta(days=days)).isoformat()
    try:
        supabase.table(TABLE).delete().lt("created_at", cutoff).execute()
    except Exception as e:  # pragma: no cover - ağ hatası
        log.warning("app_error_reports temizliği başarısız: %s", e)


_last_purge: Optional[datetime] = None


def maybe_purge(supabase, *, now: Optional[datetime] = None) -> bool:
    """Süreç başına günde en çok bir kez eski raporları temizler (ayrı bir zamanlayıcı gerekmesin diye)."""
    global _last_purge
    current = now or datetime.now(timezone.utc)
    if _last_purge is not None and current - _last_purge < timedelta(days=1):
        return False
    _last_purge = current
    purge_old_reports(supabase, now=current)
    return True


def memory_reports() -> list[dict]:
    return list(_MEM)


def reset_memory() -> None:
    global _last_purge
    _MEM.clear()
    _last_purge = None
