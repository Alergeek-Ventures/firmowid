#!/usr/bin/env bash
# Browser check: boots the production image on a Docker network without a way out, seeds it
# inside the release and opens its pages in the runner's Chrome (check.mjs).
#
#   run.sh services   start PostgreSQL and object storage in the background
#   run.sh check      wait for them, start the image "browser-check:app", seed, run the check
#
# Every value below is generated here or is a placeholder; the job has no secrets.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$PWD
work=${RUNNER_TEMP:-/tmp}/browser-check
mkdir -p "$work/out"
# Words the local services are started with; nothing here is a credential of anything real.
db_word=postgres
s3_word=test
placeholder=browser_check

services() {
  local paradedb seaweedfs
  paradedb=$(grep 'image:.*paradedb/paradedb' local/compose.yml | sed 's/.*image: *//')
  seaweedfs=$(sed -n 's/^FROM //p' deployment/Containerfile.seaweedfs)
  # Internal: containers reach each other and nothing else, so the release cannot call a real
  # third party (it asks a bank API for a token as soon as it starts).
  docker network create --internal browser-check > /dev/null
  # shellcheck disable=SC2016 # The inner shell expands its own positional parameters.
  nohup sh -c '
    docker pull -q "$1" > /dev/null && docker run -d --name db --network browser-check \
      -e POSTGRES_USER=postgres -e "POSTGRES_PASSWORD=$3" -e POSTGRES_DB=postgres \
      -e POSTGRES_INITDB_ARGS=--no-sync -e PDB_TUNE=false \
      --health-cmd "pg_isready -U postgres" --health-interval 1s --health-timeout 5s --health-retries 60 "$1" \
      postgres -c fsync=off -c synchronous_commit=off -c full_page_writes=off -c paradedb.planner_warnings=off
    docker pull -q "$2" > /dev/null && docker run -d --name s3 --network browser-check \
      -e AWS_ACCESS_KEY_ID=test -e "AWS_SECRET_ACCESS_KEY=$4" "$2" server -s3
    echo "services started"
  ' services "$paradedb" "$seaweedfs" "$db_word" "$s3_word" > "$work/services.log" 2>&1 &
}

# A failure of the rig itself (not of a page) ends the job with a message that says so.
broken() {
  echo "::error::Browser check could not run: $1"
  exit 1
}

