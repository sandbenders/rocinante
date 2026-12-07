// SPDX-License-Identifier: 0BSD
//
// The values a running sketch holds. A tree walker is tagged whatever the checker
// knows, so one union covers every kind. Numbers, vectors, colours and text are
// copied when passed or assigned; lists and records are shared (a pointer), and
// `copy` makes an independent one. Everything is lenient: a value of the wrong
// kind reads as the zero of the kind wanted, so a sketch never stops on one.
package interp

import "../"
import "../lang"
import "../maths"
import "../rt"
import "core:math"
import "core:mem"
import "core:strings"

// A vector of 2, 3 or 4 numbers.
Vec :: struct {
	n: int,
	v: [4]f64,
}

// `long` says the list lives as long as the sketch (and so may hold only long
// values); frame values are in the frame's memory and are copied across by `promote`.
List :: struct {
	items: [dynamic]Value,
	long:  bool,
	id:    u64, // unique in its sketch, so memory used again is never taken for the same list
	stamp: u64, // when an item was last added, removed or replaced (`Interp.writes`)
}

// `shape` is the root of the record's shape; `fields` follow that shape's order.
Record :: struct {
	shape:  int,
	fields: []Value,
	long:   bool,
	class:  lang.Shape_Class, // the collision shape its `{ }` made it, kept by copies
	stamp:  u64, // when a field was last changed (`Interp.writes`)
	unset:  u64, // the fields (the first 64) that no line has given a value, by their place: a bit each, set when the `{ }` of a taught verb that made the record left the field out and cleared by the first assignment to it
}

// nil is the empty value.
Value :: union {
	f64,
	bool,
	string,
	Vec,
	maths.Colour,
	^roci.Gradient,
	roci.Window,
	roci.Image,
	roci.Sound,
	^List,
	^Record,
	^Table,
}

vec2 :: proc(v: [2]f64) -> Vec {
	return Vec{n = 2, v = {v.x, v.y, 0, 0}}
}

// A number, or 0 for anything else.
as_number :: proc(v: Value) -> f64 {
	if n, ok := v.(f64); ok {
		return n
	}
	if b, ok := v.(bool); ok {
		return 1 if b else 0
	}
	return 0
}

as_bool :: proc(v: Value) -> bool {
	if b, ok := v.(bool); ok {
		return b
	}
	if n, ok := v.(f64); ok {
		return n != 0
	}
	return false
}

as_text :: proc(v: Value) -> string {
	if s, ok := v.(string); ok {
		return s
	}
	return ""
}

// A picture, or the empty one (which draws nothing) for anything else.
as_image :: proc(v: Value) -> roci.Image {
	if picture, ok := v.(roci.Image); ok {
		return roci.movie_frame(picture) // a movie is its picture of the moment; anything else is itself
	}
	return 0
}

// A sound, or no sound (which plays nothing) for anything else.
as_sound :: proc(v: Value) -> roci.Sound {
	if s, ok := v.(roci.Sound); ok {
		return s
	}
	return 0
}

// The first two components of a vector as a pair, or zero.
as_pair :: proc(v: Value) -> [2]f64 {
	if x, ok := v.(Vec); ok {
		return {x.v[0], x.v[1]}
	}
	return {}
}

as_colour :: proc(v: Value) -> maths.Colour {
	#partial switch x in v {
	case maths.Colour:
		return x
	case f64:
		return roci.grey(x)
	}
	return {}
}

as_list :: proc(v: Value) -> ^List {
	if l, ok := v.(^List); ok {
		return l
	}
	return nil
}

as_record :: proc(v: Value) -> ^Record {
	if r, ok := v.(^Record); ok {
		return r
	}
	return nil
}

// ---- making values ----

new_list :: proc(it: ^Interp, items: ..Value) -> ^List {
	l := new(List, it.alloc)
	l.id = next_write(it)
	l.items = make([dynamic]Value, 0, max(len(items), 4), it.alloc)
	append(&l.items, ..items)
	l.long = it.alloc == it.long
	return l
}

new_record :: proc(it: ^Interp, shape: int) -> ^Record {
	r := new(Record, it.alloc)
	r.shape = shape
	r.fields = make([]Value, len(it.types.shapes[shape].fields), it.alloc)
	for f, i in it.types.shapes[shape].fields {
		r.fields[i] = zero_value(it, f.type, 0)
	}
	r.long = it.alloc == it.long
	return r
}

