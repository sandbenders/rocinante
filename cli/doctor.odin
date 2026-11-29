// SPDX-License-Identifier: 0BSD
//
// `roci doctor`: for each target, whether this computer can build it, and for this computer which of the tools that
// compiling a sketch needs are there, with the plain words that say how to get each one that is not. It looks at
// the Odin release this rocinante is pinned to, the linker toolchain of the system, the SDL libraries and the source
// of rocinante that a compiled sketch is built together with.
package main

import "../tools/term"
import "core:fmt"
import "core:os"
import "core:strings"

// A target, the computers that can build it and why the others cannot, in the words a person would use.
Doctor_Target :: struct {
	name:  string,
	hosts: []string, // host ids, see `host_id`
	says:  string,
}

// A package-level variable, not a constant: a constant slice of structs that hold slices is rebuilt on the stack at
// each use, so a copy of one entry returned from a procedure would point at freed memory.
DOCTOR_TARGETS := []Doctor_Target{
	{"linux", {"linux-amd64", "linux-arm64"}, "Linux apps are built on a Linux computer"},
	{"freebsd", {"freebsd-amd64", "freebsd-arm64"}, "FreeBSD apps are built on a FreeBSD computer"},
	{"openbsd", {"openbsd-amd64"}, "OpenBSD apps are built on an OpenBSD computer"},
	{"macos", {"macos-arm64", "macos-amd64"}, "macOS apps are built on a Mac"},
	{"windows", {"windows-amd64"}, "Windows apps are built on a Windows computer"},
	{"android", {"macos-arm64", "macos-amd64", "linux-amd64", "windows-amd64"}, "Android apps are built on a Mac, a Linux x86-64 computer or a Windows computer, because Google's Android tools run nowhere else"},
	{"ios", {"macos-arm64", "macos-amd64"}, "iOS apps can only be built on a Mac, because Apple's tools only run there"},
}

// The system and processor of this computer as `macos-arm64`, `linux-amd64`.
host_id :: proc() -> string {
	return system_folder()
}

// A computer as a person would say it.
host_label :: proc(host: string) -> string {
	switch host {
	case "macos-arm64", "macos-amd64":     return "a Mac"
	case "linux-amd64":                    return "a Linux x86-64 computer"
	case "linux-arm64":                    return "a Linux arm64 computer"
	case "freebsd-amd64", "freebsd-arm64": return "a FreeBSD computer"
	case "openbsd-amd64":                  return "an OpenBSD computer"
	case "windows-amd64":                  return "a Windows computer"
	}
	return host
}

can_build :: proc(target: Doctor_Target, host: string) -> bool {
	for h in target.hosts {
		if h == host {
			return true
		}
	}
	return false
}

// For every target: can this computer build it? Said first, before any tool is looked for.
target_lines :: proc(host: string, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	fmt.sbprintf(&b, "%s\n", term.out(fmt.tprintf("this computer is %s", host_label(host)), .Bold_Cyan))
	for target in DOCTOR_TARGETS {
		if can_build(target, host) {
			fmt.sbprintf(&b, "  %s%s %s\n", term.out_icon(.Ok), term.out(term.pad("can build", 12), .Green), term.out(target.name, .Bold))
		} else {
			fmt.sbprintf(&b, "  %s%s %s: %s\n", term.out_icon(.Cannot), term.out(term.pad("cannot build", 12), .Yellow), term.out(target.name, .Bold), term.out(target.says, .Dim))
		}
	}
	return strings.to_string(b)
}

// Runs a command and gives the first line of what it says, or false when it could not run.
probe :: proc(command: ..string) -> (line: string, ok: bool) {
	state, stdout, _, err := os.process_exec({command = command}, context.temp_allocator)
	if err != nil || state.exit_code != 0 {
		return "", false
	}
	first, _, _ := strings.partition(strings.trim_space(string(stdout)), "\n")
	return first, true
}

