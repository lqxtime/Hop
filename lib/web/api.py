#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Local API operations for the hop HTML console."""

import json
import os
import re
import subprocess
import tempfile
from typing import Any, Dict, List, Optional, Tuple

HOP_BIN = os.environ.get("HOP_WEB_HOP_BIN", "")
MAX_UPLOAD_BYTES = 128 * 1024 * 1024
MAX_DOWNLOAD_BYTES = 200 * 1024 * 1024
PROFILE_NAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
LOG_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
LS_LINE_RE = re.compile(
    r"^([dl-][rwxstST-]{9}[.+@]?)\s+\d+\s+\S+\s+\S+\s+(\d+)\s+"
    r"(\S+\s+\S+\s+\S+)\s+(.+)$"
)


class ApiError(Exception):
    """Structured API failure with an HTTP status."""

    def __init__(self, status: int, message: str) -> None:
        super().__init__(message)
        self.status = status
        self.message = message


def run_hop(args: List[str], timeout: int = 30) -> subprocess.CompletedProcess:
    """Run the hop CLI without a shell and return its captured result."""
    if not HOP_BIN or not os.path.isfile(HOP_BIN):
        raise ApiError(500, "hop web cannot locate the hop executable")
    env = os.environ.copy()
    env["NO_COLOR"] = "1"
    try:
        return subprocess.run(
            [HOP_BIN] + args,
            capture_output=True,
            text=True,
            errors="replace",
            timeout=timeout,
            env=env,
        )
    except subprocess.TimeoutExpired as exc:
        raise ApiError(504, f"hop {' '.join(args[:2])} timed out after {timeout}s") from exc
    except OSError as exc:
        raise ApiError(500, f"failed to run hop: {exc}") from exc


def run_hop_json(args: List[str], timeout: int = 30) -> Any:
    """Run hop and parse its JSON stdout, surfacing stderr on failure."""
    result = run_hop(args, timeout)
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()
        raise ApiError(502, detail or f"hop {' '.join(args[:2])} exited {result.returncode}")
    try:
        return json.loads(result.stdout)
    except json.JSONDecodeError as exc:
        raise ApiError(502, f"hop returned invalid JSON: {exc}") from exc


def validate_profile_name(name: Optional[str]) -> str:
    """Validate a saved profile name for use in CLI arguments."""
    if not name or not PROFILE_NAME_RE.fullmatch(name):
        raise ApiError(400, "invalid server name")
    return name


def validate_remote_path(path: str, allow_empty: bool) -> str:
    """Reject control characters and option-like paths for SFTP."""
    if not allow_empty and path == "":
        raise ApiError(400, "remote path is required")
    if len(path) > 4096 or any(ord(ch) < 32 or ord(ch) == 127 for ch in path):
        raise ApiError(400, "remote path contains control characters")
    if path.startswith("-"):
        raise ApiError(400, "remote path must not start with -")
    return path


def get_servers() -> List[Dict[str, Any]]:
    """Return saved profiles with cached status."""
    data = run_hop_json(["list", "--json"], timeout=30)
    if not isinstance(data, list):
        raise ApiError(502, "hop list --json returned an unexpected shape")
    return data


def get_trust() -> List[Dict[str, Any]]:
    """Return host-key trust status for all profiles."""
    data = run_hop_json(["trust", "list", "--json"], timeout=30)
    if not isinstance(data, list):
        raise ApiError(502, "hop trust list --json returned an unexpected shape")
    return data


def get_logs(limit: int) -> List[Dict[str, Any]]:
    """Return recent session log metadata."""
    limit = max(1, min(limit, 200))
    data = run_hop_json(["logs", "list", "--json", "--limit", str(limit)], timeout=30)
    if not isinstance(data, list):
        raise ApiError(502, "hop logs list --json returned an unexpected shape")
    return data


def get_log(log_id: str, redact: bool) -> Dict[str, Any]:
    """Return one rendered session log."""
    if not LOG_ID_RE.fullmatch(log_id):
        raise ApiError(400, "invalid log id")
    args = ["logs", "show", log_id, "--json"]
    if redact:
        args.append("--redact")
    data = run_hop_json(args, timeout=30)
    if not isinstance(data, list) or not data:
        raise ApiError(404, "log not found")
    return data[0]


