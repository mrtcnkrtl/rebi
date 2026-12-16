"""İade talebi fotoğrafları: özel `return-photos` deposu, yalnız sunucu üzerinden.

Yol biçimi `{alıcı}/{alt sipariş}/{uuid}.{uzantı}`. Alıcı yalnız kendi paketine yükler; talebe yalnız bu
biçimde ve kendi klasöründeki yollar eklenebilir (dışarıdan bağlantı kabul edilmez: satıcıya oltalama bağlantısı
gösterilmesin). Satıcı ve yönetim fotoğrafları kısa süreli imzalı bağlantıyla görür.
"""

from __future__ import annotations

import re
import threading
import uuid
from typing import Any, Optional

BUCKET = "return-photos"
MAX_BYTES = 5 * 1024 * 1024
MAX_PER_DISPUTE = 5
SIGNED_URL_TTL = 3600

MIME = {
    "jpg": "image/jpeg",
    "jpeg": "image/jpeg",
    "png": "image/png",
    "webp": "image/webp",
    "heic": "image/heic",
    "heif": "image/heif",
}

_PATH_RE = re.compile(r"^[A-Za-z0-9_-]{1,64}/[A-Za-z0-9_-]{1,64}/[0-9a-f]{32}\.(jpg|jpeg|png|webp|heic|heif)$")


def content_matches(contents: bytes, ext: str) -> bool:
    """Magic-byte denetimi: istemcinin uzantı/MIME beyanına güvenilmez."""
    if ext in {"jpg", "jpeg"}:
        return contents.startswith(b"\xff\xd8\xff")
    if ext == "png":
        return contents.startswith(b"\x89PNG\r\n\x1a\n")
    if ext == "webp":
        return len(contents) >= 12 and contents[:4] == b"RIFF" and contents[8:12] == b"WEBP"
    if ext in {"heic", "heif"}:
        return len(contents) >= 12 and contents[4:8] == b"ftyp"
    return False


def build_path(user_id: str, sub_order_id: str, ext: str) -> str:
    return f"{user_id}/{sub_order_id}/{uuid.uuid4().hex}.{ext}"


def is_own_path(path: str, user_id: str, sub_order_id: str) -> bool:
    return bool(_PATH_RE.match(path or "")) and path.startswith(f"{user_id}/{sub_order_id}/")


class MemoryPhotoStore:
    """Geliştirme ve testler için."""

    def __init__(self) -> None:
        self.files: dict[str, bytes] = {}
        self._lock = threading.Lock()

    def upload(self, path: str, data: bytes, mime: str) -> None:
        with self._lock:
            self.files[path] = data

    def signed_url(self, path: str) -> Optional[str]:
        with self._lock:
            return f"memory://{BUCKET}/{path}" if path in self.files else None

    def remove_user(self, user_id: str) -> int:
        with self._lock:
            gone = [p for p in self.files if p.startswith(f"{user_id}/")]
            for p in gone:
                del self.files[p]
            return len(gone)


class SupabasePhotoStore:
    def __init__(self, client: Any) -> None:
        self.bucket = client.storage.from_(BUCKET)

    def upload(self, path: str, data: bytes, mime: str) -> None:
        self.bucket.upload(path, data, file_options={"content-type": mime})

    def signed_url(self, path: str) -> Optional[str]:
        try:
            signed = self.bucket.create_signed_url(path, SIGNED_URL_TTL) or {}
        except Exception:  # noqa: BLE001 — görüntüleme hatası talebi göstermeyi engellemez
            return None
        return signed.get("signedURL") or signed.get("signedUrl") or signed.get("signed_url")


_memory_store = MemoryPhotoStore()


def get_photo_store(repo: Any) -> Any:
    client = getattr(repo, "sb", None)
    if client is not None and hasattr(client, "storage"):
        return SupabasePhotoStore(client)
    return _memory_store


def signed_urls(store: Any, paths: Any) -> list[str]:
    out = []
    for p in paths or []:
        if isinstance(p, str) and _PATH_RE.match(p):
            url = store.signed_url(p)
            if url:
                out.append(url)
    return out


def remove_user_photos(supabase: Any, user_id: str, is_missing: Any) -> int:
    """Hesap silmede `{user_id}/` altındaki tüm iade fotoğrafları silinir (alt sipariş klasörleri dahil)."""
    prefix = (user_id or "").strip()
    if not prefix or "/" in prefix or ".." in prefix:
        return 0
    bucket = supabase.storage.from_(BUCKET)
    try:
        folders = bucket.list(prefix, {"limit": 1000, "offset": 0}) or []
    except Exception as exc:  # noqa: BLE001
        if is_missing(exc) or "not found" in str(exc).lower():
            return 0  # depo henüz yok: silinecek fotoğraf da yok
        raise
    total = 0
    for folder in folders:
        name = folder.get("name") if isinstance(folder, dict) else None
        if not name:
            continue
        files = bucket.list(f"{prefix}/{name}", {"limit": 1000, "offset": 0}) or []
        paths = [f"{prefix}/{name}/{f['name']}" for f in files if isinstance(f, dict) and f.get("name")]
        if paths:
            bucket.remove(paths)
            total += len(paths)
    return total
