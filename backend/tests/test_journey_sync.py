"""Cilt yolculuğu: sürümlü ilerleme (iyimser eşzamanlılık) ve analitik olayları."""

from __future__ import annotations

from datetime import datetime, timezone

import jwt
import pytest

import journey_sync
import main
from journey_sync import MAX_EVENTS_PER_REQUEST, MAX_PROGRESS_BYTES, sanitize_events
from tests.fake_supabase import FakeSupabase

USER_ID = "77777777-7777-4777-8777-777777777777"
OTHER_USER_ID = "88888888-8888-4888-8888-888888888888"
SECRET = "test-secret-at-least-32-bytes-long"

PROGRESS_A = {"v": 1, "completed": {"hello": 3}, "leaves": 15, "streak": 1, "last": "2026-12-06"}
PROGRESS_B = {"v": 1, "completed": {"hello": 3, "cleanse": 2}, "leaves": 25, "streak": 2, "last": "2026-12-07"}


@pytest.fixture
def headers(monkeypatch):
    monkeypatch.setenv("SUPABASE_JWT_SECRET", SECRET)
    monkeypatch.delenv("API_ALLOW_INSECURE_AUTH", raising=False)
    token = jwt.encode({"sub": USER_ID, "aud": "authenticated"}, SECRET, algorithm="HS256")
    return {"Authorization": f"Bearer {token}"}


@pytest.fixture(autouse=True)
def _clean_memory():
    journey_sync._MEM_PROGRESS.clear()
    journey_sync._MEM_EVENTS.clear()
    yield
    journey_sync._MEM_PROGRESS.clear()
    journey_sync._MEM_EVENTS.clear()


def _db(monkeypatch, **tables) -> FakeSupabase:
    db = FakeSupabase(**tables)
    monkeypatch.setattr(main, "get_supabase", lambda: db)
    return db


def _put(client, headers, progress, base):
    return client.put(
        "/me/journey", json={"user_id": USER_ID, "progress": progress, "base_version": base}, headers=headers
    )


# ── İlerleme ────────────────────────────────────────────────────────────────

def test_nothing_stored_returns_null_progress_and_version_zero(monkeypatch, client, headers):
    _db(monkeypatch)

    r = client.get("/me/journey", params={"user_id": USER_ID}, headers=headers)

    assert r.status_code == 200, r.text
    assert r.json() == {"user_id": USER_ID, "progress": None, "version": 0, "synced": True}


def test_first_write_then_update_with_matching_version(monkeypatch, client, headers):
    db = _db(monkeypatch)

    first = _put(client, headers, PROGRESS_A, 0)
    second = _put(client, headers, PROGRESS_B, 1)
    read = client.get("/me/journey", params={"user_id": USER_ID}, headers=headers)

    assert first.status_code == 200, first.text
    assert first.json()["version"] == 1
    assert second.status_code == 200, second.text
    assert second.json()["version"] == 2
    assert read.json()["progress"] == PROGRESS_B
    assert read.json()["version"] == 2
    rows = db.table("journey_progress").rows
    assert len(rows) == 1 and rows[0]["user_id"] == USER_ID


def test_stale_write_gets_409_with_the_current_state_and_changes_nothing(monkeypatch, client, headers):
    _db(monkeypatch)
    _put(client, headers, PROGRESS_A, 0)
    _put(client, headers, PROGRESS_B, 1)

    stale = _put(client, headers, {"v": 1, "completed": {}}, 1)

    assert stale.status_code == 409, stale.text
    body = stale.json()
    assert body["version"] == 2
    assert body["progress"] == PROGRESS_B, "telefon güncel hâli birleştirip yeniden yazabilsin"
    read = client.get("/me/journey", params={"user_id": USER_ID}, headers=headers)
    assert read.json()["progress"] == PROGRESS_B


def test_first_write_from_a_second_device_conflicts_instead_of_overwriting(monkeypatch, client, headers):
    _db(monkeypatch)
    _put(client, headers, PROGRESS_B, 0)

    other_device = _put(client, headers, PROGRESS_A, 0)

    assert other_device.status_code == 409
    assert other_device.json()["progress"] == PROGRESS_B


def test_concurrent_first_insert_turns_into_a_conflict(monkeypatch):
    db = FakeSupabase()
    db.table("journey_progress").unique_on = ("user_id",)

    real_load = journey_sync.load_progress
    calls = {"n": 0}

    def racing_load(supabase, user_id, *, use_db):
        calls["n"] += 1
        if calls["n"] == 1:
            # Okuma anında boş; ama başka bir cihaz arada yazmış.
            db.table("journey_progress").rows.append({"user_id": user_id, "progress": PROGRESS_B, "version": 1})
            return None, 0
        return real_load(supabase, user_id, use_db=use_db)

    monkeypatch.setattr(journey_sync, "load_progress", racing_load)

    with pytest.raises(journey_sync.ProgressConflict) as err:
        journey_sync.save_progress(db, USER_ID, PROGRESS_A, 0, use_db=True)
    assert err.value.version == 1
    assert err.value.progress == PROGRESS_B


