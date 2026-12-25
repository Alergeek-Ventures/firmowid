#!/bin/sh
# Builds Firmowid from this checkout and starts it on this computer: http://localhost:4000.
# The first run writes the settings and keys to deployment/.env; later runs keep them.
set -eu

cd "$(dirname "$0")/.."
env_file=deployment/.env

# `mix dev.down` deletes the volumes of a project named after a branch; no branch gives this name.
export COMPOSE_PROJECT_NAME=firmowid_self_hosted
app=$COMPOSE_PROJECT_NAME-app

if docker compose version >/dev/null 2>&1; then
  engine=docker
elif podman compose version >/dev/null 2>&1; then
  engine=podman
else
  echo "Potrzebujesz Dockera albo Podmana z poleceniem compose." >&2
  exit 1
fi

if ! SOURCE_COMMIT=$(git rev-parse HEAD 2>/dev/null); then
  echo "Potrzebujesz gita i repozytorium pobranego przez git clone." >&2
  exit 1
fi
export SOURCE_COMMIT

random_base64() { head -c "$1" /dev/urandom | base64 | tr -d '\n'; }
random_hex() { head -c "$1" /dev/urandom | od -An -tx1 | tr -d ' \n'; }

if [ ! -e "$env_file" ]; then
  # New keys would not open the data of an earlier run.
  if $engine volume inspect "${COMPOSE_PROJECT_NAME}_postgres_data" >/dev/null 2>&1; then
    echo "Brakuje $env_file, a baza z poprzedniego uruchomienia istnieje. Przywróć kopię tego pliku." >&2
    exit 1
  fi

  password=$(random_hex 24)
  (
    umask 077
    cat >"$env_file.new" <<EOF
SELF_HOSTED=true
PHX_URL=http://localhost:4000
MCP_RESOURCE_URL=http://localhost:4000/mcp
KSEF_ENV=test
SENTRY_DSN=disabled
SECRET_KEY_BASE=$(random_base64 48)
OAUTH2_SIGNING_SECRET=$(random_base64 48)
CLOAK_VAULT_KEY=$(random_base64 32)
POSTGRES_PASSWORD=$password
DATABASE_URL=ecto://postgres:$password@db:5432/firmowid
AWS_ACCESS_KEY_ID=$(random_hex 10)
AWS_SECRET_ACCESS_KEY=$(random_hex 20)
S3_HOST=localhost
S3_SCHEME=http://
S3_PORT=8333
GOTENBERG_URL=http://gotenberg:3000
EOF
  )
  mv "$env_file.new" "$env_file"
fi

# Podman's compose keeps a running container when only its image or .env changed.
$engine compose --env-file "$env_file" -f local/compose.yml -f deployment/compose.self-host.yml \
  up -d --build --force-recreate

# Asked inside the container, as another program may answer on this computer's port 4000.
attempts=0
until $engine exec "$app" curl -fs http://localhost:4000/health >/dev/null 2>&1; do
  attempts=$((attempts + 1))
  running=$($engine inspect -f '{{.State.Running}}' "$app" 2>/dev/null || true)
  if [ "$running" != true ] || [ "$attempts" -ge 90 ]; then
    echo "Firmowid nie wystartował. Logi: $engine logs $app" >&2
    exit 1
  fi
  sleep 2
done

echo "Firmowid działa: http://localhost:4000"
echo "Kod logowania znajdziesz w logach:"
echo "  $engine logs $app 2>&1 | grep -A 11 'New email delivered'"
