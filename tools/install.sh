#!/bin/sh
# SPDX-License-Identifier: 0BSD
#
# Installs rocinante from a release's download for this computer: macOS, Linux, FreeBSD or OpenBSD (Windows has its own
# installer). The release workflow attaches this file to each release with the marker in the VERSION line below replaced by that release's
# version, so the one a person runs always installs the release it came with:
#
#     curl -fsSL https://github.com/sandbenders/rocinante/releases/download/v<version>/install.sh | sh
#
# It downloads rocinante-<version>-<system>-<arch>.tar.gz and SHA256SUMS from the same release, checks the archive against the
# checksum, unpacks it into a folder of its own and links `roci` into a folder on the PATH. Nothing needs root and nothing of
# the computer's is changed; an Odin or an SDL the computer has is left alone.
#
#   ROCI_PREFIX     where releases are unpacked (default ~/.local/share/rocinante)
#   ROCI_BIN        where the link to roci goes (default ~/.local/bin)
#   ROCI_BASE_URL   where the release's files are (default the release on GitHub); a file:// folder works, for trying this
#   ROCI_VERSION    another release than the one this file came with
#
# It does not remove anything: to uninstall, delete $PREFIX (every release it unpacked), the link $BIN/roci, and the examples
# folder ~/rocinante if you do not want it. Installing again keeps older releases in $PREFIX, which can be deleted by hand.
#
# Needs curl, tar and a program that works out SHA-256 (shasum, sha256sum or sha256).
set -eu

VERSION="${ROCI_VERSION:-@VERSION@}"
case "$VERSION" in
  @*) echo "install: this copy does not name a release. Use the install.sh attached to a release, or set ROCI_VERSION." >&2; exit 1 ;;
esac
BASE_URL="${ROCI_BASE_URL:-https://github.com/sandbenders/rocinante/releases/download/v$VERSION}"
PREFIX="${ROCI_PREFIX:-$HOME/.local/share/rocinante}"
BIN="${ROCI_BIN:-$HOME/.local/bin}"

case "$(uname -s)" in
  Darwin) system=macos ;;
  Linux) system=linux ;;
  FreeBSD) system=freebsd ;;
  OpenBSD) system=openbsd ;;
  *) echo "install: rocinante has no download for $(uname -s). On Windows use the installer on the releases page." >&2; exit 1 ;;
esac
case "$(uname -m)" in
  arm64 | aarch64) arch=arm64 ;;
  x86_64 | amd64) arch=amd64 ;;
  *) echo "install: rocinante has no download for the processor $(uname -m)." >&2; exit 1 ;;
esac
name="rocinante-$VERSION-$system-$arch"

for tool in curl tar; do
  command -v "$tool" > /dev/null 2>&1 || { echo "install: $tool is not installed." >&2; exit 1; }
done

# The SHA-256 of a file, whichever tool this computer has.
sha256_of() {
  if command -v shasum > /dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1
  elif command -v sha256sum > /dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  elif command -v sha256 > /dev/null 2>&1; then sha256 -q "$1"
  else echo "install: nothing here can work out a SHA-256 (shasum, sha256sum or sha256)." >&2; exit 1
  fi
}

work=$(mktemp -d "${TMPDIR:-/tmp}/rocinante-install.XXXXXX")
trap 'rm -rf "$work"' EXIT INT TERM

echo "Fetching $name"
curl -fsSL -o "$work/$name.tar.gz" "$BASE_URL/$name.tar.gz" ||
  { echo "install: could not fetch $BASE_URL/$name.tar.gz (is there a download of $VERSION for $system $arch?)." >&2; exit 1; }
curl -fsSL -o "$work/SHA256SUMS" "$BASE_URL/SHA256SUMS" ||
  { echo "install: could not fetch $BASE_URL/SHA256SUMS." >&2; exit 1; }

want=$(awk -v f="$name.tar.gz" '$2 == f || $2 == "*" f { print $1; exit }' "$work/SHA256SUMS")
[ -n "$want" ] || { echo "install: SHA256SUMS has no line for $name.tar.gz, so I will not use it." >&2; exit 1; }
got=$(sha256_of "$work/$name.tar.gz")
[ "$got" = "$want" ] || { echo "install: the download is damaged or not the release's: its SHA-256 is $got and SHA256SUMS says $want." >&2; exit 1; }

mkdir -p "$PREFIX" "$BIN"
rm -rf "$PREFIX/$name.partial"
mkdir -p "$PREFIX/$name.partial"
tar -xzf "$work/$name.tar.gz" -C "$PREFIX/$name.partial"
[ -x "$PREFIX/$name.partial/$name/bin/roci" ] || { echo "install: the archive has no bin/roci in it." >&2; rm -rf "$PREFIX/$name.partial"; exit 1; }
rm -rf "$PREFIX/$name"
mv "$PREFIX/$name.partial/$name" "$PREFIX/$name"
rmdir "$PREFIX/$name.partial"
ln -sfn "$PREFIX/$name" "$PREFIX/current"
ln -sf "$PREFIX/current/bin/roci" "$BIN/roci"

echo "Installed rocinante $VERSION in $PREFIX/$name"
# the examples, in a folder of the person's own (a file that is already there is not written over)
"$PREFIX/current/bin/roci" examples || echo "install: the examples were not copied; run: roci examples"

case ":$PATH:" in
  *":$BIN:"*) echo "Run: roci doctor" ;;
  *) echo "Add $BIN to your PATH (for example: export PATH=\"$BIN:\$PATH\" in ~/.profile), then run: roci doctor" ;;
esac
