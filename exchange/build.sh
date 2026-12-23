#!/bin/sh
# Builds every variant into /repo/out/exchange. Runs inside the 5head image.
set -e
out=/repo/out/exchange
mkdir -p $out
cd /repo/exchange/ts
bun install --frozen-lockfile >/dev/null
bun build src/main.node.ts --target=node --minify --outfile=$out/node.mjs >/dev/null
bun build src/main.bun.ts --target=bun --minify --outfile=$out/bun.js >/dev/null
bun compile src/main.bun.ts --outfile=$out/bun-aot
cd ../go && go build -o $out/go .
cd ../rust && cargo build --release --locked -q && cp $CARGO_TARGET_DIR/release/fivehead $out/rust
ls -l $out
