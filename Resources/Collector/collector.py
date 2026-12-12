"""Collect and project local and explicitly connected usage for Luma."""

import importlib.util
import base64
from datetime import datetime, timedelta
import json
import math
import os
from pathlib import Path
import sys
import tempfile
import time
from urllib.parse import urlsplit

NATIVE = {"claude", "codex", "pi", "workbuddy", "workbuddy_ai", "codebuddy", "qwencode", "prime_agent", "cmdcode"}
LOCAL = {
    "gemini", "antigravity", "grok", "qoderwork", "qoder", "qodercli", "qodercli_cn",
    "hermes", "zcode", "devin", "minimax", "mimocode", "openclaw", "grok_bot",
    "doubaowork", "deepseek_harness", "opencode", "kimicode", "musecode", "copilot", "codex_reserve",
}
CONNECTED = {"cursor", "zed", "sub2api", "zai", "qwenwork"}
OPTION_KEYS = {
    "cursor_cookie", "cursor_admin_api_key", "cursor_member_email",
    "zed_user_id", "zed_access_token", "sub2api_api_key", "sub2api_base_url",
    "zai_api_key", "zai_region", "zai_usage_scope", "zai_organization", "zai_project",
    "qwenwork_quota_enabled", "minimax_api_key", "minimax_region",
}
NUMBERS = {
    "in", "out", "cr", "cw", "cached", "thoughts", "reason", "tokens", "cost", "cost_cny", "credits",
    "sessions", "calls", "requests", "usage_calls", "hit", "tps", "ttft", "n", "o", "g",
}
PERIODS = ("today", "week", "month")
STATE = Path(sys.argv[1]).resolve()
network_enabled = False


def beneath(value, root):
    return Path(os.fsdecode(value)).resolve().is_relative_to(root)


def audit(event, args):
    if event in {"subprocess.Popen", "os.system", "os.exec", "os.posix_spawn", "os.fork", "os.forkpty"}:
        raise PermissionError("Collector subprocess disabled")
    if event in {"socket.connect", "socket.getaddrinfo", "socket.gethostbyname"} and not network_enabled:
        raise PermissionError("Collector is offline")
    if event == "open":
        path, _mode, flags = args
        writable = flags & (os.O_WRONLY | os.O_RDWR | os.O_CREAT | os.O_TRUNC)
        if writable and not isinstance(path, int) and not beneath(path, STATE):
            raise PermissionError("Collector write outside data directory")
    if event in {"os.remove", "os.rmdir", "os.mkdir", "os.chmod", "os.utime"}:
        if not isinstance(args[0], int) and not beneath(args[0], STATE):
            raise PermissionError("Collector write outside data directory")
    if event == "os.rename" and not all(beneath(path, STATE) for path in args[:2]):
        raise PermissionError("Collector move outside data directory")
    if event == "sqlite3.connect":
        url = args[0]
        if not isinstance(url, str) or not url.startswith("file:") or "mode=ro" not in url.split("?", 1)[-1].split("&"):
            raise PermissionError("Collector databases must be opened read-only")


def make_engine(folder, scope):
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.environ["LUMA_COLLECTOR_STATE"] = str(folder)
    spec = importlib.util.spec_from_file_location("luma_usage_" + scope, Path(__file__).with_name("usage_engine.py"))
    engine = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(engine)
    original_scan = engine._safe_scan
    eligible = (LOCAL - {"antigravity", "codex_reserve", "qoder"}) | {"qoder_ide", "codex"}
    if scope == "antigravity":
        eligible = {"gemini"}

    def scan(name, fn, fallback, errors):
        return original_scan(name, fn, fallback, errors) if name in eligible else fallback()

    engine._safe_scan = scan
    discover = engine._gemini_session_files

    def is_antigravity(path):
        return path.endswith(".db") or any("antigravity" in piece.casefold() for piece in Path(path).parts[:-1])

    engine._gemini_session_files = lambda: [
        path for path in discover() if is_antigravity(path) == (scope == "antigravity")
    ]
    save = engine._save_provider_quota_cache

    def save_quota(provider, marker, quota, *args, **kwargs):
        public = quota_fields(quota)
        raw_usage = quota.get("usage")
        if isinstance(raw_usage, dict) and isinstance(raw_usage.get("days"), dict):
            public.setdefault("usage", {})["days"] = day_rows(raw_usage["days"])
        return save(provider, marker, public, *args, **kwargs)

    engine._save_provider_quota_cache = save_quota
    return engine


def number(value):
    return type(value) in (float, int) and math.isfinite(value) and 0 <= value <= 10**16


