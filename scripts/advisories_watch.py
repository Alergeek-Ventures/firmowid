#!/usr/bin/env python3
"""Lists known vulnerabilities in everything Firmowid runs or is built with.

Usage, inside devenv: python3 scripts/advisories_watch.py ROOT > report.json

ROOT is a plain export of main, not a git checkout. It prints {"entries": [...], "failed": [...]}
and exits 0 even when a source fails; the failure lands in "failed" and the other sources are
still reported. Only public names, versions, digests and commits leave the machine. An entry's key changes when
a CVE or a fixed version appears under it. .agents/skills/vulnerability-response/SKILL.md says what
to do with an entry.

Sources: the lockfiles through osv-scanner with ROOT's osv-scanner.toml; the container images
Gotenberg, SeaweedFS and ParadeDB pinned by digest (their CycloneDX SBOM is cached by digest
under the cache directory and matched with a fresh Trivy database on each run) and the
application image (the apk commands of its final stage run in a container of RUNNER_IMAGE and
that SBOM is cached per UTC day, because production's apk layer is built with the first deploy
after 00:00 UTC, when the build cache is cleared, so a day's packages are that first build's);
the GitHub security
advisories of erlang/otp and elixir-lang/elixir at the .tool-versions versions, compared only
within our own OTP major (the patched versions of an OTP application such as ssl are separate);
Node.js at its .tool-versions version through the CVEs that its CNA, the OpenJS Foundation, has in
NVD: OSV has no version ranges for Node.js, and CVE-2026-143945 was missing from the list of
vulnerabilities that the Node.js project keeps, its fix not marked there as a security release;
the GitHub Actions pinned in .github at the version in their trailing comment, through OSV's
"GitHub Actions" ecosystem; the GitHub security advisories of gotenberg/gotenberg and
seaweedfs/seaweedfs, checked against their pinned image tags with the same comparison; the npm
tools that scripts/deps_update.py lists in NPM_TOOLS through OSV, without their own dependencies,
and Hex and tunnel-client at their versions in devenv.nix through their GitHub security advisories.
Every CVE is marked exploited when it is in CISA's Known Exploited Vulnerabilities catalogue,
cached for 6 hours and loaded first so image findings can be kept by it;
FIRMOWID_WATCH_KEV_URL overrides its address.

Two Hex packages come as precompiled files with libraries inside, which mix.lock does not name. Both
are read from the Hex archive that mix.lock pins: the Rust crates of mdex_native through osv-scanner,
only those that Cargo compiles into the variant Containerfile.app downloads (its Cargo.lock also lists
the crates of other variants and build tools), and lexbor in lazy_html at its pinned commit through
the GitHub security advisories of lexbor/lexbor. vix's own libvips is not read: production uses
Alpine's, which is in the application image. C code that other Hex packages carry and compile, such as
argon2_elixir, is not seen. An OS release unknown to the locked Trivy looks clean.
The application's SBOM assumes a deploy on the day it is built; on days without one, production still
runs the previous day's packages.
"""

import ast
import base64
import datetime
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.request
from pathlib import Path

LOCKFILES = ("mix.lock", "native/script/Cargo.lock", "assets/package-lock.json", "e2e/package-lock.json", "raycast/package-lock.json")
KEV_URL = os.environ.get("FIRMOWID_WATCH_KEV_URL", "https://www.cisa.gov/sites/default/files/feeds/known_exploited_vulnerabilities.json")
KEV_MIRROR = "https://raw.githubusercontent.com/cisagov/kev-data/develop/known_exploited_vulnerabilities.json"
NODE_CVES_URL = "https://services.nvd.nist.gov/rest/json/cves/2.0?resultsPerPage=2000&sourceIdentifier=ce714d77-add3-4f53-aff5-83d477b104bb"
CACHE = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "firmowid-watch"
SEVERITY_RANK = {"UNKNOWN": 0, "LOW": 1, "MEDIUM": 2, "MODERATE": 2, "HIGH": 3, "CRITICAL": 4}
local_bin = Path.home() / ".local/bin"
if local_bin.is_dir():
    os.environ["PATH"] = f"{local_bin}:{os.environ.get('PATH', '')}"


def run(*command, cwd=None, check=True, timeout=None):
    result = subprocess.run(command, cwd=cwd, capture_output=True, text=True, timeout=timeout)
    if check and result.returncode != 0:
        raise RuntimeError(f"{' '.join(command[:4])} failed: {(result.stderr or result.stdout)[-2000:]}")
    return result


def devenv_run(root, *command, **options):
    """Runs a tool of devenv.nix, also when the script was started outside devenv."""
    if not shutil.which(command[0]):
        command = ("devenv", "shell", "--", *command)
    return run(*command, cwd=root, timeout=600, **options)