def parse_sftp_ls(output: str) -> List[Dict[str, Any]]:
    """Parse sftp ls -l output into directory entries."""
    entries: List[Dict[str, Any]] = []
    unmatched: List[str] = []
    for raw in output.splitlines():
        line = raw.rstrip("\r")
        if not line.strip():
            continue
        match = LS_LINE_RE.match(line)
        if not match:
            if not line.startswith(("Connected to ", "sftp>", "Warning:")):
                unmatched.append(line)
            continue
        perms, size, modified, name = match.groups()
        if name in (".", ".."):
            continue
        if perms.startswith("d"):
            kind = "dir"
        elif perms.startswith("-"):
            kind = "file"
        elif perms.startswith("l"):
            kind = "link"
        else:
            kind = "other"
        entries.append(
            {
                "name": name,
                "kind": kind,
                "size": int(size),
                "permissions": perms,
                "modified": " ".join(modified.split()),
            }
        )
    if not entries and unmatched:
        detail = "; ".join(unmatched[:3])[:400]
        raise ApiError(502, f"could not parse SFTP listing: {detail}")
    entries.sort(key=lambda item: (0 if item["kind"] == "dir" else 1, item["name"].lower()))
    return entries


def sftp_list(server: Optional[str], path: str) -> Dict[str, Any]:
    """List a remote directory using the batch SFTP command."""
    name = validate_profile_name(server)
    validate_remote_path(path, True)
    args = ["sftp", name, "ls"]
    if path:
        args.append(path)
    result = run_hop(args, timeout=45)
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()
        raise ApiError(502, detail or f"sftp ls exited {result.returncode}")
    entries = parse_sftp_ls(result.stdout)
    return {"server": name, "path": path, "entries": entries}


def join_remote_path(directory: str, name: str) -> str:
    """Join a remote directory and a single file name."""
    if not directory:
        return name
    if directory.endswith("/"):
        return directory + name
    return directory + "/" + name


def validate_upload_name(name: Optional[str]) -> str:
    """Validate a single uploaded file name."""
    if not name or name in (".", "..") or "/" in name or "\\" in name:
        raise ApiError(400, "invalid file name")
    if any(ord(ch) < 32 or ord(ch) == 127 for ch in name):
        raise ApiError(400, "file name contains control characters")
    if name.startswith("-"):
        raise ApiError(400, "file name must not start with -")
    return name


def sftp_download(server: Optional[str], path: str) -> Tuple[bytes, str]:
    """Download one remote file into memory with a bounded size."""
    name = validate_profile_name(server)
    validate_remote_path(path, False)
    with tempfile.TemporaryDirectory(prefix="hop-web-dl-") as work:
        local = os.path.join(work, "download.bin")
        result = run_hop(["sftp", name, "get", path, local], timeout=120)
        if result.returncode != 0:
            detail = (result.stderr or result.stdout).strip()
            raise ApiError(502, detail or f"sftp get exited {result.returncode}")
        if not os.path.isfile(local):
            raise ApiError(502, "sftp get reported success but produced no file")
        size = os.path.getsize(local)
        if size > MAX_DOWNLOAD_BYTES:
            raise ApiError(413, f"file is too large for the web console ({size} bytes > {MAX_DOWNLOAD_BYTES})")
        with open(local, "rb") as handle:
            data = handle.read()
    filename = path.rstrip("/").rsplit("/", 1)[-1] or "download"
    return data, filename


def sftp_upload(server: Optional[str], directory: str, name: Optional[str], data: bytes) -> Dict[str, Any]:
    """Upload bytes to a remote directory using the batch SFTP command."""
    profile = validate_profile_name(server)
    validate_remote_path(directory, True)
    filename = validate_upload_name(name)
    remote_path = join_remote_path(directory, filename)
    validate_remote_path(remote_path, False)
    with tempfile.TemporaryDirectory(prefix="hop-web-ul-") as work:
        local = os.path.join(work, filename)
        with open(local, "wb") as handle:
            handle.write(data)
        result = run_hop(["sftp", profile, "put", local, remote_path], timeout=180)
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()
        raise ApiError(502, detail or f"sftp put exited {result.returncode}")
    return {"ok": True, "server": profile, "path": remote_path, "bytes": len(data)}


def error_payload(message: str) -> Dict[str, str]:
    """Return the JSON error body."""
    return {"error": message}
