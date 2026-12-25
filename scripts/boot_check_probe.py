#!/usr/bin/env python3
"""Probes a booted production release over plain TCP. Standard library only.

Every probe prints one line "PROBE<TAB>name<TAB>ok|FAIL|skip<TAB>ms<TAB>detail" and the script
exits 1 when a probe that was not skipped failed. It prints no cookie, token or page body.
"""
import base64, html, http.client, json, os, re, socket, struct, sys, time, urllib.parse

ADDR = os.environ.get("APP_ADDR", "127.0.0.1")
PORT = int(os.environ.get("APP_PORT", "4000"))
PUBLIC = os.environ.get("PUBLIC_URL", "http://localhost:4000").rstrip("/")
PUBLIC_HOST = urllib.parse.urlsplit(PUBLIC).netloc
PROXY_HOST = os.environ.get("PROXY_HOST", "app.boot.test")
RELEASE = os.environ.get("EXPECT_RELEASE", "")
EMAIL = os.environ.get("SEED_EMAIL", "")
PASSWORD = os.environ.get("SEED_PASSWORD", "")
INVOICE_ID = os.environ.get("INVOICE_ID", "")
SIGNED_IN_PATH = os.environ.get("SIGNED_IN_PATH", "/fakturowanie")
results = []


def record(name, ok, started, detail=""):
    ms = int((time.time() - started) * 1000)
    state = {True: "ok", False: "FAIL", None: "skip"}[ok]
    results.append((name, ok))
    print(f"PROBE\t{name}\t{state}\t{ms}\t{detail}", flush=True)


def request(method, path, jar=None, body=None, headers=None, host=None, timeout=60):
    conn = http.client.HTTPConnection(ADDR, PORT, timeout=timeout)
    hdrs = {"Host": host or PUBLIC_HOST, "User-Agent": "boot-probe", "Accept": "text/html,*/*"}
    if jar:
        hdrs["Cookie"] = "; ".join(f"{k}={v}" for k, v in jar.items())
    hdrs.update(headers or {})
    conn.request(method, path, body=body, headers=hdrs)
    resp = conn.getresponse()
    data = resp.read()
    if jar is not None:
        for cookie in resp.msg.get_all("Set-Cookie") or []:
            name, _, value = cookie.split(";", 1)[0].partition("=")
            jar[name.strip()] = value.strip()
    conn.close()
    return resp, data


def attr(tag, name):
    found = re.search(r'\b' + re.escape(name) + r'="([^"]*)"', tag)
    return html.unescape(found.group(1)) if found else None


def csrf_of(page):
    found = re.search(r'<meta[^>]*name="csrf-token"[^>]*>', page)
    return attr(found.group(0), "content") if found else None


def main_view(page):
    found = re.search(r'<[a-z]+[^>]*\bdata-phx-main\b[^>]*>', page)
    if not found:
        return None
    tag = found.group(0)
    return {"id": attr(tag, "id"), "session": attr(tag, "data-phx-session"), "static": attr(tag, "data-phx-static")}