def download(url, body=None):
    request = urllib.request.Request(url, data=body and body.encode(), headers={"User-Agent": "firmowid-watch"})
    with urllib.request.urlopen(request, timeout=60) as response:
        return response.read()


def fetch(url, body=None):
    return json.loads(download(url, body))


def github(path):
    data = json.loads(run("gh", "api", "--paginate", "--slurp", path, cwd=".").stdout)
    if data and isinstance(data[0], list):
        return [item for page in data for item in page]
    return data


def vt(version):
    """A version as a tuple of its numbers, without a leading v."""
    return tuple(int(part) for part in re.findall(r"\d+", str(version).removeprefix("v")))


def padded(version):
    return vt(version) + (0,) * (4 - len(vt(version)))


def compare(a, b):
    left, right = padded(a), padded(b)
    return (left > right) - (left < right)


def oneline(text):
    return re.sub(r"\s+", " ", str(text or "")).strip()


def entry(source, package, version, ids, severity, fixed, published, summary, malicious=False, unclear=False, key_extra=None):
    ids = list(dict.fromkeys(i for i in ids if i))
    # An update that leaves an assessed flaw as it was is no news; a compromised release is.
    seed = json.dumps([source, package, version if malicious or not ids else None, ids, severity, fixed, key_extra], sort_keys=True)
    return {
        "key": hashlib.sha256(seed.encode()).hexdigest()[:16],
        "source": source,
        "package": package,
        "version": version,
        "ids": ids,
        "severity": severity,
        "fixed": fixed,
        "published": published,
        "summary": oneline(summary)[:200],
        "exploited": False,
        "malicious": malicious,
        "unclear": unclear,
    }


def osv_severity(vulnerability):
    severity = (vulnerability.get("database_specific") or {}).get("severity")
    if severity:
        return str(severity).upper()
    for item in vulnerability.get("severity") or []:
        try:
            score = float(item.get("score"))
        except (TypeError, ValueError):
            continue
        return "CRITICAL" if score >= 9 else "HIGH" if score >= 7 else "MEDIUM" if score >= 4 else "LOW"
    return "UNKNOWN"


def osv_fixed(vulnerability, package, version=None):
    """The fix of the range containing version; the lowest fix when no version is given."""
    candidates, fallback = [], []
    for affected in vulnerability.get("affected") or []:
        name = (affected.get("package") or {}).get("name")
        if name and name != package:
            continue
        for range_ in affected.get("ranges") or []:
            if range_.get("type") == "GIT":
                continue
            start = None
            for event in range_.get("events") or []:
                kind, value = next(iter(event.items()))
                if kind == "introduced":
                    start = value
                elif kind == "fixed":
                    fallback.append(value)
                    if start is not None and version is not None and compare(version, start) >= 0 and compare(version, value) < 0:
                        candidates.append(value)
                    start = None
                elif kind == "last_affected" and start is not None:
                    if version is not None and compare(version, start) >= 0 and compare(version, value) <= 0:
                        candidates.append(None)
                    start = None
            if version is not None and start is not None and compare(version, start) >= 0:
                candidates.append(None)
    if version is not None:
        return next((c for c in candidates if c is not None), None)
    return min(fallback, key=padded) if fallback else None


# ── Lockfiles ────────────────────────────────────────────────────────────────


def lockfile_entries(root):
    missing = [file for file in LOCKFILES if not (root / file).exists()]
    if missing:
        raise RuntimeError(f"missing lockfiles: {', '.join(missing)}")
    return osv_scanner_entries(root, LOCKFILES, lambda path: str(Path(path).relative_to(root)))


def osv_scanner_entries(root, lockfiles, label):
    """label turns the path of a scanned lockfile into the source of its entries."""
    result = devenv_run(root, "osv-scanner", "scan", "source", "--config=osv-scanner.toml", "--format=json",
                        *(f"--lockfile={file}" for file in lockfiles), check=False)
    if result.returncode not in (0, 1):
        raise RuntimeError(f"osv-scanner failed: {(result.stderr or result.stdout)[-2000:]}")
    found = []
    for source in json.loads(result.stdout).get("results") or []:
        lockfile = label(source["source"]["path"])
        for package in source["packages"]:
            name, version = package["package"]["name"], package["package"]["version"]
            for vulnerability in package.get("vulnerabilities") or []:
                vid = vulnerability["id"]
                ids = [vid] + [a for a in vulnerability.get("aliases") or [] if a != vid]
                found.append(entry(lockfile, name, version, ids, osv_severity(vulnerability), osv_fixed(vulnerability, name, version),
                                   vulnerability.get("published"), vulnerability.get("summary") or vid,
                                   malicious=any(i.startswith("MAL-") for i in ids)))
    return found


# ── Libraries inside precompiled Hex packages ────────────────────────────────


