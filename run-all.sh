#!/bin/sh
# Sets up, builds and checks everything, then runs every benchmark and writes the report.
# Finished benchmarks are skipped, so after an interruption just run it again.
# Usage: ./run-all.sh [--check-only]
set -e
cd "$(dirname "$0")"
stop() { echo "STOP: $1" >&2; exit 1; }
step() { printf '\n== %s  (%s)\n' "$1" "$(date +%H:%M)"; }
toolbox() { docker run --rm -v "$PWD:/repo" -v 5head-cache:/cache 5head "$@"; }

step 'Machine'
command -v bun >/dev/null || stop 'Bun is missing. Install it with: brew install oven-sh/bun/bun'
docker info >/dev/null 2>&1 || stop 'Docker is not running. Start Docker Desktop.'
[ "$(docker info --format '{{.NCPU}}')" -ge 8 ] || stop 'Docker needs 8 CPUs or more: Docker Desktop, Settings, Resources.'
[ "$(docker info --format '{{.MemTotal}}')" -ge 6000000000 ] || stop 'Docker needs 6 GB of memory or more: Docker Desktop, Settings, Resources.'
if [ "$1" != --check-only ]; then
  pmset -g batt | grep -q 'AC Power' || stop 'Plug the power adapter in.'
  ! pmset -g | grep -Eq '(lowpowermode|powermode) +1' || stop 'Turn Low Power Mode off: System Settings, Battery.'
  others=$(docker ps --format '{{.Names}}' | grep -v '^5head-' || true)
  [ -z "$others" ] || stop "Other containers are running and would disturb the numbers: $(echo $others)"
fi

step 'Image and database'
docker build -q -t 5head . >/dev/null
docker network inspect 5head >/dev/null 2>&1 || docker network create 5head >/dev/null
docker rm -f 5head-db >/dev/null 2>&1 || true
# In memory and without fsync, so that the runtimes are measured and not the disk.
docker run -d --name 5head-db --network 5head --tmpfs /var/lib/postgresql:size=2g --shm-size 512m -e POSTGRES_PASSWORD=5head \
  -v "$PWD/exchange/db:/db:ro" -v "$PWD/exchange/db/init.sh:/docker-entrypoint-initdb.d/init.sh:ro" postgres:19.0-trixie \
  -c shared_preload_libraries=pg_stat_statements -c fsync=off -c synchronous_commit=off -c full_page_writes=off \
  -c shared_buffers=512MB -c max_connections=300 -c autovacuum=off >/dev/null
# The entrypoint runs init.sh on a private server first. Only the real one listens on TCP.
until docker exec 5head-db pg_isready -q -h 127.0.0.1 -U postgres; do sleep 1; done

step 'Build'
toolbox sh -c 'cd bench && cargo build --release --locked -q && mkdir -p /repo/out && cp $CARGO_TARGET_DIR/release/bench /repo/out/bench'
toolbox sh exchange/build.sh >/dev/null
toolbox sh servers/build.sh >/dev/null
toolbox sh -c 'cd suite && bun install --frozen-lockfile >/dev/null'

step 'Check: every runtime must give the same answers'
./exchange/conformance.sh
toolbox bun servers/check.ts
./check.sh
[ "$1" != --check-only ] || { echo 'All checks passed.'; exit 0; }

results=$(bun -e 'import { RESULTS } from "./bench/machine.ts"; console.log(RESULTS)')
sleep 60 # lets the machine cool down after the builds
for benchmark in batch coldstart exchange warmup bid push density; do
  # batch looks for itself which projects have no result yet
  [ $benchmark = batch ] || [ ! -f "$results/$benchmark.json" ] || { echo "$benchmark: already done"; continue; }
  step "Benchmark: $benchmark"
  caffeinate -ims bun bench/run.ts $benchmark
done

step 'Report'
bun bench/report.ts
echo "Everything is in $results"
