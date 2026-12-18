#!/usr/bin/python3
"""mac-cam web front.

Serves the sign-in page and the viewer page, remembers a signed-in browser
with a long-lived cookie, and passes the video requests on to MediaMTX,
which listens on this Mac only.

Standard library only. Settings come from config.env next to this folder:
CAM_USER, CAM_PASS and CAM_SECRET (all created by bin/install.sh), plus
CAM_USER_<n> / CAM_PASS_<n> for more people (bin/add-user.sh adds them).

It also notes who is fetching video and writes their names to
run/viewers.json, which the screen overlay shows.
"""

import base64
import hashlib
import hmac
import http.client
import json
import os
import re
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

# Who is watching: a browser counts as watching while it fetches video, and
# for WATCH_GRACE seconds after its last request.
VIEWERS_FILE = os.path.join(ROOT, "run", "viewers.json")
WATCH_GRACE = 8
_watching = {}           # cookie value -> [name, since, last request]
_watch_lock = threading.Lock()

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


def read_accounts(cfg):
    """Return {folded name: (name, password)}: CAM_USER first, then CAM_USER_<n>."""
    pairs = [("CAM_USER", "CAM_PASS")]
    numbers = sorted(int(m.group(1)) for m in
                     (re.match(r"CAM_USER_(\d+)$", k) for k in cfg) if m)
    pairs += [("CAM_USER_%d" % n, "CAM_PASS_%d" % n) for n in numbers]
    accounts = {}
    for user_key, pass_key in pairs:
        name, password = cfg.get(user_key, "").strip(), cfg.get(pass_key, "")
        if not name or not password:
            sys.stderr.write("config.env: %s has no %s, skipped\n" % (user_key, pass_key))
            continue
        if name.casefold() in accounts:
            sys.stderr.write("config.env: user name %r is used twice, %s skipped\n" % (name, user_key))
            continue
        accounts[name.casefold()] = (name, password)
    return accounts


CFG = read_config()
ACCOUNTS = read_accounts(CFG)
# Address of the pages: /cam by default. Give each Mac its own CAM_PATH when
# several share one public server.
PREFIX = "/" + CFG.get("CAM_PATH", "cam").strip("/")
if not PREFIX[1:].replace("-", "").replace("_", "").isalnum():
    sys.exit("CAM_PATH may only contain letters, digits, - and _")


# Cookie: <name in base64url>.<expiry>.<signature>. Each account signs with a
# key made from its own name and password, so changing one password (or
# deleting the account) signs out only that person's browsers.
def account_key(name, password):
    return hashlib.sha256((CFG["CAM_SECRET"] + "\n" + name + "\n" + password).encode()).digest()


def sign(key, text):
    return hmac.new(key, text.encode(), hashlib.sha256).hexdigest()


def make_token(name, password):
    tag = base64.urlsafe_b64encode(name.encode()).decode().rstrip("=")
    body = "%s.%d" % (tag, int(time.time()) + REMEMBER_SECONDS)
    return body + "." + sign(account_key(name, password), body)


# Cookies made before named accounts: <expiry>.<signature>, for CAM_USER.
LEGACY_KEY = hashlib.sha256((CFG["CAM_SECRET"] + "\n" + CFG["CAM_PASS"]).encode()).digest()


def token_user(token):
    """Return the account name a cookie belongs to, or None."""
    parts = token.split(".")
    try:
        expires = int(parts[-2])
    except (ValueError, IndexError):
        return None
    if expires <= time.time():
        return None
    if len(parts) == 2:
        if hmac.compare_digest(parts[1], sign(LEGACY_KEY, parts[0])):
            return CFG["CAM_USER"].strip()
        return None
    if len(parts) != 3:
        return None
    try:
        tag = parts[0]
        name = base64.urlsafe_b64decode(tag + "=" * (-len(tag) % 4)).decode()
    except (ValueError, UnicodeDecodeError):
        return None
    account = ACCOUNTS.get(name.casefold())
    if not account or account[0] != name:
        return None
    good = sign(account_key(*account), parts[0] + "." + parts[1])
    return name if hmac.compare_digest(parts[2], good) else None


def note(who, text):
    sys.stderr.write("%s %s %s\n" % (time.strftime("%Y-%m-%d %H:%M:%S"), who, text))
    sys.stderr.flush()


def seen(token, name, client):
    now = time.time()
    with _watch_lock:
        entry = _watching.get(token)
        if entry:
            entry[2] = now
            return
        _watching[token] = [name, now, now]
    note(client, "%s started watching" % name)


def write_viewers(viewers):
    tmp = VIEWERS_FILE + ".tmp"
    with open(tmp, "w") as f:
        json.dump({"updated": time.time(), "viewers": viewers}, f)
    os.replace(tmp, VIEWERS_FILE)


def watch_loop():
    """Once a second: drop browsers that went quiet, write run/viewers.json."""
    os.makedirs(os.path.dirname(VIEWERS_FILE), exist_ok=True)
    write_viewers([])
    was_empty = True
    while True:
        time.sleep(1)
        now = time.time()
        gone = []
        with _watch_lock:
            for token, (name, since, last) in list(_watching.items()):
                if now - last > WATCH_GRACE:
                    gone.append(name)
                    del _watching[token]
            viewers = sorted(({"name": n, "since": int(s)} for n, s, _ in _watching.values()),
                             key=lambda v: v["since"])
        for name in gone:
            note("-", "%s stopped watching" % name)
        # Rewritten every second while anyone watches, so the overlay can
        # tell a fresh list from one left behind by a stopped server.
        if viewers or not was_empty:
            try:
                write_viewers(viewers)
            except OSError as e:
                note("-", "cannot write %s: %s" % (VIEWERS_FILE, e))
        was_empty = not viewers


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

    def client(self):
        return self.headers.get("X-Forwarded-For") or self.client_address[0]

    def note(self, text):
        note(self.client(), text)

    # ---- helpers -------------------------------------------------------

    def session(self):
        """Return (account name, cookie value) of a signed-in browser, else (None, None)."""
        for part in (self.headers.get("Cookie") or "").split(";"):
            name, _, value = part.strip().partition("=")
            if name == COOKIE:
                user = token_user(value)
                if user:
                    return user, value
        return None, None

    def signed_in(self):
        return self.session()[0] is not None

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
            user, token = self.session()
            if not user:
                return self.send_body(401, b"sign in first\n", "text/plain")
            if self.command == "GET":
                seen(token, user, self.client())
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
        typed = (form.get("username") or [""])[0].strip()
        password = (form.get("password") or [""])[0]
        # User names match without regard to upper and lower case.
        account = ACCOUNTS.get(typed.casefold())
        good = account is not None and \
            hmac.compare_digest(password.encode(), account[1].encode())
        if not good:
            with _fails_lock:
                _fails.append(time.time())
            time.sleep(1)
            self.note("sign-in failed (%s)" % ("user " + account[0] if account else "unknown user"))
            return self.redirect(PREFIX + "/?e=wrong")
        self.note("%s signed in" % account[0])
        self.redirect(PREFIX + "/", [self.cookie(make_token(*account), REMEMBER_SECONDS)])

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
    print("mac-cam web on %s:%d, video from %s:%d, %d account(s)"
          % (LISTEN + UPSTREAM + (len(ACCOUNTS),)), flush=True)
    threading.Thread(target=watch_loop, daemon=True).start()
    Server(LISTEN, Handler).serve_forever()
