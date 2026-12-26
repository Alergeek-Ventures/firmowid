#!/usr/bin/env python3
"""Updates a checkout's dependencies to the newest releases that passed the cooldown.

Usage, inside devenv: python3 scripts/deps_update.py ROOT > report.json

Edits the manifests, lockfiles and pins under ROOT and prints what changed as JSON. It installs
nothing and runs no package scripts, so ROOT can be a plain export of main. The resolvers
decide what fits together: an update another package blocks does not appear in the report.

A release must be 7 days old, or 6 hours when it fixes an advisory in a version we use.
.agents/skills/dependency-updates/SKILL.md says what to do with the result.
"""

import datetime
import functools
import itertools
import json
import os
import re
import subprocess
import sys
import urllib.request
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

COOLDOWN_HOURS = 7 * 24
SECURITY_HOURS = 6
NPM_DIRS = ("assets", "e2e", "raycast")
LOCKFILES = ("mix.lock", "native/script/Cargo.lock", *(f"{d}/package-lock.json" for d in NPM_DIRS))
NPM_REGISTRY = "https://registry.npmjs.org/"
# What this script leaves alone, with the reason.
HELD_NPM = {"impeccable": "moves together with the skill copied to .agents/skills/impeccable"}
HELD_IMAGES = {
    "paradedb/paradedb": "production's database moves first, and a person decides when",
    "hexpm/elixir": "follows the Erlang and Elixir of the locked nixpkgs",
    "rust": "follows the Rust of the locked nixpkgs",
    "alpine": "the release runs on the Alpine it was built on, the one of hexpm/elixir",
}
NOW = datetime.datetime.now(datetime.timezone.utc)
AGES = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "firmowid-deps-ages.json"

# Names that may be younger than the cooldown: they fix an advisory, or such a fix pins them.
fixing = set()


def run(*command, cwd, check=True):
    result = subprocess.run(command, cwd=cwd, capture_output=True, text=True)
    if check and result.returncode != 0:
        sys.exit(f"{' '.join(command)} failed in {cwd}:\n{(result.stdout + result.stderr)[-3000:]}")
    return result


@functools.cache
def fetch(url, body=None):
    request = urllib.request.Request(url, data=body and body.encode(), headers={"User-Agent": "deps-update"})
    with urllib.request.urlopen(request, timeout=60) as response:
        return json.load(response)


def github(path):
    return json.loads(run("gh", "api", path, cwd=".").stdout)


def age_hours(timestamp):
    return (NOW - datetime.datetime.fromisoformat(timestamp.replace("Z", "+00:00"))).total_seconds() / 3600


def minimum_age(name):
    return SECURITY_HOURS if name in fixing else COOLDOWN_HOURS


def number(version):
    return tuple(int(part) for part in re.findall(r"\d+", version)[:3])


def newer(releases, above, hours=COOLDOWN_HOURS):
    """Stable versions of {version: published_at} above the given one and old enough, ascending."""
    fits = [
        version
        for version, published in releases.items()
        if re.fullmatch(r"v?\d+(\.\d+)*", version) and number(version) > number(above) and age_hours(published) >= hours
    ]
    return sorted(fits, key=number)


def newest(releases, above):
    return next(reversed(newer(releases, above)), None)


def known_advisories(ecosystem, name, version):
    query = {"version": version, "package": {"ecosystem": ecosystem, "name": name}}
    return len(fetch("https://api.osv.dev/v1/query", json.dumps(query)).get("vulns", []))


def fix_for(ecosystem, name, current, releases):
    """The lowest release above the current one with the fewest known advisories, if that is fewer."""
    best, fewest = None, known_advisories(ecosystem, name, current)
    for version in newer(releases, current, SECURITY_HOURS):
        if fewest and known_advisories(ecosystem, name, version) < fewest:
            best, fewest = version, known_advisories(ecosystem, name, version)
    return best


def apply_what_fits(names, apply):
    """Applies everything at once, or else one by one, and then the rest in pairs that move together."""
    if not names or apply(names):
        return
    left = [name for name in names if not apply([name])]
    for pair in itertools.combinations(left, 2):
        if set(pair) <= set(left) and apply(list(pair)):
            left = [name for name in left if name not in pair]


# ── Hex ──────────────────────────────────────────────────────────────────────


