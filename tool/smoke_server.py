#!/usr/bin/env python3
"""Android sınamasında videoyu telefona verir, ekran görüntülerini geri alır.

    python3 tool/smoke_server.py <görüntü klasörü>
"""
import http.server
import pathlib
import sys

SHOTS = pathlib.Path(sys.argv[1])


class Handler(http.server.SimpleHTTPRequestHandler):
    def do_PUT(self):
        data = self.rfile.read(int(self.headers['Content-Length']))
        (SHOTS / pathlib.Path(self.path).name).write_bytes(data)
        self.send_response(201)
        self.send_header('Content-Length', '0')
        self.end_headers()


http.server.ThreadingHTTPServer(('127.0.0.1', 8000), Handler).serve_forever()
