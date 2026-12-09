#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="$ROOT_DIR/.env"
TAG="${TAG:-1.0.0}"

fail() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

command -v docker >/dev/null 2>&1 || fail "Docker is required."
[[ -f "$ENV_FILE" ]] || fail "Missing $ENV_FILE. Copy .env.example to .env and configure it."
[[ -f "$ROOT_DIR/db/init.sql" ]] || fail "Missing database initializer at db/init.sql."
[[ "$TAG" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}$ ]] || fail "Invalid Docker image tag: $TAG"

images=(
  "catalog:$TAG"
  "inventory:$TAG"
  "orders:$TAG"
  "frontend:$TAG"
  "proxy-gateway:$TAG"
)

for image in "${images[@]}"; do
  if ! docker image inspect "$image" >/dev/null 2>&1; then
    fail "Image $image is missing. Build all five application images with TAG=$TAG first."
  fi
done

ensure_network() {
  local name="$1"
  local internal="${2:-false}"

  if ! docker network inspect "$name" >/dev/null 2>&1; then
    if [[ "$internal" == "true" ]]; then
      docker network create --internal "$name" >/dev/null
    else
      docker network create "$name" >/dev/null
    fi
    printf 'Created network %s\n' "$name"
  fi
}

ensure_network edge-net
ensure_network frontend-net
ensure_network backend-net true

if ! docker volume inspect pgdata >/dev/null 2>&1; then
  docker volume create pgdata >/dev/null
  printf 'Created volume pgdata\n'
fi

remove_existing_container() {
  local name="$1"
  local state

  if docker container inspect "$name" >/dev/null 2>&1; then
    state="$(docker inspect --format '{{.State.Status}}' "$name")"
    if [[ "$state" != "created" && "$state" != "exited" && "$state" != "dead" ]]; then
      docker stop --time 10 "$name" >/dev/null
    fi
    docker rm "$name" >/dev/null
    printf 'Removed existing container %s\n' "$name"
  fi
}

for container in proxy-gateway frontend orders inventory catalog postgres; do
  remove_existing_container "$container"
done

show_failure_logs() {
  local name="$1"
  printf 'Last 20 log lines from %s:\n' "$name" >&2
  docker logs --tail 20 "$name" >&2 || true
}

wait_for_health() {
  local name="$1"
  local deadline=$((SECONDS + 60))
  local status="unknown"

  printf 'Waiting for %s to become healthy (up to 60 seconds)...\n' "$name"
  while (( SECONDS < deadline )); do
    if ! status="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}missing{{end}}' "$name" 2>/dev/null)"; then
      printf 'ERROR: Could not inspect health for %s.\n' "$name" >&2
      show_failure_logs "$name"
      return 1
    fi

    case "$status" in
      healthy)
        printf '%s is healthy.\n' "$name"
        return 0
        ;;
      unhealthy)
        printf 'ERROR: %s reported unhealthy.\n' "$name" >&2
        show_failure_logs "$name"
        return 1
        ;;
      missing)
        printf 'ERROR: %s has no Docker healthcheck configured.\n' "$name" >&2
        show_failure_logs "$name"
        return 1
        ;;
    esac

    sleep 2
  done

  printf 'ERROR: Timed out waiting for %s after 60 seconds (status: %s).\n' \
    "$name" "$status" >&2
  show_failure_logs "$name"
  return 1
}

start_backend() {
  local name="$1"
  local image="$2"

  docker create \
    --name "$name" \
    --network backend-net \
    --restart unless-stopped \
    --env-file "$ENV_FILE" \
    "$image" >/dev/null
  docker network connect frontend-net "$name"
  docker start "$name" >/dev/null
  wait_for_health "$name"
}

printf 'Starting ShopLite with image tag %s\n' "$TAG"

docker create \
  --name postgres \
  --network backend-net \
  --restart unless-stopped \
  --env-file "$ENV_FILE" \
  --mount "type=volume,source=pgdata,target=/var/lib/postgresql/data" \
  --mount "type=bind,source=$ROOT_DIR/db/init.sql,target=/docker-entrypoint-initdb.d/init.sql,readonly" \
  --health-cmd "pg_isready -h 127.0.0.1 -p 5432" \
  --health-interval 5s \
  --health-timeout 3s \
  --health-start-period 5s \
  --health-retries 12 \
  postgres:17.12-alpine3.25 >/dev/null
docker start postgres >/dev/null
wait_for_health postgres

start_backend catalog "catalog:$TAG"
start_backend inventory "inventory:$TAG"
start_backend orders "orders:$TAG"

docker create \
  --name frontend \
  --network frontend-net \
  --restart unless-stopped \
  "frontend:$TAG" >/dev/null
docker start frontend >/dev/null
wait_for_health frontend

docker create \
  --name proxy-gateway \
  --network edge-net \
  --restart unless-stopped \
  --env-file "$ENV_FILE" \
  --publish 80:80 \
  "proxy-gateway:$TAG" >/dev/null
docker network connect frontend-net proxy-gateway
docker start proxy-gateway >/dev/null
wait_for_health proxy-gateway

printf 'ShopLite is up. Open the host configured by SERVER_NAME in .env.\n'
