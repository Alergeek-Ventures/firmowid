#!/usr/bin/env python3
"""Updates a checkout's dependencies to the newest releases that passed the cooldown.

Usage, inside devenv: python3 scripts/deps_update.py ROOT > report.json
or, for releases that a review found clean, whatever their age:
python3 scripts/deps_update.py ROOT --urgent {hex|npm|cargo}:NAME@VERSION ... > report.json

Edits the manifests, lockfiles and pins under ROOT and prints what changed as JSON. It installs
nothing and runs no package scripts, so ROOT can be a plain export of main. The resolvers
decide what fits together: an update another package blocks does not appear in the report.

A release must be 7 days old, also when it fixes an advisory in a version we use: a hijacked package
can call itself an urgent fix. A younger fix comes in only with --urgent, after a review of its code.
.agents/skills/dependency-updates/SKILL.md says what to do with the result. --urgent puts exactly
the given releases into the lockfiles and updates nothing else; it belongs to the
vulnerability-response skill.
"""

import base64
import datetime
import functools
import itertools
import json
import os
import re
import subprocess
import sys
import time
import urllib.request
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from zoneinfo import ZoneInfo

COOLDOWN_HOURS = 7 * 24
PARADEDB_APART_HOURS = 5 * 24
NPM_DIRS = ("assets", "e2e", "raycast")
LOCKFILES = ("mix.lock", "native/script/Cargo.lock", *(f"{d}/package-lock.json" for d in NPM_DIRS))
NPM_REGISTRY = "https://registry.npmjs.org/"
# What this script leaves alone, with the reason.
HELD_NPM = {"impeccable": "moves together with the skill copied to .agents/skills/impeccable"}
HELD_IMAGES = {
    "paradedb/paradedb": "production's database moves first, at night and after a backup",
    "hexpm/elixir": "follows the Erlang and Elixir of the locked nixpkgs",
    "rust": "follows the Rust of the locked nixpkgs",
    "alpine": "the release runs on the Alpine it was built on, the one of hexpm/elixir",
}
HELD_ACTIONS = {}  # {"owner/repository": reason}
# {(ecosystem, name, version)} after --urgent.
URGENT = {(*package.split(":", 1), version) for package, version in (spec.rsplit("@", 1) for spec in sys.argv[3:])}
if len(sys.argv) > 2 and (sys.argv[2] != "--urgent" or not URGENT or {kind for kind, *_ in URGENT} - {"hex", "npm", "cargo"}):
    sys.exit("usage: deps_update.py ROOT [--urgent {hex|npm|cargo}:NAME@VERSION ...]")
NOW = datetime.datetime.now(datetime.timezone.utc)
AGES = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "firmowid-deps-ages.json"

# Names that may be younger than the cooldown: they fix an advisory, or such a fix pins them.
fixing = set()


def run(*command, cwd, check=True, **env):
    result = subprocess.run(command, cwd=cwd, capture_output=True, text=True, env={**os.environ, **env})
    if check and result.returncode != 0:
        sys.exit(f"{' '.join(command)} failed in {cwd}:\n{(result.stdout + result.stderr)[-3000:]}")
    return result


@functools.cache
def fetch(url, body=None):
    request = urllib.request.Request(url, data=body and body.encode(), headers={"User-Agent": "deps-update"})
    for wait in (5, 20, None):
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                return json.load(response)
        except OSError as error:
            # A registry that answers 4xx means it; 429, 5xx and a lost connection pass.
            if wait is None or 400 <= getattr(error, "code", 500) < 500 and error.code != 429:
                raise
            time.sleep(wait)


def github(path):
    return json.loads(run("gh", "api", path, cwd=".").stdout)


def age_hours(timestamp):
    return (NOW - datetime.datetime.fromisoformat(timestamp.replace("Z", "+00:00"))).total_seconds() / 3600


def minimum_age(name, version=None):
    if URGENT:
        return 0 if (name, version) in {(n, v) for _, n, v in URGENT} else COOLDOWN_HOURS
    return COOLDOWN_HOURS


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


