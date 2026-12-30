#!/usr/bin/env bash
# Rehearses the upgrade of ParadeDB on a copy of the seeded database, the way production does it:
# stop, copy the volume, start the new image, ALTER EXTENSION, and the way back.
#
#   mix dev.up
#   NEW=docker.io/paradedb/paradedb:<version>-pg18@sha256:<digest> bash scripts/paradedb_rehearsal.sh
#
# CI runs it on a pull request that moves the image (.github/workflows/paradedb-rehearsal.yml), with
# Docker and the seeds in the test database.
#
# It exits with 0 and prints PASSED, or prints each FAILED step. A search must find the same rows
# before and after; scores may differ by 1 %. "REINDEX needed" means that only a reindex brings the
# same rows back: production then needs a longer break, which is not part of the usual upgrade.
set -u
NEW=${NEW:?set NEW to the image with its digest}
DATABASE=${DATABASE:-firmowid}
OLD=$(podman inspect firmowid-main-postgres --format '{{.Config.Image}}') || exit 1
W=$(mktemp -d)
failed=0
fail() { echo "FAILED: $1"; failed=1; }
if [ "${OLD##*@}" = "${NEW##*@}" ]; then
  echo "FAILED: the running database already is NEW; start mix dev.up on the version of main"
  exit 1
fi
clean() {
  podman rm -f rehearsal restored > /dev/null 2>&1
  podman volume rm rehearsal rehearsal-copy restored > /dev/null 2>&1
}
trap 'clean; rm -rf "$W"' EXIT
clean
echo "from $OLD"
echo "to   $NEW"
podman pull -q "$NEW" > /dev/null || exit 1

# stderr apart: ParadeDB greets every psql login with a NOTICE.
sql() { podman exec -i "$C" psql -U postgres -XAt "$@" 2>> "$W/stderr"; }
start() { # container volume image
  C=$1
  podman run -d --name "$1" --shm-size 256m -v "$2:/var/lib/postgresql" -e POSTGRES_USER=postgres \
    -e POSTGRES_PASSWORD=postgres -e POSTGRES_DB=postgres "$3" > /dev/null || { fail "start $3"; exit 1; }
  for _ in $(seq 90); do podman exec "$1" pg_isready -q -h 127.0.0.1 -U postgres 2> /dev/null && sleep 2 && return; sleep 1; done
  podman logs --tail 20 "$1"
  fail "$3 does not start on the volume $2"
  exit 1
}
# Into an empty database, as after a disaster: the image fills its own with extensions, and
# pg_restore --clean cannot drop those that depend on each other.
restore() { # container dump name
  podman exec "$1" psql -U postgres -d template1 -q -c 'drop database postgres with (force)' \
    -c 'create database postgres template template0' > "$W/restore" 2>&1
  podman exec -i "$1" pg_restore -U postgres -d postgres < "$2" >> "$W/restore" 2>&1 || {
    grep -A2 -i error "$W/restore" | head -12
    fail "restore of $3"
  }
}
indexes() { sql -d postgres -c "select c.relname from pg_class c join pg_am a on a.oid = c.relam where amname = 'bm25'"; }

