#!/usr/bin/env bash
# Boots the production image the Docker job has just built and probes it, before the commit merges.
#
#   scripts/boot-check.sh services   start PostgreSQL, S3 and Gotenberg in the background (before the build)
#   scripts/boot-check.sh run        start the release, let it migrate, probe it
#
# The release runs on a Docker network without a way out: a started release calls the bank API by
# itself (Firmowid.Finances.GoCardless.TokenManager), and a check must not reach a third party.
# Every value in the release's environment is generated here or is a placeholder; no secret is used.
#
# BOOT_CHECK_MODE=check (merge queue): start on the newest seeded database a main build left in
#   $BOOT_CHECK_DIR/dump, so pending migrations run on rows, as in a deploy. Without one, as "seed".
# BOOT_CHECK_MODE=seed (main): start on an empty database, seed it inside the release, and leave
#   the dump in $BOOT_CHECK_DIR/dump for the workflow to cache.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
image=${BOOT_CHECK_IMAGE:-firmowid-app:boot-check}
work=${BOOT_CHECK_DIR:-${RUNNER_TEMP:-/tmp}/boot-check}
mode=${BOOT_CHECK_MODE:-check}
release=${BOOT_CHECK_RELEASE:-${GITHUB_SHA:-unknown}}
network=boot-check
# Words the local services are started with; they protect nothing.
db_word=postgres
s3_word=test
placeholder=boot_check
db_url="ecto://postgres:$db_word@db"
# The account and organization priv/repo/seeds.exs creates (see AGENTS.md, "Local access and seed data").
seed_email=kinga@biurocyfrowe.pl
seed_word=kolejka123456
seed_nip=6161525811
mkdir -p "$work/dump"

