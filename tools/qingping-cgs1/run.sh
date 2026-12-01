#!/usr/bin/env bash
# Start (or reuse) the persistent cgs1-build container.
#
#   tools/qingping-cgs1/run.sh                 # start and print readiness
#   tools/qingping-cgs1/run.sh bash            # interactive shell as builder
#   tools/qingping-cgs1/run.sh make -j4        # run a command in /work
set -euo pipefail

NAME="${CGS1_BUILD_NAME:-cgs1-build}"
IMAGE="${CGS1_BUILD_IMAGE:-cgs1-build:latest}"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PLATFORM="${CGS1_BUILD_PLATFORM:-linux/amd64}"

if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
  BUILD_ARGS=()
  if [ "${CGS1_BUILD_MUSL:-0}" = "1" ]; then
    BUILD_ARGS+=(--build-arg INSTALL_MUSL=1)
  fi
  docker build --platform "$PLATFORM" "${BUILD_ARGS[@]}" \
    -t "$IMAGE" -f "$REPO/tools/qingping-cgs1/Dockerfile" "$REPO/tools/qingping-cgs1"
fi

if docker ps -a --format '{{.Names}}' | grep -qx "$NAME"; then
  docker start "$NAME" >/dev/null
else
  docker run -d \
    --name "$NAME" \
    --restart unless-stopped \
    --platform "$PLATFORM" \
    -v "$REPO:/work" \
    -v cgs1-build-home:/home/builder \
    -v cgs1-toolchains:/opt/toolchains \
    -w /work \
    "$IMAGE" >/dev/null
fi

if [ "$#" -gt 0 ]; then
  if [ -t 1 ]; then TTY=(-it); else TTY=(-i); fi
  exec docker exec "${TTY[@]}" -u builder -w /work "$NAME" "$@"
fi

docker exec -u builder -w /work "$NAME" bash -lc '
  echo "cgs1-build ready: $(uname -m)"
  echo "gcc:  $(gcc --version | head -1)"
  echo "go:   $(go version 2>/dev/null || echo missing)"
  echo "arm:  $(arm-linux-gnueabihf-gcc --version | head -1)"
  if [ -x /opt/toolchains/arm-linux-musleabihf-cross/bin/arm-linux-musleabihf-gcc ]; then
    echo "musl: $(/opt/toolchains/arm-linux-musleabihf-cross/bin/arm-linux-musleabihf-gcc -dumpmachine)"
  else
    echo "musl: not installed (CGS1_BUILD_MUSL=1 to add)"
  fi
'