def hex_lock(text):
    """{name: (package, version)}; the two names differ for a few packages."""
    return {n: (p, v) for n, p, v in re.findall(r'^  "([^"]+)": \{:hex, :([a-z0-9_]+), "([^"]+)"', text, re.M)}


def hex_releases(package):
    return {r["version"]: r["inserted_at"] for r in fetch(f"https://hex.pm/api/packages/{package}")["releases"]}


def hex_available(package):
    retired = fetch(f"https://hex.pm/api/packages/{package}").get("retirements") or {}
    return {v: at for v, at in hex_releases(package).items() if v not in retired}


def pin_hex(manifest, versions):
    """mix.exs with exact versions, for one resolution only. All requirements still hold."""
    for name, version in versions.items():
        if f"{{:{name}, \"" in manifest:
            manifest = re.sub(rf'(\{{:{name}, "[^"]+)"', rf'\1 and == {version}"', manifest)
        else:
            manifest = manifest.replace("defp deps do\n    [\n", f'defp deps do\n    [\n{{:{name}, "== {version}"}},\n')
    return manifest


def update_hex(root, vulnerable):
    """Returns a note when the regular updates have to wait."""
    unfixed = {name for name, _ in vulnerable}
    fixing.update(unfixed)
    manifest, lock = root / "mix.exs", root / "mix.lock"
    held = {}

    def resolve(wanted, *command, pins=None):
        """Runs mix with some packages pinned; keeps the result when nothing in it is too young."""
        before = manifest.read_text(), lock.read_text()
        manifest.write_text(pin_hex(wanted, {**held, **(pins or {})}))
        result = run("mix", *command, cwd=root, check=False)
        manifest.write_text(wanted)
        old, new = hex_lock(before[1]), hex_lock(lock.read_text())
        changed = {name: entry for name, entry in new.items() if old.get(name) != entry}
        young = [n for n, (package, v) in changed.items() if age_hours(hex_releases(package)[v]) < minimum_age(n)]
        if result.returncode != 0 or young:
            manifest.write_text(before[0])
            lock.write_text(before[1])
        return result, changed, {name: old.get(name, (None, None))[1] for name in young}

    # Fixes first, each the lowest one, so that no newer release hides or delays it.
    for name in unfixed:
        package, version = hex_lock(lock.read_text())[name]
        target = fix_for("Hex", package, version, hex_available(package))
        if target:
            result, changed, _ = resolve(manifest.read_text(), "deps.update", name, pins={name: target})
            if result.returncode == 0 and name in changed:
                held[name] = target

    # mix.exs sets Hex's own cooldown. Hex lifts it for a package with an advisory and for what that
    # package depends on, also when we ignore the advisory, so what comes too young is held here.
    note = None
    while True:
        result, _, young = resolve(manifest.read_text(), "deps.update", "--all")
        if result.returncode != 0 and not held:
            sys.exit(f"mix deps.update --all failed:\n{(result.stdout + result.stderr)[-3000:]}")
        if result.returncode != 0 or None in young.values():
            # Something old enough requires what is too young.
            note = f"hex waits for {', '.join(sorted({**held, **young}))}"
            held.clear()
        if note or not young:
            break
        held.update(young)

    # A resolution taken back leaves its packages in deps/, and hex.outdated then prints nothing.
    run("mix", "deps.get", cwd=root)
    wider = {}
    for row in json.loads(run("mix", "hex.outdated", "--json", cwd=root, check=False).stdout):
        name = row["package"]
        ours = next((r["requirement"] for r in row["requirements"] if r["source"] == "mix.exs"), "")
        # An exact or pre-release requirement is deliberate; mix.exs says why.
        if not row["outdated"] or not re.fullmatch(r"~> \d+(\.\d+)+", ours):
            continue
        package, version = hex_lock(lock.read_text())[name]
        releases = hex_available(package)
        target = (name in unfixed and fix_for("Hex", package, version, releases)) or newest(releases, version)
        same = number(ours)[: ours.count(".")]
        if target and number(target)[: len(same)] != same:
            wider[name] = "~> " + ".".join(map(str, number(target)[:2])) + (".0" if ours.count(".") == 2 else "")

    def widen(names):
        text = manifest.read_text()
        for name in names:
            text = re.sub(rf'\{{:{name}, "[^"]+"', f'{{:{name}, "{wider[name]}"', text)
        before = manifest.read_text(), lock.read_text()
        result, changed, _ = resolve(text, "deps.update", *names)
        if result.returncode == 0 and set(names) <= set(changed):
            return True
        manifest.write_text(before[0])
        lock.write_text(before[1])
        return False

    apply_what_fits(list(wider), widen)
    run("mix", "deps.get", cwd=root)
    return note


