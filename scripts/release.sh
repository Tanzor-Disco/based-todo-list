#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
export COMPOSE_PROJECT_NAME=${COMPOSE_PROJECT_NAME:-todo-lab3-good}
export COMPOSE_FILE=compose.deploy.good.yaml
export POSTGRES_USER=todo POSTGRES_DB=todo
: "${POSTGRES_PASSWORD:?Set POSTGRES_PASSWORD to the deployment database password}"
state="${XDG_STATE_HOME:-$HOME/.local/state}/$COMPOSE_PROJECT_NAME"
url=http://127.0.0.1:18081/health
mkdir -p "$state" deploy-evidence
exec 9<"$state"
flock -n 9 || { echo "Deployment already in progress: $COMPOSE_PROJECT_NAME" >&2; exit 1; }

docker() {
  command docker "$@" 9>&-
}

remember() {
  printf '%s\n' "$2" > "$state/$1.tmp"
  mv "$state/$1.tmp" "$state/$1"
}

action=${1:-}
case "$action" in
  deploy) : "${APP_IMAGE:?Set APP_IMAGE to the published digest}" ;;
  break) APP_IMAGE=$(cat "$state/healthy") ;;
  rollback) APP_IMAGE=$(cat "$state/rollback") ;;
  *) echo 'Usage: bash scripts/release.sh deploy|break|rollback'; exit 2 ;;
esac
export APP_IMAGE
[[ $APP_IMAGE =~ @sha256:[0-9a-f]{64}$ ]] || { echo 'Expected image by digest'; exit 1; }
echo "$action: $APP_IMAGE"
started=$(date +%s%3N)

if [[ $action == break ]]; then
  broken_image="localhost/$COMPOSE_PROJECT_NAME:broken"
  docker build --build-arg "BASE_IMAGE=$APP_IMAGE" -t "$broken_image" - < backend/Dockerfile.broken
  curl -fsSi --max-time 5 "$url"
  remember rollback "$APP_IMAGE"
  APP_IMAGE=$broken_image docker compose -f "$COMPOSE_FILE" -f compose.deploy.broken.yaml up -d --no-deps --force-recreate backend
  sleep 6
  docker compose ps
  curl -fsSi --max-time 5 "$url"
  echo 'Unexpected success: backend is still responding'
  exit 1
fi

if [[ $action == deploy ]]; then
  if [[ -s $state/healthy && $(cat "$state/healthy") != "$APP_IMAGE" ]]; then
    remember rollback "$(cat "$state/healthy")"
  fi
  docker compose up -d --wait --wait-timeout 120
else
  docker compose up -d --no-deps --force-recreate --wait --wait-timeout 120 backend
fi

curl -fsSi --max-time 10 "$url" | tee deploy-evidence/health.txt
elapsed=$(( $(date +%s%3N) - started ))
remember healthy "$APP_IMAGE"
printf '%s\n' "$APP_IMAGE" > deploy-evidence/image.txt
printf '%s: %d ms\n' "$action" "$elapsed" | tee deploy-evidence/timing.txt
docker compose ps | tee deploy-evidence/containers.txt
