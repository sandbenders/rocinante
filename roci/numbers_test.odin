// SPDX-License-Identifier: 0BSD
package roci

import "core:testing"

@(test)
test_the_numbers_in_a_line_are_cut_at_the_usual_separators :: proc(t: ^testing.T) {
	cases := []struct {
		text: string,
		want: []f64,
	}{
		{"512", {512}},
		{"512 17 1023", {512, 17, 1023}},
		{"1,2.5;-3\t4e2", {1, 2.5, -3, 400}},
		{"  21.5  ", {21.5}},
		{"temp 21.5 C", {21.5}},
		{"", {}},
		{"hello", {}},
		{"nan inf -inf", {}},
		{"0x10", {}},
		{"1_000", {}},
		{"0b11 0o7 0h3ff0000000000000", {}},
		{"+5 1e3 .5 5.", {5, 1000, 0.5, 5}},
		{"1,,2", {1, 2}},
		{"-0.5", {-0.5}},
		{"12abc 7", {7}},
		{"3\r", {3}},
	}
	for c in cases {
		got := parse_numbers(c.text, context.temp_allocator)
		if !testing.expectf(t, len(got) == len(c.want), "`%s` has %d numbers, not %d", c.text, len(got), len(c.want)) {
			continue
		}
		for n, i in c.want {
			testing.expectf(t, got[i] == n, "`%s`: number %d is %v, not %v", c.text, i + 1, got[i], n)
		}
	}
}
