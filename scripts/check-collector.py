#!/usr/bin/env python3
"""Exercise the shipped adapters against fixtures. Run with the bundled Python."""
from datetime import datetime, timezone
import importlib.util
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile

COLLECTOR = Path(__file__).resolve().parents[1] / "Resources" / "Collector" / "collector.py"
NOW = datetime.now(timezone.utc)
STAMP = int(NOW.timestamp())


def database(home, relative, tables, rows):
    file = home / relative
    file.parent.mkdir(parents=True, exist_ok=True)
    with sqlite3.connect(file) as conn:
        conn.executescript(tables)
        for query, params in rows:
            conn.execute(query, params)


def local_checks(home, state):
    database(home, "Library/Application Support/QoderWork/data/agents.db", """
        CREATE TABLE messages(created_at INTEGER, chat_id TEXT, metadata TEXT, role TEXT);
        CREATE TABLE sub_chats(created_at INTEGER, ext TEXT);
        CREATE TABLE app_settings(key TEXT, value TEXT);
    """, [("INSERT INTO messages VALUES(?, ?, ?, 'assistant')",
           (STAMP, "session", json.dumps({"inputTokens": 100, "outputTokens": 20})))])
    database(home, "Library/Application Support/Qoder/SharedClientCache/cache/db/local.db", """
        CREATE TABLE chat_message(gmt_create INTEGER, token_info TEXT, request_id TEXT, session_id TEXT);
        CREATE TABLE chat_session(session_id TEXT, session_type TEXT);
    """, [("INSERT INTO chat_message VALUES(?, ?, 'request', 'session')",
           (STAMP * 1000, json.dumps({"prompt_tokens": 110, "completion_tokens": 15, "cached_tokens": 30})))])
    database(home, ".zcode/cli/db/db.sqlite", """
        CREATE TABLE model_usage(id TEXT, session_id TEXT, model_id TEXT, input_tokens INTEGER,
            output_tokens INTEGER, reasoning_tokens INTEGER, cache_creation_input_tokens INTEGER,
            cache_read_input_tokens INTEGER, started_at INTEGER, completed_at INTEGER);
    """, [("INSERT INTO model_usage VALUES('call','session','glm-5',100,20,5,10,30,?,?)", (STAMP * 1000, STAMP * 1000))])
    message = {"id": "message", "sessionID": "session", "role": "assistant", "modelID": "mimo-v2.5-pro",
               "tokens": {"input": 40, "output": 8, "reasoning": 2, "cache": {"read": 10, "write": 5}}, "cost": 0,
               "time": {"created": STAMP * 1000}}
    for folder, file in [(".local/share/opencode", "opencode.db"), ("Library/Application Support/mimocode", "mimocode.db")]:
        database(home, f"{folder}/{file}", "CREATE TABLE message(id TEXT, session_id TEXT, time_created INTEGER, data TEXT);",
                 [("INSERT INTO message VALUES('message','session',?,?)", (STAMP * 1000, json.dumps(message)))])
    copilot = home / ".copilot/session-state/fixture/events.jsonl"
    copilot.parent.mkdir(parents=True)
    copilot.write_text(json.dumps({"type": "assistant.usage", "id": "call", "sessionId": "session",
                                   "timestamp": NOW.isoformat(), "model": "gpt-5-mini",
                                   "usage": {"inputTokens": 100, "outputTokens": 20, "reasoningTokens": 7}}) + "\n")
    kimi = home / ".kimi-code/sessions/fixture/session/wire.jsonl"
    kimi.parent.mkdir(parents=True)
    kimi.write_text("".join(json.dumps({"type": "usage.record", "time": STAMP,
                                       "model": model, "usage": tokens}) + "\n" for model, tokens in [
        ("kimi-k2.7-code", {"inputOther": 100_000, "output": 10_000, "inputCacheRead": 20_000}),
        ("kimi-k2.6", {"inputOther": 100, "inputCacheCreation": 100}),
        ("kimi-unknown-model", {"inputOther": 100_000})]))
    env = {key: value for key, value in os.environ.items() if key in {"PYTHONHOME", "SSL_CERT_FILE"}}
    env.update(HOME=str(home), LANG="en_US.UTF-8", PATH="/usr/bin:/bin")
    command = [sys.executable, "-sSPB", str(COLLECTOR), str(state)]
    first = None
    for _ in range(2):
        subprocess.run(command, env=env, input=b"{}", check=True, timeout=30)
        result = json.loads((state / "projection-v1.json").read_text())
        assert result["errors"] == {}, result["errors"]
        usage = result["usage"]
        assert set(usage) == {
            "codex", "codex_reserve", "gemini", "antigravity", "grok", "qoderwork", "qoder", "qodercli", "qodercli_cn",
            "hermes", "zcode", "devin", "minimax", "mimocode", "openclaw", "grok_bot", "doubaowork", "deepseek_harness",
            "opencode", "kimicode", "musecode", "copilot",
        }
        for tool in ("qoderwork", "qoder", "zcode", "mimocode", "opencode"):
            assert usage[tool]["ranges"]["today"]["in"] > 0, (tool, usage[tool])
        assert usage["copilot"]["ranges"]["today"]["out"] > 0 and usage["copilot"]["ranges"]["today"]["coverage"] == "output_only"
        kimi_range = usage["kimicode"]["ranges"]["today"]
        kimi_day = result["ledger"]["tools"]["kimicode"][NOW.astimezone().date().isoformat()]
        assert abs(kimi_range["cost"] - 0.09) < 1e-12, (kimi_range, kimi_day)
        assert kimi_range["cost"] == kimi_day["cost"] and kimi_day["in"] == 200_100
        assert kimi_range["cost_partial"] and kimi_day["cost_partial"]
        rows = kimi_range["models"]
        assert len(rows) == 3 and sum(row.get("cost_partial") is True for row in rows) == 2
        if first is not None:
            assert result["usage"] == first["usage"], "Repeated scan counted additional usage"
        first = result
    print("PASS: Qoder Work/IDE, ZCode, MiMoCode, OpenCode, Copilot, Kimi Code pricing and coverage, repeated read, default offline scan")


