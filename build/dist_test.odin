// SPDX-License-Identifier: 0BSD
package build

import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"

import "../roci/install"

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

@(test)
test_ldd_lists_the_libraries_a_program_asks_for_and_those_it_cannot_find :: proc(t: ^testing.T) {
	listing := "\tlinux-vdso.so.1 (0x0000ffff8a5f0000)\n\tlibSDL3.so.0 => /opt/sdl3/lib/libSDL3.so.0 (0x0000ffff89000000)\n\tlibshaderc_shared.so.1 => not found\n\tlibc.so.6 => /lib/aarch64-linux-gnu/libc.so.6 (0x0000ffff88e50000)\n\t/lib/ld-linux-aarch64.so.1 (0x0000ffff8a5b0000)\n"
	found := dist_ldd_dependencies(listing)
	if !testing.expect_value(t, len(found), 3) {return}
	testing.expect_value(t, found[0], Dist_Dependency{name = "libSDL3.so.0", path = "/opt/sdl3/lib/libSDL3.so.0"})
	testing.expect_value(t, found[1], Dist_Dependency{name = "libshaderc_shared.so.1", path = ""})
	testing.expect_value(t, found[2].name, "libc.so.6")
	testing.expect_value(t, len(dist_ldd_dependencies("")), 0)
	testing.expect_value(t, len(dist_ldd_dependencies("\tstatically linked\n")), 0)
}

@(test)
test_the_c_library_and_the_compilers_runtime_are_the_systems_and_the_rest_is_carried :: proc(t: ^testing.T) {
	for name in ([]string{"libc.so.6", "libm.so.6", "libdl.so.2", "libpthread.so.0", "ld-linux-aarch64.so.1", "libgcc_s.so.1", "libstdc++.so.6", "linux-vdso.so.1"}) {
		testing.expectf(t, dist_is_system_library(name), "%s is the system's", name)
	}
	for name in ([]string{"libSDL3.so.0", "libSDL3_ttf.so.0", "libshaderc_shared.so.1", "libspirv-cross-c-shared.so.0", "libfreetype.so.6", "libcrypto.so.3"}) {
		testing.expectf(t, !dist_is_system_library(name), "%s is carried", name)
	}
}

@(test)
test_a_library_is_found_by_its_name_without_the_version :: proc(t: ^testing.T) {
	testing.expect_value(t, dist_dev_name("libSDL3.so.0"), "libSDL3.so")
	testing.expect_value(t, dist_dev_name("libshaderc_shared.so.1"), "libshaderc_shared.so")
	testing.expect_value(t, dist_dev_name("libspirv-cross-c-shared.so.0.64.0"), "libspirv-cross-c-shared.so")
	testing.expect_value(t, dist_dev_name("libSDL3.so"), "libSDL3.so")
	testing.expect_value(t, dist_dev_name("libx.dylib"), "libx.dylib")
}

@(test)
test_the_libraries_a_program_asks_for_itself_are_read_from_its_dynamic_section :: proc(t: ^testing.T) {
	section := "Dynamic section at offset 0xb07c18 contains 32 entries:\n  Tag                Type         Name/Value\n 0x000000000000001d (RUNPATH)    Library runpath: [$ORIGIN]\n 0x0000000000000001 (NEEDED)     Shared library: [libthr.so.3]\n 0x0000000000000001 (NEEDED)     Shared library: [libSDL3.so.0]\n 0x0000000000000001 (NEEDED)     Shared library: [libshaderc_shared.so.1]\n 0x000000000000000c (INIT)       0x2b7000\n"
	found := dist_needed_libraries(section)
	if !testing.expect_value(t, len(found), 3) {return}
	testing.expect_value(t, found[0], "libthr.so.3")
	testing.expect_value(t, found[1], "libSDL3.so.0")
	testing.expect_value(t, found[2], "libshaderc_shared.so.1")
	testing.expect_value(t, len(dist_needed_libraries("")), 0)
	testing.expect_value(t, len(dist_needed_libraries("Shared library: [broken")), 0)
}

