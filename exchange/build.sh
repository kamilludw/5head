#!/bin/sh
# Builds every variant into /repo/out/exchange. Runs inside the 5head image.
set -e
out=/repo/out/exchange
mkdir -p $out
cd /repo/exchange/ts
bun install --frozen-lockfile >/dev/null
bun check
bun build src/main.node.ts --target=node --minify --outfile=$out/node.mjs >/dev/null
bun build src/main.bun.ts --target=bun --minify --outfile=$out/bun.js >/dev/null
bun compile src/main.bun.ts --outfile=$out/bun-aot
bun build ../bun/main.ts --target=bun --minify --outfile=$out/bun-std.js >/dev/null
# ../bun has no tsconfig.json of its own. Without this one the compiler ignores the types of what it imports from src.
bun compile --tsconfig-override=tsconfig.json ../bun/main.ts --outfile=$out/bun-std-aot
# By way of /tmp: Go once left a truncated executable on the macOS bind mount.
cd ../go && go build -o /tmp/exchange . && cp /tmp/exchange $out/go
cd ../rust && cargo build --release --locked -q && cp $CARGO_TARGET_DIR/release/fivehead $out/rust
cd ../haskell
ghc -v0 @/repo/haskell.flags -threaded -with-rtsopts=-N -outputdir /tmp/haskell/exchange -o /tmp/exchange-haskell Main.hs
cp /tmp/exchange-haskell $out/haskell
for language in ocaml csharp java; do sh /repo/servers/build/$language.sh exchange; done
ls -l $out
