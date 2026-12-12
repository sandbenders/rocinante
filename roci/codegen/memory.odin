// SPDX-License-Identifier: 0BSD
//
// `remember` and `recall` of lists and records in compiled sketches. For each kind of record and list a sketch keeps, a pair
// of procedures is written: `store_N` makes the file's value of one (a list as an array, a record as a table in curly brackets,
// every field by its name in the sketch) and `unstore_N` makes one from what the file holds, the way the interpreter does it
// (roci/interp/memory.odin): a field the file lacks keeps its empty value, a name the sketch does not use is left alone, and a
// file that holds another kind is said once while the start value is used. The pieces they are made of are in roci/rt/memory.odin.
package codegen

import "../lang"
import "core:fmt"
import "core:strings"

// An Odin expression for the file's value of `value`, which has type `t`. False, after saying why, for a kind that cannot be kept.
@(private)
stored_value :: proc(g: ^Gen, t: lang.Type_Id, value: string, span: lang.Span) -> (string, bool) {
	resolved := lang.resolve(g.types, t)
	item := g.types.items[resolved]
	#partial switch item.kind {
	case .Number, .Variable:
		return fmt.aprintf("rt.stored_number(%s)", value, allocator = context.temp_allocator), true
	case .Boolean:
		return fmt.aprintf("rt.stored_bool(%s)", value, allocator = context.temp_allocator), true
	case .Text:
		return fmt.aprintf("rt.stored_text(%s)", value, allocator = context.temp_allocator), true
	case .Vector:
		return fmt.aprintf("rt.stored_vector(%s)", value, allocator = context.temp_allocator), true
	case .Colour:
		return fmt.aprintf("rt.stored_colour(%s)", value, allocator = context.temp_allocator), true
	case .Record, .List:
		name, ok := store_proc(g, resolved, span)
		if !ok {
			return "", false
		}
		return fmt.aprintf("%s(%s)", name, value, allocator = context.temp_allocator), true
	}
	refuse(g, span, fmt.tprintf("`remember` of %s", lang.describe(g.types, t)))
	return "", false
}

// An Odin expression for a procedure that reads a value of type `t` from what the file holds: `proc(v: rt.Stored) -> (T, bool)`.
@(private)
unstored_proc :: proc(g: ^Gen, t: lang.Type_Id, span: lang.Span) -> (string, bool) {
	resolved := lang.resolve(g.types, t)
	item := g.types.items[resolved]
	#partial switch item.kind {
	case .Number, .Variable:
		return "rt.unstored_number", true
	case .Boolean:
		return "rt.unstored_bool", true
	case .Text:
		return "rt.unstored_text", true
	case .Colour:
		return "rt.unstored_colour", true
	case .Vector:
		return fmt.aprintf("proc(v: rt.Stored) -> ([%d]f64, bool) {{ return rt.unstored_vector(v, %d) }}", item.a, item.a, allocator = context.temp_allocator), true
	case .Record, .List:
		return unstore_proc(g, resolved, span)
	}
	refuse(g, span, fmt.tprintf("`recall` of %s", lang.describe(g.types, t)))
	return "", false
}

// The name of the procedure that makes the file's value of a record or a list type, written the first time.
@(private)
store_proc :: proc(g: ^Gen, resolved: lang.Type_Id, span: lang.Span) -> (string, bool) {
	item := g.types.items[resolved]
	odin, type_ok := odin_type(g, resolved, span, "a value to keep")
	if !type_ok {
		return "", false
	}
	key := fmt.tprintf("store:%s", odin)
	if known, found := g.copiers[key]; found {
		return known, true
	}
	name := fmt.aprintf("store_%d", len(g.copiers) + 1, allocator = context.temp_allocator)
	g.copiers[key] = name // before its body, so a record that holds a list of its own kind finds it
	b := strings.builder_make(context.temp_allocator)
	if item.kind == .Record {
		fields := strings.builder_make(context.temp_allocator)
		for f in g.types.shapes[item.a].fields {
			field_kind := g.types.items[lang.resolve(g.types, f.type)].kind
			if field_kind == .Variable {
				continue // it has no field in the record
			}
			value := "nil" // a field that holds something that cannot be kept is written as false, as the interpreter does
			#partial switch field_kind {
			case .Number, .Boolean, .Text, .Vector, .Colour, .Record, .List:
				inner, inner_ok := stored_value(g, f.type, fmt.tprintf("r.%s", field_name(f.name)), span)
				if !inner_ok {
					return "", false
				}
				value = inner
			}
			if strings.builder_len(fields) > 0 {
				strings.write_string(&fields, ", ")
			}
			fmt.sbprintf(&fields, "{{%q, %s}}", f.name, value)
		}
		fmt.sbprintf(&b, "%s :: proc(r: %s) -> rt.Stored {{\n\tif r == nil {{ return nil }}\n\treturn rt.stored_record(%s)\n}}\n\n", name, odin, strings.to_string(fields))
	} else {
		element := lang.Type_Id(item.a)
		element_odin := odin[len("^rt.List("):len(odin) - 1]
		inner, inner_ok := stored_value(g, element, "x", span)
		if !inner_ok {
			return "", false
		}
		fmt.sbprintf(&b, "%s :: proc(list: %s) -> rt.Stored {{\n\treturn rt.stored_list(list, proc(x: %s) -> rt.Stored {{ return %s }})\n}}\n\n", name, odin, element_odin, inner)
	}
	strings.write_string(&g.procs, strings.to_string(b))
	return name, true
}