def hex_files(root, name, *paths):
    """Texts of files in the archive of a Hex package, which must have the checksum in mix.lock."""
    pin = re.search(rf'^  "{name}": \{{:hex, :{name}, "([^"]+)".*"([0-9a-f]{{64}})"\}},?$', (root / "mix.lock").read_text(), re.M)
    if not pin:
        raise RuntimeError(f"no pin of {name} in mix.lock")
    version, checksum = pin.groups()
    data = download(f"https://repo.hex.pm/tarballs/{name}-{version}.tar")
    if hashlib.sha256(data).hexdigest() != checksum:
        raise RuntimeError(f"{name} {version} from Hex does not have the checksum in mix.lock")
    with tarfile.open(fileobj=io.BytesIO(data)) as archive, tarfile.open(fileobj=archive.extractfile("contents.tar.gz")) as contents:
        return [contents.extractfile(path).read().decode() for path in paths]


def mdex_native_entries(root):
    if "-unknown-linux-musl.so.tar.gz" not in (root / "deployment/Containerfile.app").read_text():
        raise RuntimeError("Containerfile.app downloads another variant of mdex_native: change the target and features here")
    crate = "native/mdex_native_nif"
    manifest, lock = hex_files(root, "mdex_native", f"{crate}/Cargo.toml", f"{crate}/Cargo.lock")
    with tempfile.TemporaryDirectory() as tmp:
        # Only these two files and an empty library: Cargo reads manifests here and compiles nothing.
        (Path(tmp) / "src").mkdir()
        (Path(tmp) / "src/lib.rs").touch()
        (Path(tmp) / "Cargo.toml").write_text(manifest)
        lockfile = Path(tmp) / "Cargo.lock"
        lockfile.write_text(lock)
        # The features are those of MDExNative.Native without a syntax highlighter.
        tree = devenv_run(root, "cargo", "tree", "--locked", f"--manifest-path={tmp}/Cargo.toml", "--target=x86_64-unknown-linux-musl",
                          "--no-default-features", "--features=nif_version_2_15", "--edges=normal,no-proc-macro", "--prefix=none", "--format={p}")
        compiled = {tuple(line.replace(" v", " ", 1).split()[:2]) for line in tree.stdout.splitlines() if line.strip()}
        head, *packages = lock.split("[[package]]\n")
        kept = [p for p in packages if re.match(r'name = "([^"]+)"\nversion = "([^"]+)"', p).groups() in compiled]
        if not kept or len(kept) != len(compiled):
            raise RuntimeError(f"{len(kept)} packages in Cargo.lock of mdex_native for {len(compiled)} in cargo tree")
        lockfile.write_text("[[package]]\n".join([head, *kept]))
        return osv_scanner_entries(root, [lockfile], lambda path: "mdex_native")


def lexbor_entries(root):
    [mixfile] = hex_files(root, "lazy_html", "mix.exs")
    pin = re.search(r'@lexbor_git_sha "([0-9a-f]{40})"', mixfile)
    if not pin:
        raise RuntimeError("no lexbor commit in mix.exs of lazy_html")
    file = github(f"repos/lexbor/lexbor/contents/version?ref={pin[1]}")[0]
    version = re.fullmatch(r"LEXBOR_VERSION=(\d+\.\d+\.\d+)", base64.b64decode(file["content"]).decode().strip())
    if not version:
        raise RuntimeError(f"no version in lexbor at {pin[1]}")
    return repo_advisory_entries("lexbor/lexbor", "lexbor", version[1], 1, lambda v: True)


# ── Container images ─────────────────────────────────────────────────────────


def trivy(root, *args, timeout=600):
    """Trivy of the locked nixpkgs: a scanner taken at its newest would itself skip the cooldown."""
    revision = json.loads((root / "devenv.lock").read_text())["nodes"]["nixpkgs"]["locked"]["rev"]
    command = ["nix", "shell", f"github:NixOS/nixpkgs/{revision}#trivy", "-c", "trivy", *args]
    return run(*command, check=False, timeout=timeout)


def fresh(path, hours):
    return path.exists() and time.time() - path.stat().st_mtime < hours * 3600


def sbom_of_image(root, reference):
    CACHE.mkdir(parents=True, exist_ok=True)
    digest = reference.rsplit("@", 1)[-1].removeprefix("sha256:")
    cached = CACHE / f"{digest}.cdx.json"
    if cached.exists():
        return cached
    with tempfile.TemporaryDirectory(dir=CACHE) as tmp:
        made = Path(tmp) / "sbom.json"
        result = trivy(root, "image", "--format", "cyclonedx", "--output", str(made), reference)
        if result.returncode != 0 or not made.exists():
            raise RuntimeError(f"trivy sbom of {reference} failed: {(result.stderr or result.stdout)[-2000:]}")
        shutil.move(made, cached)
    return cached


