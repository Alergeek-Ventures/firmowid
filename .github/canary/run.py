#!/usr/bin/env python3
"""usage: run.py <group>   (in a throwaway checkout, with this folder copied outside it)

Plants one defect at a time and runs the CI step that must refuse it, with the command read from the
workflow file, so a changed command is what gets tested. Each step first runs on a clean change: a
step that is red there cannot be judged. A step refuses a plant when it exits non-zero AND prints
the plant's marker.

Results: out/results.json, out/excerpt.txt and the output verdict (pass, fail, infra).
"""
import json, os, pathlib, re, shlex, shutil, subprocess, sys, time

HERE = pathlib.Path(__file__).resolve().parent
TREE = pathlib.Path.cwd()
TEMP = pathlib.Path(os.environ["RUNNER_TEMP"])
OUT = pathlib.Path(os.environ.get("CANARY_OUT", TREE.parent / "out"))
GROUPS = ("lint", "static", "test", "gettext", "dialyzer")  # each has its step in gate-canary.yml
ANSI = re.compile(r"\x1b\[[0-9;]*m")
WHO = {f"GIT_{r}_{k}": v for r in ("AUTHOR", "COMMITTER") for k, v in (("NAME", "gate canary"), ("EMAIL", "canary@example.invalid"))}


class Unjudged(Exception):
    pass


