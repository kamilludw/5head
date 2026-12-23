#!/bin/sh
# Builds the seeded template database. Every test and benchmark run clones it: CREATE DATABASE x TEMPLATE seed.
set -e
createdb -U postgres seed
psql -q -v ON_ERROR_STOP=1 -U postgres -d seed -f /db/schema.sql -f /db/seed.sql >/dev/null
psql -q -U postgres -d seed -c 'VACUUM (FREEZE, ANALYZE)'
