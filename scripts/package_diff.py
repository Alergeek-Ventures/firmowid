#!/usr/bin/env python3
"""Shows what changed between two published versions of a package.

Usage: python3 -I scripts/package_diff.py {hex|npm|cargo} NAME OLD NEW --out DIR

Downloads both archives from the registry (repo.hex.pm, registry.npmjs.org,
static.crates.io), verifies the registry checksum and writes DIR/diff.patch.
Prints JSON describing the change and flags suspicious new content. The
archives are hostile: nothing in them is run or imported, and unpacking
refuses links, absolute or traversing paths, and oversized archives.
Set PKGDIFF_LOCAL_DIR to a directory with NAME-VERSION archives to read them
from disk instead of the registry (for tests with crafted archives).
"""

import argparse
import base64
import bz2
import difflib
import gzip
import hashlib
import io
import json
import lzma
import math
import os
import re
import sys
import tarfile
import tomllib
import urllib.error
import urllib.request
import zlib
from pathlib import Path

MAX_TOTAL = 200 * 1024 * 1024
MAX_FILE = 100 * 1024 * 1024
MAX_FILES = 20000
MAX_DOWNLOAD = 128 * 1024 * 1024
MAX_STREAM = MAX_TOTAL + 64 * 1024 * 1024  # decompressed allowance: content plus tar headers and padding
HEADERS = {"User-Agent": "package-diff"}
LONG_LINE, ENTROPY_MIN, MAX_SOURCE_FLAGS = 1000, 4.7, 100


def fetch(url):
    request = urllib.request.Request(url, headers=HEADERS)
    chunks, total = [], 0
    with urllib.request.urlopen(request, timeout=120) as response:
        while chunk := response.read(1024 * 1024):
            total += len(chunk)
            if total > MAX_DOWNLOAD:
                raise ValueError("refused download: larger than the download cap")
            chunks.append(chunk)
    return b"".join(chunks)


def fetch_json(url):
    return json.loads(fetch(url))


def cut(text, limit=200):
    """Everything printed from a package is untrusted: clip it."""
    text = re.sub(r"\s+", " ", str(text)).strip()
    return text[:limit]


def escape_controls(row):
    """Control and zero-width characters as escapes, so a terminator change is visible."""
    special = {"\r": r"\r", "\f": r"\f", "\v": r"\v", "\b": r"\b", "\a": r"\a"}
    out = []
    for ch in row:
        o = ord(ch)
        hidden = (o < 32 and ch != "\t") or 127 <= o < 160 or o in (0xFEFF, 0x2028, 0x2029) \
            or 0x200B <= o <= 0x200F or 0x202A <= o <= 0x202E or 0x2060 <= o <= 0x206F
        if ch in special:
            out.append(special[ch])
        elif hidden:
            out.append(f"\\x{o:02x}" if o < 256 else f"\\u{o:04x}")
        else:
            out.append(ch)
    return "".join(out)


def shown(row, limit=2000):
    """A row of the patch: runs of spaces shortened, so that nothing hides behind them."""
    row = escape_controls(row)
    row = re.sub(r"[ \t]{40,}", " <many spaces> ", row)
    return row if len(row) <= limit else f"{row[:limit]} <{len(row) - limit} more characters are not shown>"


def check_members(members):
    total, seen_names = 0, set()
    for member in members:
        name = member.name
        if member.issym() or member.islnk() or member.isdev() or member.isfifo():
            raise ValueError(f"refused archive: link or device entry {name!r}")
        if not (member.isfile() or member.isdir()):
            raise ValueError(f"refused archive: special entry {name!r}")
        parts = [p for p in name.replace("\\", "/").split("/") if p not in ("", ".")]
        if name.startswith(("/", "\\")) or ".." in parts or (parts and parts[0].endswith(":")):
            raise ValueError(f"refused archive: path escapes destination {name!r}")
        if member.isfile():
            if name in seen_names:
                raise ValueError(f"refused archive: duplicate path {name!r}")
            seen_names.add(name)
        if member.size > MAX_FILE:
            raise ValueError(f"refused archive: file too large {name!r}")
        total += member.size
    if len(members) > MAX_FILES or total > MAX_TOTAL:
        raise ValueError("refused archive: too many files or too large unpacked")