# ── npm ──────────────────────────────────────────────────────────────────────


def npm_package(name):
    return fetch(NPM_REGISTRY + name.replace("/", "%2F"))


def npm_lock(text):
    """{path: (name, version, entry)} of the registry packages in a package-lock.json."""
    return {
        path: (entry.get("name") or path.split("node_modules/")[-1], entry["version"], entry)
        for path, entry in json.loads(text)["packages"].items()
        if "node_modules/" in path and not entry.get("link")
    }


def locked(text):
    return {(name, version) for name, version, _ in npm_lock(text).values()}


def npm_published(packages):
    """{(name, version): published_at}, from a cache on disk, because a publish time never changes."""
    known = json.loads(AGES.read_text()) if AGES.exists() else {}
    missing = [(name, version) for name, version in packages if f"{name}@{version}" not in known]
    with ThreadPoolExecutor(12) as pool:
        for (name, version), package in zip(missing, pool.map(lambda p: npm_package(p[0]), missing)):
            known[f"{name}@{version}"] = package["time"][version]
    AGES.parent.mkdir(parents=True, exist_ok=True)
    AGES.write_text(json.dumps(known))
    return {(name, version): known[f"{name}@{version}"] for name, version in packages}


def pinned_with(name, version, found):
    """Adds the package and everything it pins to an exact version: that cannot wait on its own."""
    if name in found:
        return
    found.add(name)
    release = npm_package(name)["versions"][version]
    for dependency, wanted in {**release.get("dependencies", {}), **release.get("optionalDependencies", {})}.items():
        alias = re.fullmatch(r"npm:(.+)@(\d[^@]*)", wanted)
        exact = alias or re.fullmatch(r"(=?)(\d+\.\d+\.\d+\S*)", wanted)
        if exact:
            pinned_with(alias[1] if alias else dependency, exact[2], found)


def update_npm(root, directory, vulnerable):
    """Returns a note when the regular updates of the directory have to wait."""
    manifest, lock = root / directory / "package.json", root / directory / "package-lock.json"
    original = manifest.read_text(), lock.read_text()
    # npm refuses even a locked version that is younger than the cooldown, such as a fix we took.
    exempt = {name for (name, _), at in npm_published(locked(original[1])).items() if age_hours(at) < COOLDOWN_HOURS}
    days = COOLDOWN_HOURS // 24

    def too_young(before, limit):
        added = npm_published(locked(lock.read_text()) - locked(before))
        return sorted(name for (name, _), at in added.items() if age_hours(at) < limit(name))

    def direct():
        content = json.loads(manifest.read_text())
        return {**content.get("dependencies", {}), **content.get("devDependencies", {})}

    def apply(versions, commands=(["install"], ["update"])):
        before = manifest.read_text(), lock.read_text()
        content = json.loads(before[0])
        for section, (name, version) in itertools.product(("dependencies", "devDependencies"), versions.items()):
            if name in content.get(section, {}):
                content[section][name] = version
        if versions:
            manifest.write_text(json.dumps(content, indent=2, ensure_ascii=False) + "\n")
        options = ["--package-lock-only", "--ignore-scripts", "--no-fund", "--no-audit", f"--min-release-age={days}"]
        options += [f"--min-release-age-exclude={name}" for name in sorted(exempt)]
        for command in commands:
            result = run("npm", *command, *options, cwd=root / directory, check=False)
            if result.returncode != 0:
                manifest.write_text(before[0])
                lock.write_text(before[1])
                apply.error = result.stderr[-3000:]
                return False
        return True

    # Fixes first and each alone, so that nothing else can hide or delay them.
    for name, version in vulnerable:
        if name in HELD_NPM or (name, version) not in locked(lock.read_text()):
            continue
        releases = {v: at for v, at in npm_package(name)["time"].items() if v[0].isdigit()}
        fix = fix_for("npm", name, version, releases)
        if not fix:
            continue
        before = manifest.read_text(), lock.read_text()
        pinned_with(name, fix, family := set())
        family -= exempt
        fixing.update(family)
        exempt |= family
        at_top = npm_lock(before[1]).get(f"node_modules/{name}", (None, None))[1]
        if name in direct() and at_top == version:
            apply({name: re.match(r"[~^]?", direct()[name])[0] + fix}, [["install"]])
        else:
            # npm takes the newest release that the parents allow; it cannot be told a version.
            apply({}, [["update", name]])
        now = locked(lock.read_text())
        moved = [v for n, v in now - locked(before[1]) if n == name]
        worse = known_advisories("npm", name, version)
        fixed = (name, version) not in now and all(known_advisories("npm", name, v) < worse for v in moved)
        if not fixed or too_young(before[1], minimum_age):
            manifest.write_text(before[0])
            lock.write_text(before[1])
            fixing.difference_update(family)
            exempt -= family

    original = manifest.read_text(), lock.read_text()
    if not apply({}):
        sys.exit(f"npm cannot resolve {directory}:\n{apply.error}")
    ncu = ["npx", "-y", "--ignore-scripts", f"--min-release-age={days}", "npm-check-updates@latest"]
    found = run(*ncu, "--jsonUpgraded", "--cooldown", f"{days}d", "--reject", ",".join(HELD_NPM), cwd=root / directory)
    current = direct()
    upgrades = {n: v for n, v in json.loads(found.stdout or "{}").items() if number(v) > number(current[n])}
    apply_what_fits(list(upgrades), lambda names: apply({name: upgrades[name] for name in names}))

    if too_young(original[1], lambda _: COOLDOWN_HOURS):
        note = f"{directory} waits for {', '.join(too_young(original[1], lambda _: COOLDOWN_HOURS))}"
        manifest.write_text(original[0])
        lock.write_text(original[1])
        return note


