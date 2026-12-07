# SPDX-License-Identifier: 0BSD
#
# The image ORION's GitLab jobs run in: Arch with everything the pipeline needs
# already installed, so a job starts compiling at once instead of downloading and
# installing about a gigabyte first. The runner pulls images only when they are
# missing, so the image built on ORION itself is the one the jobs use.
#
# Build it on ORION, from the repository root, and again now and then to bring Arch
# up to date (a new Odin in ODIN_VERSION needs no rebuild: the pipeline fetches it
# when the image's is another):
#
#   docker build --pull -t rocinante-ci -f tools/ci/orion.Dockerfile .
FROM archlinux:latest

# meson, ninja and nasm build the AV1 decoder (tools/video-libs.sh); clang links Odin's programs; unzip opens accesskit-c's release archive (tools/ui-libs.sh accesskit); gcc (with its binutils) compiles Dear ImGui, which is C++, with tools/ui-libs.sh; sdl3 is linked by the engine's tests; diffutils for
# the format checks; openssh pushes main to the GitHub mirror; shaderc and spirv-cross translate a sketch's own shaders (the tests link
# them); vulkan-swrast is Mesa's software Vulkan (lavapipe), which draws
# the golden images. The package cache is emptied so the image stays small.
RUN pacman -Syu --noconfirm clang gcc make cmake meson ninja nasm curl tar unzip git sdl3 sdl3_ttf shaderc spirv-cross diffutils openssh vulkan-swrast \
 && yes | pacman -Scc

# The pinned Odin, in /opt/odin.
COPY ODIN_VERSION /tmp/rocinante/ODIN_VERSION
COPY tools/ci/install-odin.sh /tmp/rocinante/tools/ci/install-odin.sh
RUN /tmp/rocinante/tools/ci/install-odin.sh /opt/odin && rm -rf /tmp/rocinante

# accesskit-c's release archive (67 MB, every system's library) when it sits in the build context, because GitHub's download host
# is sometimes too slow for a job (11 KB/s on 2026-11-18): tools/ui-libs.sh uses /opt/accesskit/accesskit-c-<tag>.zip before it
# downloads, and checks its sha256 as it does a downloaded one. Download it once, next to the repository's files, with
# `wget -c https://github.com/AccessKit/accesskit-c/releases/download/<tag>/accesskit-c-<tag>.zip` (git ignores it). The Dockerfile
# is listed too, so the pattern still matches something when there is no archive.
COPY tools/ci/orion.Dockerfile accesskit-c-*.zi[p] /opt/accesskit/
