#!/usr/bin/env python3
"""Gate for what two releases share besides the schema: jobs, stored values, tokens.

    release_contract_gate.py check <base> <head> [--serving REV] [--json FILE]
    release_contract_gate.py backtest <rev> [--tsv FILE] [--json FILE]

While a deploy runs, the release that serves and the new one work on one database and one job
table, and a rollback returns to the old one. scripts/migration_gate.py judges the schema; this
script compares the code of two revisions for the rest:

  worker_removed    a job worker, AshOban trigger or signal listener whose module or name is gone.
                    Oban fails such a job as "unknown worker", retries it like any error (about 17 s,
                    then 19 s later) and discards it at max_attempts, so a job with three attempts
                    is lost within a minute.
  queue_removed     a queue no node runs any more: its jobs stay "available" for ever, silently.
  queue_missing     a worker added or changed here uses a queue the configuration does not run.
  args_rejected     no perform clause of the new release accepts a job the serving release queues.
  args_unknown      the serving release has no perform clause for a job the new one queues.
  enqueued_early    a migration queues a job, due at once, for a worker the serving release lacks.
                    Migrations run while that release works the queues, so it takes the job, fails it as
                    "unknown worker" and uses up an attempt.
  value_removed     a value left the one_of (or Ash.Type.Enum) of a stored attribute.
  value_added       the serving release cannot read it (Ash.Type.Enum) or has no clause for it.
  token_changed     a salt, cookie name or cipher tag changed: what was signed before is refused.

Levels
  BREAK  work, sessions or rows of the serving release are lost or unreadable unless the change
         handles them (exit 1 unless allowed)
  RISK   depends on what is queued or stored; a person has to judge
  INFO   recorded; matters only after a rollback

A migration of the same change that rewrites the queued jobs or the stored rows lowers a BREAK.
Allow a finding with a line in a commit message of the change, with the reason:
    Release-gate: allow worker_removed MyApp.Workers.Sync -- no job queued or scheduled since <date>
Reads only git objects; nothing is compiled. Python 3.8+, standard library only.
"""
import argparse
import json
import os
import re
import subprocess
import sys

LEVELS = ["BREAK", "RISK", "INFO"]
MOD = r"[A-Z]\w*(?:\.[A-Z]\w*)*"


def git(*args, ok=(0,)):
    p = subprocess.run(["git", *args], capture_output=True, text=True, errors="replace")
    if p.returncode not in ok:
        raise RuntimeError("git %s: %s" % (" ".join(args), p.stderr.strip()[:300]))
    return p.stdout


