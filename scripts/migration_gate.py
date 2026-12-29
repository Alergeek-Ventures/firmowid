#!/usr/bin/env python3
"""Rolling-deploy gate for database migrations.

    migration_gate.py check <base> <head> [--serving REV]... [--json FILE]
    migration_gate.py files <base> <migration file>...
    migration_gate.py backtest <rev> [--tsv FILE] [--json FILE]

Production applies migrations while the new container boots, and the previous release keeps
serving (web requests and background jobs) on the new schema until it is stopped; a rollback
returns to that release for good. So every migration that <head> adds since <base> is read
operation by operation (only its "up"), and each operation is judged against the code of the
serving revision: <base>, or every --serving given instead (the tip of the branch the change
merges into, the release production runs right now).

Levels
  BREAK  the serving release fails on the new schema for sure when it touches the table
         (exit 1 unless allowed)
  RISK   the serving release fails on some paths or rows; a person has to judge
  DATA   the outcome depends on rows that exist; an empty CI database cannot show it
  INFO   recorded, harmless to the serving release

Locks. A migration can be compatible with the serving release and still stop it: an index built
without CONCURRENTLY, a type change or a volatile default (both rewrite the table) and an UPDATE
or DELETE of many rows hold a lock for as long as they read or rewrite the table, and CI's empty
database cannot show how long that is. On the tables that are large in production (LARGE) each
of these is a RISK (kinds lock_*), with the form that does not block printed under it. On a table
of any size so are text <-> citext on an indexed column, REINDEX INDEX (it does not name its
table) and a network call written in the migration file. They never fail the check. Validating a
CHECK, a foreign key or NOT NULL is left out on purpose: it took half a second on five million
rows.

"Still used" is decided from the serving revision itself, not guessed: the newest Ash resource
snapshot of the table (priv/resource_snapshots) lists the columns every read of the resource
selects, and the table counts as mapped only while a file under lib/ declares it.

Allow a finding on purpose with a comment in the migration file, with a reason:
    # migration-gate: allow drop_column organizations.legacy_flag -- no reader since <commit>
The kind, table and column must be the ones of the finding (the gate prints the line to paste
under every BREAK) and the reason must stand on the same line.

What the gate cannot know: which release production runs. It takes the tip of the branch the
change merges into as the serving release; while that tip is still being deployed, production
serves an older one. It reads the up direction with regular expressions, not with Elixir: a
statement it cannot read that removes, drops or renames something is reported as a RISK.

Reads only git objects; nothing is compiled. Python 3.8+, standard library only.
"""
import argparse
import functools
import json
import os
import re
import subprocess
import sys
import time

MIG = "priv/repo/migrations/"
SNAP = "priv/resource_snapshots/repo/"
LEVELS = ["BREAK", "RISK", "DATA", "INFO"]
NOW = time.time()  # the moment the change is judged: wall clock, or the merge time in a backtest


def git(*args, ok=(0,)):
    # Paths come back unquoted (a migration may have a non-ASCII name), and bytes that are not
    # UTF-8 are replaced instead of raising: the check is required, it must not fall over.
    p = subprocess.run(["git", "-c", "core.quotePath=false", *args], capture_output=True, encoding="utf-8", errors="replace")
    if p.returncode not in ok:
        raise RuntimeError("git %s: %s" % (" ".join(args), p.stderr.strip()[:300]))
    return p.stdout


# ---------------------------------------------------------------- reading a migration file

def strip_literals(src):
    """Replace string literals by placeholders and drop comments.

    Returns (code, strings). A literal becomes "\x02<n>\x02"; every newline inside a literal
    becomes \x01 after the placeholder so that line numbers can still be counted.
    """
    out, strings, i, n = [], [], 0, len(src)

    def emit(body, end):
        strings.append(body)
        out.append('"\x02%d\x02"' % (len(strings) - 1))
        out.append("\x01" * src.count("\n", i, end))

    while i < n:
        c = src[i]
        if c == "#":
            j = src.find("\n", i)
            i = n if j < 0 else j
            continue
        sig = 0
        if c == "~" and i + 1 < n and src[i + 1].isalpha():
            sig = 2
        k = i + sig
        if src.startswith('"""', k) or src.startswith("'''", k):
            q = src[k:k + 3]
            j = src.find(q, k + 3)
            j = n if j < 0 else j
            emit(src[k + 3:j], j + 3)
            i = j + 3
            continue
        if sig or c == '"':
            d = src[k] if k < n else '"'
            close = {"(": ")", "[": "]", "{": "}", "<": ">"}.get(d, d)
            raw = sig and src[i + 1].isupper()
            j, depth = k + 1, 0
            while j < n:
                ch = src[j]
                if ch == "\\" and not raw:
                    j += 2
                    continue
                if not raw and src.startswith("#{", j):
                    depth += 1
                    j += 2
                    continue
                if depth and ch == "}":
                    depth -= 1
                elif not depth and ch == close:
                    break
                j += 1
            emit(src[k + 1:j], j + 1)
            i = j + 1
            while sig and i < n and src[i].isalpha():
                i += 1
            continue
        if c == "?" and i + 1 < n and (i == 0 or not (src[i - 1].isalnum() or src[i - 1] in "_)]")):
            out.append("0")
            i += 3 if src[i + 1] == "\\" else 2
            continue
        out.append(c)
        i += 1
    return "".join(out), strings


def statements(code, first_line=1):
    """Logical statements (continuation lines joined) with their first line number."""
    res, cur, cur_line, depth, line = [], "", None, 0, first_line
    for phys in code.split("\n"):
        text = phys.replace("\x01", "").strip()
        nxt = line + 1 + phys.count("\x01")
        if text:
            joins = cur and (depth > 0 or cur.rstrip().endswith((",", "=", "|>", "<>", "++", "->")) and False)
            if cur and (depth > 0 or re.search(r"(,|=|\|>|<>|\+\+|&&|\|\||\band|\bor)$", cur) or re.match(r"(\|>|<>|\+\+|&&|\|\|)", text)):
                cur += " " + text
            else:
                if cur:
                    res.append((cur_line, cur))
                cur, cur_line = text, line
            depth += sum(text.count(o) for o in "([{") - sum(text.count(o) for o in ")]}")
            depth = max(depth, 0)
        line = nxt
    if cur:
        res.append((cur_line, cur))
    return res


ATTR_SKIP = ("moduledoc", "doc", "disable_ddl_transaction", "disable_migration_lock")
NO_BODY = "no up or change function found in this file"


def up_parts(src):
    """Source of the up direction: the body of up (or change) plus the private helpers it calls.

    Returns (parts, extra, found): parts are (first line, body), extra the heredoc module
    attributes the bodies use, found is False when the file has no up or change body.
    """
    # An attribute that holds one plain literal (@table :accounts, @sql "ALTER ...") stands for it.
    simple = {}
    for m in re.finditer(r'^[ \t]*@(\w+)[ \t]+(:\w+|"(?:[^"\\\n]|\\.)*")[ \t]*$', src, re.M):
        if m[1] not in ATTR_SKIP:
            simple[m[1]] = m[2]
    funs = {}
    for m in re.finditer(r"^([ \t]*)(defp?) (\w+[?!]?)(\([^\n]*\))? do\n(.*?)^\1end[ \t]*$", src, re.S | re.M):
        funs.setdefault(m[3], []).append((src.count("\n", 0, m.start(5)) + 1, m[5]))
    for m in re.finditer(r"^([ \t]*)(defp?) (\w+[?!]?)(\([^\n]*\))?,[ \t]*do:[ \t]*(.*?)(?=^[ \t]*(?:defp?|defdelegate|defmodule|end|@\w+)\b|\Z)", src, re.S | re.M):
        funs.setdefault(m[3], []).append((src.count("\n", 0, m.start(5)) + 1, m[5]))
    parts = list(funs.get("up", []) or funs.get("change", []))
    found = bool(parts)
    # Helpers are looked for in the code only: a name in a comment or a string is not a call.
    seen, queue = set(), [strip_literals(b)[0] for _, b in parts]
    while queue:
        body = queue.pop()
        for name in funs:
            if name not in ("up", "down", "change") and name not in seen and re.search(r"(?<![\w.:@])%s\b(?!:)" % re.escape(name), body):
                seen.add(name)
                parts += funs[name]
                queue += [strip_literals(b)[0] for _, b in funs[name]]
    attrs = {}
    for m in re.finditer(r'^[ \t]*@(\w+) (?:~[sS])?"""\n(.*?)"""', src, re.S | re.M):
        attrs[m[1]] = m[2]
    extra = [a for name, a in attrs.items() if name not in ATTR_SKIP and any(("@" + name) in b for _, b in parts)]
    parts = [(line, re.sub(r"@(\w+)\b", lambda q: simple.get(q[1], q[0]), body)) for line, body in parts]
    return parts, extra, found