// What a field or name holds before it is given anything: 0, empty text, an empty
// list. A record inside a record starts empty (nil) so a shape never loops.
zero_value :: proc(it: ^Interp, type: lang.Type_Id, depth: int) -> Value {
	resolved := lang.resolve(it.types, type)
	item := it.types.items[resolved]
	#partial switch item.kind {
	case .Number:
		return 0.0
	case .Text:
		return ""
	case .Boolean:
		return false
	case .Vector:
		return Vec{n = item.a}
	case .Colour:
		return maths.Colour{}
	case .List:
		return new_list(it)
	case .Table:
		return new_table(it)
	}
	return nil
}

field_index :: proc(it: ^Interp, shape: int, name: string) -> int {
	for f, i in it.types.shapes[shape].fields {
		if f.name == name {
			return i
		}
	}
	return -1
}

// ---- keeping values past the frame ----

// One copy of a value, made without recursion so a list a hundred thousand records
// long is as safe to keep as one of three. Each list, record or table is copied once
// however many places hold it, so a record held twice by the value is one copy held
// twice (they are shared, and a copy keeps that) and a value that holds itself ends
// where it began. A container is made empty first and filled later from `work`, so the
// walk never goes deeper than a loop.
@(private)
Copier :: struct {
	it:      ^Interp,
	keep:    bool, // `promote`: what already lives as long as the sketch is shared as it is; otherwise `deep_copy`
	copies:  map[rawptr]rawptr,
	work:    [dynamic]Container,
}

// A container made and waiting to have its items filled in from the one it copies.
@(private)
Container :: struct {
	from: Value,
	to:   Value,
}

@(private)
copier_make :: proc(it: ^Interp, keep: bool) -> Copier {
	return Copier{it = it, keep = keep}
}

@(private)
copier_destroy :: proc(c: ^Copier) {
	delete(c.copies)
	delete(c.work)
}

// The copy of one value: a number, colour or picture as it is, text cloned, and a
// container as an empty copy that `copier_fill` fills in.
@(private)
copier_shell :: proc(c: ^Copier, v: Value) -> Value {
	it := c.it
	alloc := it.long if c.keep else it.alloc
	switch x in v {
	case string:
		return strings.clone(x, alloc)
	case ^List:
		if x == nil || (c.keep && x.long) {
			return v
		}
		if to, found := c.copies[x]; found {
			return (^List)(to)
		}
		l := new(List, alloc)
		l.id = next_write(it)
		l.items = make([dynamic]Value, 0, len(x.items), alloc)
		l.long = alloc == it.long
		c.copies[x] = l
		append(&c.work, Container{from = x, to = l})
		return l
	case ^Record:
		if x == nil || (c.keep && x.long) {
			return v
		}
		if to, found := c.copies[x]; found {
			return (^Record)(to)
		}
		r := new(Record, alloc)
		r.shape = x.shape
		r.class = x.class
		r.unset = x.unset
		r.long = alloc == it.long
		r.fields = make([]Value, len(x.fields), alloc)
		c.copies[x] = r
		append(&c.work, Container{from = x, to = r})
		return r
	case ^Table:
		if x == nil || (c.keep && x.long) {
			return v
		}
		if to, found := c.copies[x]; found {
			return (^Table)(to)
		}
		t := make_table(it, alloc == it.long, len(x.keys))
		c.copies[x] = t
		append(&c.work, Container{from = x, to = t})
		return t
	case ^roci.Gradient:
		if x == nil {
			return v
		}
		g := new(roci.Gradient, alloc)
		g^ = x^
		return g
	case f64, bool, Vec, maths.Colour, roci.Window, roci.Image, roci.Sound:
	}
	return v
}

// Fills in the containers made so far, and the ones their items make, until none wait.
@(private)
copier_fill :: proc(c: ^Copier) {
	alloc := c.it.long if c.keep else c.it.alloc
	for len(c.work) > 0 {
		next := pop(&c.work)
		switch from in next.from {
		case ^List:
			to := next.to.(^List)
			for item in from.items {
				append(&to.items, copier_shell(c, item))
			}
		case ^Record:
			to := next.to.(^Record)
			for f, i in from.fields {
				to.fields[i] = copier_shell(c, f)
			}
		case ^Table:
			to := next.to.(^Table)
			for name, i in from.keys {
				key := strings.clone(name, alloc)
				to.index[key] = i
				append(&to.keys, key)
				append(&to.values, copier_shell(c, from.values[i]))
			}
		case string, f64, bool, Vec, maths.Colour, roci.Window, roci.Image, roci.Sound, ^roci.Gradient:
		}
	}
}

// A value that can be stored in something that lives as long as the sketch: a
// frame's list or record is copied into long-lived memory first; one that already
// lives there is shared as it is. Each frame's list, record or table is copied once
// however many places in `v` hold it, and however deep it is.
promote :: proc(it: ^Interp, v: Value) -> Value {
	c := copier_make(it, true)
	defer copier_destroy(&c)
	out := copier_shell(&c, v)
	copier_fill(&c)
	return out
}

