// SPDX-License-Identifier: 0BSD
//
// `remember`, `recall` and `forget`: values kept between runs, in `memory.toml` beside the sketch or, for what a
// player must not edit, in the vault. A value goes to the file as TOML holds it (a whole number without a
// point, text, true or false, a vector as an array of numbers, a color as "#rrggbbaa"); it comes back as the kind
// the sketch asks for, and one of another kind in the file is said once and the `start` value is used. Numbers,
// text, true and false, vectors, colors, lists and records of those are kept; the generator writes a reader and a writer for each list and record kind a sketch keeps (the stored_ and unstored_ pieces below).
package rt

import "core:fmt"
import "core:math"
import "core:strings"
import "../"
import "../maths"
import "../toml"

@(private)
place_of :: proc(vault: bool) -> roci.Place {
	return .Vault if vault else .Memory
}

remember_number :: proc(vault: bool, key: string, x: f64) {
	if x == math.floor(x) && abs(x) < 1e15 {
		roci.store_put(place_of(vault), key, i64(x))
	} else {
		roci.store_put(place_of(vault), key, x)
	}
}

remember_bool :: proc(vault: bool, key: string, on: bool) {
	roci.store_put(place_of(vault), key, on)
}

remember_text :: proc(vault: bool, key: string, text: string) {
	roci.store_put(place_of(vault), key, strings.clone(text, context.temp_allocator))
}

remember_vector :: proc(vault: bool, key: string, v: [$N]f64) {
	numbers := make([]f64, N, context.temp_allocator)
	for i in 0 ..< N {
		numbers[i] = v[i]
	}
	roci.store_put(place_of(vault), key, numbers)
}

remember_colour :: proc(vault: bool, key: string, c: maths.Colour) {
	channel :: proc(v: f32) -> int {
		return int(clamp(v + 0.5, 0, 255))
	}
	roci.store_put(place_of(vault), key, fmt.aprintf("#%02x%02x%02x%02x", channel(c.r), channel(c.g), channel(c.b), channel(c.a), allocator = context.temp_allocator))
}

@(private)
mismatch :: proc(key: string, stored: toml.Value, wanted: string) {
	found := "nothing"
	switch _ in stored {
	case bool:         found = "true or false"
	case i64, f64:     found = "a number"
	case string:       found = "text"
	case []f64:        found = "a list of numbers"
	case []toml.Value: found = "a list"
	case toml.Inline:  found = "a record"
	}
	say_once(strings.concatenate({"memory ", key}, context.temp_allocator), fmt.tprintf("`%s` was kept as %s, and the sketch asks for %s: the start value is used. `forget \"%s\"` takes the old one away.", key, found, wanted, key))
}

recall_number :: proc(vault: bool, key: string, start: f64) -> f64 {
	stored, found := roci.store_get(place_of(vault), key)
	if !found {
		return start
	}
	#partial switch x in stored {
	case f64: return x
	case i64: return f64(x)
	}
	mismatch(key, stored, "a number")
	return start
}

recall_bool :: proc(vault: bool, key: string, start: bool) -> bool {
	stored, found := roci.store_get(place_of(vault), key)
	if !found {
		return start
	}
	if on, ok := stored.(bool); ok {
		return on
	}
	mismatch(key, stored, "true or false")
	return start
}

recall_text :: proc(vault: bool, key: string, start: string) -> string {
	stored, found := roci.store_get(place_of(vault), key)
	if !found {
		return start
	}
	if text, ok := stored.(string); ok {
		return text // the store's own text, which lasts as long as the store
	}
	mismatch(key, stored, "text")
	return start
}

recall_vector :: proc(vault: bool, key: string, start: [$N]f64) -> [N]f64 {
	stored, found := roci.store_get(place_of(vault), key)
	if !found {
		return start
	}
	if numbers, ok := stored.([]f64); ok {
		out: [N]f64
		for i in 0 ..< min(N, len(numbers)) {
			out[i] = numbers[i]
		}
		return out
	}
	mismatch(key, stored, "a vector")
	return start
}

recall_colour :: proc(vault: bool, key: string, start: maths.Colour) -> maths.Colour {
	stored, found := roci.store_get(place_of(vault), key)
	if !found {
		return start
	}
	if text, ok := stored.(string); ok {
		if c, parsed := maths.hex_parse(text); parsed {
			return c
		}
	}
	mismatch(key, stored, "a color")
	return start
}

forget :: proc(vault: bool, key: string) {
	roci.store_forget(place_of(vault), key)
}

forget_everything :: proc(vault: bool) {
	if vault {
		roci.vault_forget_all()
	} else {
		roci.memory_forget_all()
	}
}

// `shuffle list`: a new list, mixed by the sketch's own random numbers (so a seed repeats it).
shuffle :: proc(list: ^List($T), mark_item: proc(item: T)) -> ^List(T) {
	out := new_list(T, mark_item)
	if list != nil {
		for item in list.items {
			add(item, out)
		}
		for i := len(out.items) - 1; i > 0; i -= 1 {
			j := min(int(roci.random(f64(i + 1))), i)
			out.items[i], out.items[j] = out.items[j], out.items[i]
		}
	}
	return out
}

// `reverse list`: a new list with the items the other way round.
reverse :: proc(list: ^List($T), mark_item: proc(item: T)) -> ^List(T) {
	out := new_list(T, mark_item)
	if list != nil {
		for i := len(list.items) - 1; i >= 0; i -= 1 {
			add(list.items[i], out)
		}
	}
	return out
}

