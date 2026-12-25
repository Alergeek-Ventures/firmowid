#!/usr/bin/env bash
# Rehearses what production's database goes through when its image changes. A database is created
# under the old image ($OLD) and then started, on the same data directory, under the new one
# ($NEW); ALTER EXTENSION pg_search UPDATE, REINDEX, the way back to the old image and a restore of
# the old image's dump follow. A database created under the new image is what CI tests: the script
# runs the same searches on each and writes where the answers differ to $OUT/summary.txt.
# It fails when a database cannot be set up, when the new image does not start on the old data
# directory, or when ALTER EXTENSION fails; every other difference is reported, not judged.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-$PWD/database-image-swap}
mkdir -p "$OUT"
: "${OLD:?the image the database was created under}"
: "${NEW:?the image it is moved to}"
# Generated per run; the databases live only inside this job.
PW=$(openssl rand -hex 16)
summary=$OUT/summary.txt
timings=$OUT/timings.tsv
: > "$summary"
: > "$timings"
t0=$(date +%s)
failed=0

say() { echo "$*" | tee -a "$summary"; }
stamp() { echo "[$(($(date +%s) - t0)) s] $*"; }

timed() { # label command...
  local label=$1 start rc
  shift
  start=$(date +%s.%N)
  "$@"
  rc=$?
  awk -v l="$label" -v a="$start" -v b="$(date +%s.%N)" -v rc="$rc" 'BEGIN { printf "%s\t%.2f\t%d\n", l, b - a, rc }' >> "$timings"
  return $rc
}

start_db() { # name image volume
  docker rm -f "$1" > /dev/null 2>&1
  docker run -d --name "$1" -e POSTGRES_USER=postgres -e "POSTGRES_PASSWORD=$PW" -e POSTGRES_DB=app \
    -v "$3:/var/lib/postgresql" "$2" > /dev/null || return 1
  local i
  for i in $(seq 1 180); do
    # TCP, not the socket: the image's first start runs a temporary server that listens on the socket only.
    if docker exec -e "PGPASSWORD=$PW" "$1" psql -h 127.0.0.1 -U postgres -d app -XAtc 'select 1' > /dev/null 2>&1; then
      return 0
    fi
    if [ "$(docker inspect -f '{{.State.Running}}' "$1" 2> /dev/null)" != true ]; then
      return 1
    fi
    sleep 1
  done
  return 1
}

stop_db() { # name label
  docker stop -t 90 "$1" > /dev/null 2>&1
  docker logs "$1" > "$OUT/log-$2.txt" 2>&1
  docker rm "$1" > /dev/null 2>&1
}

sql() { # container file
  docker exec -i -e "PGPASSWORD=$PW" "$1" psql -h 127.0.0.1 -U postgres -d app -X -A -t -v ON_ERROR_STOP=0 -f - < "$2" 2>&1
}

one() { # container statement
  docker exec -e "PGPASSWORD=$PW" "$1" psql -h 127.0.0.1 -U postgres -d app -X -A -t -c "$2" 2>&1
}

meta() { # container label
  {
    echo "== image"
    docker inspect -f '{{.Config.Image}} {{.Image}}' "$1"
    echo "== operating system and C library of the image"
    docker exec "$1" sh -c 'grep -E "^(PRETTY_NAME|VERSION_ID)=" /etc/os-release; ldd --version 2>&1 | head -1'
    echo "== server"
    one "$1" 'select version()'
    echo "== extensions installed in the database"
    one "$1" "select extname || ' ' || extversion from pg_extension order by 1"
    echo "== extensions the image offers"
    one "$1" "select name || ' default=' || default_version || ' installed=' || coalesce(installed_version, '-') from pg_available_extensions where name in ('pg_search', 'citext', 'uuid-ossp', 'btree_gist', 'vector', 'pg_ivm', 'postgis', 'pg_cron') order by 1"
    echo "== settings"
    one "$1" "select name || '=' || setting from pg_settings where name in ('shared_preload_libraries', 'server_version_num', 'data_checksums', 'io_method', 'max_connections', 'shared_buffers', 'fsync', 'synchronous_commit') order by 1"
    echo "== database collation: recorded against what the library reports now"
    one "$1" "select datname || ' provider=' || datlocprovider::text || ' collate=' || datcollate || ' recorded=' || coalesce(datcollversion, '-') || ' actual=' || coalesce(pg_database_collation_actual_version(oid), '-') from pg_database order by 1"
    echo "== collations whose recorded version differs from the library's"
    one "$1" "select count(*) from pg_collation where collversion is not null and collversion is distinct from pg_collation_actual_version(oid)"
    echo "== bm25 indexes"
    one "$1" "select c.relname || ' valid=' || i.indisvalid || ' bytes=' || pg_relation_size(c.oid) from pg_class c join pg_index i on i.indexrelid = c.oid join pg_am a on a.oid = c.relam where a.amname = 'bm25' order by 1"
    echo "== what the extension says about itself"
    one "$1" "select * from paradedb.version_info()"
    one "$1" "select * from pdb.version_info()"
  } > "$OUT/meta-$2.txt" 2>&1
}

