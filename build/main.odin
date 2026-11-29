// SPDX-License-Identifier: 0BSD
//
// The rocinante build script. Run it with:
//
//     odin run build -- <command>
//
// `ci` runs exactly what both pipelines run, so nothing lives only in YAML.
// `ci --fast` is the part the pre-push hook runs.
package build

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"

import "../tools/term"

USAGE :: `usage: odin run build -- <command>

commands:
  ci [--fast]   run the checks the pipelines run (--fast: the pre-push subset)
  licences      check dependency licences
  odin          check the installed Odin against ODIN_VERSION
  ui-libs [regenerate]  build the user interface libraries into .cache/ui (regenerate: make the bindings again, needs python3)
  sound-libs    build the sound file decoders into .cache/sound (a C compiler)
  net-libs      build libcurl and its TLS into .cache/net (cmake and a C compiler)
  physics-libs  build Box2D into .cache/physics (cmake and a C compiler)
  dist [version]  make this system's download in output/dist: a folder that runs wherever it is unpacked, and its .tar.gz (the Mac, Linux and FreeBSD so far)
  docs          build the documentation site into output/site/public (needs Hugo, HUGO_VERSION)
  docs serve    preview it at http://localhost:1313/rocinante/, rewriting what changes in site/ as it is saved
`

main :: proc() {
	term.setup()
	args := os.args[1:]
	if len(args) == 0 {
		fmt.eprint(USAGE)
		os.exit(2)
	}
	ok: bool
	switch args[0] {
	case "ci":
		fast := len(args) > 1 && args[1] == "--fast"
		ok = ci(fast)
	case "licences":
		ok = check_licences(".") && check_tracked_fonts(".")
	case "odin":
		ok = check_odin()
	case "ui-libs":
		ok = ui_libs(len(args) > 1 && args[1] == "regenerate")
	case "sound-libs":
		ok = sound_libs()
	case "net-libs":
		ok = net_libs()
	case "physics-libs":
		ok = physics_libs()
	case "dist":
		ok = dist(args[1] if len(args) > 1 else "dev")
	case "docs":
		ok = docs_serve() if len(args) > 1 && args[1] == "serve" else docs()
	case:
		fmt.eprint(USAGE)
		os.exit(2)
	}
	os.exit(0 if ok else 1)
}

// Runs one named step and prints what it printed if it fails.
step :: proc(name: string, command: []string) -> bool {
	fmt.printfln("%s", term.out(fmt.tprintf("== %s", name), .Bold_Cyan))
	started := time.now()
	state, stdout, stderr, err := os.process_exec({command = command}, context.allocator)
	if err != nil || state.exit_code != 0 {
		fmt.eprintfln("%s", term.err(fmt.tprintf("%s failed (%v, exit code %d)", name, err, state.exit_code), .Bold_Red))
		fmt.eprint(string(stdout))
		fmt.eprint(string(stderr))
		return false
	}
	fmt.printfln("   %s%s", term.out_icon(.Ok), term.out(fmt.tprintf("ok, %.1f s", time.duration_seconds(time.since(started))), .Green))
	return true
}

// The pinned Odin lives in ODIN_VERSION. A different local Odin is a warning on
// a developer's machine and an error in the pipelines, which set CI.
check_odin :: proc() -> bool {
	data, read_err := os.read_entire_file("ODIN_VERSION", context.allocator)
	if read_err != nil {
		fmt.eprintfln("%s", term.err(fmt.tprintf("cannot read ODIN_VERSION: %v", read_err), .Bold_Red))
		return false
	}
	pinned := strings.trim_space(string(data))

	state, stdout, _, err := os.process_exec({command = {"odin", "version"}}, context.allocator)
	if err != nil || state.exit_code != 0 {
		fmt.eprintfln("%s", term.err(fmt.tprintf("cannot run `odin version`: %v", err), .Bold_Red))
		return false
	}
	have := strings.trim_space(string(stdout))
	if strings.contains(have, pinned) {
		fmt.printfln("%s %s", term.out("odin:", .Bold), term.out(fmt.tprintf("ok (%s)", pinned), .Green))
		return true
	}
	fmt.eprintfln("%s this rocinante release is pinned to %s, but you have '%s'.", term.err("odin:", .Bold_Red), pinned, have)
	if os.get_env("CI", context.temp_allocator) != "" {
		return false
	}
	fmt.eprintfln("%s continuing, because this is not a pipeline.", term.err("odin:", .Yellow))
	return true
}

// Packages whose @(test) procedures `ci` runs, from the repository root (some
// tests make fixtures under output/). Add each package here as it gets tests.
TEST_PACKAGES :: []string{"build", "roci/geom", "roci/collide", "roci", "roci/install", "roci/audio", "roci/builds", "roci/codegen", "roci/firmata", "roci/folder", "roci/gfx", "roci/interp", "roci/movies", "roci/lang", "roci/maths", "roci/osc", "roci/platform", "roci/registry", "roci/rt", "roci/toml", "roci/data", "roci/ui", "cli", "spikes/codegen", "tools/term", "tools/site", "tools/soundfont", "tools/imgui", "vendor/sancho/deflate", "vendor/sancho/png_writer", "vendor/sound", "vendor/box2d", "roci/physics"}

