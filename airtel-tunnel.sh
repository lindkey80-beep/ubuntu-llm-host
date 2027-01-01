#!/usr/bin/env bash
# airtel-tunnel.sh — one-file Termux tunnel built from the repo's
# "Airtel Kenya 🇰🇪 (3).hc" config (HTTP Custom SSH-over-WebSocket payload).
#
# Usage:
#   bash airtel-tunnel.sh              # start tunnel (+ system-wide root routing if available)
#   bash airtel-tunnel.sh start
#   bash airtel-tunnel.sh stop         # removes iptables rules and kills helpers
#   bash airtel-tunnel.sh restart
#   bash airtel-tunnel.sh status
#   bash airtel-tunnel.sh test
#   bash airtel-tunnel.sh logs
#
# Defaults extracted from the HC file:
#   SSH host (Host header): ssh.ethiodragon.sbs
#   Connect target:         104.18.8.127:80  (HC proxy_host/port)
#   User / password:        penguintime / 8sJoFEdtFuH0
#   Payload:                /cdn-cgi/trace probe + CF-RAY WebSocket upgrade
#
# Root mode (auto-enabled when root is available):
#   - redirects all non-Termux IPv4 TCP through the SSH SOCKS5 proxy
#   - redirects DNS (UDP 53) through a DNS-over-TCP-over-SOCKS bridge
#   - rejects QUIC (UDP 443) so apps fall back to TCP
#   - also redirects IPv6 TCP/DNS when ip6tables NAT is available
# UDP traffic other than DNS/QUIC is NOT proxied (SSH SOCKS is TCP-only).
#
# Override defaults with environment variables, e.g.:
#   ENABLE_ROOT=no bash airtel-tunnel.sh
#   TUNNEL_HOST=... TUNNEL_CONNECT_HOST=... TUNNEL_CONNECT_PORT=... \
#   TUNNEL_USER=... TUNNEL_PASS=... bash airtel-tunnel.sh

set -u

# HC values: TUNNEL_HOST is the SSH server/Host header, while TUNNEL_CONNECT_HOST
# is the HC "proxy_host" edge that receives the payload (set it empty to connect
# directly to TUNNEL_HOST). TUNNEL_PORT is the SSH-over-WS port for [host]/[port].
TUNNEL_HOST="${TUNNEL_HOST:-ssh.ethiodragon.sbs}"
TUNNEL_PORT="${TUNNEL_PORT:-80}"
TUNNEL_CONNECT_HOST="${TUNNEL_CONNECT_HOST-104.18.8.127}"
TUNNEL_CONNECT_PORT="${TUNNEL_CONNECT_PORT-80}"
TUNNEL_USER="${TUNNEL_USER:-penguintime}"
TUNNEL_PASS="${TUNNEL_PASS:-8sJoFEdtFuH0}"
TUNNEL_MODE="${TUNNEL_MODE:-ws}"         # ws | direct | auto
DIRECT_PORT="${DIRECT_PORT:-22}"
EFFECTIVE_MODE="${EFFECTIVE_MODE:-ws}"
DEFAULT_HC_PAYLOAD='GET /cdn-cgi/trace HTTP/1.1[crlf]Host: [host][crlf][crlf]CF-RAY / HTTP/1.1[crlf]Host: [host][crlf]Upgrade: Websocket[crlf]Connection: Keep-Alive[crlf]User-Agent: [ua][crlf]Upgrade: websocket[crlf][crlf]'
TUNNEL_PAYLOAD="${TUNNEL_PAYLOAD:-$DEFAULT_HC_PAYLOAD}"
TUNNEL_UA="${TUNNEL_UA:-Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36}"
SOCKS_PORT="${SOCKS_PORT:-1080}"
TRANSPARENT_PORT="${TRANSPARENT_PORT:-12345}"
DNS_PORT="${DNS_PORT:-15353}"
DNS_UPSTREAM="${DNS_UPSTREAM:-1.1.1.1}"
DNS_UPSTREAM_PORT="${DNS_UPSTREAM_PORT:-53}"
ENABLE_ROOT="${ENABLE_ROOT:-auto}"      # auto | yes | no
BLOCK_QUIC="${BLOCK_QUIC:-1}"
BASE_DIR="${BASE_DIR:-$HOME/.termux-tunnel-airtel}"

export TUNNEL_HOST TUNNEL_PORT TUNNEL_CONNECT_HOST TUNNEL_CONNECT_PORT
export TUNNEL_USER TUNNEL_PASS TUNNEL_PAYLOAD TUNNEL_UA
export TUNNEL_MODE DIRECT_PORT EFFECTIVE_MODE
export SOCKS_PORT TRANSPARENT_PORT DNS_PORT DNS_UPSTREAM DNS_UPSTREAM_PORT
export ENABLE_ROOT BLOCK_QUIC BASE_DIR

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)/$(basename "${BASH_SOURCE[0]}")"
ROOT_OK=0
ROOT_IPT=""
ROOT_IP6T=""
SU_BIN=""

say() { printf '%s\n' "$*"; }
warn() { printf 'Warning: %s\n' "$*" >&2; }
die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

install_deps() {
  local missing=()
  command -v ssh >/dev/null 2>&1 || missing+=(openssh)
  command -v python3 >/dev/null 2>&1 || missing+=(python)
  command -v curl >/dev/null 2>&1 || missing+=(curl)

  if [ "${#missing[@]}" -eq 0 ]; then
    return 0
  fi

  if command -v pkg >/dev/null 2>&1; then
    say "Installing missing Termux packages: ${missing[*]}"
    pkg update -y || warn "pkg update failed; trying install anyway"
    pkg install -y "${missing[@]}" || die "pkg install failed for: ${missing[*]}"
  else
    die "Missing required commands: ${missing[*]} (install ssh, python3, curl)"
  fi
}

