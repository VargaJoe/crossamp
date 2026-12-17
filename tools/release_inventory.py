#!/usr/bin/env python3
"""Collect release licence evidence without downloading or certifying compliance.

Run from the repository root with Python 3.11+, Cargo and populated local caches.
Only this program's output files are written. Dependency-resolution errors fail;
missing legal/rebuild evidence is recorded as a release blocker.
"""
from __future__ import annotations

import argparse
import ast
import gzip
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import tarfile
import tomllib
from urllib.parse import quote, unquote, urljoin, urlsplit
import uuid
import zipfile
import setup_ffmpeg_backend
import windows_crt
from datetime import datetime, timezone

TARGETS = {"windows": "x86_64-pc-windows-msvc", "android": "aarch64-linux-android"}
# Keep local development evidence out of the qualified release target set.
BUILD_TARGETS = {**TARGETS, "linux": "x86_64-unknown-linux-gnu"}
MARKER = ".crossamp-license-inventory.json"
APPLICATION_LICENSE = "LicenseRef-CrossAmp-1.0"
ARTWORK_LICENSE = "LicenseRef-CrossAmp-Artwork-1.0"
ARTWORK_PATH = "licenses/CrossAmp-artwork.txt"
LICENSE_HASHES = {
    "LICENSE": "77b4df0e40090f67cf7c8a6b7d14ad8584dfa94b2fb8cbca6d526be1de9b514e",
    ARTWORK_PATH: "30538af0dcff4695244a2b4d31e6c458f0d3f6feb97ecc14e3c114076b3cc753",
}
APPLICATION_ARCHIVE = "CrossAmp-source.zip"
LOCAL_CARGO = {"rust_lib_cross_amp": "native/audio_engine", "skin_engine": "native/skin_engine",
               "ai_engine": "native/ai_engine"}
LOCAL_PUB = {"cross_amp": ".", "rust_lib_cross_amp": "rust_builder"}


def application_source(platforms: list[str], commit: str) -> str:
    # A local Linux build can contain changes absent from the published ZIP.
    if platforms == ["linux"]:
        return f"https://github.com/VargaJoe/crossamp/tree/{commit}"
    return APPLICATION_ARCHIVE


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def elf_build_id(data: bytes) -> str | None:
    """Read the GNU build identifier preserved when Android strips a library."""
    if len(data) < 64 or data[:6] != b"\x7fELF\x02\x01":
        return None
    offset = struct.unpack_from("<Q", data, 32)[0]
    size, count = struct.unpack_from("<HH", data, 54)
    if size < 56 or offset + size * count > len(data):
        return None
    for number in range(count):
        fields = struct.unpack_from("<IIQQQQQQ", data, offset + number * size)
        if fields[0] != 4:
            continue
        position, end = fields[2], fields[2] + fields[5]
        if end > len(data):
            continue
        while position + 12 <= end:
            namesize, descsize, kind = struct.unpack_from("<III", data, position)
            position += 12
            name = data[position:position + namesize]
            position += (namesize + 3) & ~3
            value = data[position:position + descsize]
            position += (descsize + 3) & ~3
            if position > end:
                break
            if name.rstrip(b"\0") == b"GNU" and kind == 3:
                return value.hex()
    return None


def run(args: list[str], cwd: Path) -> str:
    try:
        result = subprocess.run(args, cwd=cwd, capture_output=True, text=True,
                                encoding="utf-8", errors="replace", timeout=60)
    except (OSError, subprocess.TimeoutExpired) as error:
        raise RuntimeError(f"Cannot run {args[0]}; check the local toolchain/cache") from error
    if result.returncode:
        # Cargo diagnostics can contain personal cache paths. Keep them local.
        raise RuntimeError(f"{args[0]} failed (exit {result.returncode}); "
                           "check the local toolchain, lockfile and offline cache")
    return result.stdout


def json_file(path: Path):
    if not path.is_file():
        raise RuntimeError(f"Required metadata is absent: {path.name}")
    return json.loads(path.read_text(encoding="utf-8"))


def license_expression(value: str | None) -> str:
    return (value or "NOASSERTION").replace("Apache-2.0/MIT", "Apache-2.0 OR MIT").replace(
        "MIT/Apache-2.0", "MIT OR Apache-2.0").replace("Unlicense/MIT", "Unlicense OR MIT")


def detect_license(text: str) -> str:
    """Evidence classification of complete licence text, not a legal conclusion."""
    lower = text.lower()
    found = []
    if "mozilla public license" in lower and ("version 2.0" in lower or "v. 2.0" in lower):
        found.append("MPL-2.0")
    if "apache license" in lower and "version 2.0" in lower:
        found.append("Apache-2.0")
    if "permission is hereby granted, free of charge" in lower and "substantial portions" in lower:
        found.append("MIT")
    if "redistribution and use in source and binary forms" in lower:
        found.append("BSD-3-Clause" if "endorse or promote" in lower else "BSD-2-Clause")
    if "permission to use, copy, modify, and/or distribute" in lower and "for any purpose" in lower:
        found.append("ISC")
    if "this is free and unencumbered software released into the public domain" in lower:
        found.append("Unlicense")
    if "sil open font license" in lower:
        found.append("OFL-1.1")
    if "unicode license v3" in lower:
        found.append("Unicode-3.0")
    # An aggregate or dual licence must be reviewed rather than inventing AND/OR.
    return found[0] if len(set(found)) == 1 else "NOASSERTION"


def license_files(root: Path, recursive: bool = False) -> list[Path]:
    paths = root.rglob("*") if recursive else root.iterdir()
    return sorted(p for p in paths if p.is_file() and re.search(
        r"(?:^|[._-])(licen[sc]e|copying|notice|copyright)(?:[._-]|$)", p.name, re.I))


def checked_license(root: Path, path: str) -> bytes:
    data = (root / path).read_bytes()
    if digest(data) != LICENSE_HASHES[path]:
        raise RuntimeError(f"Expected the complete reviewed CrossAmp license in {path}")
    return data


def application_license(root: Path) -> bytes:
    return checked_license(root, "LICENSE")


def source_constants(path: Path) -> dict:
    result = {}
    def value(node):
        if isinstance(node, ast.Name):
            return result[node.id]
        if isinstance(node, ast.BinOp) and isinstance(node.op, ast.Add):
            return value(node.left) + value(node.right)
        return ast.literal_eval(node)
    for statement in ast.parse(path.read_text(encoding="utf-8")).body:
        if isinstance(statement, ast.Assign) and len(statement.targets) == 1:
            target = statement.targets[0]
            if isinstance(target, ast.Name):
                try:
                    result[target.id] = value(statement.value)
                except (ValueError, TypeError, KeyError):
                    pass
    return result


