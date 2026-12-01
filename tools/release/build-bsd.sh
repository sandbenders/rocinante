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
# OpenBSD's machine has a root disk of about 1 GB with a third of it free, too small for cargo and the build, so the build folder and
# cargo's files live in memory there (the machine has 8 GB): a filesystem of 4 GB made with mount_mfs, which only takes what is used
if [ "$(uname -s)" = OpenBSD ] && ! mount | grep -q " $work "; then
	mkdir -p "$work" "$HOME/.cargo"
	mount_mfs -s 4g swap "$work"
	CARGO_HOME="$work/.cargo-home"; export CARGO_HOME
fi
mkdir -p "$work" out
# the copy belongs to whoever runs this, not to the user that owns the checkout: git refuses a folder of another owner ("dubious ownership")
# and `dist` asks it which files of the examples are tracked
rsync -a --no-owner --no-group --delete --exclude .cache --exclude output --exclude out ./ "$work/"
git config --global --add safe.directory "$work"
# the Odin the prepare step built, when the system's own is not the pinned release
[ -d "$HOME/odin-src" ] && PATH="$HOME/odin-src:$PATH" && export PATH
cd "$work"
# the virtual machine's disk is small: cargo builds AccessKit without debug information or incremental data (the default release
# profile of its crates asked for debuginfo=2, which filled the disk on OpenBSD), and the disk use is printed to show where it goes
CARGO_PROFILE_RELEASE_DEBUG=0; export CARGO_PROFILE_RELEASE_DEBUG
CARGO_PROFILE_DEV_DEBUG=0; export CARGO_PROFILE_DEV_DEBUG
CARGO_INCREMENTAL=0; export CARGO_INCREMENTAL
df -h "$HOME" || true
odin version
odin run build -- dist "$version" || { df -h "$HOME" || true; du -sk "$HOME/.cargo" "$HOME/odin-src" "$work/.cache" 2> /dev/null || true; exit 1; }
cp output/dist/rocinante-*.tar.gz output/dist/rocinante-*.tar.gz.sha256 "$workspace/out/"