write_helpers() {
  mkdir -p "$BASE_DIR"
  chmod 700 "$BASE_DIR" 2>/dev/null || true

  cat > "$BASE_DIR/askpass.sh" <<'ASKPASS'
#!/bin/sh
printf '%s\n' "${TUNNEL_PASS:-}"
ASKPASS
  chmod 700 "$BASE_DIR/askpass.sh"

  cat > "$BASE_DIR/helpers.py" <<'PYEOF'
#!/usr/bin/env python3
import errno
import os
import re
import select
import selectors
import socket
import struct
import sys
import threading
import time

SO_ORIGINAL_DST = 80
SOCKS_HOST = "127.0.0.1"


def log(msg):
    try:
        sys.stderr.write(msg + "\n")
        sys.stderr.flush()
    except Exception:
        pass


def recv_exact(sock, n):
    data = b""
    while len(data) < n:
        chunk = sock.recv(n - len(data))
        if not chunk:
            raise ConnectionError("unexpected EOF")
        data += chunk
    return data


def socks5_connect(host, port, socks_port, timeout=10):
    s = socket.create_connection((SOCKS_HOST, socks_port), timeout=timeout)
    try:
        s.settimeout(timeout)
        s.sendall(b"\x05\x01\x00")
        if recv_exact(s, 2) != b"\x05\x00":
            raise ConnectionError("SOCKS5 auth/method failed")

        try:
            packed = socket.inet_pton(socket.AF_INET, host)
            atyp = b"\x01"
        except OSError:
            try:
                packed = socket.inet_pton(socket.AF_INET6, host)
                atyp = b"\x04"
            except OSError:
                hb = host.encode("idna") if host else b""
                if not hb or len(hb) > 255:
                    raise ConnectionError("invalid target host")
                packed = bytes([len(hb)]) + hb
                atyp = b"\x03"

        s.sendall(b"\x05\x01\x00" + atyp + packed + struct.pack("!H", port))
        ver, rep, rsv = recv_exact(s, 3)
        if ver != 5 or rep != 0:
            raise ConnectionError("SOCKS5 connect failed (rep=%d)" % rep)
        rep_atyp = recv_exact(s, 1)[0]
        if rep_atyp == 1:
            recv_exact(s, 4 + 2)
        elif rep_atyp == 4:
            recv_exact(s, 16 + 2)
        elif rep_atyp == 3:
            ln = recv_exact(s, 1)[0]
            recv_exact(s, ln + 2)
        else:
            raise ConnectionError("bad SOCKS5 reply address type")
        s.settimeout(None)
        return s
    except Exception:
        try:
            s.close()
        except Exception:
            pass
        raise


# ---------------------------------------------------------------------------
# HTTP Custom payload + WebSocket-upgrade proxy for OpenSSH ProxyCommand
# ---------------------------------------------------------------------------
DEFAULT_HC_PAYLOAD = (
    "GET /cdn-cgi/trace HTTP/1.1[crlf]Host: [host][crlf][crlf]"
    "CF-RAY / HTTP/1.1[crlf]Host: [host][crlf]Upgrade: Websocket[crlf]"
    "Connection: Keep-Alive[crlf]User-Agent: [ua][crlf]"
    "Upgrade: websocket[crlf][crlf]"
)
DEFAULT_HC_UA = (
    "Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
)
_HC_TOKEN_RE = re.compile(r"\[([A-Za-z][A-Za-z0-9_-]*)\]")
_HC_SPLIT_RE = re.compile(
    r"\[(split|instant_split|split_instant|delay_split|split_delay)\]",
    re.IGNORECASE,
)


def render_hc_payload(template, host, port, proxy_host, proxy_port, ua):
    hp = "%s:%d" % (host, port)
    ph = proxy_host or host
    pp = proxy_port if proxy_port else port
    values = {
        "crlf": "\r\n",
        "cr": "\r",
        "lf": "\n",
        "lfcr": "\n\r",
        "host": host,
        "port": str(port),
        "host_port": hp,
        "ssh": hp,
        "proxy": ph,
        "proxy_host": ph,
        "proxy_port": str(pp),
        "ua": ua,
        "protocol": "HTTP/1.1",
        "method": "GET",
        "netdata": "CONNECT %s HTTP/1.1" % hp,
        "raw": "CONNECT %s HTTP/1.1\r\n\r\n" % hp,
        "real_raw": "CONNECT %s HTTP/1.1\r\n\r\n" % hp,
        "realdata": "CONNECT %s HTTP/1.1" % hp,
    }

    def repl(match):
        key = match.group(1).lower()
        return values.get(key, match.group(0))

    return _HC_TOKEN_RE.sub(repl, template)


def _split_http_requests(data):
    chunks = []
    pos = 0
    total = len(data)
    while pos < total:
        idx_crlf = data.find(b"\r\n\r\n", pos)
        idx_lf = data.find(b"\n\n", pos)
        if idx_lf >= 0 and (idx_crlf < 0 or idx_lf < idx_crlf):
            end = idx_lf + 2
        elif idx_crlf >= 0:
            end = idx_crlf + 4
        else:
            chunks.append(data[pos:])
            break
        chunks.append(data[pos:end])
        pos = end
    return [chunk for chunk in chunks if chunk] or [b""]


SPLIT_DELAYS = {
    "instant_split": 0.0,
    "split_instant": 0.0,
    "split": 0.05,
    "delay_split": 0.20,
    "split_delay": 0.20,
}
STAGE_RESPONSE_TIMEOUT = 1.25
FINAL_ERROR_GRACE = 1.0


def hc_payload_plan(template, host, port, proxy_host, proxy_port, ua):
    """Return (segments, auto_gate).

    With no explicit split markers, split the rendered payload at HTTP
    request boundaries and wait for each response before sending the next
    request. This keeps the literal HC payload intact while avoiding sending
    the CF-RAY upgrade request into an SSH stream when an endpoint upgrades
    on the first request. Explicit [split]/[instant_split] markers keep
    their HC chunking semantics.
    """
    if not _HC_SPLIT_RE.search(template):
        rendered = render_hc_payload(
            template, host, port, proxy_host, proxy_port, ua
        )
        requests = _split_http_requests(rendered.encode("utf-8"))
        segments = []
        for i, request in enumerate(requests):
            has_more = i + 1 < len(requests)
            segments.append((request, 0.0, has_more))
        return segments, True

    chunks = _HC_SPLIT_RE.split(template)
    segments = []
    i = 0
    while i < len(chunks):
        piece = chunks[i]
        marker = chunks[i + 1].lower() if i + 1 < len(chunks) else ""
        rendered = render_hc_payload(
            piece, host, port, proxy_host, proxy_port, ua
        )
        if rendered:
            segments.append((
                rendered.encode("utf-8"),
                SPLIT_DELAYS.get(marker, 0.0),
                False,
            ))
        i += 2
    if not segments:
        segments = [(b"", 0.0, False)]
    return segments, False


def _find_header_end(buf):
    idx_crlf = buf.find(b"\r\n\r\n")
    idx_lf = buf.find(b"\n\n")
    if idx_lf >= 0 and (idx_crlf < 0 or idx_lf < idx_crlf):
        return idx_lf, b"\n\n"
    if idx_crlf >= 0:
        return idx_crlf, b"\r\n\r\n"
    return -1, b""


def _chunked_body_end(data):
    pos = 0
    while True:
        line_end = data.find(b"\r\n", pos)
        if line_end < 0:
            return None
        size_field = data[pos:line_end].split(b";", 1)[0].strip()
        try:
            size = int(size_field, 16)
        except ValueError:
            return None
        pos = line_end + 2
        if size == 0:
            if data[pos:pos + 2] == b"\r\n":
                return pos + 2
            end = data.find(b"\r\n\r\n", pos)
            if end < 0:
                return None
            return end + 4
        if len(data) < pos + size + 2:
            return None
        pos += size + 2


def _parse_http_response(buf):
    idx, sep = _find_header_end(buf)
    if idx < 0:
        return None
    head = buf[:idx]
    rest = buf[idx + len(sep):]
    header_bytes = len(buf) - len(rest)
    lines = head.replace(b"\r\n", b"\n").split(b"\n")
    status_line = lines[0].decode("utf-8", "replace").strip() if lines else ""
    parts = status_line.split()
    code = 0
    if len(parts) >= 2 and parts[1].isdigit():
        code = int(parts[1])
    if code <= 0:
        return {
            "error": "malformed HTTP status line: %r" % status_line[:200],
            "status_line": status_line,
        }
    headers = {}
    for line in lines[1:]:
        if b":" not in line:
            continue
        k, v = line.split(b":", 1)
        key = k.strip().decode("latin-1").lower()
        val = v.strip().decode("latin-1")
        if key in headers:
            headers[key] = headers[key] + ", " + val
        else:
            headers[key] = val
    info = {
        "status_line": status_line,
        "code": code,
        "headers": headers,
        "need": None,
        "header_bytes": header_bytes,
    }
    if code == 101 or (100 <= code < 200) or code in (204, 304):
        info["consumed"] = header_bytes
        return info
    te = headers.get("transfer-encoding", "").lower()
    if "chunked" in te:
        body_len = _chunked_body_end(rest)
        if body_len is None:
            info["need"] = "body"
            return info
        info["consumed"] = header_bytes + body_len
        return info
    cl = headers.get("content-length")
    if cl is not None:
        try:
            need_len = int(cl.split(",")[0].strip())
        except ValueError:
            need_len = 0
        if len(rest) < need_len:
            info["need"] = "body"
            return info
        info["consumed"] = header_bytes + need_len
        return info
    if "close" in headers.get("connection", "").lower():
        info["need"] = "close"
        return info
    # No body delimiter on a keep-alive connection: assume an empty body.
    info["consumed"] = header_bytes
    return info


def _body_preview(data):
    if isinstance(data, bytes):
        text = data.decode("utf-8", "replace")
    else:
        text = str(data)
    text = re.sub(r"\s+", " ", text).strip()
    return text[:500]


def _upgrade_error(statuses, body, target, peer, payload_host, payload_port, extra=""):
    chain = " -> ".join(statuses) if statuses else "no HTTP response"
    msg = (
        "HTTP upgrade failed (connected to %s, peer %s, payload host %s:%d): %s"
        % (target, peer, payload_host, payload_port, chain)
    )
    if body:
        msg += "; body: " + _body_preview(body)
    if extra:
        msg += " (" + extra + ")"
    return RuntimeError(msg)


def ws_upgrade(payload_host, payload_port, connect_host=None, connect_port=None,
               template=None, ua=None):
    payload_port = int(payload_port)
    if connect_host is None:
        connect_host = os.environ.get("TUNNEL_CONNECT_HOST") or payload_host
    if connect_port is None:
        connect_port = int(os.environ.get("TUNNEL_CONNECT_PORT") or payload_port)
    connect_port = int(connect_port)
    if template is None:
        template = os.environ.get("TUNNEL_PAYLOAD") or DEFAULT_HC_PAYLOAD
    if ua is None:
        ua = os.environ.get("TUNNEL_UA") or DEFAULT_HC_UA

    target = "%s:%d" % (connect_host, connect_port)
    segments, auto_gate = hc_payload_plan(
        template, payload_host, payload_port, connect_host, connect_port, ua
    )
    expected_responses = 0
    for data, _delay, _wait in segments:
        if data:
            expected_responses += len(_split_http_requests(data))
    if expected_responses < 1:
        expected_responses = 1
    try:
        s = socket.create_connection((connect_host, connect_port), timeout=15)
    except Exception as exc:
        raise RuntimeError("TCP connect failed to %s: %s" % (target, exc))
    try:
        peer = s.getpeername()[0]
    except Exception:
        peer = "?"
    state = {
        "buf": b"",
        "statuses": [],
        "last_body": b"",
        "complete": 0,
    }
    deadline = time.time() + 15.0
    error_seen_at = None

    def fail(extra=""):
        return _upgrade_error(
            state["statuses"], state["last_body"], target, peer,
            payload_host, payload_port, extra
        )

    def send_bytes(data):
        if not data:
            return
        try:
            s.sendall(data)
        except OSError as exc:
            raise fail(str(exc))

    def pump(timeout):
        wait = max(0.0, timeout)
        try:
            readable, _, _ = select.select([s], [], [], wait)
        except OSError as exc:
            raise fail(str(exc))
        if not readable:
            return "timeout"
        try:
            chunk = s.recv(65536)
        except OSError as exc:
            raise fail(str(exc))
        if not chunk:
            return "eof"
        state["buf"] += chunk
        if len(state["buf"]) > 262144:
            raise fail("HTTP upgrade response too large")
        return "data"

    def consume():
        while True:
            buf = state["buf"]
            info = _parse_http_response(buf)
            if info is None:
                return None
            if info.get("error"):
                return "error", info
            if info.get("need") == "body":
                return None
            if info.get("need") == "close":
                return "close", info
            consumed = info["consumed"]
            body = buf[info.get("header_bytes", 0):consumed]
            state["buf"] = buf[consumed:]
            if body:
                state["last_body"] = body
            state["statuses"].append(info["status_line"])
            if info["code"] == 101:
                return "upgraded", info
            if info["code"] < 200:
                continue
            state["complete"] += 1
            return "complete", info

    def finish_upgrade():
        s.settimeout(None)
        return s, state["buf"], {
            "statuses": list(state["statuses"]),
            "connected": target,
            "peer": peer,
            "payload_host": payload_host,
            "payload_port": payload_port,
        }

    def handle_info(action_info):
        action, info = action_info
        if action == "upgraded":
            return finish_upgrade()
        if action == "error":
            raise fail(info["error"])
        if action == "complete":
            return None
        if action == "close":
            state["statuses"].append(info["status_line"])
            header_bytes = info.get("header_bytes", 0)
            end_at = time.time() + 1.5
            while time.time() < end_at:
                result = pump(min(0.5, end_at - time.time()))
                if result == "eof":
                    break
            body = state["buf"][header_bytes:]
            if body:
                state["last_body"] = body
            raise fail()
        return None

    def note_complete(info):
        nonlocal error_seen_at
        if info["code"] >= 400 and error_seen_at is None:
            error_seen_at = time.time()

    try:
        if not any(seg[0] for seg in segments):
            raise fail("empty WebSocket payload")

        if auto_gate:
            idx = 0
            pipelined = False
            while idx < len(segments):
                send_bytes(segments[idx][0])
                stage_received_any = False
                if idx + 1 < len(segments):
                    stage_timeout_at = min(
                        deadline, time.time() + STAGE_RESPONSE_TIMEOUT
                    )
                elif error_seen_at is not None:
                    stage_timeout_at = min(
                        deadline, error_seen_at + FINAL_ERROR_GRACE
                    )
                else:
                    stage_timeout_at = deadline
                completed = None
                while True:
                    action_info = consume()
                    if action_info is not None:
                        result = handle_info(action_info)
                        if result is not None:
                            return result
                        if action_info[0] == "complete":
                            completed = action_info[1]
                            note_complete(completed)
                            break
                        continue
                    now = time.time()
                    if now >= deadline:
                        raise fail("timed out waiting for HTTP 101")
                    if now >= stage_timeout_at:
                        break
                    result = pump(min(
                        1.0, stage_timeout_at - now, deadline - now
                    ))
                    if result == "eof":
                        raise fail(
                            "server closed connection before HTTP 101"
                        )
                    if result == "data":
                        stage_received_any = True
                        if stage_timeout_at < deadline:
                            stage_timeout_at = deadline
                if completed is not None:
                    idx += 1
                    continue
                if stage_received_any:
                    continue
                # The server did not answer this request within the stage
                # timeout; fall back to pipelining the remaining requests.
                pipelined = True
                idx += 1
                while idx < len(segments):
                    send_bytes(segments[idx][0])
                    idx += 1
                break
            if not pipelined:
                raise fail()

        else:
            for data, delay, _wait in segments:
                send_bytes(data)
                delay_until = time.time() + delay
                while True:
                    action_info = consume()
                    if action_info is not None:
                        result = handle_info(action_info)
                        if result is not None:
                            return result
                        if action_info[0] == "complete":
                            note_complete(action_info[1])
                    now = time.time()
                    if now >= delay_until:
                        break
                    if now >= deadline:
                        raise fail("timed out waiting for HTTP 101")
                    result = pump(min(delay_until - now, deadline - now))
                    if result == "eof":
                        raise fail(
                            "server closed connection before HTTP 101"
                        )

        # All payload segments have been sent. Keep reading responses until
        # a 101 upgrade, a terminal error, or the deadline.
        while True:
            action_info = consume()
            if action_info is not None:
                result = handle_info(action_info)
                if result is not None:
                    return result
                if action_info[0] == "complete":
                    info = action_info[1]
                    note_complete(info)
                    if state["complete"] >= expected_responses:
                        raise fail()
                    continue
            if state["complete"] >= expected_responses:
                raise fail()
            now = time.time()
            if now >= deadline:
                raise fail("timed out waiting for HTTP 101")
            if error_seen_at is not None and not state["buf"]:
                if now - error_seen_at >= FINAL_ERROR_GRACE:
                    raise fail()
            wait_for = min(1.0, deadline - now)
            if error_seen_at is not None and not state["buf"]:
                wait_for = min(
                    wait_for,
                    max(0.0, error_seen_at + FINAL_ERROR_GRACE - now),
                )
            result = pump(wait_for)
            if result == "eof":
                raise fail(
                    "server closed connection before HTTP 101"
                )
    except Exception as exc:
        try:
            s.close()
        except Exception:
            pass
        if isinstance(exc, RuntimeError):
            raise
        raise fail(str(exc))


def cmd_wsproxy(argv):
    host = argv[0] if len(argv) > 0 else (os.environ.get("TUNNEL_HOST") or "")
    port = int(argv[1]) if len(argv) > 1 else int(os.environ.get("TUNNEL_PORT") or 80)
    s = None
    try:
        s, rest, info = ws_upgrade(host, port)
        log(
            "wsproxy: %s (connected to %s via %s; Host %s:%d)"
            % (" -> ".join(info["statuses"]), info["connected"],
               info["peer"], host, port)
        )
        if rest:
            os.write(1, rest)

        while True:
            r, _, _ = select.select([s, 0], [], [])
            if 0 in r:
                data = os.read(0, 65536)
                if not data:
                    break
                s.sendall(data)
            if s in r:
                data = s.recv(65536)
                if not data:
                    break
                os.write(1, data)
    except (BrokenPipeError, ConnectionResetError):
        pass
    except Exception as exc:
        log("wsproxy: %s" % exc)
        return 1
    finally:
        if s is not None:
            try:
                s.close()
            except Exception:
                pass
    return 0


def cmd_probe(argv):
    host = argv[0] if len(argv) > 0 else (os.environ.get("TUNNEL_HOST") or "")
    port = int(argv[1]) if len(argv) > 1 else int(os.environ.get("TUNNEL_PORT") or 80)
    try:
        s, _rest, info = ws_upgrade(host, port)
        s.close()
        print(
            "WebSocket tunnel OK: %s (connected to %s via %s; Host %s:%d)"
            % (" -> ".join(info["statuses"]), info["connected"],
               info["peer"], host, port)
        )
        return 0
    except Exception as exc:
        print(str(exc))
        return 1


# ---------------------------------------------------------------------------
# Transparent TCP redirector (iptables REDIRECT -> local port)
# ---------------------------------------------------------------------------
def pipe_socket(src, dst):
    try:
        while True:
            data = src.recv(65536)
            if not data:
                break
            dst.sendall(data)
    except OSError:
        pass
    finally:
        try:
            dst.shutdown(socket.SHUT_WR)
        except OSError:
            pass


def handle_transparent_client(client, family, socks_port):
    server = None
    try:
        client.settimeout(10)
        if family == socket.AF_INET:
            raw = client.getsockopt(socket.SOL_IP, SO_ORIGINAL_DST, 16)
            if len(raw) < 8:
                return
            port = struct.unpack("!H", raw[2:4])[0]
            host = socket.inet_ntoa(raw[4:8])
        else:
            raw = client.getsockopt(socket.IPPROTO_IPV6, SO_ORIGINAL_DST, 28)
            if len(raw) < 24:
                return
            port = struct.unpack("!H", raw[2:4])[0]
            host = socket.inet_ntop(socket.AF_INET6, raw[8:24])
        if port <= 0:
            return

        server = socks5_connect(host, port, socks_port, timeout=10)
        client.settimeout(None)
        up = threading.Thread(target=pipe_socket, args=(client, server), daemon=True)
        up.start()
        pipe_socket(server, client)
        up.join(timeout=2)
    except Exception:
        pass
    finally:
        try:
            client.close()
        except Exception:
            pass
        if server is not None:
            try:
                server.close()
            except Exception:
                pass


def cmd_transparent(argv):
    listen_port = int(argv[0])
    socks_port = int(argv[1])
    listeners = []

    for family, addr in ((socket.AF_INET, "127.0.0.1"), (socket.AF_INET6, "::1")):
        try:
            s = socket.socket(family, socket.SOCK_STREAM)
            s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            if family == socket.AF_INET6:
                try:
                    s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
                except OSError:
                    pass
            s.bind((addr, listen_port))
            s.listen(256)
            s.setblocking(False)
            listeners.append((s, family))
        except OSError as exc:
            log("transparent: %s listen failed: %s" % (addr, exc))

    if not listeners:
        return 1

    sel = selectors.DefaultSelector()
    for s, family in listeners:
        sel.register(s, selectors.EVENT_READ, family)

    log("transparent: listening on %s" % ", ".join(
        "%s:%d" % ("[::1]" if fam == socket.AF_INET6 else "127.0.0.1", listen_port)
        for _, fam in listeners
    ))
    while True:
        try:
            events = sel.select(timeout=1.0)
        except OSError as exc:
            if exc.errno == errno.EINTR:
                continue
            raise
        for key, _ in events:
            try:
                client, _addr = key.fileobj.accept()
            except OSError:
                continue
            client.setblocking(True)
            threading.Thread(
                target=handle_transparent_client,
                args=(client, key.data, socks_port),
                daemon=True,
            ).start()


# ---------------------------------------------------------------------------
# DNS UDP -> DNS-over-TCP-over-SOCKS bridge
# ---------------------------------------------------------------------------
def dns_query_over_socks(query, socks_port, upstream_host, upstream_port):
    s = socks5_connect(upstream_host, upstream_port, socks_port, timeout=8)
    try:
        s.settimeout(8)
        s.sendall(struct.pack("!H", len(query)) + query)
        hdr = recv_exact(s, 2)
        ln = struct.unpack("!H", hdr)[0]
        if ln == 0:
            raise ConnectionError("empty DNS response")
        return recv_exact(s, ln)
    finally:
        try:
            s.close()
        except Exception:
            pass


def cmd_dns(argv):
    listen_port = int(argv[0])
    socks_port = int(argv[1])
    upstream_host = argv[2]
    upstream_port = int(argv[3])
    sockets = []

    for family, addr in ((socket.AF_INET, "127.0.0.1"), (socket.AF_INET6, "::1")):
        try:
            s = socket.socket(family, socket.SOCK_DGRAM)
            s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            if family == socket.AF_INET6:
                try:
                    s.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
                except OSError:
                    pass
            s.bind((addr, listen_port))
            s.setblocking(False)
            sockets.append(s)
        except OSError as exc:
            log("dns: %s listen failed: %s" % (addr, exc))

    if not sockets:
        return 1

    sel = selectors.DefaultSelector()
    for s in sockets:
        sel.register(s, selectors.EVENT_READ, None)

    def respond(sock, query, client):
        try:
            reply = dns_query_over_socks(
                query, socks_port, upstream_host, upstream_port
            )
            if reply:
                try:
                    sock.sendto(reply, client)
                except OSError:
                    pass
        except Exception:
            pass

    log("dns: listening on 127.0.0.1:%d / [::1]:%d -> %s:%d" % (
        listen_port, listen_port, upstream_host, upstream_port
    ))
    while True:
        try:
            events = sel.select(timeout=1.0)
        except OSError as exc:
            if exc.errno == errno.EINTR:
                continue
            raise
        for key, _ in events:
            sock = key.fileobj
            try:
                query, client = sock.recvfrom(65535)
            except OSError:
                continue
            if len(query) < 12:
                continue
            threading.Thread(
                target=respond, args=(sock, query, client), daemon=True
            ).start()


def main():
    if len(sys.argv) < 2:
        log("usage: helpers.py wsproxy|transparent|dns ...")
        return 2
    cmd = sys.argv[1]
    argv = sys.argv[2:]
    if cmd == "wsproxy":
        return cmd_wsproxy(argv)
    if cmd == "probe":
        return cmd_probe(argv)
    if cmd == "transparent":
        return cmd_transparent(argv)
    if cmd == "dns":
        return cmd_dns(argv)
    log("unknown helper command: %s" % cmd)
    return 2


if __name__ == "__main__":
    sys.exit(main() or 0)
PYEOF
  chmod 700 "$BASE_DIR/helpers.py"
}

