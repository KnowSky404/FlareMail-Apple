#!/usr/bin/env python3
"""Run native auth against a disposable local TLS protocol fixture, never a live Worker."""
from collections import Counter
from http.cookies import SimpleCookie
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from threading import Thread
import json
import os
import secrets
import ssl
import sys
import subprocess
import tempfile
from urllib.parse import urlsplit

COOKIE = "__Host-flaremail_session"
MAIL = {"id":"email:loopback","source":"inbound","folder":"inbox","fromName":"Fixture",
        "fromEmail":"sender@example.test","toEmail":"fixture@example.test","subject":"Loopback synthetic",
        "preview":"","sentAt":"2026-01-01","read":True}


def run(tmp, failed_recovery=False):
    cert, key, der = [tmp / name for name in ("fixture.pem", "fixture.key", "fixture.der")]
    config = tmp / "openssl.conf"
    config.write_text("""[req]
distinguished_name = dn
x509_extensions = leaf
prompt = no
[dn]
CN = localhost
[leaf]
subjectAltName = DNS:localhost
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature,keyEncipherment
extendedKeyUsage = serverAuth
""")
    subprocess.run(["/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
                    "-days", "1", "-config", str(config), "-out", str(cert), "-keyout", str(key)],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)
    subprocess.run(["/usr/bin/openssl", "x509", "-in", str(cert), "-outform", "DER", "-out", str(der)],
                   check=True)
    issued = set()
    outcomes = Counter()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def reply(self, code, payload, headers=()):
            body = json.dumps(payload).encode()
            self.send_response(code)
            for name, value in headers:
                self.send_header(name, value)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def request(self):
            path = urlsplit(self.path).path
            if path == "/redirect-trap":
                outcomes["followed_redirect"] += 1
                return self.reply(500, {})
            cookie = SimpleCookie(self.headers.get("Cookie", ""))
            token = cookie[COOKIE].value if COOKIE in cookie else None
            active = token in issued
            if self.command in ("POST", "DELETE") and self.headers.get("Origin") != origin:
                outcomes["wrong_origin"] += 1
                return self.reply(403, {})
            if path == "/api/workspace/session":
                if self.command == "POST":
                    size = int(self.headers.get("Content-Length", "0"))
                    if not 0 < size <= 8192:
                        return self.reply(400, {})
                    content = json.loads(self.rfile.read(size))
                    if content.get("username") == "redirect-fixture":
                        outcomes["redirect_offer"] += 1
                        return self.reply(302, {}, [("Location", "/redirect-trap")])
                    if active or content != {"username":"fixture", "password":"synthetic-only", "remember":False}:
                        return self.reply(401, {})
                    token = secrets.token_urlsafe(24)
                    issued.add(token)
                    outcomes["signed_in"] += 1
                    return self.reply(200, {"ok":True, "data":{"authenticated":True}},
                        [("Set-Cookie", f"{COOKIE}={token}; Path=/; Secure; HttpOnly; SameSite=Lax")])
                if self.command == "DELETE":
                    if active:
                        issued.remove(token)
                        outcomes["revoked"] += 1
                    return self.reply(200, {"ok":True, "data":{"authenticated":False}},
                        [("Set-Cookie", f"{COOKIE}=; Max-Age=0; Path=/; Secure; HttpOnly; SameSite=Lax")])
                outcomes["verified" if active else "fresh"] += 1
                return self.reply(200, {"ok":True, "data":{"authenticated":active,
                                                         "authConfigured":True, "authMode":"local"}})
            if not active:
                return self.reply(401, {})
            if failed_recovery and path == "/api/workspace/send-mode":
                if self.command != "GET" or urlsplit(self.path).query:
                    return self.reply(400,{})
                outcomes["mode"] += 1
                return self.reply(200,{"ok":True,"requestId":"fixture","data":{
                    "version":1,"ownerUserId":"fixture","schemaVersion":56,"mode":"real-v2"}},
                    [("Cache-Control","private, no-store")])
            if failed_recovery and path == "/api/workspace/composition/v1/selection":
                length = int(self.headers.get("Content-Length","0"))
                if self.command != "POST" or not 0 < length <= 8192 or urlsplit(self.path).query:
                    return self.reply(400,{})
                content = json.loads(self.rfile.read(length))
                target = content.get("target",{})
                id = target.get("id")
                if content.get("ownerUserId") != "fixture" or target.get("addressId") != "addr" or target.get("domainId") != "domain":
                    return self.reply(400,{})
                outcomes["selection"] += 1
                if id == "redirect":
                    return self.reply(302,{},[("Location","/redirect-trap")])
                error = {"ok":False,"requestId":"fixture","error":{"code":"COMPOSITION_CONFLICT",
                    "message":"邮件、身份、附件或草稿版本不可用，请重新核对。"}}
                if id == "malformed": error["error"]["code"] = "OTHER"
                if id == "oversize": error["padding"] = "a" * 16385
                return self.reply(503 if id == "unavailable" else 409,error,
                    [("Cache-Control","public, no-store" if id == "wrong-cache" else "private, no-store")])
            if failed_recovery and path.startswith("/api/workspace/drafts/detail"):
                if self.command != "GET" or urlsplit(self.path).query != "active=1":
                    return self.reply(400,{})
                outcomes["active_detail"] += 1
                data = {"ok":True,"requestId":"fixture","data":{}}
                if path.endswith("-large"): data["data"]["padding"] = "a" * 524289
                try:
                    return self.reply(409 if path.endswith("-error") else 200,data,
                        [("Cache-Control","public, no-store" if path.endswith("-cache") else "private, no-store")])
                except (BrokenPipeError,ConnectionResetError,ssl.SSLError):
                    # A bounded client may close before reading oversized bytes.
                    return
            if path == "/api/workspace/mailbox/metrics":
                if self.command != "GET" or urlsplit(self.path).query:
                    return self.reply(400, {})
                outcomes["metrics"] += 1
                return self.reply(200, {"ok": True, "data": {"metrics": {
                    "inboxCount": 1, "unreadCount": 0, "draftsCount": 0},
                    "metricsScope": {"identityFilter": None}}})
            if path == "/api/workspace/mailbox":
                outcomes["mailbox"] += 1
                return self.reply(200, {"ok":True, "data":{"page":{
                    "folder":"inbox","messages":[MAIL],"nextCursor":None,"hasMore":False}}})
            if path.lower() == "/api/workspace/messages/email%3aloopback/detail":
                outcomes["detail"] += 1
                return self.reply(200, {"ok":True, "data":{"detail":{
                    "body":"Synthetic TLS body","envelopeRecipient":"fixture@example.test"}}})
            return self.reply(404, {})

        do_GET = do_POST = do_DELETE = request

    with HTTPServer(("127.0.0.1", 0), Handler) as server:
        origin = f"https://localhost:{server.server_port}"
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.minimum_version = ssl.TLSVersion.TLSv1_2
        context.load_cert_chain(cert, key)
        server.socket = context.wrap_socket(server.socket, server_side=True)
        thread = Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            repo = Path(__file__).resolve().parent.parent
            env = dict(os.environ, FLAREMAIL_LOOPBACK_TEST_ORIGIN=origin, FLAREMAIL_LOOPBACK_TEST_CERT=str(der))
            command = ["swift", "test", "--package-path", str(repo / "FlareMail/Core"),
                       "-Xswiftc", "-DFLAREMAIL_LOOPBACK_TLS_TEST"]
            if failed_recovery:
                env["FLAREMAIL_FAILED_RECOVERY_LOOPBACK"] = "1"
                command += ["--scratch-path",str(tmp / "build"),"-j","1",
                            "-Xswiftc","-DFLAREMAIL_SELF_HOSTED","-Xswiftc","-DFLAREMAIL_INTERNAL_FEATURE",
                            "--filter","loopbackFailedRecoveryActualBoundedTransport"]
            else:
                command += ["--filter","loopbackTLSVerifiesFreshCookieJarsSessionReadbackAndRevocation"]
            subprocess.run(command,env=env,cwd=repo,check=True,timeout=300 if failed_recovery else 120)
        finally:
            server.shutdown()
            thread.join()
    if failed_recovery:
        assert outcomes == Counter(fresh=1,signed_in=1,verified=1,mode=1,selection=7,active_detail=4,revoked=1), outcomes
        print("Loopback HTTPS: exact bounded selection conflict, active-detail stream, schema discovery; no business writes.")
    else:
        assert outcomes == Counter(fresh=3, signed_in=2, verified=2, mailbox=2, metrics=2, detail=2, revoked=2, redirect_offer=1), outcomes
        print("Loopback HTTPS: cookie readback, jar separation, no redirects, scoped logout, no retained tokens.")
    assert not issued


if __name__ == "__main__":
    if sys.argv[1:] not in ([],["--failed-recovery"]):
        raise SystemExit("usage: test_loopback_tls.py [--failed-recovery]")
    with tempfile.TemporaryDirectory(prefix="flaremail-loopback-tls-") as folder:
        run(Path(folder),failed_recovery=bool(sys.argv[1:]))
