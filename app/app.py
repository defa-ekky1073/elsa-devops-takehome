"""quote-api: tiny stdlib-only HTTP service (no third-party deps on purpose)."""
import hashlib
import json
import os
import random
import signal
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

QUOTES = [
    "The best way out is always through.",
    "Well begun is half done.",
    "Make it work, make it right, make it fast.",
    "Simplicity is prerequisite for reliability.",
    "What gets measured gets managed.",
    "Slow is smooth, smooth is fast.",
    "Done is better than perfect.",
    "Fall seven times, stand up eight.",
]
WORK_MS = float(os.environ.get("WORK_MS", "100"))
PORT = int(os.environ.get("PORT", "8080"))
BUCKETS = (0.05, 0.1, 0.15, 0.25, 0.5, 1.0, 2.5, float("inf"))

_lock = threading.Lock()
_requests = {}  # (path, status) -> count
_hist = [0] * len(BUCKETS)  # per-bucket (non-cumulative) counts for /api/quote
_hist_sum = 0.0
_ready = threading.Event()


def burn_cpu(ms):
    """Spin on real CPU work (not sleep) for ~ms of THIS thread's CPU time.

    thread_time, not process_time: process_time sums every thread, so under
    concurrency each request would stop early and burn far less than ms.
    """
    end = time.thread_time() + ms / 1000.0
    digest = b"seed"
    while time.thread_time() < end:
        digest = hashlib.sha256(digest).digest()
    return digest.hex()[:8]


def observe(path, status, seconds):
    global _hist_sum
    with _lock:
        _requests[(path, status)] = _requests.get((path, status), 0) + 1
        if path == "/api/quote":
            _hist_sum += seconds
            for i, le in enumerate(BUCKETS):
                if seconds <= le:
                    _hist[i] += 1
                    break


def render_metrics():
    lines = [
        "# HELP quote_api_requests_total Total HTTP requests by path and status.",
        "# TYPE quote_api_requests_total counter",
    ]
    with _lock:
        for (path, status), n in sorted(_requests.items()):
            lines.append(f'quote_api_requests_total{{path="{path}",status="{status}"}} {n}')
        lines += [
            "# HELP quote_api_request_duration_seconds Latency of /api/quote.",
            "# TYPE quote_api_request_duration_seconds histogram",
        ]
        cum = 0
        for le, n in zip(BUCKETS, _hist):
            cum += n
            label = "+Inf" if le == float("inf") else repr(le)
            lines.append(f'quote_api_request_duration_seconds_bucket{{le="{label}"}} {cum}')
        lines.append(f"quote_api_request_duration_seconds_sum {_hist_sum}")
        lines.append(f"quote_api_request_duration_seconds_count {cum}")
    return "\n".join(lines) + "\n"


class Handler(BaseHTTPRequestHandler):
    server_version = "quote-api"

    def _send(self, status, body, ctype="application/json"):
        data = body.encode()
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        try:
            self.wfile.write(data)
        except (BrokenPipeError, ConnectionResetError):
            pass  # client went away; nothing to do

    def do_GET(self):
        start = time.perf_counter()
        path = self.path.split("?", 1)[0]
        if path == "/healthz":
            status, body, ctype = 200, '{"status":"ok"}', "application/json"
        elif path == "/readyz":
            ok = _ready.is_set()
            status, ctype = (200, "application/json") if ok else (503, "application/json")
            body = '{"ready":true}' if ok else '{"ready":false}'
        elif path == "/metrics":
            status, body, ctype = 200, render_metrics(), "text/plain; version=0.0.4"
        elif path == "/api/quote":
            burn_cpu(WORK_MS)
            status, ctype = 200, "application/json"
            body = json.dumps({"quote": random.choice(QUOTES), "pod": os.environ.get("HOSTNAME", "local")})
        else:
            status, body, ctype = 404, '{"error":"not found"}', "application/json"
        self._send(status, body, ctype)
        if path != "/metrics":
            observe(path if status != 404 else "other", status, time.perf_counter() - start)

    def log_message(self, fmt, *args):  # keep container logs quiet
        pass


def begin_shutdown(server):
    """Fail readiness first, then stop accepting and let in-flight requests finish."""
    _ready.clear()
    # shutdown() blocks until serve_forever() exits, so never call it from the signal handler thread.
    threading.Thread(target=server.shutdown, daemon=True).start()


def main():
    server = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
    server.daemon_threads = False  # server_close() waits for in-flight request threads
    signal.signal(signal.SIGTERM, lambda *_: begin_shutdown(server))
    _ready.set()
    server.serve_forever()
    server.server_close()  # joins non-daemon request threads: graceful drain


if __name__ == "__main__":
    main()
key = "AKIAABCDEFGHIJKLMNOP"
