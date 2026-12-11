#!/usr/bin/env bash
# Runs on the isolated CI build runner; no production environment or paid APIs.
set -Eeuo pipefail
export SANDBOX_RUNNER_TOKEN
SANDBOX_RUNNER_TOKEN="$(python3 -c 'import secrets; print(secrets.token_hex(32))')"
combined_pid=
default_owner=com.xiaoqi.ci-stdio-sandbox
combined_owner=com.xiaoqi.ci-stdio-combined
cleanup() {
  local item owner
  if [[ -n "$combined_pid" ]]; then kill "$combined_pid" 2>/dev/null || true; fi
  docker rm -f xiaoqi-stdio-gate-probe xiaoqi-stdio-restart-probe xiaoqi-stdio-api-before xiaoqi-stdio-api-after xiaoqi-stdio-combined-probe xiaoqi-stdio-combined-runner xiaoqi-stdio-gate-runner >/dev/null 2>&1 || true
  if [[ -n "$combined_pid" ]]; then wait "$combined_pid" 2>/dev/null || true; fi
  for owner in "$default_owner" "$combined_owner"; do
    for item in $(docker ps -aq --filter "label=$owner=true"); do docker rm -f "$item" >/dev/null || true; done
    for item in $(docker network ls -q --filter "label=$owner=true"); do docker network rm "$item" >/dev/null || true; done
    for item in $(docker volume ls -q --filter "label=$owner=true"); do docker volume rm "$item" >/dev/null || true; done
  done
  docker network rm xiaoqi-stdio-gate xiaoqi-stdio-combined >/dev/null 2>&1 || true
  docker volume rm xiaoqi-stdio-gate-results xiaoqi-stdio-combined-results xiaoqi-stdio-api-state >/dev/null 2>&1 || true
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

start_runner() {
  local base="$1" owner="$2" attempt
  docker network create "$base" >/dev/null
  docker run --detach --name "$base-runner" --network "$base" \
    --volume "$base-results:/var/lib/xiaoqi-runner" \
    --volume /var/run/docker.sock:/var/run/docker.sock:ro --env SANDBOX_RUNNER_TOKEN \
    --env "XIAOQI_SANDBOX_OWNER_LABEL=$owner" \
    --env XIAOQI_SANDBOX_IMAGE=xiaoqi-code-sandbox:local \
    --env XIAOQI_SANDBOX_PROXY_IMAGE=xiaoqi-sandbox-proxy:local \
    xiaoqi-sandbox-runner:local >/dev/null
  for attempt in {1..30}; do
    if docker exec "$base-runner" python3 -c 'import urllib.request; urllib.request.urlopen("http://127.0.0.1:8090/health",timeout=2).close()' >/dev/null 2>&1; then return 0; fi
    sleep 1
  done
  docker logs --tail 80 "$base-runner"
  return 1
}

run_probe() {
  local base="$1" mode="$2"
  timeout --kill-after=30s 600 docker run --rm --name "$base-probe" --network "$base" \
    --env SANDBOX_RUNNER_TOKEN --env "SANDBOX_RUNNER_URL=http://$base-runner:8090" \
    --env DEEPSEEK_API_KEY=stdio-fixture --env DEEPSEEK_BASE_URL=http://127.0.0.1:40443/v1 \
    --entrypoint /app/bin/verify_stdio_runtime xiaoqi-genkit-server:local "$mode"
}

mark() { printf 'STDIO_PHASE %s %s\n' "$(date -u +%FT%TZ)" "$1"; }
# Each runner has one execution slot. Use separate journals, Docker ownership
# labels and networks so the long install and restart probes cannot interfere.
start_runner xiaoqi-stdio-combined "$combined_owner"
mark combined_started
(run_probe xiaoqi-stdio-combined --combined-build && mark combined_done) &
combined_pid=$!
start_runner xiaoqi-stdio-gate "$default_owner"
mark recovery_started
python3 xiaoqi_harness/deploy/verify_runner_restart.py xiaoqi-stdio-gate-runner
python3 xiaoqi_harness/deploy/verify_api_restart.py xiaoqi-stdio-gate-runner
mark core_started
run_probe xiaoqi-stdio-gate --core
mark core_done

combined_status=0
wait "$combined_pid" || combined_status=$?
combined_pid=
if (( combined_status != 0 )); then
  printf 'Parallel Python/npm build probe failed (exit %s)\n' "$combined_status"
  exit "$combined_status"
fi
for owner in "$default_owner" "$combined_owner"; do
  for resource in container network volume; do
    case "$resource" in
      container) remaining="$(docker ps -aq --filter "label=$owner=true")";;
      network) remaining="$(docker network ls -q --filter "label=$owner=true")";;
      volume) remaining="$(docker volume ls -q --filter "label=$owner=true")";;
    esac
    [[ -z "$remaining" ]] || { printf 'SANDBOX_RESOURCE_LEAK type=%s owner=%s\n' "$resource" "$owner"; exit 1; }
  done
done
printf 'SANDBOX_RESOURCES_CLEAN\n'