def name(value):
    if not isinstance(value, str) or not value.strip() or len(value) > 160 or any(ord(c) < 32 for c in value):
        return None
    if value.strip().casefold() in ("<synthetic>", "合成"):
        return None
    return value.strip()


def counters(value):
    if not isinstance(value, dict):
        return {}
    return {key: field for key, field in value.items() if key in NUMBERS and number(field)}


def missing_model_cost(models):
    """A mixed set of billed and unbilled model counters represents a subtotal."""
    priced = unpriced = False
    for model in models:
        if not isinstance(model, dict):
            continue
        cost = model.get("cost")
        if number(cost) and cost > 0:
            priced = True
        elif any(number(model.get(key)) and model[key] > 0 for key in
                 ("in", "out", "cr", "cw", "cached", "reason", "thoughts", "tokens", "credits", "cost_cny")):
            unpriced = True
    return priced and unpriced


def usage_row(row):
    if not isinstance(row, dict):
        return {}
    result = counters(row)
    if type(row.get("usage_available")) is bool:
        result["usage_available"] = row["usage_available"]
    if row.get("coverage") == "output_only":
        result["coverage"] = "output_only"
    models = row.get("models")
    if isinstance(models, list):
        result["models"] = [
            {"name": name(m["name"]), **counters(m),
             **({"cost_partial": True} if m.get("cost_partial") is True else {})}
            for m in models[:500] if isinstance(m, dict) and name(m.get("name"))
        ]
        model_rows = result["models"]
    elif isinstance(models, dict):
        model_rows = [usage for model, usage in models.items() if name(model)]
    else:
        model_rows = []
    if row.get("cost_partial") is True or missing_model_cost(model_rows):
        result["cost_partial"] = True
    perf = row.get("perf")
    if isinstance(perf, dict):
        result["perf"] = counters(perf)
        if isinstance(perf.get("models"), dict):
            result["perf"]["models"] = {k: counters(v) for k, v in perf["models"].items() if name(k)}
    projects = row.get("projects")
    if isinstance(projects, list):
        result["projects"] = [name(project) for project in projects[:25] if name(project)]
    return result


def day_rows(rows, transform=None):
    if not isinstance(rows, dict):
        return {}
    result = {}
    for day, row in rows.items():
        if not isinstance(day, str) or len(day) != 10 or not isinstance(row, dict):
            continue
        projected = usage_row(transform(row) if transform else row)
        if not projected:
            continue
        if "tokens" in projected:
            projected["total_tokens"] = projected["tokens"]
        result[day] = projected
    return result


def quota_fields(value):
    if not isinstance(value, dict):
        return {}
    result = {k: v for k, v in value.items() if (
        k in {"available", "stale", "q5_stale", "q7_stale", "qf_stale", "p5_stale", "pw_stale"} and type(v) is bool
        or k in {"used_percent", "window_minutes", "resets_at", "updated", "remaining_pct", "remaining", "expires_at", "balance_usd",
                 "q5", "q7", "qf", "q5_reset", "q7_reset", "qf_reset", "p5", "pw", "r5", "rw", "q_updated", "pct", "reset"}
        and number(v)
    )}
    for key in ("window", "status"):
        if text := name(value.get(key)):
            result[key] = text
    if isinstance(value.get("windows"), list):
        windows = []
        for row in value["windows"][:32]:
            if not isinstance(row, dict):
                continue
            window = {k: v for k, v in row.items() if (
                k in {"id", "title"} and name(v)
                or k in {"used_pct", "reset", "window_minutes", "window_type", "used_percent", "end_time_ms"} and number(v)
                or k == "usage_known" and type(v) is bool
            )}
            if window:
                windows.append(window)
        result["windows"] = windows
    if isinstance(value.get("segments"), list):
        result["segments"] = [{"unit": x["unit"]} for x in value["segments"][:16]
                              if isinstance(x, dict) and x.get("unit") in ("requests", "credits")]
    if isinstance(value.get("usage"), dict):
        ranges = value["usage"].get("ranges")
        if isinstance(ranges, dict):
            result["usage"] = {"ranges": {period: usage_row(ranges[period]) for period in PERIODS if period in ranges}}
    return result


def provider(value):
    result = quota_fields(value)
    ranges = value.get("ranges")
    if isinstance(ranges, dict):
        result["ranges"] = {period: usage_row(ranges[period]) for period in PERIODS if period in ranges}
    if isinstance(value.get("quota"), dict):
        result["quota"] = quota_fields(value["quota"])
    return result


