FROM ghcr.io/slinkyproject/slurmd:25.11-ubuntu24.04

ARG DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        gcc \
        libc6-dev \
        time \
    && rm -rf /var/lib/apt/lists/*

RUN groupadd --gid 1000 sounio \
    && useradd --uid 1000 --gid 1000 --create-home --shell /bin/bash sounio \
    && command -v cc \
    && cc --version | head -1 \
    && test "$(id -u sounio)" = 1000 \
    && test "$(id -g sounio)" = 1000