def copy_npm_pins(root):
    """config.exs names the esbuild and Tailwind versions that assets/package.json installs."""
    file = root / "config/config.exs"
    versions = json.loads((root / "assets/package.json").read_text())["devDependencies"]
    text = file.read_text()
    for app, package in (("esbuild", "esbuild"), ("tailwind", "@tailwindcss/cli")):
        text, count = re.subn(rf'(config :{app},\n  version: )"[^"]+"', rf'\1"{versions[package]}"', text)
        if count != 1:
            sys.exit(f"config/config.exs: no version of {app}")
    file.write_text(text)


# ── Cargo ────────────────────────────────────────────────────────────────────


def cargo_lock(text):
    return re.findall(r'name = "([^"]+)"\nversion = "([^"]+)"\nsource = "registry', text)


def crate_releases(name):
    versions = fetch(f"https://crates.io/api/v1/crates/{name}/versions")["versions"]
    return {v["num"]: v["created_at"] for v in versions if not v["yanked"]}


def update_cargo(root, vulnerable):
    fixing.update(name for name, _ in vulnerable)
    lock = root / "native/script/Cargo.lock"
    for name, version in cargo_lock(lock.read_text()):
        major = number(version)[: 1 if number(version)[0] else 2]
        compatible = {v: at for v, at in crate_releases(name).items() if number(v)[: len(major)] == major}
        unfixed = (name, version) in vulnerable
        target = (unfixed and fix_for("crates.io", name, version, compatible)) or newest(compatible, version)
        if not target:
            continue
        before = lock.read_text()
        run("cargo", "update", "-p", f"{name}@{version}", "--precise", target, cwd=lock.parent, check=False)
        added = set(cargo_lock(lock.read_text())) - set(cargo_lock(before))
        if any(age_hours(crate_releases(n)[v]) < minimum_age(n) for n, v in added):
            lock.write_text(before)


# ── Images and actions ───────────────────────────────────────────────────────


def docker_tags(repository, *parts):
    """The latest 100 tags that contain each of the parts; a busy repository pushes more in a week."""
    path = repository if "/" in repository else f"library/{repository}"
    url = f"https://hub.docker.com/v2/repositories/{path}/tags?page_size=100&ordering=last_updated&name="
    return {t["name"]: t for part in parts for t in fetch(url + part)["results"] if t.get("digest")}


