// SPDX-License-Identifier: 0BSD
//
// `roci examples`: copies the examples of this rocinante into a folder of the person's own, `rocinante/examples` in the home
// folder, where they can be opened, run and changed. A download keeps them inside its own folder (`share/rocinante/examples`),
// out of the way, and a package manager may not write to the home folder when it installs, so this is one command for every
// system. A file that is already there is never written over: the person may have changed it.
package main

import "core:fmt"
import "core:os"
import "core:strings"

import "../tools/term"

EXAMPLES_USAGE :: `roci examples [folder]   copy the examples into your home folder

  roci examples                  copy them to ~/rocinante/examples (a file that is already there is left as it is)
  roci examples ~/sketches/demo  copy them somewhere else
  Then:  roci run ~/rocinante/examples/circle`

// What copying did.
Examples_Result :: struct {
	copied: int, // files made
	same:   int, // files that were already there, unchanged
	kept:   int, // files that were there and differ: the person's, left alone
}

// Names that belong to a folder someone ran a sketch in, not to the example: they are not copied.
examples_skip :: proc(name: string) -> bool {
	switch name {
	case ".git", ".DS_Store", ".keep", "artifacts", "output", "vault.key", "vault.bin", "memory.toml":
		return true
	}
	return false
}

// Copies the folder `from` into `to` (made as needed), file by file, and counts what it did. A file that exists and holds other
// bytes is kept.
copy_examples :: proc(from, to: string, result: ^Examples_Result, err: ^strings.Builder) -> bool {
	if os.make_directory_all(to) != nil && !os.is_directory(to) {
		fmt.sbprintf(err, "I cannot make the folder `%s`.\n", to)
		return false
	}
	entries, read_err := os.read_all_directory_by_path(from, context.temp_allocator)
	if read_err != nil {
		fmt.sbprintf(err, "I cannot read the folder `%s`.\n", from)
		return false
	}
	for entry in entries {
		if examples_skip(entry.name) {
			continue
		}
		source := strings.concatenate({from, "/", entry.name}, context.temp_allocator)
		target := strings.concatenate({to, "/", entry.name}, context.temp_allocator)
		#partial switch entry.type {
		case .Directory:
			if !copy_examples(source, target, result, err) {
				return false
			}
		case .Regular:
			wanted, wanted_err := os.read_entire_file(source, context.temp_allocator)
			if wanted_err != nil {
				fmt.sbprintf(err, "I cannot read `%s`.\n", source)
				return false
			}
			if os.exists(target) {
				have, have_err := os.read_entire_file(target, context.temp_allocator)
				if have_err == nil && string(have) == string(wanted) {
					result.same += 1
				} else {
					result.kept += 1
				}
				continue
			}
			if write_err := os.write_entire_file(target, wanted); write_err != nil {
				fmt.sbprintf(err, "I cannot write `%s`: %v.\n", target, write_err)
				return false
			}
			result.copied += 1
		}
	}
	return true
}

// The folder the examples go to when none is named: `rocinante/examples` in the home folder.
default_examples_folder :: proc() -> string {
	when ODIN_OS == .Windows {
		home := os.get_env("USERPROFILE", context.temp_allocator)
	} else {
		home := os.get_env("HOME", context.temp_allocator)
	}
	// with slashes throughout, as rocinante writes paths, so Windows' `C:\Users\ada` does not come out as `C:\Users\ada/rocinante/...`
	return slashed(strings.concatenate({strings.trim_right(home, "/\\"), "/rocinante/examples"}, context.temp_allocator))
}

run_examples :: proc(args: []string, out, err: ^strings.Builder) -> int {
	if len(args) > 1 {
		fmt.sbprintf(err, "`roci examples` takes at most one folder.\n\n%s\n", EXAMPLES_USAGE)
		return 2
	}
	root, found := find_source()
	from := strings.concatenate({root, "/examples"}, context.temp_allocator)
	if !found || !os.is_directory(from) {
		fmt.sbprintf(err, "I cannot find the examples that come with this rocinante (a folder `examples` beside `roci`'s source, or set ROCI_SOURCE).\n")
		return 2
	}
	to := default_examples_folder() if len(args) == 0 else args[0]
	if to == "/rocinante/examples" || to == "" {
		fmt.sbprintf(err, "I cannot tell where your home folder is (HOME is not set), so say where to put them: `roci examples <folder>`.\n")
		return 2
	}
	result: Examples_Result
	if !copy_examples(from, to, &result, err) {
		return 2
	}
	fmt.sbprintf(out, "%s%s\n", term.out_icon(.Ok), term.out(fmt.tprintf("The examples are in %s", to), .Bold))
	fmt.sbprintf(out, "  %d files copied", result.copied)
	if result.same > 0 {
		fmt.sbprintf(out, ", %d already there", result.same)
	}
	if result.kept > 0 {
		fmt.sbprintf(out, ", %d left as you have them (they differ; move them away to get the new ones)", result.kept)
	}
	fmt.sbprintf(out, "\n  Try one:  roci run %s/circle\n", to)
	return 0
}
