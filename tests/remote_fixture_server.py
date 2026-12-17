"""Reproducible loopback HTTP/ICY/HLS audio fixtures. No third-party Python packages.

python tests/remote_fixture_server.py --ffmpeg C:/path/to/full/ffmpeg.exe
The supplied executable encodes test fixtures; it is separate from CrossAmp's
audio-only runtime decoder and needs lavfi/libmp3lame/libvorbis.
"""
import argparse
import json
import pathlib
import socket
import ssl
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


def generate(root, ffmpeg):
    root.mkdir(parents=True, exist_ok=True)
    for ext, codec in [('wav', 'pcm_s16le'), ('mp3', 'libmp3lame'),
                       ('flac', 'flac'), ('ogg', 'libvorbis'), ('m4a', 'aac'), ('aac', 'aac')]:
        subprocess.run([ffmpeg, '-nostdin', '-hide_banner', '-loglevel', 'error', '-y',
                        '-f', 'lavfi', '-i', 'sine=frequency=440:sample_rate=48000',
                        '-t', '6', '-ac', '2', '-c:a', codec, str(root / f'tone.{ext}')], check=True)
    subprocess.run([ffmpeg, '-nostdin', '-hide_banner', '-loglevel', 'error', '-y',
                    '-i', str(root / 'tone.m4a'), '-c:a', 'copy', '-hls_time', '1',
                    '-hls_list_size', '0', '-hls_segment_filename', str(root / 'segment%02d.ts'),
                    str(root / 'index.m3u8')], check=True)


class FixtureServer(ThreadingHTTPServer):
    daemon_threads = True
    def __init__(self, address, root):
        super().__init__(address, Handler)
        self.root = root
        self.started = time.monotonic()


class Handler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    def log_message(self, *_):
        pass

    def do_GET(self):
        path = self.path.split('?')[0]
        try:
            if path == '/redirect':
                self.send_response(302)
                self.send_header('Location', '/extensionless')
                self.send_header('Content-Length', '0')
                self.end_headers()
                return
            if path == '/upgrade':
                self.send_response(302)
                self.send_header('Location', f'https://127.0.0.1:{self.server.tls_port}/tone.mp3')
                self.send_header('Content-Length', '0')
                self.end_headers()
                return
            if path in ('/nested.m3u8', '/untrusted-nested.m3u8'):
                target = self.server.bad_tls_port if path == '/untrusted-nested.m3u8' else self.server.tls_port
                text = '#EXTM3U\n#EXT-X-TARGETDURATION:2\n'
                text += f'#EXTINF:1,\nhttps://127.0.0.1:{target}/segment00.ts\n#EXT-X-ENDLIST\n'
                self.reply(text.encode(), 'application/vnd.apple.mpegurl')
                return
            if path == '/stall':
                self.send_response(200)
                self.send_header('Content-Type', 'audio/mpeg')
                self.send_header('Connection', 'close')
                self.end_headers()
                self.wfile.flush()
                time.sleep(20)
                return
            if path in ('/radio', '/icy', '/disconnect'):
                icy = path == '/icy'
                if icy:
                    self.wfile.write(b'ICY 200 OK\r\nContent-Type: audio/mpeg\r\nicy-metaint: 1024\r\nicy-name: Fixture Radio\r\nConnection: close\r\n\r\n')
                else:
                    self.send_response(200)
                    self.send_header('Content-Type', 'audio/mpeg')
                    self.send_header('Connection', 'close')
                    self.end_headers()
                self.close_connection = True
                media = (self.server.root / 'tone.mp3').read_bytes()
                position = 0
                # Payload repetitions keep normal radio alive until client Stop.
                for _ in range(10 if path == '/disconnect' else 2000):
                    block = bytes(media[(position + n) % len(media)] for n in range(1024))
                    position += 1024
                    self.wfile.write(block)
                    if icy:
                        meta = b"StreamTitle='Fixture Radio';".ljust(32, b'\0')
                        self.wfile.write(bytes([2]) + meta)
                    self.wfile.flush()
                    time.sleep(0.025)
                return
            if path == '/live.m3u8':
                sequence = int((time.monotonic() - self.server.started) / 1.0)
                text = '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:2\n'
                text += f'#EXT-X-MEDIA-SEQUENCE:{sequence}\n'
                for n in range(sequence, sequence + 3):
                    text += f'#EXTINF:1.0,\n/segment{n % 5:02d}.ts\n'
                self.reply(text.encode(), 'application/vnd.apple.mpegurl')
                return
            if path == '/forbidden.m3u8':
                self.reply(b'#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXTINF:1,\nfile:///C:/Windows/win.ini\n#EXT-X-ENDLIST\n', 'application/vnd.apple.mpegurl')
                return
            aliases = {'/extensionless': 'tone.mp3', '/wrong-mime': 'tone.flac'}
            name = aliases.get(path, pathlib.PurePosixPath(path).name)
            file = self.server.root / name
            if not name or not file.is_file() or '..' in path:
                self.reply(b'The fixture URL does not exist.', 'text/plain', 404)
                return
            mime = {'mp3': 'audio/mpeg', 'flac': 'audio/flac', 'wav': 'audio/wav',
                    'ogg': 'audio/ogg', 'm4a': 'audio/mp4', 'aac': 'audio/aac',
                    'ts': 'video/mp2t', 'm3u8': 'application/vnd.apple.mpegurl'}
            self.reply(file.read_bytes(), 'application/octet-stream' if path == '/wrong-mime'
                       else mime.get(name.split('.')[-1], 'application/octet-stream'), ranges=True)
        except (BrokenPipeError, ConnectionResetError, socket.timeout, ssl.SSLError):
            pass

    def reply(self, body, mime, status=200, ranges=False):
        start, end = 0, len(body) - 1
        range_header = self.headers.get('Range') if ranges else None
        if range_header and range_header.startswith('bytes='):
            interval = range_header[6:].split('-')
            start = int(interval[0] or 0)
            end = min(int(interval[1]) if interval[1] else end, end)
            status = 206
        self.send_response(status)
        self.send_header('Content-Type', mime)
        self.send_header('Accept-Ranges', 'bytes' if ranges else 'none')
        if status == 206:
            self.send_header('Content-Range', f'bytes {start}-{end}/{len(body)}')
        self.send_header('Content-Length', str(max(0, end - start + 1)))
        self.end_headers()
        self.wfile.write(body[start:end + 1])


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--ffmpeg', default='ffmpeg')
    parser.add_argument('--port', type=int, default=18765)
    parser.add_argument('--root', type=pathlib.Path, default=pathlib.Path('build/remote-fixtures'))
    parser.add_argument('--cert')
    parser.add_argument('--key')
    parser.add_argument('--tls-port', type=int)
    parser.add_argument('--bad-tls-port', type=int)
    args = parser.parse_args()
    generate(args.root, args.ffmpeg)
    server = FixtureServer(('127.0.0.1', args.port), args.root)
    server.tls_port = args.tls_port or args.port + 1
    server.bad_tls_port = args.bad_tls_port or args.port + 2
    if args.cert:
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(args.cert, args.key)
        server.socket = context.wrap_socket(server.socket, server_side=True)
    print(json.dumps({'ready': True, 'port': server.server_port, 'tls': bool(args.cert)}), flush=True)
    server.serve_forever()