// An independent copy, lists and records inside included. A list, record or table that
// `v` holds in two places is one copy held in two places, as it was.
deep_copy :: proc(it: ^Interp, v: Value) -> Value {
	c := copier_make(it, false)
	defer copier_destroy(&c)
	out := copier_shell(&c, v)
	copier_fill(&c)
	return out
}

// ---- comparing and showing ----

// `is`: same kind and same contents; lists and records by what they hold.
equal :: proc(a, b: Value) -> bool {
	if answer, decided := equal_plain(a, b); decided {
		return answer
	}
	// Lists, records and tables are walked with a list of pairs still to compare and not by
	// recursion, so two chains a hundred thousand records long compare as safely as short
	// ones. A pair met a second time (a value that holds itself) is taken as equal there:
	// it is not the pair that makes them differ.
	pairs := make([dynamic][2]Value, context.temp_allocator)
	met := make(map[[2]rawptr]struct{}, context.temp_allocator)
	append(&pairs, [2]Value{a, b})
	for len(pairs) > 0 {
		pair := pop(&pairs)
		if answer, decided := equal_plain(pair[0], pair[1]); decided {
			if !answer {
				return false
			}
			continue
		}
		if !equal_parts(pair[0], pair[1], &pairs, &met) {
			return false
		}
	}
	return true
}

// Whether two values that are not lists, records or tables are equal; `decided` is false
// for those, which are compared part by part.
@(private)
equal_plain :: proc(a, b: Value) -> (answer: bool, decided: bool) {
	switch x in a {
	case f64:
		y, ok := b.(f64)
		return ok && x == y, true
	case bool:
		y, ok := b.(bool)
		return ok && x == y, true
	case string:
		y, ok := b.(string)
		return ok && x == y, true
	case Vec:
		y, ok := b.(Vec)
		return ok && x == y, true
	case maths.Colour:
		y, ok := b.(maths.Colour)
		return ok && x == y, true
	case roci.Window:
		y, ok := b.(roci.Window)
		return ok && x == y, true
	case roci.Image:
		y, ok := b.(roci.Image)
		return ok && x == y, true
	case roci.Sound:
		y, ok := b.(roci.Sound)
		return ok && x == y, true
	case ^roci.Gradient:
		y, ok := b.(^roci.Gradient)
		return ok && (x == y || (x != nil && y != nil && mem.compare_ptrs(x, y, size_of(roci.Gradient)) == 0)), true
	case ^List:
		if y, ok := b.(^List); !ok || x == nil || y == nil {
			return ok && x == y, true
		}
		return false, false
	case ^Record:
		if y, ok := b.(^Record); !ok || x == nil || y == nil {
			return ok && x == y, true
		}
		return false, false
	case ^Table:
		if y, ok := b.(^Table); !ok || x == nil || y == nil {
			return ok && x == y, true
		}
		return false, false
	}
	return b == nil, true
}

// Compares what two lists, two records or two tables hold: false when they differ in
// size or shape, otherwise the pairs of parts to compare are added to `pairs`.
@(private)
equal_parts :: proc(a, b: Value, pairs: ^[dynamic][2]Value, met: ^map[[2]rawptr]struct{}) -> bool {
	switch x in a {
	case ^List:
		y := b.(^List)
		if len(x.items) != len(y.items) {
			return false
		}
		key := [2]rawptr{x, y}
		if key in met {
			return true
		}
		met[key] = {}
		for item, i in x.items {
			append(pairs, [2]Value{item, y.items[i]})
		}
	case ^Record:
		y := b.(^Record)
		if x.shape != y.shape || len(x.fields) != len(y.fields) {
			return false
		}
		key := [2]rawptr{x, y}
		if key in met {
			return true
		}
		met[key] = {}
		for f, i in x.fields {
			append(pairs, [2]Value{f, y.fields[i]})
		}
	case ^Table:
		y := b.(^Table)
		if len(x.keys) != len(y.keys) {
			return false
		}
		key := [2]rawptr{x, y}
		if key in met {
			return true
		}
		met[key] = {}
		// The same names with the same values, in any order.
		for name, i in x.keys {
			other, found := table_get(y, name)
			if !found {
				return false
			}
			append(pairs, [2]Value{x.values[i], other})
		}
	case string, f64, bool, Vec, maths.Colour, roci.Window, roci.Image, roci.Sound, ^roci.Gradient:
	}
	return true
}

// A number as people write it: 3, not 3.000000; 0.5, not 0.500000.
format_number :: proc(n: f64, allocator := context.temp_allocator) -> string {
	return rt.format_number(n, allocator) // the one a compiled sketch uses too
}