class WebSocket:
    def __init__(self, path, jar, origin):
        self.sock = socket.create_connection((ADDR, PORT), timeout=30)
        key = base64.b64encode(os.urandom(16)).decode()
        lines = [f"GET {path} HTTP/1.1", f"Host: {PUBLIC_HOST}", "Upgrade: websocket", "Connection: Upgrade",
                 f"Sec-WebSocket-Key: {key}", "Sec-WebSocket-Version: 13", f"Origin: {origin}", "User-Agent: boot-probe"]
        if jar:
            lines.append("Cookie: " + "; ".join(f"{k}={v}" for k, v in jar.items()))
        self.sock.sendall(("\r\n".join(lines) + "\r\n\r\n").encode())
        self.buffer = b""
        while b"\r\n\r\n" not in self.buffer:
            chunk = self.sock.recv(4096)
            if not chunk:
                break
            self.buffer += chunk
        head, _, self.buffer = self.buffer.partition(b"\r\n\r\n")
        self.status = head.split(b"\r\n", 1)[0].decode(errors="replace")

    def send(self, payload):
        data = json.dumps(payload).encode()
        mask = os.urandom(4)
        head = bytes([0x81])
        if len(data) < 126:
            head += bytes([0x80 | len(data)])
        elif len(data) < 65536:
            head += bytes([0x80 | 126]) + struct.pack(">H", len(data))
        else:
            head += bytes([0x80 | 127]) + struct.pack(">Q", len(data))
        self.sock.sendall(head + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(data)))

    def _read(self, count):
        while len(self.buffer) < count:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise ConnectionError("socket closed")
            self.buffer += chunk
        data, self.buffer = self.buffer[:count], self.buffer[count:]
        return data

    def receive(self, timeout):
        """Returns the next text message as a decoded JSON value, or None on timeout or close."""
        self.sock.settimeout(timeout)
        message = b""
        try:
            while True:
                first, second = self._read(2)
                length = second & 0x7F
                if length == 126:
                    length = struct.unpack(">H", self._read(2))[0]
                elif length == 127:
                    length = struct.unpack(">Q", self._read(8))[0]
                payload = self._read(length)
                opcode = first & 0x0F
                if opcode == 8:
                    return None
                if opcode == 9:
                    self.sock.sendall(bytes([0x8A, 0x80]) + os.urandom(4))
                    continue
                if opcode in (0, 1, 2):
                    message += payload
                    if first & 0x80:
                        return json.loads(message.decode())
        except (socket.timeout, TimeoutError, ConnectionError):
            return None


def live_view(name, path, jar, page, settle=4.0):
    """Joins the page's main LiveView over a websocket and waits for errors after the mount."""
    started = time.time()
    view, csrf = main_view(page), csrf_of(page)
    if not view or not view["id"] or not view["session"] or not csrf:
        return record(name, False, started, "the page has no main LiveView or no CSRF token")
    query = urllib.parse.urlencode({"_csrf_token": csrf, "_mounts": 0, "_mount_attempts": 0, "vsn": "2.0.0"})
    try:
        ws = WebSocket(f"/live/websocket?{query}", jar, PUBLIC)
        if " 101" not in ws.status:
            return record(name, False, started, f"websocket upgrade refused: {ws.status}")
        topic = "lv:" + view["id"]
        ws.send(["1", "1", topic, "phx_join", {
            "url": PUBLIC + path, "session": view["session"], "static": view["static"], "sticky": False,
            "params": {"_csrf_token": csrf, "_mounts": 0, "_mount_attempts": 0, "_live_referer": None}}])
        reply = None
        deadline = time.time() + 30
        while time.time() < deadline:
            message = ws.receive(deadline - time.time())
            if message is None:
                break
            if message[2] == topic and message[3] == "phx_reply" and message[1] == "1":
                reply = message[4]
                break
        if reply is None:
            return record(name, False, started, "no reply to the join within 30 s")
        if reply.get("status") != "ok":
            return record(name, False, started, "join refused: " + json.dumps(reply.get("response"))[:200])
        joined_ms = int((time.time() - started) * 1000)
        rendered = len(json.dumps(reply.get("response", {}).get("rendered", {})))
        events, diffs = [], 0
        end = time.time() + settle
        while time.time() < end:
            message = ws.receive(max(0.05, end - time.time()))
            if message is None:
                break
            events.append(message[3])
            diffs += message[3] == "diff"
        bad = [event for event in events if event in ("phx_error", "phx_close")]
        detail = f"joined in {joined_ms} ms, rendered {rendered} bytes, {diffs} diffs after the mount"
        record(name, not bad, started, detail + (f", then {bad[0]}" if bad else ""))
    except Exception as error:  # noqa: BLE001 - a probe reports, it does not crash
        record(name, False, started, f"{type(error).__name__}: {error}"[:200])