def balanced(text, start):
    """Index after the bracket that closes the one at text[start]."""
    depth = 0
    for j in range(start, len(text)):
        if text[j] in "([{":
            depth += 1
        elif text[j] in ")]}":
            depth -= 1
            if depth == 0:
                return j + 1
    return len(text)


def split_args(text):
    args, depth, cur = [], 0, ""
    for ch in text:
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        if ch == "," and depth == 0:
            args.append(cur.strip())
            cur = ""
        else:
            cur += ch
    if cur.strip():
        args.append(cur.strip())
    return args


def split_code_args(text):
    """split_args for code: fn ... end and do ... end stay in one argument."""
    args, depth, last = [], 0, 0
    for m in re.finditer(r"[(\[{]|[)\]}]|,|\b(?:fn|do)\b(?!:)|(?<![:.\w])end\b(?!:)", text):
        tok = m[0]
        if tok in ("(", "[", "{", "fn", "do"):
            depth += 1
        elif tok != ",":
            depth -= 1
        elif depth == 0:
            args.append(text[last:m.start()].strip())
            last = m.end()
    return args + ([text[last:].strip()] if text[last:].strip() else [])


def opts(args):
    d = {}
    for a in args:
        m = re.match(r"(\w+): (.*)$", a, re.S)
        if m:
            d[m[1]] = m[2].strip()
    return d


SQL_RULES = [
    ("drop_table", r"\bDROP\s+TABLE\s+(?:IF\s+EXISTS\s+)?(?:\w+\.)?\"?(\w+)\"?"),
    ("unique_index", r"\bCREATE\s+UNIQUE\s+INDEX\s+(?:CONCURRENTLY\s+)?(?:IF\s+NOT\s+EXISTS\s+)?(?:\"?\w+\"?\s+)?ON\s+(?:ONLY\s+)?(?:\w+\.)?\"?(\w+)\"?"),
    ("update", r"\bUPDATE\s+(?:ONLY\s+)?(?:\w+\.)?\"?(\w+)\"?(?:\s+(?:AS\s+)?\w+)?\s+SET\b"),
    ("delete", r"\bDELETE\s+FROM\s+(?:ONLY\s+)?(?:\w+\.)?\"?(\w+)\"?"),
    ("insert", r"\bINSERT\s+INTO\s+(?:\w+\.)?\"?(\w+)\"?"),
    ("truncate", r"\bTRUNCATE\s+(?:TABLE\s+)?(?:\w+\.)?\"?(\w+)\"?"),
    ("trigger", r"\bCREATE\s+(?:OR\s+REPLACE\s+)?(?:CONSTRAINT\s+)?TRIGGER\s+\"?\w+\"?[^;]*?\bON\s+(?:\w+\.)?\"?(\w+)\"?"),
]
ALTER = r"\bALTER\s+TABLE\s+(?:IF\s+EXISTS\s+)?(?:ONLY\s+)?(?:\w+\.)?\"?(\w+)\"?([^;]*)"
ALTER_RULES = [
    # COLUMN is optional in SQL; what follows DROP must then not be another kind of object.
    ("drop_column", r"\bDROP\s+(?:COLUMN\s+)?(?:IF\s+EXISTS\s+)?(?!(?:COLUMN|CONSTRAINT|DEFAULT|NOT|IDENTITY|EXPRESSION|IF)\b)\"?(\w+)\"?"),
    ("drop_default", r"\bALTER\s+(?:COLUMN\s+)?\"?(\w+)\"?\s+DROP\s+DEFAULT\b"),
    ("rename_column", r"\bRENAME\s+(?:COLUMN\s+)?\"?(\w+)\"?\s+TO\s+\"?(\w+)\"?"),
    ("rename_table", r"\bRENAME\s+TO\s+\"?(\w+)\"?"),
    ("type", r"\bALTER\s+(?:COLUMN\s+)?\"?(\w+)\"?\s+(?:SET\s+DATA\s+)?TYPE\s+([\w\[\]]+)"),
    ("set_not_null", r"\bALTER\s+(?:COLUMN\s+)?\"?(\w+)\"?\s+SET\s+NOT\s+NULL"),
    ("constraint", r"\bADD\s+CONSTRAINT\s+\"?(\w+)\"?\s+(CHECK|UNIQUE|EXCLUDE|FOREIGN\s+KEY|PRIMARY\s+KEY)"),
    ("add_column", r"\bADD\s+(?:COLUMN\s+(?:IF\s+NOT\s+EXISTS\s+)?|(?!(?:COLUMN|CONSTRAINT|PRIMARY|UNIQUE|CHECK|FOREIGN|EXCLUDE|GENERATED)\b))\"?(\w+)\"?([^,;]*)"),
]


SQL_INDEX = r"\bCREATE\s+(?:UNIQUE\s+)?INDEX\s+(CONCURRENTLY\s+)?(?:IF\s+NOT\s+EXISTS\s+)?(?:\"?\w+\"?\s+)?ON\s+(?:ONLY\s+)?(?:\w+\.)?\"?(\w+)\"?"
# A default PostgreSQL has to compute for every existing row, which rewrites the table.
VOLATILE = r"\b(?:gen_random_uuid|uuid_generate_v\w+|uuidv\d|random|nextval|clock_timestamp|timeofday)\s*\("
REINDEX = r"\bREINDEX\s+(?:\([^)]*\)\s*)?(TABLE|INDEX)\s+(?:CONCURRENTLY\s+)?(?:\w+\.)?\"?(\w+)\"?"
INDEX_COLUMNS = re.compile(r"\s*(?:USING\s+\w+\s*)?\(([^()]*)\)([^;]*)", re.I | re.S)


def sql_ops(sql, line):
    sql = re.sub(r"--[^\n]*", " ", sql)
    ops = []
    I = re.I | re.S
    for kind, rx in SQL_RULES:
        for m in re.finditer(rx, sql, I):
            op = dict(op=kind, table=m[1].lower(), line=line + sql.count("\n", 0, m.start()), via="sql")
            if kind == "unique_index":
                # The columns decide whether an upsert of the serving release still finds an index.
                cm = INDEX_COLUMNS.match(sql, m.end())
                if cm and cm[1].strip():
                    op.update(columns=[x.split()[0].strip('"').lower() for x in cm[1].split(",") if x.split()], where=bool(re.search(r"\bWHERE\b", cm[2], I)))
            ops.append(op)
    for m in re.finditer(SQL_INDEX, sql, I):
        if not m[1]:
            ops.append(dict(op="sql_index", table=m[2].lower(), line=line + sql.count("\n", 0, m.start()), via="sql"))
    for m in re.finditer(REINDEX, sql, I):
        if not re.search(r"\bCONCURRENTLY\b", m[0], I):
            of_table = m[1].upper() == "TABLE"
            ops.append(dict(op="reindex", table=m[2].lower() if of_table else "", index=None if of_table else m[2], line=line + sql.count("\n", 0, m.start()), via="sql"))
    for m in re.finditer(ALTER, sql, I):
        table, rest, at = m[1].lower(), m[2], line + sql.count("\n", 0, m.start())
        for kind, rx in ALTER_RULES:
            for s in re.finditer(rx, rest, I):
                if kind == "rename_table" and re.match(r"\s*RENAME\s+(COLUMN|CONSTRAINT)\b", rest[s.start():], I):
                    continue
                if kind == "rename_column" and (s[1].upper() in ("TO", "CONSTRAINT") or re.match(r"RENAME\s+CONSTRAINT", rest[s.start():], I)):
                    continue
                op = dict(op=kind, table=table, line=at, via="sql")
                if kind in ("drop_column", "set_not_null", "drop_default"):
                    op["column"] = s[1].lower()
                elif kind == "rename_column":
                    op.update(column=s[1].lower(), to=s[2].lower())
                elif kind == "rename_table":
                    op["to"] = s[1].lower()
                elif kind == "type":
                    op.update(column=s[1].lower(), type=s[2].lower())
                elif kind == "constraint":
                    op.update(name=s[1], what=s[2].lower(), not_valid=bool(re.search(r"NOT\s+VALID", rest, I)),
                              using_index=bool(re.match(r"\s+USING\s+INDEX\b", rest[s.end():], I)))
                elif kind == "add_column":
                    op.update(op="add", column=s[1].lower(), null_false=bool(re.search(r"NOT\s+NULL", s[2], I)), default=bool(re.search(r"\bDEFAULT\b|GENERATED", s[2], I)), type="sql", volatile=bool(re.search(VOLATILE, s[2], I)))
                ops.append(op)
    if re.search(r"\boban_jobs\b", sql, I) and re.search(r"\b(INSERT\s+INTO|UPDATE)\b", sql, I):
        ops.append(dict(op="job", table="oban_jobs", line=line, via="sql"))
    return ops


