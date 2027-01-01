"""Exercise the native app's production gateway, model and store with synthetic fixtures."""
import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import subprocess
import threading
from pathlib import Path

calls = []


class Provider(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        if self.headers.get("Authorization") or b"canary" in body:
            calls.append("scope violation")
            self.send_error(403)
            return
        content = json.loads(body)["messages"][1]["content"]
        if content == "Synthetic connection test.":
            calls.append("test")
            result = {"ok": True}
        else:
            request = json.loads(content)
            source, = request["inputs"]
            if source["text"] != "review quartz":
                self.send_error(400)
                return
            if "question" in request:
                calls.append("qa")
                result = {"id": source["id"], "quote": source["text"]}
            else:
                calls.append("analysis")
                result = {"id": source["id"], "revision": "Review quartz.", "items": ["quartz"]}
        response = json.dumps({"choices": [{"message": {"content": json.dumps(result)}}]}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(response)))
        self.end_headers()
        self.wfile.write(response)


with ThreadingHTTPServer(("127.0.0.1", 0), Provider) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    log = Path(".state/runs/workflow.log")
    with log.open("wb") as output:
        result = subprocess.run(["swift","test","--build-system","native","--scratch-path",".build/work",
                                 "--force-resolved-versions","--filter","localWorkflow"],
            stdout=output, stderr=subprocess.STDOUT, timeout=180,
            env=dict(os.environ, SOUNDLENS_FIXTURE_PORT=str(server.server_port)))
    server.shutdown()
    if result.returncode or calls != ["test","qa","analysis"]:
        raise SystemExit("Workflow failed. Inspect .state/runs/workflow.log")
    print("Native app loopback: synthetic test, cited QA and one incremental analysis. No off-scope canaries or auth header.")
