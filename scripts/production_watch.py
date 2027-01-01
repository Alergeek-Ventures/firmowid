#!/usr/bin/env python3
"""Finds work production lost or did late, and a database that is not the one CI tests.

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
- jobs available or executing for over an hour;
- a ParadeDB or PostgreSQL version other than the one local/compose.yml pins on main, which CI
  tests: production's database does not follow the pin. Also an extension at another version than
  the image's, as after an upgrade without its last step, ALTER EXTENSION: search still answers
  then, so nothing else shows it;
- migrations applied in the last day, or still not applied, that waited more than twice the
  median of the 30 days before. The wait starts when the pull request lands on main (without
  one, at the commit's date): the commit's own date also counts its time in the merge queue.

The report holds worker names, causes and counts, never an error's text, which can name a
company. --since and --until (UTC) repeat a run on past days; jobs are kept for 30 days, and
the ones waiting for over an hour, like the release, are always read as they are now.
Run it in a checkout with a fresh origin/main; it needs git and gh.
"""

import argparse
import datetime
import json
import re
import statistics
import subprocess
import sys
from zoneinfo import ZoneInfo

REPOSITORY = "Alergeek-Ventures/firmowid"
MIGRATIONS = "priv/repo/migrations"
COMPOSE = "local/compose.yml"
BASELINE = datetime.timedelta(days=30)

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
        # The default version comes from the files of the running image, the installed one from the
        # database's catalog, which only ALTER EXTENSION changes.
        "database": """SELECT default_version AS image, installed_version AS catalog,
  (SELECT setting FROM pg_settings WHERE name = 'server_version') AS postgres
FROM pg_available_extensions WHERE name = 'pg_search'""",
        "migrations": f"""SELECT version::text AS version, inserted_at
FROM schema_migrations
WHERE inserted_at >= '{since - BASELINE}' AND inserted_at < '{until}'
ORDER BY inserted_at""",
    }


def run(*command):
    result = subprocess.run(command, capture_output=True, text=True)
    if result.returncode != 0:
        raise SystemExit(f"{' '.join(command[:4])} failed: {result.stderr[-2000:]}")
    return result.stdout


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


def database_differences(watch):
    """How production's database differs from the image main pins, and the version when it does not."""
    pin = re.search(
        r"^\s*image:\s*\S*paradedb/paradedb:v?([\d.]+)-pg(\d+)", run("git", "show", f"origin/main:{COMPOSE}"), re.M
    )
    if not pin:
        raise SystemExit(f"{COMPOSE} on origin/main names no ParadeDB image with its PostgreSQL version")
    [database] = rows(watch, "database")
    image, catalog = database["image"], database["catalog"]
    postgres = database["postgres"].split(".")[0]
    lines = []
    if (image, postgres) != pin.groups():
        lines.append(
            f"- produkcja: ParadeDB {image} na PostgreSQL {postgres}; "
            f"{COMPOSE}, czyli CI: ParadeDB {pin[1]} na PostgreSQL {pin[2]}"
        )
    if catalog != image:
        lines.append(f"- rozszerzenie pg_search w bazie: {catalog or 'brak'}, w obrazie: {image}; do wyrównania ALTER EXTENSION")
    return lines, f"baza jak w CI: ParadeDB {image}, PostgreSQL {postgres}"


def pull_requests(commits):
    """For each commit, the number and the landing time of the pull request that brought it."""
    found = {}
    for at in range(0, len(commits), 50):
        batch = commits[at : at + 50]
        fields = "associatedPullRequests(first: 10) { nodes { number mergedAt baseRefName } }"
        objects = " ".join(f'c{i}: object(oid: "{c}") {{ ... on Commit {{ {fields} }} }}' for i, c in enumerate(batch))
        owner, name = REPOSITORY.split("/")
        query = f'{{ repository(owner: "{owner}", name: "{name}") {{ {objects} }} }}'
        answer = json.loads(run("gh", "api", "graphql", "-f", f"query={query}"))["data"]["repository"]
        for i, commit in enumerate(batch):
            nodes = answer[f"c{i}"]["associatedPullRequests"]["nodes"]
            landed = [(utc(n["mergedAt"]), n["number"]) for n in nodes if n["mergedAt"] and n["baseRefName"] == "main"]
            if landed:
                found[commit] = min(landed)
    return found


