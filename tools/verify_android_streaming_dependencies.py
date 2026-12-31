"""Compare the resolved Android streaming and QR runtime additions to reviewed Maven pins."""
import argparse
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def verify(resolved):
    manifest = json.loads((ROOT / "licenses/android-streaming-dependencies.json").read_text())
    pinned = {item["coordinate"]: item for item in manifest["components"]}
    actual = {item["coordinate"]: item for item in json.loads(resolved.read_text())
              if item["coordinate"].startswith(("androidx.media3:", "com.google.guava:",
                                                "com.journeyapps:", "com.google.zxing:"))}
    if actual.keys() != pinned.keys():
        raise ValueError("Android streaming and QR dependency versions changed; review source/notices and pins")
    for key, item in actual.items():
        if item.get("sha256") != pinned[key]["sha256"]:
            raise ValueError(f"Android streaming and QR artifact checksum changed: {key}")
    for field in ("license_file", "notice_file"):
        if not (ROOT / manifest[field]).is_file():
            raise ValueError(f"Missing Android streaming and QR {field}")
    print(f"Verified {len(pinned)} Android streaming and QR artifact pins and bundled notices")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--resolved", type=Path, default=ROOT / "build/android-streaming-resolved.json")
    verify(parser.parse_args().resolved)