def run():
    # 1. Health: database, Oban and Gotenberg.
    started = time.time()
    try:
        resp, data = request("GET", "/health", host="127.0.0.1:4000")
        body = json.loads(data)
        checks = {name: check.get("status") for name, check in body.get("checks", {}).items()}
        record("health", resp.status == 200 and all(v == "ok" for v in checks.values()), started, f"{resp.status} {checks}")
    except Exception as error:  # noqa: BLE001
        record("health", False, started, f"{type(error).__name__}: {error}"[:200])

    # 2. Behind a proxy: plain http is redirected to https, a forwarded https request is served with HSTS.
    started = time.time()
    try:
        plain, _ = request("GET", "/zaloguj", host=PROXY_HOST)
        proxied, _ = request("GET", "/zaloguj", host=PROXY_HOST, headers={"X-Forwarded-Proto": "https", "X-Forwarded-Port": "443"})
        hsts = proxied.getheader("strict-transport-security")
        ok = plain.status in (301, 308) and (plain.getheader("location") or "").startswith("https://") and proxied.status == 200 and bool(hsts)
        record("force_ssl", ok, started, f"plain {plain.status}, forwarded {proxied.status}, hsts {'set' if hsts else 'missing'}")
    except Exception as error:  # noqa: BLE001
        record("force_ssl", False, started, f"{type(error).__name__}: {error}"[:200])

    # 3. The sign-in page: rendered, names the release, has a main LiveView.
    jar, page = {}, ""
    started = time.time()
    try:
        resp, data = request("GET", "/zaloguj", jar=jar)
        page = data.decode(errors="replace")
        release = re.search(r'data-sentry-release="([^"]*)"', page)
        release = release.group(1) if release else None
        ok = resp.status == 200 and main_view(page) is not None and (not RELEASE or release == RELEASE)
        csp = "enforced" if resp.getheader("content-security-policy") else ("report-only" if resp.getheader("content-security-policy-report-only") else "none")
        record("sign_in_page", ok, started, f"{resp.status}, {len(data)} bytes, release {'matches' if release == RELEASE else repr(release)}, csp {csp}, secure cookie {'yes' if any('secure' in c.lower() for c in resp.msg.get_all('Set-Cookie') or []) else 'no'}")
    except Exception as error:  # noqa: BLE001
        record("sign_in_page", False, started, f"{type(error).__name__}: {error}"[:200])

    # 4. Static assets named by the page: digested names that the release serves.
    started = time.time()
    try:
        assets = sorted(set(re.findall(r'(?:href|src)="(/(?:assets|fonts|images)/[^"?#]+)', page)))
        digested, missing, total = 0, [], 0
        for asset in assets:
            resp, data = request("GET", asset)
            total += len(data)
            digested += bool(re.search(r'-[0-9a-f]{32}\.[a-z0-9]+$', asset))
            if resp.status != 200 or len(data) < 100:
                missing.append(f"{asset.rsplit('/', 1)[-1]}={resp.status}")
        bundles = [a for a in assets if a.endswith((".js", ".css"))]
        ok = bool(bundles) and not missing and all(re.search(r'-[0-9a-f]{32}\.', a) for a in bundles)
        record("static_assets", ok, started, f"{len(assets)} files, {digested} digested, {total} bytes, missing {missing}")
        for home in os.environ.get("PUBLIC_PAGES", "/ /cennik /ksef /o-nas /kalkulator-rentownosci-projektu /historie/bonobo").split():
            started = time.time()
            resp, data = request("GET", home)
            text = data.decode(errors="replace")
            # Every same-origin script and stylesheet, whatever directory it is in.
            links = sorted(set(re.findall(r'(?:href|src)="(/[^/"][^"?#]*\.(?:js|css))', text)))
            bad = [l for l in links if request("GET", l)[0].status != 200]
            plain = [l for l in links if not re.search(r'-[0-9a-f]{32}\.', l)]
            record("public_page " + home, resp.status == 200 and bool(links) and not bad, started,
                   f"{resp.status}, {len(data)} bytes, {len(links)} bundles, broken {len(bad)}")
            # Reported, not failed on, until a run shows which plain paths are intended.
            print(f"PROBE_NOTE\tnot_digested\t{home}\t{len(plain)} of {len(links)}\t{plain[:6]}", flush=True)
    except Exception as error:  # noqa: BLE001
        record("static_assets", False, started, f"{type(error).__name__}: {error}"[:200])

    # 5. The sign-in page's LiveView mounts over a websocket; a foreign origin is refused.
    live_view("live_view_guest", "/zaloguj", jar, page, settle=2.0)
    started = time.time()
    try:
        csrf = csrf_of(page) or ""
        ws = WebSocket("/live/websocket?" + urllib.parse.urlencode({"_csrf_token": csrf, "vsn": "2.0.0"}), jar, "https://evil.example")
        record("websocket_origin", " 403" in ws.status, started, ws.status)
    except Exception as error:  # noqa: BLE001
        record("websocket_origin", False, started, f"{type(error).__name__}: {error}"[:200])

    # 6. Sign in with a seeded account and open a page that reads the organization's data.
    if not EMAIL:
        for name in ("sign_in", "signed_in_page", "live_view_signed_in", "invoice_pdf"):
            record(name, None, time.time(), "no seeded account")
        return
    started = time.time()
    signed_in_page = ""
    try:
        jar = {}
        resp, data = request("GET", "/zaloguj-haslem", jar=jar)
        form = urllib.parse.urlencode({"_csrf_token": csrf_of(data.decode(errors="replace")) or "", "user[email]": EMAIL, "user[password]": PASSWORD})
        resp, data = request("POST", "/auth/user/password/sign_in", jar=jar, body=form, headers={"Content-Type": "application/x-www-form-urlencoded"})
        chain = [str(resp.status)]
        location = resp.getheader("location")
        for _ in range(6):
            if resp.status not in (301, 302, 303, 307, 308) or not location:
                break
            path = urllib.parse.urlsplit(location)
            resp, data = request("GET", (path.path or "/") + ("?" + path.query if path.query else ""), jar=jar)
            chain.append(f"{resp.status} {path.path}")
            location = resp.getheader("location")
        ok = chain[0] in ("302", "303") and resp.status == 200 and "/zaloguj" not in chain[-1]
        record("sign_in", ok, started, " -> ".join(chain))
        # The account belongs to several seeded organizations: choose the one whose invoice is probed.
        organization = os.environ.get("ORGANIZATION_ID", "")
        if organization:
            started = time.time()
            form = urllib.parse.urlencode({"_csrf_token": csrf_of(data.decode(errors="replace")) or "", "organizacja": organization})
            resp, data = request("POST", "/organizacja/przelacz", jar=jar, body=form, headers={"Content-Type": "application/x-www-form-urlencoded"})
            record("switch_organization", resp.status in (302, 303), started, f"{resp.status} -> {resp.getheader('location')}")
        # The signed-in page is wherever the application sends this account, not a fixed path.
        started = time.time()
        landed, hops = SIGNED_IN_PATH, []
        for _ in range(5):
            resp, data = request("GET", landed, jar=jar)
            hops.append(f"{landed} {resp.status}")
            location = resp.getheader("location")
            if resp.status not in (301, 302, 303, 307, 308) or not location:
                break
            landed = urllib.parse.urlsplit(location).path or "/"
        signed_in_page = data.decode(errors="replace")
        record("signed_in_page", resp.status == 200 and main_view(signed_in_page) is not None and "/zaloguj" not in landed, started,
               f"{' -> '.join(hops)}, {len(data)} bytes")
    except Exception as error:  # noqa: BLE001
        landed = SIGNED_IN_PATH
        record("sign_in", False, started, f"{type(error).__name__}: {error}"[:200])
    live_view("live_view_signed_in", landed, jar, signed_in_page, settle=6.0)

    # 7. An invoice PDF: Ash loads with the actor's scope, the HTML template and Gotenberg.
    started = time.time()
    candidates = [i for i in INVOICE_ID.split() if re.fullmatch(r"[0-9a-f-]{36}", i)]
    if not candidates:
        return record("invoice_pdf", None, started, "no invoice id")
    try:
        ok, tried = False, []
        for invoice in candidates:
            resp, data = request("GET", f"/sprzedazowe/{invoice}/pobierz", jar=jar, timeout=120)
            ok = resp.status == 200 and data[:5] == b"%PDF-" and len(data) > 5000
            tried.append(f"{resp.status} {resp.getheader('content-type')} {len(data)} bytes")
            if ok:
                break
        if ok and os.environ.get("PDF_OUT"):
            with open(os.environ["PDF_OUT"], "wb") as out:
                out.write(data)
        record("invoice_pdf", ok, started, "; ".join(tried[-3:]) + f" ({len(tried)} of {len(candidates)} candidates tried)")
    except Exception as error:  # noqa: BLE001
        record("invoice_pdf", False, started, f"{type(error).__name__}: {error}"[:200])


run()
failed = [name for name, ok in results if ok is False]
print(f"PROBES\t{len(results)} run\t{len(failed)} failed\t{','.join(failed)}")
sys.exit(1 if failed else 0)