def advisory_ids(ecosystem, name, version):
    query = {"version": version, "package": {"ecosystem": ecosystem, "name": name}}
    return {found["id"] for found in fetch("https://api.osv.dev/v1/query", json.dumps(query)).get("vulns", [])}


def known_advisories(ecosystem, name, version):
    return len(advisory_ids(ecosystem, name, version))


def fix_for(ecosystem, name, current, releases):
    """The lowest release above the current one with the fewest known advisories, if that is fewer."""
    best, fewest = None, known_advisories(ecosystem, name, current)
    for version in newer(releases, current, COOLDOWN_HOURS):
        if fewest and known_advisories(ecosystem, name, version) < fewest:
            best, fewest = version, known_advisories(ecosystem, name, version)
    return best


def ripening_fixes(ecosystem, name, current, releases):
    """The advisories that a release fixes which is only too young: the next runs take it."""
    known = advisory_ids(ecosystem, name, current)
    young = set(newer(releases, current, 0)) - set(newer(releases, current, COOLDOWN_HOURS))
    fixed = [known - left for left in (advisory_ids(ecosystem, name, v) for v in young) if len(left) < len(known)]
    return set().union(*fixed)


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
    manifest, lock = root / "mix.exs", root / "mix.lock"
    held = {}

    def resolve(wanted, *command, pins=None, **env):
        """Runs mix with some packages pinned; keeps the result when nothing in it is too young."""
        before = manifest.read_text(), lock.read_text()
        manifest.write_text(pin_hex(wanted, {**held, **(pins or {})}))
        result = run("mix", *command, cwd=root, check=False, **env)
        manifest.write_text(wanted)
        old, new = hex_lock(before[1]), hex_lock(lock.read_text())
        changed = {name: entry for name, entry in new.items() if old.get(name) != entry}
        young = [n for n, (package, v) in changed.items() if age_hours(hex_releases(package)[v]) < minimum_age(n, v)]
        if result.returncode != 0 or young:
            manifest.write_text(before[0])
            lock.write_text(before[1])
        return result, changed, {name: old.get(name, (None, None))[1] for name in young}

    # Fixes first, each the lowest one, so that no newer release hides or delays it. Hex learns of an
    # advisory later than OSV and keeps its own cooldown until then, so that is off here; what
    # comes along too young stays at its version instead.
    locks = {name: hex_lock(lock.read_text())[name] for name in unfixed}
    fixes = {name: fix_for("Hex", *entry, hex_available(entry[0])) for name, entry in locks.items()}
    fixing.update(fixes.items())
    for name, target in fixes.items():
        if target:
            pins = {name: target}
            while True:
                result, _, young = resolve(manifest.read_text(), "deps.update", name, pins=pins, HEX_COOLDOWN="0d")
                if not young or None in young.values() or young.keys() & pins.keys():
                    break
                pins.update(young)
            if hex_lock(lock.read_text())[name][1] == target:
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
        fix = fix_for("npm", name, version, npm_releases(name))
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
    lock = root / "native/script/Cargo.lock"
    for name, version in cargo_lock(lock.read_text()):
        major = number(version)[: 1 if number(version)[0] else 2]
        compatible = {v: at for v, at in crate_releases(name).items() if number(v)[: len(major)] == major}
        unfixed = (name, version) in vulnerable
        fix = unfixed and fix_for("crates.io", name, version, compatible)
        fixing.add((name, fix))
        target = fix or newest(compatible, version)
        if not target:
            continue
        before = lock.read_text()
        run("cargo", "update", "-p", f"{name}@{version}", "--precise", target, cwd=lock.parent, check=False)
        added = set(cargo_lock(lock.read_text())) - set(cargo_lock(before))
        if any(age_hours(crate_releases(n)[v]) < minimum_age(n, v) for n, v in added):
            lock.write_text(before)


# ── Reviewed releases ────────────────────────────────────────────────────────


