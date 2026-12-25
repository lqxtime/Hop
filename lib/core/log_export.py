#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Render hop session logs as JSON, standalone HTML, or redacted text."""

import html
import json
import os
import re
import sys
from datetime import datetime, timezone
from typing import Dict, List, Optional, Tuple

_THIS_DIR = os.path.dirname(os.path.abspath(__file__))
if _THIS_DIR not in sys.path:
    sys.path.insert(0, _THIS_DIR)
import record_text  # noqa: E402

SECRET_LINE_RE = re.compile(
    r"(?im)^(\s*(?:export\s+)?(?:password|passwd|passphrase|token|secret|"
    r"api[_-]?key|access[_-]?key|auth[_-]?token|authorization)\s*[:=]\s*)(.+)$"
)
BEARER_RE = re.compile(r"(?i)(\bbearer\s+)[A-Za-z0-9._~+/=-]+")
URL_PASSWORD_RE = re.compile(r"(https?://[^/\s:@]+:)[^@\s/]+@")
PRIVATE_KEY_RE = re.compile(
    r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----.*?-----END [A-Z0-9 ]*PRIVATE KEY-----",
    re.DOTALL,
)


def redact_text(text: str) -> str:
    """Mask common secret patterns in plain text (best effort)."""
    text = PRIVATE_KEY_RE.sub("[REDACTED PRIVATE KEY]", text)
    text = SECRET_LINE_RE.sub(r"\1[REDACTED]", text)
    text = BEARER_RE.sub(r"\1[REDACTED]", text)
    text = URL_PASSWORD_RE.sub(r"\1[REDACTED]@", text)
    return text


def parse_connection_log(path: str) -> Dict[str, str]:
    """Read key=value metadata from a hop connection.log file."""
    values: Dict[str, str] = {}
    with open(path, "r", encoding="utf-8", errors="replace") as handle:
        for raw in handle:
            line = raw.rstrip("\r\n")
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, value = line.split("=", 1)
            values[key] = value
    return values


def load_log(records_dir: str, log_id: str) -> Dict[str, object]:
    """Load one log directory into a structured record."""
    if not re.fullmatch(r"[A-Za-z0-9._-]+", log_id):
        raise ValueError(f"Invalid log id: {log_id}")
    directory = os.path.join(records_dir, log_id)
    connection_path = os.path.join(directory, "connection.log")
    terminal_path = os.path.join(directory, "terminal.log")
    if not os.path.isfile(connection_path):
        raise ValueError(f"Recording is missing connection.log: {directory}")
    values = parse_connection_log(connection_path)
    for required in ("name", "target", "started_local", "started_epoch"):
        if not values.get(required):
            raise ValueError(
                f"Connection log is missing required field {required}: {connection_path}"
            )
    exit_raw = values.get("exit_code", "")
    duration_raw = values.get("duration_seconds", "")
    exit_code: Optional[int] = None
    duration: Optional[int] = None
    if exit_raw:
        if not exit_raw.isdigit():
            raise ValueError(f"Connection log has invalid exit_code: {connection_path}")
        exit_code = int(exit_raw)
    if duration_raw:
        if not duration_raw.isdigit():
            raise ValueError(
                f"Connection log has invalid duration_seconds: {connection_path}"
            )
        duration = int(duration_raw)
    if exit_code is not None and (not values.get("ended_local") or duration is None):
        raise ValueError(f"Connection log has incomplete end fields: {connection_path}")

    terminal_lines: List[str] = []
    if os.path.isfile(terminal_path):
        with open(terminal_path, "r", encoding="utf-8", errors="replace") as handle:
            raw_terminal = handle.read()
        terminal_lines = record_text.render(raw_terminal, 0)
    return {
        "id": log_id,
        "name": values["name"],
        "target": values["target"],
        "started_at": values.get("started_at", ""),
        "started_local": values["started_local"],
        "started_epoch": int(values["started_epoch"]),
        "ended_at": values.get("ended_at", ""),
        "ended_local": values.get("ended_local", ""),
        "duration_seconds": duration,
        "exit_code": exit_code,
        "complete": exit_code is not None,
        "terminal_lines": terminal_lines,
    }


