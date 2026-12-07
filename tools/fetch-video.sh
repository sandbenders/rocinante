#!/bin/sh
# SPDX-License-Identifier: 0BSD
#
# Fetches the source of one video decoder into .cache/sound/src and prints its folder, for
# tools/video-libs.sh: dav1d (VideoLAN, BSD-2-Clause, AV1) or vpx (the WebM Project's libvpx,
# BSD-3-Clause, VP9 and VP8). The archive's checksum is checked, and a copy that is there already is
# used as it is. Needs curl and tar (and xz for dav1d's archive).
#
#     tools/fetch-video.sh dav1d
#     tools/fetch-video.sh vpx
set -eu

DAV1D_VERSION=1.5.5
DAV1D_SHA256=ca96b1d0ba3f01f55de7231d775892b64994ba061aaeeaaa4f662a390b3abf9e
DAV1D_URL="https://downloads.videolan.org/pub/videolan/dav1d/$DAV1D_VERSION/dav1d-$DAV1D_VERSION.tar.xz"
VPX_VERSION=1.17.0
VPX_SHA256=1020f184046187baa2985dbde38e0691f49c44088bca7a1842b0236c6081dc0a
VPX_URL="https://github.com/webmproject/libvpx/archive/refs/tags/v$VPX_VERSION.tar.gz"

case "${1:-}" in
dav1d) name=dav1d-$DAV1D_VERSION url=$DAV1D_URL sum_wanted=$DAV1D_SHA256 archive_name=$name.tar.xz check=meson.build ;;
vpx) name=libvpx-$VPX_VERSION url=$VPX_URL sum_wanted=$VPX_SHA256 archive_name=$name.tar.gz check=configure ;;
*) echo "usage: fetch-video.sh dav1d|vpx" >&2; exit 2 ;;
esac

root=$(cd "$(dirname "$0")/.." && pwd)
# where the builds are kept: beside the source in a clone of the repository, in the person's own folder (ROCI_CACHE) for a copy that was installed
cache_home="${ROCI_CACHE:-$root/.cache}"
src="$cache_home/sound/src"
folder="$src/$name"
if [ -f "$folder/$check" ]; then
	echo "$folder"
	exit 0
fi
mkdir -p "$src"
archive="$src/$archive_name"
curl -fsSL --retry 5 --retry-delay 5 --retry-all-errors --connect-timeout 30 -o "$archive" "$url" || { echo "fetch-video: cannot download $url" >&2; exit 1; }
if command -v sha256sum >/dev/null 2>&1; then
	sum=$(sha256sum "$archive" | cut -d ' ' -f 1)
elif command -v shasum >/dev/null 2>&1; then
	sum=$(shasum -a 256 "$archive" | cut -d ' ' -f 1)
else
	sum=$(sha256 -q "$archive")
fi
if [ "$sum" != "$sum_wanted" ]; then
	rm -f "$archive"
	echo "fetch-video: the archive's checksum is $sum, not $sum_wanted" >&2
	exit 1
fi
tar -xf "$archive" -C "$src"
rm -f "$archive"
echo "$folder"
