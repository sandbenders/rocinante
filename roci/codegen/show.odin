// SPDX-License-Identifier: 0BSD
//
// How a compiled sketch shows a value as text, for `print` and for `+` with text: the way the interpreter writes it, a record as
// `{ hp: 3, name: n }` in the order of its shape, a list as `[ 1 2 3 ]`, a table as `{ "cat": 3 }`, and `...` for what is more than
// eight deep. Numbers, text, true and false, vectors and a mix of values are `rt`'s own; a record, a list or a table of any items is a
// procedure made for its type the first time it is needed, which shows its parts with the procedures of their types.
package codegen

import "../lang"
import "core:fmt"
import "core:strings"

// An Odin expression that makes the text of `value`, a value of type `t`, `depth` levels down (an expression of Odin's `int`).
// False, after saying why, for what cannot be shown.
@(private)
show_value :: proc(g: ^Gen, t: lang.Type_Id, value, depth: string, span: lang.Span, says := "`print` of %s") -> (text: string, ok: bool) {
	resolved := lang.resolve(g.types, t)
	a := context.temp_allocator
	// what a value reads as when it is shown at all; one more than eight levels down it is `...` whatever it is
	plain: string
	#partial switch g.types.items[resolved].kind {
	case .Number:
		plain = fmt.aprintf("rt.show_number(%s)", value, allocator = a)
	case .Boolean:
		plain = fmt.aprintf("rt.show_bool(%s)", value, allocator = a)
	case .Text:
		plain = value
	case .Vector:
		plain = fmt.aprintf("rt.show_vector(%s)", value, allocator = a)
	case .Colour, .Image, .Sound, .Window:
		plain = fmt.aprintf("rt.show_box(rt.Box(%s))", value, allocator = a)
	case .Gradient:
		plain = "\"a gradient\""
	case .Boxed:
		plain = fmt.aprintf("rt.show_box(%s)", value, allocator = a)
	case .Variable:
		plain = "\"\"" // a value nothing ever gave a kind to reads as nothing
	case .Record, .List, .Table:
		name, named := show_proc(g, resolved, span, says)
		if !named {
			return "", false
		}
		return fmt.aprintf("%s(%s, %s)", name, value, depth, allocator = a), true // it looks at the depth itself
	case:
		refuse(g, span, fmt.tprintf(says, lang.describe(g.types, t)))
		return "", false
	}
	if depth == "0" {
		return plain, true
	}
	return fmt.aprintf("(\"...\" if %s > 8 else %s)", depth, plain, allocator = a), true
}

// The name of the procedure that shows a record, a list or a table of a type (`show_N`, taking the value and its depth), written the
// first time.
@(private)
show_proc :: proc(g: ^Gen, t: lang.Type_Id, span: lang.Span, says: string) -> (name: string, ok: bool) {
	odin, type_ok := odin_type(g, t, span, "a value to show")
	if !type_ok {
		return "", false
	}
	key := fmt.tprintf("show:%s", odin)
	if known, found := g.copiers[key]; found {
		return known, true
	}
	item := g.types.items[t]
	name = fmt.aprintf("show_%d", len(g.copiers) + 1, allocator = context.temp_allocator)
	g.copiers[key] = name // before its body, so a record that holds a list of its own kind finds it
	b := strings.builder_make(context.temp_allocator)
	#partial switch item.kind {
	case .Record:
		names := strings.builder_make(context.temp_allocator)
		texts := strings.builder_make(context.temp_allocator)
		first := true
		for f in g.types.shapes[item.a].fields {
			if g.lenient > 0 {
				// a field the record's struct leaves out (`osc.args`) is left out here too
				before := len(g.problems)
				_, can_hold := odin_type(g, f.type, span, f.name)
				if !can_hold {
					resize(&g.problems, before)
					continue
				}
			}
			shown, shown_ok := show_value(g, f.type, fmt.tprintf("x.%s", field_name(f.name)), "depth + 1", span, says)
			if !shown_ok {
				return "", false
			}
			if !first {
				strings.write_string(&names, ", ")
				strings.write_string(&texts, ", ")
			}
			first = false
			fmt.sbprintf(&names, "%q", f.name)
			strings.write_string(&texts, shown)
		}
		fmt.sbprintf(&b, "%s :: proc(x: %s, depth: int) -> string {{\n\tif depth > 8 {{ return \"...\" }}\n\tif x == nil {{ return \"{{ }}\" }}\n\treturn rt.show_record_text([]string{{%s}}, []string{{%s}})\n}}\n\n", name, odin, strings.to_string(names), strings.to_string(texts))
	case .List:
		shown, shown_ok := show_value(g, lang.Type_Id(item.a), "item", "depth + 1", span, says)
		if !shown_ok {
			return "", false
		}
		fmt.sbprintf(&b, "%s :: proc(x: %s, depth: int) -> string {{\n\tif depth > 8 {{ return \"...\" }}\n\ttexts := make([dynamic]string, context.temp_allocator)\n\tif x != nil {{\n\t\tfor item in x.items {{ append(&texts, %s) }}\n\t}}\n\treturn rt.show_items_text(texts[:])\n}}\n\n", name, odin, shown)
	case .Table:
		shown, shown_ok := show_value(g, lang.Type_Id(item.a), "x.values[i]", "depth + 1", span, says)
		if !shown_ok {
			return "", false
		}
		fmt.sbprintf(&b, "%s :: proc(x: %s, depth: int) -> string {{\n\tif depth > 8 {{ return \"...\" }}\n\ttexts := make([dynamic]string, context.temp_allocator)\n\tif x == nil {{ return rt.show_table_text(nil, nil) }}\n\tfor _, i in x.keys {{ append(&texts, %s) }}\n\treturn rt.show_table_text(x.keys[:], texts[:])\n}}\n\n", name, odin, shown)
	case:
		return "", false
	}
	strings.write_string(&g.procs, strings.to_string(b))
	return name, true
}
