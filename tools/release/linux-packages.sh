#!/bin/sh
# SPDX-License-Identifier: 0BSD
#
# Runs INSIDE the Linux release image after the download is made: turns the download in /out into a `.deb`, an `.rpm` and an Arch
# package, also in /out. Each puts the whole download in /opt/rocinante (its own libraries inside, so nothing clashes with the
# system's SDL3, shaderc or SPIRV-Cross, and the package asks the system only for the C library, a C++ runtime, curl and
# certificates, and recommends clang, which only compiling a sketch needs) and links /usr/bin/roci to it. The pinned Odin is not in the package: `roci` fetches it into its user's own folder.
#
#     ROCI_MAINTAINER="Name <address>" tools/release/linux-packages.sh <version>
#
# A version with a stage (`2026.1.0-alpha`) sorts before the stable one in every system: `2026.1.0~alpha-1` for Debian, release
# `0.alpha` for an RPM, `2026.1.0_alpha-1` for Arch.
set -eu
version="${1:?usage: linux-packages.sh <version>}"
maintainer="${ROCI_MAINTAINER:?set ROCI_MAINTAINER to the packager, as: Name <address>}"
case "$(uname -m)" in
  aarch64 | arm64) arch=arm64; rpm_arch=aarch64; arch_arch=aarch64 ;;
  x86_64 | amd64) arch=amd64; rpm_arch=x86_64; arch_arch=x86_64 ;;
  *) echo "linux-packages: no packages for $(uname -m)" >&2; exit 1 ;;
esac
tarball="/out/rocinante-$version-linux-$arch.tar.gz"
[ -f "$tarball" ] || { echo "linux-packages: $tarball is not there" >&2; exit 1; }

base="${version%%-*}"
stage_word="${version#"$base"}"
stage_word="${stage_word#-}"
if [ -n "$stage_word" ]; then
  deb_version="$base~$stage_word-1"; rpm_release="0.$stage_word"; arch_version="${base}_$(printf '%s' "$stage_word" | tr '-' '_')-1"
else
  deb_version="$base-1"; rpm_release="1"; arch_version="$base-1"
fi
description="A powerful and easy to learn language for pictures, animation, sound and interaction, on a GPU engine (Vulkan, Metal, Direct3D 12), with the roci command to run, check and package sketches."
homepage="https://rocinante-lang.org"

root=/tmp/pkgroot
rm -rf "$root" && mkdir -p "$root/opt"
tar -xzf "$tarball" -C "$root/opt"
mv "$root/opt/rocinante-$version-linux-$arch" "$root/opt/rocinante"
mkdir -p "$root/usr/bin" "$root/usr/share/doc/rocinante-lang"
ln -s /opt/rocinante/bin/roci "$root/usr/bin/roci"
cp "$root/opt/rocinante/share/rocinante/LICENSE" "$root/usr/share/doc/rocinante-lang/copyright"
cp "$root/opt/rocinante/share/rocinante/docs/packaged-notices.txt" "$root/usr/share/doc/rocinante-lang/notices.txt"
chmod -R go-w "$root"
size_kb=$(du -sk "$root" | cut -f1)

# ---- Debian: dpkg-deb ----
# The version inside keeps its ~ (so 2026.1.0~alpha-1 sorts before 2026.1.0-1), but the file name has a dot there: GitHub
# turns a ~ in an uploaded name into a dot, and SHA256SUMS, made from the names here, then named a file the release did not have.
deb="/out/rocinante-lang_$(printf '%s' "$deb_version" | tr '~' '.')_$arch.deb"
rm -rf /tmp/debroot && cp -a "$root" /tmp/debroot && mkdir -p /tmp/debroot/DEBIAN
cat > /tmp/debroot/DEBIAN/control <<EOF
Package: rocinante-lang
Conflicts: rocinante
Replaces: rocinante
Version: $deb_version
Architecture: $arch
Maintainer: $maintainer
Installed-Size: $size_kb
Depends: libc6 (>= 2.36), libstdc++6, curl, ca-certificates
Recommends: clang, binutils, zstd, squashfs-tools
Section: devel
Priority: optional
Homepage: $homepage
Description: Powerful, easy to learn language for pictures, animation, sound and interaction
 $description
 The roci command runs a sketch with live reload, checks and formats it, and packages it
 as an app. The download carries its own SDL3, SDL3_ttf, shaderc and SPIRV-Cross in
 /opt/rocinante, so it does not touch the system's. The Odin compiler a compiled sketch
 needs is fetched once into the user's own folder the first time.
