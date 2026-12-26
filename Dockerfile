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

FROM debian:trixie-slim AS fetch
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates git

FROM fetch AS dotnet
RUN set -e; case $(uname -m) in \
    aarch64) arch=arm64 sum=cb8d2352cd729ecfdbf77df0f4fcd35304913bf4a6ad446c07a83b88190a51ec95a643372deca51e5d5ae24a7e539f347daefb7f8b3a20daf7c84d7d6847de7e ;; \
    x86_64) arch=x64 sum=295c0ef8402bc44557afca3ec502aae5cff0fd3b0311e3aa617b15b04d5346bec039012c109fc27f116ab4db2b96f3af0846d72b38dfc5fd7d1aa2c0fc2d6c06 ;; \
  esac; \
  curl -fsSLo /tmp/sdk.tar.gz https://builds.dotnet.microsoft.com/dotnet/Sdk/11.0.101/dotnet-sdk-11.0.101-linux-$arch.tar.gz; \
  echo "$sum /tmp/sdk.tar.gz" | sha512sum -c; mkdir /opt/dotnet; tar xf /tmp/sdk.tar.gz -C /opt/dotnet
ENV PATH=/opt/dotnet:$PATH DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1 NUGET_PACKAGES=/opt/nuget
# Restoring two empty projects fetches Npgsql and the ahead-of-time compiler, so later builds need no network.
RUN set -e; mkdir -p /tmp/web /tmp/console; \
  echo '<Project Sdk="Microsoft.NET.Sdk.Web"><PropertyGroup><TargetFramework>net11.0</TargetFramework><PublishAot>true</PublishAot></PropertyGroup><ItemGroup><PackageReference Include="Npgsql" Version="11.0.0" /></ItemGroup></Project>' > /tmp/web/web.csproj; \
  echo '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><OutputType>Exe</OutputType><TargetFramework>net11.0</TargetFramework><PublishAot>true</PublishAot></PropertyGroup></Project>' > /tmp/console/console.csproj; \
  for p in web console; do dotnet restore --use-current-runtime /tmp/$p; done

# The newest Java, and the newest GraalVM, which is still built on Java 25. Each runs the same source.
FROM fetch AS java
RUN set -e; case $(uname -m) in \
    aarch64) jdk=aarch64 graal=aarch64 jdksum=fc6986815165fc9506eb6a01ace00942f5c91c993102355ab01cea3e2de9736d graalsum=d8e6edf0009bb5d70c6a670eb030d36aa804795427306434c0f7f63c01435307 ;; \
    x86_64) jdk=x64 graal=x64 jdksum=005e57ee860978acfeeff1be2b30f770664fe2b941e9b803c61c76992086d107 graalsum=d792848db26f1602f0a5cf2cd9279d9a652d32ab450d891ce616c9ca67e359d0 ;; \
  esac; cd /tmp; \
  curl -fsSLo jdk.tar.gz https://github.com/adoptium/temurin27-binaries/releases/download/jdk-27.0.1.1%2B4/OpenJDK27U-jdk_${jdk}_linux_hotspot_27.0.1.1_4.tar.gz; \
  curl -fsSLo graal.tar.gz https://github.com/graalvm/graalvm-ce-builds/releases/download/graal-25.6.5.1/graalvm-community-jdk-25i6-25.0.5.1_linux-${graal}_bin.tar.gz; \
  echo "$jdksum jdk.tar.gz\n$graalsum graal.tar.gz" | sha256sum -c; \
  mkdir /opt/java /opt/graalvm; tar xf jdk.tar.gz -C /opt/java --strip-components=1; tar xf graal.tar.gz -C /opt/graalvm --strip-components=1; \
  rm -rf *.tar.gz /opt/java/lib/src.zip /opt/graalvm/lib/src.zip

FROM maven:3.9-eclipse-temurin-25 AS jars
COPY <<EOF /tmp/pom.xml
<project><modelVersion>4.0.0</modelVersion><groupId>fivehead</groupId><artifactId>jars</artifactId><version>1</version><dependencies>
<dependency><groupId>tools.jackson.core</groupId><artifactId>jackson-databind</artifactId><version>3.3.1</version></dependency>
<dependency><groupId>org.postgresql</groupId><artifactId>postgresql</artifactId><version>42.7.15</version></dependency>
<dependency><groupId>com.zaxxer</groupId><artifactId>HikariCP</artifactId><version>7.1.0</version></dependency>
<dependency><groupId>org.eclipse.jetty</groupId><artifactId>jetty-server</artifactId><version>12.1.16</version></dependency>
<dependency><groupId>org.eclipse.jetty.websocket</groupId><artifactId>jetty-websocket-jetty-server</artifactId><version>12.1.16</version></dependency>
</dependencies></project>
EOF
RUN mvn -q -B -f /tmp/pom.xml dependency:copy-dependencies -DincludeScope=runtime -DoutputDirectory=/opt/java-libs && ls /opt/java-libs

FROM fetch AS ocaml
RUN apt-get install -y --no-install-recommends gcc g++ make patch bzip2 unzip xz-utils rsync pkg-config m4 libpq-dev libgmp-dev libffi-dev
RUN set -e; case $(uname -m) in \
    aarch64) arch=arm64 sum=8b24ef2f3f44a31763f54878454fb52afa1f2db7e00abed58b8d4e7ee7e290a6 ;; \
    x86_64) arch=x86_64 sum=b533d393a6967150d6ef41cb3d71e147e93ecbabeb59e921aa412c0ae79ebe3d ;; \
  esac; \
  curl -fsSLo /usr/local/bin/opam https://github.com/ocaml/opam/releases/download/2.6.1/opam-2.6.1-$arch-linux; \
  echo "$sum /usr/local/bin/opam" | sha256sum -c; chmod +x /usr/local/bin/opam