def sql_unread(sql, found):
    """True when the text drops or renames a table or column and the rules above did not read it."""
    t = re.sub(r"--[^\n]*", " ", sql)
    t = re.sub(r"\bALTER\s+(?:INDEX|TYPE|SEQUENCE|VIEW|MATERIALIZED\s+VIEW|FUNCTION|TRIGGER|POLICY|EXTENSION|SCHEMA|ROLE|DATABASE|PUBLICATION)\b[^;]*", " ", t, flags=re.I)
    hits = len(re.findall(r"\bDROP\s+(?:TABLE|COLUMN)\b|\bALTER\s+TABLE\b[^;]*?\bRENAME\b(?!\s+CONSTRAINT)", t, re.I | re.S))
    return hits > sum(1 for o in found if o["op"] in ("drop_column", "drop_table", "rename_column", "rename_table"))


def norm_type(t):
    """Type as the snapshots write it: text, uuid, ["array", "text"], ..."""
    t = t.strip()
    m = re.match(r"\{:array, (.+)\}$", t)
    if m:
        return ["array", norm_type(m[1])]
    if t.startswith("references("):
        m = re.search(r"\btype: :(\w+)", t)
        return m[1] if m else "ref"
    return t.lstrip(":")


def parse_migration(src):
    """Operations of the up direction, plus statements the parser did not recognise."""
    parts, extra, found = up_parts(src)
    ops, unknown, created = [], [], set()
    if not found:
        unknown.append((1, NO_BODY))

    def read_sql(text, line):
        got = sql_ops(text, line)
        if sql_unread(text, got):
            unknown.append((line, "SQL that drops or renames, not read: " + " ".join(text.split())[:110]))
        return got

    for first, body in parts:
        code, strings = strip_literals(body)
        stack = []
        string_line = {}
        skip, joined = set(), []
        ids = lambda text: {int(x) for x in re.findall("\x02(\\d+)\x02", text)}
        for line, st in statements(code, first):
            for n in ids(st):
                string_line[n] = line
            # Text that is printed or raised is not executed.
            if re.match(r"(IO\.|Logger\.|Mix\.|raise\b|dbg\()", st):
                skip |= ids(st)
            # execute(up, down): the second argument is the way back, but only when the first is
            # complete by itself (a text, a name, a closed fn ... end). Anything else is read.
            em = re.search(r"\bexecute\b\s*\(?", st)
            if em:
                inner = st[em.end() - 1:balanced(st, em.end() - 1)][1:-1] if st[em.end() - 1] == "(" else st[em.end():]
                args = split_code_args(inner)
                if len(args) > 1 and re.fullmatch('"\x02\\d+\x02"|@?\\w+|fn\\b.*\\bend', args[0], re.S):
                    for arg in args[1:]:
                        skip |= ids(arg)
            # "ALTER TABLE x " <> "DROP COLUMN y" is one text.
            for cm in re.finditer('"\x02\\d+\x02"(?:\\s*<>\\s*"\x02\\d+\x02")+', st):
                order = [int(x) for x in re.findall("\x02(\\d+)\x02", cm[0])]
                if not skip & set(order):
                    joined.append((line, "".join(strings[n] for n in order)))
                skip |= set(order)
            opens = len(re.findall(r"\bdo\b(?!:)|\bfn\b", st))
            closes = len(re.findall(r"(?<![:.\w])end\b(?!:)", st))
            ctx = next((c for c in reversed(stack) if c[0] != "other"), None)
            head = re.sub(r"\s+do$", "", st)
            # A string that is a plain name ("accounts") reads like the atom.
            head = re.sub('"\x02(\\d+)\x02"', lambda q: ":" + strings[int(q[1])] if re.fullmatch(r"\w+", strings[int(q[1])]) else q[0], head)
            pushed = None
            m = re.match(r"(create|create_if_not_exists|alter) table\(:(\w+)", head)
            if not m and re.match(r"(create|create_if_not_exists|alter) table\b", head):
                # The table is a variable or an interpolated string: nothing inside can be judged.
                pushed = ("unread", None)
                unknown.append((line, st))
            elif m:
                kind = "alter" if m[1] == "alter" else "create"
                pushed = (kind, m[2])
                if kind == "alter" and not st.endswith(" do"):
                    # alter table(:x), do: remove(:y) and other one-statement forms are not read.
                    unknown.append((line, st))
                if kind == "create":
                    created.add(m[2])
                    ops.append(dict(op="create_table", table=m[2], line=line))
            elif ctx and re.match(r"(add|add_if_not_exists|remove|remove_if_exists|modify|timestamps)\b", head):
                kind, table = ctx
                m = re.match(r"(\w+)[ (]+:(\w+)(?:, )?(.*?)\)?$", head, re.S)
                if kind == "unread":
                    unknown.append((line, st))
                elif not m:
                    if not head.startswith("timestamps"):
                        unknown.append((line, st))
                elif kind == "create":
                    pass
                else:
                    verb, col, rest = m[1], m[2], split_args(m[3])
                    o = opts(rest)
                    typ = rest[0] if rest and not re.match(r"\w+: ", rest[0]) else None
                    if verb.startswith("add"):
                        ops.append(dict(op="add", table=table, column=col, line=line, type=norm_type(typ or "?"),
                                        null_false=o.get("null") == "false", default="default" in o and o["default"] != "nil",
                                        volatile=bool(re.search(VOLATILE, re.sub("\x02(\\d+)\x02", lambda q: strings[int(q[1])], o.get("default", "")), re.I)),
                                        references=bool(typ and typ.startswith("references("))))
                    elif verb.startswith("remove"):
                        ops.append(dict(op="drop_column", table=table, column=col, line=line))
                    else:
                        ops.append(dict(op="modify", table=table, column=col, line=line, type=norm_type(typ or "?"),
                                        null=o.get("null"), default=o.get("default"), references=bool(typ and typ.startswith("references("))))
            else:
                recognised = False
                m = re.match(r"rename\(? ?table\(:(\w+)[^)]*\), :(\w+), to: :(\w+)", head)
                if m:
                    ops.append(dict(op="rename_column", table=m[1], column=m[2], to=m[3], line=line))
                    recognised = True
                m = re.match(r"rename\(? ?table\(:(\w+)[^)]*\), to: table\(:(\w+)", head)
                if m:
                    ops.append(dict(op="rename_table", table=m[1], to=m[2], line=line))
                    recognised = True
                m = re.match(r"(drop|drop_if_exists)\(? ?table\(:(\w+)", head)
                if m:
                    ops.append(dict(op="drop_table", table=m[2], line=line))
                    recognised = True
                m = re.match(r"(drop|drop_if_exists)\(? ?constraint\(\s*:(\w+), (.*)", head, re.S)
                if m:
                    ops.append(dict(op="drop_constraint", table=m[2], line=line))
                    recognised = True
                m = re.match(r"(drop|drop_if_exists|create|create_if_not_exists)\(? ?(unique_index|index)\(\s*:(\w+), (.*)", head, re.S)
                if m:
                    cols = re.findall(r":(\w+)", m[4][:balanced(m[4], 0)]) if m[4].startswith("[") else []
                    name = re.search(r"name: (?::(\w+)|\"\x02(\d+)\x02\")", m[4])
                    name = (name[1] or strings[int(name[2])]) if name else None
                    verb = "drop" if m[1].startswith("drop") else "create"
                    ops.append(dict(op="%s_%s" % (verb, m[2]), table=m[3], columns=cols, name=name, line=line,
                                    concurrently="concurrently: true" in m[4], where="where:" in m[4]))
                    recognised = True
                m = re.match(r"(create|create_if_not_exists)\(? ?constraint\(\s*:(\w+), (?::(\w+)|\"\x02(\d+)\x02\")(.*)", head, re.S)
                if m:
                    what = "exclude" if "exclude:" in m[5] else "check"
                    ops.append(dict(op="constraint", table=m[2], name=m[3] or strings[int(m[4])], what=what, line=line,
                                    not_valid="validate: false" in m[5]))
                    recognised = True
                net = None if re.match(r"(alias|import|require)\b", st) else re.search(r"(?:\b(?:Req|Finch|HTTPoison|Tesla|Mint|ExAws|\w*S3\w*)|:httpc|:hackney)\.(?!presign)\w+", st)
                if net:
                    ops.append(dict(op="network", table="", what=net[0], line=line))
                    recognised = True
                if re.search(r"\bOban\.(insert|insert!|insert_all)\b|\.new\(.*\)\s*\|>\s*(Oban|repo\(\))\.insert|Oban\.Job\b", st):
                    ops.append(dict(op="job", table="oban_jobs", line=line))
                    recognised = True
                if re.match(r"(execute|flush|repo\(\)|import |alias |require |:ok$|nil$|end\b|else$|if |unless |for |case |cond |with |raise |\w+ = |\|> |Enum\.|\w+ ->|\{:\w+, |%\{|Logger\.|IO\.)", head) or re.search(r"\bexecute\(?|repo\(\)", head):
                    recognised = True
                if not recognised and not (ctx and ctx[0] == "create"):
                    called = re.match(r"(\w+[?!]?)\(", head)
                    if not called or re.match(r"(drop|drop_if_exists|rename|remove|remove_if_exists|alter|modify)\b", head):
                        unknown.append((line, st))
            net = opens - closes
            if net > 0:
                stack.append(pushed or ("other", None))
                stack += [("other", None)] * (net - 1)
            elif net < 0:
                del stack[net:]
        for idx, s in enumerate(strings):
            if idx not in skip and re.search(r"\b(ALTER|UPDATE|DELETE|INSERT|DROP|CREATE|TRUNCATE|REINDEX)\b", s, re.I):
                ops += read_sql(s, string_line.get(idx, first))
        for line, s in joined:
            ops += read_sql(s, line)
    for s in extra:
        ops += read_sql(s, 1)
    for o in ops:
        o["new_table"] = o["table"] in created and o["op"] != "create_table"
    ops.sort(key=lambda o: o["line"])
    return ops, unknown, created


