#!/bin/sh
# SPDX-License-Identifier: 0BSD
#
# Turns the OpenBSD download into a package of rocinante itself, `rocinante-lang-<version>.tgz`, for `pkg_add`: everything the download holds in
# /usr/local/libexec/rocinante (the program in `bin`, the SDL3_ttf it carries in `lib`, what a compiled sketch is built with in
# `share/rocinante`), with `/usr/local/bin/roci` a link to the program, which finds its libraries and its source beside its own `bin`
# folder whichever way it is started (a link or a search of the PATH both tried). It depends on the packages that own the libraries
# the program asks for (found with `readelf`, `ldd` and `pkg_info`, as `roci package openbsd` does for an app) and on what building the
# pinned Odin needs, git, gmake and LLVM: `roci` builds that release itself, once, the first time a sketch is compiled, and never
# touches an Odin the person has. Made by the base system's `pkg_create` from the download in `output/dist`; the package is unsigned,
# so it is installed with `pkg_add -D unsigned`.
#
#     ROCI_MAINTAINER="Name <address>" tools/release/openbsd-package.sh <version> [folder with the download, default output/dist]
#
# `ROCI_LLVM` is the LLVM the package depends on, as a version pattern of pkg_info and pkg_add (default `llvm`), and is
# meant for trying this on a computer that has another one. A version with a stage (`2026.1.0-alpha`) is `2026.1.0alpha` for pkg_add, which sorts before `2026.1.0`.
# Run from the root of the repository, on OpenBSD.
set -eu
version="${1:?usage: openbsd-package.sh <version> [folder]}"
dist="${2:-output/dist}"
maintainer="${ROCI_MAINTAINER:?set ROCI_MAINTAINER to the packager, as: Name <address>}"
llvm="${ROCI_LLVM:-llvm}"
[ "$(uname -s)" = OpenBSD ] || { echo "openbsd-package: this makes a package for OpenBSD, on OpenBSD" >&2; exit 1; }
arch=$(uname -m)
case "$arch" in arm64 | aarch64) arch=arm64 ;; x86_64 | amd64) arch=amd64 ;; esac
name="rocinante-$version-openbsd-$arch"
tarball="$dist/$name.tar.gz"
[ -f "$tarball" ] || { echo "openbsd-package: $tarball is not there (odin run build -- dist $version first)" >&2; exit 1; }
pkg_version=$(printf '%s' "$version" | sed 's/-//')
machine=$(uname -m)

work=$(mktemp -d "${TMPDIR:-/tmp}/roci-package.XXXXXX")
trap 'rm -rf "$work"' EXIT INT TERM
prefix=/usr/local
home=libexec/rocinante
tree="$work/root$prefix" # pkg_create reads the files from here: the prefix inside the folder it is given
mkdir -p "$work/unpacked" "$tree/$home" "$tree/bin" "$tree/share/doc/rocinante-lang" "$work/pkg"
tar -xzf "$tarball" -C "$work/unpacked"
src="$work/unpacked/$name"
cp -R "$src/bin" "$src/lib" "$src/share" "$tree/$home/"
ln -s "../$home/bin/roci" "$tree/bin/roci"
cp "$src/share/rocinante/LICENSE" "$tree/share/doc/rocinante-lang/LICENSE"
cp "$src/share/rocinante/docs/packaged-notices.txt" "$tree/share/doc/rocinante-lang/notices.txt"
rm "$tree/$home/share/rocinante/openbsd-packages.txt"
chmod -R u=rwX,go=rX "$tree"
chmod 755 "$tree/$home/bin/roci"

# where a package is in the ports tree, as the spec pkg_create -P takes it: `devel/sdl3:sdl3-*:sdl3-3.4.20` for the package `sdl3-3.4.20`
depend_for() { # $1 the installed package, $2 the packages that satisfy it when that is not any version of the same name
  full=$1
  stem=$(printf '%s' "$full" | sed 's/-[0-9][^-]*$//')
  accepts=${2:-$stem-*}
  path=$(pkg_info -f "$full" | sed -n 's/^@comment pkgpath=\([^ ]*\).*/\1/p' | head -n 1)
  [ -n "$path" ] || { echo "openbsd-package: pkg_info does not say where $full is in the ports tree" >&2; exit 1; }
  printf '%s:%s:%s' "$path" "$accepts" "$full"
}

: > "$work/pkg/deps"
: > "$work/pkg/specs"
add_dep() { grep -qxF "$1" "$work/pkg/deps" || printf '%s\n' "$1" >> "$work/pkg/deps"; }

