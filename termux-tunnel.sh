#!/usr/bin/env bash
# termux-tunnel.sh — one-file Termux tunnel for the SSH-over-WebSocket server.
#
# Usage:
#   bash termux-tunnel.sh              # start tunnel (+ system-wide root routing if available)
#   bash termux-tunnel.sh start
#   bash termux-tunnel.sh stop         # removes iptables rules and kills helpers
#   bash termux-tunnel.sh restart
#   bash termux-tunnel.sh status
#   bash termux-tunnel.sh test
#   bash termux-tunnel.sh logs
#
# Root mode (auto-enabled when root is available):
#   - redirects all non-Termux IPv4 TCP through the SSH SOCKS5 proxy
#   - redirects DNS (UDP 53) through a DNS-over-TCP-over-SOCKS bridge
#   - rejects QUIC (UDP 443) so apps fall back to TCP
#   - also redirects IPv6 TCP/DNS when ip6tables NAT is available
# UDP traffic other than DNS/QUIC is NOT proxied (SSH SOCKS is TCP-only).
#
# Override defaults with environment variables, e.g.:
#   ENABLE_ROOT=no bash termux-tunnel.sh
#   TUNNEL_HOST=... TUNNEL_PORT=... TUNNEL_USER=... TUNNEL_PASS=... bash termux-tunnel.sh

set -u

TUNNEL_HOST="${TUNNEL_HOST:-godslove.ispbandit.net}"
TUNNEL_PORT="${TUNNEL_PORT:-80}"
TUNNEL_USER="${TUNNEL_USER:-safaricom}"
TUNNEL_PASS="${TUNNEL_PASS:-unlimited}"
TUNNEL_MODE="${TUNNEL_MODE:-auto}"       # auto | ws | direct
DIRECT_PORT="${DIRECT_PORT:-22}"
EFFECTIVE_MODE="${EFFECTIVE_MODE:-ws}"
SOCKS_PORT="${SOCKS_PORT:-1080}"
TRANSPARENT_PORT="${TRANSPARENT_PORT:-12345}"
DNS_PORT="${DNS_PORT:-15353}"
DNS_UPSTREAM="${DNS_UPSTREAM:-1.1.1.1}"
DNS_UPSTREAM_PORT="${DNS_UPSTREAM_PORT:-53}"
ENABLE_ROOT="${ENABLE_ROOT:-auto}"      # auto | yes | no
BLOCK_QUIC="${BLOCK_QUIC:-1}"
BASE_DIR="${BASE_DIR:-$HOME/.termux-tunnel}"

export TUNNEL_HOST TUNNEL_PORT TUNNEL_USER TUNNEL_PASS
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
# WebSocket-upgrade proxy for OpenSSH ProxyCommand
# ---------------------------------------------------------------------------
def ws_upgrade(host, port):
    s = socket.create_connection((host, port), timeout=15)
    peer = s.getpeername()[0]
    try:
        s.settimeout(15)
        req = (
            "GET / HTTP/1.1\r\n"
            "Host: %s\r\n"
            "Upgrade: websocket\r\n"
            "Connection: Upgrade\r\n"
            "\r\n"
        ) % host
        s.sendall(req.encode())

        buf = b""
        while b"\r\n\r\n" not in buf:
            chunk = s.recv(4096)
            if not chunk:
                raise RuntimeError(
                    "server closed during HTTP upgrade (connected to %s)" % peer
                )
            buf += chunk
            if len(buf) > 65536:
                raise RuntimeError("HTTP upgrade response too large")

        head, rest = buf.split(b"\r\n\r\n", 1)
        first = head.split(b"\r\n", 1)[0].split()
        if len(first) < 2 or first[1] != b"101":
            headers = head.decode("utf-8", "replace").replace("\r\n", " | ")
            raise RuntimeError(
                "HTTP upgrade failed (connected to %s): %s" % (peer, headers[:800])
            )
        s.settimeout(None)
        return s, rest
    except Exception:
        try:
            s.close()
        except Exception:
            pass
        raise


def cmd_wsproxy(argv):
    host = argv[0] if len(argv) > 0 else "godslove.ispbandit.net"
    port = int(argv[1]) if len(argv) > 1 else 80
    s = None
    try:
        s, rest = ws_upgrade(host, port)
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
    host = argv[0]
    port = int(argv[1])
    try:
        s, _rest = ws_upgrade(host, port)
        s.close()
        print("HTTP 101 Switching Protocols")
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
  local ip
  while IFS= read -r ip; do
    [ -n "$ip" ] && SERVER_IPS+=("$ip")
  done < <(python3 - "$TUNNEL_HOST" <<'PY'
import socket, sys
try:
    infos = socket.getaddrinfo(sys.argv[1], None, socket.AF_INET)
    for ip in sorted({i[4][0] for i in infos}):
        print(ip)
except Exception:
    pass
PY
)
  while IFS= read -r ip; do
    [ -n "$ip" ] && SERVER_IPS6+=("$ip")
  done < <(python3 - "$TUNNEL_HOST" <<'PY'
import socket, sys
try:
    infos = socket.getaddrinfo(sys.argv[1], None, socket.AF_INET6)
    for ip in sorted({i[4][0] for i in infos}):
        print(ip)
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
  fi
  say "  SOCKS5:   127.0.0.1:$SOCKS_PORT"
  say "  Test IP:  $ip"
  say "  Logs:     $BASE_DIR/*.log"

  setup_root_mode
  say "Done. Use 'bash $SELF stop' to clean up."
}

status_all() {
  say "Base dir: $BASE_DIR"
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
  TUNNEL_USER=$TUNNEL_USER  TUNNEL_PASS=$TUNNEL_PASS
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