def update_images(root):
    changes = []
    for file in [*sorted((root / "deployment").glob("Containerfile.*")), root / "local/compose.yml"]:
        text = file.read_text()
        for image, tag, digest in re.findall(r"([\w./-]+):([\w.-]+)@(sha256:[0-9a-f]{64})", text):
            repository = image.removeprefix("docker.io/")
            if repository in HELD_IMAGES:
                continue
            version, suffix = re.fullmatch(r"(v?[\d.]+)(.*)", tag).groups()
            major = number(version)[0]
            tags = docker_tags(repository, *([suffix] if suffix else [f"{major}.", f"{major + 1}."]))
            same = {n.removesuffix(suffix): t for n, t in tags.items() if n.endswith(suffix) and n.count(".") == tag.count(".")}
            target = newest({v: t["last_updated"] for v, t in same.items()}, version) or version
            found = same.get(target)
            # The same tag with another digest is a rebuild, usually for a fix in the base image.
            if found and found["digest"] != digest and age_hours(found["last_updated"]) >= COOLDOWN_HOURS:
                text = text.replace(f"{image}:{tag}@{digest}", f"{image}:{found['name']}@{found['digest']}")
                changes.append({"kind": "image", "name": repository, "from": tag, "to": found["name"], "direct": True})
        file.write_text(text)
    return changes


def update_actions(root):
    pattern = re.compile(r"(uses: )([\w.-]+/[\w.-]+)((?:/[\w./-]+)?)@([0-9a-f]{40})( # )(v[\d.]+)")
    changes = {}

    @functools.cache
    def latest(repository):
        releases = github(f"repos/{repository}/releases?per_page=60")
        target = newest({r["tag_name"]: r["published_at"] for r in releases if not r["prerelease"] and not r["draft"]}, "0")
        return target, target and github(f"repos/{repository}/commits/{target}")["sha"]

    def move(match):
        prefix, repository, path, sha, comment, tag = match.groups()
        target, commit = latest(repository)
        if not target or commit == sha or number(target) <= number(tag):
            return match[0]
        changes[repository] = {"kind": "action", "name": repository, "from": tag, "to": target, "direct": True}
        return f"{prefix}{repository}{path}@{commit}{comment}{target}"

    for file in sorted((root / ".github").rglob("*.y*ml")):
        file.write_text(pattern.sub(move, file.read_text()))
    return list(changes.values())


# ── What a person or an agent has to move by hand ────────────────────────────


def manual(root):
    """Newer versions of the toolchain and the database, whose pins this script does not edit."""
    found = []
    locked = json.loads((root / "devenv.lock").read_text())["nodes"]["nixpkgs"]["locked"]
    query = "https://prometheus.nixos.org/api/v1/query_range?query=channel_revision%7Bchannel%3D%22nixos-unstable%22%7D"
    start = NOW - datetime.timedelta(days=30)
    series = fetch(f"{query}&start={start:%Y-%m-%dT%H:%M:%SZ}&end={NOW:%Y-%m-%dT%H:%M:%SZ}&step=6h")["data"]["result"]
    published = {s["metric"]["revision"]: s["values"][0][0] for s in series}
    old_enough = {rev: at for rev, at in published.items() if NOW.timestamp() - at >= COOLDOWN_HOURS * 3600}
    revision = max(old_enough, key=old_enough.get, default=locked["rev"])
    # The channel moves every few days; a week between moves is enough for the toolchain.
    if revision != locked["rev"] and old_enough[revision] - locked["lastModified"] >= COOLDOWN_HOURS * 3600:
        found.append({"kind": "nixpkgs", "from": locked["rev"], "to": revision})

    builder = re.search(r"hexpm/elixir:(\S+-alpine-)([\d.]+)@", (root / "deployment/Containerfile.app").read_text())
    paradedb = re.search(r"paradedb/paradedb:()([\d.]+)(-pg\d+)@", (root / "local/compose.yml").read_text())
    for repository, prefix, version, suffix in (("hexpm/elixir", *builder.groups(), ""), ("paradedb/paradedb", *paradedb.groups())):
        tags = docker_tags(repository, prefix + suffix)
        versions = {n[len(prefix) :].removesuffix(suffix): t["last_updated"] for n, t in tags.items() if n.startswith(prefix)}
        target = newest({v: at for v, at in versions.items() if v[0].isdigit()}, version)
        if target:
            found.append({"kind": repository, "from": prefix + version + suffix, "to": prefix + target + suffix})
    return found


# ── Report ───────────────────────────────────────────────────────────────────