def sh(command, env=None, shell=("bash", "-e"), limit=1800):
    script = TEMP / "canary-step.sh"
    script.write_text(command)
    try:
        p = subprocess.run([*shell, str(script)], cwd=TREE, env={**os.environ, **WHO, **(env or {})}, stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8", errors="replace", timeout=limit)
    except subprocess.TimeoutExpired:
        raise Unjudged(f"no end after {limit} s")
    return p.returncode, ANSI.sub("", p.stdout)


def must(command):
    code, text = sh(command)
    if code:
        raise Unjudged(f"{command.splitlines()[0][:80]}: {text.strip()[-300:]}")
    return text.strip()


def load(path, cache={}):
    if path not in cache:
        if shutil.which("yq"):
            cache[path] = json.loads(subprocess.run(["yq", "-o=json", ".", path], cwd=TREE, check=True, capture_output=True).stdout)
        else:
            import yaml
            cache[path] = yaml.safe_load((TREE / path).read_text())
    return cache[path]


def find_step(path, job, name):
    if not (TREE / path).exists():
        return None
    document = load(path)
    steps = document["jobs"].get(job, {}).get("steps", []) if job else document["runs"]["steps"]
    return next((step for step in steps if step.get("name") == name), None)


def command_of(plant, name):
    """The step's own command, its shell and its environment."""
    step = find_step(plant["file"], plant.get("job"), name)
    if step is None:
        raise Unjudged(f"{plant['file']} has no step '{name}'")
    inputs = {k: str(v.get("default", "")) for k, v in (load(plant["file"]).get("inputs") or {}).items()}
    inputs.update(plant.get("inputs", {}))
    fill = lambda text: re.sub(r"\${{ *inputs\.([\w-]+) *}}", lambda m: inputs.get(m[1], m[0]), str(text))
    if step.get("uses", "").startswith("docker://"):
        image, args = step["uses"][len("docker://"):], shlex.split(fill(step["with"]["args"]))
        run = ["docker", "run", "--rm", "-v", f"{TREE}:/github/workspace", "-v", f"{TEMP}:/github/runner_temp", "-w", "/github/workspace",
               "-e", "GIT_CONFIG_COUNT=1", "-e", "GIT_CONFIG_KEY_0=safe.directory", "-e", "GIT_CONFIG_VALUE_0=*", image, *args]
        command = shlex.join(run)
    elif "run" in step:
        command = fill(step["run"])
    else:
        raise Unjudged(f"'{name}' runs an action, which this script cannot do")
    if plant.get("narrow"):
        old, new = plant["narrow"]
        if old not in command:
            raise Unjudged(f"the command of '{name}' no longer contains '{old}'")
        command = command.replace(old, new)
    command = command.rstrip() + plant.get("append", "")
    env = {k: fill(v) for k, v in (step.get("env") or {}).items() if k not in plant.get("env", {})}
    if "${{" in command + "".join(env.values()):
        raise Unjudged(f"'{name}' uses an expression this script does not know")
    shell = {"bash": ("bash", "--noprofile", "--norc", "-eo", "pipefail"), "sh": ("sh", "-e")}.get(step.get("shell"), ("bash", "-e"))
    return command, shell, env, step


def restore(base, files=()):
    must(f"git reset -q --hard {base} && git clean -fdq")
    for name in files:  # planted under an ignored folder such as deps/
        path = TREE / name
        if path.exists() and not must(f"git ls-files -- {shlex.quote(name)}"):
            path.unlink()


def put(plant):
    """Applies the plant and returns the files it touched."""
    files = []
    if "patch" in plant:
        patch = shlex.quote(str(HERE / "plants" / plant["patch"]))
        files = [line.split("\t")[2] for line in must(f"git apply --numstat {patch}").splitlines()]
        must(f"git apply {patch}")
    for edit in plant.get("edit", []):
        path = TREE / edit["file"]
        before = path.read_text()
        after = re.sub(edit["find"], edit["replace"], before, count=1)
        if after == before:
            raise Unjudged(f"the plant changes nothing in {edit['file']}")
        path.write_text(after)
        files.append(edit["file"])
    if "script" in plant:
        must(plant["script"])
    if "commit" in plant:
        must(f"git add -A && git commit -q --no-verify --allow-empty -m {shlex.quote(plant['commit'])}")
        if {"patch", "edit", "script"} & plant.keys() and must("git rev-parse 'HEAD^{tree}'") == must("git rev-parse 'HEAD~1^{tree}'"):
            raise Unjudged("the plant did not reach the commit: is its path ignored?")
    return files


def run_step(plant, base):
    values = {"@base": base, "@head": must("git rev-parse HEAD"), "@tree": must("git rev-parse 'HEAD^{tree}'")}
    fill = lambda text: re.sub(r"@(base|head|tree)\b", lambda m: values[m[0]], text)
    plant = {**plant, "inputs": {k: fill(v) for k, v in plant.get("inputs", {}).items()}}
    given = {k: fill(v) for k, v in plant.get("env", {}).items()}
    for name in plant.get("before", []):
        command, shell, env, _ = command_of({k: v for k, v in plant.items() if k not in ("narrow", "append")}, name)
        code, text = sh(command, {**env, **given}, shell)
        if code:
            raise Unjudged(f"'{name}', which runs before it, failed: {text.strip()[-300:]}")
    command, shell, env, step = command_of(plant, plant["step"])
    code, text = sh(command, {**env, **given}, shell, plant.get("limit", 1800))
    if step.get("continue-on-error"):
        code, text = 0, text + "\n(continue-on-error: the job stays green whatever this step says)"
    return code, text


def judge(plant, base, controls):
    files = []
    try:
        key = json.dumps([plant.get(k) for k in ("file", "job", "step", "narrow", "append")])
        if plant.get("control", True):
            if key not in controls:
                must("git commit -q --allow-empty --no-verify -m 'chore: plant nothing'")
                controls[key] = run_step(plant, base)
                restore(base)
            code, text = controls[key]
            if code:
                return "refuses-clean", f"exit {code} without a plant\n{text[-1500:]}"
        files = put(plant)
        code, text = run_step(plant, base)
    except Unjudged as reason:
        return "unjudged", str(reason)
    finally:
        restore(base, files)
    missing = [m for m in plant["markers"] if not re.search(m, text)]
    if code == 0:
        return "accepted", f"exit 0\n{text[-1200:]}"
    if missing:
        return "other-reason", f"exit {code}, but the log lacks {missing}\n{text[-1500:]}"
    return "refused", ""


def unplanted(manifest):
    """Jobs and steps that have neither a plant nor a reason to have none. A step counts when it runs a
    command, an action of this repository or a container; actions from elsewhere only set up."""
    named = {(p["file"], p.get("job"), n) for p in manifest["plants"] for n in [p["step"], *p.get("before", [])]}
    named |= {(e["file"], e.get("job"), n) for e in manifest["exempt"] for n in e.get("steps", [])}
    whole = {(e["file"], e["job"]) for e in manifest["exempt"] if "steps" not in e}
    found = [f"plant {p['id']}: no job runs the group '{p['group']}'" for p in manifest["plants"] if p["group"] not in GROUPS]
    for path, jobs in manifest["watched"].items():
        if not (TREE / path).exists():
            continue
        document = load(path)
        if jobs:
            found += [f"{path} {job}: the whole job" for job in document["jobs"] if job not in jobs and (path, job) not in whole]
        for job in jobs or [None]:
            steps = document["jobs"].get(job, {}).get("steps", []) if job else document["runs"]["steps"]
            found += [f"{path} {job or ''}: {s.get('name') or s.get('run', s.get('uses'))[:40]}" for s in steps
                      if ("run" in s or s["uses"].startswith(("./", "docker://"))) and (path, job, s.get("name")) not in named]
    return found


def main():
    group = sys.argv[1]
    manifest = json.loads((HERE / "plants.json").read_text())
    base = must("git rev-parse HEAD")
    if must("git status --porcelain"):
        sys.exit("run.py needs a clean checkout: it resets it")
    OUT.mkdir(parents=True, exist_ok=True)
    results, controls = [], {}
    for plant in manifest["plants"]:
        if plant["group"] != group:
            continue
        started = time.time()
        state, detail = judge(plant, base, controls)
        results.append({"id": plant["id"], "step": plant["step"], "state": state, "seconds": round(time.time() - started, 1), "detail": detail})
        print(f"{state:14} {results[-1]['seconds']:7.1f} s  {plant['id']}: {plant['step']}", flush=True)
        if state != "refused":
            print("    " + detail.replace("\n", "\n    "), flush=True)
    if group == "lint":
        for name in unplanted(manifest):
            results.append({"id": "inventory", "step": name, "state": "unplanted", "seconds": 0, "detail": "add a plant, or an exemption with its reason, to plants.json"})
            print(f"unplanted                {name}")
    bad = [r for r in results if r["state"] == "accepted"]
    unsure = [r for r in results if r["state"] not in ("accepted", "refused")]
    verdict = "fail" if bad else "infra" if unsure or not results else "pass"
    (OUT / "results.json").write_text(json.dumps(results, indent=1))
    (OUT / "excerpt.txt").write_text("".join(f"{r['state']}: {r['id']} ({r['step']})\n" for r in bad + unsure))
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a") as output:
            output.write(f"verdict={verdict}\n")
    print(f"verdict: {verdict}; " + ", ".join(f"{s} {sum(r['state'] == s for r in results)}" for s in sorted({r["state"] for r in results})))
    sys.exit(0 if verdict == "pass" else 1)


if __name__ == "__main__":
    main()