def app_sbom(root):
    text = (root / "deployment/Containerfile.app").read_text()
    args = dict(re.findall(r'^ARG\s+(\w+)="([^"]+)"', text, re.M))
    stages = re.split(r"^FROM ", text, flags=re.M)[1:]
    final = stages[-1]
    base = re.match(r"\S+", final).group(0)
    arg = re.fullmatch(r"\$\{?(\w+)\}?", base)
    reference = args.get(arg.group(1), base) if arg else base
    joined, continuing = [], False
    for line in final.splitlines():
        stripped = line.strip()
        if stripped.startswith("#"):
            continue
        if continuing:
            joined[-1] += " " + stripped.removesuffix("\\")
            continuing = stripped.endswith("\\")
        elif stripped.startswith("RUN "):
            joined.append(stripped.removesuffix("\\"))
            continuing = stripped.endswith("\\")
    commands = [line.removeprefix("RUN ").strip() for line in joined if re.search(r"\bapk\b.*\badd\b", line)]
    if not commands:
        raise RuntimeError("no apk add RUN in the final stage of Containerfile.app")
    digest = reference.rsplit("@", 1)[-1].removeprefix("sha256:")
    stamp = hashlib.sha256("\n".join(commands).encode()).hexdigest()[:12]
    CACHE.mkdir(parents=True, exist_ok=True)
    today = datetime.datetime.now(datetime.timezone.utc).date().isoformat()
    cached = CACHE / f"app-{today}-{digest[:16]}-{stamp}.cdx.json"
    if cached.exists():
        return cached
    name, tag = "localhost/firmowid-watch-app:latest", "firmowid-watch-app"
    run("podman", "rm", "-f", tag, check=False)
    run("podman", "rmi", "-f", name, check=False)
    try:
        run("podman", "run", "--name", tag, "--network", "host", reference, "sh", "-c", " && ".join(commands), timeout=600)
        run("podman", "commit", tag, name, timeout=600)
        with tempfile.TemporaryDirectory(dir=CACHE) as tmp:
            tar, made = Path(tmp) / "app.tar", Path(tmp) / "sbom.json"
            run("podman", "save", "-o", str(tar), name, timeout=600)
            result = trivy(root, "image", "--input", str(tar), "--format", "cyclonedx", "--output", str(made), name)
            if result.returncode != 0 or not made.exists():
                raise RuntimeError(f"trivy sbom of the application image failed: {(result.stderr or result.stdout)[-2000:]}")
            shutil.move(made, cached)
            for old in CACHE.glob("app-*.cdx.json"):
                if old != cached:
                    old.unlink()
    finally:
        run("podman", "rm", "-f", tag, check=False)
        run("podman", "rmi", "-f", name, check=False)
    return cached


def image_entries(root, label, sbom, exploited=frozenset()):
    result = trivy(root, "sbom", "--format", "json", str(sbom), timeout=600)
    if result.returncode not in (0, 1):
        raise RuntimeError(f"trivy sbom scan of {label} failed: {(result.stderr or result.stdout)[-2000:]}")
    scan = json.loads(result.stdout)
    results = scan.get("Results") or []
    if not any(r.get("Class") == "os-pkgs" for r in results):
        raise RuntimeError(f"trivy sbom scan of {label} has no OS result")
    sources = {}
    props_list = json.loads(Path(sbom).read_text()).get("components") or []
    for component in props_list:
        props = {p.get("name"): p.get("value") for p in component.get("properties") or []}
        if props.get("aquasecurity:trivy:PkgID"):
            sources[props["aquasecurity:trivy:PkgID"]] = (props.get("aquasecurity:trivy:SrcName") or component["name"],
                                                           props.get("aquasecurity:trivy:SrcVersion") or component.get("version"))
    groups = {}
    for result_ in results:
        for vuln in result_.get("Vulnerabilities") or []:
            severity = str(vuln.get("Severity") or "UNKNOWN").upper()
            raw_fixed = (vuln.get("FixedVersion") or "").strip() or None
            fixed = raw_fixed.split(", ")[0] if raw_fixed else None
            keep = (severity in ("HIGH", "CRITICAL") and (fixed or severity == "CRITICAL")) or (severity == "UNKNOWN" and fixed) \
                or vuln.get("VulnerabilityID") in exploited
            if not keep:
                continue
            package, version = sources.get(vuln.get("PkgID"), (vuln.get("PkgName"), vuln.get("InstalledVersion")))
            groups.setdefault((package, version), []).append((vuln, fixed, raw_fixed))
    found = []
    for (package, version), items in sorted(groups.items()):
        ids = sorted({v["VulnerabilityID"] for v, _, _ in items})
        severity = max((str(v.get("Severity")).upper() for v, _, _ in items), key=lambda s: SEVERITY_RANK.get(s, 0))
        fixed = None if any(f is None for _, f, _ in items) else max((f for _, f, _ in items), key=padded)
        published = min((v["PublishedDate"] for v, _, _ in items if v.get("PublishedDate")), default=None)
        title = next((v.get("Title") for v, _, _ in sorted(items, key=lambda i: i[0]["VulnerabilityID"]) if v.get("Title")), ids[0])
        per_cve = sorted([v["VulnerabilityID"], raw] for v, _, raw in items)
        found.append(entry(label, package, version, ids, severity, fixed, published, f"{len(ids)} advisories: {title}", key_extra=per_cve))
    return found


