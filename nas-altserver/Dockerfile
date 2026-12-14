FROM debian:trixie-slim AS debian-base

RUN sed -i 's|://deb.debian.org/|://mirrors.aliyun.com/|g' /etc/apt/sources.list.d/debian.sources

# Build v0.4.4 from source. The upstream amd64 binary executes AVX at startup,
# even on virtual CPUs that do not expose AVX.
FROM rust:1-trixie AS netmuxd-build
RUN sed -i 's|://deb.debian.org/|://mirrors.aliyun.com/|g' /etc/apt/sources.list.d/debian.sources \
    && apt-get update && apt-get install -y --no-install-recommends cmake \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /src
RUN git init -q \
    && git fetch --depth=1 https://github.com/jkcoxson/netmuxd.git acc30c0832c1ba888981024eda5e53d7f752240d \
    && git checkout -q --detach FETCH_HEAD
COPY netmuxd-lan.patch /tmp/
RUN git apply /tmp/netmuxd-lan.patch
ARG TARGETARCH
RUN set -eu; \
    case "$TARGETARCH" in \
      amd64) export RUSTFLAGS="-C target-cpu=x86-64" CFLAGS="-march=x86-64" CXXFLAGS="-march=x86-64" ;; \
      arm64) export RUSTFLAGS="-C target-cpu=generic" ;; \
      *) echo "Unsupported architecture: $TARGETARCH" >&2; exit 1 ;; \
    esac; \
    cargo build --locked --release --bin netmuxd

FROM debian:trixie-slim AS netmuxd
COPY --from=netmuxd-build /src/target/release/netmuxd /usr/local/bin/netmuxd
ENTRYPOINT ["/usr/local/bin/netmuxd"]

FROM debian-base AS downloads

ARG TARGETARCH
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /downloads
RUN set -eu; \
    case "$TARGETARCH" in \
      amd64) \
        arch=x86_64; \
        altserver_sha=8d34e45ce68801ef93be25d304efb424a2325341be5235d651c36d118151a29a ;; \
      arm64) \
        arch=aarch64; \
        altserver_sha=f6651711241685809ba01c24c893a2fb3061e8973c81ceb6605f91050ae2cbd2 ;; \
      *) echo "Unsupported architecture: $TARGETARCH" >&2; exit 1 ;; \
    esac; \
    curl -fsSL --retry 2 --max-time 180 -o AltServer \
      "https://github.com/jaakkopalvaila/AltServer-Linux/releases/download/ng-2026-11-05/AltServer-$arch"; \
    printf '%s  %s\n' "$altserver_sha" AltServer | sha256sum -c -; \
    chmod 0755 AltServer

FROM debian-base AS altserver
RUN apt-get update && apt-get install -y --no-install-recommends \
      avahi-daemon avahi-utils ca-certificates dbus libavahi-compat-libdnssd1 \
      libimobiledevice-utils python3 python3-aiohttp \
    && rm -rf /var/lib/apt/lists/*
COPY --from=downloads /downloads/AltServer /usr/local/bin/AltServer
COPY anisette_relay.py /usr/local/lib/altserver/anisette_relay.py
WORKDIR /var/lib/altserver