// One line of the report: what was looked for, what was found or how to get it.
tool_line :: proc(b: ^strings.Builder, what, found: string, ok: bool, fix: string) {
	if ok {
		fmt.sbprintf(b, "  %s%s %s: %s\n", term.out_icon(.Ok), term.out(term.pad("ok", 8), .Green), term.out(what, .Bold), found)
		return
	}
	fmt.sbprintf(b, "  %s%s %s\n", term.out_icon(.Missing), term.out(term.pad("MISSING", 8), .Bold_Red), term.out(what, .Bold))
	fmt.sbprintf(b, "  %s         %s\n", "   " if term.out_colour else "", term.out(fix, .Yellow))
}

// What there is to say about Odin: where the pinned release is, or that it will be fetched the first time a sketch is compiled
// (only where Odin publishes a download), or how to get it.
odin_report :: proc(b: ^strings.Builder) -> bool {
	if where_, found := find_pinned_odin(); found {
		executable := odin_executable(where_) if where_ != "the PATH" else "odin"
		version, _ := probe(executable, "version")
		if at := strings.index(version, "version "); at >= 0 {
			version = version[at + len("version "):]
		}
		tool_line(b, "Odin", fmt.tprintf("%s (%s)", version, where_), true, "")
		return true
	}
	if _, fetchable := odin_archive_name(ODIN_VERSION); fetchable {
		if _, have_curl := probe("curl", "--version"); !have_curl {
			tool_line(b, "Odin", "", false, fmt.tprintf("Odin %s is fetched the first time a sketch is compiled, and that needs curl: install it with your package manager (for example sudo apt install curl), or get Odin yourself and set ROCI_ODIN to its folder.", ODIN_VERSION))
			return false
		}
		tool_line(b, "Odin", fmt.tprintf("%s will be fetched into %s the first time a sketch is compiled", ODIN_VERSION, managed_odin_folder(ODIN_VERSION)), true, "")
		return true
	}
	if ODIN_BUILDS_FROM_SOURCE {
		// no download exists, so the pinned release is built once from its source, beside any Odin the person has, which is left alone
		installed := installed_odin_release()
		other := fmt.tprintf(" (the Odin on the PATH, %s, is left alone)", installed) if installed != "" else ""
		if missing := missing_odin_build_tools(); len(missing) > 0 {
			tool_line(b, "Odin", "", false, odin_build_tools_help(ODIN_VERSION, missing))
			return false
		}
		tool_line(b, "Odin", fmt.tprintf("%s will be built once from its source into %s the first time a sketch is compiled, a few minutes%s", ODIN_VERSION, managed_odin_folder(ODIN_VERSION), other), true, "")
		return true
	}
	tool_line(b, "Odin", "", false, odin_help(SYSTEM_NAME, ODIN_VERSION, installed_odin_release()))
	return false
}

// The rest of the report is for the computer this runs on.
DOCTOR_USAGE :: `roci doctor            say which targets this computer can build and which tools it lacks
roci doctor <host>     the same as another computer would see it: macos-arm64, linux-amd64, windows-amd64`