def pinned_reference(root, file, pattern):
    refs = re.findall(pattern, (root / file).read_text(), re.M)
    if not refs:
        raise RuntimeError(f"no pinned image in {file}")
    return refs[-1]


def pinned_image(root, file, label, pattern):
    return sbom_of_image(root, pinned_reference(root, file, pattern))


def image_tasks(root, exploited=frozenset()):
    tasks = []
    for file, label, pattern in (
        ("deployment/Containerfile.gotenberg", "gotenberg", r"^FROM\s+(\S+@sha256:[0-9a-f]{64})"),
        ("deployment/Containerfile.seaweedfs", "seaweedfs", r"^FROM\s+(\S+@sha256:[0-9a-f]{64})"),
        ("local/compose.yml", "paradedb", r"image:\s*(\S*paradedb/paradedb\S*@sha256:[0-9a-f]{64})"),
    ):
        tasks.append((f"image:{label}", lambda file=file, label=label, pattern=pattern: image_entries(root, label, pinned_image(root, file, label, pattern), exploited) if exploited else image_entries(root, label, pinned_image(root, file, label, pattern))))
    tasks.append(("image:app", lambda: image_entries(root, "app", app_sbom(root), exploited) if exploited else image_entries(root, "app", app_sbom(root))))
    return tasks


# ── Erlang/OTP and Elixir ────────────────────────────────────────────────────


def in_range(version, expression):
    """Whether version satisfies a range like '>= 1.20.0 and < 1.20.5'; None when unparsable."""
    parts = [p for p in re.split(r"\s+and\s+|,\s*", expression.strip()) if p]
    if not parts:
        return None
    for part in parts:
        if part == "all":
            continue
        match = re.fullmatch(r"(>=|<=|>|<|==|=)\s*(\S+)", part)
        if not match:
            if re.fullmatch(r"v?\d+(\.\d+)*", part):
                if compare(version, part) != 0:
                    return False
                continue
            return None
        op, other = match.groups()
        sign = compare(version, other)
        if not {"<": sign < 0, "<=": sign <= 0, ">": sign > 0, ">=": sign >= 0, "==": sign == 0, "=": sign == 0}[op]:
            return False
    return True


def otp_major_date(major):
    """Published date of OTP-<major>.0, cached for good in the cache directory."""
    CACHE.mkdir(parents=True, exist_ok=True)
    cached = CACHE / "otp-releases.json"
    known = json.loads(cached.read_text()) if cached.exists() else {}
    tag = f"OTP-{major}.0"
    if tag not in known:
        try:
            release = github(f"repos/erlang/otp/releases/tags/{tag}")
            if isinstance(release, list):
                release = release[0] if release else {}
            known[tag] = release.get("published_at")
        except Exception:
            return None
        if known[tag]:
            cached.write_text(json.dumps(known))
    return known.get(tag)


def repo_advisory_entries(repo, label, current, prefix, accept):
    found = []
    for advisory in github(f"repos/{repo}/security-advisories?per_page=100"):
        if advisory.get("withdrawn_at"):
            continue
        ids = [advisory.get("cve_id"), advisory.get("ghsa_id")]
        base = dict(source=repo, package=label, version=current, ids=ids,
                    severity=str(advisory.get("severity") or "UNKNOWN").upper(), published=advisory.get("published_at"),
                    summary=advisory.get("summary") or ids[0] or "")
        vulns = [v for v in advisory.get("vulnerabilities") or [] if accept(v)]
        if not vulns:
            found.append(entry(fixed=None, unclear=True, **base))
            continue
        patched = [x.strip() for v in vulns for x in re.split(r"[,;]", v.get("patched_versions") or "") if x.strip() and vt(x)]
        current_t = vt(current)
        same = [x for x in patched if vt(x)[:prefix] == current_t[:prefix]]
        refined = [x for x in same if vt(x)[:prefix + 1] == current_t[:prefix + 1]]
        pool = refined or same
        if pool:
            if not any(compare(x, current) <= 0 for x in pool):
                found.append(entry(fixed=min(pool, key=padded), **base))
            continue
        ranges = [in_range(current, v.get("vulnerable_version_range") or "") for v in vulns]
        if ranges and all(r is not None for r in ranges) and not any(ranges):
            continue
        if any(ranges):
            # Patched only for older majors before ours first shipped: unaffected.
            if patched and label == "erlang" and current_t[0] > max(vt(x)[0] for x in patched):
                released = otp_major_date(current_t[0])
                if released and (advisory.get("published_at") or "") < released:
                    continue
            found.append(entry(fixed=None, **base))
        else:
            found.append(entry(fixed=None, unclear=True, **base))
    return found