def landed_migrations(since):
    """When each migration of main landed there, and with which pull request."""
    log = run(
        "git", "log", "origin/main", "--first-parent", "-m", "--diff-filter=A", "--no-renames",
        f"--since={since - datetime.timedelta(days=10)}Z", "--format=@%H %cI", "--name-only", "--", MIGRATIONS,
    )  # fmt: skip
    present = set(run("git", "ls-tree", "-r", "--name-only", "origin/main", MIGRATIONS + "/").splitlines())
    added = {}
    for line in log.splitlines():
        if line.startswith("@"):
            commit, date = line[1:].split()
        elif line in present and (version := re.search(r"/(\d{14})_[^/]*\.exs$", line)):
            added[version[1]] = (commit, utc(date))
    pulls = pull_requests(sorted({commit for commit, _ in added.values()}))
    return {version: pulls.get(commit, (date, None)) for version, (commit, date) in added.items()}


def deploy_run(landed, applied):
    """The CI run whose deploy job was running when the migration was applied."""
    period = f"{landed - datetime.timedelta(days=1):%Y-%m-%dT%H:%M:%SZ}..{applied:%Y-%m-%dT%H:%M:%SZ}"
    for workflow in ("ci.yml", "deploy-production.yml"):
        path = f"repos/{REPOSITORY}/actions/workflows/{workflow}/runs?branch=main&created={period}&per_page=100"
        pages = json.loads(run("gh", "api", "--paginate", "--slurp", path))
        for item in (item for page in pages for item in page["workflow_runs"]):
            jobs = f"repos/{REPOSITORY}/actions/runs/{item['id']}/jobs?filter=all&per_page=100"
            for page in json.loads(run("gh", "api", "--paginate", "--slurp", jobs)):
                for job in page["jobs"]:
                    if not re.search(r"(^|/ )deploy$", job["name"]) or not job["started_at"]:
                        continue
                    ended = utc(job["completed_at"]) if job["completed_at"] else datetime.datetime.max
                    if utc(job["started_at"]) <= applied <= ended:
                        return f"{job['html_url']} ({job['conclusion'] or 'w toku'})"
    return None


def late_migrations(watch, since, until):
    applied = {row["version"]: utc(row["inserted_at"]) for row in rows(watch, "migrations")}
    landed = landed_migrations(since - BASELINE)

    def minutes(version, end):
        return (end - landed[version][0]).total_seconds() / 60

    usual = [minutes(v, at) for v, at in applied.items() if v in landed and at < since]
    checked = [(v, at) for v, at in applied.items() if v in landed and at >= since]
    waiting = [(v, None) for v, (at, _) in landed.items() if v not in applied and since - BASELINE <= at < until]
    if not checked and not waiting:
        return [], "żadna migracja nie weszła"
    if not usual:
        return [], f"migracji nie oceniono: w 30 dniach przed {since:%d.%m} nie było żadnej"
    median = statistics.median(usual)
    lines = []
    for version, at in checked + waiting:
        wait = minutes(version, at or until)
        if wait <= 2 * median:
            continue
        pull = landed[version][1]
        source = f"PR #{pull}" if pull else "commit bez PR-a"
        if at:
            deploy = deploy_run(landed[version][0], at)
            state = f"zastosowana {at:%Y-%m-%d %H:%M} UTC, {wait:.1f} min po wejściu na main"
            state += f"; wdrożenie: {deploy}" if deploy else "; nie znaleziono wdrożenia, które ją zastosowało"
        else:
            state = f"NIEZASTOSOWANA od {wait:.1f} min; nie ma wdrożenia, które ją zastosowało"
        lines.append(f"- {version} ({source}): {state}")
    return lines, f"migracje: {len(checked)} zastosowanych, {len(waiting)} czeka, mediana 30 dni {median:.1f} min"


def report(watch):
    since, until = utc(watch["since"]), utc(watch["until"])
    started = rows(watch, "release")[0]["started_at"]
    # The jobs are printed before GitHub is asked, so that its outage hides only the migrations.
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
    different, database = database_differences(watch)
    if different:
        show("Baza na produkcji różni się od tej, którą sprawdza CI", different)
        database = "baza inna niż w CI"
    late, summary = late_migrations(watch, since, until)
    if late:
        show("Migracje, które czekały ponad dwukrotność mediany", late)
    if not signals:
        print("BRAK SYGNAŁÓW")
    print(f"Sprawdzono od {since:%Y-%m-%d %H:%M} do {until:%Y-%m-%d %H:%M} UTC; {database}; {summary}.")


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