// The name of the procedure that reads a record or a list type from what the file holds, written the first time.
@(private)
unstore_proc :: proc(g: ^Gen, resolved: lang.Type_Id, span: lang.Span) -> (string, bool) {
	item := g.types.items[resolved]
	odin, type_ok := odin_type(g, resolved, span, "a value to recall")
	if !type_ok {
		return "", false
	}
	key := fmt.tprintf("unstore:%s", odin)
	if known, found := g.copiers[key]; found {
		return known, true
	}
	name := fmt.aprintf("unstore_%d", len(g.copiers) + 1, allocator = context.temp_allocator)
	g.copiers[key] = name
	b := strings.builder_make(context.temp_allocator)
	if item.kind == .Record {
		record := g.records[item.a]
		cases := strings.builder_make(context.temp_allocator)
		for f in g.types.shapes[item.a].fields {
			field_kind := g.types.items[lang.resolve(g.types, f.type)].kind
			#partial switch field_kind {
			case .Number, .Boolean, .Text, .Vector, .Colour, .Record, .List:
				reader, reader_ok := unstored_proc(g, f.type, span)
				if !reader_ok {
					return "", false
				}
				fmt.sbprintf(&cases, "\t\tcase %q:\n\t\t\tif x, ok := (%s)(entry.value); ok {{ r.%s = x }}\n", f.name, reader, field_name(f.name))
			}
		}
		fmt.sbprintf(&b, "%s :: proc(v: rt.Stored) -> (%s, bool) {{\n\tfields, is_record := rt.unstored_fields(v)\n\tif !is_record {{ return nil, false }}\n\tr := rt.new_record(%s{{}}%s)\n\tfor entry in fields {{\n\t\tswitch entry.key {{\n%s\t\t}}\n\t}}\n\treturn r, true\n}}\n\n", name, odin, record, trace_arg(g, record), strings.to_string(cases))
	} else {
		element := lang.Type_Id(item.a)
		element_odin := odin[len("^rt.List("):len(odin) - 1]
		reader, reader_ok := unstored_proc(g, element, span)
		if !reader_ok {
			return "", false
		}
		fmt.sbprintf(&b, "%s :: proc(v: rt.Stored) -> (%s, bool) {{\n\treturn rt.unstored_list(v, %s, %s, %s)\n}}\n\n", name, odin, element_odin, item_marker(g, element, element_odin), reader)
	}
	strings.write_string(&g.procs, strings.to_string(b))
	return name, true
}

// What `recall` gives when the file holds nothing and the sketch gave no start: an empty list or a record of empty fields.
@(private)
empty_kept :: proc(g: ^Gen, resolved: lang.Type_Id, span: lang.Span) -> (string, bool) {
	item := g.types.items[resolved]
	odin, ok := odin_type(g, resolved, span, "a value to recall")
	if !ok {
		return "", false
	}
	if item.kind == .Record {
		return fmt.aprintf("rt.new_record(%s{{}}%s)", g.records[item.a], trace_arg(g, g.records[item.a]), allocator = context.temp_allocator), true
	}
	element := odin[len("^rt.List("):len(odin) - 1]
	return fmt.aprintf("rt.new_list(%s, %s)", element, item_marker(g, lang.Type_Id(item.a), element), allocator = context.temp_allocator), true
}