cat > "$W/rows.sql" << 'SQL'
\pset null NULL
select 'bulk', t, (select count(*) || ' ' || coalesce(md5(string_agg(id::text, ',' order by id)), '') from bulk where a &&& t or b &&& t or c &&& t) from unnest(array['kaw','biuro','zielona','kowal','FV/12','paliwo','zz']) t;
select 'any', t, (select count(*) || ' ' || coalesce(md5(string_agg(id::text, ',' order by id)), '') from bulk where a ||| t or (b ||| t and (c ||| t or a ||| 'nowa'))) from unnest(array['transport miejska','kawiarnia nowa','jan drukarnia usługi']) t;
select 'transactions', t, (select count(*) || ' ' || coalesce(md5(string_agg(id::text, ',' order by id)), '') from transactions where debtor_name &&& t or creditor_name &&& t or remittance_information_unstructured &&& t) from unnest(array['zus','sp','fv','kaw','prz']) t;
select 'costs', t, (select count(*) || ' ' || coalesce(md5(string_agg(id::text, ',' order by id)), '') from cost_invoices where seller &&& t or seller_display_name &&& t or description &&& t or invoice_identifier &&& t) from unnest(array['sp','fv','usł','kaw']) t;
select 'sales', t, (select count(*) || ' ' || coalesce(md5(string_agg(id::text, ',' order by id)), '') from sales_invoices where buyer_full_name &&& t or item_names &&& t or invoice_number &&& t) from unnest(array['sp','fv','usł','1/']) t;
select 'counterparties', count(*), md5(string_agg(id::text, ',' order by id)) from counterparties where full_name &&& 'sp' or display_name &&& 'sp';
select 'organizations', count(*) from organizations where name &&& 'biu' or nip &&& '12';
select 'projects', count(*) from projects where name &&& 'pr';
SQL
cat > "$W/scores.sql" << 'SQL'
select t || id, pdb.score(id) from unnest(array['kawiarnia nowa', 'drukarnia']) t, lateral (select id from bulk where a ||| t) x where false;
select 'k' || id, pdb.score(id) from bulk where a ||| 'kawiarnia nowa' order by 1;
select 'd' || id, pdb.score(id) from bulk where a ||| 'drukarnia' or b ||| 'jan' order by 1;
select 'c' || id, pdb.score(id) from counterparties where full_name &&& 'sp' or display_name &&& 'sp' order by 1;
SQL
sed -i 1d "$W/scores.sql"
search() { # name
  : > "$W/stderr"
  sql -d postgres < "$W/rows.sql" > "$W/$1.rows"
  sql -d postgres < "$W/scores.sql" > "$W/$1.scores"
  if grep -q ERROR "$W/stderr"; then grep ERROR "$W/stderr" | head -3; fail "search: $1"; fi
}
same_rows() { cmp -s "$W/before.rows" "$W/$1.rows"; }
compare() { # name
  same_rows "$1" || { fail "other rows: $1"; diff "$W/before.rows" "$W/$1.rows" | head -6; }
  join -t '|' "$W/before.scores" "$W/$1.scores" | awk -F '|' -v all="$(wc -l < "$W/before.scores")" '
    { d = $2 - $3; if (d < 0) d = -d; if (d > worst) worst = d; if (d > 0.01 * $2 + 0.001) bad++ }
    END { printf "scores: %d of %d compared, largest difference %.5f\n", NR, all, worst; exit bad > 0 || NR != all }' ||
    fail "scores differ: $1"
}
schema() { podman exec "$1" pg_dump -U postgres -d postgres -s 2> /dev/null | grep -v '^\\\|^-- Dumped'; }

echo "== The old version with the seeds and 60 000 more rows"
start rehearsal rehearsal "$OLD"
for database in postgres paradedb template1; do
  sql -d $database -tc "select 1 from pg_extension where extname = 'pg_search'" | grep -q 1 && echo $database
