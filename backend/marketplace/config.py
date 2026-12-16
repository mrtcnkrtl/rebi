"""Pazaryeri açma/kapama ve güvenli varsayılanlar.

Pazaryeri canlıda varsayılan olarak **kapalıdır**: `MARKETPLACE_ENABLED` açıkça verilmedikçe uçlar uygulamaya hiç
eklenmez. Sahte (mock) ödeme sağlayıcısı yalnız geliştirme modunda (`API_ALLOW_INSECURE_AUTH`) ya da açık
`MARKETPLACE_ALLOW_MOCK_PAYMENTS` ile çalışır; böylece canlıda sahte "ödendi" bildirimi kabul edilemez.
"""

from __future__ import annotations

import os

_TRUTHY = {"1", "true", "yes", "on"}


def _flag(name: str) -> bool:
    return os.getenv(name, "").strip().lower() in _TRUTHY


def marketplace_enabled() -> bool:
    return _flag("MARKETPLACE_ENABLED")


DEFAULT_RETURN_HOSTS = ("rebiovil.com", "www.rebiovil.com")


def allowed_return_hosts() -> frozenset[str]:
    raw = os.getenv("MARKETPLACE_RETURN_HOSTS", "")
    hosts = {h.strip().lower() for h in raw.split(",") if h.strip()}
    return frozenset(hosts or DEFAULT_RETURN_HOSTS)


MOBILE_RETURN_SCHEME = "com.rebiovil.rebi"
MOBILE_RETURN_HOST = "shop-return"


def is_allowed_return_url(url: object) -> bool:
    """Ödeme sonrası dönüş yalnız https ve izinli alan adına olabilir."""
    from urllib.parse import urlsplit

    if not isinstance(url, str) or len(url) > 2000 or any(c.isspace() for c in url):
        return False
    try:
        parts = urlsplit(url)
        port = parts.port
    except ValueError:
        return False
    if parts.username or parts.password:
        return False
    host = (parts.hostname or "").lower()
    # Mobil uygulama: ödeme sonrası tarayıcı uygulamayı açar (Android intent-filter / iOS URL şeması).
    if parts.scheme == MOBILE_RETURN_SCHEME and host == MOBILE_RETURN_HOST and port is None and parts.path in ("", "/"):
        return True
    # Yerel geliştirme (yalnız güvensiz yetkilendirme açıkken): http://localhost:5173 gibi dönüşler.
    if mock_payments_allowed() and parts.scheme in ("http", "https") and host in ("localhost", "127.0.0.1"):
        return True
    if parts.scheme != "https" or port not in (None, 443):
        return False
    return host in allowed_return_hosts()


def mock_payments_allowed() -> bool:
    from auth_deps import insecure_auth_allowed

    return insecure_auth_allowed() or _flag("MARKETPLACE_ALLOW_MOCK_PAYMENTS")