pid_alive() {
  local pf=$1 p
  [ -f "$pf" ] || return 1
  p=$(cat "$pf" 2>/dev/null || true)
  [ -n "$p" ] || return 1
  kill -0 "$p" 2>/dev/null
}

kill_pidfile() {
  local pf=$1 marker=${2:-} p
  [ -f "$pf" ] || return 0
  p=$(cat "$pf" 2>/dev/null || true)
  if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then
    if [ -z "$marker" ] || tr '\0' ' ' < "/proc/$p/cmdline" 2>/dev/null | grep -qF -- "$marker"; then
      kill "$p" 2>/dev/null || true
      for _ in 1 2 3 4 5 6 7 8 9 10; do
        kill -0 "$p" 2>/dev/null || break
        sleep 0.2
      done
      kill -9 "$p" 2>/dev/null || true
    fi
  fi
  rm -f "$pf"
}

start_bg() {
  local pidfile=$1 logfile=$2
  shift 2
  if command -v nohup >/dev/null 2>&1; then
    nohup "$@" >> "$logfile" 2>&1 </dev/null &
  else
    "$@" >> "$logfile" 2>&1 </dev/null &
  fi
  echo $! > "$pidfile"
  disown 2>/dev/null || true
}

wait_for_port() {
  local port=$1 tries=${2:-60} i
  for ((i = 0; i < tries; i++)); do
    if (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null; then
      return 0
    fi
    sleep 0.5
  done
  return 1
}

find_su() {
  if [ -n "${SU_BIN:-}" ] && [ -x "$SU_BIN" ]; then
    return 0
  fi
  SU_BIN=$(command -v su 2>/dev/null || true)
  if [ -z "$SU_BIN" ]; then
    local p
    for p in /system/bin/su /system/xbin/su /sbin/su /usr/bin/su; do
      if [ -x "$p" ]; then
        SU_BIN="$p"
        break
      fi
    done
  fi
  [ -n "$SU_BIN" ]
}

run_as_root() {
  if [ "$(id -u)" -eq 0 ]; then
    bash -c "$1"
  elif find_su; then
    "$SU_BIN" -c "$1"
  else
    return 1
  fi
}

# ---------------------------------------------------------------------------
# Tunnel supervisor (internal subcommand)
# ---------------------------------------------------------------------------
supervise() {
  echo $$ > "$BASE_DIR/supervisor.pid"
  local ssh_pid=""
  local rc=0

  cleanup_supervisor() {
    if [ -n "$ssh_pid" ] && kill -0 "$ssh_pid" 2>/dev/null; then
      kill "$ssh_pid" 2>/dev/null || true
    fi
    rm -f "$BASE_DIR/supervisor.pid" "$BASE_DIR/ssh.pid"
    exit 0
  }
  trap cleanup_supervisor TERM INT HUP

  export DISPLAY=:0
  export SSH_ASKPASS="$BASE_DIR/askpass.sh"
  export SSH_ASKPASS_REQUIRE=force

  local mode="${EFFECTIVE_MODE:-ws}"
  local -a ssh_args=(
    -N -C -D "127.0.0.1:$SOCKS_PORT"
    -o StrictHostKeyChecking=no
    -o UserKnownHostsFile=/dev/null
    -o PubkeyAuthentication=no
    -o PreferredAuthentications=password
    -o NumberOfPasswordPrompts=1
    -o ServerAliveInterval=20
    -o ServerAliveCountMax=3
    -o ExitOnForwardFailure=yes
    -o ConnectTimeout=15
    -o LogLevel=ERROR
  )
  if [ "$mode" = "direct" ]; then
    ssh_args+=(-p "$DIRECT_PORT")
  else
    ssh_args+=(-o "ProxyCommand=python3 $BASE_DIR/helpers.py wsproxy %h %p" -p "$TUNNEL_PORT")
  fi

  while true; do
    echo "$(date '+%Y-%m-%d %H:%M:%S') starting ssh tunnel ($mode) to $TUNNEL_HOST"
    ssh "${ssh_args[@]}" "$TUNNEL_USER@$TUNNEL_HOST" &
    ssh_pid=$!
    echo "$ssh_pid" > "$BASE_DIR/ssh.pid"
    wait "$ssh_pid"
    rc=$?
    ssh_pid=""
    rm -f "$BASE_DIR/ssh.pid"
    echo "$(date '+%Y-%m-%d %H:%M:%S') ssh exited (rc=$rc); reconnecting in 3s"
    sleep 3 &
    wait $! 2>/dev/null || true
  done
}

# ---------------------------------------------------------------------------
# Root / system-wide routing
# ---------------------------------------------------------------------------
detect_root() {
  ROOT_OK=0
  ROOT_IPT=""
  ROOT_IP6T=""

  if [ "$(id -u)" -eq 0 ]; then
    ROOT_OK=1
  elif find_su; then
    local out
    out=$("$SU_BIN" -c 'id -u' 2>/dev/null | tr -d '\r\n' | tail -c 64)
    if [ "$out" = "0" ]; then
      ROOT_OK=1
    fi
  fi

  if [ "$ROOT_OK" -ne 1 ]; then
    return 1
  fi

  ROOT_IPT=$(run_as_root 'command -v iptables 2>/dev/null || { for p in /system/bin/iptables /system/xbin/iptables /sbin/iptables /usr/sbin/iptables /usr/bin/iptables; do [ -x "$p" ] && { echo "$p"; exit 0; }; done; }' 2>/dev/null | tr -d '\r' | tail -n 1)
  ROOT_IP6T=$(run_as_root 'command -v ip6tables 2>/dev/null || { for p in /system/bin/ip6tables /system/xbin/ip6tables /sbin/ip6tables /usr/sbin/ip6tables /usr/bin/ip6tables; do [ -x "$p" ] && { echo "$p"; exit 0; }; done; }' 2>/dev/null | tr -d '\r' | tail -n 1)

  if [ -z "$ROOT_IPT" ]; then
    ROOT_OK=0
    return 1
  fi

  if ! run_as_root "'$ROOT_IPT' -t nat -L -n >/dev/null 2>&1"; then
    warn "iptables NAT is not available on this device"
    ROOT_OK=0
    return 1
  fi
  return 0
}

resolve_tunnel_ips() {
  SERVER_IPS=()
  SERVER_IPS6=()
  local hosts=("$TUNNEL_HOST")
  if [ -n "${TUNNEL_CONNECT_HOST:-}" ] && [ "$TUNNEL_CONNECT_HOST" != "$TUNNEL_HOST" ]; then
    hosts+=("$TUNNEL_CONNECT_HOST")
  fi
  local fam ip
  while IFS=' ' read -r fam ip; do
    [ -n "$ip" ] || continue
    if [ "$fam" = "4" ]; then
      SERVER_IPS+=("$ip")
    elif [ "$fam" = "6" ]; then
      SERVER_IPS6+=("$ip")
    fi
  done < <(python3 - "${hosts[@]}" <<'PY'
import socket, sys
for host in sys.argv[1:]:
    for family, label in ((socket.AF_INET, "4"), (socket.AF_INET6, "6")):
        try:
            infos = socket.getaddrinfo(host, None, family)
            for ip in sorted({i[4][0] for i in infos}):
                print("%s %s" % (label, ip))
        except Exception:
            pass
PY
)
}

write_root_state() {
  cat > "$BASE_DIR/root_state.sh" <<EOF
ROOT_UID='$(id -u)'
ROOT_TPORT='$TRANSPARENT_PORT'
ROOT_DPORT='$DNS_PORT'
ROOT_IPT='$ROOT_IPT'
ROOT_IP6T='$ROOT_IP6T'
EOF
  chmod 600 "$BASE_DIR/root_state.sh"
}

root_cleanup_script() {
  local ipt=$1 ip6t=$2 uid=$3 tport=$4 dport=$5
  cat <<EOF
IPT='$ipt'
IP6T='$ip6t'
UIDX='$uid'
TPORT='$tport'
DPORT='$dport'
if [ -n "\$IPT" ]; then
  while "\$IPT" -t nat -D OUTPUT -p tcp -m owner ! --uid-owner "\$UIDX" -j HC_TUN 2>/dev/null; do :; done
  "\$IPT" -t nat -F HC_TUN 2>/dev/null || true
  "\$IPT" -t nat -X HC_TUN 2>/dev/null || true
  while "\$IPT" -t nat -D OUTPUT -p udp --dport 53 -m owner ! --uid-owner "\$UIDX" -j REDIRECT --to-ports "\$DPORT" 2>/dev/null; do :; done
  while "\$IPT" -D OUTPUT -p udp --dport 443 -m owner ! --uid-owner "\$UIDX" -j REJECT 2>/dev/null; do :; done
fi
if [ -n "\$IP6T" ]; then
  while "\$IP6T" -t nat -D OUTPUT -p tcp -m owner ! --uid-owner "\$UIDX" -j HC_TUN6 2>/dev/null; do :; done
  "\$IP6T" -t nat -F HC_TUN6 2>/dev/null || true
  "\$IP6T" -t nat -X HC_TUN6 2>/dev/null || true
  while "\$IP6T" -t nat -D OUTPUT -p udp --dport 53 -m owner ! --uid-owner "\$UIDX" -j REDIRECT --to-ports "\$DPORT" 2>/dev/null; do :; done
  while "\$IP6T" -D OUTPUT -p udp --dport 443 -m owner ! --uid-owner "\$UIDX" -j REJECT 2>/dev/null; do :; done
fi
EOF
}

cleanup_root_rules() {
  [ -f "$BASE_DIR/root_state.sh" ] || return 0
  if [ "${ROOT_OK:-0}" -ne 1 ]; then
    detect_root >/dev/null 2>&1 || true
  fi
  if [ "${ROOT_OK:-0}" -ne 1 ]; then
    warn "root rules are active but root is unavailable; cannot remove iptables rules"
    return 1
  fi
  # shellcheck disable=SC1090
  . "$BASE_DIR/root_state.sh"
  local script
  script=$(root_cleanup_script "${ROOT_IPT:-}" "${ROOT_IP6T:-}" "${ROOT_UID:-}" "${ROOT_TPORT:-}" "${ROOT_DPORT:-}")
  run_as_root "$script" >/dev/null 2>&1 || true
  rm -f "$BASE_DIR/root_state.sh"
  return 0
}

apply_root_v4_rules() {
  local uid tport dport ipt sip_lines ip script
  uid=$(id -u)
  tport=$TRANSPARENT_PORT
  dport=$DNS_PORT
  ipt=$ROOT_IPT
  sip_lines=""

  for ip in "${SERVER_IPS[@]}"; do
    sip_lines="${sip_lines}\"\$IPT\" -t nat -A HC_TUN -d '$ip/32' -j RETURN || exit 32"$'\n'
  done

  script=$(cat <<EOF
set -u
IPT='$ipt'
UIDX='$uid'
TPORT='$tport'
DPORT='$dport'
while "\$IPT" -t nat -D OUTPUT -p tcp -m owner ! --uid-owner "\$UIDX" -j HC_TUN 2>/dev/null; do :; done
"\$IPT" -t nat -F HC_TUN 2>/dev/null || true
"\$IPT" -t nat -X HC_TUN 2>/dev/null || true
while "\$IPT" -t nat -D OUTPUT -p udp --dport 53 -m owner ! --uid-owner "\$UIDX" -j REDIRECT --to-ports "\$DPORT" 2>/dev/null; do :; done
while "\$IPT" -D OUTPUT -p udp --dport 443 -m owner ! --uid-owner "\$UIDX" -j REJECT 2>/dev/null; do :; done
"\$IPT" -t nat -N HC_TUN || exit 31
"\$IPT" -t nat -A HC_TUN -d 127.0.0.0/8 -j RETURN || exit 32
"\$IPT" -t nat -A HC_TUN -d 10.0.0.0/8 -j RETURN || exit 32
"\$IPT" -t nat -A HC_TUN -d 172.16.0.0/12 -j RETURN || exit 32
"\$IPT" -t nat -A HC_TUN -d 192.168.0.0/16 -j RETURN || exit 32
"\$IPT" -t nat -A HC_TUN -d 169.254.0.0/16 -j RETURN || exit 32
"\$IPT" -t nat -A HC_TUN -d 100.64.0.0/10 -j RETURN || exit 32
${sip_lines}"\$IPT" -t nat -A HC_TUN -p tcp -j REDIRECT --to-ports "\$TPORT" || exit 33
"\$IPT" -t nat -I OUTPUT 1 -p tcp -m owner ! --uid-owner "\$UIDX" -j HC_TUN || exit 34
"\$IPT" -t nat -I OUTPUT 1 -p udp --dport 53 -m owner ! --uid-owner "\$UIDX" -j REDIRECT --to-ports "\$DPORT" || exit 35
EOF
)
  if [ "$BLOCK_QUIC" = "1" ]; then
    script="${script}"$'\n''"$IPT" -I OUTPUT 1 -p udp --dport 443 -m owner ! --uid-owner "$UIDX" -j REJECT 2>/dev/null || true'
  fi
  run_as_root "$script" >>"$BASE_DIR/root_setup.log" 2>&1
}

apply_root_v6_rules() {
  [ -n "$ROOT_IP6T" ] || return 1
  if ! run_as_root "'$ROOT_IP6T' -t nat -L -n >/dev/null 2>&1"; then
    return 1
  fi

  local uid tport dport ip6t sip_lines ip script
  uid=$(id -u)
  tport=$TRANSPARENT_PORT
  dport=$DNS_PORT
  ip6t=$ROOT_IP6T
  sip_lines=""

  for ip in "${SERVER_IPS6[@]}"; do
    sip_lines="${sip_lines}\"\$IP6T\" -t nat -A HC_TUN6 -d '$ip/128' -j RETURN || exit 42"$'\n'
  done

  script=$(cat <<EOF
set -u
IP6T='$ip6t'
UIDX='$uid'
TPORT='$tport'
DPORT='$dport'
while "\$IP6T" -t nat -D OUTPUT -p tcp -m owner ! --uid-owner "\$UIDX" -j HC_TUN6 2>/dev/null; do :; done
"\$IP6T" -t nat -F HC_TUN6 2>/dev/null || true
"\$IP6T" -t nat -X HC_TUN6 2>/dev/null || true
while "\$IP6T" -t nat -D OUTPUT -p udp --dport 53 -m owner ! --uid-owner "\$UIDX" -j REDIRECT --to-ports "\$DPORT" 2>/dev/null; do :; done
while "\$IP6T" -D OUTPUT -p udp --dport 443 -m owner ! --uid-owner "\$UIDX" -j REJECT 2>/dev/null; do :; done
"\$IP6T" -t nat -N HC_TUN6 || exit 41
"\$IP6T" -t nat -A HC_TUN6 -d ::1/128 -j RETURN || exit 42
"\$IP6T" -t nat -A HC_TUN6 -d fc00::/7 -j RETURN || exit 42
"\$IP6T" -t nat -A HC_TUN6 -d fe80::/10 -j RETURN || exit 42
"\$IP6T" -t nat -A HC_TUN6 -d ff00::/8 -j RETURN || exit 42
${sip_lines}"\$IP6T" -t nat -A HC_TUN6 -p tcp -j REDIRECT --to-ports "\$TPORT" || exit 43
"\$IP6T" -t nat -I OUTPUT 1 -p tcp -m owner ! --uid-owner "\$UIDX" -j HC_TUN6 || exit 44
"\$IP6T" -t nat -I OUTPUT 1 -p udp --dport 53 -m owner ! --uid-owner "\$UIDX" -j REDIRECT --to-ports "\$DPORT" || exit 45
EOF
)
  if [ "$BLOCK_QUIC" = "1" ]; then
    script="${script}"$'\n''"$IP6T" -I OUTPUT 1 -p udp --dport 443 -m owner ! --uid-owner "$UIDX" -j REJECT 2>/dev/null || true'
  fi
  if ! run_as_root "$script" >>"$BASE_DIR/root_setup.log" 2>&1; then
    # Best effort cleanup of v6 only; keep v4 active.
    run_as_root "IP6T='$ip6t'; UIDX='$uid'; DPORT='$dport'; while \"\$IP6T\" -t nat -D OUTPUT -p tcp -m owner ! --uid-owner \"\$UIDX\" -j HC_TUN6 2>/dev/null; do :; done; \"\$IP6T\" -t nat -F HC_TUN6 2>/dev/null || true; \"\$IP6T\" -t nat -X HC_TUN6 2>/dev/null || true; while \"\$IP6T\" -t nat -D OUTPUT -p udp --dport 53 -m owner ! --uid-owner \"\$UIDX\" -j REDIRECT --to-ports \"\$DPORT\" 2>/dev/null; do :; done; while \"\$IP6T\" -D OUTPUT -p udp --dport 443 -m owner ! --uid-owner \"\$UIDX\" -j REJECT 2>/dev/null; do :; done" >/dev/null 2>&1 || true
    return 1
  fi
  return 0
}

start_root_helpers() {
  : > "$BASE_DIR/transparent.log"
  : > "$BASE_DIR/dns.log"
  start_bg "$BASE_DIR/transparent.pid" "$BASE_DIR/transparent.log" \
    python3 "$BASE_DIR/helpers.py" transparent "$TRANSPARENT_PORT" "$SOCKS_PORT"
  start_bg "$BASE_DIR/dns.pid" "$BASE_DIR/dns.log" \
    python3 "$BASE_DIR/helpers.py" dns "$DNS_PORT" "$SOCKS_PORT" "$DNS_UPSTREAM" "$DNS_UPSTREAM_PORT"

  if ! wait_for_port "$TRANSPARENT_PORT" 20; then
    warn "transparent proxy did not start"
    return 1
  fi
  sleep 0.3
  if ! pid_alive "$BASE_DIR/dns.pid"; then
    warn "DNS proxy did not start"
    return 1
  fi
  return 0
}

stop_root_helpers() {
  kill_pidfile "$BASE_DIR/transparent.pid" "helpers.py transparent"
  kill_pidfile "$BASE_DIR/dns.pid" "helpers.py dns"
}

setup_root_mode() {
  if [ "$ENABLE_ROOT" = "no" ]; then
    say "Root routing: disabled (ENABLE_ROOT=no)"
    return 0
  fi

  if ! detect_root; then
    if [ "$ENABLE_ROOT" = "yes" ]; then
      warn "root requested but not available; continuing SOCKS-only"
    else
      say "Root routing: not enabled (no root; SOCKS-only mode)"
    fi
    return 0
  fi

  resolve_tunnel_ips
  : > "$BASE_DIR/root_setup.log"

  if ! start_root_helpers; then
    stop_root_helpers
    warn "root helpers failed to start; continuing SOCKS-only"
    return 0
  fi

  write_root_state

  if ! apply_root_v4_rules; then
    warn "IPv4 iptables rules failed; cleaning up and continuing SOCKS-only"
    tail -n 5 "$BASE_DIR/root_setup.log" >&2 2>/dev/null || true
    cleanup_root_rules >/dev/null 2>&1 || true
    stop_root_helpers
    return 0
  fi

  local v6_ok=0
  if apply_root_v6_rules; then
    v6_ok=1
  fi

  say "Root routing: ACTIVE (IPv4 TCP + DNS$( [ "$v6_ok" = 1 ] && echo ', IPv6 TCP + DNS' || echo ', IPv6 not intercepted' ))"
  [ "$BLOCK_QUIC" = "1" ] && say "QUIC (UDP 443): blocked for non-Termux apps (forces TCP fallback)"
  say "Note: SSH SOCKS is TCP-only; non-DNS UDP is not tunneled."

  # Best-effort end-to-end check as a non-Termux UID (root).
  local curl_bin root_ip
  curl_bin=$(command -v curl 2>/dev/null || true)
  if [ -n "$curl_bin" ]; then
    root_ip=$(run_as_root "'$curl_bin' -fsS --max-time 20 https://api.ipify.org" 2>/dev/null | tr -d '\r\n' || true)
    if [ -n "$root_ip" ]; then
      say "Root-transparent test IP: $root_ip"
    else
      warn "root-transparent test curl failed (rules may still work for apps; check logs)"
    fi
  fi
}

# ---------------------------------------------------------------------------
# High-level commands
# ---------------------------------------------------------------------------
test_socks() {
  local ip=""
  ip=$(curl -fsS --max-time 20 --socks5-hostname "127.0.0.1:$SOCKS_PORT" https://api.ipify.org 2>/dev/null | tr -d '\r\n' || true)
  printf '%s' "$ip"
  [ -n "$ip" ]
}

stop_all() {
  local quiet=${1:-}
  [ -n "$quiet" ] || say "Stopping tunnel..."

  if [ -f "$BASE_DIR/root_state.sh" ]; then
    cleanup_root_rules || true
  fi
  stop_root_helpers
  kill_pidfile "$BASE_DIR/supervisor.pid" "__supervise"
  kill_pidfile "$BASE_DIR/ssh.pid" "$TUNNEL_USER@$TUNNEL_HOST"
  rm -f "$BASE_DIR/stop"

  if [ -f "$BASE_DIR/wakelock" ]; then
    if command -v termux-wake-unlock >/dev/null 2>&1; then
      termux-wake-unlock 2>/dev/null || true
    fi
    rm -f "$BASE_DIR/wakelock"
  fi
  [ -n "$quiet" ] || say "Stopped."
}

start_all() {
  install_deps
  write_helpers

  if [ -f "$BASE_DIR/supervisor.pid" ] || [ -f "$BASE_DIR/ssh.pid" ] || \
     [ -f "$BASE_DIR/transparent.pid" ] || [ -f "$BASE_DIR/dns.pid" ] || \
     [ -f "$BASE_DIR/root_state.sh" ]; then
    stop_all quiet
  fi

  if [ "$TUNNEL_MODE" = "direct" ]; then
    EFFECTIVE_MODE="direct"
  elif [ "$TUNNEL_MODE" = "ws" ]; then
    EFFECTIVE_MODE="ws"
  else
    local probe_out
    if probe_out=$(python3 "$BASE_DIR/helpers.py" probe "$TUNNEL_HOST" "$TUNNEL_PORT" 2>&1); then
      EFFECTIVE_MODE="ws"
    else
      warn "WebSocket check failed: $probe_out"
      warn "Falling back to direct SSH on port $DIRECT_PORT"
      EFFECTIVE_MODE="direct"
    fi
  fi
  export EFFECTIVE_MODE
  printf '%s\n' "$EFFECTIVE_MODE" > "$BASE_DIR/mode"

  if command -v termux-wake-lock >/dev/null 2>&1; then
    termux-wake-lock 2>/dev/null || true
    touch "$BASE_DIR/wakelock"
  fi

  : > "$BASE_DIR/tunnel.log"
  start_bg "$BASE_DIR/supervisor.pid" "$BASE_DIR/tunnel.log" bash "$SELF" __supervise

  if ! wait_for_port "$SOCKS_PORT" 60; then
    warn "tunnel did not start"
    tail -n 20 "$BASE_DIR/tunnel.log" >&2 2>/dev/null || true
    stop_all quiet
    exit 1
  fi

  local ip="" attempt
  for attempt in 1 2 3; do
    ip=$(test_socks || true)
    [ -n "$ip" ] && break
    sleep 1
  done

  if [ -z "$ip" ]; then
    warn "SOCKS proxy started but connectivity test failed"
    tail -n 20 "$BASE_DIR/tunnel.log" >&2 2>/dev/null || true
    stop_all quiet
    exit 1
  fi

  say "Tunnel: ACTIVE"
  if [ "$EFFECTIVE_MODE" = "direct" ]; then
    say "  Server:   $TUNNEL_USER@$TUNNEL_HOST:$DIRECT_PORT (direct SSH)"
  else
    say "  Server:   $TUNNEL_USER@$TUNNEL_HOST:$TUNNEL_PORT (SSH over WebSocket)"
    if [ -n "$TUNNEL_CONNECT_HOST" ]; then
      say "  HC proxy: $TUNNEL_CONNECT_HOST:$TUNNEL_CONNECT_PORT"
    fi
  fi
  say "  SOCKS5:   127.0.0.1:$SOCKS_PORT"
  say "  Test IP:  $ip"
  say "  Logs:     $BASE_DIR/*.log"

  setup_root_mode
  say "Done. Use 'bash $SELF stop' to clean up."
}

status_all() {
  say "Base dir: $BASE_DIR"
  say "Server: $TUNNEL_USER@$TUNNEL_HOST:$TUNNEL_PORT"
  if [ -n "$TUNNEL_CONNECT_HOST" ]; then
    say "HC proxy: $TUNNEL_CONNECT_HOST:$TUNNEL_CONNECT_PORT"
  fi
  if [ -f "$BASE_DIR/mode" ]; then
    say "Mode: $(cat "$BASE_DIR/mode" 2>/dev/null)"
  fi
  if pid_alive "$BASE_DIR/supervisor.pid"; then
    say "Tunnel supervisor: running (pid $(cat "$BASE_DIR/supervisor.pid" 2>/dev/null))"
  else
    say "Tunnel supervisor: not running"
  fi
  if pid_alive "$BASE_DIR/ssh.pid"; then
    say "SSH client: running (pid $(cat "$BASE_DIR/ssh.pid" 2>/dev/null))"
  else
    say "SSH client: not running"
  fi
  if (exec 3<>"/dev/tcp/127.0.0.1/$SOCKS_PORT") 2>/dev/null; then
    say "SOCKS5 127.0.0.1:$SOCKS_PORT: listening"
  else
    say "SOCKS5 127.0.0.1:$SOCKS_PORT: not listening"
  fi
  if pid_alive "$BASE_DIR/transparent.pid"; then
    say "Transparent TCP proxy: running (port $TRANSPARENT_PORT)"
  else
    say "Transparent TCP proxy: not running"
  fi
  if pid_alive "$BASE_DIR/dns.pid"; then
    say "DNS bridge: running (port $DNS_PORT)"
  else
    say "DNS bridge: not running"
  fi
  if [ -f "$BASE_DIR/root_state.sh" ]; then
    say "Root routing: active (iptables rules installed)"
  else
    say "Root routing: inactive"
  fi
}

test_all() {
  local ip
  ip=$(test_socks || true)
  if [ -n "$ip" ]; then
    say "SOCKS proxy works. Exit IP through tunnel: $ip"
  else
    warn "SOCKS proxy test failed"
    return 1
  fi
  if [ -f "$BASE_DIR/root_state.sh" ]; then
    detect_root >/dev/null 2>&1 || true
    local curl_bin root_ip
    curl_bin=$(command -v curl 2>/dev/null || true)
    if [ "${ROOT_OK:-0}" -eq 1 ] && [ -n "$curl_bin" ]; then
      root_ip=$(run_as_root "'$curl_bin' -fsS --max-time 20 https://api.ipify.org" 2>/dev/null | tr -d '\r\n' || true)
      if [ -n "$root_ip" ]; then
        say "Root-transparent test IP: $root_ip"
      else
        warn "Root-transparent curl test failed"
      fi
    fi
  fi
}

logs_all() {
  local f
  for f in "$BASE_DIR/tunnel.log" "$BASE_DIR/transparent.log" "$BASE_DIR/dns.log"; do
    if [ -f "$f" ]; then
      say "==> $f <=="
      tail -n 40 "$f"
    fi
  done
}

usage() {
  cat <<EOF
Usage: bash $SELF [command]

Commands:
  start (default)  Install deps if needed, write helpers, start tunnel and root routing
  stop             Remove iptables rules, kill tunnel and helper processes
  restart          stop + start
  status           Show running processes/ports
  test             Test SOCKS (and root-transparent routing if active)
  logs             Show recent logs

Environment overrides:
  TUNNEL_HOST=$TUNNEL_HOST  TUNNEL_PORT=$TUNNEL_PORT
  TUNNEL_CONNECT_HOST=$TUNNEL_CONNECT_HOST  TUNNEL_CONNECT_PORT=$TUNNEL_CONNECT_PORT
  TUNNEL_USER=$TUNNEL_USER  TUNNEL_PASS=$TUNNEL_PASS
  TUNNEL_PAYLOAD=(HTTP Custom payload; supports [crlf],[host],[ua],[split],...)
  TUNNEL_UA=$TUNNEL_UA
  TUNNEL_MODE=$TUNNEL_MODE (auto|ws|direct)  DIRECT_PORT=$DIRECT_PORT
  SOCKS_PORT=$SOCKS_PORT  TRANSPARENT_PORT=$TRANSPARENT_PORT  DNS_PORT=$DNS_PORT
  DNS_UPSTREAM=$DNS_UPSTREAM  DNS_UPSTREAM_PORT=$DNS_UPSTREAM_PORT
  ENABLE_ROOT=$ENABLE_ROOT (auto|yes|no)  BLOCK_QUIC=$BLOCK_QUIC (1|0)
EOF
}

cmd="${1:-start}"
case "$cmd" in
  __supervise)
    supervise
    ;;
  start)
    start_all
    ;;
  stop)
    stop_all
    ;;
  restart)
    stop_all quiet
    start_all
    ;;
  status)
    status_all
    ;;
  test)
    test_all
    ;;
  logs)
    logs_all
    ;;
  help|-h|--help)
    usage
    ;;
  *)
    warn "unknown command: $cmd"
    usage
    exit 2
    ;;
esac