// Where `odin test` writes each package's test program. Left to itself it writes
// build.exe to the repository root, the very file `odin run build` is running
// from, which Windows keeps locked.
TEST_OUT_DIR :: "output/tests"

// Odin on Windows refuses an -out: path without .exe.
EXE :: ".exe" when ODIN_OS == .Windows else ""

// `variant` keeps the optimised build of a package's tests apart from the default one.
test_binary :: proc(package_dir: string, variant := "") -> string {
	name, _ := strings.replace_all(package_dir, "/", "_", context.temp_allocator)
	return fmt.tprintf("%s/%s%s%s", TEST_OUT_DIR, name, variant, EXE)
}

ci :: proc(fast: bool) -> bool {
	ok := check_odin()
	ok = check_licences(".") && ok
	ok = check_tracked_fonts(".") && ok
	// Compile-check every Odin package that exists so far.
	ok = check_ui() && ok // first: every program that opens a window links Dear ImGui
	ok = check_accesskit() && ok
	ok = check_sound() && ok // before the packages: every program with sound links the decoders
	ok = check_net() && ok // and every program that can fetch links libcurl
	ok = check_physics() && ok // and every one with 2D physics links Box2D
	ok = check_packages() && ok
	if !fast {
		ok = check_optimised_tests() && ok
		ok = check_abi() && ok
		ok = check_golden() && ok
		ok = check_stored_pictures() && ok
		fmt.printfln("%s %s", term.out("== back-end equivalence, benchmarks:", .Bold_Cyan), term.out("not built yet", .Dim))
	}
	if ok {
		fmt.printfln("\n%s%s", term.out_icon(.Ok), term.out("ci: all checks passed", .Bold_Green))
	} else {
		fmt.eprintfln("\n%s%s", term.err_icon(.Missing), term.err("ci: FAILED, see the messages above", .Bold_Red))
	}
	return ok
}

// The unit tests again, built optimised (-o:speed, as the benchmark is measured):
// a sketch must behave the same however it was built, so the
// optimiser must not change a result, which holds only while nothing uses
// fast-math. The full `ci` only, because building every package optimised is slow.
OPTIMISED_TEST_FLAG :: "-o:speed"

// Odin builds an optimised program as one unit by default, which LLVM works through on one thread: `roci/interp`'s tests took 29 s to
// build that way and 3 s with a unit for each package, about ten times faster on a computer with cores to spare (the pipelines'
// runner has four, and the whole optimised pass was 43 minutes of its hour). The code is still optimised; only calls from one package
// into another are no longer inlined, which the compiled sketches of the golden images (built as one unit) still cover.
OPTIMISED_TEST_FLAGS :: []string{OPTIMISED_TEST_FLAG, "-use-separate-modules"}

// Packages whose tests are not repeated optimised: they run `odin build` for each sketch of tests/compile and run the programs, which are
// built the same however the test was, so the repeat would build and run every one of them again (10 minutes on the runner) and test nothing.
NOT_REPEATED_OPTIMISED :: []string{"roci/builds"}

// Odin's test runner only fails a test for a leak or a bad free when told to: without this
// flag it prints the warning and still ends with "All tests were successful".
FAIL_ON_BAD_MEMORY_FLAG :: "-define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true"

check_optimised_tests :: proc() -> bool {
	ok := true
	for package_dir in TEST_PACKAGES {
		if slice.contains(NOT_REPEATED_OPTIMISED, package_dir) {
			continue
		}
		out := fmt.tprintf("-out:%s", test_binary(package_dir, "_speed"))
		command := make([dynamic]string, context.temp_allocator)
		append(&command, "odin", "test", package_dir)
		append(&command, ..OPTIMISED_TEST_FLAGS)
		append(&command, FAIL_ON_BAD_MEMORY_FLAG, "-vet", "-strict-style", out)
		ok = step(fmt.tprintf("unit tests, optimised: %s", package_dir), command[:]) && ok
	}
	return ok
}