def runtime_entries(root):
    text = (root / ".tool-versions").read_text()
    versions = {name: version.split("-")[0] for name, version in re.findall(r"^(erlang|elixir)\s+(\S+)", text, re.M)}
    found = repo_advisory_entries("erlang/otp", "erlang", versions["erlang"], 1,
                                  lambda v: str((v.get("package") or {}).get("name", "")).upper() == "OTP")
    found += repo_advisory_entries("elixir-lang/elixir", "elixir", versions["elixir"], 2, lambda v: True)
    return found


def nvd_severity(cve):
    metrics = cve.get("metrics") or {}
    for kind in ("cvssMetricV40", "cvssMetricV31", "cvssMetricV30"):
        for metric in metrics.get(kind) or []:
            return str(metric["cvssData"].get("baseSeverity") or "UNKNOWN").upper()
    return "UNKNOWN"


def node_entries(root):
    current = re.search(r"^nodejs\s+(\S+)", (root / ".tool-versions").read_text(), re.M).group(1)
    page = fetch(NODE_CVES_URL)
    cves = [item["cve"] for item in page["vulnerabilities"]]
    if len(cves) < page["totalResults"]:
        raise RuntimeError(f"NVD returned {len(cves)} of {page['totalResults']} CVEs")
    found, known = [], False
    for cve in cves:
        products = [p for block in cve.get("affected") or [] for p in block.get("affectedData") or []
                    if (p.get("vendor"), p.get("product")) == ("nodejs", "node")]
        known = known or bool(products)
        if cve.get("vulnStatus") == "Rejected":
            continue
        ranges = [v for p in products for v in p.get("versions") or [] if v.get("status") == "affected"]
        if any(not p.get("versions") or p.get("defaultStatus") == "affected" for p in products):
            ranges.append({"version": "unknown"})
        for range_ in ranges:
            start, fixed, last = range_["version"], range_.get("lessThan"), range_.get("lessThanOrEqual")
            unclear = not all(re.fullmatch(r"v?\d+(\.\d+)*", v) for v in (start, fixed, last) if v)
            if not unclear and (compare(current, start) < 0 or (compare(current, fixed) >= 0 if fixed else compare(current, last or start) > 0)):
                continue
            summary = next((d["value"] for d in cve["descriptions"] if d["lang"] == "en"), cve["id"])
            found.append(entry("nodejs", "node", current, [cve["id"]], nvd_severity(cve), None if unclear else fixed,
                               cve.get("published"), summary, unclear=unclear))
            break
    if not known:
        raise RuntimeError("NVD has no CVE of nodejs/node from its CNA")
    return found


def tag_version(reference):
    match = re.search(r":([^@]+)@", reference)
    core = match and re.match(r"v?(\d+(?:\.\d+)*)", match.group(1))
    if not core:
        raise RuntimeError(f"no version in image reference {reference}")
    return core.group(1)


def gotenberg_entries(root):
    current = tag_version(pinned_reference(root, "deployment/Containerfile.gotenberg", r"^FROM\s+(\S+@sha256:[0-9a-f]{64})"))
    return repo_advisory_entries("gotenberg/gotenberg", "gotenberg", current, 1,
                                 lambda v: (v.get("package") or {}).get("name") in ("gotenberg/gotenberg", "github.com/gotenberg/gotenberg")
                                 or ((v.get("package") or {}).get("name") or "").startswith("github.com/gotenberg/gotenberg/"))


def seaweed_entries(root):
    current = tag_version(pinned_reference(root, "deployment/Containerfile.seaweedfs", r"^FROM\s+(\S+@sha256:[0-9a-f]{64})"))
    return repo_advisory_entries("seaweedfs/seaweedfs", "seaweedfs", current, 1,
                                 lambda v: ((v.get("package") or {}).get("name") or "").endswith("seaweedfs/seaweedfs")
                                 or (v.get("package") or {}).get("name") in ("seaweedfs", ""))


def image_advisories(root):
    return gotenberg_entries(root) + seaweed_entries(root)


# ── GitHub Actions ───────────────────────────────────────────────────────────


def osv_segments(affected):
    """(start, fixed) segments of the ECOSYSTEM ranges, last_affected counting as no fix."""
    segments = []
    for range_ in affected.get("ranges") or []:
        if range_.get("type") != "ECOSYSTEM":
            continue
        start = None
        for event in range_.get("events") or []:
            kind, value = next(iter(event.items()))
            if kind == "introduced":
                start = value
            elif kind in ("fixed", "last_affected") and start is not None:
                segments.append((start, value, kind))
                start = None
        if start is not None:
            upper = (affected.get("database_specific") or {}).get("last_known_affected_version_range") or ""
            segments.append((start, None, upper))
    return segments