# ---------------------------------------------------------------- what a revision's code uses

@functools.lru_cache(maxsize=None)
def snapshot_index(rev):
    out = {}
    for p in git("ls-tree", "-r", "--name-only", rev, "--", SNAP).split("\n"):
        m = re.fullmatch(re.escape(SNAP) + r"(.+)/(\d{14})(_dev)?\.json", p)
        if m:
            out[m[1]] = max(out.get(m[1], ""), p)
    return out


@functools.lru_cache(maxsize=None)
def snapshot(rev, table):
    path = snapshot_index(rev).get(table)
    if not path:
        return None
    s = json.loads(git("show", "%s:%s" % (rev, path)))
    s["columns"] = {a["source"]: a for a in s["attributes"]}
    return s


@functools.lru_cache(maxsize=None)
def table_index(rev):
    """table -> files under lib/ that declare it (an Ash postgres block or an Ecto schema)."""
    out = git("grep", "-n", "-E", r'^\s*(table\(?\s*"\w+"\)?\s*$|schema\(?\s*"\w+")', rev, "--", "lib", ok=(0, 1))
    index = {}
    for l in out.split("\n"):
        parts = l.split(":", 3)
        if len(parts) == 4 and not parts[1].endswith("_test.exs"):
            index.setdefault(re.search(r'"(\w+)"', parts[3])[1], []).append(parts[1])
    return index


@functools.lru_cache(maxsize=None)
def resource_files(rev, table):
    files = tuple(table_index(rev).get(table, ()))
    s = None if files else snapshot(rev, table)
    if s and not s.get("drop_table_opted_out"):
        # A resource that picks its table at run time (a polymorphic one) has no table "x" line,
        # but its file names the table as a string and the snapshot lists the columns. Only a
        # file that is a resource counts, not every file that holds the word. A snapshot that
        # the generator marked drop_table_opted_out belongs to a removed resource whose table
        # waits for its drop in the second deploy: nothing maps it.
        out = git("grep", "-l", "-F", "--all-match", "-e", '"%s"' % table, "-e", "AshPostgres", rev, "--", "lib", ok=(0, 1))
        files = tuple(l.split(":", 1)[1] for l in out.split("\n") if ":" in l and not l.endswith("_test.exs"))
    return files


def age(ct):
    d = max(0, int(NOW) - int(ct))
    return "%d min" % (d // 60) if d < 7200 else "%d h" % (d // 3600) if d < 172800 else "%d days" % (d // 86400)


@functools.lru_cache(maxsize=None)
def unmapped_since(rev, table, column):
    """(short sha, committer time) of the commit that added the first snapshot without the column."""
    files = sorted(l for l in git("ls-tree", "-r", "--name-only", rev, "--", SNAP + table + "/").split("\n") if l.endswith(".json"))
    for i in range(len(files) - 1, max(len(files) - 41, -1), -1):
        try:
            has = any(a.get("source") == column for a in json.loads(git("show", "%s:%s" % (rev, files[i]))).get("attributes", []))
        except (ValueError, RuntimeError):
            return None
        if has:
            if i + 1 >= len(files):
                return None
            out = git("log", "-1", "--diff-filter=A", "--format=%h%x09%ct", rev, "--", files[i + 1]).strip().split("\t")
            return (out[0], int(out[1])) if len(out) == 2 else None
    return None


@functools.lru_cache(maxsize=None)
def undeclared_since(rev, table):
    """(short sha, committer time) of the commit that last removed the table's declaration under lib/, within 60 days."""
    since = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(NOW - 60 * 86400))
    out = git("log", "-1", "--since=" + since, "--format=%h%x09%ct", "-S", 'table "%s"' % table, rev, "--", "lib").strip().split("\t")
    return (out[0], int(out[1])) if len(out) == 2 else None


LIVE = "The gate cannot see what is deployed: make sure the deploy of %s is live before this merges, or the release that still maps it meets the drop."


@functools.lru_cache(maxsize=None)
def source_maps(rev, table, column):
    """Without a snapshot (an Ecto schema): does the declaring file name the column as a field?"""
    stem = column[:-3] if column.endswith("_id") else column
    rx = r"\b(field|attribute|belongs_to)\(?\s*:(%s|%s)\b|source: :%s\b" % (re.escape(column), re.escape(stem), re.escape(column))
    return any(re.search(rx, git("show", "%s:%s" % (rev, f))) for f in resource_files(rev, table))


@functools.lru_cache(maxsize=None)
def raw_mentions(rev, table, column):
    """Lines of hand-written SQL (fragments, queries) at the revision that name the column."""
    out = git("grep", "-n", "-w", "-F", "-e", column, rev, "--", "lib", ok=(0, 1))
    hits = [l for l in out.split("\n") if re.search(r"fragment\(|\bSELECT\b|\bWHERE\b|\bFROM\b|Repo\.query|~S", l) and not l.split(":", 2)[1].endswith("_test.exs")]
    return len(hits)


@functools.lru_cache(maxsize=None)
def upsert_users(rev, table):
    files = resource_files(rev, table)
    if not files:
        return 0
    out = git("grep", "-c", "-E", r"upsert\?|upsert_identity", rev, "--", *files, ok=(0, 1))
    return sum(int(l.rsplit(":", 1)[1]) for l in out.split("\n") if l)


