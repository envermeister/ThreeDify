#!/usr/bin/env python3
"""Serves the video to the phone in the Android test and takes back the screenshots.

    python3 tool/smoke_server.py <screenshot folder>
"""
import http.server
import pathlib
import re
import sys

SHOTS = pathlib.Path(sys.argv[1])


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    # Python's own file server ignores Range, and the player can't seek without it.
    def do_GET(self):
        file = pathlib.Path(pathlib.Path(self.path).name)
        if not file.is_file():
            return self.reply(404)
        size = file.stat().st_size
        wanted = re.match(r'bytes=(\d+)-(\d*)', self.headers.get('Range', ''))
        start = int(wanted[1]) if wanted else 0
        end = min(int(wanted[2]) if wanted and wanted[2] else size - 1, size - 1)
        self.send_response(206 if wanted else 200)
        self.send_header('Accept-Ranges', 'bytes')
        self.send_header('Content-Type', 'video/mp4')
        self.send_header('Content-Length', str(end - start + 1))
        if wanted:
            self.send_header('Content-Range', f'bytes {start}-{end}/{size}')
        self.end_headers()
        with file.open('rb') as video:
            video.seek(start)
            left = end - start + 1
            while left > 0 and (chunk := video.read(min(left, 1 << 16))):
                self.wfile.write(chunk)
                left -= len(chunk)

    # Without this header ffmpeg reuses the connection after Python has closed it.
    def end_headers(self):
        self.send_header('Connection', 'close')
        super().end_headers()

    def do_PUT(self):
        data = self.rfile.read(int(self.headers['Content-Length']))
        (SHOTS / pathlib.Path(self.path).name).write_bytes(data)
        self.reply(201)

    def reply(self, status):
        self.send_response(status)
        self.send_header('Content-Length', '0')
        self.end_headers()


http.server.ThreadingHTTPServer(('127.0.0.1', 8000), Handler).serve_forever()
