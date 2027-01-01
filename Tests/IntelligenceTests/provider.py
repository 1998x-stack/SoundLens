"""Run a disposable loopback provider and another origin to catch forwarded requests."""
from collections import Counter
from contextlib import ExitStack
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
import tempfile
import threading
import uuid

ROOT = Path(__file__).resolve().parents[2]


def require(ok):
    if not ok:
        raise ValueError("unexpected transport observation")


def main():
    seen, forwarded = [], []

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_POST(self):
            raw = self.rfile.read(int(self.headers["Content-Length"]))
            if self.server is sink:
                forwarded.append(len(raw))
                self.send_error(403)
                return
            path = "/credential" if self.path.startswith("/credential-") else self.path
            seen.append((path, self.headers.get("Authorization") is not None, json.loads(raw)))
            if path in ("/redirect", "/credential"):
                self.send_response(307)
                self.send_header("Location", f"http://127.0.0.1:{sink.server_port}/sink")
                self.end_headers()
                return
            if path == "/auth":
                self.send_error(401)
                return
            if path == "/cancel" or (path == "/retry" and sum(p == path for p, _, _ in seen) == 1):
                self.send_error(503)
                return
            message = '{"ok":true}'
            if path == "/bad":
                message = "[]"
            elif path == "/large":
                message = "x" * 140000
            data = json.dumps({"choices": [{"message": {"content": message}}]}).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            try:
                self.wfile.write(data)
            except (ConnectionError, BrokenPipeError):
                pass

        do_GET = do_POST

    with ExitStack() as stack:
        def listen():
            server = stack.enter_context(ThreadingHTTPServer(("127.0.0.1", 0), Handler))
            threading.Thread(target=server.serve_forever, daemon=True).start()
            stack.callback(server.shutdown)
            return server

        sink, provider = listen(), listen()
        binary = Path(stack.enter_context(tempfile.TemporaryDirectory())) / "Check"
        sources = sorted((ROOT / "Sources/Intelligence").glob("*.swift"))
        subprocess.run(["xcrun", "swiftc", "-target", "arm64-apple-macosx26.0", "-swift-version", "6",
                        "-warnings-as-errors", "-D", "GATEWAY_CHECK", *sources,
                        Path(__file__).with_name("GatewayTests.swift"), "-o", binary], check=True)
        args = [binary, f"http://127.0.0.1:{provider.server_port}", uuid.uuid4().hex]

        def run(mode):
            result = subprocess.run(args + [mode], capture_output=True, timeout=30)
            if result.returncode or result.stdout or result.stderr:
                raise ValueError(f"unexpected {mode} process result {result.returncode}")

        run("network")
        try:
            run("save")
            run("load")
        finally:
            run("clean")
    counts = Counter(path for path, _, _ in seen)
    require(counts == {"/ok": 3, "/auth": 1, "/redirect": 1, "/bad": 1, "/large": 1,
                       "/retry": 2, "/cancel": 1, "/credential": 1})
    require(not forwarded)
    for index, (path, auth, payload) in enumerate(seen):
        require(auth == (path == "/credential"))
        require(set(payload) == {"model", "messages", "max_tokens", "response_format"})
        require(payload["model"] == "fixture")
        content = payload["messages"][1]["content"]
        if index in (1, 2):
            text = "authorized" if index == 1 else "private-canary"
            require(json.loads(content) == {"inputs": [{"id": "A", "text": text}]})
        else:
            require(content == "Synthetic connection test.")
        require("other-canary" not in json.dumps(payload))
        require(("private-canary" in json.dumps(payload)) == (index == 2))
    print(json.dumps(dict(test="T-K01-4", observed=dict(localSuccess=counts["/ok"] > 0,
                     authHeader=seen[0][1], forwardedBytes=sum(forwarded)),
                     details=dict(requestCounts=counts, keyedRedirect=seen[-1][1])), sort_keys=True))
    print(json.dumps(dict(test="T-U05-3", observed=dict(
        thoughtBytesBefore=sum(json.dumps(p).count("private-canary") * len("private-canary")
                               for _, _, p in seen[:2]),
        thoughtIncludedAfter="private-canary" in json.dumps(seen[2][2]))), sort_keys=True))


if __name__ == "__main__":
    main()
