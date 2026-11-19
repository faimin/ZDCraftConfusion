"""Loopback-only synthetic transport fixture; no credentials or source files."""
import http.server
import json
import time


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        if self.path.startswith('/redirect/'):
            self.send_response(302)
            self.send_header('Location', '/v1/models')
            self.end_headers()
            return
        body = json.dumps({'data': [{'id': 'socket-fixture'}]}).encode()
        self.send_response(200)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        self.rfile.read(int(self.headers.get('Content-Length', '0')))
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream')
        self.end_headers()
        try:
            payload = 'data: {"choices":[{"delta":{"content":"你好"}}]}\n\n'.encode()
            for byte in payload:
                self.wfile.write(bytes([byte]))
                self.wfile.flush()
            if self.path.startswith('/slow/'):
                time.sleep(2)
            self.wfile.write(b'data: [DONE]\n\n')
            self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass


server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
print(server.server_port, flush=True)
server.serve_forever()