@(test)
test_a_library_is_the_base_systems_a_packages_or_neither :: proc(t: ^testing.T) {
	for path in ([]string{"/lib/libc.so.7", "/usr/lib/libusb.so.3"}) {
		testing.expectf(t, dist_is_base_path(path) && !dist_is_packaged_path(path), "%s is the base system's", path)
	}
	testing.expect(t, dist_is_packaged_path("/usr/local/lib/libSDL3.so.0") && !dist_is_base_path("/usr/local/lib/libSDL3.so.0"))
	for path in ([]string{"/home/me/lib/libx.so", "/libx.so", "", "/usr/libexec/libx.so", "/usr/localx/lib/libx.so"}) {
		testing.expectf(t, !dist_is_base_path(path) && !dist_is_packaged_path(path), "%s is neither", path)
	}
}

@(test)
test_a_package_is_named_by_the_first_line_pkg_says :: proc(t: ^testing.T) {
	testing.expect_value(t, dist_package_name("sdl3-3.4.16\n"), "sdl3-3.4.16")
	testing.expect_value(t, dist_package_name("  sdl3_ttf\nmore\n"), "sdl3_ttf")
	testing.expect_value(t, dist_package_name(""), "")
}

@(test)
test_the_readme_of_a_bsd_download_names_the_packages_and_odin :: proc(t: ^testing.T) {
	text := dist_bsd_readme("rocinante for freebsd", {"sdl3", "sdl3_ttf", "shaderc", "spirv-cross"}, "dev-2026-11", "pkg install", "pkg install git gmake llvm19")
	testing.expect(t, strings.has_prefix(text, "rocinante for freebsd\n"), text)
	testing.expect(t, strings.contains(text, "It carries no libraries"), text)
	testing.expect(t, strings.contains(text, "pkg install sdl3 sdl3_ttf shaderc spirv-cross\n"), text)
	testing.expect(t, strings.contains(text, "roci builds Odin dev-2026-11 from its source") && strings.contains(text, "  pkg install git gmake llvm19\n"), text)
	testing.expect(t, !strings.contains(text, "odin-lang"), "Odin is built, not installed from a package")
	testing.expect(t, strings.contains(dist_bsd_readme("x", nil, "dev-2026-11", "pkg install", "line"), "pkg install\n"))
	openbsd := dist_bsd_readme("rocinante for openbsd", {"sdl3", "shaderc", "spirv-cross"}, "dev-2026-11", "pkg_add", "pkg_add git gmake llvm%19", "SDL3_ttf")
	testing.expect(t, strings.contains(openbsd, "It carries SDL3_ttf, and uses the libraries of the computer's own packages for the rest.") && strings.contains(openbsd, "  pkg_add sdl3 shaderc spirv-cross\n"), openbsd)
}

@(test)
test_the_checksum_line_is_the_one_shasum_writes :: proc(t: ^testing.T) {
	testing.expect_value(t, dist_checksum_line("abc123\n", "rocinante-1.0.0-freebsd-amd64.tar.gz"), "abc123  rocinante-1.0.0-freebsd-amd64.tar.gz\n")
	testing.expect_value(t, dist_checksum_line("  abc  ", "a.tar.gz"), "abc  a.tar.gz\n")
}

@(test)
test_openbsds_ldd_lines_are_columns_with_the_path_last :: proc(t: ^testing.T) {
	listing := "/tmp/roci:\n\tStart            End              Type Open Ref GrpRef Name\n\t0000a2c1e3a00000 0000a2c1e4f0b000 exe  1    0   0      /tmp/roci\n\t0000a2c3b7e00000 0000a2c3b8056000 rlib 0    1   0      /usr/lib/libc.so.100.1\n\t0000a2c3e1000000 0000a2c3e1214000 rlib 0    1   0      /usr/local/lib/libSDL3.so.0.1\n\t0000a2c0b3400000 0000a2c0b3512000 rlib 0    1   0      /tmp/work/lib/libSDL3_ttf.so.0\n"
	found := dist_parse_openbsd_ldd(listing)
	testing.expect_value(t, len(found), 3) // the program itself is not a library
	testing.expect_value(t, found["libc.so.100.1"], "/usr/lib/libc.so.100.1")
	testing.expect_value(t, found["libSDL3.so.0.1"], "/usr/local/lib/libSDL3.so.0.1")
	testing.expect_value(t, found["libSDL3_ttf.so.0"], "/tmp/work/lib/libSDL3_ttf.so.0")
	testing.expect_value(t, len(dist_parse_openbsd_ldd("")), 0)
}

