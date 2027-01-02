"""Fail the second authorized request once. No credential, speech or off-window data allowed."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
import threading

requests = []


class Fixture(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        raw = self.rfile.read(int(self.headers["Content-Length"]))
        unit, = json.loads(json.loads(raw)["messages"][1]["content"])["inputs"]
        requests.append((unit["text"], unit["id"], bool(self.headers.get("Authorization")), b"outside" in raw))
        reply = dict(id="invented" if len(requests) == 2 else unit["id"], revision=unit["text"], items=[unit["text"]])
        data = json.dumps({"choices": [{"message": {"content": json.dumps(reply)}}]}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


if __name__ == "__main__":
    os.umask(0o077)
    log = Path(".state/runs/atomic-window.log")
    log.parent.mkdir(exist_ok=True, parents=True)
    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            with log.open("wb") as stream:
                subprocess.run(["swift","test","--build-system","native","--scratch-path",".build/work",
                                "--force-resolved-versions","--filter","atomicReviewedWindow"],
                               env=dict(os.environ, SL_WINDOW_PORT=str(server.server_port)),
                               check=True, stdout=stream, stderr=subprocess.STDOUT, timeout=180)
        finally:
            server.shutdown()
    if ([r[0] for r in requests] != ["left","right"]*2 or requests[:2] != requests[2:]
            or any(auth or outside for _,_,auth,outside in requests)):
        raise ValueError("window scope, credentials or replay changed")
    print("Loopback rejected invented second citation, no partial commits. Retried pair saved once.")
    print("Authorized single-source calls:", len(requests), "off-window or credential leaks: 0")