def log_to_json(entry: Dict[str, object], include_terminal: bool, redact: bool) -> Dict[str, object]:
    """Build the JSON representation for one log."""
    result: Dict[str, object] = {
        "id": entry["id"],
        "name": entry["name"],
        "target": entry["target"],
        "started_at": entry["started_at"],
        "started_local": entry["started_local"],
        "started_epoch": entry["started_epoch"],
        "ended_at": entry["ended_at"],
        "ended_local": entry["ended_local"],
        "duration_seconds": entry["duration_seconds"],
        "exit_code": entry["exit_code"],
        "complete": entry["complete"],
        "redacted": bool(redact),
    }
    if include_terminal:
        terminal = "\n".join(entry["terminal_lines"])  # type: ignore[arg-type]
        if redact:
            terminal = redact_text(terminal)
        result["terminal"] = terminal
    return result


def status_label(entry: Dict[str, object]) -> Tuple[str, str]:
    """Return (label, css class) for a log's completion state."""
    if not entry["complete"]:
        return "incomplete", "incomplete"
    if entry["exit_code"] == 0:
        return "exit 0", "ok"
    return f"exit {entry['exit_code']}", "failed"


def format_duration(seconds: Optional[int]) -> str:
    """Format duration seconds as a compact human string."""
    if seconds is None:
        return "-"
    if seconds < 60:
        return f"{seconds}s"
    if seconds < 3600:
        return f"{seconds // 60}m {seconds % 60}s"
    return f"{seconds // 3600}h {(seconds % 3600) // 60}m"


