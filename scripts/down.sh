#!/usr/bin/env bash
set -euo pipefail

usage() {
  printf 'Usage: %s [--purge]\n' "$0" >&2
}

if [[ "$#" -gt 1 ]] || { [[ "$#" -eq 1 ]] && [[ "$1" != "--purge" ]]; }; then
  usage
  exit 2
fi

purge=false
if [[ "${1:-}" == "--purge" ]]; then
  purge=true
fi

command -v docker >/dev/null 2>&1 || {
  printf 'ERROR: Docker is required.\n' >&2
  exit 1
}

for name in proxy-gateway frontend orders inventory catalog postgres; do
  if docker container inspect "$name" >/dev/null 2>&1; then
    state="$(docker inspect --format '{{.State.Status}}' "$name")"
    if [[ "$state" != "created" && "$state" != "exited" && "$state" != "dead" ]]; then
      docker stop --time 10 "$name" >/dev/null
    fi
    docker rm "$name" >/dev/null
    printf 'Removed container %s\n' "$name"
  fi
done

for name in edge-net frontend-net backend-net; do
  if docker network inspect "$name" >/dev/null 2>&1; then
    docker network rm "$name" >/dev/null
    printf 'Removed network %s\n' "$name"
  fi
done

if [[ "$purge" == "true" ]]; then
  if docker volume inspect pgdata >/dev/null 2>&1; then
    docker volume rm pgdata >/dev/null
    printf 'Removed volume pgdata\n'
  fi
else
  printf 'Preserved volume pgdata. Use --purge to delete it.\n'
fi