def clean_projectm_files(root: Path, archive: Path) -> dict[str, bytes]:
    spec = importlib.util.spec_from_file_location("projectm_no_pvr", root / "tests/projectm_no_pvr.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.verify_clean_archive(archive)


def pub_lock(path: Path) -> dict:
    """Read only the generated lockfile's scalar package fields; no YAML library."""
    entries, current = {}, None
    for line in path.read_text(encoding="utf-8").splitlines():
        match = re.match(r"^  ([A-Za-z0-9_]+):$", line)
        if match:
            current = entries.setdefault(match[1], {})
        elif current is not None:
            match = re.match(r"^\s+(dependency|source|version|sha256|url):\s*(.*?)\s*$", line)
            if match:
                current[match[1]] = match[2].strip("\"'")
    return entries


class Inventory:
    def __init__(self, root: Path, output: Path, platforms: list[str]):
        self.root, self.output, self.platforms = root, output, platforms
        self.components, self.blockers, self.files = {}, [], set()
        self.cargo_roots, self.extracted_licenses = {}, {}
        self.artifacts, self.assets, self.materials = [], [], []
        revision = root / "SOURCE_REVISION"
        if not (root / ".git").exists() and revision.is_file():
            # A public export can be extracted inside an unrelated checkout.
            # Never attribute it to the parent repository or certify a clean tree.
            self.commit = revision.read_text(encoding="ascii").strip()
            if not re.fullmatch(r"[a-f0-9]{40}", self.commit):
                raise RuntimeError("Invalid source snapshot revision")
            self.dirty = True
        else:
            self.commit = run(["git", "rev-parse", "HEAD"], root).strip()
            self.dirty = bool(run(["git", "status", "--porcelain", "--untracked-files=normal"], root).strip())
        self.version = re.search(r"^version:\s*(\S+)", (root / "pubspec.yaml").read_text(), re.M)[1]
        self.prepare_output()

    def prepare_output(self):
        if self.output == self.root or self.root.is_relative_to(self.output):
            raise RuntimeError("Output must be a dedicated directory, not the repository or its parent")
        if self.output.exists():
            marker = self.output / MARKER
            existing = [p for p in self.output.rglob("*") if p.is_file()]
            if existing and not marker.is_file():
                raise RuntimeError("Output is not empty and is not owned by this inventory generator")
            if marker.is_file():
                previous = json_file(marker)
                if previous.get("schema_version") != 1:
                    raise RuntimeError("Unsupported previous inventory marker")
                owned = set(previous["generated_files"]) | {MARKER}
                if any(p.relative_to(self.output).as_posix() not in owned for p in existing):
                    raise RuntimeError("Output contains unowned files; choose an empty output directory")
                for relative in sorted(owned):
                    path = (self.output / relative).resolve()
                    if not path.is_relative_to(self.output):
                        raise RuntimeError("Unsafe path in previous inventory marker")
                    if path.is_file():
                        path.unlink()
        self.output.mkdir(parents=True, exist_ok=True)

    def write(self, relative: str, data: bytes):
        path = (self.output / relative).resolve()
        if not path.is_relative_to(self.output):
            raise RuntimeError("Generated path escapes the dedicated output directory")
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        self.files.add(relative)
        return {"path": relative, "sha256": digest(data), "bytes": len(data)}

    def copy(self, source: Path, relative: str):
        return self.write(relative, source.read_bytes())

    def block(self, code: str, component: str, detail: str, platform: str | None = None):
        item = {"code": code, "component": component, "detail": detail}
        if platform:
            item["platform"] = platform
        if item not in self.blockers:
            self.blockers.append(item)

    def component(self, ident: str, name: str, version: str, **fields):
        item = self.components.setdefault(ident, {"id": ident, "name": name,
            "version": version, "platforms": [], "scopes": [], "notices": [], "dependencies": []})
        item.update(fields)
        return item

    def application_component(self, item: dict, package_root: Path):
        # A local path alone is not evidence that we own a package.
        paths = {"cargo": LOCAL_CARGO, "pub": LOCAL_PUB, None: {"CrossAmp": "."}}
        relative = paths[item.get("ecosystem")].get(item["name"])
        if not relative or package_root.resolve() != (self.root / relative).resolve():
            raise RuntimeError("Unreviewed local package: " + item["name"])
        if item.get("ecosystem") == "cargo" and item["declared_license"] != APPLICATION_LICENSE:
            raise RuntimeError("Local Cargo licence disagrees with LICENSE: " + item["name"])
        body = application_license(self.root)
        self.extracted_licenses[APPLICATION_LICENSE] = {
            "licenseId": APPLICATION_LICENSE, "name": "CrossAmp Code License 1.0",
            "extractedText": body.decode("utf-8")}
        notice = self.write(f"notices/{item['id']}/LICENSE", body)
        item.update(first_party=True, declared_license=APPLICATION_LICENSE, notices=[notice],
                    license_evidence="CrossAmp LICENSE (application code only)", source_path=relative,
                    source_obligation=(
                        f"Keep the matching Linux checkout and any local changes. Base: {application_source(self.platforms, self.commit)}"
                        if self.platforms == ["linux"] else f"Supply matching {APPLICATION_ARCHIVE} alongside the release"))

    def notices(self, item: dict, root: Path, recursive: bool = False):
        sources = license_files(root, recursive)
        for source in sources:
            label = source.relative_to(root).as_posix()
            target = f"notices/{item['id']}/{label}"
            evidence = self.copy(source, target)
            if evidence not in item["notices"]:
                item["notices"].append(evidence)
        if not sources:
            self.block("missing-license-text", item["id"], "No local licence/notice file found")
        return sources

    def android_streaming(self):
        if "android" not in self.platforms:
            return
        manifest = json_file(self.root / "licenses/android-streaming-dependencies.json")
        for record in manifest["components"]:
            ident = "maven-" + record["coordinate"].rsplit(":", 1)[0].replace(":", "-")
            item = self.component(ident, record["name"], record["version"],
                platforms=["android"], scopes=["runtime"], ecosystem="maven",
                declared_license=manifest["license"], source_url=record["source_url"],
                artifact_url=record["artifact_url"], artifact_sha256=record["sha256"],
                linkage="Android DEX; unmodified Maven dependency")
            item["notices"] = [self.copy(self.root / path, f"notices/{ident}/{Path(path).name}")
                for path in (manifest["license_file"], manifest["notice_file"])]
            item["dependencies"] = ["maven-" + name.rsplit(":", 1)[0].replace(":", "-")
                for name in record["dependencies"]]

    def cargo(self, platform: str):
        metadata = json.loads(run(["cargo", "metadata", "--locked", "--offline", "--format-version", "1",
            "--manifest-path", "native/Cargo.toml", "--filter-platform", BUILD_TARGETS[platform]], self.root))
        packages = {p["id"]: p for p in metadata["packages"]}
        nodes = {n["id"]: n for n in metadata["resolve"]["nodes"]}
        app = next(p["id"] for p in packages.values() if p["name"] == "rust_lib_cross_amp")
        def closure(kinds):
            seen, pending = set(), [app]
            while pending:
                ident = pending.pop()
                if ident in seen:
                    continue
                if ident not in nodes or ident not in packages:
                    raise RuntimeError("Cargo runtime graph has an unresolved package")
                seen.add(ident)
                pending.extend(d["pkg"] for d in nodes[ident]["deps"]
                    if any(k["kind"] in kinds for k in d["dep_kinds"]))
            return seen
        runtime, building, development = closure({None}), closure({None, "build"}), closure({None, "build", "dev"})
        lock = tomllib.loads((self.root / "native/Cargo.lock").read_text(encoding="utf-8"))
        checksums = {(p["name"], p["version"]): p.get("checksum") for p in lock["package"]}
        ids = {p: "cargo-" + packages[p]["name"] + "-" + packages[p]["version"] for p in development}
        for ident in sorted(development):
            p = packages[ident]
            package_root = Path(p["manifest_path"]).parent
            self.cargo_roots[ids[ident]] = package_root
            item = self.component(ids[ident], p["name"], p["version"], ecosystem="cargo",
                declared_license=license_expression(p.get("license")),
                source_url=f"https://crates.io/api/v1/crates/{p['name']}/{p['version']}/download" if p["source"] else "NOASSERTION",
                checksum=checksums.get((p["name"], p["version"])),
                purl=f"pkg:cargo/{p['name']}@{p['version']}" if p["source"] else None)
            if platform not in item["platforms"]:
                item["platforms"].append(platform)
            scope = "runtime" if ident in runtime else "build" if ident in building else "development"
            if scope not in item["scopes"]:
                item["scopes"].append(scope)
            item.setdefault("platform_scopes", {})[platform] = scope
            if not p["source"]:
                self.application_component(item, package_root)
            elif not item["notices"]:
                self.notices(item, package_root, recursive=True)
            if item["declared_license"] == "NOASSERTION" and item["notices"]:
                texts = [self.output.joinpath(n["path"]).read_text(encoding="utf-8", errors="replace") for n in item["notices"]]
                detected = {detect_license(t) for t in texts} - {"NOASSERTION"}
                item["declared_license"] = detected.pop() if len(detected) == 1 else "NOASSERTION"
                item["license_evidence"] = "local licence files; Cargo metadata omitted licence"
            item["repository_url"] = p.get("repository")
            if scope == "runtime" and item["declared_license"] == "NOASSERTION":
                self.block("unresolved-runtime-license", item["id"], "Licence expression requires review", platform)
            item["dependencies"] = sorted(set(item["dependencies"]) | {ids[d["pkg"]] for d in nodes[ident]["deps"]
                if d["pkg"] in ids and any(k["kind"] is None for k in d["dep_kinds"])})
            if p["source"] and scope == "runtime" and "MPL-2.0" in item["declared_license"] and not item.get("source_material"):
                cached = package_root.parents[2] / "cache" / package_root.parent.name / f"{p['name']}-{p['version']}.crate"
                if cached.is_file() and digest(cached.read_bytes()) == item["checksum"]:
                    item["source_material"] = self.copy(cached, f"source/materials/cargo/{cached.name}")
                    item["source_obligation"] = "MPL source archive collected; notify recipients and preserve MPL terms"
                else:
                    self.block("missing-mpl-source-archive", item["id"], "Exact checksum-verified .crate is absent from local cache", platform)

    def dart(self):
        config_path = self.root / ".dart_tool/package_config.json"
        config = json_file(config_path)
        graph = json_file(self.root / ".dart_tool/package_graph.json")
        packages = {p["name"]: p for p in graph["packages"]}
        roots = {p["name"]: Path(unquote(urlsplit(urljoin(config_path.as_uri(), p["rootUri"])).path).lstrip("/"))
                 if os.name == "nt" else Path(unquote(urlsplit(urljoin(config_path.as_uri(), p["rootUri"])).path))
                 for p in config["packages"]}
        def closure(include_dev):
            seen, pending = set(), graph["roots"][:]
            while pending:
                name = pending.pop()
                if name in seen:
                    continue
                if name not in packages or name not in roots:
                    raise RuntimeError("Dart dependency graph has an unresolved package")
                seen.add(name)
                pending.extend(packages[name].get("dependencies", []))
                if include_dev:
                    pending.extend(packages[name].get("devDependencies", []))
            return seen
        runtime, all_packages = closure(False), closure(True)
        locked = pub_lock(self.root / "pubspec.lock")
        sdk = roots["flutter"].parents[1]
        sdk_version = json_file(sdk / "bin/cache/flutter.version.json")
        self.sdk, self.sdk_version, self.pub_roots = sdk, sdk_version, roots
        self.pub_repository_notes = []
        for name in sorted(all_packages):
            p, entry = packages[name], locked.get(name, {})
            package_root = roots[name]
            source = entry.get("source")
            if source == "hosted" and entry.get("version") != p["version"]:
                raise RuntimeError("Dart package graph differs from pubspec.lock; run locked offline dependency resolution before inventory")
            version = sdk_version["frameworkVersion"] if source == "sdk" else p["version"]
            url = (f"https://github.com/flutter/flutter/tree/{sdk_version['engineRevision']}/engine/src/flutter/lib/ui" if name == "sky_engine" else
                   f"https://pub.dev/api/archives/{name}-{p['version']}.tar.gz" if source == "hosted" else
                   f"https://github.com/flutter/flutter/tree/{sdk_version['frameworkRevision']}/packages/{name}" if source == "sdk" else
                   "NOASSERTION")
            item = self.component("pub-" + name, name, version, ecosystem="pub", source_url=url,
                checksum=entry.get("sha256"), platforms=self.platforms[:],
                scopes=["runtime" if name in runtime else "development"],
                purl=f"pkg:pub/{name}@{p['version']}" if source == "hosted" else None)
            item["dependencies"] = ["pub-" + n for n in p.get("dependencies", []) if n in all_packages]
            if source in {None, "path"}:
                self.application_component(item, package_root)
                continue
            notice_root = sdk if source == "sdk" and not license_files(package_root) else package_root
            self.notices(item, notice_root)
            texts = [self.output.joinpath(n["path"]).read_text(encoding="utf-8", errors="replace") for n in item["notices"]]
            detected = {detect_license(t) for t in texts} - {"NOASSERTION"}
            item["declared_license"] = detected.pop() if len(detected) == 1 else "NOASSERTION"
            item["license_evidence"] = "classification of copied licence text; review before release"
            if name == "sky_engine":
                item["version"] = sdk_version["engineRevision"]
                item["package_version"] = p["version"]
                item["distribution_origin"] = f"https://storage.googleapis.com/flutter_infra_release/flutter/{sdk_version['engineRevision']}/sky_engine.zip"
                self.aggregate_license(item, "LicenseRef-Flutter-SkyEngine-Aggregate",
                    "Official sky_engine distribution aggregate; retained complete, not simplified to one licence")
            repository = re.search(r"^repository:\s*[\"']?([^\s\"']+)", (package_root / "pubspec.yaml").read_text(encoding="utf-8"), re.M)
            if repository:
                self.pub_repository_notes.append((repository[1].rstrip("/").removesuffix(".git"), p["version"], item))
            if name in runtime and item["declared_license"] == "NOASSERTION":
                self.block("unresolved-runtime-license", item["id"], "Dart licence text needs manual classification")
        engine = self.component("flutter-engine", "Flutter engine", sdk_version["engineRevision"],
            ecosystem="native", declared_license="NOASSERTION", platforms=self.platforms[:], scopes=["runtime"],
            source_url=f"https://github.com/flutter/flutter/tree/{sdk_version['engineRevision']}/engine/src/flutter")
        for platform in self.platforms:
            folder = sdk / "bin/cache/artifacts/engine" / {
                "windows": "windows-x64", "android": "android-arm64-release",
                "linux": "linux-x64-release"}[platform]
            for source in sorted(folder.glob("LICENSE*.md" if platform == "linux" else "license*.md")):
                engine["notices"].append(self.copy(source, f"notices/flutter-engine/{platform}-{source.name}"))
        if engine["notices"]:
            self.aggregate_license(engine, "LicenseRef-Flutter-Engine-Aggregate",
                "Official cached engine artifact notices, retained complete for selected platforms")
        else:
            self.block("missing-license-text", engine["id"], "No cached engine artifact notices found")
        dart = self.component("dart-sdk", "Dart SDK", sdk_version["dartSdkVersion"], ecosystem="toolchain",
            declared_license="BSD-3-Clause", platforms=self.platforms[:], scopes=["build"],
            source_url=f"https://github.com/dart-lang/sdk/tree/{sdk_version['dartSdkVersion']}")
        self.notices(dart, sdk / "bin/cache/dart-sdk")

    def resolve_shared_license_evidence(self):
        evidence_root = self.root / "licenses/evidence"
        manifest = json_file(evidence_root / "MANIFEST.json")
        for entry in manifest["components"]:
            item = self.components.get(entry["component"])
            if not item or item["notices"]:
                continue
            if item["version"] != entry["version"] or item.get("checksum") != entry["crate_sha256"]:
                raise RuntimeError("Tracked upstream licence evidence no longer matches the Cargo lockfile")
            package_root = self.cargo_roots[item["id"]]
            archive = package_root.parents[2] / "cache" / package_root.parent.name / f"{item['name']}-{item['version']}.crate"
            if not archive.is_file() or digest(archive.read_bytes()) != entry["crate_sha256"]:
                raise RuntimeError("Cannot verify upstream licence evidence against the exact cached crate")
            with tarfile.open(archive) as source:
                member = next(m for m in source.getmembers() if m.name.endswith("/.cargo_vcs_info.json"))
                vcs = json.load(source.extractfile(member))
            if vcs["git"]["sha1"] != entry["source_revision"] or vcs.get("path_in_vcs", "") != entry["source_path"]:
                raise RuntimeError("Tracked licence revision differs from the exact published crate")
            for record in [entry["source_manifest"], *entry["files"]]:
                path = (evidence_root / record["file"]).resolve()
                if not path.is_relative_to(evidence_root.resolve()) or digest(path.read_bytes()) != record["sha256"]:
                    raise RuntimeError("Tracked upstream licence evidence hash mismatch")
                if record is entry["source_manifest"]:
                    upstream = tomllib.loads(path.read_text(encoding="utf-8"))["package"]
                    if upstream["name"] != item["name"] or upstream["version"] != item["version"] or license_expression(upstream["license"]) != item["declared_license"]:
                        raise RuntimeError("Exact upstream manifest does not confirm package licence/version")
                    item["upstream_manifest"] = self.copy(path,
                        f"source/materials/evidence/{item['id']}/Cargo.toml")
                    item["upstream_manifest"]["source_url"] = record["source_url"]
                else:
                    notice = self.copy(path, f"notices/{item['id']}/{path.name}")
                    notice["source_url"] = record["source_url"]
                    item["notices"].append(notice)
            item["source_revision"] = entry["source_revision"]
            item["license_evidence"] = "Exact checksum-verified published crate VCS revision and upstream package manifest; complete root licence texts at same revision"
        self.copy(evidence_root / "MANIFEST.json", "source/materials/evidence/MANIFEST.json")
        # Some published workspace subcrates omit their root licence file. Reuse
        # an equal-version package's notice only when its repository is identical.
        for item in list(self.components.values()):
            if item.get("ecosystem") != "cargo" or item["notices"]:
                continue
            repository = (item.get("repository_url") or "").rstrip("/").removesuffix(".git")
            peers = [p for repo, version, p in self.pub_repository_notes
                     if repo == repository and version == item["version"] and p["notices"]
                     and p["declared_license"] == item["declared_license"]]
            peers.extend(p for p in self.components.values() if p["id"] != item["id"]
                         and (p.get("repository_url") or "").rstrip("/").removesuffix(".git") == repository
                         and repository and p["version"] == item["version"] and p["notices"]
                         and p.get("declared_license") == item["declared_license"])
            if peers:
                item["notices"] = peers[0]["notices"][:]
                item["license_evidence"] = "same upstream repository and equal-version Dart package licence"
        # MPL's standard text has no per-crate copyright owner. Extract its full
        # body from the cached engine aggregate, retaining where it was obtained.
        standard = None
        sky = self.components.get("pub-sky_engine", {})
        for notice in sky.get("notices", []):
            text = (self.output / notice["path"]).read_text(encoding="utf-8", errors="replace")
            start = text.find("Mozilla Public License Version 2.0\n")
            exhibit = text.find('\nExhibit B - "Incompatible With Secondary Licenses" Notice', start)
            end = re.search(r"defined by the Mozilla Public License, v\. 2\.0\.", text[exhibit:]) if exhibit >= 0 else None
            if start >= 0 and end:
                body = text[start:exhibit + end.end()] + "\n"
                if "3.2. Distribution of Executable Form" in body and "Exhibit A" in body:
                    standard = self.write("notices/standard/MPL-2.0.txt", body.encode())
                    standard["extracted_from"] = notice["path"]
                    break
        for item in self.components.values():
            if item.get("ecosystem") == "cargo" and not item.get("first_party") and item.get("declared_license") == "MPL-2.0" and standard:
                item["notices"].append(standard)
                item["license_evidence"] = "standard MPL2 text from cached engine notice; crate source retains contributor headers"
        self.blockers = [b for b in self.blockers if b["code"] != "missing-license-text"
                         or not self.components[b["component"]]["notices"]]

    def aggregate_license(self, item: dict, identifier: str, explanation: str):
        """Preserve a verified distribution aggregate as an opaque SPDX reference.

        This records the actual upstream declaration, not an inferred AND/OR
        expression or a conclusion that every included term applies to a binary.
        """
        body = "\n\n".join((self.output / n["path"]).read_text(encoding="utf-8", errors="replace")
                            for n in item["notices"])
        self.extracted_licenses[identifier] = {"licenseId": identifier,
            "name": item["name"] + " official distribution notice aggregate",
            "extractedText": body, "comment": explanation,
            "seeAlsos": [item["source_url"]]}
        item["declared_license"] = identifier
        item["license_evidence"] = explanation
        item["license_assessment"] = "upstream aggregate retained; applicability and compliance not certified"

    def ffmpeg_source_evidence(self, item: dict):
        """Attach separately acquired source evidence while keeping its open gate.

        This offline collector never obtains a replacement binary or infers that
        an upstream tree is the complete source of a statically linked build.
        """
        folder = self.root / "build/release-readiness/ffmpeg-source-evidence"
        manifest_path = folder / "MANIFEST.json"
        if not manifest_path.is_file():
            return
        manifest = json_file(manifest_path)
        if manifest.get("schema_version") != 1 or manifest.get("binary_sha256") != item["binary_sha256"]:
            raise RuntimeError("FFmpeg source evidence belongs to another binary; reacquire evidence for the exact pin")
        readme = (self.root / "vendor/ffmpeg/README.txt").read_text(errors="replace")
        upstream = re.search(r"github\.com/FFmpeg/FFmpeg/commit/([a-f0-9]{7,40})", readme)
        revision = manifest.get("upstream_revision", "")
        if not upstream or not re.fullmatch(r"[a-f0-9]{40}", revision) or not revision.startswith(upstream[1]):
            raise RuntimeError("FFmpeg source evidence revision disagrees with the pinned vendor README")
        materials = []
        for record in manifest["files"]:
            source = (folder / record["file"]).resolve()
            if not source.is_relative_to(folder.resolve()) or digest(source.read_bytes()) != record["sha256"]:
                raise RuntimeError("FFmpeg source evidence hash/path mismatch")
            material = self.copy(source, "source/materials/ffmpeg/" + record["file"])
            material["kind"] = record["kind"]
            if record.get("source_url"):
                material["source_url"] = record["source_url"]
            materials.append(material)
            if record["file"] == manifest["upstream_source_file"]:
                item["source_material"] = material
        item["upstream_revision"] = revision
        item["source_evidence"] = self.copy(manifest_path, "source/materials/ffmpeg/MANIFEST.json")
        item["source_evidence_materials"] = materials
        item["source_bundle_status"] = "partial upstream-source/configuration evidence; exact static dependency source/patch/build closure unresolved"
        item["source_obligation"] = "Complete corresponding source remains a publication blocker; collected upstream tree is not a compliance certificate"

    def projectm_vendors(self, archive: Path, revision: str):
        # Read the pinned release archive itself: NOTICE version labels may drift.
        with tarfile.open(archive) as source:
            members = [m for m in source.getmembers() if m.isfile() and "/vendor/" in m.name]
            vendor_names = sorted({m.name.split("/vendor/", 1)[1].split("/", 1)[0] for m in members
                                   if "/" in m.name.split("/vendor/", 1)[1]})
            manifests = json_file(self.root / "assets/visualizations/licenses/SOURCE_MANIFEST.json")
            for vendor in vendor_names:
                files = [m for m in members if m.name.split("/vendor/", 1)[1].startswith(vendor + "/")]
                aggregate = hashlib.sha256()
                contents = {}
                for member in sorted(files, key=lambda m: m.name):
                    data = source.extractfile(member).read()
                    relative = member.name.split("/vendor/", 1)[1]
                    aggregate.update(relative.encode() + b"\0" + hashlib.sha256(data).digest())
                    contents[relative] = data
                version = "vendored-at-" + revision[:12]
                if vendor == "projectm-eval":
                    text = contents[vendor + "/CMakeLists.txt"].decode()
                    match = re.search(r"\bVERSION\s+(\d+\.\d+\.\d+)", text)
                    if match:
                        version = match[1]
                elif vendor == "glm":
                    text = contents[vendor + "/detail/setup.hpp"].decode()
                    version = ".".join(re.search(r"#define\s+GLM_VERSION_" + key + r"\s+(\d+)", text)[1]
                                       for key in ["MAJOR", "MINOR", "PATCH", "REVISION"])
                ident = "projectm-vendor-" + vendor.lower()
                matches = [m for m in manifests if "/vendor/" + vendor.lower() in m["source"].lower()
                           or vendor == "glm" and "g-truc/glm" in m["source"]
                           or vendor == "projectm-eval" and "projectm-eval/" in m["source"]]
                notices = [self.copy(self.root / "assets/visualizations" / m["file"],
                                    f"notices/{ident}/" + Path(m["file"]).name) for m in matches]
                text = "\n".join((self.output / n["path"]).read_text(errors="replace") for n in notices)
                item = self.component(ident, vendor, version, ecosystem="native-vendored", scopes=["runtime"],
                    platforms=self.platforms[:], linkage="compiled-into-projectM" if vendor != "glm" else "header-only",
                    declared_license=detect_license(text), notices=notices,
                    source_url=f"https://github.com/projectM-visualizer/projectm/tree/{revision}/vendor/{vendor}",
                    upstream_source_tree_sha256=aggregate.hexdigest(), source_tree_files=len(files),
                    source_material=self.components["projectm"].get("source_material"),
                    source_revision=revision, license_evidence="copied vendored notices; aggregate terms may require review")
                if vendor == "SOIL2":
                    provenance_path = self.root / "assets/visualizations/licenses/PROJECTM_VENDORED_PROVENANCE.json"
                    provenance = json_file(provenance_path)
                    if provenance["projectmCommit"] != revision:
                        raise RuntimeError("Vendored provenance belongs to another projectM revision")
                    actual = {"vendor/" + name: digest(data) for name, data in contents.items()}
                    if actual != provenance["files"] or digest(archive.read_bytes()) != provenance["archive"]["sha256"]:
                        raise RuntimeError("Clean SOIL2 archive/file set differs from vendored provenance")
                    clean_projectm_files(self.root, archive)
                    item["derived_source_tree_sha256"] = item.pop("upstream_source_tree_sha256")
                    item["source_derivation"] = "tests/patches/projectm-4.1.8-no-pvr.json"
                    for filename, expected in provenance["preservedNotices"].items():
                        path = provenance_path.parent / filename
                        if digest(path.read_bytes()) != expected:
                            raise RuntimeError("Vendored notice hash mismatch: " + filename)
                        record = self.copy(path, f"notices/{ident}/" + filename)
                        if record not in item["notices"]:
                            item["notices"].append(record)
                    item["provenance"] = self.copy(provenance_path, f"notices/{ident}/PROJECTM_VENDORED_PROVENANCE.json")
                    if provenance["releaseBlocker"]:
                        item["declared_license"] = "NOASSERTION"
                        self.block("soil2-provenance-review", ident, provenance["releaseBlocker"])
                    else:
                        item["declared_license"] = "LicenseRef-projectM-SOIL2-no-PVR"
                        self.aggregate_license(item, item["declared_license"],
                            "Exact no-PVR SOIL2 source and preserved public-domain, MIT and Apache-2.0 notices; sanitizer and full archive hash verified")
                        item["pvr_exclusion_verified"] = True
                self.components["projectm"]["dependencies"].append(ident)
                notice_text = (self.root / "assets/visualizations/NOTICE.md").read_text()
                if vendor == "projectm-eval" and f"projectm-eval {version}" not in notice_text:
                    self.block("vendor-notice-version-mismatch", ident,
                        "Pinned archive reports " + version + "; checked-in NOTICE has another version label")

    def native(self):
        pin = source_constants(self.root / "tests/setup_visualization_backend.py")
        patch = json_file(self.root / "tests/patches/projectm-4.1.8-strict-shader-errors.json")
        for filename, _, url, expected in pin["SOURCES"]:
            name = "projectm" if filename.startswith("libprojectM") else "glew"
            platforms = self.platforms[:] if name == "projectm" else [p for p in self.platforms if p == "windows"]
            if not platforms:
                continue
            item = self.component(name, "projectM" if name == "projectm" else "GLEW", "4.1.8" if name == "projectm" else "2.2.0",
                declared_license="LGPL-2.1-or-later" if name == "projectm" else "BSD-3-Clause AND MIT",
                source_url=url, platforms=platforms, scopes=["runtime"], linkage="shared")
            item["selected_license_version"] = "LGPL-3.0" if name == "projectm" else None
            archive = self.root / "build/projectm-4.1.8" / filename
            if archive.is_file() and digest(archive.read_bytes()) == expected:
                if name == "projectm":
                    clean_projectm_files(self.root, archive)
                item["source_material"] = self.copy(archive, f"source/materials/native/{filename}")
            else:
                self.block("missing-native-source-archive", name, "Pinned source archive missing or hash mismatch")
            item["source_archive_sha256"] = expected
            if name == "projectm":
                item["upstream_source_url"] = url
                item["source_url"] = "NOASSERTION"
                item["source_download_note"] = "The upstream URL is origin metadata; use the bundled checksum-verified clean no-PVR archive, not the original release archive"
                item["upstream_revision"] = pin["COMMIT"]
                item["derived_revision"] = pin["REVISION"]
                item["patch"] = self.copy(self.root / "tests/patches/projectm-4.1.8-strict-shader-errors.patch",
                                          "source/materials/native/projectm-4.1.8-strict-shader-errors.patch")
                if item["patch"]["sha256"] != patch["patch_sha256"]:
                    self.block("projectm-patch-hash-mismatch", name, "Patch differs from its provenance JSON")
                item["patch_provenance"] = self.copy(self.root / "tests/patches/projectm-4.1.8-strict-shader-errors.json",
                    "source/materials/native/projectm-4.1.8-strict-shader-errors.json")
                item["recipes"] = [self.copy(self.root / recipe, "source/materials/recipes/" + Path(recipe).name)
                    for recipe in ["tests/setup_visualization_backend.py", "tests/setup-visualization-backend.ps1",
                                   "tests/setup_android_visualization_backend.py", "tests/setup-android-visualization-backend.ps1",
                                   "tests/projectm_no_pvr.py"]]
                item["source_sanitizer_provenance"] = self.copy(
                    self.root / "tests/patches/projectm-4.1.8-no-pvr.json",
                    "source/materials/native/projectm-4.1.8-no-pvr.json")
                item["source_bundle_status"] = "materials collected; standalone rebuild/relink not certified"
                if item.get("source_material"):
                    self.projectm_vendors(archive, pin["COMMIT"])
                proof_path = self.root / "tests/user-projectm-replacement/qualification.json"
                proof = json_file(proof_path)
                if proof["projectm_commit"] != pin["COMMIT"] or proof["strict_patch_sha256"] != patch["patch_sha256"]:
                    raise RuntimeError("Curated replacement evidence belongs to different projectM sources")
                current = proof.get("current_source")
                current = current if isinstance(current, dict) else {}
                sanitizer = json_file(self.root / "tests/patches/projectm-4.1.8-no-pvr.json")
                source_pins = {"projectm_revision": pin["REVISION"], "source_archive_sha256": expected,
                    "strict_patch_sha256": patch["patch_sha256"], "strict_source_sha256": sanitizer["strict_tree_sha256"],
                    "sanitizer_manifest_sha256": item["source_sanitizer_provenance"]["sha256"]}
                source_pins_match = (proof.get("schema_version") == 2 and bool(item.get("source_material")) and
                    item["patch"]["sha256"] == patch["patch_sha256"] and
                    all(current.get(key) == value for key, value in source_pins.items()))
                item["bounded_replacement_evidence"] = self.copy(proof_path,
                    "source/materials/native/projectm-replacement-qualification.json")
                for platform in platforms:
                    evidence = current.get(platform)
                    evidence = evidence if isinstance(evidence, dict) else {}
                    verified = source_pins_match and evidence.get("rebuild_replacement_verified") is True
                    item.setdefault("replacement_verification", {})[platform] = {
                        "verified": verified, "source_pins_match": source_pins_match,
                        "scope": evidence.get("scope", "No current bounded replacement proof is recorded")}
                    if not verified:
                        reason = evidence.get("remaining", "Current source rebuild and application library replacement are not verified")
                        if not source_pins_match:
                            reason = "Current curated evidence schema/source pins do not match the selected source; " + reason
                        self.block("projectm-replacement-unverified", name,
                            reason + "; older proof applies only to historical strict-v4 artifacts", platform)
        notice_root = self.root / "assets/visualizations/licenses"
        for name in ["projectm", "glew"]:
            if name in self.components:
                # Vendored notice names include component-specific prefixes and
                # extracted MIT texts; preserve every text in this curated folder.
                self.components[name]["notices"] = [self.copy(path, f"notices/{name}/{path.name}")
                    for path in sorted(notice_root.glob("*.txt"))]
        if "windows" in self.platforms:
            provenance, text = windows_crt.terms(self.root)
            crt = self.component('microsoft-vc143-crt', 'Microsoft Visual C++ runtime', '2015-2022',
                platforms=['windows'], scopes=['runtime'], linkage='shared',
                declared_license='LicenseRef-Microsoft-Visual-Cpp-Runtime',
                source_url=provenance['runtime_terms_url'], notices=[
                    self.copy(text, 'notices/microsoft-vc143-crt/' + text.name)])
            crt['redistribution_evidence'] = self.copy(self.root / 'licenses/windows-crt-provenance.json',
                'notices/microsoft-vc143-crt/windows-crt-provenance.json')
            self.aggregate_license(crt, 'LicenseRef-Microsoft-Visual-Cpp-Runtime',
                'Complete Microsoft runtime terms; developer redistribution authority documented separately')
            folder = self.root / "vendor/ffmpeg"
            binary = folder / "ffmpeg.exe"
            pin = json_file(self.root / "tools/ffmpeg/qualified-build.json")
            ffmpeg = self.component("ffmpeg", "FFmpeg CrossAmp audio", "7.1.1-crossamp-audio-1",
                platforms=["windows"], scopes=["runtime"], declared_license="LGPL-2.1-or-later",
                linkage="separate-static-executable", source_url="https://github.com/FFmpeg/FFmpeg/commit/" +
                "db69d06eeeab4f46da15030a80d539efb4503ca8")
            ffmpeg["expected_binary_sha256"] = pin["binary_sha256"]
            if not binary.is_file():
                self.block("missing-ffmpeg-binary", "ffmpeg", "Run the qualified source-build setup", "windows")
            else:
                ffmpeg["binary_sha256"] = digest(binary.read_bytes())
                text = run([str(binary), "-version"], self.root)
                ffmpeg["reported_version"] = re.search(r"ffmpeg version\s+(\S+)", text)[1]
                ffmpeg["configuration"] = next(line.removeprefix("configuration: ") for line in text.splitlines()
                    if line.startswith("configuration:"))
                if ffmpeg["binary_sha256"] != pin["binary_sha256"]:
                    ffmpeg["name"] = "FFmpeg unqualified/historical build"
                    ffmpeg["declared_license"] = "NOASSERTION"
                    if ffmpeg["binary_sha256"] == "b90225987bdd042cca09a1efb5e34e9848f2d1dbf5fbcd388753a44145522997":
                        ffmpeg["version"] = "7.1.1-Gyan-essentials"
                        ffmpeg["declared_license"] = "GPL-3.0-or-later"
                        self.ffmpeg_source_evidence(ffmpeg)
                    self.block("ffmpeg-corresponding-source-incomplete", "ffmpeg",
                        "Historical/unknown executable is not covered by the qualified CrossAmp source build", "windows")
                else:
                    source = folder / "ffmpeg-source.zip"
                    installed = json_file(folder / "QUALIFIED.json")
                    if digest(source.read_bytes()) != installed.get("selected_source_package_sha256", installed["source_package_sha256"]):
                        raise RuntimeError("Installed FFmpeg source ZIP differs from its receipt")
                    receipt = setup_ffmpeg_backend.verify(folder, source, pin, installed=True)
                    ffmpeg["source_material"] = self.copy(source, "source/materials/ffmpeg/ffmpeg-source.zip")
                    ffmpeg["build_receipt"] = self.copy(folder / "BUILD.json", "source/materials/ffmpeg/BUILD.json")
                    ffmpeg["qualification"] = self.copy(folder / "QUALIFIED.json", "source/materials/ffmpeg/QUALIFIED.json")
                    ffmpeg["upstream_revision"] = "db69d06eeeab4f46da15030a80d539efb4503ca8"
                    ffmpeg["source_bundle_status"] = "Exact FFmpeg/runtime source, notices and offline build recipe verified; fresh extracted rebuild and remote PCM tests recorded"
                    ffmpeg["toolchain_image"] = receipt["toolchain_image"]
                    ffmpeg["source_patches"] = []
                    lock = json_file(self.root / "tools/ffmpeg/source-lock.json")
                    for ident, prefix in [("mingw-w64", "mingw-"), ("compiler-rt", "compiler-rt-")]:
                        spec = next(x for x in lock["files"] if x["id"] == ident)
                        child = self.component("ffmpeg-" + ident, ident, spec["revision"],
                            platforms=["windows"], scopes=["runtime"], ecosystem="native-runtime",
                            linkage="runtime-object-code-in-FFmpeg", source_url=spec["url"],
                            source_material=ffmpeg["source_material"], source_archive_sha256=spec["sha256"],
                            source_archive_in_zip="tools/ffmpeg/inputs/" + spec["file"], notices=[])
                        for path in sorted((folder / "notices").glob(prefix + "*")):
                            child["notices"].append(self.copy(path, "notices/ffmpeg-" + ident + "/" + path.name))
                        self.aggregate_license(child, "LicenseRef-FFmpeg-" + ident,
                            "Exact upstream runtime notice aggregate; source and complete original terms in the companion")
                        ffmpeg["dependencies"].append(child["id"])
            self.notices(ffmpeg, folder, recursive=True)
        if "android" in self.platforms:
            receipt = self.root / "build/android-projectm-4.1.8/arm64-v8a/install/build-receipt.json"
            if receipt.is_file():
                value = json_file(receipt)
                self.components["projectm"]["android_receipt"] = {k: value[k] for k in
                    ["revision", "abi", "api", "gles", "ndk", "source_sha256", "library_sha256", "page_size"]}
                sdk = Path(os.environ.get("ANDROID_SDK_ROOT") or os.environ.get("ANDROID_HOME") or
                           str(Path(os.environ.get("LOCALAPPDATA", "")) / "Android/Sdk"))
                ndk = sdk / "ndk" / value["ndk"]
                item = self.component("android-libcxx", "Android NDK libc++ runtime", value["ndk"],
                    platforms=["android"], scopes=["runtime"], declared_license="NOASSERTION",
                    source_url="https://android.googlesource.com/platform/ndk/", linkage="shared")
                self.notices(item, ndk)
                properties = ndk / "source.properties"
                runtime = ndk / "toolchains/llvm/prebuilt/windows-x86_64/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so"
                toolchain_notice = ndk / "NOTICE.toolchain"
                if properties.is_file() and runtime.is_file() and toolchain_notice.is_file():
                    revision = re.search(r"^Pkg.Revision\s*=\s*(\S+)", properties.read_text(), re.M)
                    text = toolchain_notice.read_text(encoding="utf-8", errors="replace")
                    position = text.find("The libc++ library is dual licensed")
                    heading = "The LLVM Project is under the Apache License v2.0 with LLVM Exceptions:"
                    start, end = text.rfind(heading, 0, position), text.find(heading, position)
                    if revision and revision[1] == value["ndk"] and 0 <= start < position < end:
                        section = text[start:end]
                        if "---- LLVM Exceptions to the Apache 2.0 License ----" in section and "University of Illinois/NCSA" in section:
                            notice = self.write("notices/android-libcxx/libcxx-LICENSE.txt", section.encode())
                            notice["extracted_from"] = "notices/android-libcxx/NOTICE.toolchain"
                            item["notices"].append(notice)
                            item["selected_license_expression"] = "Apache-2.0 WITH LLVM-exception"
                            item["runtime_origin"] = {"ndk_version": revision[1], "abi": "arm64-v8a",
                                "sha256": digest(runtime.read_bytes()),
                                "gnu_build_id": elf_build_id(runtime.read_bytes()),
                                "distribution_origin": "https://dl.google.com/android/repository/android-ndk-r27-windows.zip"}
                            # Reference the exact libc++ section, not unrelated GPL
                            # toolchain notices that happen to share the same file.
                            saved = item["notices"]
                            item["notices"] = [notice]
                            self.aggregate_license(item, "LicenseRef-Android-NDK-Libcxx",
                                "Exact NDK libc++ section: current Apache2/LLVM exception and preserved legacy MIT/NCSA text; NDK version verified from source.properties")
                            item["notices"] = saved
                if not item.get("runtime_origin"):
                    self.block("libcxx-license-review", item["id"], "Cannot bind complete libc++ licence section and runtime to the selected NDK version", "android")
            else:
                self.block("missing-android-projectm-receipt", "projectm", "Build receipt is absent", "android")

    def packaged_artifacts(self):
        mapping = {"ffmpeg.exe": "ffmpeg", "projectM-4.dll": "projectm", "glew32.dll": "glew",
            "flutter_windows.dll": "flutter-engine", "rust_lib_cross_amp.dll": "cargo-rust_lib_cross_amp-0.1.0",
            "cross_amp.exe": "crossamp", "crossamp_visualizer.exe": "crossamp",
            "libprojectM-4.so": "projectm", "libflutter.so": "flutter-engine", "libc++_shared.so": "android-libcxx",
            "librust_lib_cross_amp.so": "cargo-rust_lib_cross_amp-0.1.0", "libapp.so": "pub-cross_amp",
            "libcrossamp_visualization.so": "crossamp"}
        # Local package version may change independently of the application.
        rust = next(c["id"] for c in self.components.values() if c["name"] == "rust_lib_cross_amp" and c.get("ecosystem") == "cargo")
        mapping["rust_lib_cross_amp.dll"] = mapping["librust_lib_cross_amp.so"] = rust
        def add(name: str, data: bytes, platform: str, path: str):
            component = mapping.get(name)
            if component is None and name.endswith("_plugin.dll"):
                candidate = "pub-" + name.removesuffix("_plugin.dll")
                component = candidate if candidate in self.components else None
            self.artifacts.append({"path": path, "platform": platform, "sha256": digest(data),
                                   "bytes": len(data), "component": component})
            if component == "ffmpeg" and digest(data) != self.components[component].get("binary_sha256"):
                self.block("packaged-ffmpeg-source-mismatch", component,
                    "Raw built FFmpeg differs from the binary covered by the selected source companion; rebuild or restage", platform)
            if component == "android-libcxx":
                origin = self.components[component].get("runtime_origin", {})
                build_id = elf_build_id(data)
                self.artifacts[-1]["gnu_build_id"] = build_id
                self.artifacts[-1]["origin_build_id_matches"] = bool(build_id and build_id == origin.get("gnu_build_id"))
                if not self.artifacts[-1]["origin_build_id_matches"]:
                    self.block("libcxx-runtime-origin-mismatch", component,
                        "Packaged libc++ build identifier does not match the exact selected NDK; stripping can alter file hashes", platform)
            if component is None:
                self.block("unmapped-native-artifact", name, "Native artifact is not mapped to source metadata", platform)
        for platform in self.platforms:
            if platform == "windows":
                folder = self.root / "build/windows/x64/runner/Release"
                if not folder.is_dir():
                    self.block("missing-built-artifact", "crossamp", "Windows Release directory is absent", platform)
                    continue
                for file in sorted(folder.iterdir()):
                    if file.is_file() and file.suffix.lower() in {".exe", ".dll"}:
                        add(file.name, file.read_bytes(), platform, file.relative_to(self.root).as_posix())
                self.flutter_assets(folder / "data/flutter_assets", platform)
                stale = folder / "data/projectM-source/build/projectm-4.1.7"
                if stale.exists():
                    self.block("stale-build-materials", "projectm", "Release tree retains projectM 4.1.7 material; stage from a clean directory", platform)
            else:
                apk = self.root / "build/app/outputs/flutter-apk/app-release.apk"
                if not apk.is_file():
                    self.block("missing-built-artifact", "crossamp", "Android Release APK is absent", platform)
                    continue
                self.artifacts.append({"path": apk.relative_to(self.root).as_posix(), "platform": platform,
                    "sha256": digest(apk.read_bytes()), "bytes": apk.stat().st_size, "component": "crossamp"})
                with zipfile.ZipFile(apk) as archive:
                    for name in sorted(archive.namelist()):
                        if name.startswith("lib/") and name.endswith(".so"):
                            add(Path(name).name, archive.read(name), platform, "apk!/" + name)
                    self.flutter_assets(None, platform, archive)

    def flutter_assets(self, folder: Path | None, platform: str, archive: zipfile.ZipFile | None = None):
        prefix = "assets/flutter_assets/"
        def read(relative):
            # Flutter stores URI-encoded asset paths (notably spaces in preset
            # names), while AssetManifest.json retains logical decoded keys.
            encoded = quote(relative, safe="/")
            try:
                return archive.read(prefix + encoded) if archive else (folder / encoded).read_bytes()
            except (KeyError, FileNotFoundError):
                if encoded == relative:
                    raise
                return archive.read(prefix + relative) if archive else (folder / relative).read_bytes()
        try:
            compressed = read("NOTICES.Z")
            full = gzip.decompress(compressed)
            notice = self.write(f"notices/flutter-generated/{platform}-NOTICES.txt", full)
            self.components["flutter-engine"]["notices"].append(notice)
            self.artifacts.append({"path": ("apk!/" + prefix if archive else folder.relative_to(self.root).as_posix() + "/") + "NOTICES.Z",
                "platform": platform, "sha256": digest(compressed), "bytes": len(compressed), "component": "flutter-engine"})
            fonts = json.loads(read("FontManifest.json"))
            for family in fonts:
                for font in family["fonts"]:
                    relative, data = font["asset"], read(font["asset"])
                    component = "pub-" + relative.split("/")[1] if relative.startswith("packages/") else "flutter-engine"
                    if relative == "fonts/MaterialIcons-Regular.otf":
                        component = "material-icons"
                        if component not in self.components:
                            stamp = self.sdk / "bin/internal/material_fonts.version"
                            version = stamp.read_text().strip() if stamp.is_file() else "Flutter-SDK-" + self.sdk_version["frameworkVersion"]
                            font_component = self.component(component, "Material icons font", version, platforms=self.platforms[:],
                                scopes=["runtime"], declared_license="Apache-2.0", source_url="https://github.com/google/material-design-icons",
                                version_evidence="Flutter pinned material-fonts cache; built font has an exact artifact hash")
                            self.notices(font_component, self.sdk / "bin/cache/artifacts/material_fonts")
                            self.components["pub-flutter"]["dependencies"].append(component)
                    self.assets.append({"path": relative, "platform": platform, "kind": "font", "family": family["family"],
                        "sha256": digest(data), "bytes": len(data), "component": component,
                        "notice_evidence": notice["path"]})
            manifest = json.loads(read("AssetManifest.json"))
            for relative in sorted(manifest):
                data = read(relative)
                component = "pub-" + relative.split("/")[1] if relative.startswith("packages/") else "crossamp"
                item = {"path": relative, "platform": platform, "kind": "packaged-asset",
                        "sha256": digest(data), "bytes": len(data), "component": component}
                original = self.root / relative
                if original.is_file():
                    item["source_hash_matches"] = item["sha256"] == digest(original.read_bytes())
                    if not item["source_hash_matches"]:
                        self.block("stale-packaged-asset", relative, "Built asset differs from current source; rebuild before staging", platform)
                self.assets.append(item)
        except (KeyError, OSError, ValueError) as error:
            self.block("missing-flutter-artifact-notices", "flutter-engine", "Built notices/font metadata is absent or unreadable", platform)

    def bundled_assets(self):
        artwork = checked_license(self.root, ARTWORK_PATH)
        self.extracted_licenses[ARTWORK_LICENSE] = {
            "licenseId": ARTWORK_LICENSE, "name": artwork.decode("utf-8").splitlines()[0],
            "extractedText": artwork.decode("utf-8")}
        self.write("notices/crossamp/CrossAmp-artwork.txt", artwork)
        folder = self.root / "assets/visualizations"
        recorded = {x["file"]: x for x in json_file(folder / "licenses/SOURCE_MANIFEST.json")}
        for file in sorted(folder.rglob("*")):
            if not file.is_file():
                continue
            relative = file.relative_to(folder).as_posix()
            data, entry = file.read_bytes(), recorded.get(relative)
            item = {"path": "assets/visualizations/" + relative, "sha256": digest(data), "bytes": len(data),
                    "kind": "preset" if file.suffix == ".milk" else "texture" if file.suffix == ".png" else "notice"}
            if entry:
                # The manifest includes both projectM examples and the original
                # CrossAmp presets. Their file extensions are identical.
                if entry.get("source") == "CrossAmp original contribution" and entry.get("license") == ARTWORK_LICENSE:
                    item.update(declared_license=ARTWORK_LICENSE, copyright=entry["attribution"],
                                source_path=item["path"], license_evidence=ARTWORK_PATH)
                else:
                    item["source_url"] = entry["source"]
                    item["declared_license"] = ("LGPL-2.1-or-later" if entry.get("license", "").startswith(
                        "LGPL-2.1-or-later ") else "NOASSERTION")
                item["manifest_hash_matches"] = item["sha256"] == entry["sha256"]
                if not item["manifest_hash_matches"]:
                    self.block("bundled-asset-hash-mismatch", relative, "Asset differs from its provenance manifest")
            if item["kind"] in {"preset", "texture"} and item.get("declared_license", "NOASSERTION") == "NOASSERTION":
                self.block("unresolved-asset-license", relative, "Check the visualization source manifest")
            self.assets.append(item)
        self.copy(folder / "NOTICE.md", "notices/visualizations/NOTICE.md")
        # Inventory other configured asset directories without assuming rights
        # for a newly introduced asset solely from its filename.
        configured = re.findall(r"^\s+-\s+(assets/[^\s]+)\s*$", (self.root / "pubspec.yaml").read_text(), re.M)
        seen = {a["path"] for a in self.assets if "platform" not in a}
        for relative in configured:
            source = self.root / relative
            paths = source.rglob("*") if source.is_dir() else [source]
            for file in sorted(paths):
                if not file.is_file() or file.relative_to(self.root).as_posix() in seen:
                    continue
                name = file.relative_to(self.root).as_posix()
                self.assets.append({"path": name, "kind": "configured-source-asset", "sha256": digest(file.read_bytes()),
                    "bytes": file.stat().st_size, "declared_license": "NOASSERTION",
                    "source_path": name,
                    "license_evidence": "Asset declaration/provenance requires maintainer review"})
                if name == "assets/branding/crossamp-mark.png":
                    mark = self.assets[-1]
                    mark["manifest_hash_matches"] = mark["sha256"] == (
                        "6baf6b3a9fa3755693a47a996460b4f1028b5f2344dd717623c0ea07bea84496")
                    if not mark["manifest_hash_matches"]:
                        self.block("bundled-asset-hash-mismatch", name, "Review the replacement brand artwork")
                    else:
                        mark.update(declared_license=ARTWORK_LICENSE, license_evidence=ARTWORK_PATH,
                                    copyright="Copyright (c) 2026 VargaJoe")
                seen.add(name)

    def finish(self):
        components = sorted(self.components.values(), key=lambda c: c["id"])
        def spdx_id(ident):
            return "SPDXRef-" + re.sub(r"[^A-Za-z0-9.-]", "-", ident)
        packages, relationships = [], [{"spdxElementId": "SPDXRef-DOCUMENT", "relationshipType": "DESCRIBES", "relatedSpdxElement": "SPDXRef-crossamp"}]
        for item in components:
            package = {"SPDXID": spdx_id(item["id"]), "name": item["name"], "versionInfo": item["version"],
                "downloadLocation": item.get("source_url", "NOASSERTION"), "filesAnalyzed": False,
                "licenseDeclared": item.get("declared_license", "NOASSERTION"), "licenseConcluded": "NOASSERTION",
                "copyrightText": "NOASSERTION", "comment": "Evidence inventory; no compliance certification. " +
                    "Scopes: " + ",".join(item["scopes"]) + "; platforms: " + ",".join(item["platforms"])}
            if item.get("checksum"):
                package["checksums"] = [{"algorithm": "SHA256", "checksumValue": item["checksum"]}]
            if item.get("first_party"):
                package["sourceInfo"] = item["source_obligation"] + " (path: " + item["source_path"] + ")"
            if item.get("purl"):
                package["externalRefs"] = [{"referenceCategory": "PACKAGE-MANAGER", "referenceType": "purl", "referenceLocator": item["purl"]}]
            packages.append(package)
            for dependency in item["dependencies"]:
                if dependency in self.components:
                    relationships.append({"spdxElementId": spdx_id(item["id"]), "relationshipType": "DEPENDS_ON", "relatedSpdxElement": spdx_id(dependency)})
        files = []
        for number, item in enumerate(self.artifacts + self.assets):
            ident = "SPDXRef-file-" + str(number)
            files.append({"SPDXID": ident, "fileName": "./" + item.get("platform", "source") + "/" + item["path"],
                "checksums": [{"algorithm": "SHA256", "checksumValue": item["sha256"]}],
                "licenseConcluded": "NOASSERTION", "copyrightText": "NOASSERTION"})
            if item.get("manifest_hash_matches") and item.get("declared_license") == ARTWORK_LICENSE:
                files[-1].update(licenseConcluded=ARTWORK_LICENSE, copyrightText=item["copyright"])
            component = item.get("component")
            relationships.append({"spdxElementId": spdx_id(component) if component in self.components else "SPDXRef-DOCUMENT",
                                  "relationshipType": "CONTAINS", "relatedSpdxElement": ident})
        stamp = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        sbom = {"spdxVersion": "SPDX-2.3", "dataLicense": "CC0-1.0", "SPDXID": "SPDXRef-DOCUMENT",
            "name": "CrossAmp release evidence", "documentNamespace": uuid.uuid4().urn,
            "creationInfo": {"creators": ["Tool: CrossAmp-release-inventory"], "created": stamp},
            "packages": packages, "files": files, "relationships": relationships}
        if self.extracted_licenses:
            sbom["hasExtractedLicensingInfos"] = list(self.extracted_licenses.values())
        evidence = {"schema_version": 1, "generated_at": stamp, "release_ready": False,
            "review_status": "engineering evidence; legal and clean-package review required",
            "commit": self.commit, "worktree_dirty": self.dirty, "platforms": self.platforms,
            "components": components, "artifacts": self.artifacts, "assets": self.assets,
            "blockers": self.blockers, "generated_files": sorted(self.files | {"sbom.spdx.json", "source-obligations.json", "THIRD_PARTY_NOTICES.txt"})}
        source = application_source(self.platforms, self.commit)
        lines = ["CrossAmp application and third-party notices", "", "Evidence generated for commit " + self.commit,
            f"CrossAmp application code: {APPLICATION_LICENSE}. " + (
                f"Local Linux build based on {source}" if self.platforms == ["linux"]
                else f"Obtain {APPLICATION_ARCHIVE} alongside this release."),
            "Third-party components and separately licensed assets retain their own terms.",
            "This inventory is not a licence-compliance certification.",
            "Runtime, build and development scopes are reported separately in source-obligations.json.",
            "Full copied licence texts are supplied in the companion notices/ directory.", ""]
        for item in components:
            lines.extend([item["name"] + " " + item["version"],
                "Licence evidence: " + item.get("declared_license", "NOASSERTION"),
                "Scope: " + ", ".join(item["scopes"]), "Source: " + (
                    source + " / " + item["source_path"] if item.get("first_party") else item.get("source_url", "unresolved"))])
            lines.extend("Full notice: " + notice["path"] for notice in item["notices"])
            if item.get("source_material"):
                lines.append("Source material: " + item["source_material"]["path"])
            lines.append("")
        lines.extend(["Release blockers (do not publish until resolved):", *[b["code"] + ": " + b["component"] + ": " + b["detail"] for b in self.blockers]])
        self.write("sbom.spdx.json", (json.dumps(sbom, indent=2, ensure_ascii=False) + "\n").encode())
        self.write("THIRD_PARTY_NOTICES.txt", ("\n".join(lines) + "\n").encode())
        self.write("source-obligations.json", (json.dumps(evidence, indent=2, ensure_ascii=False) + "\n").encode())
        self.write(MARKER, (json.dumps({"schema_version": 1, "generated_files": sorted(self.files)}, indent=2) + "\n").encode())
        print(json.dumps({"components": len(components), "artifacts": len(self.artifacts), "assets": len(self.assets),
                          "blockers": len(self.blockers), "release_ready": False}))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=Path("build/release-readiness/audit"))
    parser.add_argument("--platform", choices=[*BUILD_TARGETS, "all"], default="all",
                        help="all covers Windows and Android. Linux is a separate development inventory.")
    args = parser.parse_args()
    root = Path.cwd().resolve()
    if not (root / "native/Cargo.toml").is_file() or not (root / "pubspec.yaml").is_file():
        raise RuntimeError("Run from the CrossAmp repository root")
    inventory = Inventory(root, args.output.resolve(), list(TARGETS) if args.platform == "all" else [args.platform])
    try:
        inventory.application_component(inventory.component("crossamp", "CrossAmp", inventory.version,
            platforms=inventory.platforms[:], scopes=["runtime"]), root)
        for platform in inventory.platforms:
            inventory.cargo(platform)
        inventory.dart()
        inventory.android_streaming()
        inventory.resolve_shared_license_evidence()
        if args.platform == "linux":
            inventory.block("local-linux-build", "crossamp",
                            "Development notices only. System libraries and Linux package evidence require review.", "linux")
        inventory.native()
        inventory.components["crossamp"]["dependencies"] = sorted(c["id"] for c in inventory.components.values()
            if c["id"] in {"pub-cross_amp", "projectm", "glew", "ffmpeg", "flutter-engine", "android-libcxx", "microsoft-vc143-crt"}
            or c.get("ecosystem") == "cargo" and c["name"] == "rust_lib_cross_amp"
            or c.get("ecosystem") == "maven")
        if args.platform != "linux":
            inventory.packaged_artifacts()
        inventory.bundled_assets()
        inventory.finish()
    except Exception:
        # Preserve ownership of partial output so a corrected run can safely retry.
        inventory.write(MARKER, (json.dumps({"schema_version": 1, "failed": True,
            "generated_files": sorted(inventory.files)}, indent=2) + "\n").encode())
        raise


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, ValueError, KeyError, StopIteration, OSError) as error:
        print("Inventory failed: " + (str(error) if isinstance(error, RuntimeError) else type(error).__name__), file=sys.stderr)
        sys.exit(1)
