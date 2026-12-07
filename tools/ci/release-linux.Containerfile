# SPDX-License-Identifier: 0BSD
#
# The image the Linux release downloads are built in, for x86-64 and arm64 alike (the base picks the processor). It is Debian 12
# (glibc 2.36, so the download runs on Debian 12 and newer, Ubuntu 24.04 and newer, Fedora 37 and newer) with the compilers, SDL's
# build dependencies, the pinned Odin, SDL 3.4.22 and SDL_ttf 3.2.2, SPIRV-Cross and shaderc built from source (Debian 12's own
# cannot be linked), and Rust, which builds accesskit-c where its releases publish no library (arm64 Linux). Lavapipe and the
# Vulkan loader are here so a picture can be drawn with no graphics card, to try the download. Built from the repository root:
#
#   docker build --platform linux/arm64 -t roci-release-linux -f tools/ci/release-linux.Containerfile .
ARG BASE=docker.io/library/debian:12
FROM ${BASE}
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl git rsync unzip xz-utils tar zstd binutils file python3 \
    build-essential clang cmake ninja-build meson nasm pkg-config \
    libx11-dev libxext-dev libxrandr-dev libxcursor-dev libxfixes-dev libxi-dev libxss-dev libxtst-dev \
    libxkbcommon-dev libwayland-dev wayland-protocols libdecor-0-dev libdrm-dev libgbm-dev libegl1-mesa-dev libgles2-mesa-dev \
    libvulkan-dev libasound2-dev libpulse-dev libpipewire-0.3-dev libudev-dev libdbus-1-dev libibus-1.0-dev libusb-1.0-0-dev \
    libfreetype-dev libharfbuzz-dev libvulkan1 mesa-vulkan-drivers \
 && rm -rf /var/lib/apt/lists/*
COPY ODIN_VERSION /tmp/r/ODIN_VERSION
COPY tools/ci/install-odin.sh tools/ci/install-sdl3.sh tools/ci/install-spirv-cross.sh tools/ci/install-shaderc.sh /tmp/r/tools/ci/
RUN sh /tmp/r/tools/ci/install-odin.sh /opt/odin \
 && sh /tmp/r/tools/ci/install-sdl3.sh /opt/sdl3 release-3.4.22+release-3.2.2 \
 && sh /tmp/r/tools/ci/install-spirv-cross.sh /opt/spirv-cross \
 && sh /tmp/r/tools/ci/install-shaderc.sh /opt/shaderc \
 && printf '/opt/sdl3/lib\n/opt/spirv-cross/lib\n/opt/shaderc/lib\n' > /etc/ld.so.conf.d/rocinante.conf && ldconfig && rm -rf /tmp/r
RUN curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal
ENV PATH=/root/.cargo/bin:/opt/odin:$PATH \
    LIBRARY_PATH=/opt/shaderc/lib:/opt/spirv-cross/lib:/opt/sdl3/lib \
    PKG_CONFIG_PATH=/opt/sdl3/lib/pkgconfig
