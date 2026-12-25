#!/usr/bin/env python3
"""Compares the query counts of a change's test run with those of its base commit on main.

Input: two files written by Firmowid.Test.Support.QueryCounter (one JSON line per test), and
optionally the list of files the change touches. Output: a Markdown report and an exit code.

A test's page work is the queries issued while the endpoint handled a request ("request") and by
the LiveViews and tasks the test started ("spawned"). Fixture queries ("test") are not judged: they
change whenever a test changes.

Fails (exit 1) only on what needs no judgement:
  * a test whose file the change did not touch does more page work than on main by more than
    the allowed growth (--more, default 3 queries, or --percent, default 15%, whichever is larger);
  * a test, touched or not, repeats one SELECT at least --repeat times (default 10) and more
    often than on main by more than the same allowed growth: a query per row.
Everything else that moved is reported, not failed.
"""
import argparse
import json
import math
import sys


def load(path):
    tests = {}
    with open(path) as handle:
        for line in handle:
            try:
                row = json.loads(line)
            except ValueError:
                continue
            if not row.get("summary"):
                tests[(row["module"], row["name"])] = row
    return tests


def page(row):
    return row["request"] + row["spawned"]


def repeated_select(row):
    best = (0, "")
    for count, sql in row.get("top", []):
        if sql.lstrip().upper().startswith("SELECT") and count > best[0]:
            best = (count, sql)
    return best


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", required=True)
    parser.add_argument("--head", required=True)
    parser.add_argument("--changed-files")
    parser.add_argument("--more", type=int, default=3)
    parser.add_argument("--percent", type=float, default=15.0)
    parser.add_argument("--repeat", type=int, default=10)
    parser.add_argument("--report", default="-")
    args = parser.parse_args()

    base, head = load(args.base), load(args.head)
    changed = set()
    if args.changed_files:
        changed = {line.strip() for line in open(args.changed_files) if line.strip()}

    failures, moved, repeats, fresh = [], [], [], 0
    for key, row in sorted(head.items()):
        before = base.get(key)
        count, sql = repeated_select(row)
        if before is None:
            fresh += 1
            if count >= args.repeat:
                repeats.append((key, row, 0, count, sql))
            continue
        before_count, _ = repeated_select(before)
        if count >= args.repeat and count - before_count > max(args.more, math.ceil(before_count * args.percent / 100)):
            repeats.append((key, row, before_count, count, sql))
        delta = page(row) - page(before)
        if delta == 0:
            continue
        allowed = max(args.more, math.ceil(page(before) * args.percent / 100))
        touched = row["file"] in changed
        entry = (key, row, page(before), page(row), touched)
        if delta > allowed and not touched:
            failures.append(entry)
        else:
            moved.append(entry)

    out = []
    out.append("## Database queries per test, against main\n")
    out.append("%d tests compared, %d new, %d only on main. Page queries on main %d, here %d.\n" % (
        len(set(base) & set(head)), fresh, len(set(base) - set(head)),
        sum(page(base[key]) for key in set(base) & set(head)), sum(page(head[key]) for key in set(base) & set(head))))
    if failures:
        out.append("### More work for the same test (%d)\n" % len(failures))
        out.append("These tests did not change, and the pages they open issue more queries than on main.\n")
        out.append("| test | main | here |\n| --- | ---: | ---: |")
        for key, row, before, after, _ in sorted(failures, key=lambda entry: entry[2] - entry[3]):
            out.append("| %s:%s %s | %d | %d |" % (row["file"], row["line"], key[1], before, after))
    if repeats:
        out.append("\n### A query per row (%d)\n" % len(repeats))
        out.append("| test | times on main | times here | statement |\n| --- | ---: | ---: | --- |")
        for key, row, before, after, sql in sorted(repeats, key=lambda entry: -entry[3]):
            out.append("| %s:%s %s | %d | %d | %s |" % (row["file"], row["line"], key[1], before, after, sql[:120].replace("|", "/").replace("\n", " ")))
    if moved:
        out.append("\n### Moved without failing (%d)\n" % len(moved))
        out.append("| test | main | here | test file changed |\n| --- | ---: | ---: | --- |")
        for key, row, before, after, touched in sorted(moved, key=lambda entry: entry[2] - entry[3])[:40]:
            out.append("| %s:%s %s | %d | %d | %s |" % (row["file"], row["line"], key[1], before, after, "yes" if touched else "no"))
    text = "\n".join(out) + "\n"
    if args.report == "-":
        sys.stdout.write(text)
    else:
        with open(args.report, "w") as handle:
            handle.write(text)
    sys.exit(1 if failures or repeats else 0)


main()