def family(t):
    if isinstance(t, list):
        return "array of " + family(t[1])
    for fam, names in (("text", "text citext string varchar binary"), ("integer", "integer bigint smallint int id serial bigserial"),
                       ("number", "decimal numeric float double money_with_currency"), ("time", "utc_datetime utc_datetime_usec naive_datetime naive_datetime_usec timestamp timestamptz"),
                       ("map", "map jsonb json")):
        if t in names.split():
            return fam
    return t


# ---------------------------------------------------------------- judging

ADVICE = {
    "drop_column": "Split: deploy 1 = this change with the remove line taken out of the migration (keep the regenerated snapshot, so the generator stays quiet); deploy 2, after deploy 1 is live = a hand-written migration that removes the column.",
    "drop_table": "Split: deploy 1 = remove the resource and every use, keep the table (take the drop out of the migration); deploy 2, after deploy 1 is live = the drop.",
    "rename_column": "Do not rename in place. Either keep the column and point the attribute at it (source: :old_name), or: deploy 1 = add the new column, write both, backfill; deploy 2 = read the new one; deploy 3 = remove the old one.",
    "rename_table": "Do not rename in place: deploy 1 = new table (or a view under the old name) and code that uses the new name; deploy 2 = remove the old name.",
    "add_not_null": "Split: deploy 1 = add the column with a database default (or nullable) so that inserts of the serving release pass, and backfill; deploy 2 = drop the default / set NOT NULL.",
    "type": "Split: deploy 1 = add a column of the new type, write both, backfill; deploy 2 = read the new one; deploy 3 = remove the old one.",
    "set_not_null": "Split: deploy 1 = code that always writes the value, plus the backfill; deploy 2 = NOT NULL.",
    "upsert_index": "Split: deploy 1 = add the new unique index beside the old one and move the upsert to the new identity; deploy 2 = drop the old index.",
}


# ---------------------------------------------------------------- locks and duration

# The tables with the most rows in production. An operation that reads or rewrites every row is a
# RISK only here; everywhere else it takes milliseconds. Refresh the list when the data grows:
#   SELECT relname FROM pg_stat_user_tables WHERE n_live_tup >= 5000 ORDER BY n_live_tup DESC
LARGE = {"oban_jobs", "transactions", "sessions", "sales_invoice_items", "blobs", "cost_invoices", "analysis_entry_categories"}
EMPTY_CI = " CI's database is empty and cannot show how long that takes on production's rows; the migration runs while the new container starts and the serving release waits behind the lock."
ADVICE.update({
    "lock_index": "Build it without blocking writes. Ash: custom_indexes do index [...], concurrently: true end, or for an identity mix ash.codegen <name> --concurrent-indexes; the generator then writes a separate migration with @disable_ddl_transaction true and @disable_migration_lock true. By hand: create index(:t, [...], concurrently: true) in a file of its own with those two attributes. A unique or primary key constraint: build the unique index concurrently first, then ADD CONSTRAINT ... USING INDEX. REINDEX: REINDEX INDEX CONCURRENTLY, in such a file too. An EXCLUDE constraint has no such form: add it outside working hours.",
    "lock_rewrite": "A type: do not change it in place; deploy 1 = add a column of the new type (its index built concurrently), write both, fill the existing rows in an Oban job; deploy 2 = read the new one; deploy 3 = remove the old one. A default: add the column nullable and without it (instant), set the default in a second statement (ALTER TABLE t ALTER COLUMN c SET DEFAULT ..., which applies to new rows only) and fill the existing rows in an Oban job; NOT NULL comes one deploy later.",
    "lock_backfill": "Change the rows in an Oban job after the deploy, in batches. When the new release needs them changed before it starts, or they are few, keep one UPDATE or DELETE and give it a migration file of its own, after the file with the schema change: each file is one transaction, so the rows are not changed under the ALTER TABLE lock.",
    "lock_network": "Do the work in an Oban job that the migration enqueues (AGENTS.md, Background jobs across a deploy): a job can be retried and holds no lock between rows.",
})


REWRITE = "the table and its indexes are rewritten under ACCESS EXCLUSIVE, reads and writes wait (measured: about 1 s per 100 thousand rows)."


@functools.lru_cache(maxsize=None)
def indexed(rev, table, column):
    """Does the column have an index?

    The newest snapshot knows only the indexes Ash manages, so the migrations are read for the
    others. An index that a later migration dropped still counts: the finding is a warning.
    """
    s = snapshot(rev, table)
    if not s or column not in s["columns"]:
        return False
    a = s["columns"][column]
    name = lambda k: k["value"] if isinstance(k, dict) else k
    groups = [i.get("keys", []) for i in s.get("identities", [])] + [i.get("fields", []) for i in s.get("custom_indexes", [])]
    if a.get("primary_key?") or (a.get("references") or {}).get("index?") or any(column in re.findall(r"\w+", str(name(k))) for g in groups for k in g):
        return True
    made = r"\b(?:unique_)?index\(\s*[:\"]%s\"?,\s*(?=\[)|\bINDEX\s[^;()]*?\bON\s+(?:ONLY\s+)?(?:\w+\.)?\\?\"?%s\b\\?\"?\s*(?:USING\s+\w+\s*)?(?=\()" % (table, table)
    for path in git("grep", "-l", "-w", "-F", "-e", table, rev, "--", MIG, ok=(0, 1)).splitlines():
        text = git("show", path)
        if any(re.search(r"\b%s\b" % re.escape(column), text[m.end():balanced(text, m.end())]) for m in re.finditer(made, text, re.I)):
            return True
    return False


def locks(op, serving, in_change_tables):
    """Findings for an operation the serving release survives, but which holds a lock while it reads or rewrites a large table."""
    t, c, kind = op["table"], op.get("column"), op["op"]
    out = []

    def add(kind, text):
        out.append(dict(level="RISK", kind=kind, table=t or None, column=c, line=op["line"], text=text + EMPTY_CI, advice=ADVICE[kind]))

    if kind == "network":
        add("lock_network", "the migration calls the network (%s): it runs before the new release answers its health check, inside a transaction that keeps every lock it took until the last request returns, and a slow or failing service fails the deploy." % op["what"])
    if kind == "reindex" and not t:
        add("lock_index", "index %s is rebuilt without CONCURRENTLY: every insert, update and delete on its table waits until the build ends, and so do reads that would use the index (measured: about 1 s per million rows)." % op["index"])
    if op.get("new_table") or t in in_change_tables:
        return out
    if kind in ("type", "modify"):
        s = snapshot(serving[0], t)
        a = s and s["columns"].get(c)
        old, new = a and a["type"], op["type"]
        # A modify states the type also when only NULL or the default changes.
        if new in ("?", "ref") or (kind == "modify" and old in (None, new)):
            return out
        if (old, new) in (("text", "citext"), ("citext", "text")):
            # The two are stored alike, so the table stays; an index sorts them differently.
            if indexed(serving[0], t, c):
                add("lock_rewrite", "%s.%s changes type from %s to %s and has an index: PostgreSQL rebuilds every index on the column under ACCESS EXCLUSIVE, reads and writes of %s wait until it ends (measured: 0.4 to 0.7 s for one index on 132 thousand rows)." % (t, c, old, new, t))
        elif t in LARGE:
            add("lock_rewrite", "%s.%s changes type%s to %s: unless PostgreSQL can keep the stored values (varchar to text, a longer length limit), %s" % (t, c, " from %s" % old if old else "", new, REWRITE))
        return out
    if t not in LARGE:
        return out

    if kind == "sql_index" or (kind in ("create_index", "create_unique_index") and not op.get("concurrently")):
        add("lock_index", "index on %s is built without CONCURRENTLY: every insert, update and delete on %s waits until the build ends (SHARE lock; measured: about 1 s per million rows)." % (t, t))
    elif kind == "reindex":
        add("lock_index", "the indexes of %s are rebuilt without CONCURRENTLY: every insert, update and delete on %s waits until the build ends, and so do reads that would use them (measured: about 1 s per million rows and index)." % (t, t))
    elif kind == "constraint" and op["what"] in ("unique", "primary key", "exclude") and not op.get("using_index"):
        add("lock_index", "%s constraint on %s builds its index under ACCESS EXCLUSIVE: reads and writes of %s wait until it ends (measured: about 1 s per million rows)." % (op["what"], t, t))
    elif kind == "add" and op.get("volatile"):
        add("lock_rewrite", "%s.%s is added with a default PostgreSQL computes for every existing row: %s" % (t, c, REWRITE))
    elif kind in ("update", "delete"):
        add("lock_backfill", "%s on %s: every row it changes stays locked until its transaction ends (by default the whole migration file), and so does every lock the same file took before it (measured for every row of a table with nine indexes: 3 to 6 s per 100 thousand rows)." % (kind.upper(), t))
    return out


