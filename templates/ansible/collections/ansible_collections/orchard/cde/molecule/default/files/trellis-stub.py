import json
from http.server import BaseHTTPRequestHandler, HTTPServer


class TrellisStub(BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path == "/api/health":
            self.reply(200, {"stub": "health"})
        elif path == "/api/auth/config":
            self.reply(200, {"stub": "auth-config"})
        elif path == "/api/groves":
            self.reply(200, {"stub": "groves", "authorization": self.headers.get("Authorization", "")})
        else:
            self.reply(404, {"stub": "not-found", "path": path})

    def reply(self, status, payload):
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


if __name__ == "__main__":
    HTTPServer(("127.0.0.1", 8080), TrellisStub).serve_forever()
