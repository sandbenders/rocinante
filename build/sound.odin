// SPDX-License-Identifier: 0BSD
//
// The sound file decoders: miniaudio's and stb_vorbis from the vendor folder of the Odin in use,
// built by tools/sound-libs.sh into .cache/sound.
package build

import "core:fmt"
import "core:os"
import "core:strings"

import "../tools/term"

SOUND_LIBRARY :: ".cache/sound/libroci_sound.a" when ODIN_OS != .Windows else ".cache/sound/roci_sound.lib"
SOUND_STAMP :: ".cache/sound/" + STAMP_FILE

// The stamp of what the decoders are made from: their C source, the scripts, and the release of Odin whose vendor folder has miniaudio's and
// stb_vorbis's source.
sound_sources_stamp :: proc() -> string {
	stamp := sources_stamp({"tools/sound-libs.sh", "tools/fetch-opus.sh", "tools/video-libs.sh", "tools/fetch-video.sh", "ODIN_VERSION"}, {"vendor/sound/c"})
	// A library built where the video decoders were allowed to fail is not the one a build that insists on them needs, so asking for them
	// changes the stamp, and a cache holding a library with no decoders is rebuilt (and fails with the real reason) instead of kept.
	if os.get_env_alloc("ROCI_REQUIRE_VIDEO", context.temp_allocator) != "" {
		return strings.concatenate({stamp, "+video"}, context.temp_allocator)
	}
	return stamp
}

// Builds the library (`sound-libs`).
sound_libs :: proc() -> bool {
	// On Windows the script runs in Git Bash and builds with MSVC, whose cl and lib must be on the PATH.
	state, stdout, stderr, err := os.process_exec({command = {"sh", "tools/sound-libs.sh"}}, context.allocator)
	fmt.print(string(stdout))
	if err != nil || state.exit_code != 0 {
		fmt.eprint(string(stderr))
		fmt.eprintfln("%s", term.err("sound-libs failed", .Bold_Red))
		return false
	}
	stamp_write(SOUND_STAMP, sound_sources_stamp())
	return true
}

// Every program that plays a sound links the decoders, and `roci` is one, so the library is
// built before the packages are checked when it is missing or what it is made from has changed (the
// pipelines' cache and a clone that has built it for the sources as they are now skip this).
check_sound :: proc() -> bool {
	if os.exists(SOUND_LIBRARY) && stamp_matches(SOUND_STAMP, sound_sources_stamp()) {
		return true
	}
	fmt.printfln("%s", term.out("== building the sound decoders (tools/sound-libs.sh)", .Bold_Cyan))
	return sound_libs()
}