// `join a b` and `a + b` on lists: a new list of the items of the first and then those of the second.
join_lists :: proc(a, b: ^List($T), mark_item: proc(item: T)) -> ^List(T) {
	out := new_list(T, mark_item)
	for list in ([2]^List(T){a, b}) {
		if list != nil {
			for item in list.items {
				add(item, out)
			}
		}
	}
	return out
}

// `items first to last of list`: both places counted from 1 and included, one outside the list the nearest end of it.
items_between :: proc(list: ^List($T), first, last: f64, mark_item: proc(item: T)) -> ^List(T) {
	out := new_list(T, mark_item)
	if list != nil && first == first && last == last {
		lo, hi := max(first, 1), min(last, f64(len(list.items)))
		for i := int(lo); f64(i) <= hi; i += 1 {
			add(list.items[i - 1], out)
		}
	}
	return out
}

// ---- lists and records ----
//
// The generator writes a pair of procedures for each kind of record and list a sketch keeps (`stored_*` to
// the file's value, `unstored_*` back), out of the pieces below, so the file holds what the interpreter
// would have written: a list as an array, a record as a table in curly brackets, a whole number without a point.

Stored :: toml.Value

Stored_Field :: struct {
	key:   string,
	value: Stored,
}

Stored_Entry :: toml.Entry

// What `remember` of a list or a record puts in the file; a list or a record that is not there (nil) is not kept, as in the interpreter.
remember_stored :: proc(vault: bool, key: string, value: Stored) {
	if value != nil {
		roci.store_put(place_of(vault), key, value)
	}
}

// The value of a number, true or false, text, vector or color, in the file's words.
stored_number :: proc(x: f64) -> Stored {
	if x == math.floor(x) && abs(x) < 1e15 {
		return i64(x)
	}
	return x
}

stored_bool :: proc(on: bool) -> Stored {
	return on
}

stored_text :: proc(text: string) -> Stored {
	return strings.clone(text, context.temp_allocator)
}

stored_vector :: proc(v: [$N]f64) -> Stored {
	numbers := make([]f64, N, context.temp_allocator)
	for i in 0 ..< N {
		numbers[i] = v[i]
	}
	return numbers
}

stored_colour :: proc(c: maths.Colour) -> Stored {
	channel :: proc(v: f32) -> int {
		return int(clamp(v + 0.5, 0, 255))
	}
	return fmt.aprintf("#%02x%02x%02x%02x", channel(c.r), channel(c.g), channel(c.b), channel(c.a), allocator = context.temp_allocator)
}

// A record: its fields by name, all of them. (The generated writer returns nil for a record that is not there, so it is not kept.)
stored_record :: proc(fields: ..Stored_Field) -> Stored {
	entries := make([]toml.Entry, len(fields), context.temp_allocator)
	for f, i in fields {
		entries[i] = toml.Entry{key = f.key, value = f.value if f.value != nil else Stored(false)} // a field that holds something that cannot be kept
	}
	return toml.Inline(entries)
}

// A list, each item made by `to_item`. A list that is not there is not kept.
stored_list :: proc(list: ^List($T), to_item: proc(item: T) -> Stored) -> Stored {
	if list == nil {
		return nil
	}
	items := make([]toml.Value, len(list.items), context.temp_allocator)
	for item, i in list.items {
		items[i] = to_item(item)
	}
	return items
}

// What the file holds as the kind wanted, or false when it holds another kind.
unstored_number :: proc(v: Stored) -> (f64, bool) {
	#partial switch x in v {
	case f64: return x, true
	case i64: return f64(x), true
	}
	return 0, false
}

unstored_bool :: proc(v: Stored) -> (bool, bool) {
	on, ok := v.(bool)
	return on, ok
}

unstored_text :: proc(v: Stored) -> (string, bool) {
	text, ok := v.(string)
	if !ok {
		return "", false
	}
	return keep(text), true
}

unstored_vector :: proc(v: Stored, $N: int) -> ([N]f64, bool) {
	out: [N]f64
	numbers, ok := v.([]f64)
	if !ok {
		return out, false
	}
	for i in 0 ..< min(N, len(numbers)) {
		out[i] = numbers[i]
	}
	return out, true
}

unstored_colour :: proc(v: Stored) -> (maths.Colour, bool) {
	text, ok := v.(string)
	if !ok {
		return {}, false
	}
	return maths.hex_parse(text)
}

// The fields of a record in the file.
unstored_fields :: proc(v: Stored) -> (toml.Inline, bool) {
	fields, ok := v.(toml.Inline)
	return fields, ok
}

// A list of what `from_item` reads from each item of the array, which is a list of numbers or of anything. False when the file holds
// another kind or an item is not of the kind wanted.
unstored_list :: proc(v: Stored, $T: typeid, mark_item: proc(item: T), from_item: proc(v: Stored) -> (T, bool)) -> (^List(T), bool) {
	list := new_list(T, mark_item)
	#partial switch items in v {
	case []f64:
		for n in items {
			item, ok := from_item(n)
			if !ok {
				return nil, false
			}
			add(item, list)
		}
	case []toml.Value:
		for entry in items {
			item, ok := from_item(entry)
			if !ok {
				return nil, false
			}
			add(item, list)
		}
	case:
		return nil, false
	}
	return list, true
}

// `recall` of a list or a record: what the file holds as the kind `from_stored` makes, or the start value, said once when the file holds another.
recall_stored :: proc(vault: bool, key: string, start: $T, from_stored: proc(v: Stored) -> (T, bool), wanted: string) -> T {
	stored, found := roci.store_get(place_of(vault), key)
	if !found {
		return start
	}
	if value, ok := from_stored(stored); ok {
		return value
	}
	mismatch(key, stored, wanted)
	return start
}
