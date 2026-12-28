#!/usr/bin/env python3
"""Serves the video to the phone in the Android test and takes back the screenshots.

    python3 tool/smoke_server.py <screenshot folder>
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
