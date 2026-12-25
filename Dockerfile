# One image with every toolchain on one userland, so the runtimes differ and nothing else does.
FROM node:26.15.1-trixie-slim AS node
FROM oven/bun:1.5.0 AS bun
FROM golang:1.27.5-trixie AS go

# There is no official image of the latest GHC, so this installs it the way its download page says.
FROM rust:1.100.1-slim-trixie AS haskell
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates xz-utils make g++ libgmp-dev libtinfo-dev libpq-dev pkg-config zlib1g-dev
RUN set -e; cd /tmp; case $(uname -m) in \
    aarch64) ghc=3560380ba4fc300ecdbf7b8dfc3b7eac8db9c46bd327e939779b72fdc87efdcb cabal=e4d940131ab0b78943a4b5ce64a9ef5acc452ea849df197787eaeecb1c3bf276 ;; \
    x86_64) ghc=af49b76128d1745c9c279fb2f1bbc8ee09aed4750713f7614a3e228171b9eda7 cabal=b4f4c83135da77cfc18ccd6056398ca714a2dad86d5f635621ffdda8f9afe587 ;; \
  esac; \
  curl -fsSLo ghc.tar.xz https://downloads.haskell.org/~ghc/9.14.2/ghc-9.14.2-$(uname -m)-deb12-linux.tar.xz; \
  curl -fsSLo cabal.tar.xz https://downloads.haskell.org/~cabal/cabal-install-3.18.2.0/cabal-install-3.18.2.0-$(uname -m)-linux-unknown.tar.xz; \
  echo "$ghc ghc.tar.xz\n$cabal cabal.tar.xz" | sha256sum -c; \
  mkdir ghc; tar xf ghc.tar.xz -C ghc --strip-components=1; tar xf cabal.tar.xz -C /usr/local/bin cabal; rm *.tar.xz
RUN set -e; cd /tmp/ghc; ./configure --prefix=/opt/ghc; make install; \
  rm -rf /tmp/ghc /opt/ghc/share/doc; find /opt/ghc -name '*.p_*' -delete; find /opt/ghc -name '*_p.a' -delete
ENV PATH=/opt/ghc/bin:$PATH CABAL_DIR=/opt/cabal
# The index state fixes the version of every library.
RUN cabal update 'hackage.haskell.org,2026-12-24T00:00:00Z' && \
  cabal install --lib --package-env=/opt/cabal/environment --index-state=2026-12-24T00:00:00Z \
    base containers bytestring text deepseq array mtl transformers stm time directory filepath process \
    vector vector-algorithms unordered-containers hashable aeson scientific attoparsec regex-tdfa async \
    warp wai websockets wai-websockets http-client http-types hasql hasql-pool pqi-ffi cryptohash-sha256 base16-bytestring && \
  rm -rf /opt/cabal/packages /opt/cabal/logs

FROM rust:1.100.1-slim-trixie
RUN rustup component add clippy rustfmt
RUN apt-get update && apt-get install -y --no-install-recommends g++ libgmp-dev libtinfo-dev libpq-dev zlib1g-dev && rm -rf /var/lib/apt/lists/*
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=bun /usr/local/bin/bun /usr/local/bin/bun
COPY --from=go /usr/local/go /usr/local/go
COPY --from=haskell /opt/ghc /opt/ghc
COPY --from=haskell /opt/cabal /opt/cabal
ENV PATH=/usr/local/go/bin:/opt/ghc/bin:$PATH GOPATH=/cache/go GOCACHE=/cache/go-build CARGO_HOME=/cache/cargo CARGO_TARGET_DIR=/cache/target CGO_ENABLED=0 GOTOOLCHAIN=local GHC_ENVIRONMENT=/opt/cabal/environment
WORKDIR /repo
