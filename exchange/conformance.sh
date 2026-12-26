#!/bin/sh
# Starts all variants, each on its own clone of the seed, and runs spec/conformance.ts against them.
# Usage: [NAME=java] exchange/conformance.sh [variant ...]   NAME keeps two that run at the same time apart.
set -e
cd "$(dirname "$0")/.."
name=${NAME:-x}
variants=${*:-node bun bun-aot bun-std bun-std-aot go rust haskell ocaml csharp csharp-aot java java-aot}
targets=
for v in $variants; do
  db=conf_${name}_$(echo $v | tr - _)
  docker exec 5head-db psql -q -U postgres -c "DROP DATABASE IF EXISTS $db WITH (FORCE)" -c "CREATE DATABASE $db TEMPLATE seed"
  case $v in
    node) cmd='node out/exchange/node.mjs' ;;
    bun|bun-std) cmd="bun out/exchange/$v.js" ;;
    csharp) cmd='dotnet out/exchange/csharp/main.dll' ;;
    java) cmd='java -cp out/exchange/java/main.jar:/opt/java-libs/* Main' ;;
    *) cmd="out/exchange/$v" ;;
  esac
  docker rm -f 5head-$name-$v >/dev/null 2>&1 || true
  docker run -d --init --name 5head-$name-$v --network 5head -v "$PWD:/repo:ro" -e AUTH_SECRET=secret \
    -e DATABASE_URL=postgres://postgres:5head@5head-db:5432/$db 5head $cmd >/dev/null
  targets="$targets $v=http://5head-$name-$v:8080=$db"
done
sleep 1
docker run --rm --network 5head -v "$PWD:/repo:ro" 5head bun exchange/spec/conformance.ts $targets && ok=0 || ok=1
for v in $variants; do
  docker logs 5head-$name-$v 2>&1 | head -5 | sed "s/^/[$v] /"
  docker rm -f 5head-$name-$v >/dev/null
done
[ $# = 0 ] || exit $ok
mkdir -p out/checks
echo "{\"ok\":$([ $ok = 0 ] && echo true || echo false),\"at\":\"$(date -u +%FT%TZ)\"}" > out/checks/exchange.json
exit $ok