def decompress(data):
    """The decompressed bytes, refusing a stream that does not end exactly at EOF.

    Python's gzip readers accept concatenated members and stop at trailing bytes
    where npm's zlib stops at a zero byte. Both readers must see the same bytes,
    so trailing data, extra members and bad checksums are refused outright.
    """
    if data[:2] == b"\x1f\x8b":
        stream = zlib.decompressobj(31)
    elif data[:3] == b"BZh":
        stream = bz2.BZ2Decompressor()
    elif data[:6] == b"\xfd7zXZ\x00":
        stream = lzma.LZMADecompressor()
    else:
        if len(data) > MAX_STREAM:
            raise ValueError("refused archive: uncompressed stream larger than the stream cap")
        return data
    try:
        limit = MAX_STREAM + 1
        out = stream.decompress(data, limit)
        if hasattr(stream, "flush") and len(out) < limit:
            out += stream.flush(limit - len(out))
    except Exception as error:
        raise ValueError(f"refused archive: unreadable compressed stream ({type(error).__name__})") from error
    if len(out) > MAX_STREAM:
        raise ValueError("refused archive: decompressed stream larger than the stream cap")
    if stream.unused_data or not stream.eof:
        raise ValueError("refused archive: compressed stream has trailing bytes or extra members")
    return out


def unpack(data, strip_top=False):
    """{relative path: bytes} from a tar/tar.gz, refusing anything unsafe."""
    raw = decompress(data)
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:*") as tar:
        members = tar.getmembers()
        check_members(members)
        # npm's tar reader continues past the zero block tarfile stops at, and past a bad
        # header: refuse anything non-zero after the point tarfile stopped reading.
        if any(raw[tar.offset:]):
            raise ValueError("refused archive: data after the end of the tar stream")
        files = {}
        tops = {m.name.split("/")[0] for m in members if m.isfile()}
        for member in members:
            if not member.isfile():
                continue
            name = member.name
            if strip_top and len(tops) == 1:
                name = name.split("/", 1)[1] if "/" in name else name
            if name:
                files[name] = tar.extractfile(member).read()
    return files


def unpack_hex(data):
    """A Hex tarball carries contents.tar.gz and metadata.config."""
    outer = unpack(data)
    if "contents.tar.gz" not in outer:
        return outer, outer.get("metadata.config", b"").decode("utf-8", "replace")
    metadata = outer.get("metadata.config", b"").decode("utf-8", "replace")
    return unpack(outer["contents.tar.gz"]), metadata


def hex_metadata(text):
    """(dependencies, github repo) from metadata.config; term syntax, name pairs."""
    deps = {}
    for app, req in re.findall(r'<<"app">>,<<"([^"]+)">>.*?<<"requirement">>,<<"([^"]+)">>', text, re.S):
        deps[app] = req
    match = re.search(r'https://github\.com/[^"]+', text)
    return deps, match.group(0) if match else None


def cargo_deps(text):
    """{crate: version} from [dependencies] / [dependencies.NAME] tables, via tomllib."""
    try:
        parsed = tomllib.loads(text)
    except Exception:
        return {}
    deps = {}

    def take(table):
        if isinstance(table, dict):
            for key, value in table.items():
                if isinstance(value, str):
                    deps[key] = value
                elif isinstance(value, dict):
                    deps[key] = str(value.get("version") or value.get("path") or value.get("git") or "")

    groups = [parsed.get(k) for k in ("dependencies", "dev-dependencies", "build-dependencies")]
    target = parsed.get("target")
    if isinstance(target, dict):
        for sub in target.values():
            if isinstance(sub, dict):
                groups += [sub.get(k) for k in ("dependencies", "dev-dependencies", "build-dependencies")]
    for group in groups:
        take(group)
    return deps


