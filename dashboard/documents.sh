#!/bin/sh
# Writes the dashboard's documents to out/dashboard/doc.
# Usage: dashboard/documents.sh <projects.json asset url> <measures.json asset url>
set -e
cd "$(dirname "$0")/.." && mkdir -p out/dashboard/doc && cd out/dashboard/doc
now=$(date -u +%FT%TZ)
dataset() {
  printf '{"title":"%s","description":"%s","source":{"kind":"file","url":"%s","name":"%s.json","format":"json"},"updated":{"at":"%s","by":"bench/report.ts"},"schedule":"After each finished check or benchmark"}\n' \
    "$2" "$3" "$4" "$1" "$now" > "$1.json"
}
dataset projects 'Projects and their main number' 'Every project, whether its check passed, and its main number in each runtime.' "$1"
dataset measures 'Service benchmarks' 'Start-up, load, memory and size measurements, medians over the repetitions.' "$2"
echo '{"title":"5head runtime race"}' > meta.json
python3 -c 'import json;json.dump({"text":open("../../../dashboard/index.html").read()},open("index.json","w"))'