def line_of(version):
    """The releases that a caret requirement treats as compatible: 2 of 2.1.8, 0.3 of 0.3.1."""
    return number(version)[: 1 if number(version)[0] else 2]


def take_urgent(root):
    """Puts the releases of --urgent into every lockfile that has the package; returns what did not go in."""
    files = [root / "mix.exs", *(root / file for file in LOCKFILES), *(root / d / "package.json" for d in NPM_DIRS)]
    originals = {file: file.read_text() for file in files}
    left = {f"{kind}:{name}@{version}" for kind, name, version in URGENT}

    def refuse(message, result):
        for file, text in originals.items():
            file.write_text(text)
        sys.exit(f"{message}:\n{(result.stdout + result.stderr)[-3000:]}")

    manifest, lock = root / "mix.exs", root / "mix.lock"
    pins = given = {name: version for kind, name, version in URGENT if kind == "hex"}
    while given:
        # mix also updates what the given packages depend on; that stays at its version.
        manifest.write_text(pin_hex(originals[manifest], pins))
        lock.write_text(originals[lock])
        result = run("mix", "deps.update", *given, cwd=root, check=False, HEX_COOLDOWN="0d")
        manifest.write_text(originals[manifest])
        if result.returncode != 0:
            refuse(f"mix cannot take {given} and leave the rest", result)
        old, new = hex_lock(originals[lock]), hex_lock(lock.read_text())
        moved = {name: old[name][1] for name in old.keys() & new.keys() - pins.keys() if old[name] != new[name]}
        if not moved:
            break
        pins = {**pins, **moved}
    left -= {f"hex:{name}@{version}" for name, (_, version) in hex_lock(lock.read_text()).items()}

    given = {(name, version) for kind, name, version in URGENT if kind == "npm"}
    for directory in NPM_DIRS:
        manifest, lock = root / directory / "package.json", root / directory / "package-lock.json"
        packages = locked(lock.read_text())
        mine = sorted({name for name, _ in packages} & {name for name, _ in given})
        if not mine:
            continue
        young = {name for (name, _), at in npm_published(packages).items() if age_hours(at) < COOLDOWN_HOURS}
        options = ["--package-lock-only", "--ignore-scripts", "--no-fund", "--no-audit", f"--min-release-age={COOLDOWN_HOURS // 24}"]
        # A reviewed companion of a fix may be new to this lockfile, so all given names are excepted.
        options += [f"--min-release-age-exclude={name}" for name in sorted(young | {name for name, _ in given})]
        # One release for each compatible line of a package: the given one, or the one we have.
        lines = {(name, line_of(version)): version for name, version in sorted(packages) if name in mine}
        lines.update({(name, line_of(version)): version for name, version in given})
        exact, final = json.loads(originals[manifest]), json.loads(originals[manifest])
        direct = set()
        for section in ("dependencies", "devDependencies"):
            for name, wanted in final.get(section, {}).items():
                line = re.search(r"\d+\.\d+", wanted) and (name, line_of(wanted))
                if line in lines:
                    direct.add(line)
                    exact[section][name] = lines[line]
                    if (name, lines[line]) in given:
                        final[section][name] = re.match(r"[~^]?", wanted)[0] + lines[line]
        # npm cannot be told the version of a transitive package, except by an override; the
        # overrides and the exact versions are there for this one resolution only.
        exact["overrides"] = {
            **exact.get("overrides", {}),
            **{
                f"{name}@^{'.'.join(map(str, line))}": f"${name}" if (name, line) in direct else version
                for (name, line), version in lines.items()
            },
        }
        for content, command in ((exact, ["update", *mine]), (final, ["install"])):
            manifest.write_text(json.dumps(content, indent=2, ensure_ascii=False) + "\n")
            result = run("npm", *command, *options, cwd=root / directory, check=False)
            if result.returncode != 0:
                refuse(f"npm cannot take {mine} in {directory}", result)
        left -= {f"npm:{name}@{version}" for name, version in locked(lock.read_text())}
    copy_npm_pins(root)

    lock = root / "native/script/Cargo.lock"
    given = {(name, version) for kind, name, version in URGENT if kind == "cargo"}
    for name, version in sorted(given):
        for current in [v for n, v in cargo_lock(lock.read_text()) if n == name and (n, v) not in given]:
            run("cargo", "update", "-p", f"{name}@{current}", "--precise", version, cwd=lock.parent, check=False)
    left -= {f"cargo:{name}@{version}" for name, version in cargo_lock(lock.read_text())}
    return [f"{spec} was not taken" for spec in sorted(left)]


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
        target = newest(github_releases(repository), "0")
        return target, target and github(f"repos/{repository}/commits/{target}")["sha"]

    def move(match):
        prefix, repository, path, sha, comment, tag = match.groups()
        if repository in HELD_ACTIONS:
            return match[0]
        target, commit = latest(repository)
        if not target or commit == sha or number(target) <= number(tag):
            return match[0]
        changes[repository] = {"kind": "action", "name": repository, "from": tag, "to": target, "direct": True}
        return f"{prefix}{repository}{path}@{commit}{comment}{target}"

    for file in sorted((root / ".github").rglob("*.y*ml")):
        file.write_text(pattern.sub(move, file.read_text()))
    return list(changes.values())


