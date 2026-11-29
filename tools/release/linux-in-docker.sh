#!/bin/sh
# SPDX-License-Identifier: 0BSD
#
# Makes and tries the Linux download for one processor with Docker or Podman, from the repository root. The processor is the
# computer's own unless one is named (an x86-64 image on an Apple silicon Mac runs under emulation and is slow).
#
#     tools/release/linux-in-docker.sh <version> [amd64|arm64]
#
# The download, its checksum and the .deb, .rpm and Arch package made from it go in output/dist-linux-<arch>. The download is tried
# in a clean Debian 12, and the packages in Debian 12, Ubuntu 24.04, Fedora and (x86-64 only) Arch. ROCI_MAINTAINER ("Name <address>")
# names the packager in the packages. The image (tools/ci/release-linux.Containerfile, about half an hour the first time) is kept as
# roci-release-linux:<arch>; ROCI_REBUILD_IMAGE=1 makes it again.
set -eu
version="${1:?usage: linux-in-docker.sh <version> [amd64|arm64]}"
arch="${2:-}"
if [ -z "$arch" ]; then
  case "$(uname -m)" in arm64 | aarch64) arch=arm64 ;; *) arch=amd64 ;; esac
fi
engine=docker
command -v docker > /dev/null 2>&1 || engine=podman
platform="linux/$arch"
image="roci-release-linux:$arch"
out="$(pwd)/output/dist-linux-$arch"
maintainer="${ROCI_MAINTAINER:-local build <nobody@localhost>}"
mkdir -p "$out"

if [ -n "${ROCI_REBUILD_IMAGE:-}" ] || ! $engine image inspect "$image" > /dev/null 2>&1; then
  $engine build --platform "$platform" -t "$image" -f tools/ci/release-linux.Containerfile .
fi
$engine run --rm --platform "$platform" -e ROCI_MAINTAINER="$maintainer" -v "$(pwd):/src:ro" -v "$out:/out" "$image" sh /src/tools/release/build-linux.sh "$version"
$engine run --rm --platform "$platform" -v "$out:/out:ro" -v "$(pwd)/tools:/tools:ro" -v "$(pwd)/examples:/examples:ro" docker.io/library/debian:12 sh /tools/release/try-linux.sh "$version"

try_package() { # image kind
  $engine run --rm --platform "$platform" -v "$out:/out:ro" -v "$(pwd)/tools:/tools:ro" "$1" sh /tools/release/try-package.sh "$2" "$version"
}
try_package docker.io/library/debian:12 deb
try_package docker.io/library/ubuntu:24.04 deb
try_package docker.io/library/fedora:latest rpm
# Arch has no official arm64 image
if [ "$arch" = amd64 ]; then try_package docker.io/library/archlinux:latest pacman; fi
echo "linux-in-docker: $out"