def advisories(root):
    """{(lockfile, package, version, advisory)}, without the ones osv-scanner.toml explains."""
    options = [f"--lockfile={file}" for file in LOCKFILES]
    result = run("osv-scanner", "scan", "source", "--config=osv-scanner.toml", "--format=json", *options, cwd=root, check=False)
    if result.returncode not in (0, 1):
        sys.exit(f"osv-scanner failed:\n{result.stderr[-3000:]}")
    return {
        (
            str(Path(source["source"]["path"]).relative_to(root)),
            package["package"]["name"],
            package["package"]["version"],
            vulnerability["id"],
        )
        for source in json.loads(result.stdout).get("results") or []
        for package in source["packages"]
        for vulnerability in package.get("vulnerabilities", [])
    }


def lockfile_changes(root, before, after):
    changes, problems = [], []

    def add(kind, name, old, new, published, direct):
        if age_hours(published) < minimum_age(name):
            problems.append(f"{kind}: {name} {new} is younger than the cooldown")
        changes.append({"kind": kind, "name": name, "from": old, "to": new, "age_hours": round(age_hours(published)), "direct": direct})

    old, new = hex_lock(before["mix.lock"]), hex_lock(after["mix.lock"])
    manifest = (root / "mix.exs").read_text()
    for name, (package, version) in new.items():
        if old.get(name) != (package, version):
            add("hex", name, old.get(name, (None, None))[1], version, hex_releases(package)[version], f"{{:{name}," in manifest)
    git = [re.findall(r'^  "[^"]+": \{:git, .*', lock["mix.lock"], re.M) for lock in (before, after)]
    if git[0] != git[1]:
        problems.append("a git dependency in mix.lock changed")

    for directory in NPM_DIRS:
        old, new = (npm_lock(lock[f"{directory}/package-lock.json"]) for lock in (before, after))
        content = json.loads((root / directory / "package.json").read_text())
        direct = {**content.get("dependencies", {}), **content.get("devDependencies", {})}
        known = {(name, version) for name, version, _ in old.values()}
        with_scripts = {name for name, _, entry in old.values() if entry.get("hasInstallScript")}
        added = {(n, v): (old.get(p, (0, None))[1], e) for p, (n, v, e) in new.items() if (n, v) not in known}
        published = npm_published(list(added))
        for (name, version), (previous, entry) in added.items():
            if not entry.get("resolved", NPM_REGISTRY).startswith(NPM_REGISTRY):
                problems.append(f"{directory}: {name} comes from {entry['resolved']}")
            if entry.get("hasInstallScript") and name not in with_scripts:
                problems.append(f"{directory}: {name} {version} brings an install script")
            add(directory, name, previous, version, published[name, version], name in direct)

    old, new = (cargo_lock(lock["native/script/Cargo.lock"]) for lock in (before, after))
    manifest = (root / "native/script/Cargo.toml").read_text()
    for name, version in set(new) - set(old):
        direct = re.search(rf"^{re.escape(name)}\s*=", manifest, re.M) is not None
        add("cargo", name, dict(old).get(name), version, crate_releases(name)[version], direct)
    return changes, problems


def main():
    root = Path(sys.argv[1]).resolve()
    before, open_before = {file: (root / file).read_text() for file in LOCKFILES}, advisories(root)

    def vulnerable(lockfile):
        return sorted({(name, version) for file, name, version, _ in open_before if file == lockfile})

    def listed(advisories):
        """Counted, because a package can be locked at several versions and only one of them fixed."""
        return Counter(f"{name} {advisory} ({file})" for file, name, _, advisory in advisories)

    waiting = [update_hex(root, vulnerable("mix.lock"))]
    waiting += [update_npm(root, d, vulnerable(f"{d}/package-lock.json")) for d in NPM_DIRS]
    copy_npm_pins(root)
    update_cargo(root, vulnerable("native/script/Cargo.lock"))
    pins = update_images(root) + update_actions(root)
    open_after = advisories(root)
    changes, problems = lockfile_changes(root, before, {file: (root / file).read_text() for file in LOCKFILES})
    report = {
        "changes": sorted(changes, key=lambda c: (not c["direct"], c["kind"], c["name"])) + pins,
        "manual": manual(root),
        "fixes": sorted(listed(open_before) - listed(open_after)),
        "still_vulnerable": sorted(listed(open_after)),
        "waiting": [note for note in waiting if note],
        "problems": problems,
    }
    json.dump(report, sys.stdout, indent=2)


main()