def upsert_identity(rev, table, op):
    """Name of the identity the revision upserts with, when the dropped unique index is that identity's."""
    s = snapshot(rev, table)
    for identity in (s or {}).get("identities", []):
        keys = {k["value"] if isinstance(k, dict) else k for k in identity.get("keys", [])}
        if identity.get("index_name") == op.get("name") or (not op.get("name") and keys | {"organization_id"} == set(op.get("columns") or []) | {"organization_id"}):
            rx = r"upsert_identity\(?\s*:%s\b" % re.escape(identity["name"])
            if any(re.search(rx, git("show", "%s:%s" % (rev, f))) for f in resource_files(rev, table)):
                return identity["name"]
            return ""
    return None


def judge(op, serving, in_change_tables, recreated=frozenset()):
    """Findings for one operation: list of dicts(level, kind, text)."""
    t, c, kind = op["table"], op.get("column"), op["op"]
    out = []

    def add(level, kind, text, **kw):
        out.append(dict(level=level, kind=kind, table=t, column=c, line=op["line"], text=text, advice=ADVICE.get(kind) if level in ("BREAK", "RISK") else None, **kw))

    if kind == "create_table":
        return out
    fresh = op.get("new_table") or t in in_change_tables
    if kind in ("drop_column", "rename_column"):
        users = []
        for rev in serving:
            s, files = snapshot(rev, t), resource_files(rev, t)
            if files and s and c in s["columns"]:
                users.append("%s maps it in %s" % (rev[:9], files[0]))
            elif files and not s and source_maps(rev, t, c):
                users.append("%s declares it as a field in %s" % (rev[:9], files[0]))
        verb = "dropped" if kind == "drop_column" else "renamed to %s" % op["to"]
        old = next((snapshot(rev, t)["columns"][c]["type"] for rev in serving if snapshot(rev, t) and c in snapshot(rev, t)["columns"]), None)
        if fresh:
            pass
        elif users and "readded" in op and (old is None or op["readded"] in ("?", "ref", "sql") or family(old) == family(op["readded"])):
            # The column is there again when the migration ends, so reads of the serving release pass.
            add("DATA", "drop_readd", "%s.%s is dropped and added again in the same migration: the serving release still finds the column, but every value in it is gone." % (t, c), data=True)
        elif users and "readded" in op:
            add("BREAK", "type", "%s.%s is dropped and added again as %s; the serving release (%s) decodes and encodes it as %s, and every value in it is gone." % (t, c, op["readded"], users[0].split()[0], old), data=True)
        elif users:
            add("BREAK", kind, "%s.%s is %s, but the serving release still selects it in every read of the resource (%s): its queries fail with undefined column (42703) during the rollout and for good after a rollback; the dropped values are gone." % (t, c, verb, "; ".join(users)))
        else:
            n = max(raw_mentions(rev, t, c) for rev in serving)
            if n:
                add("RISK", kind, "%s.%s is %s; no resource of the serving release maps it, but %d line(s) of hand-written SQL under lib/ name '%s': read them." % (t, c, verb, n, c))
            else:
                since = unmapped_since(serving[0], t, c)
                text = "%s.%s is %s; the serving release does not map it. Its values are gone after this deploy." % (t, c, verb)
                if since:
                    text += " %s removed the mapping %s before this check. %s" % (since[0], age(since[1]), LIVE % since[0])
                # Within an hour the deploy of that commit may still be on its way.
                add("RISK" if since and NOW - since[1] < 3600 else "INFO", "recently_unmapped" if since and NOW - since[1] < 3600 else kind, text)
    elif kind in ("drop_table", "rename_table"):
        users = [f for rev in serving for f in resource_files(rev, t)]
        if fresh:
            pass
        elif users:
            add("BREAK", kind, "table %s is %s, but the serving release still has a resource on it (%s): undefined table (42P01) during the rollout and after a rollback." % (t, "dropped" if kind == "drop_table" else "renamed", users[0]))
        else:
            since = undeclared_since(serving[0], t)
            add("RISK", kind, "table %s is dropped; no file under lib/ of the serving release declares it. If a dependency owns it (feature flags, a job queue), check that the serving release no longer calls that dependency. Its rows are gone after this deploy.%s" % (
                t, " %s removed its declaration %s before this check. %s" % (since[0], age(since[1]), LIVE % since[0]) if since else ""))
    elif kind == "add":
        if op["null_false"] and not op["default"] and not fresh:
            for rev in serving:
                s, files = snapshot(rev, t), resource_files(rev, t)
                if not files or not s:
                    continue
                if c in s["columns"]:
                    continue
                if s.get("has_create_action") is False:
                    add("INFO", "add_not_null", "%s.%s is added NOT NULL without a default; the serving release has no create action on %s." % (t, c, t))
                else:
                    add("BREAK", "add_not_null", "%s.%s is added NOT NULL without a database default: every insert into %s by the serving release (%s, %s) fails with not_null_violation (23502) during the rollout and after a rollback. The migration itself fails when the table has rows." % (t, c, t, rev[:9], files[0]), data=True)
                break
        elif op.get("references") and not fresh:
            add("INFO", "add_fk", "%s.%s is added with a foreign key." % (t, c))
    elif kind == "modify" and not fresh:
        for rev in serving:
            s = snapshot(rev, t)
            a = s and s["columns"].get(c)
            if not a or not resource_files(rev, t):
                continue
            if op["type"] not in ("?", "ref") and a["type"] != op["type"]:
                old, new = family(a["type"]), family(op["type"])
                if old != new:
                    add("BREAK", "type", "%s.%s changes type from %s to %s; the serving release (%s) decodes and encodes it as %s." % (t, c, a["type"], op["type"], rev[:9], a["type"]), data=True)
                else:
                    add("INFO", "type", "%s.%s changes type from %s to %s (same family)." % (t, c, a["type"], op["type"]))
            if op["null"] == "false" and a["allow_nil?"]:
                if a.get("default") in (None, "nil"):
                    add("RISK", "set_not_null", "%s.%s becomes NOT NULL; the serving release (%s) may write it empty (allow_nil? true, no database default), and existing empty rows fail the migration unless it fills them first." % (t, c, rev[:9]), data=True)
                else:
                    add("DATA", "set_not_null", "%s.%s becomes NOT NULL (the serving release has a database default); existing empty rows fail the migration unless it fills them first." % (t, c), data=True)
            break
        else:
            if op["null"] == "false":
                add("DATA", "set_not_null", "%s.%s becomes NOT NULL; existing empty rows fail the migration." % (t, c), data=True)
    elif kind in ("type", "set_not_null") and not fresh:
        level = "RISK"
        add(level, kind, "%s.%s: %s in hand-written SQL; check what the serving release reads and writes there." % (t, c, "type change" if kind == "type" else "SET NOT NULL"), data=True)
    elif kind == "create_unique_index" or kind == "unique_index":
        if not fresh:
            add("DATA", "unique_index", "unique index on existing table %s%s: rows that already collide fail the migration, and the new container never becomes healthy." % (t, " (%s)" % ", ".join(op.get("columns") or []) if op.get("columns") else ""), data=True)
    elif kind == "constraint":
        if not fresh:
            add("DATA", "constraint", "%s constraint %s on existing table %s%s: rows that already violate it fail the migration; the serving release can still try to write such rows." % (op["what"], op.get("name"), t, " (NOT VALID)" if op.get("not_valid") else ""), data=True)
    elif kind == "drop_unique_index":
        n = 0 if fresh else max(upsert_users(rev, t) for rev in serving)
        names = [] if fresh else [upsert_identity(rev, t, op) for rev in serving]
        same_again = (t, frozenset(op.get("columns") or [])) in recreated
        if any(names) and not same_again:
            add("BREAK", "upsert_index", "the unique index %s on %s (%s) is dropped or replaced by a different one, but the serving release upserts on it (upsert_identity :%s): its ON CONFLICT no longer matches an index and the write fails with 42P10 during the rollout and after a rollback." % (
                op.get("name") or "", t, ", ".join(op.get("columns") or []), next(x for x in names if x)))
        elif same_again or all(x == "" for x in names):
            pass
        elif n:
            add("RISK", "drop_unique_index", "unique index on %s (%s) is dropped or replaced, and the serving release upserts into %s (%d upsert option(s) in its resource): an upsert whose conflict target no longer matches an index fails with 42P10." % (t, ", ".join(op.get("columns") or []) or op.get("name"), t, n))
    elif kind in ("update", "delete", "insert", "truncate"):
        if not fresh and t not in ("oban_jobs", "oban"):
            add("DATA", "rewrite", "%s rows of %s: runs on production's rows only, never on CI's empty database; after a rollback the serving release reads what this wrote." % (kind.upper(), t), data=True)
    elif kind == "trigger":
        if not fresh:
            add("DATA", "trigger", "trigger on existing table %s: writes of the serving release go through it." % t, data=True)
    elif kind == "job":
        add("INFO", "job", "enqueues a background job: the serving release can pick it up before it knows the worker (one failed attempt; lost if max_attempts is 1).")
    return out