now() { date +%s.%N; }
since() { awk -v a="$(now)" -v b="$1" 'BEGIN { printf "%.1f", a - b }'; }
phases=()
phase() { phases+=("$1 $(since "$2") s${3:+: $3}"); echo "== $1 $(since "$2") s${3:+: $3}"; }
failures=()
failed() { echo "::error::Boot check: $1"; failures+=("$1"); }
sql() { docker exec -i db psql -U postgres -d boot_check -v ON_ERROR_STOP=1 "$@"; }
health() { docker exec app curl -s -o /dev/null -w '%{http_code}' -m 3 http://127.0.0.1:4000/health 2> /dev/null || true; }

services() {
  local paradedb seaweedfs
  paradedb=$(grep 'image:.*paradedb/paradedb' local/compose.yml | sed 's/.*image: *//')
  seaweedfs=$(sed -n 's/^FROM //p' deployment/Containerfile.seaweedfs)
  docker network create --internal "$network" > /dev/null
  # shellcheck disable=SC2016 # The inner shell expands its own positional parameters.
  nohup sh -c '
    docker pull -q "$1" > /dev/null && docker run -d --name db --network "$3" \
      -e POSTGRES_USER=postgres -e "POSTGRES_PASSWORD=$4" -e POSTGRES_DB=postgres \
      -e POSTGRES_INITDB_ARGS=--no-sync -e PDB_TUNE=false \
      --health-cmd "pg_isready -U postgres" --health-interval 1s --health-timeout 5s --health-retries 60 "$1" \
      postgres -c fsync=off -c synchronous_commit=off -c full_page_writes=off -c paradedb.planner_warnings=off
    docker pull -q "$2" > /dev/null && docker run -d --name s3 --network "$3" \
      -e AWS_ACCESS_KEY_ID=test -e "AWS_SECRET_ACCESS_KEY=$5" "$2" server -s3
    # The repository own Gotenberg image: upstream plus the invoice fonts.
    docker build -q -f deployment/Containerfile.gotenberg -t boot-check:gotenberg deployment > /dev/null &&
      docker run -d --name gotenberg --network "$3" \
        --health-cmd "curl --fail --silent --show-error http://127.0.0.1:3000/health" --health-interval 1s \
        --health-timeout 5s --health-retries 120 boot-check:gotenberg
    echo "services started"
  ' services "$paradedb" "$seaweedfs" "$network" "$db_word" "$s3_word" > "$work/services.log" 2>&1 &
}

summary() {
  {
    echo "### Boot check: ${1}"
    printf -- '- %s\n' "${phases[@]}"
    [ "${#failures[@]}" -eq 0 ] || printf -- '- **failed: %s**\n' "${failures[@]}"
  } >> "${GITHUB_STEP_SUMMARY:-/dev/stdout}"
}

# An infrastructure problem (a pull, a service) is not a verdict about the release: exit 0 with a warning.
inconclusive() {
  echo "::warning::Boot check inconclusive: $1"
  cat "$work/services.log" 2> /dev/null
  phases+=("inconclusive: $1")
  summary inconclusive
  exit 0
}

run() {
  local t t0 db=none pdf=none source=fresh before=0 after code=000 organization invoices fonts state=none
  t0=$(now)
  cd "$work" || exit 1

  t=$(now)
  for _ in $(seq 240); do
    db=$(docker inspect -f '{{.State.Health.Status}}' db 2> /dev/null || true)
    pdf=$(docker inspect -f '{{.State.Health.Status}}' gotenberg 2> /dev/null || true)
    if [ "$db" = healthy ] && [ "$pdf" = healthy ] && docker exec db bash -c 'exec 3<> /dev/tcp/s3/8333' 2> /dev/null; then break; fi
    sleep 0.5
  done
  phase "services ready" "$t"
  [ "$db" = healthy ] && [ "$pdf" = healthy ] || inconclusive "the services did not start (database: $db, Gotenberg: $pdf)"
  if docker run --rm --network "$network" --entrypoint curl "$image" -sS -m 6 -o /dev/null https://example.com 2> /dev/null; then
    echo "::error::Boot check: the network reaches the internet; not starting the release on it."
    exit 1
  fi

  printf '%s\n' \
    PHX_URL=http://localhost:4000 \
    MCP_RESOURCE_URL=http://localhost:4000/mcp \
    "SECRET_KEY_BASE=$(openssl rand -base64 48)" \
    "CLOAK_VAULT_KEY=$(printf 'boot-check-not-a-secret-key-0001' | base64)" \
    "OAUTH2_SIGNING_SECRET=$(openssl rand -base64 48)" \
    KSEF_ENV=test \
    "STRIPE_SECRET_KEY=sk_test_$placeholder" \
    "STRIPE_WEBHOOK_SECRET=whsec_$placeholder" \
    BILLING_SELLER_ORGANIZATION_ID=00000000-0000-0000-0000-000000000000 \
    GOTENBERG_URL=http://gotenberg:3000 \
    SENTRY_DSN=disabled \
    "DATABASE_URL=$db_url/boot_check" \
    S3_HOST=s3 S3_PORT=8333 S3_SCHEME=http:// AWS_ACCESS_KEY_ID=test "AWS_SECRET_ACCESS_KEY=$s3_word" \
    "SOURCE_COMMIT=$release" > app.env

  # A variable config/runtime.exs requires and this list lacks fails here, with its name.
  t=$(now)
  if ! docker run --rm --network "$network" --env-file app.env "$image" /app/bin/firmowid eval 'IO.puts("CONFIG_OK")' > config.log 2>&1 ||
    ! grep -q CONFIG_OK config.log; then
    failed "the release cannot evaluate its configuration: $(grep -m 1 -F '** (' config.log | cut -c 1-200). Add the variable to scripts/boot-check.sh and to production's secrets."
    summary failed
    exit 1
  fi
  phase "configuration evaluates" "$t"

  t=$(now)
  docker exec db createdb -U postgres boot_check
  if [ "$mode" = check ] && [ -s dump/seeded.dump ]; then
    docker cp dump/seeded.dump db:/tmp/seeded.dump
    # pg_restore reports the schema ParadeDB creates in every database; judge by the result.
    docker exec db pg_restore -U postgres -d boot_check --no-owner /tmp/seeded.dump > restore.log 2>&1
    before=$(sql -Atc 'SELECT count(*) FROM schema_migrations' 2> /dev/null | head -n 1 | tr -dc '0-9')
    if [ "${before:-0}" -gt 0 ]; then
      source=dump
    else
      echo "::warning::Boot check: the dump did not restore; starting from an empty database."
      docker exec db dropdb -U postgres boot_check && docker exec db createdb -U postgres boot_check
      before=0
    fi
  fi
  phase "database" "$t" "$source"

  # Started the way production starts it: Ecto.Migrator applies what is pending.
  t=$(now)
  docker run -d --name app --network "$network" --env-file app.env "$image" > /dev/null
  for _ in $(seq 480); do
    code=$(health)
    [ "$code" = 200 ] && break
    [ "$(docker inspect -f '{{.State.Running}}' app)" = true ] || break
    sleep 0.25
  done
  after=$(sql -Atc 'SELECT count(*) FROM schema_migrations' 2> /dev/null | head -n 1)
  phase "start until /health is 200" "$t" "health $code, migrations $before -> ${after:-?}"
  if [ "$code" != 200 ]; then
    failed "the release did not become healthy (last /health: $code)"
    docker exec app curl -s -m 5 http://127.0.0.1:4000/health | cut -c 1-400
    docker logs --tail 150 app 2>&1 | cut -c 1-300
    summary failed
    exit 1
  fi

  if [ "$source" = fresh ]; then
    t=$(now)
    docker exec app /app/bin/firmowid rpc 'Code.require_file(Path.join(:code.priv_dir(:firmowid), "repo/seeds.exs")); IO.puts("SEEDS_DONE")' > seeds.log 2>&1
    grep -q SEEDS_DONE seeds.log || { failed "priv/repo/seeds.exs did not run in the release"; tail -n 25 seeds.log | cut -c 1-300; }
    phase "seeds" "$t"
  fi

  t=$(now)
  organization=$(sql -Atc "SELECT id FROM organizations WHERE nip = '$seed_nip' LIMIT 1" 2> /dev/null || true)
  invoices=$(sql -Atc "SELECT coalesce(string_agg(id::text, ' '), '') FROM (SELECT s.id FROM sales_invoices s JOIN organizations o ON o.id = s.organization_id WHERE o.nip = '$seed_nip' ORDER BY s.inserted_at LIMIT 3) x" 2> /dev/null || true)
  APP_ADDR=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' app) PUBLIC_URL=http://localhost:4000 \
    EXPECT_RELEASE="$release" SEED_EMAIL="$seed_email" SEED_PASSWORD="$seed_word" ORGANIZATION_ID="$organization" \
    INVOICE_ID="$invoices" PDF_OUT="$work/invoice.pdf" python3 -I "$here/boot_check_probe.py" ||
    failed "a probe failed (the PROBE lines above say which)"
  phase "probes" "$t"

  fonts=""
  if [ -s invoice.pdf ]; then
    docker cp invoice.pdf app:/tmp/invoice.pdf
    fonts=$(docker exec app sh -c 'qpdf --qdf --object-streams=disable /tmp/invoice.pdf /tmp/invoice.qdf 2> /dev/null; grep -a -o "/FontName /[A-Za-z0-9+_-]*" /tmp/invoice.qdf | sed "s|/FontName /||; s|^[A-Z]*+||" | sort -u | tr "\n" " "')
  fi
  echo "fonts embedded in the invoice PDF: ${fonts:-none}"
  case " $fonts" in
    *" Geist-"*) ;;
    *) [ -s invoice.pdf ] && failed "the invoice PDF does not embed Geist (embedded: ${fonts:-none}); see deployment/Containerfile.gotenberg" ;;
  esac

  # Inside the release: NIFs built for musl, the programs the code shells out to, and Oban's real
  # configuration, which tests never start (they run jobs inline, without queues or plugins).
  t=$(now)
  docker exec app /app/bin/firmowid rpc '
    safe = fn f -> try do f.() rescue e -> {:raised, e.__struct__} catch kind, _ -> {:caught, kind} end end
    checks = %{
      vips: safe.(fn -> is_binary(Vix.Vips.version()) end),
      image: safe.(fn -> match?({:ok, _}, Image.new(4, 4)) end),
      mdex: safe.(fn -> MDEx.to_html!("# ok") =~ "ok" end),
      argon2: safe.(fn -> Argon2.verify_pass("x", Argon2.hash_pwd_salt("x")) end),
      executables: safe.(fn -> Enum.all?(~w(qpdf xsltproc timeout head mkfifo sh), &System.find_executable/1) end),
      bounded_command: safe.(fn -> match?({:ok, _, 0}, Firmowid.Blobs.BoundedCommand.run("qpdf", ["--version"], 5_000, 10_000)) end)
    }
    {:ok, mods} = :application.get_key(:firmowid, :modules)
    running = Oban |> Oban.check_all_queues() |> Enum.map(&to_string(&1.queue)) |> MapSet.new()
    workers = for m <- mods, Code.ensure_loaded?(m), function_exported?(m, :__opts__, 0), do: {m, to_string(Keyword.get(m.__opts__(), :queue, :default))}
    orphans = for {m, q} <- workers, not MapSet.member?(running, q), do: {m, q}
    IO.inspect(%{checks: checks, workers: length(workers), queues_running: MapSet.size(running), workers_on_a_queue_nobody_runs: orphans}, label: "INTERNALS", limit: :infinity, width: 200)
    if Enum.all?(Map.values(checks), &(&1 == true)) and orphans == [] and workers != [], do: IO.puts("INTERNALS_OK")
  ' > internals.log 2>&1
  grep -e INTERNALS internals.log | cut -c 1-900
  grep -q INTERNALS_OK internals.log || failed "a check inside the release failed (the INTERNALS line above says which)"
  docker exec app /app/bin/firmowid rpc '{:ok, _job} = Oban.insert(Oban, Firmowid.Core.Workers.ExpungeExpiredAuthRecordsWorker.new(%{}))' > /dev/null 2>&1
  for _ in $(seq 60); do
    state=$(sql -Atc "SELECT state FROM oban.oban_jobs WHERE worker LIKE '%ExpungeExpiredAuthRecordsWorker' ORDER BY id DESC LIMIT 1" 2> /dev/null || true)
    [ "$state" = completed ] && break
    sleep 0.5
  done
  [ "$state" = completed ] || failed "a job inserted into the default queue did not complete (state: $state)"
  phase "inside the release, one job through the queue" "$t"

  if [ "$mode" = seed ] && [ "${#failures[@]}" -eq 0 ]; then
    t=$(now)
    docker stop -t 60 app > /dev/null
    docker exec db pg_dump -U postgres -d boot_check -Fc -f /tmp/seeded.dump && docker cp db:/tmp/seeded.dump dump/seeded.dump
    phase "dump for later merge queue runs" "$t" "$(stat -c %s dump/seeded.dump 2> /dev/null || echo 0) bytes"
    # The workflow caches the dump only when this run wrote one.
    [ -s dump/seeded.dump ] && echo "dump=saved" >> "${GITHUB_OUTPUT:-/dev/null}"
  fi

  phases+=("total $(since "$t0") s")
  if [ "${#failures[@]}" -gt 0 ]; then
    echo "---- the release's errors and warnings ----"
    docker logs app 2>&1 | grep -E '\[(error|warning)\]' | cut -c 1-300 | tail -n 60
    summary failed
    exit 1
  fi
  summary "passed in $(since "$t0") s"
}

case "${1:-}" in
  services) services ;;
  run) run ;;
  *) echo "usage: $0 services|run" >&2; exit 2 ;;
esac
