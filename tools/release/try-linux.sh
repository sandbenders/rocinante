#!/bin/sh
# SPDX-License-Identifier: 0BSD
#
# Runs INSIDE a clean Debian 12 container (nothing of rocinante in it, only what a person has): tries the Linux download in /out
# as someone who installs it would, with install.sh, then `roci doctor`, `roci check`, the type-check by the Odin it fetches, a
# picture drawn on Mesa's software Vulkan, and `roci package linux` of a sketch (which compiles with the libraries the download
# carries and tries the app). /tools is the repository's `tools` folder and /examples its examples.
#
#     tools/release/try-linux.sh <version>
set -eu
version="${1:?usage: try-linux.sh <version>}"
arch=$(uname -m)
case "$arch" in aarch64) arch=arm64 ;; x86_64) arch=amd64 ;; esac
export DEBIAN_FRONTEND=noninteractive
# what a person has: curl, and clang, which Odin links with; mesa for a picture without a graphics card
apt-get update -qq > /dev/null
apt-get install -y -qq --no-install-recommends ca-certificates curl clang libvulkan1 mesa-vulkan-drivers > /dev/null

trial=/tmp/trial
rm -rf "$trial" && mkdir -p "$trial/files" "$trial/home"
cp "/out/rocinante-$version-linux-$arch.tar.gz" "$trial/files/"
cp "/out/rocinante-$version-linux-$arch.tar.gz.sha256" "$trial/files/SHA256SUMS"
sed "s/@VERSION@/$version/" /tools/install.sh > "$trial/install.sh"
export HOME="$trial/home"
env -i HOME="$HOME" PATH=/usr/bin:/bin ROCI_BASE_URL="file://$trial/files" sh "$trial/install.sh"
roci="$HOME/.local/bin/roci"
run() { env -i HOME="$HOME" PATH=/usr/bin:/bin ROCI_DATA="$trial/data" ROCI_ASSUME_YES=1 ROCI_COMPILE_CHECK="${ROCI_COMPILE_CHECK:-}" \
  SDL_VIDEODRIVER=offscreen VK_DRIVER_FILES="$(ls /usr/share/vulkan/icd.d/lvp_icd*.json | tr '\n' ':')" "$roci" "$@"; }

# nothing the program asks for may come from outside the download or the system
# (the link is followed first: the loader finds `lib` beside the real program, and so must the check)
real=$(readlink -f "$roci")
for lib in "$real" "$(dirname "$real")"/../lib/*.so*; do
  if env -i PATH=/usr/bin:/bin ldd "$lib" | grep "not found"; then echo "try-linux: a library is missing for $lib" >&2; exit 1; fi
done
if env -i PATH=/usr/bin:/bin ldd "$real" | grep "=>" | grep -v -e "$(dirname "$real")/../lib/" -e '/lib/' -e '/lib64/' -e '/usr/lib/'; then
  echo "try-linux: roci asks for a library from somewhere else" >&2; exit 1
fi
# and nothing that belongs to a build computer is left in what is carried: no HarfBuzz, FreeType or glib is asked for
if env -i PATH=/usr/bin:/bin ldd "$(dirname "$real")"/../lib/libSDL3_ttf.so.0 | grep -i -e harfbuzz -e freetype -e glib; then
  echo "try-linux: SDL3_ttf asks for a library the download does not carry" >&2; exit 1
fi
test -f "$HOME/rocinante/examples/circle/sketch.roci"
run doctor
run check "$HOME/rocinante/examples/circle"
ROCI_COMPILE_CHECK=1 run run --compile "$HOME/rocinante/examples/circle"
run run "$HOME/rocinante/examples/circle" --frames 3 --screenshot "$trial/circle.png"
test -s "$trial/circle.png"
cp -R "$HOME/rocinante/examples/circle" "$trial/circle-app"
run package linux "$trial/circle-app" --name Circle --id org.example.circle --version 1.0.0 --yes --format tar
ls "$trial/circle-app/output/package/linux"
echo "try-linux: the download works"
