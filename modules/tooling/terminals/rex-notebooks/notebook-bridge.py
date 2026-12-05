"""Bridge a forwarded remote marimo edit server into local hosts-v1 discovery.

Runs `rex -S HOST forward open ... --url-only URL`, binds a local loopback
proxy port in front of that forward, publishes a local marimo `hosts-v1`
record pointing at the proxy, and prints the browser URL on the proxy port.

Why the proxy is required: marimo's HostApiMiddleware rejects `/api/marimo/v1`
requests unless the `Host` header matches the remote server's bound port, while
the browser editor's WebSocketOriginMiddleware requires `Host` to match the
browser's `Origin` (`localhost:<bridge_port>`). This proxy rewrites `Host` to
the remote server's netloc only for host-protocol API requests, leaving browser
editor requests (including editor WebSockets) untouched, and streams SSE and
WebSocket connections without buffering.
"""

from __future__ import annotations

import argparse
import asyncio
import atexit
import json
import os
import re
import signal
import sys
import tempfile
from contextlib import suppress
from datetime import UTC, datetime
from ipaddress import ip_address
from pathlib import Path
from urllib.parse import urlsplit, urlunsplit
from uuid import uuid4

import psutil

URL_LINE_RE = re.compile(r"^https?://\S+$")
MAX_HEAD_BYTES = 128 * 1024
COPY_CHUNK = 65536


def marimo_hosts_dir() -> Path:
    xdg = os.environ.get("XDG_STATE_HOME", "").strip()
    base = Path(xdg) if xdg else Path.home() / ".local" / "state"
    return base / "marimo" / "hosts-v1"


def read_and_unlink_host_file(path: Path) -> dict[str, str]:
    try:
        raw = path.read_bytes()
    finally:
        with suppress(OSError):
            path.unlink()
    data = json.loads(raw)
    if not isinstance(data, dict):
        raise ValueError("host file must contain a JSON object")
    url = data.get("url")
    token = data.get("token")
    name = data.get("name") or "marimo"
    if not isinstance(url, str) or not isinstance(token, str) or not token:
        raise ValueError("host file missing url or token")
    if not isinstance(name, str):
        name = "marimo"
    parsed = urlsplit(url)
    if (
        parsed.scheme != "http"
        or parsed.hostname is None
        or not ip_address(parsed.hostname).is_loopback
        or parsed.port is None
        or parsed.port == 0
    ):
        raise ValueError(f"invalid remote host url: {url!r}")
    return {"url": url, "token": token, "name": name}


class HostRecordFile:
    def __init__(self, *, url: str, token: str, name: str) -> None:
        self._url = url
        self._token = token
        self._name = name
        self._path: Path | None = None

    def write(self) -> Path:
        directory = marimo_hosts_dir()
        directory.mkdir(parents=True, mode=0o700, exist_ok=True)
        os.chmod(directory, 0o700)

        pid = os.getpid()
        started_at = datetime.fromtimestamp(
            psutil.Process(pid).create_time(), tz=UTC
        ).isoformat()
        payload = json.dumps(
            {
                "version": 1,
                "process": {
                    "pid": pid,
                    "started_at": started_at,
                },
                "name": self._name,
                "url": self._url,
                "token": self._token,
            },
            indent=2,
        ).encode("utf-8")

        target = directory / f"{uuid4()}.json"
        fd, tmp_path = tempfile.mkstemp(dir=str(directory), suffix=".tmp")
        try:
            try:
                os.write(fd, payload)
            finally:
                os.close(fd)
            os.chmod(tmp_path, 0o600)
            os.replace(tmp_path, target)
        except Exception:
            with suppress(OSError):
                os.unlink(tmp_path)
            raise

        self._path = target
        atexit.register(self.remove)
        return target

    def remove(self) -> None:
        path = self._path
        if path is None:
            return
        self._path = None
        with suppress(OSError):
            path.unlink()