# ── Versions written into other files ────────────────────────────────────────

NPM_TOOLS = ("@commitlint/cli", "@commitlint/config-conventional", "mcp-remote")
NPM_TOOL_FILES = (".github/workflows/ci.yml", ".mcp.json", ".codex/config.toml", "opencode.json")
TUNNEL = "https://github.com/openai/tunnel-client/releases/download"


def github_releases(repository):
    releases = github(f"repos/{repository}/releases?per_page=60")
    return {r["tag_name"]: r["published_at"] for r in releases if not r["prerelease"] and not r["draft"]}


def npm_releases(name):
    return {v: at for v, at in npm_package(name)["time"].items() if v[0].isdigit()}


def update_tools(root):
    """Returns the changes, the names whose advisory they fix and the names that stay vulnerable."""
    changes, fixes, still = [], [], []

    def replace(files, name, old, new):
        for file in files:
            text = (root / file).read_text()
            if old not in text:
                sys.exit(f"{file}: no {old}")
            (root / file).write_text(text.replace(old, new))
        old, new = (re.search(r"\d+(\.\d+)+", pin)[0] for pin in (old, new))
        changes.append({"kind": "tool", "name": name, "from": old, "to": new, "direct": True})

    for name in NPM_TOOLS:
        if name in HELD_NPM:
            continue
        pin = re.compile(re.escape(name) + r"@(\d+\.\d+\.\d+)")
        files = [file for file in NPM_TOOL_FILES if pin.search((root / file).read_text())]
        version = pin.search((root / files[0]).read_text())[1]
        vulnerable = known_advisories("npm", name, version)
        target = (vulnerable and fix_for("npm", name, version, npm_releases(name))) or newest(npm_releases(name), version)
        if target:
            replace(files, name, f"{name}@{version}", f"{name}@{target}")
        if vulnerable and target and known_advisories("npm", name, target) < vulnerable:
            fixes.append(f"{name} (tool)")
        elif vulnerable and not ripening_fixes("npm", name, version, npm_releases(name)):
            still.append(f"{name} (tool)")

    devenv = (root / "devenv.nix").read_text()
    version = re.search(r'hex-version = "([\d.]+)"', devenv)[1]
    target = newest(github_releases("hexpm/hex"), version)
    if target:
        replace(["devenv.nix"], "Hex", f'hex-version = "{version}"', f'hex-version = "{target[1:]}"')
        replace(["deployment/Containerfile.app"], "Hex image", f'HEX_VERSION="{version}"', f'HEX_VERSION="{target[1:]}"')

    version = re.search(r"tunnel-client/releases/download/v([\d.]+)/", devenv)[1]
    target = newest(github_releases("openai/tunnel-client"), version)
    if target:
        with urllib.request.urlopen(f"{TUNNEL}/{target}/SHA256SUMS.txt", timeout=60) as response:
            sums = {name: digest for digest, name in (line.split() for line in response.read().decode().splitlines())}
        for arch in ("amd64", "arm64"):
            digest = base64.b64encode(bytes.fromhex(sums[f"tunnel-client-{target}-linux-{arch}.zip"])).decode()
            text = (root / "devenv.nix").read_text()
            text, count = re.subn(rf'(arch = "{arch}";\s+hash = )"[^"]+"', rf'\1"sha256-{digest}"', text)
            if count != 1:
                sys.exit(f"devenv.nix: no hash of tunnel-client for {arch}")
            (root / "devenv.nix").write_text(text)
        replace(["devenv.nix"], "tunnel-client", version, target[1:])
    return changes, fixes, still


