#!/bin/sh
# SPDX-License-Identifier: 0BSD
#
# Builds the AV1 decoder dav1d and the VP9 and VP8 decoder libvpx, static, with the VP9 encoder, into
# .cache/sound/video (include/ and lib/), for tools/sound-libs.sh to link into the sound library. They
# are built with their assembly where the processor has it: dav1d needs meson and ninja, libvpx
# needs make, and on x86 both need nasm (without it the build goes on without assembly, slower, and
# says so). A computer without meson, ninja or make builds rocinante without these two decoders
# (WebM and MP4 movies are then not opened) and this script exits 3 to say so. Prints nothing on
# success but the folder.
#
#     tools/video-libs.sh
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
cache_home="${ROCI_CACHE:-$root/.cache}"
out="$cache_home/sound/video"
if [ -f "$out/lib/libdav1d.a" ] && [ -f "$out/lib/libvpx.a" ] && [ "$out/lib/libdav1d.a" -nt "$root/tools/video-libs.sh" ] && [ "$out/lib/libdav1d.a" -nt "$root/tools/fetch-video.sh" ]; then
	echo "$out"
	exit 0
fi
for tool in meson ninja make; do
	command -v "$tool" >/dev/null 2>&1 && continue
	echo "video-libs: $tool is not installed, so AV1 and VP9 movies are left out" >&2
	exit 3
done
dav1d=$("$root/tools/fetch-video.sh" dav1d) || exit 1
vpx=$("$root/tools/fetch-video.sh" vpx) || exit 1
work="$cache_home/sound/video-build"
rm -rf "$work" "$out"
mkdir -p "$work" "$out/lib" "$out/include"
jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)

arch=$(uname -m)
asm=yes
case "$arch" in
x86_64 | amd64 | i386 | i686)
	if ! command -v nasm >/dev/null 2>&1; then
		echo "video-libs: nasm is not installed, so AV1 and VP9 are built without assembly (slower); install nasm for the fast decoders" >&2
		asm=no
	fi
	;;
esac

# dav1d
dav1d_asm=true
[ "$asm" = no ] && dav1d_asm=false
meson setup "$work/dav1d" "$dav1d" -Ddefault_library=static -Denable_tools=false -Denable_tests=false -Denable_examples=false \
	-Dbuildtype=release -Db_staticpic=true -Denable_asm=$dav1d_asm -Dc_args=-fvisibility=hidden --prefix="$work/dav1d-inst" >"$work/dav1d.log" 2>&1 || { cat "$work/dav1d.log" >&2; exit 1; }
ninja -C "$work/dav1d" >>"$work/dav1d.log" 2>&1 || { tail -30 "$work/dav1d.log" >&2; exit 1; }
cp "$work/dav1d/src/libdav1d.a" "$out/lib/"
mkdir -p "$out/include/dav1d"
cp "$dav1d/include/dav1d/"*.h "$out/include/dav1d/"

# libvpx
target=
case "$(uname -s)-$arch" in
Darwin-arm64) target=--target=arm64-darwin23-gcc ;;
esac
asm_flag=
[ "$asm" = no ] && asm_flag=--disable-x86asm
# libvpx looks for the assembler with `which`, which a minimal container may not have, and then says neither nasm nor yasm is installed.
case "$arch" in
x86_64 | amd64 | i386 | i686) [ "$asm" = yes ] && asm_flag=--as=nasm ;;
esac
mkdir -p "$work/vpx"
(
	cd "$work/vpx"
	"$vpx/configure" $target $asm_flag --disable-examples --disable-tools --disable-docs --disable-unit-tests \
		--disable-vp8-encoder --disable-webm-io --enable-pic --disable-install-bins --disable-install-srcs \
		--enable-static --disable-shared --extra-cflags=-fvisibility=hidden >"$work/vpx.log" 2>&1 &&
		make -j"$jobs" >>"$work/vpx.log" 2>&1
) || { tail -30 "$work/vpx.log" >&2; exit 1; }
cp "$work/vpx/libvpx.a" "$out/lib/"
mkdir -p "$out/include/vpx"
cp "$vpx/vpx/"*.h "$out/include/vpx/"
rm -rf "$work"
echo "$out"
