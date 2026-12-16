"""Satıcı hak edişinin otomatik serbest bırakılması: API süreci içinde arka plan iş parçacığı.

Alıcı "teslim aldım" demezse para havuzda kalmasın diye `escrow_release_at` zamanı geçen paketler
düzenli aralıkla tamamlanır. Ayrı bir konteyner ya da sunucu crontab'ı gerekmez.

- `MARKETPLACE_ESCROW_LOOP=0` döngüyü kapatır (yönetici yine `POST /admin/marketplace/escrow/release-due` ile tetikler).
- `MARKETPLACE_ESCROW_INTERVAL_SECONDS` varsayılan 900 (15 dk), en az 60.

İşlem tekrar güvenlidir: tamamlanan paket `completed` olur ve bir sonraki turda listeye girmez; aktarılmış
kalem ikinci kez işlenmez.
"""

from __future__ import annotations

import logging
import os
import threading

log = logging.getLogger("marketplace.escrow")

_started = False
_lock = threading.Lock()
_stop = threading.Event()


def _interval_seconds() -> int:
    try:
        return max(60, int(os.getenv("MARKETPLACE_ESCROW_INTERVAL_SECONDS", "900")))
    except ValueError:
        return 900


def run_once() -> dict | None:
    from marketplace.repository import get_marketplace_repo
    from marketplace.service import MarketplaceService

    try:
        result = MarketplaceService(get_marketplace_repo()).release_due_escrow()
    except Exception as exc:  # noqa: BLE001 — döngü hiçbir hatayla durmaz
        log.warning("hak ediş turu başarısız: %s", type(exc).__name__)
        return None
    if result["completed"] or result["failed"]:
        log.info(
            "hak ediş turu: tamamlanan=%d başarısız=%d serbest=%d kuruş",
            len(result["completed"]), len(result["failed"]), result["released_minor"],
        )
    return result


def _loop() -> None:
    interval = _interval_seconds()
    # İlk tur açılıştan kısa süre sonra: migration ve bağlantı havuzu hazır olsun.
    while not _stop.wait(60 if interval > 60 else interval):
        run_once()
        if _stop.wait(max(0, interval - 60)):
            return


def start_escrow_loop() -> bool:
    global _started
    if os.getenv("MARKETPLACE_ESCROW_LOOP", "1").strip().lower() in ("0", "false", "no", "off"):
        log.info("hak ediş döngüsü kapalı (MARKETPLACE_ESCROW_LOOP=0)")
        return False
    with _lock:
        if _started:
            return False
        _started = True
    threading.Thread(target=_loop, name="marketplace-escrow", daemon=True).start()
    return True


def stop_escrow_loop() -> None:
    _stop.set()
