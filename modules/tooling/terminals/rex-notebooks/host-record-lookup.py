"""Find the live marimo hosts-v1 discovery record listening on a loopback port.

Invoked on a Rex host by host-record.lua (`rex do marimo_host_record port=N`).
Validates directory/file ownership, private mode, loopback URL, and process
liveness using the same rules as marimo._server.host.record.discover_hosts.
"""

from __future__ import annotations

import json
import os
import stat
import sys
from datetime import datetime
from ipaddress import ip_address
from pathlib import Path
from urllib.parse import urlsplit

import psutil


def marimo_hosts_dir() -> Path:
    xdg = os.environ.get("XDG_STATE_HOME", "").strip()
    base = Path(xdg) if xdg else Path.home() / ".local" / "state"
    return base / "marimo" / "hosts-v1"


def is_private(info: os.stat_result) -> bool:
    return info.st_uid == os.getuid() and (info.st_mode & 0o077) == 0


def open_record(path: str, flags: int) -> int:
    flags |= getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)
    return os.open(path, flags)


def parse_live_started_at(process: object) -> float | None:
    if not isinstance(process, dict):
        return None
    pid = process.get("pid")
    started_raw = process.get("started_at")
    if isinstance(pid, bool) or not isinstance(pid, int) or pid <= 0:
        return None
    if not isinstance(started_raw, str):
        return None
    try:
        started_at = datetime.fromisoformat(started_raw)
    except ValueError:
        return None
    if started_at.tzinfo is None:
        return None
    try:
        proc = psutil.Process(pid)
        if proc.status() in (psutil.STATUS_ZOMBIE, psutil.STATUS_DEAD):
            return None
        delta = proc.create_time() - started_at.timestamp()
        if abs(delta) < 1 and proc.is_running():
            return started_at.timestamp()
    except (OSError, ValueError, OverflowError, psutil.Error):
        return None
    return None


def find_record(target_port: int) -> dict[str, object]:
    directory = marimo_hosts_dir()
    try:
        original = directory.lstat()
        if not stat.S_ISDIR(original.st_mode) or not is_private(original):
            return {"found": False}
        paths = sorted(directory.glob("*.json"))
    except OSError:
        return {"found": False}

    best: tuple[float, dict[str, object]] | None = None
    for path in paths:
        try:
            with open(path, "rb", opener=open_record) as fh:
                info = os.fstat(fh.fileno())
                if not stat.S_ISREG(info.st_mode) or not is_private(info):
                    continue
                raw = fh.read(65537)
                if len(raw) > 65536:
                    continue
                record = json.loads(raw)
            if not isinstance(record, dict) or record.get("version") != 1:
                continue
            url_str = record.get("url")
            token = record.get("token")
            name = record.get("name", "marimo")
            if not isinstance(url_str, str) or not isinstance(token, str) or not token:
                continue
            if not isinstance(name, str) or not name:
                name = "marimo"
            if any(c.isspace() or c == "\\" for c in url_str):
                continue
            parsed = urlsplit(url_str)
            if (
                parsed.scheme != "http"
                or parsed.hostname is None
                or not ip_address(parsed.hostname).is_loopback
                or parsed.username is not None
                or parsed.password is not None
                or parsed.query
                or parsed.fragment
                or parsed.port != target_port
            ):
                continue
            started_ts = parse_live_started_at(record.get("process"))
            if started_ts is None:
                continue
            current = directory.lstat()
            if not (is_private(current) and os.path.samestat(original, current)):
                return {"found": False}
            entry = path.lstat()
            if not (os.path.samestat(info, entry) and is_private(entry)):
                continue
            candidate = {
                "found": True,
                "url": url_str,
                "token": token,
                "name": name,
            }
            if best is None or started_ts > best[0]:
                best = (started_ts, candidate)
        except (OSError, ValueError, TypeError, RecursionError):
            continue

    return best[1] if best is not None else {"found": False}


def main() -> int:
    if len(sys.argv) != 2:
        print(json.dumps({"found": False}))
        return 0
    try:
        port = int(sys.argv[1])
    except ValueError:
        print(json.dumps({"found": False}))
        return 0
    if not (1 <= port <= 65535):
        print(json.dumps({"found": False}))
        return 0
    print(json.dumps(find_record(port)))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
