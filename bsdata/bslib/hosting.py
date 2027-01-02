"""Static serving and public Cloudflare Quick Tunnel hosting for the viewer."""

from __future__ import annotations

import functools
import http.server
import re
import shutil
import socket
import subprocess
import threading
from pathlib import Path

TRYCLOUDFLARE_RE = re.compile(r"https://[a-z0-9-]+\.trycloudflare\.com")


class QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass


def _make_server(viewer_dir, port=8000):
    handler = functools.partial(QuietHandler, directory=str(viewer_dir))
    server = http.server.ThreadingHTTPServer(("127.0.0.1", port), handler)
    return server


def _start_tunnel(port: int, tunnel_bin: str, log=print):
    exe = shutil.which(tunnel_bin) or (
        tunnel_bin if Path(tunnel_bin).is_file() else None
    )
    if not exe:
        raise RuntimeError(
            "cloudflared not found (%s). Install it or pass --tunnel-bin; "
            "use --no-tunnel only for local debugging." % tunnel_bin
        )
    proc = subprocess.Popen(
        [
            exe,
            "tunnel",
            "--url",
            "http://127.0.0.1:%d" % port,
            "--no-autoupdate",
        ],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        bufsize=1,
    )
    ready = threading.Event()
    url_box = {"url": None}

    def reader():
        for line in proc.stdout:
            match = TRYCLOUDFLARE_RE.search(line)
            if match and not url_box["url"]:
                url_box["url"] = match.group(0)
                log("Public URL:", match.group(0))
                ready.set()
        ready.set()

    threading.Thread(target=reader, daemon=True).start()
    ready.wait(timeout=45)
    if not url_box["url"]:
        proc.terminate()
        raise RuntimeError("cloudflared did not report a public URL")
    return proc, url_box["url"]


def serve_viewer(
    viewer_dir,
    port=8000,
    public=True,
    tunnel_bin="cloudflared",
    log=print,
) -> None:
    """Serve the viewer; with ``public=True`` expose it via Quick Tunnel."""
    viewer = Path(viewer_dir)
    if not (viewer / "index.html").is_file():
        raise FileNotFoundError("index.html not found in %s" % viewer)
    server = _make_server(viewer, port)
    actual_port = server.server_address[1]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    tunnel = None
    try:
        if public:
            tunnel, _url = _start_tunnel(actual_port, tunnel_bin, log=log)
            log("Serving %s publicly. Press Ctrl+C to stop." % viewer)
        else:
            log("Local server active on port %d (debug only)." % actual_port)
        thread.join()
    except KeyboardInterrupt:
        pass
    finally:
        if tunnel:
            tunnel.terminate()
            try:
                tunnel.wait(timeout=10)
            except Exception:
                tunnel.kill()
        server.shutdown()
        server.server_close()
