#!/bin/sh
# SPDX-License-Identifier: 0BSD
#
# Runs INSIDE a FreeBSD or OpenBSD virtual machine of the release workflow, from the root of the repository: makes this system's
# download in a copy of it (so the machine's own `.cache` is never mixed with what the checkout holds) and puts it in `out`, which
# the workflow takes back. The packages and the pinned Odin were put there by the workflow's prepare step.
#
#     tools/release/build-bsd.sh <version>
#
# DRAFT: `odin run build -- dist` does not make a FreeBSD or OpenBSD download yet (it says so and stops), so a job that runs this
# fails until that is written on those systems.
set -eu
version="${1:?usage: build-bsd.sh <version>}"
workspace=$(pwd)
work="$HOME/work"
mkdir -p "$work" out
rsync -a --delete --exclude .cache --exclude output --exclude out ./ "$work/"
# the Odin the prepare step built, when the system's own is not the pinned release
[ -d "$HOME/odin-src" ] && PATH="$HOME/odin-src:$PATH" && export PATH
cd "$work"
odin version
odin run build -- dist "$version"
cp output/dist/rocinante-*.tar.gz output/dist/rocinante-*.tar.gz.sha256 "$workspace/out/"
