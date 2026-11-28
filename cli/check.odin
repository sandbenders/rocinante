// SPDX-License-Identifier: 0BSD
//
// `roci check`: read a sketch, parse and check it, and say what is wrong in the
// format of the error messages. `roci run` comes after it.
package main

import "../roci/folder"
import "../roci/codegen"
import "../roci/lang"
import "../roci/registry"
import "../tools/term"
import "core:fmt"
import "core:strings"

USAGE :: `roci check [file] [--tree] [--types] [--errors json]

  file     the sketch to read; sketch.roci when left out
  --types  also print what each name in the sketch holds
  --tree   also print the syntax tree, for people working on the language
  --errors json
           print every message as one line of JSON instead, for tools`

Check_Result :: struct {
	json:     string, // the messages, a line of JSON each
	report:   string, // every message, ready to print; empty when there is nothing to say
	summary:  string, // one line: no problems, or how many
	tree:     string, // the syntax tree, when asked for
	types:    string, // what each name holds, when asked for
	errors:   int,
	warnings: int,
	hints:    int,
}

// Parses and checks `text` as the sketch called `name`. The caller frees nothing: everything
// comes from the allocator given, which should be an arena or the temporary one.
check_text :: proc(name, text: string, show_tree: bool, show_types := false, allocator := context.temp_allocator) -> Check_Result {
	return check_files(name, {lang.File_Text{name = name, text = text}}, show_tree, show_types, allocator)
}

// The same for a program of several files, given in the order they are joined; `name`
// is the sketch the summary is about.
check_files :: proc(name: string, files: []lang.File_Text, show_tree: bool, show_types := false, allocator := context.temp_allocator) -> Check_Result {
	src := lang.join_sources(files, allocator) if len(files) > 1 else lang.make_source(files[0].name, files[0].text, 0, allocator)
	checked := lang.check(src, registry.ALL_VERBS, nil, allocator)
	result := Check_Result{report = lang.render_all(src, checked.diagnostics, allocator), json = lang.diagnostics_json(src, checked.diagnostics, allocator)}
	for d in checked.diagnostics {
		switch lang.severity_of(d) {
		case .Error:   result.errors += 1
		case .Warning: result.warnings += 1
		case .Hint:    result.hints += 1
		}
	}
	// A sketch the checker accepts and the interpreter runs may still share a list between a place that holds a mix of values and one that
	// holds one kind, which a compiled sketch cannot do: it is said here, so it is not found out when the sketch is packaged.
	if result.errors == 0 {
		generated := codegen.generate(&checked.program, src, codegen.Options{sketch = "check"}, allocator)
		shared := make([dynamic]codegen.Problem, allocator)
		for problem in generated.problems {
			if problem.shared {
				append(&shared, problem)
			}
		}
		if len(shared) > 0 {
			result.warnings += len(shared)
			result.report = strings.concatenate({result.report, "\n" if result.report != "" else "", say_shared_lists(shared[:], src, allocator)}, allocator)
		}
	}
	if show_tree {
		result.tree = lang.dump(src, checked.parsed.program, allocator)
	}
	if show_types {
		result.types = lang.describe_names(checked, allocator)
	}
	result.summary = summarise(name, result)
	return result
}

// The lists a compiled sketch cannot share, a message each: the sketch runs, but `roci run --compile` and `roci package` would refuse it.
@(private)
say_shared_lists :: proc(problems: []codegen.Problem, src: lang.Source, allocator := context.temp_allocator) -> string {
	b := strings.builder_make(allocator)
	fmt.sbprintf(&b, "This sketch runs, but it cannot be compiled yet: a list is shared between a place that holds a mix of values and one that holds one kind.\n\n")
	for p in problems {
		file, line := codegen.line_in_file(src, p.span)
		_, column := codegen.position(src, p.span)
		if file != "" {
			fmt.sbprintf(&b, "  %s, line %d, column %d: %s\n", file, line, column, p.what)
		} else {
			fmt.sbprintf(&b, "  line %d, column %d: %s\n", line, column, p.what)
		}
	}
	return strings.to_string(b)
}

@(private)
plural :: proc(n: int, word: string) -> string {
	return fmt.tprintf("%d %s%s", n, word, "" if n == 1 else "s")
}

@(private)
summarise :: proc(name: string, r: Check_Result) -> string {
	if r.errors + r.warnings + r.hints == 0 {
		return fmt.aprintf("%s: no problems", name, allocator = context.temp_allocator)
	}
	parts := make([dynamic]string, context.temp_allocator)
	if r.errors > 0 {
		append(&parts, plural(r.errors, "error"))
	}
	if r.warnings > 0 {
		append(&parts, plural(r.warnings, "warning"))
	}
	if r.hints > 0 {
		append(&parts, plural(r.hints, "hint"))
	}
	return fmt.aprintf("%s: %s", name, strings.join(parts[:], ", ", context.temp_allocator), allocator = context.temp_allocator)
}

// What `roci check` was asked to do, from the words after the command.
Check_Args :: struct {
	file:  string,
	tree:  bool,
	types: bool,
	json:  bool,
	ok:   bool, // false for a flag it does not know, or more than one file
	bad:  string,
}

parse_check_args :: proc(args: []string) -> Check_Args {
	result := Check_Args{file = "sketch.roci", ok = true}
	have_file := false
	i := 0
	for i < len(args) {
		arg := args[i]
		switch {
		case arg == "--tree":
			result.tree = true
		case arg == "--types":
			result.types = true
		case arg == "--errors":
			if i + 1 >= len(args) || args[i + 1] != "json" {
				return Check_Args{ok = false, bad = args[i + 1] if i + 1 < len(args) else arg}
			}
			result.json = true
			i += 1
		case strings.has_prefix(arg, "-"):
			return Check_Args{ok = false, bad = arg}
		case have_file:
			return Check_Args{ok = false, bad = arg}
		case:
			result.file = arg
			have_file = true
		}
		i += 1
	}
	return result
}

// Runs `roci check`. Exit codes: 0 nothing wrong (warnings and hints do not
// count), 1 the sketch has errors, 2 it could not be read or the words were wrong.
run_check :: proc(args: []string, out, err: ^strings.Builder) -> int {
	parsed := parse_check_args(args)
	if !parsed.ok {
		fmt.sbprintf(err, "I don't know `%s`.\n\n%s\n", parsed.bad, USAGE)
		return 2
	}
	file, found := sketch_file(parsed.file, err)
	if !found {
		return 2
	}
	files, read_ok := read_files(file, "roci check", err)
	if !read_ok {
		return 2
	}
	// a sketch is checked against the data files it loads
	if root, in_folder := folder.program_root(file); in_folder {
		folder.set_data_root(root)
		lang.set_data_reader(folder.data_reader)
	}
	result := check_files(file, files, parsed.tree, parsed.types)
	lang.set_data_reader(nil)
	if parsed.json {
		fmt.sbprintf(out, "%s", result.json)
		return 1 if result.errors > 0 else 0
	}
	if result.report != "" {
		fmt.sbprintf(out, "%s\n", term.message(result.report, term.out_colour))
	}
	if result.types != "" {
		fmt.sbprintf(out, "%s\n", strings.trim_space(result.types))
	}
	if result.tree != "" {
		fmt.sbprintf(out, "%s\n", strings.trim_space(result.tree))
	}
	icon := term.out_icon(.Missing) if result.errors > 0 else term.out_icon(.Ok)
	fmt.sbprintf(out, "%s%s\n", icon, result.summary)
	return 1 if result.errors > 0 else 0
}
