#!/bin/sh
# Usage: ./check.sh [--no-run] [project ...]
cd "$(dirname "$0")" && exec docker run --rm -v "$PWD:/repo" -v 5head-cache:/cache 5head bun suite/check.ts "$@"