def test_conditional_update_detects_a_write_between_read_and_update(monkeypatch):
    db = FakeSupabase(journey_progress=[{"user_id": USER_ID, "progress": PROGRESS_A, "version": 1}])
    real_load = journey_sync.load_progress
    calls = {"n": 0}

    def racing_load(supabase, user_id, *, use_db):
        calls["n"] += 1
        result = real_load(supabase, user_id, use_db=use_db)
        if calls["n"] == 1:
            db.table("journey_progress").rows[0].update({"progress": PROGRESS_B, "version": 2})
        return result

    monkeypatch.setattr(journey_sync, "load_progress", racing_load)

    with pytest.raises(journey_sync.ProgressConflict) as err:
        journey_sync.save_progress(db, USER_ID, {"v": 1}, 1, use_db=True)
    assert err.value.version == 2
    assert db.table("journey_progress").rows[0]["progress"] == PROGRESS_B


def test_progress_must_be_an_object_and_not_too_big(monkeypatch, client, headers):
    _db(monkeypatch)

    not_object = client.put(
        "/me/journey", json={"user_id": USER_ID, "progress": [1, 2], "base_version": 0}, headers=headers
    )
    too_big = _put(client, headers, {"answers": {"x": "a" * (MAX_PROGRESS_BYTES + 10)}}, 0)
    negative = _put(client, headers, PROGRESS_A, -1)

    assert not_object.status_code == 422
    assert too_big.status_code == 422
    assert negative.status_code == 422


def test_another_users_progress_cannot_be_read_or_written(monkeypatch, client, headers):
    _db(monkeypatch)

    read = client.get("/me/journey", params={"user_id": OTHER_USER_ID}, headers=headers)
    write = client.put(
        "/me/journey", json={"user_id": OTHER_USER_ID, "progress": PROGRESS_A, "base_version": 0}, headers=headers
    )

    assert read.status_code in (401, 403)
    assert write.status_code in (401, 403)


def test_missing_table_is_reported_as_not_ready(monkeypatch, client, headers):
    class _Missing(Exception):
        code = "PGRST205"

    class _Db(FakeSupabase):
        def table(self, name):
            if name.startswith("journey_"):
                raise _Missing("Could not find the table 'public.journey_progress' in the schema cache")
            return super().table(name)

    monkeypatch.setattr(main, "get_supabase", lambda: _Db())

    r = client.get("/me/journey", params={"user_id": USER_ID}, headers=headers)

    assert r.status_code == 503


def test_without_supabase_progress_lives_in_memory(monkeypatch, client, headers):
    monkeypatch.setattr(main, "get_supabase", lambda: None)

    assert _put(client, headers, PROGRESS_A, 0).json()["synced"] is False
    assert _put(client, headers, PROGRESS_B, 0).status_code == 409
    assert client.get("/me/journey", params={"user_id": USER_ID}, headers=headers).json()["progress"] == PROGRESS_A


# ── Olaylar ─────────────────────────────────────────────────────────────────

def test_events_are_sanitized_to_known_names_and_props():
    now = datetime(2026, 12, 7, 10, tzinfo=timezone.utc)
    rows = sanitize_events(
        [
            {"id": "e1", "name": "chapter_completed", "at": "2026-12-07T09:58:00+03:00",
             "props": {"chapter": "hello", "correct": 3, "total": 3, "answer": "gizli metin", "leaves": "15"}},
            {"id": "e2", "name": "made_up", "props": {}},
            {"id": "e3", "name": "seal_earned", "at": "bozuk", "props": {"seal": "streak:3", "auto": "yes"}},
            {"id": "bad id with spaces", "name": "coach_tapped"},
            {"id": "e1", "name": "chapter_completed"},
            "dize",
        ],
        user_id=USER_ID,
        now=now,
    )

    assert [r["client_event_id"] for r in rows] == ["e1", "e3"]
    assert rows[0]["props"] == {"chapter": "hello", "correct": 3, "total": 3}, "metin cevaplar ve yanlış tür düşer"
    assert rows[0]["occurred_at"] == "2026-12-07T06:58:00+00:00"
    assert rows[1]["props"] == {"seal": "streak:3"}
    assert rows[1]["occurred_at"] == now.isoformat(), "bozuk zaman alınış zamanına düşer"