def rewrite_request_head(
    head: bytes,
    *,
    api_path: str,
    remote_netloc: bytes,
) -> bytes:
    lines = head.split(b"\r\n")
    if not lines:
        return head
    request_line = lines[0]
    parts = request_line.split(b" ", 2)
    if len(parts) < 2:
        return head
    target = parts[1].decode("latin-1", errors="replace")
    raw_path = urlsplit(target).path
    is_host_api_path = raw_path == api_path or raw_path.startswith(api_path + "/")

    header_lines = lines[1:]
    has_authorization = False
    has_origin = False
    has_cookie = False
    is_upgrade = False

    for line in header_lines:
        colon = line.find(b":")
        if colon <= 0:
            continue
        name = line[:colon].strip().lower()
        if name == b"authorization":
            has_authorization = True
        elif name == b"origin":
            has_origin = True
        elif name == b"cookie":
            has_cookie = True
        elif name == b"upgrade":
            is_upgrade = True

    rewrite_host = is_host_api_path and (
        has_authorization or (not has_origin and not has_cookie)
    )

    out_lines = [request_line]
    for line in header_lines:
        colon = line.find(b":")
        if colon > 0:
            name = line[:colon].strip().lower()
            if rewrite_host and name == b"host":
                continue
            if not is_upgrade and name in (
                b"connection",
                b"keep-alive",
                b"proxy-connection",
            ):
                continue
        out_lines.append(line)

    if rewrite_host:
        out_lines.append(b"Host: " + remote_netloc)
    if not is_upgrade:
        out_lines.append(b"Connection: close")

    return b"\r\n".join(out_lines) + b"\r\n\r\n"


async def copy_stream(
    reader: asyncio.StreamReader,
    writer: asyncio.StreamWriter,
    *,
    half_close: bool,
) -> None:
    while True:
        chunk = await reader.read(COPY_CHUNK)
        if not chunk:
            if half_close:
                with suppress(OSError, NotImplementedError):
                    writer.write_eof()
            return
        writer.write(chunk)
        await writer.drain()


async def close_writer(writer: asyncio.StreamWriter) -> None:
    with suppress(OSError):
        writer.close()
        await writer.wait_closed()


async def handle_client(
    client_reader: asyncio.StreamReader,
    client_writer: asyncio.StreamWriter,
    *,
    upstream_host: str,
    upstream_port: int,
    api_path: str,
    remote_netloc: bytes,
) -> None:
    upstream_writer: asyncio.StreamWriter | None = None
    try:
        try:
            raw_head = await client_reader.readuntil(b"\r\n\r\n")
        except (asyncio.IncompleteReadError, asyncio.LimitOverrunError, OSError):
            return
        if len(raw_head) > MAX_HEAD_BYTES:
            client_writer.write(
                b"HTTP/1.1 431 Request Header Fields Too Large\r\n"
                b"Connection: close\r\nContent-Length: 0\r\n\r\n"
            )
            with suppress(OSError):
                await client_writer.drain()
            return

        rewritten = rewrite_request_head(
            raw_head[:-4],
            api_path=api_path,
            remote_netloc=remote_netloc,
        )

        try:
            upstream_reader, upstream_writer = await asyncio.open_connection(
                upstream_host, upstream_port
            )
        except OSError:
            client_writer.write(
                b"HTTP/1.1 502 Bad Gateway\r\n"
                b"Connection: close\r\nContent-Length: 0\r\n\r\n"
            )
            with suppress(OSError):
                await client_writer.drain()
            return

        upstream_writer.write(rewritten)
        await upstream_writer.drain()

        c2u = asyncio.create_task(
            copy_stream(client_reader, upstream_writer, half_close=True)
        )
        u2c = asyncio.create_task(
            copy_stream(upstream_reader, client_writer, half_close=False)
        )
        done, pending = await asyncio.wait(
            {c2u, u2c}, return_when=asyncio.FIRST_COMPLETED
        )

        if u2c in done:
            # Upstream finished the response; stop reading from the client.
            c2u.cancel()
            with suppress(asyncio.CancelledError, OSError):
                await c2u
            with suppress(OSError):
                await u2c
        else:
            # Client closed or errored first. If it errored, abort upstream;
            # on clean EOF, half-close was already forwarded so let upstream
            # finish draining its response.
            client_err = c2u.exception()
            if client_err is not None:
                u2c.cancel()
                with suppress(asyncio.CancelledError, OSError):
                    await u2c
            else:
                with suppress(OSError):
                    await u2c
    except (OSError, asyncio.CancelledError):
        pass
    finally:
        if upstream_writer is not None:
            await close_writer(upstream_writer)
        await close_writer(client_writer)


async def drain_stdout(stream: asyncio.StreamReader) -> None:
    try:
        while await stream.readline():
            pass
    except OSError:
        pass