def connection_values():
    data = sys.stdin.buffer.read(48 * 1024 + 1)
    if len(data) > 48 * 1024:
        raise ValueError("Collector options oversized")
    raw = json.loads(data) if data else {}
    return {key: value for key, value in raw.items() if key in OPTION_KEYS
            and (type(value) is bool or isinstance(value, str) and len(value) <= 8192 and "\n" not in value and "\r" not in value)}


def cursor_team_usage(engine, key, email):
    now = datetime.now().astimezone()
    marker = engine._provider_credential_marker("cursor-admin-v1", key, email)
    cached = engine._cached_provider_quota("cursor", marker, 3600)
    if cached and datetime.fromtimestamp(cached.get("updated", 0)).date() == now.date():
        return cached
    if engine._provider_quota_recent_attempt_result("cursor", marker, 3600):
        return same_day_cursor_fallback(engine, marker, now)
    token = base64.b64encode((key + ":").encode()).decode("ascii")
    start = (now - timedelta(days=30)).replace(hour=0, minute=0, second=0, microsecond=0)
    start = min(start, now.replace(day=1, hour=0, minute=0, second=0, microsecond=0))
    events, requests = [], {}
    try:
        for index in range(1, 11):
            payload = engine._provider_json_request(
                "https://api.cursor.com/teams/filtered-usage-events", method="POST", timeout=6,
                headers={"Authorization": f"Basic {token}"}, max_bytes=8 * 1024 * 1024,
                body={"startDate": int(start.timestamp() * 1000), "endDate": int(now.timestamp() * 1000),
                      "email": email, "product": "cursor", "page": index, "pageSize": 1000},
            )
            rows = payload.get("usageEvents") if isinstance(payload, dict) else None
            if not isinstance(rows, list):
                raise ValueError("Invalid Cursor usage response")
            for row in rows:
                if not isinstance(row, dict) or str(row.get("userEmail", "")).casefold() != email.casefold():
                    continue
                if row.get("product") not in (None, "cursor"):
                    continue
                stamp = engine._provider_number(row.get("timestamp"))
                if stamp is None or not start.timestamp() * 1000 <= stamp <= now.timestamp() * 1000:
                    continue
                day = datetime.fromtimestamp(stamp / 1000).date().isoformat()
                usage = row.get("tokenUsage")
                cents = row.get("chargedCents")
                if isinstance(usage, dict):
                    bounded = dict(usage)
                    if number(cents):
                        bounded["totalCents"] = cents
                    events.append({"timestamp": stamp, "tokenUsage": bounded, "model": row.get("model")})
                else:
                    counts = requests.setdefault(day, {"requests": 0, "cost": 0})
                    counts["requests"] += 1
                    if number(cents):
                        counts["cost"] += cents / 100
            pagination = payload.get("pagination")
            next_page = pagination.get("hasNextPage") if isinstance(pagination, dict) else payload.get("hasNextPage")
            if next_page is False or (next_page is not True and len(rows) < 1000):
                break
        else:
            raise ValueError("Cursor usage exceeded the page limit")
        usage = engine._normalize_cursor_usage_events(events)
        days = usage["days"]
        for day, counts in requests.items():
            row = days.setdefault(day, {})
            for field, amount in counts.items():
                row[field] = row.get(field, 0) + amount
        usage = engine._provider_usage_from_days(days)
        reading = {"available": False, "usage": usage, "updated": int(now.timestamp())}
        engine._save_provider_quota_cache("cursor", marker, reading, cache_unavailable=True)
        return reading
    except Exception:
        engine._save_provider_quota_attempt("cursor", marker)
        return same_day_cursor_fallback(engine, marker, now)


def same_day_cursor_fallback(engine, marker, now):
    fallback = engine._cached_provider_quota("cursor", marker, 24 * 3600, stale=True)
    return fallback if fallback and datetime.fromtimestamp(fallback.get("updated", 0)).date() == now.date() else {}


