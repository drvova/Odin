#!/usr/bin/env python3
"""A package registry for the tests: Cargo's sparse protocol, on this machine only, in one directory.

  registry.py <directory> [token]    prints its URL, then serves until it is killed, or for ten minutes

It does what a registry does and no more: it keeps what `odin publish` sends, after checking it, and adds a line
to the index. `<directory>/index` and `<directory>/archives` are plain files, for tests to tamper with.
"""
import hashlib, http.server, json, os, re, socketserver, struct, sys, threading, time, urllib.parse

ROOT = os.path.abspath(sys.argv[1])
TOKEN = sys.argv[2] if len(sys.argv) > 2 else None
LOCK = threading.RLock()


def shard(name):
    return {1: "1/", 2: "2/", 3: f"3/{name[:1]}/"}.get(len(name), f"{name[:2]}/{name[2:4]}/") + name


def read(path):
    with open(path, "rb") as f:
        return f.read()


class Handler(http.server.BaseHTTPRequestHandler):
    def answer(self, status, body=b"", headers=()):
        self.send_response(status)
        for k, v in headers:
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def refuse(self, status, detail):
        self.answer(status, json.dumps({"errors": [{"detail": detail}]}).encode())

    def log_message(self, form, *args):
        with LOCK, open(os.path.join(ROOT, "log"), "a") as f:
            f.write(form % args + "\n")

    def do_GET(self):
        url = urllib.parse.urlsplit(self.path)
        parts = url.path.strip("/").split("/")
        if url.path == "/index/config.json" and not os.path.exists(os.path.join(ROOT, "index", "config.json")):
            return self.answer(200, json.dumps({"dl": URL + "/dl/{name}-{version}.tar", "api": URL}).encode())
        if parts[0] == "index" and ".." not in parts:
            try:
                body = read(os.path.join(ROOT, *parts))
            except OSError:
                return self.answer(404)
            tag = '"%s"' % hashlib.sha256(body).hexdigest()
            if self.headers.get("If-None-Match") == tag:
                return self.answer(304, headers=[("ETag", tag)])
            return self.answer(200, body, [("ETag", tag)])
        if parts[0] == "dl" and len(parts) == 2:
            try:
                return self.answer(200, read(os.path.join(ROOT, "archives", parts[1])))
            except OSError:
                return self.answer(404)
        if url.path == "/api/v1/packages":
            return self.search(urllib.parse.parse_qs(url.query).get("q", [""])[0].lower())
        self.answer(404)

    def search(self, words):
        found = []
        for base, _, names in os.walk(os.path.join(ROOT, "index")):
            for name in names:
                if name == "config.json":
                    continue
                lines = [json.loads(x) for x in read(os.path.join(base, name)).splitlines()]
                live = [x for x in lines if not x["yanked"]]
                about = lines[-1].get("description", "")
                if live and any(w in (name + " " + about).lower() for w in words.split()):
                    newest = max(live, key=lambda x: [int(n) for n in re.split("[-+]", x["vers"])[0].split(".")])
                    found.append({"name": name, "max_version": newest["vers"], "description": about})
        found.sort(key=lambda x: x["name"])
        self.answer(200, json.dumps({"packages": found[:50], "meta": {"total": len(found)}}).encode())

    def do_PUT(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        if self.path != "/api/v1/packages/new":
            return self.answer(404)
        if TOKEN is not None and self.headers.get("Authorization") != TOKEN:
            return self.refuse(403, "this needs a valid token")
        size = struct.unpack("<I", body[:4])[0]
        about = json.loads(body[4:4 + size])
        archive = body[8 + size:]
        if struct.unpack("<I", body[4 + size:8 + size])[0] != len(archive) or hashlib.sha256(archive).hexdigest() != about["cksum"]:
            return self.refuse(400, "the archive is damaged")
        path = os.path.join(ROOT, "index", *shard(about["name"]).split("/"))
        with LOCK:
            old = read(path) if os.path.exists(path) else b""
            if any(json.loads(x)["vers"].split("+")[0] == about["vers"].split("+")[0] for x in old.splitlines()):
                return self.refuse(409, "%s %s is already published" % (about["name"], about["vers"]))
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(os.path.join(ROOT, "archives", "%s-%s.tar" % (about["name"], about["vers"])), "wb") as f:
                f.write(archive)
            line = {k: about[k] for k in ("name", "vers", "deps", "cksum", "description")}
            line["yanked"] = False
            with open(path, "wb") as f:
                f.write(old + json.dumps(line).encode() + b"\n")
        self.answer(200, b"{}")


os.makedirs(os.path.join(ROOT, "index"), exist_ok=True)
os.makedirs(os.path.join(ROOT, "archives"), exist_ok=True)


class Server(http.server.ThreadingHTTPServer):
    def server_bind(self):
        # Without the look for this machine's name, which can take many seconds on macOS.
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]


server = Server(("127.0.0.1", 0), Handler)
server.daemon_threads = True
URL = "http://127.0.0.1:%d" % server.server_address[1]
print(URL + "/index", flush=True)
threading.Thread(target=server.serve_forever, daemon=True).start()
time.sleep(600)