# ── What needs more than a changed version ───────────────────────────────────


def manual(root):
    """Newer versions that an agent moves with the steps in the skill, one at a time."""
    found = []

    def report(kind, old, new):
        if new:
            found.append({"kind": kind, "from": old, "to": new})

    version = json.loads((root / "assets/package.json").read_text())["devDependencies"]["impeccable"]
    report("impeccable", version, newest(npm_releases("impeccable"), version))
    version = re.search(r'pname = "accent-cli";\s+version = "([\d.]+)"', (root / "devenv.nix").read_text())[1]
    report("accent-cli", version, newest(npm_releases("accent-cli"), version))

    # What Cargo.toml does not allow: a new major version, or anything newer than an exact pin.
    crates = dict(cargo_lock((root / "native/script/Cargo.lock").read_text()))
    section = (root / "native/script/Cargo.toml").read_text().split("[dependencies]")[1].split("\n[")[0]
    for name in re.findall(r"^([\w-]+)\s*=", section, re.M):
        report(f"crate {name}", crates[name], newest(crate_releases(name), crates[name]))

    old_enough = f"{NOW - datetime.timedelta(hours=COOLDOWN_HOURS):%Y-%m-%dT%H:%M:%SZ}"
    locked = json.loads((root / "devenv.lock").read_text())["nodes"]["devenv"]["locked"]
    for commit in github(f"repos/cachix/devenv/commits?path=src/modules&until={old_enough}&per_page=1"):
        moved = datetime.datetime.fromisoformat(commit["commit"]["committer"]["date"]).timestamp()
        # It moves almost daily; a week between moves is enough for a development tool.
        if moved - locked["lastModified"] >= COOLDOWN_HOURS * 3600:
            report("devenv", locked["rev"], commit["sha"])

    containerfile = (root / "deployment/Containerfile.gotenberg").read_text()
    pinned = re.search(r"GOOGLE_FONTS_COMMIT=([0-9a-f]{40})", containerfile)[1]
    since = github(f"repos/google/fonts/commits/{pinned}")["commit"]["committer"]["date"]
    commits = []
    for family in sorted(set(re.findall(r"\$fonts/(\w+)/", containerfile))):
        query = f"path=ofl/{family}&since={since}&until={old_enough}&per_page=1"
        commits += [(c["commit"]["committer"]["date"], c["sha"]) for c in github(f"repos/google/fonts/commits?{query}")]
    report("google-fonts", pinned, max((c for c in commits if c[1] != pinned), default=(None, None))[1])

    locked = json.loads((root / "devenv.lock").read_text())["nodes"]["nixpkgs"]["locked"]
    query = "https://prometheus.nixos.org/api/v1/query_range?query=channel_revision%7Bchannel%3D%22nixos-unstable%22%7D"
    start = NOW - datetime.timedelta(days=30)
    series = fetch(f"{query}&start={start:%Y-%m-%dT%H:%M:%SZ}&end={NOW:%Y-%m-%dT%H:%M:%SZ}&step=6h")["data"]["result"]
    published = {s["metric"]["revision"]: s["values"][0][0] for s in series}
    old_enough = {rev: at for rev, at in published.items() if NOW.timestamp() - at >= COOLDOWN_HOURS * 3600}
    revision = max(old_enough, key=old_enough.get, default=locked["rev"])
    # The channel moves every few days; a week between moves is enough for the toolchain.
    if revision != locked["rev"] and old_enough[revision] - locked["lastModified"] >= COOLDOWN_HOURS * 3600:
        report("nixpkgs", locked["rev"], revision)

    builder = re.search(r"hexpm/elixir:(\S+-alpine-)([\d.]+)@", (root / "deployment/Containerfile.app").read_text())
    paradedb = re.search(r"paradedb/paradedb:()([\d.]+)(-pg\d+)@", (root / "local/compose.yml").read_text())
    for repository, prefix, version, suffix in (("hexpm/elixir", *builder.groups(), ""), ("paradedb/paradedb", *paradedb.groups())):
        tags = docker_tags(repository, prefix + suffix)
        versions = {n[len(prefix) :].removesuffix(suffix): t["last_updated"] for n, t in tags.items() if n.startswith(prefix)}
        versions = {v: at for v, at in versions.items() if v[0].isdigit()}
        target = newest(versions, version)
        if repository == "paradedb/paradedb":
            # It is taken at night but prepared during the day before, so its age counts at 2:05.
            local = NOW.astimezone(ZoneInfo("Europe/Warsaw"))
            night = local.replace(hour=2, minute=5, second=0, microsecond=0)
            night += datetime.timedelta(days=night <= local)
            wait = (night - local).total_seconds() / 3600
            target = next(reversed(newer(versions, version, COOLDOWN_HOURS - wait)), None)
        # Each new ParadeDB stops production for minutes, so one that is soon replaced is skipped.
        if target and repository == "paradedb/paradedb":
            apart = age_hours(versions[version]) - age_hours(versions[target]) if version in versions else COOLDOWN_HOURS
            settled = target and age_hours(versions[target]) >= 2 * COOLDOWN_HOURS
            target = target if settled or apart >= PARADEDB_APART_HOURS else None
        report(repository, prefix + version + suffix, target and prefix + target + suffix)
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
        if age_hours(published) < minimum_age(name, new):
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

    waiting, tool_fixes, vulnerable_tools, pins, refused = [], [], [], [], []
    if URGENT:
        refused = take_urgent(root)
    else:
        waiting = [update_hex(root, vulnerable("mix.lock"))]
        waiting += [update_npm(root, d, vulnerable(f"{d}/package-lock.json")) for d in NPM_DIRS]
        copy_npm_pins(root)
        update_cargo(root, vulnerable("native/script/Cargo.lock"))
        tools, tool_fixes, vulnerable_tools = update_tools(root)
        pins = update_images(root) + update_actions(root) + tools
    open_after = advisories(root)
    sources = {"mix.lock": ("Hex", hex_available), "native/script/Cargo.lock": ("crates.io", crate_releases)}
    ripening = {
        entry
        for entry in open_after
        for ecosystem, releases in [sources.get(entry[0], ("npm", npm_releases))]
        if entry[3] in ripening_fixes(ecosystem, *entry[1:3], releases(entry[1]))
    }
    waiting += [f"{entry} waits for a fix to be {COOLDOWN_HOURS} hours old" for entry in sorted(listed(ripening))]
    changes, problems = lockfile_changes(root, before, {file: (root / file).read_text() for file in LOCKFILES})
    report = {
        "changes": sorted(changes, key=lambda c: (not c["direct"], c["kind"], c["name"])) + pins,
        "manual": [] if URGENT else manual(root),
        "fixes": sorted(listed(open_before) - listed(open_after)) + tool_fixes,
        "still_vulnerable": sorted(listed(open_after - ripening)) + vulnerable_tools,
        "waiting": [note for note in waiting if note],
        "problems": refused + problems,
    }
    json.dump(report, sys.stdout, indent=2)


main()