run_doctor :: proc(args: []string, out, err: ^strings.Builder) -> int {
	host := host_id()
	if len(args) > 1 || (len(args) == 1 && (args[0] == "--help" || args[0] == "-h")) {
		fmt.sbprintf(out, "%s\n", DOCTOR_USAGE)
		return 0 if len(args) == 1 else 2
	}
	pretend := len(args) == 1
	if pretend {
		host = args[0]
	}
	fmt.sbprintf(out, "%s\n", target_lines(host))
	if pretend {
		return 0 // the tools of another computer cannot be looked at from here
	}
	fmt.sbprintf(out, "%s\n", term.out(fmt.tprintf("compiling a sketch on this computer (%v %v)", ODIN_OS, ODIN_ARCH), .Bold_Cyan))
	ok := true
	ok = odin_report(out) && ok
	when ODIN_OS == .Darwin {
		path, have_tools := probe("xcode-select", "-p")
		tool_line(out, "Xcode command-line tools", path, have_tools, "Run: xcode-select --install")
		ok = have_tools && ok
		// a download of rocinante carries the libraries a sketch is linked with and the ones an app carries
		kit_root, in_kit := find_source()
		if in_kit && kit_library_folder(kit_root) != "" {
			tool_line(out, "SDL3, SDL3_ttf, shaderc and SPIRV-Cross", "carried by this download", true, "")
		} else {
			_, have_sdl := probe("pkg-config", "--exists", "sdl3")
			if !have_sdl {
				have_sdl = os.exists("/opt/homebrew/lib/libSDL3.dylib") || os.exists("/usr/local/lib/libSDL3.dylib")
			}
			tool_line(out, "SDL3", "found", have_sdl, "Run: brew install sdl3 sdl3_ttf")
			ok = have_sdl && ok
			// only `roci package macos` needs these, once, to build the libraries an app carries: they do not fail the report
			cmake, have_cmake := probe("cmake", "--version")
			_, have_ninja := probe("ninja", "--version")
			tool_line(out, "cmake and ninja, to package a Mac app", cmake if have_ninja else "", have_cmake && have_ninja, "Run: brew install cmake ninja")
		}
	} else when ODIN_OS == .Windows {
		vswhere := `C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe`
		path, have_msvc := probe(vswhere, "-latest", "-products", "*", "-requires", "Microsoft.VisualStudio.Component.VC.Tools.x86.x64", "-property", "installationPath")
		tool_line(out, "Microsoft C++ build tools and Windows SDK", path, have_msvc, `Install Visual Studio Build Tools and tick "Desktop development with C++"`)
		ok = have_msvc && ok
		// signtool and makeappx, which make and sign a Windows app, come with the Windows SDK
		sdk, have_sdk := windows_sdk_bin()
		have_tools := have_sdk && os.is_file(strings.concatenate({sdk, "/makeappx.exe"}, context.temp_allocator))
		tool_line(out, "signtool and makeappx, to package a Windows app", windows_path(sdk) if have_tools else "", have_tools, `They come with the Windows SDK: in the Visual Studio Installer, tick "Desktop development with C++" (or the Windows SDK on its own)`)
		ok = have_tools && ok
	} else {
		clang, have_clang := probe("clang", "--version")
		tool_line(out, "clang", clang, have_clang, "Install it with your package manager, for example: sudo apt install clang, sudo pacman -S clang or sudo dnf install clang (on FreeBSD it is part of the base system)")
		ok = have_clang && ok
		// a Linux download of rocinante carries the libraries a sketch is linked with
		kit_root, in_kit := find_source()
		if in_kit && kit_library_folder(kit_root) != "" {
			when ODIN_OS == .OpenBSD {
				// an OpenBSD download carries SDL3_ttf, which has no package, and uses the packages of the rest
				missing := make([dynamic]string, context.temp_allocator)
				for package_name in OPENBSD_LIBRARY_PACKAGES {
					if _, here := probe("pkg_info", "-e", strings.concatenate({package_name, "-*"}, context.temp_allocator)); !here {
						append(&missing, package_name)
					}
				}
				tool_line(out, "SDL3, shaderc and SPIRV-Cross (SDL3_ttf is carried by this download)", "installed" if len(missing) == 0 else "", len(missing) == 0, fmt.tprintf("Install them as root: pkg_add %s", strings.join(missing[:], " ", context.temp_allocator)))
				ok = len(missing) == 0 && ok
			} else {
				tool_line(out, "SDL3, SDL3_ttf, shaderc and SPIRV-Cross", "carried by this download", true, "")
			}
		} else {
			when ODIN_OS == .FreeBSD {
				// a FreeBSD download carries none: the program and the apps it makes use the computer's own packages
				missing := make([dynamic]string, context.temp_allocator)
				for package_name in FREEBSD_LIBRARY_PACKAGES {
					if _, here := probe("pkg", "info", "-e", package_name); !here {
						append(&missing, package_name)
					}
				}
				tool_line(out, "SDL3, SDL3_ttf, shaderc and SPIRV-Cross", "installed" if len(missing) == 0 else "", len(missing) == 0, fmt.tprintf("Install them as root: pkg install %s", strings.join(missing[:], " ", context.temp_allocator)))
				ok = len(missing) == 0 && ok
			} else {
				sdl, have_sdl := probe("pkg-config", "--modversion", "sdl3")
				tool_line(out, "SDL3", sdl, have_sdl, "Install SDL3 and SDL3_ttf with your package manager, for example: sudo pacman -S sdl3 sdl3_ttf")
				ok = have_sdl && ok
			}
		}
		when ODIN_OS == .FreeBSD {
			// only `roci package freebsd` needs these, all of them part of the base system: they do not fail the report
			missing := make([dynamic]string, context.temp_allocator)
			for tool in ([]string{"pkg", "tar", "readelf", "ldd"}) {
				if _, here := probe("sh", "-c", strings.concatenate({"command -v ", tool}, context.temp_allocator)); !here {
					append(&missing, tool)
				}
			}
			tool_line(out, "pkg, tar, readelf and ldd, to package a FreeBSD app", "all there" if len(missing) == 0 else "", len(missing) == 0, fmt.tprintf("%s should come with FreeBSD: reinstall the base system's parts that hold them", strings.join(missing[:], ", ", context.temp_allocator)))
		}
		when ODIN_OS == .OpenBSD {
			// only `roci package openbsd` needs these: the first group is part of the base system, the second builds the SDL3_ttf the app
			// carries (once), since OpenBSD has no package for it; neither fails the report
			missing := make([dynamic]string, context.temp_allocator)
			for tool in ([]string{"pkg_create", "pkg_info", "tar", "readelf", "ldd"}) {
				if _, here := probe("sh", "-c", strings.concatenate({"command -v ", tool}, context.temp_allocator)); !here {
					append(&missing, tool)
				}
			}
			tool_line(out, "pkg_create, pkg_info, tar, readelf and ldd, to package an OpenBSD app", "all there" if len(missing) == 0 else "", len(missing) == 0, fmt.tprintf("%s should come with OpenBSD: reinstall the base system's parts that hold them", strings.join(missing[:], ", ", context.temp_allocator)))
			absent := make([dynamic]string, context.temp_allocator)
			for tool in ([]string{"cmake", "git", "curl"}) {
				if _, here := probe(tool, "--version"); !here {
					append(&absent, tool)
				}
			}
			tool_line(out, "cmake, git and curl, to build the SDL3_ttf an OpenBSD app carries", "all there" if len(absent) == 0 else "", len(absent) == 0, fmt.tprintf("Install them with: doas pkg_add %s", strings.join(absent[:], " ", context.temp_allocator)))
		}
		when ODIN_OS == .Linux {
			// only `roci package linux` needs these, and only for the formats asked for: they do not fail the report
			// a download carries SDL3_ttf, so it needs neither cmake nor git to build one, and curl only to fetch Odin (said with Odin's line)
			carried := in_kit && kit_library_folder(kit_root) != ""
			needed := [?][3]string{{"tar", "--version", "tar"}, {"readelf", "--version", "binutils"}, {"ar", "--version", "binutils"}, {"cmake", "--version", "cmake"}, {"git", "--version", "git"}, {"curl", "--version", "curl"}, {"zstd", "--version", "zstd"}, {"mksquashfs", "-version", "squashfs-tools"}}
			missing := make([dynamic]string, context.temp_allocator)
			for tool in needed {
				if carried && (tool[2] == "cmake" || tool[2] == "git" || tool[2] == "curl") {
					continue
				}
				if _, here := probe(tool[0], tool[1]); !here {
					append(&missing, tool[2])
				}
			}
			what := "tar, binutils, zstd and squashfs-tools, to package a Linux app" if carried else "tar, binutils, cmake, git, curl, zstd and squashfs-tools, to package a Linux app"
			tool_line(out, what, "all there" if len(missing) == 0 else "", len(missing) == 0, fmt.tprintf("Install %s with your package manager, for example: sudo apt install binutils tar zstd squashfs-tools or sudo pacman -S binutils tar zstd squashfs-tools", strings.join(missing[:], ", ", context.temp_allocator)))
		}
	}
	root, found := find_source()
	tool_line(out, "the source of rocinante", root, found, "A compiled sketch is built together with the core: keep the folder with `roci` and `ODIN_VERSION` next to this program, or set ROCI_SOURCE to it.")
	ok = found && ok
	if !ok {
		fmt.sbprintf(err, "Something is missing: the lines above say what, and how to get it.\n")
		return 1
	}
	fmt.sbprintf(out, "\nEverything a compiled sketch needs is here.\n")
	return 0
}