KINDS = "drop_column, rename_column, drop_table, rename_table, add_not_null, upsert_index, type, lock_index, lock_rewrite, lock_backfill"
ALLOW = r"#[ \t]*migration-gate:[ \t]*allow[ \t]+(\w+)[ \t]+(\w+)(?:\.(\w+))?[ \t]*(?:--|\u2014)[ \t]*(\S[^\n]*)"


def allowed(src):
    """((kind, table, column or None, line) the file allows on purpose, lines of comments that do not parse).

    The reason is required and stands on the same line as the comment.
    """
    res, bad = [], []
    for n, line in enumerate(src.split("\n"), 1):
        if "migration-gate:" in line:
            m = re.search(ALLOW, line)
            # The placeholder of the printed line, or a word or two, is not a reason.
            if m and len(m[4].strip()) >= 8 and not re.fullmatch(r"<[^>]*>", m[4].strip()):
                res.append((m[1], m[2], m[3], n))
            else:
                bad.append(n)
    return res, bad


def signature(ops):
    return sorted(json.dumps({k: v for k, v in o.items() if k != "line"}, sort_keys=True) for o in ops)


def edited(base, head, status, old, new):
    """A migration that exists at the base was changed: the databases that applied it never run the new text."""
    before = parse_migration(git("show", "%s:%s" % (base, old)))[0]
    after = parse_migration(git("show", "%s:%s" % (head, new)))[0] if new else []
    a, b = signature(before), signature(after)
    delta = [json.loads(x) for x in set(a) ^ set(b)]
    version = os.path.basename(old).split("_")[0]
    if status == "D":
        return dict(level="RISK", kind="deleted_applied", table=None, column=None, line=1, advice=None,
                    text="%s is deleted, but it is on the base branch, so production has applied version %s; a fresh database (CI, development) no longer gets its %d operation(s)." % (old, version, len(before)))
    if status == "RN":
        return dict(level="RISK", kind="renamed_applied", table=None, column=None, line=1, advice=None,
                    text="%s is deleted and %s is added: the same name after the version, other content. Production has applied the old one and keeps what it did; a fresh database (CI, development) no longer gets it. The new file is judged as a new migration; if it is meant as the old one under a new version, production runs it a second time." % (old, os.path.basename(new)))
    if status.startswith("R"):
        return dict(level="RISK", kind="renamed_applied", table=None, column=None, line=1, advice=None,
                    text="%s gets a new version (%s). Production has applied the old version, so it runs the migration a second time: anything in it that is not idempotent (create table, add column) fails and the new container never becomes healthy. Add a new migration instead." % (old, os.path.basename(new).split("_")[0]))
    if not delta or all(d["op"] == "job" or d["table"] in ("oban_jobs", "oban") for d in delta):
        return None
    what = sorted({"%s %s%s" % (d["op"], d["table"], "." + d["column"] if d.get("column") else "") for d in delta})
    return dict(level="RISK", kind="edited_applied", table=None, column=None, line=1, advice=None,
                text="%s is on the base branch and its operations change (%s). Production has applied version %s and never runs the new text, so its schema or data now differs from what CI builds. Add a new migration instead (edit in place only when the deploy of that version failed)." % (old, "; ".join(what)[:300], version))


def judge_files(sources, serving):
    """sources: [(path, text)] of new migrations. Returns the report rows."""
    parsed, in_change = [], set()
    for f, src in sources:
        ops, unknown, created = parse_migration(src)
        in_change |= {t for t in created if not resource_files(serving[0], t)}
        # A column dropped and added again further down the same file is still there afterwards.
        for n, o in enumerate(ops):
            if o["op"] == "drop_column":
                again = next((a for a in ops[n + 1:] if a["op"] == "add" and (a["table"], a["column"]) == (o["table"], o["column"])), None)
                if again:
                    o["readded"] = again.get("type") or "?"
        parsed.append((f, src, ops, unknown))
    # A column added and then made NOT NULL in the same change is a required column.
    added = {(o["table"], o["column"]): o for _, _, ops, _ in parsed for o in ops if o["op"] == "add"}
    for _, _, ops, _ in parsed:
        for o in ops:
            first = added.get((o["table"], o.get("column")))
            if first is not None and first is not o and (o["op"] == "set_not_null" or (o["op"] == "modify" and o.get("null") == "false")):
                first["null_false"] = True
                first["default"] = first["default"] or o.get("default") not in (None, "nil")
                o["merged"] = True
    # A default dropped again in the same change leaves a required column without one.
    for _, _, ops, _ in parsed:
        for o in ops:
            first = added.get((o["table"], o.get("column")))
            if first is not None and first is not o and (o["op"] == "drop_default" or (o["op"] == "modify" and o.get("default") == "nil")):
                first["default"] = False
    # A unique index created again on the same columns without a predicate still serves the old upsert.
    recreated = frozenset((o["table"], frozenset(o.get("columns") or [])) for _, _, ops, _ in parsed for o in ops
                          if o["op"] in ("create_unique_index", "unique_index") and o.get("columns") and not o.get("where"))
    report = []
    for f, src, ops, unknown in parsed:
        findings, seen, notes = [], set(), []
        allow, bad = allowed(src)
        used = set()
        for op in ops:
            if op.get("merged"):
                continue
            held = locks(op, serving, in_change)
            # A type change that holds a lock is not harmless, so the INFO about the same change goes.
            for fd in [x for x in judge(op, serving, in_change, recreated) if not (held and (x["level"], x["kind"]) == ("INFO", "type"))] + held:
                key = (fd["kind"], fd["table"], fd["column"], fd["level"])
                if key in seen:
                    continue
                seen.add(key)
                hit = [a for a in allow if a[:3] == (fd["kind"], fd["table"], fd["column"])]
                if fd["level"] in ("BREAK", "RISK") and hit:
                    fd["allowed"] = True
                    used |= set(hit)
                findings.append(fd)
        plain = []
        for l, st in unknown:
            text = re.sub("\x02\\d+\x02", "…", st)[:160]
            if st == NO_BODY or re.search(r"\b(remove|remove_if_exists|drop|drop_if_exists|rename|DROP|RENAME)\b", st):
                # Never pass in silence what may remove something.
                findings.append(dict(level="RISK", kind="unread", table=None, column=None, line=l, advice=None,
                                     text="not read by the gate, and it may remove, drop or rename something: %s. Read it against the code of the branch this merges into." % text))
            else:
                plain.append(dict(line=l, text=text))
        notes += [dict(line=n, text="allow comment not accepted; it needs kind, table.column and, on the same line, a reason in your own words (not the placeholder, at least 8 characters): # migration-gate: allow <kind> <table>.<column> -- <reason>") for n in bad]
        notes += [dict(line=a[3], text="allow comment matches no finding (%s %s%s); the kinds are %s, and the gate prints the exact line under each BREAK" % (a[0], a[1], "." + a[2] if a[2] else "", KINDS)) for a in allow if a not in used]
        report.append(dict(file=f, ops=len(ops), unknown=plain, notes=notes, findings=findings))
    return report


