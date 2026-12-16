"""Mobil hata/çökme raporları: POST /client/errors → Supabase app_error_reports (Crashlytics yerine)."""

from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

import client_errors
import main


@pytest.fixture(autouse=True)
def _reset(monkeypatch):
    client_errors.reset_memory()
    monkeypatch.setattr(main, "get_supabase", lambda: None)
    yield
    client_errors.reset_memory()


def _body(**over):
    body = {
        "platform": "android",
        "app_version": "1.3.1+27",
        "os_version": "Android 14",
        "errors": [{"type": "StateError", "message": "Bad state: no element", "stack": "#0 main.dart:1", "fatal": True}],
    }
    body.update(over)
    return body


def test_report_is_stored_without_identity(client):
    res = client.post("/client/errors", json=_body())
    assert res.status_code == 202
    assert res.json() == {"accepted": 1}
    (row,) = client_errors.memory_reports()
    assert row["platform"] == "android"
    assert row["app_version"] == "1.3.1+27"
    assert row["error_type"] == "StateError"
    assert row["fatal"] is True
    assert not {"user_id", "ip", "email"} & set(row)


def test_no_auth_needed_and_personal_bits_masked(client):
    token = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abcdefghijklmnop"
    err = {"type": "HttpException", "message": f"user ali@example.com failed with {token}", "stack": "x" * 9000}
    res = client.post("/client/errors", json=_body(errors=[err]))
    assert res.status_code == 202
    (row,) = client_errors.memory_reports()
    assert "ali@example.com" not in row["message"] and "[email]" in row["message"]
    assert token not in row["message"] and "[token]" in row["message"]
    assert len(row["stack"]) == client_errors.MAX_STACK + 1


def test_unknown_platform_and_bad_version(client):
    assert client.post("/client/errors", json=_body(platform="symbian")).status_code == 202
    assert client_errors.memory_reports()[0]["platform"] == "other"
    assert client.post("/client/errors", json=_body(app_version="1.0 <script>")).status_code == 422


def test_batch_limit(client):
    many = [{"type": "E", "message": str(i)} for i in range(client_errors.MAX_BATCH + 1)]
    assert client.post("/client/errors", json=_body(errors=many)).status_code == 422
    assert client.post("/client/errors", json=_body(errors=[])).status_code == 422


def test_db_failure_does_not_fail_request(client, monkeypatch):
    class Boom:
        def table(self, _):
            raise RuntimeError("db down")

    monkeypatch.setattr(main, "get_supabase", lambda: Boom())
    res = client.post("/client/errors", json=_body())
    assert res.status_code == 202
    assert res.json() == {"accepted": 0}


def test_purge_runs_at_most_daily():
    calls = []

    class Q:
        def delete(self):
            return self

        def lt(self, col, value):
            calls.append((col, value))
            return self

        def execute(self):
            return None

    class Sb:
        def table(self, name):
            assert name == client_errors.TABLE
            return Q()

    now = datetime(2026, 12, 16, tzinfo=timezone.utc)
    assert client_errors.maybe_purge(Sb(), now=now) is True
    assert client_errors.maybe_purge(Sb(), now=now + timedelta(hours=3)) is False
    assert client_errors.maybe_purge(Sb(), now=now + timedelta(days=1, minutes=1)) is True
    assert calls[0] == ("created_at", (now - timedelta(days=90)).isoformat())


def test_migration_keeps_table_private():
    sql = (Path(__file__).resolve().parents[2] / "supabase/migrations/20261216150000_app_error_reports.sql").read_text(
        encoding="utf-8"
    )
    assert "enable row level security" in sql
    assert "create policy" not in sql.lower()
    assert "user_id" not in sql