def connected(engine, values, result, ledger, errors):
    global network_enabled
    engine._LUMA_OPTIONS = values
    cursor_admin = values.get("cursor_admin_api_key") and values.get("cursor_member_email")
    cursor_fields = ("cursor_admin_api_key", "cursor_member_email") if cursor_admin else ("cursor_cookie",)
    inputs = (
        ("cursor", cursor_fields, lambda: cursor_team_usage(engine, values["cursor_admin_api_key"], values["cursor_member_email"])
         if cursor_admin else engine.fetch_cursor_quota(engine._cursor_cookie_session(values["cursor_cookie"]))),
        ("zed", ("zed_user_id", "zed_access_token"), engine.fetch_zed_quota),
        ("sub2api", ("sub2api_base_url", "sub2api_api_key"), engine.fetch_sub2api_quota),
        ("zai", ("zai_api_key",), engine.fetch_zai_quota),
        ("qwenwork", ("qwenwork_quota_enabled",), engine.scan_qwenwork_quota),
        ("minimax", ("minimax_api_key",), engine.fetch_minimax_quota),
    )
    original_request = engine._provider_json_request
    hosts = {
        "cursor": {"cursor.com", "www.cursor.com", "api.cursor.com"}, "zed": {"cloud.zed.dev"},
        "zai": {"api.z.ai", "open.bigmodel.cn", "www.bigmodel.cn"},
        "minimax": {"api.minimax.io", "www.minimax.io", "www.minimaxi.com", "www.minimax.cn"},
    }
    sub2api = urlsplit(values.get("sub2api_base_url", ""))
    if sub2api.scheme == "https" and sub2api.hostname and not sub2api.username and not sub2api.password:
        hosts["sub2api"] = {sub2api.hostname}
    for tool, required, fetch in inputs:
        if not all(values.get(key) for key in required):
            continue
        if tool == "qwenwork" and not Path(engine.QWENWORK_MCP_CONFIG).is_file():
            continue

        def request(url, *args, **kwargs):
            parsed = urlsplit(url)
            if parsed.scheme != "https" or parsed.hostname not in hosts.get(tool, set()) or parsed.username or parsed.password:
                raise PermissionError("Quota endpoint is outside the configured provider")
            return original_request(url, *args, **kwargs)

        try:
            engine._provider_json_request = request
            network_enabled = True
            reading = fetch()
            if not isinstance(reading, dict) or not reading:
                errors[tool] = "unavailable"
                continue
            if tool == "minimax":
                result.setdefault(tool, {})["quota"] = quota_fields(reading)
            else:
                result[tool] = provider(reading)
            usage = reading.get("usage")
            if isinstance(usage, dict):
                ledger[tool] = day_rows(usage.get("days"))
        except Exception:
            errors[tool] = "unavailable"
        finally:
            network_enabled = False
            engine._provider_json_request = original_request


def publish(snapshot):
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=STATE, delete=False) as handle:
        stage = Path(handle.name)
        try:
            json.dump(snapshot, handle, separators=(",", ":"), ensure_ascii=False, allow_nan=False)
            handle.flush()
            os.fsync(handle.fileno())
            os.replace(stage, STATE / "projection-v1.json")
        finally:
            if stage.exists():
                stage.unlink()


def main():
    options = connection_values()
    STATE.mkdir(mode=0o700, parents=True, exist_ok=True)
    tempfile.tempdir = str(STATE)
    sys.addaudithook(audit)
    errors = {}
    main = make_engine(STATE / "local", "local")
    raw = main.compute(local_only=True)
    result = {key: provider(value) for key, value in raw.items() if key in LOCAL and isinstance(value, dict)}
    ledger = {key: day_rows(value, main._kimicode_priced_day if key == "kimicode" else None)
              for key, value in main._load_ledger().get("tools", {}).items()
              if key in LOCAL or key in {"qoder_ide", "codex"}}
    codex = raw["codex"]
    if "codex" not in raw.get("_errors", {}):
        result["codex"] = provider(codex)
        result["codex_reserve"] = {
            "ranges": {period: usage_row(value) for period, value in codex.get("reserve_ranges", {}).items() if period in PERIODS},
            "reserve_quota": quota_fields(codex.get("reserve_quota")),
        }
    errors.update({("qoder" if key == "qoder_ide" else key): "unavailable" for key in raw.get("_errors", {})
                   if key in LOCAL or key == "qoder_ide"})
    if "codex" in raw.get("_errors", {}):
        errors["codex_reserve"] = "unavailable"
    try:
        devin = main.fetch_devin_quota()
        if isinstance(devin, dict):
            result.setdefault("devin", {})["quota"] = quota_fields(devin)
    except Exception:
        errors["devin"] = "quota_unavailable"
    try:
        anti = make_engine(STATE / "antigravity", "antigravity")
        collected = anti.compute(local_only=True)
        if "gemini" in collected.get("_errors", {}):
            errors["antigravity"] = "unavailable"
        result["antigravity"] = provider(collected["gemini"])
        ledger["antigravity"] = day_rows(anti._load_ledger().get("tools", {}).get("gemini", {}))
    except Exception:
        errors["antigravity"] = "unavailable"
    connected(main, options, result, ledger, errors)
    publish({"version": 1, "captured": time.time(), "usage": result, "ledger": {"tools": ledger}, "errors": errors})


if __name__ == "__main__":
    main()
