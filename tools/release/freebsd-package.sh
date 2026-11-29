#!/bin/sh
# SPDX-License-Identifier: 0BSD
#
# Turns the FreeBSD download into a package of `roci` itself, `roci-<version>.pkg`, for `pkg add`: the program in /usr/local/bin and
# what a compiled sketch is built with in /usr/local/share/rocinante, where `roci` looks for it beside its `bin` folder, so nothing is
# relocated. It carries no libraries: it depends on the packages that own the ones it asks for (the download lists them in
# `share/rocinante/freebsd-packages.txt`), and it does not depend on Odin, which only the pinned release will do (the message `pkg`
# shows after installing says so). Made with `pkg create`, which every FreeBSD has, from the download in `output/dist`.
#
#     ROCI_MAINTAINER="Name <address>" tools/release/freebsd-package.sh <version> [folder with the download, default output/dist]
#
# A version with a stage (`2026.1.0-alpha`) is `2026.1.0.alpha` for pkg, which sorts before `2026.1.0` (`pkg version -t`).
# Run from the root of the repository.
set -eu
version="${1:?usage: freebsd-package.sh <version> [folder]}"
dist="${2:-output/dist}"
maintainer="${ROCI_MAINTAINER:?set ROCI_MAINTAINER to the packager, as: Name <address>}"
arch=$(uname -m)
case "$arch" in arm64 | aarch64) arch=arm64 ;; x86_64 | amd64) arch=amd64 ;; esac
name="rocinante-$version-freebsd-$arch"
tarball="$dist/$name.tar.gz"
[ -f "$tarball" ] || { echo "freebsd-package: $tarball is not there (odin run build -- dist $version first)" >&2; exit 1; }
pkg_version=$(printf '%s' "$version" | sed 's/-/./')
abi=$(pkg config ABI)
case "$abi" in
  FreeBSD:*:amd64) pkg_arch="freebsd:$(printf '%s' "$abi" | cut -d: -f2):x86:64" ;;
  FreeBSD:*:aarch64) pkg_arch="freebsd:$(printf '%s' "$abi" | cut -d: -f2):aarch64:64" ;;
  *) echo "freebsd-package: I do not know the ABI $abi" >&2; exit 1 ;;
esac

work=$(mktemp -d "${TMPDIR:-/tmp}/roci-package.XXXXXX")
trap 'rm -rf "$work"' EXIT INT TERM
mkdir -p "$work/unpacked" "$work/root/usr/local/bin" "$work/root/usr/local/share/doc/roci" "$work/meta"
tar -xzf "$tarball" -C "$work/unpacked"
src="$work/unpacked/$name"
cp "$src/bin/roci" "$work/root/usr/local/bin/roci"
cp -R "$src/share/rocinante" "$work/root/usr/local/share/rocinante"
packages=$(cat "$work/root/usr/local/share/rocinante/freebsd-packages.txt")
rm "$work/root/usr/local/share/rocinante/freebsd-packages.txt"
cp "$src/share/rocinante/LICENSE" "$work/root/usr/local/share/doc/roci/LICENSE"
cp "$src/share/rocinante/docs/packaged-notices.txt" "$work/root/usr/local/share/doc/roci/notices.txt"
chmod -R u=rwX,go=rX "$work/root"
chmod 755 "$work/root/usr/local/bin/roci"

# the packages it depends on, as pkg names them: name, origin and version of what is installed here
deps=""
for p in $packages; do
  line=$(pkg query '%n|%o|%v' "$p")
  n=${line%%|*}; rest=${line#*|}; o=${rest%%|*}; v=${rest#*|}
  deps="$deps${deps:+,}\"$n\":{\"origin\":\"$o\",\"version\":\"$v\"}"
done
flatsize=$(find "$work/root" -type f -exec stat -f %z {} + | awk '{s += $1} END {print s}')
odin_pin=$(tr -d '[:space:]' < "$src/share/rocinante/ODIN_VERSION")
description="A small language and framework for creative coding sketches, with the roci command to run, check and package them."
message="roci compiles sketches with Odin $odin_pin, which it does not install: pkg install odin-lang when that package is this release, else build it from its source tag (https://odin-lang.org/docs/install/). roci doctor says what is missing. roci examples copies the examples to ~/rocinante/examples."
cat > "$work/meta/+MANIFEST" <<JSON
{"name":"roci","origin":"devel/roci","version":"$pkg_version","comment":"Run, check and package sketches written in rocinante","maintainer":"$maintainer","www":"https://rocinante-lang.org","abi":"$abi","arch":"$pkg_arch","prefix":"/usr/local","flatsize":$flatsize,"categories":["devel","graphics"],"desc":"$description","deps":{$deps},"messages":[{"message":"$message","type":"install"}]}
JSON

# the packing list: every file, and the folders the package owns
(cd "$work/root/usr/local" && { find bin share/rocinante share/doc/roci \( -type f -o -type l \); find share/rocinante share/doc/roci -type d | sed 's/^/@dir /'; }) | sort > "$work/plist"
mkdir -p "$dist"
pkg create -r "$work/root" -m "$work/meta" -p "$work/plist" -o "$dist"
file="$dist/roci-$pkg_version.pkg"
[ -f "$file" ] || { echo "freebsd-package: pkg create made no $file" >&2; exit 1; }
pkg info -F "$file" | sed -n '1,12p'
echo "freebsd-package: $file ($(du -h "$file" | cut -f1))"
