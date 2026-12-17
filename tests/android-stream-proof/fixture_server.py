"""Test-only wrapper around the shared real encoded-media fixtures."""
import argparse
import importlib.util
import json
import pathlib
import ssl
import subprocess
import threading
import time

module_path = pathlib.Path(__file__).resolve().parents[1] / "remote_fixture_server.py"
spec = importlib.util.spec_from_file_location("crossamp_fixtures", module_path)
fixtures = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fixtures)
hits = {}
lock = threading.Lock()


class Handler(fixtures.Handler):
    def do_HEAD(self):
        path = self.path.split("?")[0]
        self.send_response(200)
        self.send_header("Content-Type", "audio/mpeg")
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        path = self.path.split("?")[0]
        with lock:
            hits[path] = hits.get(path, 0) + 1
        if path == "/stats":
            with lock:
                payload = json.dumps(hits).encode()
            self.reply(payload, "application/json")
            return
        if path == "/upgrade":
            self.send_response(302)
            self.send_header("Location", f"https://10.0.2.2:{self.server.tls_port}/tone.mp3")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if path in ("/nested.m3u8", "/untrusted-nested.m3u8"):
            port = self.server.bad_tls_port if path.startswith("/untrusted") else self.server.tls_port
            self.reply(("#EXTM3U\n#EXT-X-TARGETDURATION:2\n#EXTINF:1,\n"
                        f"https://10.0.2.2:{port}/segment00.ts\n#EXT-X-ENDLIST\n").encode(),
                       "application/vnd.apple.mpegurl")
            return
        super().do_GET()


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=pathlib.Path, required=True)
    parser.add_argument("--port", type=int, default=18795)
    parser.add_argument("--ffmpeg", required=True)
    args = parser.parse_args()
    media = args.root / "media"
    fixtures.generate(media, args.ffmpeg)
    subprocess.run([args.ffmpeg, "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
                    "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100:duration=3",
                    "-ac", "1", "-c:a", "aac", str(media / "mono441.m4a")], check=True)
    subprocess.run([args.ffmpeg, "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
                    "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000:duration=2",
                    "-f", "lavfi", "-i", "sine=frequency=880:sample_rate=48000:duration=4",
                    "-filter_complex", "[0:a][1:a]concat=n=2:v=0:a=1", "-ac", "2", "-c:a", "aac",
                    str(media / "seek.m4a")], check=True)
    subprocess.run([args.ffmpeg, "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
                    "-i", str(media / "seek.m4a"), "-c:a", "copy", "-hls_time", "1", "-hls_list_size", "0",
                    "-hls_segment_filename", str(media / "seeksegment%02d.ts"), str(media / "seek.m3u8")], check=True)
    for offset, prefix in enumerate((None, "trusted", "untrusted")):
        server = fixtures.FixtureServer(("127.0.0.1", args.port + offset), media)
        server.RequestHandlerClass = Handler
        server.tls_port, server.bad_tls_port = args.port + 1, args.port + 2
        if prefix:
            tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            tls.load_cert_chain(str(args.root / f"{prefix}.pem"), str(args.root / f"{prefix}.key"))
            server.socket = tls.wrap_socket(server.socket, server_side=True)
        threading.Thread(target=server.serve_forever, daemon=True).start()
    print(json.dumps({"ready": True, "port": args.port}), flush=True)
    while True:
        time.sleep(1)
