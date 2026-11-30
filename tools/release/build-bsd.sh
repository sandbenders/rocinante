#!/bin/sh
# SPDX-License-Identifier: 0BSD
#
# Runs INSIDE a FreeBSD or OpenBSD virtual machine of the release workflow, from the root of the repository: makes this system's
# download in a copy of it (so the machine's own `.cache` is never mixed with what the checkout holds) and puts it in `out`, which
# the workflow takes back. The packages and the pinned Odin were put there by the workflow's prepare step.
#
#     tools/release/build-bsd.sh <version>
#
# `dist` makes the FreeBSD download (2026-11-29); on OpenBSD it still says so and stops, so that job fails until it is written there.
set -eu
version="${1:?usage: build-bsd.sh <version>}"
workspace=$(pwd)
# not $HOME/work: the workflow's action links that to the folder holding the checkout, and --delete below would empty it
work="$HOME/roci-build"
mkdir -p "$work" out
# the copy belongs to whoever runs this, not to the user that owns the checkout: git refuses a folder of another owner ("dubious ownership")
# and `dist` asks it which files of the examples are tracked
rsync -a --no-owner --no-group --delete --exclude .cache --exclude output --exclude out ./ "$work/"
git config --global --add safe.directory "$work"
# the Odin the prepare step built, when the system's own is not the pinned release
[ -d "$HOME/odin-src" ] && PATH="$HOME/odin-src:$PATH" && export PATH
cd "$work"
odin version
odin run build -- dist "$version"
cp output/dist/rocinante-*.tar.gz output/dist/rocinante-*.tar.gz.sha256 "$workspace/out/"