@(test)
test_an_openbsd_library_is_the_base_systems_a_packages_or_neither :: proc(t: ^testing.T) {
	testing.expect_value(t, dist_openbsd_home("/usr/lib/libc.so.100.1"), Dist_Library_Home.Base)
	testing.expect_value(t, dist_openbsd_home("/usr/X11R6/lib/libX11.so.19.0"), Dist_Library_Home.Base)
	testing.expect_value(t, dist_openbsd_home("/usr/local/lib/libSDL3.so.0.1"), Dist_Library_Home.Package)
	testing.expect_value(t, dist_openbsd_home("/home/me/libSDL3_ttf.so.0"), Dist_Library_Home.Elsewhere)
	testing.expect_value(t, dist_openbsd_home("/usr/libexec/ld.so"), Dist_Library_Home.Elsewhere)
}

@(test)
test_the_package_that_owns_a_file_is_named_without_its_version_on_openbsd :: proc(t: ^testing.T) {
	testing.expect_value(t, dist_openbsd_package_stem("/usr/local/lib/libSDL3.so.0.1: sdl3-3.4.20\n"), "sdl3")
	testing.expect_value(t, dist_openbsd_package_stem("/usr/local/lib/libspirv-cross-c-shared.so.0.1: spirv-cross-20260601p0"), "spirv-cross")
	testing.expect_value(t, dist_openbsd_package_stem("/usr/local/lib/x.so.1.0: shaderc-2026.4-flavour"), "shaderc")
	for bad in ([]string{"", "no colon", "/usr/local/lib/x.so: noversion", "/usr/local/lib/x.so: -1"}) {
		testing.expectf(t, dist_openbsd_package_stem(bad) == "", "%q names no package", bad)
	}
	testing.expect_value(t, dist_bsd_packages_file("openbsd"), "openbsd-packages.txt")
	testing.expect_value(t, dist_bsd_packages_file("freebsd"), "freebsd-packages.txt")
}

@(test)
test_the_windows_installer_is_named_beside_the_zip_and_carries_roci_as_a_command :: proc(t: ^testing.T) {
	testing.expect_value(t, dist_setup_name("rocinante-2026.1.0-alpha-windows-amd64"), "rocinante-2026.1.0-alpha-windows-amd64-setup.exe")
	app := dist_setup_app("2026.1.0-alpha", 2049)
	testing.expect_value(t, app.version, "2026.1.0-alpha")
	testing.expect_value(t, app.size_kb, 3)
	testing.expect_value(t, app.command, "bin")
	testing.expect_value(t, app.executable, "roci.exe")
	_, ok := install.read_ini(install.write_ini(app, context.temp_allocator), context.temp_allocator)
	testing.expect(t, ok, "the installer reads what dist writes")
	for library in DIST_WINDOWS_LIBRARIES {
		testing.expect(t, strings.has_prefix(library[0], "vendor/sdl3/") && strings.has_suffix(library[1], ".dll"))
	}
}

@(test)
test_a_checksum_line_is_written_as_shasum_writes_it :: proc(t: ^testing.T) {
	testing.expect_value(t, dist_sha256_line(transmute([]byte)string("abc"), "a.zip"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  a.zip\n")
	testing.expect_value(t, dist_sha256_line(nil, "empty"), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  empty\n")
}

@(test)
test_the_installer_resource_names_its_manifest_with_backslashes_escaped :: proc(t: ^testing.T) {
	testing.expect_value(t, dist_setup_rc(`C:\work\setup.manifest`), "#pragma code_page(65001)\n1 24 \"" + `C:\\work\\setup.manifest` + "\"\n")
	testing.expect(t, strings.contains(install.SETUP_MANIFEST, `level="requireAdministrator"`))
}