ENV OPAMROOT=/opt/opam OPAMYES=1 OPAMCOLOR=never
# The commit of the package list fixes the version of every library.
RUN set -e; git init -q /opt/opam-repository; cd /opt/opam-repository; \
  git fetch -q --depth 1 https://github.com/ocaml/opam-repository.git c3aacf3337902a4739fecb71607e5e7a524aca1d; git checkout -q FETCH_HEAD; \
  opam init --bare --disable-sandboxing --no-setup default /opt/opam-repository; \
  opam switch create 5head ocaml-base-compiler.5.5.2
RUN opam install ocamlfind yojson re digestif domainslib eio_main httpun-eio httpun-ws-eio caqti-eio caqti-driver-postgresql && \
  rm -rf /opt/opam/download-cache /opt/opam/repo /opt/opam/5head/.opam-switch/sources /opt/opam/5head/.opam-switch/build && \
  find /opt/opam/5head -name '*.cmt' -delete && find /opt/opam/5head -name '*.cmti' -delete

# Arnie supports macOS only. On Linux it needs another target triple, OpenSSL in place of Apple's SHA-256 (which only the
# compiler uses, for lock files), Linux's way of asking for a thread's stack, and a cc that is Clang.
FROM fetch AS arnie
RUN apt-get install -y --no-install-recommends clang make python3 gawk libsqlite3-dev libcurl4-openssl-dev zlib1g-dev libssl-dev
COPY <<'EOF' /opt/arnie/include/stack.h
#include <pthread.h>
#include <stddef.h>
static inline char *stack_of(pthread_t thread, size_t *size) {
    pthread_attr_t attr;
    void *low;
    pthread_getattr_np(thread, &attr);
    pthread_attr_getstack(&attr, &low, size);
    pthread_attr_destroy(&attr);
    return low;
}
static inline size_t pthread_get_stacksize_np(pthread_t thread) {
    size_t size;
    stack_of(thread, &size);
    return size;
}
static inline void *pthread_get_stackaddr_np(pthread_t thread) {
    size_t size;
    char *low = stack_of(thread, &size);
    return low + size;
}
EOF
RUN set -e; mkdir -p /opt/arnie/bin /opt/arnie/include/CommonCrypto; \
  echo '#include <openssl/sha.h>\n#define CC_SHA256_CTX SHA256_CTX\n#define CC_SHA256_Init SHA256_Init\n#define CC_SHA256_Update SHA256_Update\n#define CC_SHA256_Final SHA256_Final\n#define CC_SHA256_DIGEST_LENGTH SHA256_DIGEST_LENGTH\n#define CC_LONG size_t' > /opt/arnie/include/CommonCrypto/CommonDigest.h; \
  echo '#!/bin/sh\nexec clang -D_GNU_SOURCE -DPOSIX_SPAWN_CLOEXEC_DEFAULT=0 -Wno-deprecated-declarations -I/opt/arnie/include -include stack.h "$@" -lcrypto -lm' > /opt/arnie/bin/cc; chmod +x /opt/arnie/bin/cc
RUN set -e; git clone -q --depth 1 --branch v0.99.19 https://github.com/kamilludw/arnie.git /tmp/arnie; cd /tmp/arnie; \
  sed -i "s/arm64-apple-macos15.0/$(uname -m)-linux-gnu/" src/target.h; \
  PATH=/opt/arnie/bin:$PATH make CC=cc; cp build/arnie /opt/arnie/arnie; \
  echo '#!/bin/sh\nPATH=/opt/arnie/bin:$PATH exec /opt/arnie/arnie "$@"' > /opt/arnie/bin/arnie; chmod +x /opt/arnie/bin/arnie

FROM rust:1.100.1-slim-trixie
RUN rustup component add clippy rustfmt
RUN apt-get update && apt-get install -y --no-install-recommends g++ clang python3 pkg-config libgmp-dev libtinfo-dev libpq-dev zlib1g-dev libffi-dev libssl-dev && rm -rf /var/lib/apt/lists/*
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=bun /usr/local/bin/bun /usr/local/bin/bun
COPY --from=go /usr/local/go /usr/local/go
COPY --from=haskell /opt/ghc /opt/ghc
COPY --from=haskell /opt/cabal /opt/cabal
COPY --from=dotnet /opt/dotnet /opt/dotnet
COPY --from=dotnet /opt/nuget /opt/nuget
COPY --from=java /opt/java /opt/java
COPY --from=java /opt/graalvm /opt/graalvm
COPY --from=jars /opt/java-libs /opt/java-libs
COPY --from=ocaml /opt/opam/5head /opt/opam/5head
COPY --from=arnie /opt/arnie /opt/arnie
ENV PATH=/usr/local/go/bin:/opt/ghc/bin:/opt/dotnet:/opt/java/bin:/opt/opam/5head/bin:$PATH GOPATH=/cache/go GOCACHE=/cache/go-build CARGO_HOME=/cache/cargo CARGO_TARGET_DIR=/cache/target CGO_ENABLED=0 GOTOOLCHAIN=local GHC_ENVIRONMENT=/opt/cabal/environment \
  DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1 NUGET_PACKAGES=/opt/nuget
RUN ln -s /opt/arnie/bin/arnie /usr/local/bin/arnie
WORKDIR /repo