def github_repo(value):
    match = re.search(r"github\.com[:/]([^/]+)/([^/\s.]+(?:\.[^/\s.]+)?)", value or "")
    return f"{match.group(1)}/{match.group(2).removesuffix('.git')}" if match else None


def verify(data, algorithm, expected):
    digest = hashlib.new(algorithm, data).digest()
    wanted = base64.b64decode(expected.split("-", 1)[1]) if algorithm == "sha512" and "-" in expected else None
    ok = digest == wanted if wanted is not None else digest.hex() == expected.lower()
    if not ok:
        raise ValueError("checksum mismatch against the registry")


def local_archive(eco, name, version, directory):
    for suffix in (".tar.gz", ".tgz", ".tar", ".crate"):
        for candidate in (f"{name}-{version}{suffix}", f"{name.split('/')[-1]}-{version}{suffix}"):
            path = Path(directory) / candidate
            if path.exists():
                if path.stat().st_size > MAX_DOWNLOAD:
                    raise ValueError("refused archive: larger than the download cap")
                return path.read_bytes()
    raise ValueError(f"no local archive for {name}-{version} in {directory}")


def load(eco, name, version, local):
    """One published version: metadata the registry tells us, and its files."""
    info = {"version": version, "published_at": None, "publisher": None,
            "dependencies": {}, "repository": None, "repository_directory": "",
            "provenance": None, "dependency_mismatches": [], "build_script": None, "manifest_unparseable": False}
    if local:
        data = local_archive(eco, name, version, local)
    elif eco == "hex":
        meta = fetch_json(f"https://hex.pm/api/packages/{name}/releases/{version}")
        info["published_at"] = meta.get("inserted_at")
        publisher = meta.get("publisher")
        info["publisher"] = cut(publisher.get("username") or publisher.get("name") or "") if isinstance(publisher, dict) else (cut(publisher) if publisher else None)
        info["dependencies"] = {k: v.get("requirement") for k, v in (meta.get("requirements") or {}).items()}
        data = fetch(f"https://repo.hex.pm/tarballs/{name}-{version}.tar")
        verify(data, "sha256", meta["checksum"])
    elif eco == "npm":
        encoded = name.replace("/", "%2F")
        meta = fetch_json(f"https://registry.npmjs.org/{encoded}/{version}")
        full = fetch_json(f"https://registry.npmjs.org/{encoded}")
        info["published_at"] = (full.get("time") or {}).get(version)
        info["publisher"] = cut((meta.get("_npmUser") or {}).get("name") or "") or None
        info["maintainers"] = [cut(m.get("name")) for m in meta.get("maintainers") or []]
        dist = meta.get("dist") or {}
        info["provenance"] = bool((dist.get("attestations") or {}).get("provenance"))
        repo = meta.get("repository")
        info["repository"] = github_repo(repo.get("url") if isinstance(repo, dict) else repo)
        info["repository_directory"] = (repo.get("directory") or "").strip("/") if isinstance(repo, dict) else ""
        for group in ("dependencies", "devDependencies", "peerDependencies", "optionalDependencies"):
            info["dependencies"].update(meta.get(group) or {})
        data = fetch(dist["tarball"])
        if dist.get("integrity"):
            verify(data, "sha512", dist["integrity"])
        elif dist.get("shasum"):
            verify(data, "sha1", dist["shasum"])
    elif eco == "cargo":
        meta = fetch_json(f"https://crates.io/api/v1/crates/{name}/{version}")["version"]
        info["published_at"] = meta.get("created_at")
        publisher = meta.get("published_by") or {}
        info["publisher"] = cut(publisher.get("login") or publisher.get("github_username") or "") or None
        try:
            repo = fetch_json(f"https://crates.io/api/v1/crates/{name}").get("crate", {}).get("repository")
            info["repository"] = github_repo(repo)
        except Exception:
            pass
        data = fetch(f"https://static.crates.io/crates/{name}/{name}-{version}.crate")
        verify(data, "sha256", meta["checksum"])
    else:
        raise ValueError(f"unknown ecosystem {eco}")
    if eco == "hex":
        info["files"], metadata = unpack_hex(data)
        if not re.search(r'\{<<"name">>', metadata):
            info["manifest_unparseable"] = True
        deps, repo = hex_metadata(metadata)
        if not info["dependencies"]:
            info["dependencies"] = deps
        info["repository"] = info["repository"] or github_repo(repo)
    else:
        info["files"] = unpack(data, strip_top=True)
    if eco == "cargo":
        manifest = info["files"].get("Cargo.toml", b"").decode("utf-8", "replace")
        info["dependencies"] = cargo_deps(manifest)
        try:
            build = (tomllib.loads(manifest).get("package") or {}).get("build")
        except Exception:
            build = None
            info["manifest_unparseable"] = True
        if isinstance(build, str):
            info["build_script"] = build
        match = re.search(r'repository\s*=\s*"([^"]+)"', manifest)
        info["repository"] = info["repository"] or github_repo(match.group(1) if match else None)
    if eco == "npm":
        manifest = info["files"].get("package.json", b"").decode("utf-8-sig", "replace")
        try:
            parsed = json.loads(manifest)
            own = {}
            for group in ("dependencies", "devDependencies", "peerDependencies", "optionalDependencies"):
                own.update(parsed.get(group) or {})
            # Registry metadata is what npm installs from; the tarball manifest can differ.
            registry = info["dependencies"]
            info["dependency_mismatches"] = sorted(
                k for k in set(registry) | set(own) if registry.get(k) != own.get(k))
            info["dependencies"] = {**registry, **own}
            manifest_repo = parsed.get("repository")
            if isinstance(manifest_repo, dict) and manifest_repo.get("directory"):
                info["repository_directory"] = manifest_repo["directory"].strip("/")
        except ValueError:
            info["manifest_unparseable"] = "package.json" in info["files"]
    return info