check() {
  local db=none code=000 app_ip s3_ip forwarder rc
  cd "$work" || exit 1
  for _ in $(seq 480); do
    db=$(docker inspect -f '{{.State.Health.Status}}' db 2> /dev/null || true)
    if [ "$db" = healthy ] && docker exec db bash -c 'exec 3<> /dev/tcp/s3/8333' 2> /dev/null; then break; fi
    sleep 0.5
  done
  cat services.log
  [ "$db" = healthy ] || broken "PostgreSQL did not start ($db)"
  if docker run --rm --network browser-check --entrypoint curl browser-check:app -sS -m 6 -o /dev/null https://example.com 2> /dev/null; then
    broken "the internal network reaches the internet"
  fi

  printf '%s\n' \
    PHX_URL=http://localhost:4000 \
    MCP_RESOURCE_URL=http://localhost:4000/mcp \
    "SECRET_KEY_BASE=$(openssl rand -base64 48)" \
    "CLOAK_VAULT_KEY=$(openssl rand -base64 32)" \
    "OAUTH2_SIGNING_SECRET=$(openssl rand -base64 48)" \
    KSEF_ENV=test \
    "STRIPE_SECRET_KEY=sk_test_$placeholder" \
    "STRIPE_WEBHOOK_SECRET=whsec_$placeholder" \
    BILLING_SELLER_ORGANIZATION_ID=00000000-0000-0000-0000-000000000000 \
    GOTENBERG_URL=http://gotenberg:3000 \
    SENTRY_DSN=disabled \
    "DATABASE_URL=ecto://postgres:$db_word@db/browser_check" \
    S3_HOST=s3 S3_PORT=8333 S3_SCHEME=http:// AWS_ACCESS_KEY_ID=test "AWS_SECRET_ACCESS_KEY=$s3_word" \
    "SOURCE_COMMIT=${SOURCE_COMMIT:-unknown}" > app.env

  docker exec db createdb -U postgres browser_check || broken "no database"
  docker run --rm --network browser-check --env-file app.env browser-check:app /app/bin/migrate > migrate.log 2>&1 ||
    { tail -n 30 migrate.log | cut -c 1-300; broken "the migrations failed on an empty database"; }
  docker run -d --name app --network browser-check --env-file app.env browser-check:app > /dev/null
  # No Gotenberg container here (its image downloads fonts while it builds, and no visited page
  # renders a PDF), so the health endpoint answers 502 once the release serves: both codes mean
  # it is up.
  for _ in $(seq 480); do
    code=$(docker exec app curl -s -o /dev/null -w '%{http_code}' -m 3 http://127.0.0.1:4000/health 2> /dev/null || true)
    [[ "$code" =~ ^(200|502)$ ]] && break
    [ "$(docker inspect -f '{{.State.Running}}' app)" = true ] || break
    sleep 0.25
  done
  if ! [[ "$code" =~ ^(200|502)$ ]]; then
    docker logs --tail 80 app 2>&1 | cut -c 1-300
    broken "the release did not start (health $code)"
  fi
  docker exec app /app/bin/firmowid rpc 'Code.require_file(Path.join(:code.priv_dir(:firmowid), "repo/seeds.exs")); IO.puts("SEEDS_DONE")' > seeds.log 2>&1
  grep -q SEEDS_DONE seeds.log || { tail -n 25 seeds.log | cut -c 1-300; broken "the seeds did not run in the release"; }

  # The origin must be the one PHX_URL names, so a forwarder listens on localhost:4000.
  app_ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' app)
  python3 -I "$here/forward.py" "$app_ip" &
  forwarder=$!
  sleep 0.5
  curl -fsS -m 10 -o /dev/null http://localhost:4000/zaloguj || broken "the runner cannot reach the release"

  # playwright-core drives the Chrome that the runner image ships; no browser is downloaded.
  cp "$here/package.json" "$here/package-lock.json" "$work/"
  PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1 npm ci --no-audit --no-fund --loglevel=error || broken "npm ci failed"

  # The account the seeds create, read from the seed source instead of repeated here.
  SEED_EMAIL=$(grep -o -m 1 'register\.("[^"]*")' "$repo/priv/repo/seeds/bytecraft.exs" | cut -d '"' -f 2)
  SEED_WORD=$(grep -o -m 1 'hash_pwd_salt("[^"]*")' "$repo/priv/repo/seeds/bytecraft.exs" | cut -d '"' -f 2)
  export SEED_EMAIL SEED_WORD
  [ -n "$SEED_EMAIL" ] && [ -n "$SEED_WORD" ] || broken "the seed source no longer names the first account"

  # Presigned storage links name the host "s3", which only the containers resolve: Chrome is
  # told where it is, so pictures and previews load as they do for a user.
  s3_ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' s3)
  [ -n "$s3_ip" ] || broken "object storage did not start"
  BASE_URL=http://localhost:4000 OUT_DIR="$work/out" PW_DIR="$work" CHROME_BIN="$(command -v google-chrome || true)" \
    CHROME_ARGS="--host-resolver-rules=MAP s3 $s3_ip" \
    KNOWN_FILE="$here/known.tsv" FAIL_ON_FINDINGS=1 timeout 600 node "$here/check.mjs" | tee "$work/out/check.log"
  rc=${PIPESTATUS[0]}
  kill "$forwarder" 2> /dev/null
  {
    echo "### Browser check"
    echo '~~~'
    grep -E '^(BROWSER|LOOP|FINDING|KNOWN|FINDINGS|PHASES_MS)' "$work/out/check.log" | cut -c 1-400 | head -n 80
    echo '~~~'
  } >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
  docker logs app 2>&1 | grep -E '\[(error|warning)\]' |
    sed -E 's/^[0-9:.]+ //; s/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/<uuid>/g; s/[0-9]+/N/g' |
    cut -c 1-220 | sort | uniq -c | sort -rn | head -n 40 > "$work/out/server-log-summary.txt"
  [ "$rc" = 2 ] && broken "Chrome did not start"
  [ "$rc" = 124 ] && broken "the pages were not all opened within 10 minutes"
  exit "$rc"
}

case "${1:-}" in
  services) services ;;
  check) check ;;
  *) echo "usage: run.sh services|check" >&2; exit 64 ;;
esac
