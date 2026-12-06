"""Tiny stand-in for the Supabase API, for prod-smoke-test.sh.

    python3 mock_api.py PORT ROUTES.json

ROUTES maps "METHOD /path" (query string dropped) to [status, body].
Anything not listed answers 401, like a closed object. A POST to a function
(/rest/v1/rpc/...) answers 418: the smoke test must only ever use GET there,
so a POST shows up as a failure.
"""
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

PORT, ROUTES = int(sys.argv[1]), json.load(open(sys.argv[2]))


class H(BaseHTTPRequestHandler):
    def _answer(self):
        n = int(self.headers.get("Content-Length") or 0)
        if n:
            self.rfile.read(n)
        key = f"{self.command} {self.path.split('?')[0]}"
        if self.command == "POST" and self.path.startswith("/rest/v1/rpc/"):
            status, body = 418, {"message": "POST to a function"}
        else:
            status, body = ROUTES.get(key, [401, {"message": "permission denied"}])
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    do_GET = do_POST = _answer

    def log_message(self, *a):
        pass


HTTPServer(("127.0.0.1", PORT), H).serve_forever()