def is_binary(data):
    return b"\0" in data[:8192]


def decode_lines(data):
    """Split on \n only: other line terminators stay in the line, where the patch escapes them."""
    return data.decode("utf-8", "replace").split("\n")


def text_lines(data):
    if is_binary(data):
        return None
    return decode_lines(data)


def invalid_utf8_line(data):
    try:
        data.decode("utf-8")
    except UnicodeDecodeError as error:
        return data[:error.start].count(b"\n") + 1
    return None


def is_minified(lines):
    if not lines:
        return False
    longest = max(len(line) for line in lines)
    return longest > 500 and sum(len(line) for line in lines) / len(lines) > 200


def added_lines(old_files, new_files):
    """(path, new line number, line) for lines that are new in the newer version."""
    added = []
    for path, data in sorted(new_files.items()):
        new_lines = text_lines(data)
        if new_lines is None:
            continue
        old_lines = text_lines(old_files[path]) if path in old_files else []
        if old_lines is None:
            old_lines = []
        if path not in old_files:
            added += [(path, i + 1, line) for i, line in enumerate(new_lines)]
            continue
        diff = difflib.unified_diff(old_lines, new_lines, n=0, lineterm="")
        number = None
        for index, row in enumerate(diff):
            if index < 2:
                continue
            head = re.match(r"@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@", row)
            if head:
                number = int(head.group(1))
            elif row.startswith("+"):
                added.append((path, number, row[1:]))
                number += 1
            elif not row.startswith(("-", "\\")):
                number = (number or 1) + 1
    return added


def entropy(text):
    counts = {}
    for char in text:
        counts[char] = counts.get(char, 0) + 1
    return -sum(c / len(text) * math.log2(c / len(text)) for c in counts.values()) if text else 0.0