class Blobs:
    """Reads many blobs through one git process."""

    def __init__(self):
        self.p = subprocess.Popen(["git", "cat-file", "--batch"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.seen = {}

    def get(self, rev, path):
        key = "%s:%s" % (rev, path)
        if key not in self.seen:
            self.p.stdin.write((key + "\n").encode())
            self.p.stdin.flush()
            head = self.p.stdout.readline().split()
            if len(head) < 3 or head[-1] == b"missing":
                self.seen[key] = ""
            else:
                self.seen[key] = self.p.stdout.read(int(head[2])).decode("utf-8", "replace")
                self.p.stdout.read(1)
        return self.seen[key]


BLOBS = None


# ---------------------------------------------------------------- reading Elixir source

def clean(src):
    """Blank out comments and heredocs, keep line numbers and ordinary strings."""
    out, i, n = [], 0, len(src)
    while i < n:
        c = src[i]
        if src.startswith('"""', i) or src.startswith("'''", i):
            j = src.find(src[i:i + 3], i + 3)
            j = n if j < 0 else j + 3
            out.append('""' + "\n" * src.count("\n", i, j))
            i = j
        elif c == '"':
            j = i + 1
            while j < n and src[j] != '"':
                j += 2 if src[j] == "\\" else 1
            out.append(src[i:j + 1])
            i = j + 1
        elif c == "?" and i + 1 < n and src[i + 1] in '"#\\' and (i == 0 or not (src[i - 1].isalnum() or src[i - 1] == "_")):
            out.append("0")
            i += 3 if src[i + 1] == "\\" else 2
        elif c == "#":
            j = src.find("\n", i)
            i = n if j < 0 else j
        else:
            out.append(c)
            i += 1
    return "".join(out)


def closing(text, start):
    """Index after the bracket that closes the one at text[start], skipping strings."""
    depth, i = 0, start
    while i < len(text):
        c = text[i]
        if c == '"':
            i += 1
            while i < len(text) and text[i] != '"':
                i += 2 if text[i] == "\\" else 1
        elif c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    return len(text)


def split_top(text):
    parts, last, i = [], 0, 0
    while i < len(text):
        if text[i] in "([{":
            i = closing(text, i)
            continue
        if text[i] == '"':
            i += 1
            while i < len(text) and text[i] != '"':
                i += 2 if text[i] == "\\" else 1
        elif text[i] == ",":
            parts.append(text[last:i])
            last = i + 1
        i += 1
    return [p.strip() for p in parts + [text[last:]] if p.strip()]


def line_of(text, pos):
    return text.count("\n", 0, pos) + 1


def option_text(src, pos):
    """The option list after "use X": up to the first line end outside brackets without a comma."""
    i = pos
    while i < len(src):
        if src[i] in "([{":
            i = closing(src, i)
            continue
        if src[i] == "\n" and src[pos:i].rstrip() and not src[pos:i].rstrip().endswith((",", ":")):
            break
        i += 1
    return src[pos:i]


def aliases(src):
    out = {}
    for m in re.finditer(r"^\s*alias (%s)(?:\.\{([^}]*)\})?(?:, as: (\w+))?" % MOD, src, re.M):
        if m[2]:
            for x in m[2].split(","):
                out[x.strip().split(".")[-1]] = m[1] + "." + x.strip()
        else:
            out[m[3] or m[1].split(".")[-1]] = m[1]
    return out


def resolve(name, table, module):
    if name == "__MODULE__":
        return module
    head, _, rest = name.partition(".")
    return table[head] + ("." + rest if rest else "") if head in table else name


def map_keys(text):
    """Keys of a %{"k" => v} pattern or map: {key: literal or None}."""
    keys = {}
    for part in split_top(text):
        m = re.match(r'(?:"(\w+)"\s*=>|(\w+):)\s*(.*)$', part, re.S)
        if m:
            lit = re.fullmatch(r'"([^"]*)"', m[3].strip())
            keys[m[1] or m[2]] = lit[1] if lit else None
    return keys


def perform_clauses(src):
    """For every perform/1 clause the args keys its head requires; {} accepts anything."""
    clauses = []
    for m in re.finditer(r"^\s*def perform\(", src, re.M):
        head = src[m.end() - 1:closing(src, m.end() - 1)]
        a = re.search(r"\bargs:\s*%\{", head)
        clauses.append(map_keys(head[a.end():closing(head, a.end() - 1) - 1]) if a else {})
    return clauses


def args_read(src):
    """Args keys the module reads outside the perform heads."""
    keys = set(re.findall(r'\bargs\["(\w+)"\]|Map\.(?:get|fetch!?)\(args, "(\w+)"', src) and
               [a or b for a, b in re.findall(r'\bargs\["(\w+)"\]|Map\.(?:get|fetch!?)\(args, "(\w+)"', src)])
    for m in re.finditer(r"^\s*%\{([^{}\n]*=>[^{}\n]*)\}\s*(?:when [^\n]*)?->", src, re.M):
        keys |= set(map_keys(m[1]))
    for m in re.finditer(r"^\s*defp? \w+[?!]?\(", src, re.M):
        head = src[m.end() - 1:closing(src, m.end() - 1)]
        for a in re.finditer(r"%\{", head):
            body = head[a.end():closing(head, a.end() - 1) - 1]
            if '"' in body and "=>" in body:
                keys |= {k for k in map_keys(body)}
    return keys


ATOMS = r":(\w+[?!]?)"


def atom_list(expr, src, others):
    """Values of a one_of expression, or None when it cannot be read."""
    expr = expr.strip()
    if expr.startswith("["):
        body = expr[1:closing(expr, 0) - 1]
        items = split_top(body)
        vals = [re.fullmatch(ATOMS, x) for x in items]
        return [v[1] for v in vals] if all(vals) else None
    m = re.match(r"~w[(\[]([^)\]]*)[)\]]a", expr)
    if m:
        return m[1].split()
    m = re.match(r"@(\w+)", expr)
    if m:
        d = re.search(r"^\s*@%s\s+(.*?)(?=^\s*(?:@|def|use|alias|end|$))" % m[1], src, re.S | re.M)
        return atom_list(d[1], src, others) if d and not d[1].strip().startswith("@" + m[1]) else None
    m = re.match(r"(%s)\.(\w+)\(\)" % MOD, expr)
    if m:
        other = others(resolve(m[1], aliases(src), ""))
        d = other and re.search(r"^\s*def %s(?:\(\))?(?:, do:|\s+do\b)\s*(.*?)(?=^\s*(?:@|def|end)|\Z)" % m[2], other, re.S | re.M)
        return atom_list(d[1], other, others) if d else None
    return None


SALT = re.compile(r'\b(signing_salt|encryption_salt)[:=]\s*"([^"]*)"|@(\w*salt)\s+"([^"]*)"|\btag:\s*"([^"]*)"')


def facts(path, src, others):
    """What one file declares that another release relies on."""
    f = dict(workers={}, listeners={}, signals={}, values={}, tokens={}, queues=None, crons=set())
    if path.endswith("_test.exs") or "/test/" in path or path.startswith("lib/mix/"):
        return f
    src = clean(src)
    if path == "config/config.exs":
        q = re.search(r"\bqueues:\s*\[", src)
        if q:
            body = src[q.end():closing(src, q.end() - 1) - 1]
            f["queues"] = {re.match(r"(\w+):", x)[1] for x in split_top(body) if re.match(r"\w+:", x)}
        table = aliases(src)
        f["crons"] = {resolve(m, table, "") for m in re.findall(r'\{"[^"]+",\s*(%s)' % MOD, src)}
    mod = re.search(r"^defmodule (%s) do" % MOD, src, re.M)
    module = mod[1] if mod else path
    table = aliases(src)
    for m in re.finditer(r"^\s*use Oban\.Worker\b,?", src, re.M):
        opts = option_text(src, m.end())
        q, n = re.search(r"\bqueue: :(\w+)", opts), re.search(r"\bmax_attempts: (\d+)", opts)
        f["workers"][module] = dict(file=path, line=line_of(src, m.start()), kind="worker", queue=q[1] if q else "default",
                                    max_attempts=int(n[1]) if n else 20, clauses=perform_clauses(src), reads=sorted(args_read(src)),
                                    ahead=bool(re.search(r"\bschedule(_in|d_at):|\{:snooze,", src)))
    for m in re.finditer(r"^\s*(worker|scheduler)_module_name\(?\s*(%s)" % MOD, src, re.M):
        start = max(src.rfind("trigger :", 0, m.start()), src.rfind("schedule :", 0, m.start()), 0)
        end = src.find("\n      end", m.start())
        block = src[start:end if end > 0 else len(src)]
        q, n = re.search(r"\bqueue\(?\s*:(\w+)", block), re.search(r"\bmax_attempts\(?\s*(\d+)", block)
        f["workers"][resolve(m[2], table, module)] = dict(
            file=path, line=line_of(src, m.start()), kind="scheduler" if m[1] == "scheduler" else "trigger", queue=q[1] if q else None,
            max_attempts=1 if m[1] == "scheduler" else (int(n[1]) if n else 1), clauses=[], reads=[], ahead=False)
    for m in re.finditer(r"^\s*on :(\w+), :(\w+),", src, re.M):
        if "AshOban.Signals" not in option_text(src, m.end()):
            continue
        f["listeners"]["%s.%s" % (module, m[2])] = dict(file=path, line=line_of(src, m.start()), signal=m[1])
    for m in re.finditer(r"^\s*signal :(\w+) do\n(.*?)^\s*end\n", src, re.S | re.M):
        f["signals"]["%s.%s" % (module, m[1])] = dict(file=path, line=line_of(src, m.start()), args=sorted(re.findall(r"argument :(\w+)", m[2])))
    stored = re.search(r'^\s*table\(?\s*"(\w+)"', src, re.M)
    embedded = "data_layer: :embedded" in src
    if stored or embedded:
        for m in re.finditer(r"^( +)attribute\(?\s*:(\w+), (?::atom|\{:array, :atom\})(.*?)(?=^\s*(?:attribute|timestamps|end\s*$|Resource\.|create_timestamp|update_timestamp|uuid)|\Z)", src, re.S | re.M):
            tail = m[3]
            o = re.search(r"\bone_of:\s*", tail)
            if o:
                vals = atom_list(tail[o.end():], src, others)
                f["values"]["%s.%s" % (stored[1] if stored else module, m[2])] = dict(
                    file=path, line=line_of(src, m.start()), values=vals, strict=False, table=stored[1] if stored else None)
    e = re.search(r"^\s*use Ash\.Type\.Enum,\s*values:\s*", src, re.M)
    if e:
        rest = src[e.end():].lstrip()
        body = rest[1:closing(rest, 0) - 1] if rest.startswith("[") else ""
        vals = [re.match(r":?(\w+)", x)[1] for x in split_top(body) if re.match(r":?\w+", x)] or atom_list(rest, src, others)
        f["values"][module] = dict(file=path, line=line_of(src, e.start()), values=vals, strict=True, table=None)
    if path.startswith(("lib/", "config/config", "config/prod", "config/runtime")):
        for m in SALT.finditer(src):
            name = m[1] or (m[3] and "@" + m[3]) or "cipher tag"
            f["tokens"].setdefault((module if path.startswith("lib/") else "config", name), []).append((path, line_of(src, m.start()), m[2] or m[4] or m[5]))
        for m in re.finditer(r'\bstore: :cookie,[^\]]*?\bkey: "([^"]+)"', src, re.S):
            f["tokens"].setdefault((module, "session cookie name"), []).append((path, line_of(src, m.start()), m[1]))
    return f


def relevant(path):
    return (path.startswith("lib/") and path.endswith(".ex")) or path in ("config/config.exs", "config/prod.exs", "config/runtime.exs")


def collect(rev, paths):
    def others(module):
        # A module's file is found by its last segment, among the paths Elixir's convention gives.
        name = re.sub(r"(?<=[a-z0-9])(?=[A-Z])", "_", module.split(".")[-1]).lower()
        for p in tree(rev).get(name + ".ex", ()):
            src = clean(BLOBS.get(rev, p))
            if re.search(r"^defmodule %s do" % re.escape(module), src, re.M):
                return src
        return None

    total = dict(workers={}, listeners={}, signals={}, values={}, tokens={}, queues=None, crons=set())
    for p in paths:
        src = BLOBS.get(rev, p)
        if not src:
            continue
        f = facts(p, src, others)
        for k in ("workers", "listeners", "signals", "values"):
            total[k].update(f[k])
        for k, v in f["tokens"].items():
            total["tokens"].setdefault(k, []).extend(v)
        total["crons"] |= f["crons"]
        if f["queues"] is not None:
            total["queues"] = f["queues"]
    return total


TREES = {}


def tree(rev):
    if rev not in TREES:
        TREES.clear()
        TREES[rev] = {}
        for p in git("ls-tree", "-r", "--name-only", rev, "--", "lib").split("\n"):
            TREES[rev].setdefault(p.rsplit("/", 1)[-1], []).append(p)
    return TREES[rev]


# ---------------------------------------------------------------- judging

def accepts(clause, job):
    """Does a perform head accept a job that another head describes? A literal must be equal."""
    return all(k in job and (v is None or job[k] is None or job[k] == v) for k, v in clause.items())


def head_text(c):
    return "%%{%s}" % ", ".join('"%s"%s' % (k, ' => "%s"' % v if v else "") for k, v in sorted(c.items()))


def migrations_text(base, head):
    """Up side of every migration the change adds or edits."""
    out = []
    for l in git("diff", "--name-status", "-M50%", base, head, "--", "priv/repo/migrations/").split("\n"):
        c = l.split("\t")
        if len(c) > 1 and c[0] != "D" and c[-1].endswith(".exs"):
            out.append(re.split(r"^  def down\b", BLOBS.get(head, c[-1]), flags=re.M)[0])
    return "\n".join(out)


CRON_FILES = {"config/config.exs", "lib/firmowid/oban.ex"}


def queued_by(base, name):
    """"nothing" when no other file under lib/ or config/ names the module (a migration queued it), "cron", or "code"."""
    short = name.split(".")[-1]
    out = git("grep", "-l", "-w", "-F", "-e", short, base, "--", "lib", "config", ok=(0, 1))
    files = [l.split(":", 1)[1] for l in out.split("\n") if l and not l.endswith("_test.exs")]
    if len(files) <= 1:
        return "nothing"
    return "cron" if len(files) == 2 and CRON_FILES & set(files) else "code"


def compare(base, head):
    base, head = (git("rev-parse", r + "^{commit}").strip() for r in (base, head))
    old_paths, new_paths = set(), set()
    for l in git("diff", "--name-status", "-M50%", base, head, "--", "lib", "config").split("\n"):
        c = l.split("\t")
        if len(c) < 2:
            continue
        if c[0] != "A" and relevant(c[1]):
            old_paths.add(c[1])
        if c[0] != "D" and relevant(c[-1]):
            new_paths.add(c[-1])
    if not old_paths and not new_paths:
        return []
    old, new = collect(base, sorted(old_paths)), collect(head, sorted(new_paths))
    mig = migrations_text(base, head)
    rewrites_jobs = bool(re.search(r"\b(UPDATE|DELETE\s+FROM)\s+(\w+\.)?oban_jobs\b", mig, re.I))
    res = []

    def add(level, kind, name, fact, text, advice=None):
        res.append(dict(level=level, kind=kind, name=name, file=fact["file"], line=fact["line"], text=text, advice=advice))

    def config_queues(rev, facts_):
        if facts_["queues"] is not None:
            return facts_["queues"]
        f = facts("config/config.exs", BLOBS.get(rev, "config/config.exs"), lambda m: None)
        return f["queues"]

    # (a) workers
    moved = []
    gone = sorted(set(old["workers"]) - set(new["workers"]))
    for w in gone:
        o = old["workers"][w]
        short = w.split(".")[-1]
        if o["kind"] == "scheduler":
            add("INFO", "worker_removed", w, o, "scheduler %s is gone; the serving release may still queue it once, and nothing is lost: it only looks for work." % w)
            continue
        renamed = next((n for n in new["workers"] if n not in old["workers"] and n.split(".")[-1] == short), None)
        handled = rewrites_jobs and (w in mig or short in mig or re.search(r"regexp_replace\(worker", mig))
        tries = o["max_attempts"]
        fate = "is discarded at its first attempt" if tries == 1 else "is discarded after %d attempts%s" % (tries, ", within a minute" if tries <= 3 else "")
        window = "the serving release keeps queuing it until it is stopped, and jobs already queued%s wait in the table" % (" or scheduled ahead" if o["ahead"] else "")
        source = queued_by(base, w) if o["kind"] == "worker" else "trigger"
        if source == "nothing":
            add("RISK", "worker_removed", w, o, "one-off worker %s is gone (no other file queues it). A job of it that has not completed %s." % (w, fate),
                "Check in production that its jobs are completed, and that no migration on main still queues it.")
        elif handled and renamed:
            moved.append((w, o))
        elif handled:
            add("RISK", "worker_removed", w, o, "%s is gone and a migration of this change rewrites the queued jobs. The migration runs before the serving release stops: a job that release queues afterwards %s." % (w, fate),
                "Keep a module with the old name that calls the new worker for one more deploy.")
        elif source == "cron":
            add("RISK", "worker_removed", w, o, "%s, queued only by cron, is gone%s: a job queued shortly before or during the rollout, or still retrying, fails as \"unknown worker\" and %s." % (w, " (renamed to %s)" % renamed if renamed else "", fate),
                "Harmless when the next run does the same work; otherwise keep the module for one more deploy.")
        elif o["kind"] == "trigger":
            add("RISK", "worker_removed", w, o, "the worker of an AshOban trigger, %s, is gone: %s; each %s. A trigger with a cron finds its rows again under a new name; one without a cron does not." % (w, window, fate),
                "Keep the old worker_module_name when the trigger only moves.")
        else:
            add("BREAK", "worker_removed", w, o, "%s is gone%s: %s. The new release fails each with \"unknown worker\" and it %s." % (w, " (renamed to %s)" % renamed if renamed else "", window, fate),
                "Deploy 1 = stop queuing it, keep the module (after a rename: a module with the old name that delegates to the new one). Deploy 2, when no job of it is available, scheduled or retryable = remove the module.")
    if moved:
        w, o = moved[0]
        add("RISK", "worker_removed", w if len(moved) == 1 else "%s+%d" % (w, len(moved) - 1), o,
            "%d worker(s) get a new name and a migration of this change rewrites the queued jobs. The migration runs before the serving release stops: that release fails the rewritten jobs as \"unknown worker\", and the new release fails what the serving one queues afterwards." % len(moved),
            "Keep modules with the old names that call the new ones for one more deploy, and rewrite the jobs in that deploy.")
    # jobs a migration queues or renames for a worker the serving release does not have
    for stmt in re.findall(r"(?:INSERT\s+INTO|UPDATE)\s+(?:\w+\.)?oban_jobs\b.*?(?:\"\"\"|\Z)", mig, re.S | re.I):
        if re.search(r"\binterval\b", stmt, re.I) and re.match("INSERT", stmt, re.I):
            continue
        target = stmt if re.match("INSERT", stmt, re.I) else re.split(r"\bWHERE\b", stmt)[0]
        for w in sorted(set(re.findall(r"'(%s)'" % MOD, target)) & set(new["workers"]) - set(old["workers"])):
            n = new["workers"][w]
            if any(r["kind"] == "enqueued_early" and r["name"] == w for r in res):
                continue
            add("BREAK" if n["max_attempts"] == 1 else "RISK", "enqueued_early", w, n,
                "a migration queues %s without a delay. It runs while the serving release still works the queues; that release has no such worker, so it can take the job and use up one of its %d attempt(s)." % (w, n["max_attempts"]),
                "Insert the job as 'scheduled' with scheduled_at = now() + interval '5 minutes'.")
    for l in sorted(set(old["listeners"]) - set(new["listeners"])):
        o = old["listeners"][l]
        handled = rewrites_jobs and "args" in mig
        add("RISK" if handled else "BREAK", "worker_removed", l, o, "signal listener %s is gone: a queued signal names its resource and listener in the job's args, and the new release answers \"There is no listener\" until the attempts are used up." % l,
            "Keep the listener for one more deploy, or rewrite the args of the queued jobs in a migration.")
    for s in sorted(set(old["signals"]) & set(new["signals"])):
        o, n = old["signals"][s], new["signals"][s]
        if o["args"] != n["args"]:
            add("RISK", "args_rejected", s, n, "signal %s changes its arguments (%s -> %s); queued signals keep the old payload." % (s, ", ".join(o["args"]), ", ".join(n["args"])),
                "Add an upgrader to the listener's delivery (AshOban.Signals.Upgrader).")
    # queues
    oq, nq = old["queues"], new["queues"]
    if oq is not None and nq is not None:
        for q in sorted(oq - nq):
            handled = rewrites_jobs and re.search(r"queue\s*(=|IN)", mig)
            add("RISK" if handled else "BREAK", "queue_removed", q, dict(file="config/config.exs", line=1),
                "queue %s is no longer run: jobs waiting in it stay \"available\" for ever, without an error, and are never pruned." % q,
                "Keep the queue for one more deploy after the last worker left it, or move its jobs in a migration.")
    queues = None
    for w, n in sorted(new["workers"].items()):
        if n["queue"] and (w not in old["workers"] or old["workers"][w]["queue"] != n["queue"] or (oq is not None and nq is not None and oq != nq)):
            queues = queues if queues is not None else config_queues(head, new)
            if queues and n["queue"] not in queues:
                add("BREAK", "queue_missing", w, n, "%s uses queue %s, which config/config.exs does not run: its jobs would never start, without an error." % (w, n["queue"]),
                    "Add the queue to the Oban configuration.")
    # (b) args
    for w in sorted(set(old["workers"]) & set(new["workers"])):
        o, n = old["workers"][w], new["workers"][w]
        if o["kind"] != "worker" or n["kind"] != "worker" or not o["clauses"] or not n["clauses"]:
            continue
        kind = "args_rejected"
        for c in o["clauses"]:
            optional = {k: None for k in o["reads"]}
            if not any(accepts(h, c) for h in n["clauses"]):
                soft = any(accepts(h, {**optional, **c}) for h in n["clauses"])
                need = sorted({k for h in n["clauses"] for k in h} - set(c))
                level = "RISK" if soft or rewrites_jobs else "BREAK"
                add(level, kind, w, n, "%s: no perform clause accepts a job the serving release queues, %s%s: FunctionClauseError on every attempt, then the job is discarded." % (
                    w, head_text(c), " (now required: %s)" % ", ".join(need) if need else ""),
                    "Read the new key with args[\"key\"] and handle nil, or keep a clause for the old shape until the queued jobs are done.")
        for c in n["clauses"]:
            if not any(accepts(h, {**{k: None for k in n["reads"]}, **c}) for h in o["clauses"]):
                add("RISK", "args_unknown", w, n, "%s: a job with %s does not match any perform clause of the serving release, which takes jobs from the same queue until it is stopped (and again after a rollback); it has %d attempt(s)." % (
                    w, head_text(c), n["max_attempts"]),
                    "Accept the new shape one deploy before queuing it, or use a new worker in a new queue: the serving release never takes jobs from a queue it does not run.")
        new_reads = sorted(set(n["reads"]) - set(o["reads"]) - {k for c in o["clauses"] for k in c})
        if new_reads and not any(r["kind"] == "args_rejected" and r["name"] == w for r in res):
            add("INFO", "args_read", w, n, "%s now reads %s from its args; a job queued by the serving release has none of them." % (w, ", ".join(new_reads)))
    for w in sorted(set(new["workers"]) - set(old["workers"])):
        n = new["workers"][w]
        prev = config_queues(base, old)
        if n["kind"] == "worker" and prev and n["queue"] in prev and n["max_attempts"] <= 3 and queued_by(head, w) != "nothing":
            add("INFO", "worker_added", w, n, "%s is new and uses queue %s, which the serving release also runs: during the rollout it can take the job, fail with \"unknown worker\" and use up attempts (%d)." % (w, n["queue"], n["max_attempts"]))
    # (c) stored values
    for a in sorted(set(old["values"]) & set(new["values"])):
        o, n = old["values"][a], new["values"][a]
        if o["values"] is None or n["values"] is None:
            continue
        lost, more = [v for v in o["values"] if v not in n["values"]], [v for v in n["values"] if v not in o["values"]]
        column = a.split(".")[-1]
        touched = o["table"] and re.search(r"\b(UPDATE|DELETE\s+FROM)\s+(\w+\.)?\"?%s\b" % o["table"], mig, re.I) and re.search(r"\b%s\b" % column, mig)
        if lost:
            how = "every query that returns such a row fails (Ash.Type.Enum cannot load it)" if o["strict"] else "the row still loads while the atom exists somewhere in the release and fails to load when it does not, and code without a clause for it raises"
            if touched:
                add("RISK", "value_removed", a, n, "%s no longer allows %s, and a migration of this change rewrites the rows. The serving release can still write the value after that migration ran." % (a, ", ".join(lost)),
                    "Rewrite again in the next deploy, or add a check constraint there.")
            else:
                add("BREAK", "value_removed", a, n, "%s no longer allows %s, and no migration of this change rewrites rows that hold it: %s." % (a, ", ".join(lost), how),
                    "Deploy 1 = stop writing the value, keep it readable. Deploy 2 = migrate the rows and remove it. If no row holds it, say so in the allow line.")
        if more:
            add("INFO", "value_added", a, n, "%s allows %s; %s." % (a, ", ".join(more), "the serving release cannot load a row with it, during the rollout and after a rollback" if o["strict"] else "after a rollback the previous release may have no atom or no clause for it"))
    # (d) tokens
    for k in sorted(set(old["tokens"]) | set(new["tokens"])):
        before, after = old["tokens"].get(k, []), new["tokens"].get(k, [])
        lost = sorted({v for _, _, v in before} - {v for _, _, v in after})
        module, name = k
        if not before and after and name == "encryption_salt" and module in {m for m, _ in old["tokens"]}:
            p, l, v = after[0]
            add("BREAK", "token_changed", "%s.%s" % k, dict(file=p, line=l), "%s gains an encryption salt: cookies written before are refused, so everyone is signed out once, and again after a rollback." % module,
                "Accept it in the allow line, or read the old cookie for one more release.")
        elif lost:
            moved = any(v in {x for _, _, x in vs} for vs in new["tokens"].values() for v in lost)
            if moved:
                continue
            p, l, v = after[0] if after else before[0]
            what = {"signing_salt": "every session or LiveView token signed with it", "encryption_salt": "every encrypted cookie", "session cookie name": "every session", "cipher tag": "every encrypted column and job argument"}.get(name, "every link and token signed with it, also in e-mails already sent,")
            add("BREAK", "token_changed", "%s.%s" % k, dict(file=p, line=l), "%s %s in %s: %s is refused by the new release, and by the serving one after a rollback." % (name, "changed" if after else "is gone", module, what),
                "Verify with the old salt as a fallback until the tokens signed with it have expired.")
    return res


def allowed(base, head):
    res = []
    for m in re.finditer(r"^\s*Release-gate:\s*allow\s+(\w+)\s+(\S+)\s*(?:--|:|—)\s*(\S.*)$", git("log", "--format=%B", "%s..%s" % (base, head)), re.M):
        res.append((m[1], m[2]))
    return res


def check(base, head):
    findings = compare(base, head)
    if any(f["level"] != "INFO" for f in findings):
        ok = allowed(base, head)
        for f in findings:
            if (f["kind"], f["name"]) in ok:
                f["allowed"] = True
    return sorted(findings, key=lambda f: (LEVELS.index(f["level"]), f["file"], f["line"]))


def render(findings, base, head):
    gha = os.environ.get("GITHUB_ACTIONS") == "true"
    count = {l: sum(1 for f in findings if f["level"] == l and not f.get("allowed")) for l in LEVELS}
    short = [git("rev-parse", "--short=9", r).strip() for r in (base, head)]
    lines = ["release contract gate: %s -> %s; %s" % (short[0], short[1], ", ".join("%d %s" % (count[l], l) for l in LEVELS))]
    for f in findings:
        tag = f["level"] + (" (allowed)" if f.get("allowed") else "")
        lines.append("  %-5s %s %s\n        %s:%d  %s" % (tag, f["kind"], f["name"], f["file"], f["line"], f["text"]))
        if f["advice"] and not f.get("allowed"):
            lines.append("        -> " + f["advice"])
        if gha and not f.get("allowed") and f["level"] in ("BREAK", "RISK"):
            print("::%s file=%s,line=%d,title=%s::%s %s" % ("error" if f["level"] == "BREAK" else "warning", f["file"], f["line"], f["kind"], f["text"], f["advice"] or ""))
    return "\n".join(lines), count["BREAK"]


def units(rev):
    """Merge units: commits of one rebase-merged pull request share their committer time."""
    res = []
    for e in git("log", "--first-parent", "--reverse", "--format=%H%x09%ct%x09%cI%x09%s", rev).strip().split("\n"):
        h, ct, when, subject = e.split("\t", 3)
        if res and res[-1]["ct"] == ct:
            res[-1]["commits"].append(h)
        else:
            res.append(dict(ct=ct, when=when, commits=[h], subject=subject))
    return res


def main():
    global BLOBS
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("check")
    c.add_argument("base")
    c.add_argument("head")
    c.add_argument("--serving", help="compare with this revision instead of <base>")
    c.add_argument("--json")
    b = sub.add_parser("backtest")
    b.add_argument("rev")
    b.add_argument("--since", default="")
    b.add_argument("--tsv")
    b.add_argument("--json")
    a = ap.parse_args()
    BLOBS = Blobs()
    if a.cmd == "check":
        base = a.serving or a.base
        findings = check(base, a.head)
        text, blocking = render(findings, base, a.head)
        print(text)
        if a.json:
            json.dump(findings, open(a.json, "w"), indent=1)
        if blocking:
            print("\nSplit the change as shown or, when nothing is queued or stored any more, say so in a commit message of the change:\n  Release-gate: allow <kind> <name> -- <what was checked, and when>")
        sys.exit(1 if blocking else 0)
    rows, full, seen = [], [], 0
    for u in units(a.rev):
        first, h = u["commits"][0], u["commits"][-1]
        if u["when"] < a.since or not git("rev-list", "--parents", "-n", "1", first).split()[1:]:
            continue
        seen += 1
        BLOBS.seen.clear()
        fs = check(first + "^", h)
        if not fs:
            continue
        rows.append([h[:9], u["when"][:16], str(len(u["commits"])), *[str(sum(1 for f in fs if f["level"] == l)) for l in LEVELS],
                     " ".join("%s:%s:%s" % (f["level"], f["kind"], f["name"]) for f in fs), u["subject"][:90]])
        full.append(dict(commit=h, base=first + "^", commits=len(u["commits"]), date=u["when"], subject=u["subject"], findings=fs))
    text = "\n".join("\t".join(r) for r in [["unit_head", "date", "commits", *LEVELS, "findings", "subject"]] + rows) + "\n"
    open(a.tsv, "w").write(text) if a.tsv else sys.stdout.write(text)
    if a.json:
        json.dump(full, open(a.json, "w"), indent=1)
    print("merge units: %d; with a finding: %d; with a BREAK: %d; with a RISK: %d" % (
        seen, len(rows), sum(1 for r in rows if r[3] != "0"), sum(1 for r in rows if r[4] != "0")), file=sys.stderr)


if __name__ == "__main__":
    main()