problems() { # file: lines psql or the server marked as a problem
  grep -c -E '(ERROR|FATAL|PANIC|WARNING):' "$1" 2> /dev/null || true
}

compare() { # label file-a file-b
  if [ ! -s "$2" ] || [ ! -s "$3" ]; then
    say "MISSING  $1 (one side has no output)"
    return
  fi
  if diff -u "$2" "$3" > "$OUT/diff-$1.txt"; then
    say "SAME     $1"
    rm -f "$OUT/diff-$1.txt"
  else
    say "DIFFER   $1: $(grep -c '^[+-][^+-]' "$OUT/diff-$1.txt") changed lines (diff-$1.txt)"
  fi
}

load() { # container label
  timed "$2 schema" sql "$1" "$here/schema.sql" > "$OUT/schema-load-$2.txt"
  timed "$2 data" sql "$1" "$here/data.sql" > "$OUT/data-load-$2.txt"
  say "$2: loading the schema reported $(problems "$OUT/schema-load-$2.txt") problems, the data $(problems "$OUT/data-load-$2.txt")"
}

queries() { # container label
  timed "$2 queries" sql "$1" "$here/queries.sql" > "$OUT/q-$2.txt"
  say "$2: $(problems "$OUT/q-$2.txt") problem lines in the queries"
}

writes() { # container label
  timed "$2 writes" sql "$1" "$here/writes.sql" > "$OUT/writes-$2.txt"
  say "$2: $(problems "$OUT/writes-$2.txt") problem lines in the writes"
}

stamp "pull images"
timed "pull old" docker pull -q "$OLD" > /dev/null
timed "pull new" docker pull -q "$NEW" > /dev/null
docker image inspect -f '{{.Id}} {{.Created}} {{.Size}}' "$OLD" "$NEW" > "$OUT/images.txt" 2>&1

# ── 1. The old image: the database as it is before the change ─────────────
stamp "old image, new data directory"
if ! timed "old first start" start_db swapdb "$OLD" swap-inplace; then
  docker logs swapdb > "$OUT/log-old-failed.txt" 2>&1
  say "FATAL: the old image did not start"
  exit 1
fi
load swapdb old
meta swapdb old
queries swapdb a-old
sql swapdb "$here/plans.sql" > "$OUT/plans-old.txt"
docker exec -e "PGPASSWORD=$PW" swapdb pg_dump -h 127.0.0.1 -U postgres -Fc app > "$OUT/old.dump" 2> "$OUT/dump-old.err"
docker exec -e "PGPASSWORD=$PW" swapdb pg_dump -h 127.0.0.1 -U postgres -s app > "$OUT/schema-dump-old.sql" 2>> "$OUT/dump-old.err"
stop_db swapdb old

# ── 2. Production's path: the new image on the old data directory ────────────────────────────
stamp "new image on the old data directory"
if timed "swap start" start_db swapdb "$NEW" swap-inplace; then
  say "swap: the new image started on the old data directory"
  meta swapdb swap-before-update
  queries swapdb a-swap
  sql swapdb "$here/plans.sql" > "$OUT/plans-swap-before-update.txt"
  writes swapdb swap
  queries swapdb b-swap-before-update
  timed "alter extension" one swapdb 'ALTER EXTENSION pg_search UPDATE' > "$OUT/alter-extension.txt"
  grep -q -x "ALTER EXTENSION" "$OUT/alter-extension.txt" || failed=1
  say "swap: ALTER EXTENSION pg_search UPDATE answered: $(tr '\n' ' ' < "$OUT/alter-extension.txt" | cut -c1-300)"
  meta swapdb swap-after-update
  queries swapdb b-swap-after-update
  for index in organizations_search_idx counterparties_search_idx transactions_search_idx assistant_notes_search_idx; do
    timed "reindex $index" one swapdb "REINDEX INDEX $index" >> "$OUT/reindex.txt"
  done
  say "swap: REINDEX reported $(problems "$OUT/reindex.txt") problems"
  queries swapdb b-swap-after-reindex
  sql swapdb "$here/plans.sql" > "$OUT/plans-swap-after-reindex.txt"
  docker exec -e "PGPASSWORD=$PW" swapdb pg_dump -h 127.0.0.1 -U postgres -s app > "$OUT/schema-dump-swap.sql" 2> "$OUT/dump-swap.err"
  stop_db swapdb swap

  # ── 3. The way back: the old image on the data directory the new one has written to ─────────
  stamp "old image on the data directory the new image wrote to"
  if timed "rollback start" start_db swapdb "$OLD" swap-inplace; then
    say "rollback: the old image started on the data directory after the update"
    meta swapdb rollback
    queries swapdb b-rollback
  else
    say "rollback: the old image did NOT start on the data directory after the update (log-rollback.txt)"
  fi
  stop_db swapdb rollback