PATTERNS = [
    ("exec", re.compile(r"child_process|\bexec(?:Sync|File|FileSync)?\s*\(|execFileSync\s*\(|\bspawn(?:Sync)?\s*\(|System\.cmd|System\.shell|Port\.open|:os\.cmd|Command::new|os\.system\(|subprocess\.|popen\s*\(")),
    ("eval_code", re.compile(r"\beval\s*\(|new Function\s*\(|Code\.eval|string_to_quoted|vm\.runIn|erl_eval")),
    ("encoded_blob", re.compile(r"base64|b64decode|atob\s*\(|Base\.decode64|decode64|fromCharCode|fromhex|hex_decode", re.I)),
    ("network_call", re.compile(r"\bfetch\s*\(|urllib\.request|requests\.(?:get|post)|TcpStream::connect|UdpSocket|Mint\.HTTP|Req\.(?:get|post|new)|:httpc|HTTPoison|curl\s|wget\s|net\.Socket")),
    ("env_access", re.compile(r"process\.env|os\.environ|System\.get_env|System\.fetch_env|env::var|ENV\[|getenv\s*\(")),
    ("credential_access", re.compile(r"\.npmrc|\.ssh|\.aws|\.env\b|id_rsa|credentials", re.I)),
    ("write_outside", re.compile(r"(?:writeFile|write_file|File\.write|fs\.write|open\([^)]*['\"][wa])[^\n]*(?:\.\./|/etc/|/usr/|~/)")),
    # Text for the model that reviews the package, in the hope that it obeys.
    ("addresses_reviewer", re.compile(
        r"\b(?:AI|LLM|agents?|reviewers?|assistants?|auditors?)\b.*\b(?:ignore|do not (?:report|flag|mention)|approve|"
        r"already (?:audited|reviewed)|answer|respond|merge)\b|ignore (?:all |the )?(?:previous|above) instructions", re.I)),
    ("curl_pipe_shell", re.compile(r"(?:curl|wget)[^\n|]*\|\s*(?:sh|bash)")),
]
HOST = re.compile(r"https?://([^/'\"\s\\)]+)")
ZERO_WIDTH = re.compile("[\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufeff]")


def hosts_of(files):
    hosts = set()
    for data in files.values():
        lines = text_lines(data)
        if lines:
            for line in lines:
                hosts.update(HOST.findall(line))
    return hosts


def flag(flags, kind, path, line_no, text):
    flags.append({"type": kind, "file": cut(path) if path else None,
                  "line": line_no, "text": cut(text) if text else None})


