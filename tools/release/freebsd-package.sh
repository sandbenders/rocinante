#!/bin/sh
# SPDX-License-Identifier: 0BSD
#
# Turns the FreeBSD download into a package of rocinante itself, `rocinante-lang-<version>-freebsd<major>-amd64.pkg`, for `pkg add` (a package is made for one major release of FreeBSD, the one the builder runs, so the release builds one on each supported major): the program in /usr/local/bin and
# what a compiled sketch is built with in /usr/local/share/rocinante, where `roci` looks for it beside its `bin` folder, so nothing is
# relocated. It carries no libraries: it depends on the packages that own the ones it asks for (the download lists them in
# `share/rocinante/freebsd-packages.txt`) and on what building Odin needs (git, gmake and LLVM): `roci` builds the pinned release of
# Odin itself, once, into its own folder the first time a sketch is compiled, so a computer is ready after `pkg add` with nothing for
# the person to know about, and the Odin the person has (odin-lang or any other) is never used or changed. Made with `pkg create`, which every FreeBSD has, from the download in `output/dist`.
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
mkdir -p "$work/unpacked" "$work/root/usr/local/bin" "$work/root/usr/local/share/doc/rocinante-lang" "$work/meta"
tar -xzf "$tarball" -C "$work/unpacked"
src="$work/unpacked/$name"
cp "$src/bin/roci" "$work/root/usr/local/bin/roci"
cp -R "$src/share/rocinante" "$work/root/usr/local/share/rocinante"
packages=$(cat "$work/root/usr/local/share/rocinante/freebsd-packages.txt")
# what building the pinned Odin needs, which `roci` does the first time a sketch is compiled
odin_pin=$(tr -d '[:space:]' < "$src/share/rocinante/ODIN_VERSION")
for p in git gmake llvm19; do
  pkg info -e "$p" || { echo "freebsd-package: $p is not installed here, and the package depends on it (pkg install $p)" >&2; exit 1; }
done
packages="$packages git gmake llvm19"
rm "$work/root/usr/local/share/rocinante/freebsd-packages.txt"
cp "$src/share/rocinante/LICENSE" "$work/root/usr/local/share/doc/rocinante-lang/LICENSE"
cp "$src/share/rocinante/docs/packaged-notices.txt" "$work/root/usr/local/share/doc/rocinante-lang/notices.txt"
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
description="A powerful and easy to learn language for pictures, animation, sound and interaction, on a GPU engine (Vulkan, Metal, Direct3D 12), with the roci command to run, check and package sketches."
message="roci is ready: roci examples copies the examples to ~/rocinante/examples, and roci run runs one. The first time a sketch is compiled roci builds Odin $odin_pin from its source, once, in its own folder (a few minutes; it needs the network), and never touches an Odin you may have."
cat > "$work/meta/+MANIFEST" <<JSON
{"name":"rocinante-lang","origin":"devel/rocinante-lang","version":"$pkg_version","comment":"Run, check and package sketches written in rocinante","maintainer":"$maintainer","www":"https://rocinante-lang.org","abi":"$abi","arch":"$pkg_arch","prefix":"/usr/local","flatsize":$flatsize,"categories":["devel","graphics"],"desc":"$description","deps":{$deps},"messages":[{"message":"$message","type":"install"}]}
JSON

# the packing list: every file, and the folders the package owns
(cd "$work/root/usr/local" && { find bin share/rocinante share/doc/rocinante-lang \( -type f -o -type l \); find share/rocinante share/doc/rocinante-lang -type d | sed 's/^/@dir /'; }) | sort > "$work/plist"
mkdir -p "$dist"
pkg create -r "$work/root" -m "$work/meta" -p "$work/plist" -o "$dist"
file="$dist/rocinante-lang-$pkg_version.pkg"
[ -f "$file" ] || { echo "freebsd-package: pkg create made no $file" >&2; exit 1; }
pkg info -F "$file" | sed -n '1,12p'
# `pkg create` names the file after the package; the file the release publishes says the system and processor as well, like the
# downloads do (`pkg add` takes any file name: the package's own name is in its manifest)
major=$(printf '%s' "$abi" | cut -d: -f2)
published="$dist/rocinante-lang-$pkg_version-freebsd$major-$arch.pkg"
mv "$file" "$published"
echo "freebsd-package: $published ($(du -h "$published" | cut -f1))"
