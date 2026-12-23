# One image with every toolchain on one userland, so the runtimes differ and nothing else does.
FROM node:26.15.1-trixie-slim AS node
FROM oven/bun:1.5.0 AS bun
FROM golang:1.27.5-trixie AS go

FROM rust:1.100.1-slim-trixie
RUN rustup component add clippy rustfmt
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=bun /usr/local/bin/bun /usr/local/bin/bun
COPY --from=go /usr/local/go /usr/local/go
ENV PATH=/usr/local/go/bin:$PATH GOPATH=/cache/go GOCACHE=/cache/go-build CARGO_HOME=/cache/cargo CARGO_TARGET_DIR=/cache/target CGO_ENABLED=0 GOTOOLCHAIN=local
WORKDIR /repo