def in_osv_range(version, affected):
    """(affected, fixed, unclear); a partial version is its whole range, e.g. 8 is every 8.x.y."""
    depth = len(re.findall(r"\d+", re.split(r"[-+]", version)[0]))
    segments = osv_segments(affected)
    if depth < 3:
        parts = [int(x) for x in re.findall(r"\d+", version)]
        low = ".".join(map(str, parts))
        high = ".".join(map(str, parts[:-1] + [parts[-1] + 1]))
        for start, fixed, kind in segments:
            end_ok = compare(fixed, low) > 0 if kind == "fixed" else compare(fixed, low) >= 0 if kind == "last_affected" and fixed \
                else (in_range(low, kind) if kind.startswith(("<", ">")) else True)
            if compare(start, high) < 0 and end_ok:
                return True, fixed if kind == "fixed" else None, True
        listed = any(compare(v, low) >= 0 and compare(v, high) < 0 for v in affected.get("versions") or [])
        return listed, None, listed
    for start, fixed, kind in segments:
        if kind == "fixed" and compare(version, start) >= 0 and compare(version, fixed) < 0:
            return True, fixed, False
        if kind == "last_affected" and fixed and compare(version, start) >= 0 and compare(version, fixed) <= 0:
            return True, None, False
        if kind not in ("fixed", "last_affected") and compare(version, start) >= 0 and (not kind or in_range(version, kind)):
            return True, None, False
    versions = {str(v).removeprefix("v") for v in affected.get("versions") or []}
    return str(version).removeprefix("v") in versions, None, False


def canonical_actions(pinned):
    """Each written repo name resolved to its canonical case through gh, cached 7 days in one file."""
    CACHE.mkdir(parents=True, exist_ok=True)
    cached = CACHE / "action-repos.json"
    known = json.loads(cached.read_text()) if cached.exists() else {}
    now = time.time()
    resolved = {}
    for repo, versions in pinned.items():
        hit = known.get(repo)
        name = hit[0] if hit and now - hit[1] < 7 * 86400 else None
        if not name:
            result = run("gh", "api", f"repos/{repo}", "--jq", ".full_name", cwd=".", check=False)
            name = result.stdout.strip() if result.returncode == 0 else ""
            if "/" not in name:  # The call failed: keep the name as written.
                name = repo
            else:
                known[repo] = [name, now]
        resolved.setdefault(name, set()).update(versions)
    cached.write_text(json.dumps(known))
    return resolved


def action_entries(root):
    version_of = lambda text: text if re.fullmatch(r"v?\d+(\.\d+)*([-.+].*)?", text or "") else None
    pinned, bad, seen = {}, [], set()
    for file in sorted((root / ".github").rglob("*.y*ml")):
        text = file.read_text()
        for match in re.finditer(r"^\s*(?:-\s*)?uses:\s*[\"']?([^\s\"']+)", text, re.M):
            token = match.group(1)
            if token.startswith(("./", "../", "docker://")):
                continue
            name, _, ref = token.partition("@")
            repo = "/".join(name.split("/")[:2])
            remainder = text[match.end():].splitlines()[0] if text[match.end():].splitlines() else ""
            comment = re.search(r"#\s*(\S+)", remainder)
            version = version_of(comment.group(1) if comment else None) or version_of(ref)
            if len(repo.split("/")) < 2 or not version:
                if (file.name, token) not in seen:
                    seen.add((file.name, token))
                    bad.append(entry("github-actions", repo if "/" in name else token, ref or "unknown", [], "UNKNOWN", None, None,
                                     f"unreadable action pin {token} in {file.name}", unclear=True))
            else:
                pinned.setdefault(repo, set()).add(version.removeprefix("v"))
    if not pinned:
        return bad
    pinned = canonical_actions(pinned)
    body = json.dumps({"queries": [{"package": {"name": repo, "ecosystem": "GitHub Actions"}} for repo in sorted(pinned)]})
    listed = fetch("https://api.osv.dev/v1/querybatch", body)["results"]
    details = {}
    found = list(bad)
    for repo, result in zip(sorted(pinned), listed):
        for stub in result.get("vulns") or []:
            vid = stub["id"]
            details.setdefault(vid, fetch(f"https://api.osv.dev/v1/vulns/{vid}"))
            vuln = details[vid]
            if vuln.get("withdrawn"):
                continue
            for affected in vuln.get("affected") or []:
                package = affected.get("package") or {}
                if package.get("ecosystem") != "GitHub Actions" or package.get("name", "").lower() != repo.lower():
                    continue
                for version in sorted(pinned[repo]):
                    hit, fixed, unclear = in_osv_range(version, affected)
                    if hit:
                        ids = [vid] + [a for a in vuln.get("aliases") or [] if a != vid]
                        found.append(entry("github-actions", repo, version, ids, osv_severity(vuln), fixed,
                                           vuln.get("published"), vuln.get("summary") or vid, unclear=unclear))
    return found