def render_html(entries: List[Dict[str, object]], redact: bool) -> str:
    """Render a self-contained searchable HTML report."""
    generated = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    cards: List[str] = []
    for entry in entries:
        label, css = status_label(entry)
        terminal = "\n".join(entry["terminal_lines"])  # type: ignore[arg-type]
        if redact:
            terminal = redact_text(terminal)
        terminal_text = terminal if terminal else "(terminal transcript is empty)"
        search_blob = " ".join(
            [str(entry["name"]), str(entry["target"]), str(entry["id"]), terminal_text]
        ).lower()
        cards.append(
            "<article class=\"log\" data-search=\"{search}\">"
            "<header class=\"log-head\"><div><h2>{name}</h2>"
            "<p class=\"target\">{target}</p></div>"
            "<span class=\"badge {css}\">{label}</span></header>"
            "<dl class=\"meta\"><div><dt>Started</dt><dd>{started}</dd></div>"
            "<div><dt>Duration</dt><dd>{duration}</dd></div>"
            "<div><dt>Log ID</dt><dd><code>{log_id}</code></dd></div></dl>"
            "<pre>{terminal}</pre></article>".format(
                search=html.escape(search_blob, quote=True),
                name=html.escape(str(entry["name"])),
                target=html.escape(str(entry["target"])),
                css=css,
                label=html.escape(label),
                started=html.escape(str(entry["started_local"])),
                duration=html.escape(format_duration(entry["duration_seconds"])),
                log_id=html.escape(str(entry["id"])),
                terminal=html.escape(terminal_text),
            )
        )
    notice = (
        "<p class=\"notice\">Common secret patterns were redacted. Review the "
        "content before sharing.</p>"
        if redact
        else ""
    )
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'">
<title>hop session logs</title>
<style>
:root {{ color-scheme: light; --ink:#151a22; --muted:#5d6675; --line:#dce1e8; --bg:#f4f6f9; --card:#fff; --accent:#2563eb; --ok:#0f7a45; --bad:#b42318; --warn:#9a6700; }}
* {{ box-sizing:border-box; }}
body {{ margin:0; font:15px/1.55 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif; color:var(--ink); background:var(--bg); }}
header.top {{ padding:28px clamp(16px,4vw,48px) 16px; max-width:1180px; margin:0 auto; }}
h1 {{ margin:0 0 4px; font-size:26px; letter-spacing:-0.02em; }}
.sub {{ margin:0; color:var(--muted); }}
.searchbar {{ padding:0 clamp(16px,4vw,48px) 16px; max-width:1180px; margin:0 auto; }}
#search {{ width:100%; padding:11px 14px; border:1px solid var(--line); border-radius:10px; font:inherit; background:var(--card); }}
.notice {{ margin:0; padding:10px clamp(16px,4vw,48px); color:var(--warn); }}
main {{ max-width:1180px; margin:0 auto; padding:0 clamp(16px,4vw,48px) 48px; display:grid; gap:16px; }}
.log {{ background:var(--card); border:1px solid var(--line); border-radius:14px; padding:18px 20px; }}
.log-head {{ display:flex; justify-content:space-between; align-items:flex-start; gap:12px; }}
.log h2 {{ margin:0; font-size:18px; }}
.target {{ margin:2px 0 0; color:var(--muted); font-family:ui-monospace,SFMono-Regular,Menlo,monospace; font-size:13px; }}
.badge {{ padding:3px 9px; border-radius:999px; font-size:12px; font-weight:600; white-space:nowrap; }}
.badge.ok {{ background:#e8f6ee; color:var(--ok); }}
.badge.failed {{ background:#fdecea; color:var(--bad); }}
.badge.incomplete {{ background:#fff5d9; color:var(--warn); }}
.meta {{ display:flex; flex-wrap:wrap; gap:8px 24px; margin:14px 0; padding:10px 0; border-top:1px solid var(--line); border-bottom:1px solid var(--line); }}
.meta div {{ display:flex; gap:6px; }}
.meta dt {{ color:var(--muted); }}
.meta dd {{ margin:0; }}
pre {{ margin:0; padding:14px; background:#0f1720; color:#e6edf3; border-radius:10px; overflow:auto; max-height:460px; font:12.5px/1.5 ui-monospace,SFMono-Regular,Menlo,monospace; white-space:pre-wrap; word-break:break-word; }}
.empty {{ color:var(--muted); padding:24px; text-align:center; }}
</style>
</head>
<body>
<header class="top"><h1>hop session logs</h1>
<p class="sub">{len(entries)} log(s) · generated {html.escape(generated)}</p></header>
{notice}
<div class="searchbar"><input id="search" type="search" placeholder="Filter logs by server, target, id, or terminal text..." aria-label="Filter logs"></div>
<main id="logs">
{''.join(cards) if cards else '<p class="empty">No matching logs.</p>'}
</main>
<script>
(function () {{
  var input = document.getElementById('search');
  var cards = Array.prototype.slice.call(document.querySelectorAll('.log'));
  input.addEventListener('input', function () {{
    var q = input.value.trim().toLowerCase();
    cards.forEach(function (card) {{
      card.hidden = q !== '' && card.getAttribute('data-search').indexOf(q) === -1;
    }});
  }});
}})();
</script>
</body>
</html>
"""


def parse_args(argv: List[str]) -> Tuple[str, str, List[str], bool, bool, bool]:
    """Parse helper arguments: mode, records dir, ids, terminal, redact, include."""
    if not argv:
        raise ValueError("Usage: log_export.py <json|html|redact> ...")
    mode = argv[0]
    if mode == "redact":
        return mode, "", [], False, True, False
    if len(argv) < 2:
        raise ValueError(f"log_export.py {mode} requires records_dir and log ids")
    records_dir = argv[1]
    ids: List[str] = []
    include_terminal = False
    redact = False
    for arg in argv[2:]:
        if arg == "--":
            continue
        if arg == "--terminal":
            include_terminal = True
        elif arg == "--redact":
            redact = True
        elif arg.startswith("-"):
            raise ValueError(f"Unknown option: {arg}")
        else:
            ids.append(arg)
    return mode, records_dir, ids, include_terminal, redact, True


def main() -> int:
    """CLI entry point."""
    try:
        mode, records_dir, ids, include_terminal, redact, _ = parse_args(sys.argv[1:])
        if mode == "redact":
            sys.stdout.write(redact_text(sys.stdin.read()))
            return 0
        entries = [load_log(records_dir, log_id) for log_id in ids]
        if mode == "json":
            payload = [
                log_to_json(entry, include_terminal, redact) for entry in entries
            ]
            json.dump(payload, sys.stdout, ensure_ascii=False, indent=2)
            sys.stdout.write("\n")
            return 0
        if mode == "html":
            sys.stdout.write(render_html(entries, redact))
            return 0
        raise ValueError(f"Unknown mode: {mode}")
    except (OSError, ValueError) as exc:
        sys.stderr.write(f"log_export.py: {exc}\n")
        return 1


if __name__ == "__main__":
    sys.exit(main())
