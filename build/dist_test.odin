// SPDX-License-Identifier: 0BSD
package build

import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

@(test)
test_a_download_is_named_by_version_system_and_processor :: proc(t: ^testing.T) {
	testing.expect_value(t, dist_name("2026.1.0-alpha", "macos", "arm64"), "rocinante-2026.1.0-alpha-macos-arm64")
	testing.expect_value(t, dist_name("dev", "windows", "amd64"), "rocinante-dev-windows-amd64")
}

@(test)
test_tests_and_leavings_stay_out_of_a_download :: proc(t: ^testing.T) {
	testing.expect(t, dist_ships("roci.odin"))
	testing.expect(t, dist_ships("Inter-LICENSE.txt"))
	testing.expect(t, !dist_ships("interp_test.odin"))
	testing.expect(t, !dist_ships(".DS_Store"))
	testing.expect(t, !dist_ships("site.bin"))
	testing.expect(t, !dist_ships("_test.odin"), "a name that is only the suffix is a test too")
	testing.expect(t, dist_ships("test_helpers.odin"), "only the suffix makes a test")
}

@(test)
test_only_the_libraries_that_are_not_the_systems_or_beside_the_program_are_foreign :: proc(t: ^testing.T) {
	listing := "output/roci:\n\t/System/Library/Frameworks/CoreMIDI.framework/Versions/A/CoreMIDI (compatibility version 1.0.0)\n\t/usr/lib/libc++.1.dylib (compatibility version 1.0.0)\n\t/opt/homebrew/opt/sdl3/lib/libSDL3.0.dylib (compatibility version 401.0.0)\n\t@rpath/libSDL3_ttf.0.dylib (compatibility version 203.0.0)\n\t/opt/homebrew/opt/sdl3_ttf/lib/libSDL3_ttf.0.dylib (compatibility version 203.0.0)\n"
	found := dist_foreign_dependencies(listing)
	if !testing.expect_value(t, len(found), 2) {return}
	testing.expect_value(t, found[0], "/opt/homebrew/opt/sdl3/lib/libSDL3.0.dylib")
	testing.expect_value(t, found[1], "/opt/homebrew/opt/sdl3_ttf/lib/libSDL3_ttf.0.dylib")
	testing.expect_value(t, len(dist_foreign_dependencies("")), 0)
	testing.expect_value(t, len(dist_foreign_dependencies("output/roci:\n")), 0)
}

@(test)
test_every_library_a_compiled_sketch_links_is_listed_under_cache :: proc(t: ^testing.T) {
	for library in DIST_STATIC_LIBRARIES {
		testing.expectf(t, strings.has_prefix(library, ".cache/"), "%s is looked for under .cache", library)
	}
	testing.expect(t, len(DIST_STATIC_LIBRARIES) >= 5, "the interface, sound, net and physics libraries")
}

// Every file that the source loads into itself (`#load` and `#load_directory`) has to be in the download, or a compiled sketch fails
// to build there. The paths that go up out of `roci` or `vendor` are looked at: their first folder must be one that is shipped.
@(test)
test_every_file_the_source_loads_is_shipped :: proc(t: ^testing.T) {
	shipped :: proc(path: string) -> bool {
		for folder in DIST_FOLDERS {
			if path == folder || strings.has_prefix(path, strings.concatenate({folder, "/"}, context.temp_allocator)) {
				return true
			}
		}
		for file in DIST_FILES {
			if path == file {
				return true
			}
		}
		return false
	}
	check_folder :: proc(t: ^testing.T, folder: string) {
		entries, err := os.read_all_directory_by_path(folder, context.temp_allocator)
		if err != nil {
			return
		}
		for entry in entries {
			path := strings.concatenate({folder, "/", entry.name}, context.temp_allocator)
			if entry.type == .Directory {
				check_folder(t, path)
			} else if strings.has_suffix(entry.name, ".odin") && !strings.has_suffix(entry.name, "_test.odin") {
				data, read_err := os.read_entire_file(path, context.temp_allocator)
				if read_err != nil {
					continue
				}
				for line in strings.split_lines(string(data), context.temp_allocator) {
					at := strings.index(line, "#load")
					if at < 0 {
						continue
					}
					open := strings.index_byte(line[at:], '"')
					if open < 0 {
						continue
					}
					text := line[at + open + 1:]
					text = text[:strings.index_byte(text, '"')]
					// the path is from the file's folder; the folder of the file is `folder`
					parts := strings.split(folder, "/", context.temp_allocator)
					names := strings.split(text, "/", context.temp_allocator)
					for len(names) > 0 && names[0] == ".." {
						names = names[1:]
						parts = parts[:len(parts) - 1]
					}
					resolved := strings.join(slice.concatenate([][]string{parts, names}, context.temp_allocator), "/", context.temp_allocator)
					testing.expectf(t, shipped(resolved), "%s loads %s, which a download does not carry", path, resolved)
				}
			}
		}
	}
	for folder in ([]string{"roci", "vendor"}) {
		check_folder(t, folder)
	}
}