# ── Tools pinned outside the lockfiles ───────────────────────────────────────


def tool_entries(root):
    """The npm tools that deps_update.py updates in place, Hex and tunnel-client."""
    lists = {
        node.targets[0].id: ast.literal_eval(node.value)
        for node in ast.parse((root / "scripts/deps_update.py").read_text()).body
        if isinstance(node, ast.Assign) and getattr(node.targets[0], "id", "") in ("NPM_TOOLS", "NPM_TOOL_FILES")
    }
    texts = [(root / file).read_text() for file in lists["NPM_TOOL_FILES"]]
    found = []
    for name in lists["NPM_TOOLS"]:
        versions = {v for text in texts for v in re.findall(re.escape(name) + r"@(\d+\.\d+\.\d+)", text)}
        if not versions:
            raise RuntimeError(f"no pin of {name}")
        for version in sorted(versions):
            query = {"package": {"name": name, "ecosystem": "npm"}, "version": version}
            for vuln in fetch("https://api.osv.dev/v1/query", json.dumps(query)).get("vulns") or []:
                ids = [vuln["id"]] + [a for a in vuln.get("aliases") or [] if a != vuln["id"]]
                found.append(entry("tools", name, version, ids, osv_severity(vuln), osv_fixed(vuln, name, version), vuln.get("published"),
                                   vuln.get("summary") or vuln["id"], malicious=any(i.startswith("MAL-") for i in ids)))
    for repo, name, pattern in (
        ("hexpm/hex", "hex", r'hex-version = "(\d+\.\d+\.\d+)"'),
        ("openai/tunnel-client", "tunnel-client", r"tunnel-client/releases/download/v(\d+\.\d+\.\d+)/tunnel-client"),
    ):
        pin = re.search(pattern, (root / "devenv.nix").read_text())
        if not pin:
            raise RuntimeError(f"no pin of {name} in devenv.nix")
        found += repo_advisory_entries(repo, name, pin[1], 1, lambda v: True)
    return found


# ── Known Exploited Vulnerabilities ──────────────────────────────────────────


def kev_ids():
    CACHE.mkdir(parents=True, exist_ok=True)
    cached = CACHE / "kev.json"
    if "FIRMOWID_WATCH_KEV_URL" not in os.environ and fresh(cached, 6):
        cached_ids = set(json.loads(cached.read_text()))
        if cached_ids:
            return cached_ids
    urls = [KEV_URL] if "FIRMOWID_WATCH_KEV_URL" in os.environ else [KEV_URL, KEV_MIRROR]
    error = None
    for url in urls:
        try:
            catalogue = fetch(url)
            break
        except Exception as err:  # The next address carries the same catalogue.
            error = err
    else:
        raise RuntimeError(f"KEV catalogue: {error}")
    ids = {v["cveID"] for v in catalogue.get("vulnerabilities") or [] if v.get("cveID")}
    if not ids:
        raise RuntimeError("KEV catalogue has no vulnerabilities")
    cached.write_text(json.dumps(sorted(ids)))
    return ids


# ── Report ───────────────────────────────────────────────────────────────────


def main():
    root = Path(sys.argv[1]).resolve()
    entries, failed = [], []

    def collect(name, fn):
        try:
            entries.extend(fn())
        except Exception as error:
            failed.append({"source": name, "error": oneline(error)[:500]})

    exploited = set()
    try:
        exploited = kev_ids()
    except Exception as error:
        failed.append({"source": "kev", "error": oneline(error)[:500]})
    collect("lockfiles", lambda: lockfile_entries(root))
    collect("mdex_native", lambda: mdex_native_entries(root))
    collect("lexbor", lambda: lexbor_entries(root))
    for name, fn in image_tasks(root, exploited):
        collect(name, fn)
    collect("erlang-otp-elixir", lambda: runtime_entries(root))
    collect("nodejs", lambda: node_entries(root))
    collect("gotenberg", lambda: gotenberg_entries(root))
    collect("seaweedfs", lambda: seaweed_entries(root))
    collect("github-actions", lambda: action_entries(root))
    collect("tools", lambda: tool_entries(root))
    for item in entries:
        item["exploited"] = any(vid in exploited for vid in item["ids"])
    entries.sort(key=lambda e: (e["source"], e["package"], e["version"], e["ids"], e["fixed"] or ""))
    json.dump({"entries": entries, "failed": failed}, sys.stdout, indent=2)
    sys.stdout.write("\n")


main()