// `odin check` on the build script. Packages under roci/ and cli/ join this list
// as they appear.
check_packages :: proc() -> bool {
	ok := step("check build script", {"odin", "check", "build", "-vet", "-strict-style"})
	if err := os.make_directory_all(TEST_OUT_DIR); err != nil && err != .Exist {
		fmt.eprintfln("%s", term.err(fmt.tprintf("cannot make the folder %s: %v", TEST_OUT_DIR, err), .Bold_Red))
		return false
	}
	for package_dir in TEST_PACKAGES {
		out := fmt.tprintf("-out:%s", test_binary(package_dir))
		ok = step(fmt.tprintf("unit tests: %s", package_dir), {"odin", "test", package_dir, FAIL_ON_BAD_MEMORY_FLAG, "-vet", "-strict-style", out}) && ok
	}
	// The spikes that build on any machine are type-checked; the Android and iOS
	// ones need their SDKs and are built by hand.
	ok = step("check roci command", {"odin", "check", "cli", "-vet", "-strict-style"}) && ok
	// the code of `roci` and of the build script that only another system compiles (a `when ODIN_OS` branch) is checked from here for
	// every system a download is made for, since a mistake in one showed only when that system's download was built
	for target in ([]string{"linux_amd64", "linux_arm64", "darwin_arm64", "windows_amd64", "freebsd_amd64", "openbsd_amd64"}) {
		for package_dir in ([]string{"cli", "build"}) {
			ok = step(fmt.tprintf("check %s for %s", package_dir, target), {"odin", "check", package_dir, fmt.tprintf("-target:%s", target), "-vet", "-strict-style"}) && ok
		}
	}
	ok = step("check header tool", {"odin", "check", "tools/header", "-vet", "-strict-style"}) && ok
	ok = step("check site tool", {"odin", "check", "tools/site", "-vet", "-strict-style"}) && ok
	ok = step("check model tool", {"odin", "check", "tools/model", "-vet", "-strict-style"}) && ok
	ok = step("check the Windows installer", {"odin", "check", "roci/install/setup", "-vet", "-strict-style", "-target:windows_amd64"}) && ok
	ok = step("check benchmark example", {"odin", "check", "examples/benchmark", "-vet", "-strict-style"}) && ok
	ok = step("check circle example", {"odin", "check", "examples/circle", "-vet", "-strict-style"}) && ok
	ok = step("check two windows example", {"odin", "check", "examples/two_windows", "-vet", "-strict-style"}) && ok
	ok = step("check garden example", {"odin", "check", "examples/garden", "-vet", "-strict-style"}) && ok
	ok = step("check shapes example", {"odin", "check", "examples/shapes", "-vet", "-strict-style"}) && ok
	ok = step("check golden tests", {"odin", "check", "tests/golden", "-vet", "-strict-style"}) && ok
	ok = step("check window example", {"odin", "check", "examples/window", "-vet", "-strict-style"}) && ok
	ok = step("check phone sketch", {"odin", "check", "spikes/mobile/sketch", "-no-entry-point", "-vet", "-strict-style"}) && ok
	ok = step("check text spike", {"odin", "check", "spikes/text", "-vet", "-strict-style"}) && ok
	// Spike 3: interpret, generate Odin, build it and compare the output.
	ok = step("spike 3: code generation", {"odin", "run", "spikes/codegen", "--", "check"}) && ok
	return ok
}

// tools/abi-check.sh gives this when it cannot run here: no C compiler, or no SDL3
// to link against.
ABI_CHECK_UNAVAILABLE :: 3

Check_Outcome :: enum {
	Passed,
	Skipped, // not possible on this computer, which is fine for a contributor
	Failed,
}

// What an exit code of the C ABI check means. The pipelines set ROCI_REQUIRE_SDL3,
// so for them "cannot run" is a failure, never a quiet skip.
abi_outcome :: proc(exit_code: int, required: bool) -> Check_Outcome {
	switch {
	case exit_code == 0:                                   return .Passed
	case exit_code == ABI_CHECK_UNAVAILABLE && !required:  return .Skipped
	}
	return .Failed
}

// The C ABI check (tools/abi-check.sh): builds roci as a shared library and compares
// what it exports with include/roci.h. It needs a Unix shell, a C compiler and SDL3,
// so on Windows and on computers without SDL3 it is skipped, unless
// ROCI_REQUIRE_SDL3 is set, as it is in both pipelines.
check_abi :: proc() -> bool {
	name := "C ABI: include/roci.h against the shared library"
	fmt.printfln("%s", term.out(fmt.tprintf("== %s", name), .Bold_Cyan))
	when ODIN_OS == .Windows {
		fmt.printfln("   %s", term.out("skipped, it needs a Unix shell", .Dim))
		return true
	}
	started := time.now()
	state, stdout, stderr, err := os.process_exec({command = {"sh", "tools/abi-check.sh"}}, context.allocator)
	required := os.get_env("ROCI_REQUIRE_SDL3", context.temp_allocator) != ""
	outcome := abi_outcome(state.exit_code if err == nil else -1, required)
	switch outcome {
	case .Passed:
		fmt.printfln("   %s%s", term.out_icon(.Ok), term.out(fmt.tprintf("ok, %.1f s", time.duration_seconds(time.since(started))), .Green))
		return true
	case .Skipped:
		fmt.printfln("   %s", term.out("skipped, no C compiler or SDL3 here (the pipelines require them)", .Dim))
		return true
	case .Failed:
		fmt.eprintfln("%s", term.err(fmt.tprintf("%s failed (%v, exit code %d)", name, err, state.exit_code), .Bold_Red))
		fmt.eprint(string(stdout))
		fmt.eprint(string(stderr))
		return false
	}
	return false
}
