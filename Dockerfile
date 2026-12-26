FROM debian:bookworm-slim AS builder
# Bookworm defaults to LLVM 14, which cannot compile Blood’s opaque-pointer IR.
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl clang-19 lld-19 libclang-rt-19-dev-wasm32 git && rm -rf /var/lib/apt/lists/*
WORKDIR /src
ENV PATH="/root/.blood/bin:/usr/lib/llvm-19/bin:${PATH}"
COPY scripts/install-blood.sh scripts/
RUN scripts/install-blood.sh
COPY workspace.blood package.lock ./
COPY crates/ crates/
RUN blood pkg fetch && blood build transfuse.daemon.main --release -o /usr/local/bin/transfuse-daemon
COPY web/ web/
RUN ./web/build-wasm.sh

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --uid 1000 --home-dir /data --create-home --shell /usr/sbin/nologin transfuse
WORKDIR /srv
COPY --from=builder /usr/local/bin/transfuse-daemon /usr/local/bin/
COPY --from=builder /src/web/index.html /src/web/deck.js /src/web/transfuse.wasm ./web/
USER transfuse
EXPOSE 7878/tcp 6881/tcp 6881/udp
VOLUME ["/data"]
ENTRYPOINT ["/usr/local/bin/transfuse-daemon"]
CMD ["--bind", "0.0.0.0:7878", "--save-dir", "/data", "--web-dir", "/srv/web"]
