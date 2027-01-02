"""Exercise the native range controller against a disposable loopback provider."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
import threading

received = []


class Provider(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        raw = self.rfile.read(int(self.headers["Content-Length"]))
        data = json.loads(raw)
        content = json.loads(data["messages"][1]["content"])
        unit, = content["inputs"]
        received.append((raw, unit))
        reply = dict(id=unit["id"], revision=unit["text"], items=[unit["text"]])
        encoded = json.dumps({"choices": [{"message": {"content": json.dumps(reply)}}]}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(encoded)))
        self.end_headers()
        self.wfile.write(encoded)


if __name__ == "__main__":
    os.umask(0o077)
    log = Path(".state/runs/range.log")
    log.parent.mkdir(parents=True, exist_ok=True)
    with ThreadingHTTPServer(("127.0.0.1", 0), Provider) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            with log.open("wb") as stream:
                test = subprocess.run(["swift", "test", "--build-system", "native", "--scratch-path", ".build/work",
                                       "--force-resolved-versions", "--filter", "boundedDispatchWorkflow|exactSessionSeconds"],
                                      stdout=stream, stderr=subprocess.STDOUT, timeout=180,
                                      env=dict(os.environ, SOUNDLENS_RANGE_PORT=str(server.server_port)))
        finally:
            server.shutdown()
    if test.returncode:
        raise SystemExit(f"Range test failed. Inspect {log}")
    rows = log.read_text().splitlines()
    window, = [json.loads(row[7:]) for row in rows if row.startswith("WINDOW ")]
    intents, = [json.loads(row[8:]) for row in rows if row.startswith("INTENTS ")]
    if [item["text"] for _, item in received] != [
        "eligible", "segmentB", "new segment", "authorized thought", "final words"
    ]:
        raise SystemExit("Unexpected outbound source sequence")
    request, source = received[0]
    selected = source["id"] == window["id"] and (window["start"], window["end"]) == (2_000_000_000, 4_000_000_000)
    forbidden = [b"leftBoundary", b"rightBoundary", b"straddling", b"segmentB", b"thoughtCanary"]
    if not selected or any(token in request for token in forbidden):
        raise SystemExit("Unexpected range disclosure")
    observed = dict(selectedRangeOnly=selected, otherSegmentBytes=request.count(b"segmentB") * len("segmentB"),
                    thoughtBytes=request.count(b"thoughtCanary") * len("thoughtCanary"))
    print(json.dumps(dict(test="T-P03-3", observed=observed, details=window), sort_keys=True))
    print(json.dumps(dict(test="T-U05-2", observed=intents, details=dict(notifications="native assistant",
                                                                       dispatches=len(received)-1)), sort_keys=True))