# the libraries the program asks for: the base system's are only listed, a package's are listed and the package is a dependency,
# and the one the download carries is left out
binary="$tree/$home/bin/roci"
readelf -d "$binary" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' > "$work/pkg/needed"
ldd "$binary" > "$work/pkg/ldd" 2>&1
while read -r lib; do
  [ -f "$tree/$home/lib/$lib" ] && continue
  path=$(awk -v n="$lib" '$3 == "rlib" && length($NF) > length(n) && substr($NF, length($NF) - length(n)) == "/" n {print $NF; exit}' "$work/pkg/ldd")
  [ -n "$path" ] || { echo "openbsd-package: the program asks for $lib, which the loader cannot find" >&2; exit 1; }
  file=${path##*/}
  # libSDL3.so.0.1 is SDL3.0.1: the name, the major and the minor number
  spec=$(printf '%s' "$file" | sed -n 's/^lib\(.*\)\.so\.\([0-9][0-9]*\)\.\([0-9][0-9]*\)$/\1.\2.\3/p')
  [ -n "$spec" ] || { echo "openbsd-package: $path has no major and minor number in its name" >&2; exit 1; }
  printf '%s\n' "$spec" >> "$work/pkg/specs"
  case "$path" in
    /usr/lib/* | /usr/X11R6/lib/*) ;;
    /usr/local/lib/*)
      owner=$(pkg_info -E "$path" | awk 'NR == 1 {print $NF}')
      [ -n "$owner" ] || { echo "openbsd-package: no package owns $path" >&2; exit 1; }
      add_dep "$(depend_for "$owner")"
      ;;
    *) echo "openbsd-package: $path is in neither the base system nor a package" >&2; exit 1 ;;
  esac
done < "$work/pkg/needed"

# what building the pinned Odin needs, which `roci` does the first time a sketch is compiled
for want in "git-*" "gmake-*" "$llvm"; do
  full=$(pkg_info -I "$want" | awk 'NR == 1 {print $1}')
  [ -n "$full" ] || { echo "openbsd-package: no package $want is installed here, and the package depends on it (pkg_add)" >&2; exit 1; }
  case "$want" in
    llvm-*) add_dep "$(depend_for "$full" "$want")" ;;
    *) add_dep "$(depend_for "$full")" ;;
  esac
done
odin_pin=$(tr -d '[:space:]' < "$src/share/rocinante/ODIN_VERSION")

# the packing list: the files and the folders the package owns, the program as a @bin and the carried library as a @so
{
  (cd "$tree" && find bin share/doc "$home" \( -type f -o -type l \) | sort | while read -r f; do
    case "$f" in
      "$home/bin/roci") echo "@bin $f" ;;
      "$home/lib/"*.so.*) echo "@so $f" ;;
      *) echo "$f" ;;
    esac
  done)
  (cd "$tree" && find share/doc/rocinante-lang "$home" -type d | sort | sed 's|$|/|')
} > "$work/pkg/plist"

printf '%s\n' "rocinante is a powerful and easy to learn language for pictures, animation, sound and interaction, on a GPU engine (Vulkan, Metal, Direct3D 12). The roci command runs, checks and packages sketches written in it." > "$work/pkg/desc"
printf '%s\n' "" "The first time a sketch is compiled roci builds Odin $odin_pin from its source, once, in its own folder (a few minutes; it needs the network), and never touches an Odin you may have." "roci examples copies the examples to ~/rocinante/examples, and roci run runs one." >> "$work/pkg/desc"

set --
while read -r dep; do set -- "$@" -P "$dep"; done < "$work/pkg/deps"
while read -r spec; do set -- "$@" -W "$spec"; done < "$work/pkg/specs"
mkdir -p "$dist"
out="$dist/rocinante-lang-$pkg_version.tgz"
pkg_create -x -A "$machine" \
  -D "COMMENT=Run, check and package sketches written in rocinante" -D "FULLPKGPATH=devel/rocinante-lang" \
  -D "HOMEPAGE=https://rocinante-lang.org" -D "MAINTAINER=$maintainer" \
  -d "$work/pkg/desc" -f "$work/pkg/plist" -B "$work/root" -p "$prefix" "$@" "$out"
[ -f "$out" ] || { echo "openbsd-package: pkg_create made no $out" >&2; exit 1; }
# the package is not signed, so pkg_info is told that is all right, as pkg_add is
pkg_info -f -D unsigned "$out" | sed -n '1,30p'
# the file keeps the name pkg_create gave it, rocinante-lang-<version>.tgz: pkg_add refuses a package whose file name is not its
# name ("Package name is not consistent", found 2026-12-04 with the system's name added), so the OpenBSD package cannot say the
# system in its file name the way the FreeBSD one does; only OpenBSD takes a .tgz package
echo "openbsd-package: $out ($(du -h "$out" | cut -f1))"
