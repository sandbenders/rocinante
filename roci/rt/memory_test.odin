// SPDX-License-Identifier: 0BSD
package rt

import "../maths"
import "../toml"
import "core:testing"

@(private = "file")
Saved :: struct {
	using gc__: Header,
	class__:    u8,
	unset__:    u64,
	zone:       f64,
	name:       string,
	met:        ^List(bool),
}

@(private = "file")
store_saved :: proc(r: ^Saved) -> Stored {
	if r == nil {
		return nil
	}
	return stored_record({"zone", stored_number(r.zone)}, {"name", stored_text(r.name)}, {"met", stored_list(r.met, stored_bool)})
}

@(private = "file")
unstore_saved :: proc(v: Stored) -> (^Saved, bool) {
	fields, is_record := unstored_fields(v)
	if !is_record {
		return nil, false
	}
	r := new_record(Saved{})
	for entry in fields {
		switch entry.key {
		case "zone":
			if x, ok := unstored_number(entry.value); ok { r.zone = x }
		case "name":
			if x, ok := unstored_text(entry.value); ok { r.name = x }
		case "met":
			if x, ok := unstored_list(entry.value, bool, nil, unstored_bool); ok { r.met = x }
		}
	}
	return r, true
}

@(test)
test_a_record_with_a_list_is_written_as_a_table_and_read_back :: proc(t: ^testing.T) {
	defer gc_reset()
	met := list_of(bool, nil, true, false)
	saved := new_record(Saved{zone = 3, name = "kelp", met = met})
	stored := store_saved(saved)
	table, is_table := stored.(toml.Inline)
	if !testing.expect(t, is_table, "a record is a table") {
		return
	}
	testing.expect_value(t, len(table), 3)
	testing.expect_value(t, table[0].key, "zone")
	testing.expect_value(t, table[0].value.(i64), 3) // a whole number is written without a point
	testing.expect_value(t, table[1].value.(string), "kelp")
	items, is_list := table[2].value.([]toml.Value)
	testing.expect(t, is_list && len(items) == 2 && items[0].(bool) && !items[1].(bool), "a list is an array")

	back, ok := unstore_saved(stored)
	testing.expect(t, ok)
	testing.expect_value(t, back.zone, 3)
	testing.expect_value(t, back.name, "kelp")
	testing.expect(t, back.met != nil && len(back.met.items) == 2 && back.met.items[0] && !back.met.items[1])
}

@(test)
test_what_is_not_there_is_not_kept :: proc(t: ^testing.T) {
	defer gc_reset()
	none: ^Saved
	testing.expect(t, store_saved(none) == nil, "a record that is not there")
	list: ^List(f64)
	testing.expect(t, stored_list(list, stored_number) == nil, "a list that is not there")
}

@(test)
test_a_file_that_holds_another_kind_is_not_read :: proc(t: ^testing.T) {
	defer gc_reset()
	_, ok := unstore_saved(Stored(f64(1)))
	testing.expect(t, !ok, "a number is not a record")
	list, list_ok := unstored_list(Stored(true), f64, nil, unstored_number)
	testing.expect(t, !list_ok && list == nil, "true is not a list")
	// an item of another kind makes the whole list unreadable, a field of another kind is left empty
	_, items_ok := unstored_list(Stored([]toml.Value{i64(1), "two"}), f64, nil, unstored_number)
	testing.expect(t, !items_ok)
	odd := Stored(toml.Inline{{key = "zone", value = "far"}, {key = "other", value = i64(1)}, {key = "name", value = "x"}})
	record, record_ok := unstore_saved(odd)
	testing.expect(t, record_ok)
	testing.expect_value(t, record.zone, 0)
	testing.expect_value(t, record.name, "x")
}

@(test)
test_numbers_vectors_and_colors_round_trip_through_the_file :: proc(t: ^testing.T) {
	defer gc_reset()
	testing.expect_value(t, stored_number(2.5).(f64), 2.5)
	testing.expect_value(t, stored_number(-4).(i64), -4)
	vector, vector_ok := unstored_vector(stored_vector([3]f64{1, 2, 3}), 3)
	testing.expect(t, vector_ok && vector == [3]f64{1, 2, 3})
	short, short_ok := unstored_vector(stored_vector([2]f64{5, 6}), 3)
	testing.expect(t, short_ok && short == [3]f64{5, 6, 0}, "missing numbers are zero")
	_, text_is_not_vector := unstored_vector(Stored("x"), 2)
	testing.expect(t, !text_is_not_vector)
	colour, colour_ok := unstored_colour(stored_colour(maths.Colour{255, 128, 0, 255}))
	testing.expect(t, colour_ok && colour == maths.Colour{255, 128, 0, 255})
	_, bad_colour := unstored_colour(Stored(f64(1)))
	testing.expect(t, !bad_colour)
}
