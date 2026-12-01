#!/bin/sh
# SPDX-License-Identifier: 0BSD
#
# Tries a FreeBSD or OpenBSD download as someone who installs it would, on a computer of that system or in the release workflow's virtual machine,
# from a fresh home folder and a PATH that names only the system and the packages' folder: install.sh, `roci examples`,
# `roci doctor`, `roci check`, a sketch compiled and drawn on Mesa's software Vulkan when it is there, and `roci package` of its system.
# The packages the download's README names (and Odin) must already be installed. Run from the root of the repository.
#
#     tools/release/try-bsd.sh <version> [folder with the download, default output/dist]
#     ROCI_TRIAL_KEEP=1 tools/release/try-bsd.sh <version>     keeps the folder, whose name it says, to install the app's package from
set -eu
version="${1:?usage: try-bsd.sh <version> [folder]}"
dist="${2:-output/dist}"
root=$(pwd)
arch=$(uname -m)
case "$arch" in arm64 | aarch64) arch=arm64 ;; x86_64 | amd64) arch=amd64 ;; esac
system=$(uname -s | tr '[:upper:]' '[:lower:]')
name="rocinante-$version-$system-$arch"

trial=$(mktemp -d "${TMPDIR:-/tmp}/roci-trial.XXXXXX")
# the folder is removed at the end, unless ROCI_TRIAL_KEEP is set: then what was made in it (the app's package, for one) can be tried by hand
trap 'if [ -z "${ROCI_TRIAL_KEEP:-}" ]; then rm -rf "$trial"; else echo "try-bsd: kept $trial"; fi' EXIT INT TERM
mkdir -p "$trial/files" "$trial/home"
cp "$dist/$name.tar.gz" "$trial/files/"
cp "$dist/$name.tar.gz.sha256" "$trial/files/SHA256SUMS"
sed "s/@VERSION@/$version/" "$root/tools/install.sh" > "$trial/install.sh"
HOME="$trial/home"
export HOME
path=/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin
env -i HOME="$HOME" PATH="$path" ROCI_BASE_URL="file://$trial/files" sh "$trial/install.sh"
roci="$HOME/.local/bin/roci"

# a software Vulkan driver gives a picture where there is no graphics card (a virtual machine); a computer with one uses its own
icd=""
for f in /usr/local/share/vulkan/icd.d/lvp_icd*.json; do [ -f "$f" ] && icd="$f"; done
run() { env -i HOME="$HOME" PATH="$path" ROCI_DATA="$trial/data" ROCI_ASSUME_YES=1 ${ROCI_ODIN:+ROCI_ODIN="$ROCI_ODIN"} ${ROCI_COMPILE_CHECK:+ROCI_COMPILE_CHECK="$ROCI_COMPILE_CHECK"} ${icd:+VK_DRIVER_FILES="$icd" SDL_VIDEODRIVER=offscreen} "$roci" "$@"; }

# nothing the program asks for may come from outside the base system and the packages
real="$HOME/.local/share/rocinante/$name/bin/roci"
if ldd "$real" | grep "not found"; then echo "try-bsd: a library is missing for roci" >&2; exit 1; fi
if ldd "$real" | grep -e '=>' -e ' rlib ' | grep -v -e ' /lib/' -e ' /usr/lib/' -e ' /usr/local/lib/' -e ' /usr/X11R6/lib/' -e " $HOME/.local/share/rocinante/$name/lib/" -e " $HOME/.local/share/rocinante/$name/bin/../lib/"; then
  echo "try-bsd: roci asks for a library from somewhere else" >&2; exit 1
fi
test -f "$HOME/rocinante/examples/circle/sketch.roci"
run doctor
run doctor
run check "$HOME/rocinante/examples/circle"
if [ -n "${ROCI_TRIAL_NO_PICTURE:-}" ]; then
  # a virtual machine with no graphics card and no software Vulkan (OpenBSD has none) cannot draw: the sketch is compiled to the end
  # but not run, and no app is made, since making one runs it
  ROCI_COMPILE_CHECK=1 run run --compile "$HOME/rocinante/examples/circle"
  echo "try-bsd: the download works (nothing was drawn: ROCI_TRIAL_NO_PICTURE is set)"
  exit 0
fi
run run --compile --frames 3 --screenshot "$trial/compiled.png" "$HOME/rocinante/examples/circle"
test -s "$trial/compiled.png"
run run "$HOME/rocinante/examples/circle" --frames 3 --screenshot "$trial/circle.png"
test -s "$trial/circle.png"
cp -R "$HOME/rocinante/examples/circle" "$trial/circle-app"
run package "$system" "$trial/circle-app" --name Circle --id org.example.circle --version 1.0.0 --maintainer "Trial <trial@example.invalid>" --yes
ls "$trial/circle-app/output/package/$system"
echo "try-bsd: the download works"
