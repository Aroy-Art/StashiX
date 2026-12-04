FROM elixir:1.20-otp-29-alpine AS build

WORKDIR /app

RUN apk add --no-cache build-base git nodejs npm vips-dev

COPY mix.exs mix.lock ./
RUN mix local.hex --force && mix local.rebar --force
RUN MIX_ENV=prod mix deps.get --only prod

COPY config config
RUN MIX_ENV=prod mix deps.compile

COPY assets assets
COPY priv priv
COPY lib lib

RUN MIX_ENV=prod mix assets.deploy
RUN MIX_ENV=prod mix release

FROM alpine:3.25

RUN apk add --no-cache libstdc++ openssl ncurses-libs p7zip poppler-utils vips vips-heif su-exec inotify-tools lksctp-tools

COPY --chmod=755 unrar.sh /usr/local/bin/unrar

# kepubify turns EPUBs into KEPUBs for Kobo sync (Stashix.Kobo).
ARG TARGETARCH
ARG KEPUBIFY_VERSION=v5.0.0
RUN case "$TARGETARCH" in arm64) arch=arm64 ;; arm) arch=arm ;; *) arch=64bit ;; esac && \
    wget -qO /usr/local/bin/kepubify \
      "https://github.com/pgaskin/kepubify/releases/download/${KEPUBIFY_VERSION}/kepubify-linux-${arch}" && \
    chmod 755 /usr/local/bin/kepubify

WORKDIR /app

COPY --from=build /app/_build/prod/rel/stashix ./
COPY entrypoint.sh ./entrypoint.sh
RUN chmod +x ./entrypoint.sh

# RELEASE_TMP: the release writes its runtime config there on boot, and /app
# is root-owned and not writable by the PUID user.
ENV PHX_HOST=localhost PORT=4000 MIX_ENV=prod DATA_DIR=/data \
    PUID=1000 PGID=1000 RELEASE_TMP=/tmp
VOLUME /data

EXPOSE 4000

CMD ["./entrypoint.sh"]