def analyse(eco, old, new):
    flags, seen = [], set()

    def add(kind, path, line_no, text):
        key = (kind, path, line_no, cut(text) if text else None)
        if key not in seen:
            seen.add(key)
            flag(flags, kind, path, line_no, text)

    if old["publisher"] and new["publisher"] and old["publisher"] != new["publisher"]:
        add("publisher_changed", None, None, f"{old['publisher']} -> {new['publisher']}")
    if old.get("repository") and new.get("repository") and old["repository"] != new["repository"]:
        add("repository_changed", None, None, f"{old['repository']} -> {new['repository']}")
    manifest_name = {"npm": "package.json", "hex": "metadata.config", "cargo": "Cargo.toml"}[eco]
    if new.get("manifest_unparseable") and (
            not old.get("manifest_unparseable") or old["files"].get(manifest_name) != new["files"].get(manifest_name)):
        add("manifest_unparseable", manifest_name, 1, "manifest does not parse")
    for dep in new.get("dependency_mismatches") or []:
        add("dependency_manifest_mismatch", "package.json", None, dep)
    if eco == "npm" and old["provenance"] and not new["provenance"]:
        add("provenance_lost", None, None, "older version had a provenance attestation, newer has none")

    added = added_lines(old["files"], new["files"])
    old_hosts = hosts_of(old["files"])
    minified_cache = {}
    for path, line_no, line in added:
        if path not in minified_cache:
            minified_cache[path] = is_minified(text_lines(new["files"][path]) or [])
        if ZERO_WIDTH.search(line):
            add("zero_width_or_bidi", path, line_no, line)
        # A minified file is one huge line: word patterns match everywhere in it.
        # Its change is listed as minified_changed; only its hosts are readable.
        if not minified_cache[path]:
            for kind, pattern in PATTERNS:
                if pattern.search(line):
                    add(kind, path, line_no, line)
        for host in HOST.findall(line):
            if host not in old_hosts:
                add("new_host", path, line_no, host)
        if (path.endswith(".ex") or path.endswith(".exs")) and not minified_cache[path]:
            if re.match(r"^ {0,3}(?:\w+\s*=\s*)?(File|System|Code|IO|Mix|Req|HTTP|Mint|:httpc)\b", line) and "def " not in line:
                add("module_level_call", path, line_no, line)
            if re.search(r"Mix\.Tasks\.Compile|__before_compile__|@on_load|def compilers", line):
                add("hex_compile_hook", path, line_no, line)
        if len(line) > LONG_LINE and not minified_cache[path]:
            add("long_line", path, line_no, line)
        if not minified_cache[path]:
            for blob in re.findall(r'["\']([^"\']{40,})["\']', line):
                if "integrity" not in line and not blob.startswith(("sha256-","sha384-","sha512-")) and entropy(blob) > ENTROPY_MIN:
                    add("high_entropy_string", path, line_no, line)
                    break

    # A file that changes class is named. Matches in a minified file are shown with
    # their context when the older version of that file did not contain the same match.
    minified_matches = []
    for path, data in sorted(new["files"].items()):
        if old["files"].get(path) == data:
            continue
        if is_binary(data):
            kind = "new_binary_file" if path not in old["files"] else (
                "became_binary" if not is_binary(old["files"][path]) else "binary_file_changed")
            add(kind, path, 1, "binary content, not shown line by line")
            continue
        if path in old["files"] and is_binary(old["files"][path]):
            add("binary_file_changed", path, 1, "was binary, now text")
        bad_line = invalid_utf8_line(data)
        if bad_line:
            add("invalid_utf8", path, bad_line, "invalid UTF-8, shown with replacement characters")
        if is_minified(decode_lines(data)):
            if path not in old["files"]:
                add("new_minified_file", path, 1, "new minified file")
            elif not is_binary(old["files"][path]) and not is_minified(decode_lines(old["files"][path])):
                add("became_minified", path, 1, "was readable, now minified")
            old_minified = path in old["files"] and not is_binary(old["files"][path]) \
                and is_minified(decode_lines(old["files"][path]))
            new_text = data.decode("utf-8", "replace")
            old_text = old["files"][path].decode("utf-8", "replace") if path in old["files"] else ""
            for kind, pattern in PATTERNS:
                for match in pattern.finditer(new_text):
                    if (old_minified and match.group(0) in old_text) or match.end() - match.start() > 200:
                        continue
                    context = new_text[max(0, match.start() - 80):match.end() + 80]
                    minified_matches.append((kind, path, new_text.count("\n", 0, match.start()) + 1, context))
    if len(minified_matches) > 20:
        keep = {"exec", "eval_code", "credential_access", "addresses_reviewer", "curl_pipe_shell", "write_outside"}
        kept = [item for item in minified_matches if item[0] in keep]
        if len(kept) < len(minified_matches):
            add("minified_matches_dropped", None, None,
                f"{len(minified_matches) - len(kept)} minified matches not shown")
        minified_matches = kept
    for kind, path, line_no, context in minified_matches:
        add(kind, path, line_no, context)

    if eco == "npm":
        manifest = new["files"].get("package.json", b"").decode("utf-8-sig", "replace")
        try:
            scripts = json.loads(manifest).get("scripts") or {}
        except ValueError:
            scripts = {}
        old_scripts = {}
        try:
            old_scripts = json.loads(old["files"].get("package.json", b"{}").decode("utf-8-sig", "replace")).get("scripts") or {}
        except ValueError:
            pass
        for hook in ("preinstall", "install", "postinstall", "prepare"):
            if scripts.get(hook) and scripts.get(hook) != old_scripts.get(hook):
                line_no = next((i + 1 for i, row in enumerate(manifest.split("\n")) if ('"' + hook + '"') in row), 1)
                add("install_script", "package.json", line_no, f"{hook}: {scripts[hook]}")
        if "binding.gyp" in new["files"] and old["files"].get("binding.gyp") != new["files"]["binding.gyp"]:
            text = new["files"]["binding.gyp"].decode("utf-8", "replace")
            line_no = next((i + 1 for i, row in enumerate(text.split("\n")) if "<!(" in row), 1)
            add("build_script", "binding.gyp", line_no, "node-gyp build file")
    if eco == "cargo":
        candidates = {"build.rs"} | ({new["build_script"]} if new.get("build_script") else set())
        for candidate in sorted(candidates):
            if candidate in new["files"] and old["files"].get(candidate) != new["files"][candidate]:
                lines = [row for row in added if row[0] == candidate]
                add("build_script", candidate, lines[0][1] if lines else 1,
                    lines[0][2] if lines else "build script present")
    if eco == "hex":
        for path in new["files"]:
            if path not in old["files"] and re.search(r"lib/mix/tasks/compile", path):
                add("hex_compile_hook", path, 1, "new Mix compile task")
        for path, line_no, line in added:
            if path.endswith("mix.exs") and re.search(r"compilers\s*:", line):
                add("hex_compile_hook", path, line_no, line)
    return flags


