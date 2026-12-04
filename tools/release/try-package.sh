#!/bin/sh
# SPDX-License-Identifier: 0BSD
#
# Runs INSIDE a clean container of a distribution (nothing of rocinante in it): installs the package of its kind from /out through
# the distribution's own package manager, which has to find everything the package asks for, then tries the program, and removes
# the package and looks for what it left behind. /tools is the repository's `tools` folder.
#
#     tools/release/try-package.sh deb|rpm|pacman <version>
set -eu
kind="${1:?usage: try-package.sh deb|rpm|pacman <version>}"
version="${2:?usage: try-package.sh deb|rpm|pacman <version>}"
case "$(uname -m)" in aarch64 | arm64) arch=arm64 ;; *) arch=amd64 ;; esac
base="${version%%-*}"
word="${version#"$base"}"; word="${word#-}"
export DEBIAN_FRONTEND=noninteractive
case "$kind" in
  deb)
    file=$(ls /out/rocinante-lang_*_"$arch".deb)
    apt-get update -qq > /dev/null
    # the package manager, not this script, finds curl and the rest the package asks for; clang is only recommended (`roci run` needs
    # nothing), so it is installed as a person who compiles would
    apt-get install -y -qq --no-install-recommends "$file" > /dev/null
    apt-get install -y -qq --no-install-recommends clang > /dev/null
    apt-get install -y -qq --no-install-recommends libvulkan1 mesa-vulkan-drivers > /dev/null
    ;;
  rpm)
    file=$(ls /out/rocinante-lang-*."$(uname -m)".rpm)
    dnf install -y -q "$file" > /dev/null
    # not part of the package: a minimal image lacks `su`, and a picture needs a Vulkan driver
    dnf install -y -q util-linux mesa-vulkan-drivers vulkan-loader > /dev/null 2>&1
    ;;
  pacman)
    file=$(ls /out/rocinante-lang-*-"$(uname -m)".pkg.tar.zst)
    # pacman's download sandbox needs a system call that an emulated processor (an x86-64 image on an Apple silicon Mac) lacks, and
    # this container is thrown away
    sed -i '/^\[options\]/a DisableSandbox' /etc/pacman.conf
    pacman -Syu --noconfirm --needed > /dev/null
    pacman -U --noconfirm "$file" > /dev/null
    pacman -S --noconfirm --needed clang > /dev/null
    pacman -S --noconfirm --needed vulkan-swrast vulkan-icd-loader > /dev/null 2>&1
    ;;
esac
echo "try-package: installed $file"
test -x /usr/bin/roci
test -d /opt/rocinante/share/rocinante/examples
# a non-root person, with only what the package manager gave
user=person
id "$user" > /dev/null 2>&1 || useradd -m "$user"
as_user() { su "$user" -c "env -i HOME=/home/$user PATH=/usr/bin:/bin ROCI_DATA=/home/$user/data ROCI_ASSUME_YES=1 SDL_VIDEODRIVER=offscreen VK_DRIVER_FILES=\$(ls /usr/share/vulkan/icd.d/lvp_icd*.json | tr '\n' ':') $*"; }
as_user roci doctor
as_user roci examples
as_user roci check /home/$user/rocinante/examples/circle
as_user roci run /home/$user/rocinante/examples/circle --frames 3 --screenshot /home/$user/c.png
test -s /home/$user/c.png
as_user "ROCI_COMPILE_CHECK=1 roci run --compile /home/$user/rocinante/examples/circle"
# the library the package carries must not take the system's place
if ldconfig -p | grep -e libSDL3 -e libshaderc -e libspirv-cross | grep -q /opt/rocinante; then echo "try-package: the package put a library where the system looks" >&2; exit 1; fi
# removing it leaves nothing in /opt or /usr/bin
case "$kind" in
  deb) apt-get remove -y -qq rocinante-lang > /dev/null ;;
  rpm) dnf remove -y -q rocinante-lang > /dev/null ;;
  pacman) pacman -R --noconfirm rocinante-lang > /dev/null ;;
esac
test ! -e /opt/rocinante && test ! -e /usr/bin/roci || { echo "try-package: removing the package left files behind" >&2; ls -la /opt /usr/bin/roci >&2; exit 1; }
echo "try-package: $kind works"
