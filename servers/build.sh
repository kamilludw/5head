#!/bin/sh
# Builds every variant of bid, push and tiny into /repo/out/servers/<service>. Runs inside the 5head image.
set -e
cd /repo/servers
bun install >/dev/null
bun check
go mod tidy
test -z "$(gofmt -l .)"
go vet ./...
cargo fmt --check
cargo clippy -q --release -- -D warnings
cargo build -q --release
for s in bid push tiny; do
  out=/repo/out/servers/$s
  mkdir -p $out
  bun build $s/ts/node.ts --target=node --minify --outfile=$out/node.mjs >/dev/null
  bun build $s/ts/bun.ts --target=bun --minify --outfile=$out/bun.js >/dev/null
  bun build $s/bun/main.ts --target=bun --minify --outfile=$out/bun-std.js >/dev/null
  bun compile $s/ts/bun.ts --outfile=$out/bun-aot >/dev/null
  bun compile $s/bun/main.ts --outfile=$out/bun-std-aot >/dev/null
  # By way of /tmp: Go once left a truncated executable on the macOS bind mount.
  go build -o /tmp/$s ./$s/go && cp /tmp/$s $out/go
  cp $CARGO_TARGET_DIR/release/$s $out/rust
  ghc -v0 @/repo/haskell.flags -threaded -with-rtsopts=-N -ihttp/haskell:$s/haskell -outputdir /tmp/haskell/$s -o /tmp/$s-haskell $s/haskell/Main.hs
  cp /tmp/$s-haskell $out/haskell
done
bun compile --no-compile-runtime tiny/ts/bun.ts --outfile=/repo/out/servers/tiny/bun-aot.shared >/dev/null
bun compile --no-compile-runtime tiny/bun/main.ts --outfile=/repo/out/servers/tiny/bun-std-aot.shared >/dev/null
for language in ocaml csharp java; do sh build/$language.sh bid push tiny; done
ls -l /repo/out/servers/*