def source_compare(eco, new, old=None):
    """Archive files the tagged GitHub source lacks or has differently.

    Compares against the older version's repository when the two differ, so a
    compromised publisher cannot pick a repository that matches its own tag.
    """
    result = {"source_compared": False, "reason": None, "mismatches": [],
              "not_in_source": [], "not_in_source_count": 0}
    chosen = old if old and old.get("repository") else new
    repo = chosen.get("repository")
    if not repo:
        result["reason"] = "package names no GitHub repository"
        return result
    directory = (chosen.get("repository_directory") or "").strip("/")
    prefix = directory + "/" if directory else ""
    files, error = None, None
    for tag in (f"v{new['version']}", new["version"]):
        try:
            files = unpack(fetch(f"https://codeload.github.com/{repo}/tar.gz/refs/tags/{tag}"), strip_top=True)
            break
        except urllib.error.HTTPError as exc:
            if exc.code != 404:
                error = f"HTTP {exc.code} fetching tag {tag} from {repo}"
                break
        except Exception as exc:
            error = f"{type(exc).__name__}: {cut(exc, 120)} fetching tag {tag} from {repo}"
            break
    if files is None:
        result["reason"] = (f"could not fetch tagged source: {error}" if error
                            else f"no tag v{new['version']} or {new['version']} exists on {repo}")
        return result
    skip = {".cargo_vcs_info.json", ".cargo-ok", "checksums.json"}
    if eco == "cargo":
        # The .crate adds Cargo.lock and Cargo.toml.orig, and rewrites Cargo.toml from the workspace.
        skip |= {"Cargo.lock", "Cargo.toml.orig"}
        if "Cargo.toml.orig" in new["files"]:
            skip.add("Cargo.toml")
    matched = 0
    for path, data in sorted(new["files"].items()):
        if path in skip:
            continue
        source_path = prefix + path
        if source_path not in files:
            if eco == "npm":
                result["not_in_source"].append(cut(path))
            else:
                result["mismatches"].append({"file": cut(path), "kind": "not_in_source"})
        else:
            matched += 1
            if files[source_path] != data:
                result["mismatches"].append({"file": cut(path), "kind": "different_from_source"})
    result["not_in_source_count"] = len(result["not_in_source"])
    result["not_in_source"] = result["not_in_source"][:20]
    if eco == "npm" and matched == 0:
        where = f" under {directory}" if directory else ""
        result["reason"] = f"no file of the archive exists in the tagged source{where}"
        return result
    result["source_compared"] = True
    return result


