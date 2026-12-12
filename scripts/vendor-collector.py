#!/usr/bin/env python3
"""Extract the pinned usage reader and its data-format dependencies."""

import ast
from pathlib import Path
import subprocess
import sys

REVISION = "efce938073467f3fec10393ed31e7327fd25ae12"
ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "Resources" / "Collector"


def git_blob(root, path):
    return subprocess.check_output(["git", "-C", root, "show", f"{REVISION}:{path}"])


def replace_function(source, name, replacement):
    node = next(n for n in ast.parse(source).body if isinstance(n, ast.FunctionDef) and n.name == name)
    lines = source.splitlines(keepends=True)
    start = min([node.lineno] + [deco.lineno for deco in node.decorator_list])
    return "".join(lines[:start - 1]) + replacement + "\n" + "".join(lines[node.end_lineno:])


def bound_names(node):
    if isinstance(node, (ast.FunctionDef, ast.ClassDef)):
        return {node.name}
    if isinstance(node, (ast.Import, ast.ImportFrom)):
        return {alias.asname or alias.name.split(".")[0] for alias in node.names}
    return {name.id for name in ast.walk(node) if isinstance(name, ast.Name) and isinstance(name.ctx, ast.Store)}


def extract(source, roots):
    nodes = [n for n in ast.parse(source).body if not (
        isinstance(n, ast.If) and ast.unparse(n.test) == "__name__ == '__main__'"
    )]
    required = set(roots)
    chosen = set()
    while True:
        new = {index for index, node in enumerate(nodes) if index not in chosen and bound_names(node) & required}
        if not new:
            break
        chosen.update(new)
        for index in new:
            required.update(n.id for n in ast.walk(nodes[index]) if isinstance(n, ast.Name) and isinstance(n.ctx, ast.Load))
    lines = source.splitlines(keepends=True)
    return "\n".join("".join(lines[min([node.lineno] + [d.lineno for d in getattr(node, "decorator_list", [])]) - 1:node.end_lineno])
                     for index, node in enumerate(nodes) if index in chosen)


def main():
    upstream = sys.argv[1]
    source = git_blob(upstream, "usage.30s.py").decode()
    source = source.replace('HOME = os.path.expanduser("~")', 'HOME = os.path.expanduser("~")\n_LUMA_STATE = os.environ["LUMA_COLLECTOR_STATE"]')
    source = source.replace('os.path.join(HOME, ".tokei", ', 'os.path.join(_LUMA_STATE, ')
    source = source.replace('os.path.join(HOME, ".tokei")', '_LUMA_STATE')
    source = source.replace('HOME, ".tokei", "cache"', '_LUMA_STATE, "cache"')
    start = source.index("    if local_only:\n", source.index("def compute("))
    end = source.index("    result = {", start)
    source = source[:start] + """    plan, qwenwork_quota = {}, {}
    grok_quota = (_scan_grok_billing_from_log() or {}) if gk else {}
    kimi_plan = kimi_updated = None
    kimi_quota = _kimi_quota_values(None)
    provider_quotas = {name: {} for name in (
        "zed", "sub2api", "zai", "antigravity", "devin", "minimax", "cursor", "grok_bot", "opencode_go")}
    codex_reset_cards = {}

""" + source[end:]
    source = source.replace("scan_codex(bounds, cache, local_only=local_only)", "scan_codex(bounds, cache, local_only=True)")
    source = source.replace("    _record_local_quota_readings(result)\n", "")
    source = source.replace("    session = session or _cursor_session()\n", "")
    source = source.replace('"Tokei/1.0"', '"Luma/1.0"')
    source = source.replace('"User-Agent": "Tokei"', '"User-Agent": "Luma"')
    source = replace_function(source, "_tokei_config", "def _tokei_config():\n    return _LUMA_OPTIONS")
    source = replace_function(source, "_provider_config_string", """def _provider_config_string(env_key, config_key):
    value = _LUMA_OPTIONS.get(config_key)
    return value.strip() if isinstance(value, str) and value.strip() else None""")
    source = replace_function(source, "fetch_codex_live_limits", "def fetch_codex_live_limits():\n    return None")
    start = source.index("    # 默认关闭，需在 config.json 中显式启用", source.index("def scan_qoder_ide("))
    end = source.index('    ledger_touch("qoder_ide")', start)
    source = source[:start] + source[end:]
    start = source.index("def _normalize_sub2api_quota(")
    end = source.index("def fetch_sub2api_quota(", start)
    sub2api = source[start:end]
    sub2api = sub2api.replace(
        '    return {\n        "available": bool(windows or details or plan_name),',
        '''    ranges = {}
    today = usage.get("today")
    if isinstance(today, dict):
        requests = _provider_integer(today.get("requests"))
        tokens = _provider_integer(today.get("total_tokens"))
        cost = _provider_number(today.get("actual_cost"))
        ranges["today"] = {key: value for key, value in (
            ("requests", requests), ("tokens", tokens), ("cost", cost if unit.upper() == "USD" else None))
            if value is not None}
    return {
        "available": bool(windows or details or plan_name),
        "ranges": ranges,
        "balance_usd": balance if unit.upper() == "USD" else None,''',
    )
    source = source[:start] + sub2api + source[end:]
    source = source.replace('_LUMA_STATE = os.environ["LUMA_COLLECTOR_STATE"]',
                            '_LUMA_STATE = os.environ["LUMA_COLLECTOR_STATE"]\n_LUMA_OPTIONS = {}')
    result = extract(source, [
        "compute", "_load_ledger", "_gemini_session_files", "_safe_scan", "fetch_devin_quota",
        "scan_qwenwork_quota", "fetch_zed_quota", "fetch_zai_quota", "fetch_sub2api_quota",
        "_cursor_cookie_session", "fetch_cursor_quota", "fetch_minimax_quota",
    ])
    OUTPUT.mkdir(exist_ok=True)
    (OUTPUT / "usage_engine.py").write_text(
        f"# Imported from cclank/tokei revision {REVISION} (MIT).\n"
        "# Generated by scripts/vendor-collector.py. See ThirdParty.txt.\n\n" + result
    )
    for path in ("pricing.json", "pricing_overrides.json"):
        (OUTPUT / path).write_bytes(git_blob(upstream, path))


if __name__ == "__main__":
    main()