else
  say "swap: the new image did NOT start on the old data directory (log-swap.txt)"
  stop_db swapdb swap
  failed=1
fi

# ── 4. CI's path: a database created under the new image ─────────────────────────────────────
stamp "new image, new data directory"
if ! timed "fresh start" start_db swapdb "$NEW" swap-fresh; then
  docker logs swapdb > "$OUT/log-fresh-failed.txt" 2>&1
  say "FATAL: the new image did not start on an empty data directory"
  exit 1
fi
load swapdb fresh
meta swapdb fresh
queries swapdb a-fresh
sql swapdb "$here/plans.sql" > "$OUT/plans-fresh.txt"
writes swapdb fresh
queries swapdb b-fresh
docker exec -e "PGPASSWORD=$PW" swapdb pg_dump -h 127.0.0.1 -U postgres -s app > "$OUT/schema-dump-fresh.sql" 2> "$OUT/dump-fresh.err"
stop_db swapdb fresh

# ── 5. The old image all the way: does the old version itself answer like the new one? ───────
stamp "old image, new data directory, with the writes"
if timed "old2 start" start_db swapdb "$OLD" swap-old2; then
  load swapdb old2
  writes swapdb old2
  queries swapdb b-old
fi
stop_db swapdb old2

# ── 6. The backup's path: the old image's dump restored under the new image ──────────────────
stamp "restore the old dump under the new image"
if timed "restore start" start_db swapdb "$NEW" swap-restore; then
  timed "restore" docker exec -i -e "PGPASSWORD=$PW" swapdb pg_restore -h 127.0.0.1 -U postgres --no-owner -d app \
    < "$OUT/old.dump" > "$OUT/restore.txt" 2>&1
  say "restore: pg_restore of the old image's dump reported $(grep -c -E 'error|ERROR' "$OUT/restore.txt" || true) error lines"
  meta swapdb restore
  queries swapdb a-restore
  writes swapdb restore
  queries swapdb b-restore
fi
stop_db swapdb restore

# ── Comparison ───────────────────────────────────────────────────────────────────────────────
say ""
say "Before the writes (same rows everywhere):"
compare "old-image_vs_swap" "$OUT/q-a-old.txt" "$OUT/q-a-swap.txt"
compare "old-image_vs_fresh-new" "$OUT/q-a-old.txt" "$OUT/q-a-fresh.txt"
compare "swap_vs_fresh-new" "$OUT/q-a-swap.txt" "$OUT/q-a-fresh.txt"
compare "restore_vs_fresh-new" "$OUT/q-a-restore.txt" "$OUT/q-a-fresh.txt"
say "After the writes:"
compare "swap-before-update_vs_fresh-new" "$OUT/q-b-swap-before-update.txt" "$OUT/q-b-fresh.txt"
compare "swap-after-update_vs_fresh-new" "$OUT/q-b-swap-after-update.txt" "$OUT/q-b-fresh.txt"
compare "swap-after-reindex_vs_fresh-new" "$OUT/q-b-swap-after-reindex.txt" "$OUT/q-b-fresh.txt"
compare "rollback_vs_old-image" "$OUT/q-b-rollback.txt" "$OUT/q-b-old.txt"
compare "old-image_vs_fresh-new_after-writes" "$OUT/q-b-old.txt" "$OUT/q-b-fresh.txt"
compare "restore_vs_fresh-new_after-writes" "$OUT/q-b-restore.txt" "$OUT/q-b-fresh.txt"
say "Schema as pg_dump writes it:"
compare "schema-dump_swap_vs_fresh-new" "$OUT/schema-dump-swap.sql" "$OUT/schema-dump-fresh.sql"
say ""
say "Extension versions:"
for label in old swap-before-update swap-after-update rollback fresh restore; do
  [ -f "$OUT/meta-$label.txt" ] && say "  $label: $(grep -E '^pg_search ' "$OUT/meta-$label.txt" | head -1) / offered $(grep -E '^pg_search default=' "$OUT/meta-$label.txt" | head -1)"
done
say ""
say "Seconds (label, seconds, exit code):"
cat "$timings" | tee -a "$summary"
stamp "done"
if [ "$failed" = 1 ]; then
  echo "::error::The new image did not take over the old database; see the summary."
  exit 1
fi