def connected_checks(state):
    os.environ["HOME"] = str(state.parent)
    sys.argv = [str(COLLECTOR), str(state)]
    spec = importlib.util.spec_from_file_location("luma_collector", COLLECTOR)
    collector = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(collector)
    engine = collector.make_engine(state / "fixture-provider", "local")
    observed = []
    options = {"cursor_cookie": "WorkosCursorSessionToken=fixture", "zed_user_id": "fixture",
               "zed_access_token": "fixture", "sub2api_base_url": "https://sub2api.example",
               "sub2api_api_key": "fixture", "zai_api_key": "fixture", "qwenwork_quota_enabled": True,
               "minimax_api_key": "fixture"}

    def fake_request(url, **args):
        from urllib.parse import urlsplit
        path = urlsplit(url).path
        observed.append(urlsplit(url).hostname)
        if path == "/api/usage-summary":
            return {"individualUsage": {"plan": {"used": 10, "limit": 20}}}
        if path == "/client/users/me":
            return {"plan": {"usage": {"edit_predictions": {"used": 1, "limit": 4}}}}
        if path == "/v1/usage":
            return {"balance": 10, "unit": "USD", "usage": {"today": {"total_tokens": 123, "requests": 2, "actual_cost": 0.5}}}
        if path.endswith("/quota/limit"):
            return {"success": True, "code": 200, "data": {"limits": [
                {"type": "TOKENS_LIMIT", "unit": 1, "number": 1, "usage": 100, "currentValue": 20, "percentage": 20}
            ]}}
        if "minimax" in url:
            return {"base_resp": {"status_code": 0}, "model_remains": [
                {"model_name": "general", "current_interval_remaining_percent": 80,
                 "end_time": (STAMP + 3600) * 1000}
            ]}
        return {}

    engine._provider_json_request = fake_request
    engine.QWENWORK_MCP_CONFIG = state / "fixture-qwenwork.config"
    Path(engine.QWENWORK_MCP_CONFIG).touch()
    engine.scan_qwenwork_quota = lambda: {"available": True, "remaining": 42, "updated": STAMP,
                                         "segments": [{"unit": "credits"}]}
    result, ledger, errors = {}, {}, {}
    collector.connected(engine, options, result, ledger, errors)
    assert not errors, errors
    assert set(result) == {"cursor", "zed", "sub2api", "zai", "qwenwork", "minimax"}, result
    assert result["sub2api"]["balance_usd"] == 10 and result["sub2api"]["ranges"]["today"]["tokens"] == 123
    assert result["zed"]["windows"][0]["used_pct"] == 25
    assert result["minimax"]["quota"]["windows"][0]["used_pct"] == 20
    assert result["zai"]["windows"][0]["used_pct"] == 20 and result["qwenwork"]["remaining"] == 42
    assert {"cursor.com", "cloud.zed.dev", "sub2api.example", "api.z.ai"}.issubset(set(observed))
    assert "WorkosCursorSessionToken" not in json.dumps(result)
    print("PASS: Cursor, Zed, Sub2API, Z.ai, Qwen Work, MiniMax connected response fixtures")

    def cursor_request(url, **args):
        assert url == "https://api.cursor.com/teams/filtered-usage-events"
        body = args["body"]
        assert args["headers"]["Authorization"].startswith("Basic ")
        assert body["email"] == "member@example.test" and body["product"] == "cursor"
        row = {"timestamp": str(STAMP * 1000), "userEmail": body["email"], "product": "cursor",
               "model": "fixture-model", "chargedCents": 17, "tokenUsage": {"inputTokens": 100, "outputTokens": 5}}
        return {"usageEvents": [row, {**row, "userEmail": "other@example.test"}],
                "pagination": {"hasNextPage": body["page"] == 1}}

    engine._provider_json_request = cursor_request
    result, ledger, errors = {}, {}, {}
    cursor_options = {"cursor_admin_api_key": "fixture-team-key", "cursor_member_email": "member@example.test"}
    collector.connected(engine, cursor_options, result, ledger, errors)
    assert not errors, errors
    day = result["cursor"]["usage"]["ranges"]["today"]
    assert day["tokens"] == 210 and abs(day["cost"] - 0.34) < 0.00001
    assert not any(secret in json.dumps(result) for secret in ("fixture-team-key", "@example.test"))
    engine._provider_json_request = lambda *_args, **_kwargs: (_ for _ in ()).throw(AssertionError("unexpected request"))
    second, errors = {}, {}
    collector.connected(engine, cursor_options, second, {}, errors)
    assert second == result and not errors, errors
    print("PASS: Cursor Admin API member isolation, pagination, billed cost and hourly cache")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="luma-collector-check-") as name:
        root = Path(name).resolve()
        home = root / "home"
        home.mkdir()
        state = home / ".luma" / "collector"
        local_checks(home, state)
        connected_checks(state)
