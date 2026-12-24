#!/bin/sh
# Runs all seven benchmarks several times. Each run has a directory of its own; bench/report.ts averages them.
# Nothing is repeated because of other programs: with several runs, a disturbance hits only some of them.
# Finished benchmarks are skipped, so after an interruption just run it again. Build and check first: ./run-all.sh --check-only
# Usage: [MACHINE=name] bench/repeat.sh <runs>
cd "$(dirname "$0")/.." || exit 1
for RUN in $(seq "$1"); do
  export RUN
  results=$(bun -e 'import { RESULTS } from "./bench/machine.ts"; console.log(RESULTS)')
  for benchmark in batch coldstart exchange warmup bid push density; do
    [ ! -f "$results/$benchmark.json" ] || continue
    echo "run $RUN: $benchmark started $(date +%H:%M)"
    bun bench/run.ts $benchmark --no-repeat || bun bench/run.ts $benchmark --no-repeat || echo "run $RUN: $benchmark FAILED twice"
  done
  echo "run $RUN: complete $(date +%H:%M)"
done
