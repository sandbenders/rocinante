#!/bin/sh
# SPDX-License-Identifier: 0BSD
#
# Runs INSIDE the Linux release image (tools/ci/release-linux.Containerfile): makes the Linux download of the repository mounted
# at /src (read only) and copies it to /out. It works in a copy, so what the mounted folder holds from another system (`.cache`,
# `output`) is neither used nor changed.
#
#     tools/release/build-linux.sh <version>
set -eu
version="${1:?usage: build-linux.sh <version>}"
mkdir -p /work
rsync -a --delete --exclude .cache --exclude output /src/ /work/
cd /work
git config --global --add safe.directory /work
odin run build -- dist "$version"
cp output/dist/rocinante-*.tar.gz output/dist/rocinante-*.tar.gz.sha256 /out/
# the same download as a .deb, an .rpm and an Arch package
sh /src/tools/release/linux-packages.sh "$version"
