#!/usr/bin/env python3
"""Finds background jobs production lost.

The daily board review runs it. The database is read by the caller, through the anonymized
production database, because this script has no access to it:

    python3 scripts/production_watch.py queries > watch.json
    # run every SELECT in "queries" (limit 500), put each answer, an object with "columns",
    # "rows" and "truncated", under the same name in "results" of the same file
    python3 scripts/production_watch.py report watch.json

It reports, in Polish, only what is above zero:

- jobs discarded since the running release started, or since 7:00 yesterday when that is
  earlier: production is deployed many times a day, and a daily run that counted from the
  release alone would never see what was discarded before the last deploy;
- jobs that failed in the same period because the release lacked their worker;
- jobs available or executing for over an hour.

The report holds worker names, causes and counts, never an error's text, which can name a
company. --since and --until (UTC) repeat a run on past days; jobs are kept for 30 days, and
the ones waiting for over an hour, like the release, are always read as they are now.
"""

import argparse
import datetime
import json
import sys
from zoneinfo import ZoneInfo

ERROR = "errors[array_length(errors, 1)]->>'error'"
# The module or the atom an error names, without its text: for Oban.PerformError the reason the
# worker returned, otherwise the exception. Oban's Lifeline discards a job whose last attempt never
# ended, for example cut off by a deploy, without adding an error, so the last one is older.
CAUSE = rf"""CASE WHEN coalesce((errors[array_length(errors, 1)]->>'attempt')::int, 0) < attempt
    THEN 'ostatnia próba przerwana, bez błędu'
  ELSE coalesce(
    substring({ERROR} from '^\*\* \(Oban\.PerformError\) [A-Za-z0-9_.]+ failed with \{{:[a-z_]+, \{{?%?([A-Z][A-Za-z0-9_.]+|:[a-z0-9_]+)'),
    substring({ERROR} from '^\*\* \(([A-Z][A-Za-z0-9_.]+)\)'),
    'nierozpoznana') END"""
ORGANIZATION = "coalesce(args->>'organization_id', args->>'tenant')"
# The time the running instance became Oban's leader: seconds after its start, unless it lost the
# lead for a moment and took it again. The day the report always covers makes up for that.
RELEASE = "(SELECT min(started_at) FROM oban.oban_peers)"


def queries(since, until):
    start = f"least({RELEASE}, '{since}'::timestamp)"
    hour_ago = f"'{until}'::timestamp - interval '1 hour'"
    return {
        "release": f"SELECT {RELEASE} AS started_at",
        "discarded": f"""SELECT worker, {CAUSE} AS cause, count(*) AS jobs,
  count(*) FILTER (WHERE discarded_at >= {RELEASE}) AS in_release,
  count(DISTINCT {ORGANIZATION}) AS organizations
FROM oban.oban_jobs
WHERE state = 'discarded' AND discarded_at >= {start} AND discarded_at < '{until}'
GROUP BY 1, 2 ORDER BY 3 DESC""",
        "unknown_worker": f"""SELECT worker, state, count(DISTINCT id) AS jobs
FROM oban.oban_jobs CROSS JOIN LATERAL unnest(errors) AS x(err)
WHERE (err->>'error' LIKE '** (RuntimeError) unknown worker: %'
    OR err->>'error' LIKE '** (RuntimeError) module is not a worker: %')
  AND (err->>'at')::timestamptz AT TIME ZONE 'utc' >= {start}
  AND (err->>'at')::timestamptz AT TIME ZONE 'utc' < '{until}'
GROUP BY 1, 2 ORDER BY 3 DESC""",
        "stuck": f"""SELECT worker, state, count(*) AS jobs,
  min(CASE state WHEN 'executing' THEN attempted_at ELSE scheduled_at END) AS oldest
FROM oban.oban_jobs
WHERE (state = 'executing' AND attempted_at < {hour_ago})
   OR (state = 'available' AND scheduled_at < {hour_ago})
GROUP BY 1, 2 ORDER BY 3 DESC""",
    }


def utc(text):
    """An ISO 8601 time as a naive UTC one, as the database keeps them."""
    time = datetime.datetime.fromisoformat(text.replace("Z", "+00:00"))
    if time.tzinfo:
        time = time.astimezone(datetime.timezone.utc).replace(tzinfo=None)
    return time.replace(microsecond=0)


def rows(watch, name):
    answer = watch.get("results", {}).get(name)
    if not isinstance(answer, dict) or "rows" not in answer:
        raise SystemExit(f"The query {name} failed; its answer is in the file")
    if answer.get("truncated"):
        raise SystemExit(f"The answer to the query {name} is cut off")
    return [dict(zip(answer["columns"], row)) for row in answer["rows"]]


def report(watch):
    since, until = utc(watch["since"]), utc(watch["until"])
    started = rows(watch, "release")[0]["started_at"]
    signals = False

    def show(title, lines):
        nonlocal signals
        signals = True
        print(f"**{title}:**", *lines, "", sep="\n", flush=True)

    if discarded := rows(watch, "discarded"):
        release = f"od startu wydania ({utc(started):%Y-%m-%d %H:%M} UTC)" if started else "od startu wydania (nieznany)"
        first = min(since, utc(started)) if started else since
        lines = [
            f"- {row['worker']}, przyczyna {row['cause']}: {row['jobs']}, w tym {release}: {row['in_release']}; "
            + (f"firm: {row['organizations']}" if row["organizations"] else "zadanie nie podaje firmy")
            for row in discarded
        ]
        show(f"Odrzucone zadania w tle od {first:%Y-%m-%d %H:%M} UTC", lines)
    if unknown := rows(watch, "unknown_worker"):
        lines = [f"- {row['worker']}: {row['jobs']}, dziś w stanie {row['state']}" for row in unknown]
        show("Zadania, których workera wydanie nie znało", lines)
    if stuck := rows(watch, "stuck"):
        lines = [
            f"- {row['worker']}: {row['jobs']} w stanie {row['state']}, najstarsze od {utc(row['oldest']):%Y-%m-%d %H:%M} UTC"
            for row in stuck
        ]
        show("Zadania czekające albo wykonywane ponad godzinę", lines)
    if not signals:
        print("BRAK SYGNAŁÓW")
    print(f"Sprawdzono od {since:%Y-%m-%d %H:%M} do {until:%Y-%m-%d %H:%M} UTC.")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    ask = commands.add_parser("queries")
    ask.add_argument("--since", type=utc)
    ask.add_argument("--until", type=utc)
    commands.add_parser("report").add_argument("file")
    options = parser.parse_args()
    if options.command == "report":
        with open(options.file) as file:
            return report(json.load(file))
    until = options.until or datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None, microsecond=0)
    today = until.replace(tzinfo=datetime.timezone.utc).astimezone(ZoneInfo("Europe/Warsaw"))
    yesterday = today.replace(hour=7, minute=0, second=0) - datetime.timedelta(days=1)
    since = options.since or utc(yesterday.isoformat())
    json.dump({"since": str(since), "until": str(until), "queries": queries(since, until)}, sys.stdout, indent=1)


if __name__ == "__main__":
    main()