done > "$W/databases"
podman exec firmowid-main-postgres pg_dump -U postgres -d "$DATABASE" -Fc > "$W/seeds.dump" || fail "pg_dump of the seeds"
restore rehearsal "$W/seeds.dump" "the seeds"
sql -d postgres -q << 'SQL'
create table bulk (id uuid primary key, a text, b text, c text);
select setseed(0.42);
insert into bulk select md5('r'||g)::uuid, (array['Kawiarnia','Biuro','Transport','Drukarnia','Hurtownia','Piekarnia'])[1+(random()*5)::int]||' '||(array['Północ','Zielona','Miejska','Nowa','Cyfrowa'])[1+(random()*4)::int]||' '||(g%997), (array['Sp. z o.o.','S.A.','Jan Kowalski','Anna Nowak'])[1+(random()*3)::int], 'FV/'||g||'/2026 zapłata za '||(array['usługi','towar','najem','paliwo'])[1+(random()*3)::int] from generate_series(1,60000) g;
create index bulk_idx on bulk using bm25 (id,a,b,c) with (key_field=id, text_fields='{"a":{"tokenizer":{"type":"ngram","min_gram":2,"max_gram":3,"prefix_only":false}},"b":{"tokenizer":{"type":"ngram","min_gram":2,"max_gram":4,"prefix_only":false}},"c":{"tokenizer":{"type":"ngram","min_gram":2,"max_gram":6,"prefix_only":true}}}');
insert into bulk select md5('x'||g)::uuid, 'Kawiarnia późniejsza '||g, 'S.A.', 'FV/x'||g from generate_series(1,500) g;
delete from bulk where id in (select md5('r'||g)::uuid from generate_series(1,60000,50) g);
analyze;
SQL
search before
echo "bm25 indexes: $(indexes | wc -l), rows of the search report: $(wc -l < "$W/before.rows")"
podman exec rehearsal pg_dump -U postgres -d postgres -Fc > "$W/old.dump" 2> /dev/null
schema rehearsal > "$W/old.schema"

echo "== Upgrade"
began=$(date +%s)
podman stop -t 60 rehearsal > /dev/null && podman rm rehearsal > /dev/null
podman volume create rehearsal-copy > /dev/null
podman run --rm --entrypoint sh -u 0 -v rehearsal:/from:ro -v rehearsal-copy:/to "$OLD" -c 'cp -a /from/. /to/' || fail "copy of the volume"
start rehearsal rehearsal "$NEW"
for database in $(cat "$W/databases"); do
  sql -d "$database" -c 'alter extension pg_search update' > /dev/null || fail "ALTER EXTENSION in $database"
  # Without ALTER EXTENSION every search below still answers right: only these versions show it.
  catalog=$(sql -d "$database" -c "select extversion from pg_extension where extname = 'pg_search'")
  library=$(sql -d "$database" -c 'select version from pdb.version_info()')
  echo "$database: pg_search $catalog in the catalog, $library in the library"
  [ -n "$catalog" ] && [ "$catalog" = "$library" ] || fail "pg_search in $database: $catalog in the catalog, $library in the library"
done
echo "seconds: $(($(date +%s) - began))"
search upgraded
needs_reindex=0
same_rows upgraded || needs_reindex=1
[ $needs_reindex = 1 ] || compare upgraded
schema rehearsal > "$W/new.schema"
diff "$W/old.schema" "$W/new.schema" | head -20

echo "== Writes and reindex"
found=$(sql -d postgres -q -c "insert into bulk values (md5('w')::uuid, 'Zebra Testowa', 'S.A.', 'FV/w')" -c "select count(*) from bulk where a &&& 'zebra'")
sql -d postgres -q -c "update bulk set a = 'Lampart' where id = md5('w')::uuid"
gone=$(sql -d postgres -c "select count(*) from bulk where a &&& 'zebra'")
sql -d postgres -q -c "delete from bulk where id = md5('w')::uuid" -c "vacuum bulk"
[ "$found/$gone" = 1/0 ] || fail "a written row is found $found times, after its change $gone"
for index in $(indexes); do sql -d postgres -c "reindex index \"$index\"" > /dev/null || fail "reindex $index"; done
search reindexed
compare reindexed
[ $needs_reindex = 0 ] || fail "REINDEX needed"
podman logs rehearsal 2>&1 | grep -E 'PANIC|FATAL|terminated by signal' | grep -v 'the database system is' | sort | uniq -c | head -5 > "$W/log"
[ ! -s "$W/log" ] || { cat "$W/log"; fail "errors in the server's log"; }

echo "== A dump of the old version on the new one"
start restored restored "$NEW"
restore restored "$W/old.dump" "the dump"
search restored
compare restored

echo "== The way back: the copied volume on the old version"
podman rm -f rehearsal > /dev/null
start rehearsal rehearsal-copy "$OLD"
search back
compare back

[ $failed = 0 ] && echo PASSED
exit $failed
