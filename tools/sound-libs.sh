#!/bin/sh
# SPDX-License-Identifier: 0BSD
#
# Builds the sound file decoders into .cache/sound (ignored by git): vendor/sound/c/roci_sound.c,
# which holds miniaudio's decoders and stb_vorbis from the vendor folder of the Odin on the
# PATH, so their versions are the pinned Odin's, and libopus, fetched here (curl and tar; its
# checksum is checked) and built beside them into the same library. Needs a C compiler (cc; on Windows MSVC's cl
# and lib, from Git Bash started inside vcvars64.bat).
#
#     tools/sound-libs.sh
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
# where the builds are kept: beside the source in a clone of the repository, in the person's own folder (ROCI_CACHE) for a copy that was installed
cache_home="${ROCI_CACHE:-$root/.cache}"
cache="$cache_home/sound"
mkdir -p "$cache"
cd "$cache"

case "$(uname -s)" in
MINGW* | MSYS* | CYGWIN*)
	for tool in cl lib odin; do
		command -v "$tool" >/dev/null 2>&1 && continue
		echo "sound-libs: $tool is not on the PATH; in a plain cmd window run the Build Tools' vcvars64.bat, then start Git Bash in it" >&2
		exit 1
	done
	# fetched before path conversion is turned off below, which would hand curl and tar
	# paths such as /c/Users/... that they cannot write to
	opus=$("$root/tools/fetch-opus.sh") || exit 1
	export MSYS2_ARG_CONV_EXCL='*'
	odin_root=$(cygpath -m "$(odin root)")
	m=$(cygpath -m "$cache")
	src=$(cygpath -m "$root/vendor/sound/c/roci_sound.c")
	opus_m=$(cygpath -m "$opus")
	# the static C runtime (-MT), which Odin links
	cl -nologo -O2 -MT -I"$odin_root/vendor/miniaudio/src" -I"$odin_root/vendor/stb/src" -I"$opus_m/include" \
		-c -Fo"$m/roci_sound.obj" "$src" >/dev/null || { echo "sound-libs: cl failed" >&2; exit 1; }
	# libopus: the decoder's files, with alloca for its arrays (Visual C has no variable-length ones)
	objs="$m/roci_sound.obj"
	while read -r file; do
		case "$file" in "#"* | "") continue ;; esac
		obj="$m/opus_$(basename "$file" .c).obj"
		cl -nologo -O2 -MT -DOPUS_BUILD -DUSE_ALLOCA -DHAVE_LRINTF -DPACKAGE_VERSION='"1.6.1"' -I"$opus_m/include" -I"$opus_m/celt" -I"$opus_m/silk" -I"$opus_m" \
			-c -Fo"$obj" "$opus_m/$file" >/dev/null || { echo "sound-libs: cl failed on $file" >&2; exit 1; }
		objs="$objs $obj"
	done < "$root/vendor/sound/c/opus_files.txt"
	rm -f roci_sound.lib
	lib -nologo -OUT:"$m/roci_sound.lib" $objs
	rm -f ./*.obj
	echo "sound-libs: built $cache/roci_sound.lib"
	exit 0
	;;
esac

odin_root=$(odin root)
for header in "$odin_root/vendor/miniaudio/src/miniaudio.h" "$odin_root/vendor/stb/src/stb_vorbis.c"; do
	[ -f "$header" ] || { echo "sound-libs: $header is missing from the Odin on the PATH" >&2; exit 1; }
done
cc=${CC:-cc}
ar=${AR:-ar}
opus=$("$root/tools/fetch-opus.sh") || exit 1
# the AV1 and VP9 decoders, when this computer can build them (exit 3: it lacks a tool, and says which)
video_flags=
video=
status=0
video=$("$root/tools/video-libs.sh") || status=$?
# ROCI_REQUIRE_VIDEO (set where the decoders are known to build) makes a missing tool or a failure an error; elsewhere the
# sound library is built without AV1 and VP9 and says so
case $status in
0) video_flags="-DROCI_VIDEO -I$video/include" ;;
*)
	video=
	if [ -n "${ROCI_REQUIRE_VIDEO:-}" ]; then
		echo "sound-libs: the AV1 and VP9 decoders were not built (video-libs said $status) and ROCI_REQUIRE_VIDEO is set" >&2
		exit 1
	fi
	echo "sound-libs: built without the AV1 and VP9 decoders (see what video-libs said above); WebM and MP4 movies will not open" >&2
	;;
esac
# hidden: the decoders are linked into roci and must not be exported by its shared library
$cc -c -O2 -fPIC -fvisibility=hidden $video_flags -I"$odin_root/vendor/miniaudio/src" -I"$odin_root/vendor/stb/src" -I"$opus/include" \
	-o roci_sound.o "$root/vendor/sound/c/roci_sound.c"
# libopus: the decoder's files, with alloca for its arrays
objs=roci_sound.o
while read -r file; do
	case "$file" in "#"* | "") continue ;; esac
	obj="opus_$(basename "$file" .c).o"
	$cc -c -O2 -fPIC -fvisibility=hidden -DOPUS_BUILD -DUSE_ALLOCA -DHAVE_LRINTF -DPACKAGE_VERSION='"1.6.1"' \
		-I"$opus/include" -I"$opus/celt" -I"$opus/silk" -I"$opus" -o "$obj" "$opus/$file"
	objs="$objs $obj"
done < "$root/vendor/sound/c/opus_files.txt"
# the two video libraries are merged in whole: dav1d's archive holds two members of one name (its 8 and 16 bit code), which
# unpacking would overwrite, so the archives are joined by the system's own tools
rm -f libroci_sound.a
if [ -z "$video" ]; then
	$ar rcs libroci_sound.a $objs
elif [ "$(uname -s)" = Darwin ]; then
	libtool -static -o libroci_sound.a $objs "$video/lib/libdav1d.a" "$video/lib/libvpx.a" 2>/dev/null
else
	{
		echo "create libroci_sound.a"
		for obj in $objs; do echo "addmod $obj"; done
		echo "addlib $video/lib/libdav1d.a"
		echo "addlib $video/lib/libvpx.a"
		echo "save"
		echo "end"
	} | $ar -M
fi
rm -f roci_sound.o opus_*.o
echo "sound-libs: built $cache/libroci_sound.a"