def test_events_endpoint_writes_once_per_client_id(monkeypatch, client, headers):
    db = _db(monkeypatch)
    events = [
        {"id": "a1", "name": "chapter_started", "at": "2026-12-07T10:00:00Z", "props": {"chapter": "hello"}},
        {"id": "a2", "name": "chapter_completed", "at": "2026-12-07T10:02:00Z", "props": {"chapter": "hello"}},
    ]

    first = client.post("/me/journey/events", json={"user_id": USER_ID, "events": events}, headers=headers)
    again = client.post("/me/journey/events", json={"user_id": USER_ID, "events": events}, headers=headers)

    assert first.status_code == 200, first.text
    assert first.json()["accepted"] == 2
    assert again.status_code == 200
    table = db.table("journey_events")
    assert len(table.rows) == 2, "telefon yeniden gönderse de çift kayıt olmaz"
    assert table.last_conflict == "user_id,client_event_id"
    assert table.last_ignore_duplicates is True
    assert {r["name"] for r in table.rows} == {"chapter_started", "chapter_completed"}


def test_events_batch_is_capped(monkeypatch, client, headers):
    _db(monkeypatch)
    events = [{"id": f"x{i}", "name": "coach_shown"} for i in range(MAX_EVENTS_PER_REQUEST + 1)]

    r = client.post("/me/journey/events", json={"user_id": USER_ID, "events": events}, headers=headers)

    assert r.status_code == 422


def test_events_for_another_user_are_refused(monkeypatch, client, headers):
    _db(monkeypatch)

    r = client.post(
        "/me/journey/events",
        json={"user_id": OTHER_USER_ID, "events": [{"id": "z", "name": "coach_shown"}]},
        headers=headers,
    )

    assert r.status_code in (401, 403)


# --- Uzak içerik ---


def _content(revision: int = 3) -> dict:
    return {"schema": 1, "revision": revision, "units": [{"id": "u", "chapters": [{"id": "c", "beats": []}]}]}


def _write_content(monkeypatch, tmp_path, lang: str, data) -> None:
    monkeypatch.setenv("JOURNEY_CONTENT_DIR", str(tmp_path))
    journey_sync._CONTENT_CACHE.clear()
    import json as _json

    (tmp_path / f"{lang}.json").write_text(_json.dumps(data), encoding="utf-8")


def test_content_missing_is_404(monkeypatch, client, tmp_path):
    monkeypatch.setenv("JOURNEY_CONTENT_DIR", str(tmp_path))
    journey_sync._CONTENT_CACHE.clear()

    assert client.get("/journey/content", params={"lang": "tr"}).status_code == 404


def test_content_newer_than_phone_is_sent(monkeypatch, client, tmp_path):
    _write_content(monkeypatch, tmp_path, "tr", _content(3))

    newer = client.get("/journey/content", params={"lang": "tr", "have": 1}).json()
    same = client.get("/journey/content", params={"lang": "tr", "have": 3}).json()

    assert newer["revision"] == 3 and newer["content"]["units"][0]["id"] == "u"
    assert same == {"lang": "tr", "revision": 3, "content": None}


def test_content_invalid_file_is_ignored(monkeypatch, client, tmp_path):
    _write_content(monkeypatch, tmp_path, "en", {"schema": 2, "revision": 4, "units": []})

    assert client.get("/journey/content", params={"lang": "en"}).status_code == 404


def test_content_unknown_lang_is_refused(client):
    assert client.get("/journey/content", params={"lang": "de"}).status_code == 422


@pytest.mark.parametrize(
    "bad",
    [
        [],
        {"schema": 1, "revision": 0, "units": [{"id": "u", "chapters": [{}]}]},
        {"schema": 1, "revision": True, "units": [{"id": "u", "chapters": [{}]}]},
        {"schema": 1, "revision": 2, "units": [{"id": "u", "chapters": []}]},
    ],
)
def test_validate_content_rejects(bad):
    with pytest.raises(ValueError):
        journey_sync.validate_content(bad)


@pytest.mark.parametrize("lang", ["tr", "en"])
def test_bundled_app_content_is_servable(lang):
    """Uygulamadaki paket olduğu gibi sunucuya konabilir (yayın akışı: kopyala, revision'ı artır)."""
    import json as _json
    from pathlib import Path

    path = Path(__file__).resolve().parents[2] / "mobile" / "assets" / "stories" / lang / "journey.json"
    if not path.exists():
        pytest.skip("mobil paket bu ağaçta yok")
    journey_sync.validate_content(_json.loads(path.read_text(encoding="utf-8")))
