#!/usr/bin/python3
"""mac-cam web front.

Serves the sign-in page and the viewer page, remembers a signed-in browser
with a long-lived cookie, and passes the video requests on to MediaMTX,
which listens on this Mac only.

Standard library only. Settings come from config.env next to this folder:
CAM_USER, CAM_PASS and CAM_SECRET (all created by bin/install.sh).
"""

import hashlib
import hmac
import http.client
import os
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WEB = os.path.join(ROOT, "web")
LISTEN = ("0.0.0.0", int(os.environ.get("CAM_WEB_PORT", "8888")))
UPSTREAM = ("127.0.0.1", int(os.environ.get("CAM_HLS_PORT", "8889")))
STREAM = "/cam"          # MediaMTX path name; the same on every Mac
COOKIE = "maccam"
REMEMBER_SECONDS = 365 * 24 * 3600

# Sign-in attempts: after MAX_FAILS wrong tries inside WINDOW seconds, every
# attempt is refused until the window has passed.
MAX_FAILS = 10
WINDOW = 600
_fails = []
_fails_lock = threading.Lock()


def read_config():
    cfg = {}
    with open(os.path.join(ROOT, "config.env")) as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, value = line.split("=", 1)
            cfg[key.strip()] = value.strip().strip('"').strip("'")
    for key in ("CAM_USER", "CAM_PASS", "CAM_SECRET"):
        if not cfg.get(key):
            sys.exit("config.env is missing %s: run bin/install.sh" % key)
    return cfg


CFG = read_config()
# Address of the pages: /cam by default. Give each Mac its own CAM_PATH when
# several share one public server.
PREFIX = "/" + CFG.get("CAM_PATH", "cam").strip("/")
if not PREFIX[1:].replace("-", "").replace("_", "").isalnum():
    sys.exit("CAM_PATH may only contain letters, digits, - and _")
# Changing the password also signs every browser out.
KEY = hashlib.sha256((CFG["CAM_SECRET"] + "\n" + CFG["CAM_PASS"]).encode()).digest()


def sign(expires):
    return hmac.new(KEY, str(expires).encode(), hashlib.sha256).hexdigest()


def make_token():
    expires = int(time.time()) + REMEMBER_SECONDS
    return "%d.%s" % (expires, sign(expires))


def token_ok(token):
    try:
        expires, mac = token.split(".", 1)
        expires = int(expires)
    except ValueError:
        return False
    return expires > time.time() and hmac.compare_digest(mac, sign(expires))


def too_many_fails():
    now = time.time()
    with _fails_lock:
        _fails[:] = [t for t in _fails if now - t < WINDOW]
        return len(_fails) >= MAX_FAILS


def page(name):
    with open(os.path.join(WEB, name), "rb") as f:
        return f.read()


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "mac-cam"
    sys_version = ""

    def log_message(self, fmt, *args):
        # Log sign-ins and errors only, not every video segment.
        pass

    def note(self, text):
        who = self.headers.get("X-Forwarded-For") or self.client_address[0]
        sys.stderr.write("%s %s %s\n" % (time.strftime("%Y-%m-%d %H:%M:%S"), who, text))
        sys.stderr.flush()

    # ---- helpers -------------------------------------------------------

    def signed_in(self):
        for part in (self.headers.get("Cookie") or "").split(";"):
            name, _, value = part.strip().partition("=")
            if name == COOKIE and token_ok(value):
                return True
        return False

    def is_https(self):
        return self.headers.get("X-Forwarded-Proto", "").lower() == "https"

    def send_body(self, status, body, ctype="text/html; charset=utf-8", headers=()):
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        for name, value in headers:
            self.send_header(name, value)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def redirect(self, where, headers=()):
        self.send_response(303)
        self.send_header("Location", where)
        self.send_header("Content-Length", "0")
        self.send_header("Cache-Control", "no-store")
        for name, value in headers:
            self.send_header(name, value)
        self.end_headers()

    def cookie(self, value, max_age):
        parts = ["%s=%s" % (COOKIE, value), "Path=%s/" % PREFIX, "Max-Age=%d" % max_age,
                 "HttpOnly", "SameSite=Lax"]
        if self.is_https():
            parts.append("Secure")
        return ("Set-Cookie", "; ".join(parts))

    # ---- routes --------------------------------------------------------

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path in ("/", PREFIX):
            return self.redirect(PREFIX + "/")
        if path == PREFIX + "/":
            if self.signed_in():
                return self.send_body(200, page("viewer.html"))
            return self.send_body(200, page("login.html"))
        if path == PREFIX + "/manifest.json":
            return self.send_body(200, page("manifest.json"), "application/manifest+json")
        if path.startswith(PREFIX + "/"):
            if not self.signed_in():
                return self.send_body(401, b"sign in first\n", "text/plain")
            return self.proxy()
        self.send_body(404, b"not found\n", "text/plain")

    do_HEAD = do_GET

    def do_POST(self):
        path = self.path.split("?", 1)[0]
        length = min(int(self.headers.get("Content-Length") or 0), 4096)
        form = parse_qs(self.rfile.read(length).decode("utf-8", "replace"))
        if path == PREFIX + "/login":
            return self.login(form)
        if path == PREFIX + "/logout":
            return self.redirect(PREFIX + "/", [self.cookie("", 0)])
        self.send_body(404, b"not found\n", "text/plain")

    def login(self, form):
        if too_many_fails():
            self.note("sign-in refused: too many wrong tries")
            return self.redirect(PREFIX + "/?e=wait")
        user = (form.get("username") or [""])[0].strip()
        password = (form.get("password") or [""])[0]
        good = hmac.compare_digest(user.encode(), CFG["CAM_USER"].encode()) and \
            hmac.compare_digest(password.encode(), CFG["CAM_PASS"].encode())
        if not good:
            with _fails_lock:
                _fails.append(time.time())
            time.sleep(1)
            self.note("sign-in failed")
            return self.redirect(PREFIX + "/?e=wrong")
        self.note("signed in")
        self.redirect(PREFIX + "/", [self.cookie(make_token(), REMEMBER_SECONDS)])

    def proxy(self):
        """Pass a video request to MediaMTX and return its answer unchanged."""
        try:
            conn = http.client.HTTPConnection(UPSTREAM[0], UPSTREAM[1], timeout=30)
            headers = {k: v for k, v in self.headers.items()
                       if k.lower() not in ("host", "connection", "accept-encoding", "authorization")}
            conn.request(self.command, STREAM + self.path[len(PREFIX):], headers=headers)
            resp = conn.getresponse()
            body = resp.read()
        except OSError:
            return self.send_body(502, b"camera service is not answering\n", "text/plain")
        finally:
            try:
                conn.close()
            except Exception:
                pass
        self.send_response(resp.status)
        for name, value in resp.getheaders():
            if name.lower() in ("connection", "transfer-encoding", "content-length", "keep-alive", "server"):
                continue
            if name.lower() == "location" and value.startswith(STREAM + "/"):
                value = PREFIX + value[len(STREAM):]
            self.send_header(name, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)


class Server(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def handle_error(self, request, client_address):
        # A viewer closing the page mid-request is normal: keep the log quiet.
        if isinstance(sys.exc_info()[1], (ConnectionError, TimeoutError)):
            return
        super().handle_error(request, client_address)


if __name__ == "__main__":
    print("mac-cam web on %s:%d, video from %s:%d" % (LISTEN + UPSTREAM), flush=True)
    Server(LISTEN, Handler).serve_forever()