// How `print` and `+` with text show a value.
format :: proc(it: ^Interp, v: Value, allocator := context.temp_allocator, depth := 0) -> string {
	if depth > 8 {
		return "..."
	}
	switch x in v {
	case f64:
		return format_number(x, allocator)
	case bool:
		return "true" if x else "false"
	case string:
		return x
	case Vec:
		b := strings.builder_make(allocator)
		strings.write_string(&b, "{ ")
		for i in 0 ..< x.n {
			if i > 0 {
				strings.write_string(&b, ", ")
			}
			strings.write_string(&b, format_number(x.v[i], allocator))
		}
		strings.write_string(&b, " }")
		return strings.to_string(b)
	case maths.Colour:
		return strings.concatenate({"rgb ", format_number(f64(x.r), allocator), " ", format_number(f64(x.g), allocator), " ", format_number(f64(x.b), allocator), " alpha ", format_number(byte_to_alpha(f64(x.a)), allocator)}, allocator)
	case roci.Window:
		return strings.concatenate({"window ", format_number(f64(x), allocator)}, allocator)
	case roci.Image:
		return strings.concatenate({"a ", format_number(roci.image_size(x).x, allocator), " by ", format_number(roci.image_size(x).y, allocator), " picture"}, allocator)
	case roci.Sound:
		return strings.concatenate({"a ", format_number(roci.sound_state(x).length, allocator), " second sound"}, allocator)
	case ^roci.Gradient:
		return "a gradient"
	case ^List:
		b := strings.builder_make(allocator)
		strings.write_string(&b, "[")
		if x != nil {
			for item in x.items {
				strings.write_string(&b, " ")
				strings.write_string(&b, format(it, item, allocator, depth + 1))
			}
		}
		strings.write_string(&b, " ]")
		return strings.to_string(b)
	case ^Record:
		b := strings.builder_make(allocator)
		strings.write_string(&b, "{")
		if x != nil {
			for f, i in x.fields {
				strings.write_string(&b, ", " if i > 0 else " ")
				strings.write_string(&b, it.types.shapes[x.shape].fields[i].name)
				strings.write_string(&b, ": ")
				strings.write_string(&b, format(it, f, allocator, depth + 1))
			}
		}
		strings.write_string(&b, " }")
		return strings.to_string(b)
	case ^Table:
		// Like a record, with each name in quotes: { "cat": 3, "dog": 1 }.
		b := strings.builder_make(allocator)
		strings.write_string(&b, "{")
		if x != nil {
			for name, i in x.keys {
				strings.write_string(&b, ", " if i > 0 else " ")
				strings.write_quoted_string(&b, name)
				strings.write_string(&b, ": ")
				strings.write_string(&b, format(it, x.values[i], allocator, depth + 1))
			}
		}
		strings.write_string(&b, " }")
		return strings.to_string(b)
	}
	return ""
}

// The language writes alpha as a percentage (0 gone, 100 solid) while colours and
// the Odin API keep every channel 0 to 255.
alpha_to_byte :: proc(percent: f64) -> f64 {
	return rt.alpha_to_byte(percent) // the one a compiled sketch uses too
}

// The other way, rounded so a byte that came from a whole percentage reads back whole.
byte_to_alpha :: proc(byte: f64) -> f64 {
	return math.round(byte * 100 / 255 * 10000) / 10000
}

// A new mark from the sketch's count of changes: later marks are later changes.
next_write :: proc(it: ^Interp) -> u64 {
	it.writes += 1
	return it.writes
}

// A vector of any size, or the zero vector of two numbers for anything else.
as_vec :: proc(v: Value) -> Vec {
	if x, ok := v.(Vec); ok {
		return x
	}
	return Vec{n = 2}
}

// The number a movie is known by, for the verbs that move it (not its picture of the moment, which
// is what `as_image` gives); 0 for anything that is not a picture.
movie_handle :: proc(v: Value) -> roci.Image {
	if picture, ok := v.(roci.Image); ok {
		return picture
	}
	return 0
}

// `set clip at 10 speed 2 loop true`.
@(private)
set_movie :: proc(it: ^Interp, target: Value, options: []lang.IR_Option) {
	at, speed, volume, pan: Maybe(f64)
	looping: Maybe(bool)
	for o in options {
		if len(o.args) == 0 {
			continue
		}
		v := eval(it, o.args[0])
		switch o.word {
		case "at":     at = as_number(v)
		case "speed":  speed = as_number(v)
		case "volume": volume = as_number(v)
		case "pan":    pan = as_number(v)
		case "loop":   looping = as_bool(v)
		}
	}
	roci.movie_set(movie_handle(target), at, speed, looping, volume, pan)
}