async def run_bridge(
    host_info: dict[str, str],
    host_label: str,
    forward_cmd: list[str],
) -> int:
    remote = urlsplit(host_info["url"])
    remote_netloc = remote.netloc.encode("ascii")
    api_path = remote.path.rstrip("/") or "/api/marimo/v1"

    child = await asyncio.create_subprocess_exec(
        *forward_cmd,
        stdout=asyncio.subprocess.PIPE,
        start_new_session=True,
    )
    assert child.stdout is not None

    stop_event = asyncio.Event()
    loop = asyncio.get_running_loop()

    def request_stop() -> None:
        stop_event.set()

    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        with suppress(NotImplementedError):
            loop.add_signal_handler(sig, request_stop)

    record_file: HostRecordFile | None = None
    server: asyncio.AbstractServer | None = None
    drain_task: asyncio.Task[None] | None = None

    async def stop_child() -> None:
        if child.returncode is not None:
            return
        with suppress(ProcessLookupError, OSError):
            child.send_signal(signal.SIGINT)
        try:
            await asyncio.wait_for(child.wait(), timeout=3.0)
            return
        except TimeoutError:
            pass
        with suppress(ProcessLookupError, OSError):
            child.terminate()
        try:
            await asyncio.wait_for(child.wait(), timeout=2.0)
            return
        except TimeoutError:
            pass
        with suppress(ProcessLookupError, OSError):
            child.kill()
        with suppress(OSError):
            await child.wait()

    try:
        forwarded_url: str | None = None
        while not stop_event.is_set():
            read_task = asyncio.create_task(child.stdout.readline())
            stop_task = asyncio.create_task(stop_event.wait())
            done, _ = await asyncio.wait(
                {read_task, stop_task}, return_when=asyncio.FIRST_COMPLETED
            )
            if stop_task in done:
                read_task.cancel()
                with suppress(asyncio.CancelledError):
                    await read_task
                return 0
            stop_task.cancel()
            with suppress(asyncio.CancelledError):
                await stop_task

            raw_line = read_task.result()
            if not raw_line:
                break
            line = raw_line.decode("utf-8", errors="replace").strip()
            if URL_LINE_RE.match(line):
                forwarded_url = line
                break
            if line:
                print(line, file=sys.stderr, flush=True)

        if forwarded_url is None:
            rc = await child.wait()
            return rc if rc != 0 else 1

        fwd = urlsplit(forwarded_url)
        if fwd.port is None:
            print(
                f"notebook-bridge: forwarded URL has no port: {forwarded_url}",
                file=sys.stderr,
                flush=True,
            )
            return 1
        upstream_host = (
            "127.0.0.1" if fwd.hostname in (None, "localhost") else fwd.hostname
        )
        upstream_port = fwd.port

        server = await asyncio.start_server(
            lambda r, w: handle_client(
                r,
                w,
                upstream_host=upstream_host,
                upstream_port=upstream_port,
                api_path=api_path,
                remote_netloc=remote_netloc,
            ),
            host="127.0.0.1",
            port=0,
            limit=MAX_HEAD_BYTES,
        )
        bridge_port = server.sockets[0].getsockname()[1]

        record_name = f"{host_info['name']} ({host_label})"
        record_file = HostRecordFile(
            url=f"http://127.0.0.1:{bridge_port}{api_path}",
            token=host_info["token"],
            name=record_name,
        )
        record_file.write()

        bridged_url = urlunsplit(
            (
                fwd.scheme,
                f"localhost:{bridge_port}",
                fwd.path,
                fwd.query,
                fwd.fragment,
            )
        )
        print(bridged_url, flush=True)

        drain_task = asyncio.create_task(drain_stdout(child.stdout))
        child_wait = asyncio.create_task(child.wait())
        stop_wait = asyncio.create_task(stop_event.wait())
        done, pending = await asyncio.wait(
            {child_wait, stop_wait}, return_when=asyncio.FIRST_COMPLETED
        )
        for task in pending:
            task.cancel()
            with suppress(asyncio.CancelledError):
                await task

        if child_wait in done:
            return child_wait.result()
        return 0
    finally:
        if record_file is not None:
            record_file.remove()
        if server is not None:
            server.close()
            with suppress(OSError):
                await server.wait_closed()
        await stop_child()
        if drain_task is not None:
            drain_task.cancel()
            with suppress(asyncio.CancelledError):
                await drain_task


def main() -> int:
    parser = argparse.ArgumentParser(description="Bridge a remote marimo host into hosts-v1.")
    parser.add_argument("--host-file", required=True, type=Path)
    parser.add_argument("--host-label", required=True)
    parser.add_argument("forward_cmd", nargs=argparse.REMAINDER)
    args = parser.parse_args()

    cmd = list(args.forward_cmd)
    if cmd and cmd[0] == "--":
        cmd = cmd[1:]
    if not cmd:
        print("notebook-bridge: missing forward command after --", file=sys.stderr)
        with suppress(OSError):
            args.host_file.unlink()
        return 2

    host_info = read_and_unlink_host_file(args.host_file)
    return asyncio.run(run_bridge(host_info, args.host_label, cmd))


if __name__ == "__main__":
    raise SystemExit(main())