EOF
dpkg-deb --root-owner-group --build /tmp/debroot "$deb" > /dev/null
echo "linux-packages: $deb"

# ---- RPM: rpmbuild ----
command -v rpmbuild > /dev/null 2>&1 || { apt-get update -qq > /dev/null && apt-get install -y -qq --no-install-recommends rpm > /dev/null; }
rm -rf /tmp/rpmbuild && mkdir -p /tmp/rpmbuild/SPECS /tmp/rpmbuild/RPMS
cat > /tmp/rpmbuild/SPECS/rocinante-lang.spec <<EOF
Name: rocinante-lang
Obsoletes: rocinante < 2026.1.1
Version: $base
Release: $rpm_release
Summary: A powerful and easy to learn language for pictures, animation, sound and interaction, on a GPU engine (Vulkan, Metal, Direct3D 12)
License: 0BSD
URL: $homepage
Packager: $maintainer
# the download carries its own libraries: they are neither provided to the system nor looked for in it
AutoReqProv: no
Requires: glibc >= 2.36, libstdc++, curl, ca-certificates
Recommends: clang, binutils, zstd, squashfs-tools
%global debug_package %{nil}
%global _build_id_links none
%define __os_install_post %{nil}
%description
$description
The download carries its own SDL3, SDL3_ttf, shaderc and SPIRV-Cross in /opt/rocinante, so it does not touch the system's.
%install
mkdir -p %{buildroot}
cp -a $root/. %{buildroot}/
%files
/opt/rocinante
/usr/bin/roci
/usr/share/doc/rocinante-lang
EOF
rpmbuild -bb --quiet --target "$rpm_arch" --define "_topdir /tmp/rpmbuild" --define "_rpmfilename %%{NAME}-%%{VERSION}-%%{RELEASE}.%%{ARCH}.rpm" /tmp/rpmbuild/SPECS/rocinante-lang.spec
cp "/tmp/rpmbuild/RPMS/rocinante-lang-$base-$rpm_release.$rpm_arch.rpm" /out/
echo "linux-packages: /out/rocinante-lang-$base-$rpm_release.$rpm_arch.rpm"

# ---- Arch: a tar of the files with .PKGINFO, zstd-compressed (what makepkg makes, without needing makepkg) ----
pkg="/out/rocinante-lang-$arch_version-$arch_arch.pkg.tar.zst"
rm -rf /tmp/archroot && cp -a "$root" /tmp/archroot
cat > /tmp/archroot/.PKGINFO <<EOF
pkgname = rocinante-lang
pkgbase = rocinante-lang
replaces = rocinante
conflict = rocinante
pkgver = $arch_version
pkgdesc = $description
url = $homepage
builddate = $(date +%s)
packager = $maintainer
size = $((size_kb * 1024))
arch = $arch_arch
license = 0BSD
depend = glibc
depend = gcc-libs
depend = curl
depend = ca-certificates
optdepend = clang: compiling and packaging a sketch (roci run needs nothing)
optdepend = binutils: packaging a Linux app
optdepend = zstd: packaging a Linux app
optdepend = squashfs-tools: packaging a Linux app as an AppImage
EOF
(cd /tmp/archroot && tar --owner=0 --group=0 --numeric-owner -cf - .PKGINFO opt usr | zstd -q -19 -o "$pkg")
echo "linux-packages: $pkg"
