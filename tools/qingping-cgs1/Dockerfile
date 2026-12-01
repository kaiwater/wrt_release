# Persistent build environment for wrt_release.
#
# Platform: linux/amd64 on purpose. Most OpenWrt toolchains and the
# musl.cc ARM cross compilers are x86_64-hosted; on Apple Silicon Docker
# runs this image through emulation.
#
# Rebuild:
#   docker build --platform linux/amd64 -t cgs1-build:latest tools/qingping-cgs1
#
# Run:
#   tools/qingping-cgs1/run.sh
#   tools/qingping-cgs1/run.sh bash
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive \
    TZ=Asia/Shanghai \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8

# Use a China mirror for apt; the host may not reach archive.ubuntu.com.
RUN sed -i 's@//archive.ubuntu.com@//mirrors.aliyun.com@g; s@//security.ubuntu.com@//mirrors.aliyun.com@g' \
        /etc/apt/sources.list.d/ubuntu.sources 2>/dev/null || true

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl wget git git-lfs openssh-client rsync \
    build-essential pkg-config cmake ninja-build meson autoconf automake libtool \
    gcc-arm-linux-gnueabihf libc6-dev-armhf-cross \
    gcc-aarch64-linux-gnu libc6-dev-arm64-cross \
    python3 python3-pip python3-venv pipx \
    golang-go \
    coreutils findutils grep sed gawk diffutils less file tree \
    tar gzip bzip2 xz-utils unzip zip zstd \
    jq shellcheck bc bison flex gettext texinfo \
    vim-tiny nano \
    cron tzdata procps iproute2 netcat-openbsd dnsutils socat openssl \
    libssl-dev zlib1g-dev libncurses-dev libreadline-dev libffi-dev libsqlite3-dev \
    && rm -rf /var/lib/apt/lists/*

# ARMv7 musl cross toolchain (x86_64 host, works inside this image).
# Disabled by default because musl.cc can be very slow from this network.
# Enable later with: docker build --build-arg INSTALL_MUSL=1 ...
ARG INSTALL_MUSL=0
RUN mkdir -p /opt/toolchains \
    && if [ "$INSTALL_MUSL" = "1" ]; then \
         curl -fsSL --retry 2 https://musl.cc/arm-linux-musleabihf-cross.tgz -o /tmp/musl.tgz \
         && tar xzf /tmp/musl.tgz -C /opt/toolchains \
         && rm -f /tmp/musl.tgz \
         && /opt/toolchains/arm-linux-musleabihf-cross/bin/arm-linux-musleabihf-gcc -dumpmachine; \
       else \
         echo "musl toolchain skipped (INSTALL_MUSL=0); use the glibc cross compiler"; \
       fi

# Match the macOS user so bind-mounted files keep sane ownership.
ARG UID=501
ARG GID=20
RUN if ! getent group "${GID}" >/dev/null; then groupadd -g "${GID}" builder; fi \
    && useradd -m -u "${UID}" -g "${GID}" -s /bin/bash builder \
    && mkdir -p /home/builder/.cache /home/builder/.ssh \
    && chown -R "${UID}:${GID}" /home/builder

USER builder
WORKDIR /work
CMD ["sleep", "infinity"]