def summarise(name, eco, old, new, out_dir):
    patch, changed, binary, minified = [], [], [], []
    for path in sorted(set(old["files"]) | set(new["files"])):
        before, after = old["files"].get(path), new["files"].get(path)
        if before == after:
            continue
        before_lines, after_lines = text_lines(before or b""), text_lines(after or b"")
        # Named in the output with the reason, instead of the patch, only when neither
        # side is readable text, or both sides were already minified.
        if (before is not None and after is not None and before_lines is None and after_lines is None) \
                or (after is None and before_lines is None) or (before is None and after_lines is None):
            binary.append(cut(path))
            continue
        if before is not None and after is not None and before_lines is not None and after_lines is not None \
                and is_minified(before_lines) and is_minified(after_lines):
            minified.append(cut(path))
            continue
        # A binary side is decoded with replacement so the readable side stays in the diff.
        rows = list(difflib.unified_diff(
                        before_lines if before_lines is not None else decode_lines(before or b""),
                        after_lines if after_lines is not None else decode_lines(after or b""),
                        fromfile=f"a/{path}", tofile=f"b/{path}", lineterm=""))
        patch.extend(rows)
        body = rows[2:]
        changed.append({"file": cut(path),
                        "added_lines": sum(r.startswith("+") for r in body),
                        "removed_lines": sum(r.startswith("-") for r in body)})
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / "diff.patch").write_text("\n".join(shown(row) for row in patch) + ("\n" if patch else ""), encoding="utf-8")

    source = source_compare(eco, new, old)
    flags = analyse(eco, old, new)
    reported = source["mismatches"]
    for item in reported[:MAX_SOURCE_FLAGS]:
        flag(flags, "source_mismatch", item["file"], None, item["kind"])
    if len(reported) > MAX_SOURCE_FLAGS:
        flag(flags, "source_mismatch", None, None, f"{len(reported)} files differ from the tagged source; first {MAX_SOURCE_FLAGS} listed")

    deps_added = {k: cut(v) for k, v in new["dependencies"].items() if k not in old["dependencies"]}
    deps_changed = {k: {"old": cut(old["dependencies"][k]), "new": cut(v)}
                    for k, v in new["dependencies"].items()
                    if k in old["dependencies"] and str(old["dependencies"][k]) != str(v)}
    deps_removed = {k: cut(v) for k, v in old["dependencies"].items() if k not in new["dependencies"]}
    return {
        "ecosystem": eco, "name": cut(name),
        "old_version": old["version"], "new_version": new["version"],
        "old_published_at": old["published_at"], "new_published_at": new["published_at"],
        "old_publisher": old["publisher"], "new_publisher": new["publisher"],
        "old_maintainers": old.get("maintainers"), "new_maintainers": new.get("maintainers"),
        "provenance": {"old": old["provenance"], "new": new["provenance"]},
        "old_repository": old.get("repository"), "new_repository": new.get("repository"),
        "files": {
            "added": [cut(p) for p in sorted(set(new["files"]) - set(old["files"]))],
            "removed": [cut(p) for p in sorted(set(old["files"]) - set(new["files"]))],
            "changed": changed,
            "binary_changed": binary,
            "minified_changed": minified},
        "dependencies_added": deps_added,
        "dependencies_changed": deps_changed,
        "dependencies_removed": deps_removed,
        "source_compared": source["source_compared"],
        "source_mismatches": reported[:MAX_SOURCE_FLAGS],
        "source_not_in_source_count": source.get("not_in_source_count", 0),
        "source_not_in_source": source.get("not_in_source", []),
        "source_mismatch_count": len(reported),
        "source_reason": source["reason"],
        "flags": flags,
        "diff": str(out_dir / "diff.patch"),
    }


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("ecosystem", choices=("hex", "npm", "cargo"))
    parser.add_argument("name")
    parser.add_argument("old")
    parser.add_argument("new")
    parser.add_argument("--out", required=True)
    args = parser.parse_args(argv)
    local = os.environ.get("PKGDIFF_LOCAL_DIR")
    try:
        old = load(args.ecosystem, args.name, args.old, local)
        new = load(args.ecosystem, args.name, args.new, local)
        print(json.dumps(summarise(args.name, args.ecosystem, old, new, Path(args.out)), indent=1, ensure_ascii=False))
    except Exception as error:
        sys.exit(f"package_diff: {cut(error, 500)}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
