# --- Build stage ---
FROM hexpm/elixir:1.18.4-erlang-27.3.4-debian-bookworm-20250428-slim AS build

RUN apt-get update -qq && \
    apt-get install -y --no-install-recommends build-essential git nodejs npm curl && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /app

ENV MIX_ENV=prod

# Install hex + rebar
RUN mix local.hex --force && \
    mix local.rebar --force

# Install dependencies first (cache layer)
COPY mix.exs mix.lock ./
RUN mix deps.get --only prod && \
    mix deps.compile

# Install JS dependencies (cache layer ... only re-runs when package.json changes)
COPY assets/package.json assets/package-lock.json* assets/
RUN cd assets && npm install --omit=dev

# Copy application code
COPY config config
COPY lib lib
COPY priv priv
COPY assets assets

# Fetch noVNC — not committed to git, downloaded at build time.
# Update NOVNC_VERSION here to upgrade; the four paths after -C must match.
ARG NOVNC_VERSION=1.5.0
RUN mkdir -p priv/static/novnc && \
    curl -fsSL "https://github.com/novnc/noVNC/archive/refs/tags/v${NOVNC_VERSION}.tar.gz" \
    | tar -xz --strip-components=1 -C priv/static/novnc \
      "noVNC-${NOVNC_VERSION}/vnc.html" \
      "noVNC-${NOVNC_VERSION}/core" \
      "noVNC-${NOVNC_VERSION}/vendor" \
      "noVNC-${NOVNC_VERSION}/app"

# Build assets (esbuild bundles app.js with React, LiveView JS, hooks)
RUN mix assets.deploy

# Compile and build release
RUN mix compile && \
    mix release

# --- Runtime stage ---
FROM debian:bookworm-slim AS runtime

RUN apt-get update -qq && \
    apt-get install -y --no-install-recommends \
      libstdc++6 openssl libncurses6 locales ca-certificates && \
    rm -rf /var/lib/apt/lists/* && \
    sed -i '/en_US.UTF-8/s/^# //g' /etc/locale.gen && \
    locale-gen

ENV LANG=en_US.UTF-8 \
    LANGUAGE=en_US:en \
    LC_ALL=en_US.UTF-8 \
    PHX_SERVER=true

WORKDIR /app

RUN useradd --system --no-create-home --shell /bin/false metadata && \
    chown metadata:metadata /app

USER metadata

COPY --from=build --chown=metadata:metadata /app/_build/prod/rel/metadata ./

EXPOSE 4000

COPY --chown=metadata:metadata docker-entrypoint.sh ./
ENTRYPOINT ["./docker-entrypoint.sh"]