def check(base, head, serving=(), now=None):
    """Judge every migration that <head> adds since it left <base>, and edits of the ones <base> has.

    <base> may have moved on since: the files are taken from the merge base, so a branch that is
    behind gives the same answer as one that is rebased; the serving release is <base> itself.
    """
    global NOW
    NOW = now or time.time()
    serving = [git("rev-parse", s + "^{commit}").strip() for s in (serving or [base])]
    try:
        base = git("merge-base", base, head).strip() or base
    except RuntimeError:
        pass
    added, changed, deleted = [], [], []
    # No rename detection: git pairs a deleted migration with an unrelated new one that looks
    # alike (both are the generator's template), and the new one would not be read.
    for line in git("diff", "--name-status", "--no-renames", base, head, "--", MIG).split("\n"):
        cols = line.split("\t")
        if len(cols) < 2 or not cols[-1].endswith(".exs") or cols[-1].endswith(".formatter.exs"):
            continue
        if cols[0] == "A":
            added.append(cols[1])
        elif cols[0] == "D":
            deleted.append(cols[1])
        else:
            changed.append((cols[0], cols[1], cols[1]))
    tail = lambda path: os.path.basename(path).split("_", 1)[-1]
    blob = lambda rev, path: git("rev-parse", "%s:%s" % (rev, path)).strip()
    for old in deleted:
        # The same migration under a new version (same content), or a file of the same name.
        same = next((a for a in added if blob(head, a) == blob(base, old)), None)
        named = next((a for a in added if tail(a) == tail(old)), None)
        changed.append(("R" if same else "RN" if named else "D", old, same or named))
    report = judge_files([(f, git("show", "%s:%s" % (head, f))) for f in sorted(added)], serving)
    for status, old, new in changed:
        fd = edited(base, head, status, old, new)
        if fd:
            report.append(dict(file=new or old, ops=0, unknown=[], notes=[], findings=[fd]))
    return report


def render(report, base, head):
    lines, gha = [], os.environ.get("GITHUB_ACTIONS") == "true"
    blocking = 0
    for r in report:
        if not r["findings"] and not r["unknown"] and not r.get("notes"):
            continue
        lines.append(r["file"])
        for fd in sorted(r["findings"], key=lambda x: (LEVELS.index(x["level"]), x["line"])):
            tag = fd["level"] + (" (allowed)" if fd.get("allowed") else "")
            lines.append("  %-5s line %d  %s" % (tag, fd["line"], fd["text"]))
            if fd["advice"] and not fd.get("allowed"):
                lines.append("        -> " + fd["advice"])
            if fd["level"] == "BREAK" and not fd.get("allowed"):
                blocking += 1
                lines.append("        -> Intended and harmless? Paste into this file, with the reason:  # migration-gate: allow %s %s%s -- <reason>" % (
                    fd["kind"], fd["table"], "." + fd["column"] if fd["column"] else ""))
                if gha:
                    print("::error file=%s,line=%d,title=Migration breaks the serving release::%s %s" % (r["file"], fd["line"], fd["text"], fd["advice"] or ""))
            elif fd["level"] == "RISK" and not fd.get("allowed") and gha:
                if fd["kind"].startswith("lock_"):
                    print("::warning file=%s,line=%d,title=Migration may stall production::%s %s" % (r["file"], fd["line"], fd["text"], fd["advice"]))
                else:
                    print("::warning file=%s,line=%d,title=Migration may break the serving release::%s" % (r["file"], fd["line"], fd["text"]))
        for u in r["unknown"]:
            lines.append("  ?     line %d  not understood, read it yourself: %s" % (u["line"], u["text"]))
        for u in r.get("notes", []):
            lines.append("  !     line %d  %s" % (u["line"], u["text"]))
            if gha:
                print("::warning file=%s,line=%d,title=Migration gate allow comment::%s" % (r["file"], u["line"], u["text"]))
    n = len(report)
    count = {l: sum(1 for r in report for fd in r["findings"] if fd["level"] == l and not fd.get("allowed")) for l in LEVELS}
    head_line = "migration gate: %d migration file(s) added or changed between %s and %s; %d BREAK, %d RISK, %d DATA" % (
        n, git("rev-parse", "--short=9", base).strip(), git("rev-parse", "--short=9", head).strip(), count["BREAK"], count["RISK"], count["DATA"])
    return "\n".join([head_line] + lines), blocking


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("check")
    c.add_argument("base")
    c.add_argument("head")
    c.add_argument("--serving", action="append", default=[])
    c.add_argument("--json")
    f = sub.add_parser("files", help="judge migration files of the working tree against <base>")
    f.add_argument("base")
    f.add_argument("paths", nargs="+")
    f.add_argument("--json")
    b = sub.add_parser("backtest")
    b.add_argument("rev")
    b.add_argument("--tsv")
    b.add_argument("--json")
    a = ap.parse_args()
    if a.cmd in ("check", "files"):
        if a.cmd == "check":
            report = check(a.base, a.head, a.serving)
            text, blocking = render(report, a.base, a.head)
        else:
            base = git("rev-parse", a.base + "^{commit}").strip()
            report = judge_files([(p, open(p, encoding="utf-8", errors="replace").read()) for p in a.paths], [base])
            text, blocking = render(report, a.base, a.base)
        print(text)
        if a.json:
            json.dump(report, open(a.json, "w"), indent=1)
        if blocking:
            print("\nA BREAK is certain for the release that serves while this one starts, as soon as it touches the table. Split the change as shown under the finding. When the break is intended and harmless, or the gate is wrong, paste the allow line printed under the finding into the migration file, with a reason on the same line; the comment is the door, and the reviewer sees it in the diff.")
        sys.exit(1 if blocking else 0)
    # A unit is what reaches main at one instant: the commits of one rebase-merged pull request
    # share their committer time. Intermediate commits of a pull request were never deployed.
    rows, full, units = [], [], []
    touching = set(git("log", "--first-parent", "--format=%H", a.rev, "--", MIG + "*.exs").split())
    for entry in git("log", "--first-parent", "--reverse", "--format=%H%x09%ct%x09%cI%x09%s", a.rev).strip().split("\n"):
        h, ct, when, subject = entry.split("\t", 3)
        if units and units[-1]["ct"] == ct:
            units[-1]["commits"].append(h)
            units[-1]["subjects"].append(subject)
        else:
            units.append(dict(ct=ct, when=when, commits=[h], subjects=[subject]))
    for u in units:
        if not touching & set(u["commits"]):
            continue
        first, h, when = u["commits"][0], u["commits"][-1], u["when"]
        subject = next(s for c, s in zip(u["commits"], u["subjects"]) if c in touching)
        if not git("rev-list", "--parents", "-n", "1", first).split()[1:]:
            continue
        report = check(first + "^", h, now=int(u["ct"]))
        fs = [dict(f, file=r["file"]) for r in report for f in r["findings"]]
        count = {l: sum(1 for f in fs if f["level"] == l) for l in LEVELS}
        rows.append([h[:9], when[:16], str(len(u["commits"])), str(len(report)), str(sum(r["ops"] for r in report)), *[str(count[l]) for l in LEVELS],
                     str(sum(len(r["unknown"]) for r in report)),
                     " ".join(sorted({"%s:%s:%s%s" % (f["level"], f["kind"], f["table"] or os.path.basename(f["file"])[:14], "." + f["column"] if f["column"] else "") for f in fs if f["level"] != "INFO"})),
                     subject[:90]])
        full.append(dict(commit=h, base=first + "^", commits=len(u["commits"]), date=when, subject=subject, report=report))
    header = ["unit_head", "date", "commits", "files", "ops", *LEVELS, "unparsed", "findings", "subject"]
    text = "\n".join("\t".join(r) for r in [header] + rows) + "\n"
    if a.tsv:
        open(a.tsv, "w").write(text)
    else:
        sys.stdout.write(text)
    if a.json:
        json.dump(full, open(a.json, "w"), indent=1)
    print("merge units that add or change a migration: %d; with a BREAK: %d; with a RISK: %d; with DATA: %d" % (
        len(rows), sum(1 for r in rows if r[5] != "0"), sum(1 for r in rows if r[6] != "0"), sum(1 for r in rows if r[7] != "0")), file=sys.stderr)


if __name__ == "__main__":
    main()
