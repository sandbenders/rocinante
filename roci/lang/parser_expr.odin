// SPDX-License-Identifier: 0BSD
//
// Expressions and calls: the part of the parser that decides where a call ends
// and what a missing bracket looks like.
package lang

import "../registry"
import "core:fmt"
import "core:slice"
import "core:strconv"
import "core:strings"

@(private)
new_expr :: proc(p: ^Parser, span: Span, kind: Expr_Kind) -> ^Expr {
	e := new(Expr, p.alloc)
	e.span = span
	e.kind = kind
	return e
}

@(private)
span_from :: proc(p: ^Parser, start: Span) -> Span {
	return Span{file = start.file, start = start.start, end = max(start.end, p.last_end)}
}

// ---- what a verb takes ----

@(private)
Call_Info :: struct {
	name:     string,
	verb:     ^registry.Verb,
	taught:   ^Taught_Verb,
	max_args: int,  // the largest number of arguments any shape takes
	uniform:  bool, // every shape takes that many, so where a call ends is not in doubt
}

@(private)
info_of_verb :: proc(verb: ^registry.Verb) -> Call_Info {
	info := Call_Info{name = verb.name, verb = verb, uniform = true}
	for shape, i in verb.shapes {
		n := len(shape.params)
		if i > 0 && n != info.max_args {
			info.uniform = false
		}
		info.max_args = max(info.max_args, n)
	}
	return info
}

@(private)
info_of_taught :: proc(t: ^Taught_Verb) -> Call_Info {
	return Call_Info{name = t.name, taught = t, max_args = len(t.params), uniform = true}
}

// Whether the word is a name of the sketch's own that is also a word of the language, here: a name given a value
// in the files of the same folder or library, or a parameter of the verb being read.
@(private)
is_shadowed :: proc(p: ^Parser, word: string) -> bool {
	if slice.contains(p.shadowed[:], word) {
		return true
	}
	if len(p.own) == 0 {
		return false
	}
	library := ""
	if part, found := part_of(p.src, cur(p).span.start); found {
		library = part.library
	}
	at := cur(p).span.start
	for o in p.own {
		if o.name == word && o.library == library && (o.to == 0 || at >= o.from && at < o.to) {
			return true
		}
	}
	return false
}

// A name of the sketch's that is also a verb, read as the name where something follows that looks like the
// verb's arguments: `n = count herd` with `count = 0` above. It is an error, since a name followed by another
// value there is a stray word whichever way it is read, and it says so where the verb was expected.
@(private)
hide_hint :: proc(p: ^Parser) {
	word := text_of(p, cur(p))
	if _, is_verb := registry.find_in(p.verbs, word); !is_verb {
		return
	}
	// Only where a verb's call is the natural reading: the start of what an equals sign or a round bracket gives.
	// Two names side by side after another word (`cell_at column row`) are two arguments of that word.
	if p.at == 0 || p.at + 1 >= len(p.tokens) || (p.tokens[p.at - 1].kind != .Equals && p.tokens[p.at - 1].kind != .Open_Round) {
		return
	}
	next := p.tokens[p.at + 1]
	if next.kind != .Name || call_ends_at(p, next) || is_stop_word(p, text_of(p, next)) || next.spaces == 0 {
		return
	}
	given_at := -1
	at := cur(p).span.start
	for o in p.own {
		if o.name == word && (o.to == 0 || at >= o.from && at < o.to) {
			given_at = o.offset
		}
	}
	if given_at < 0 {
		return
	}
	report(p, .Name_Hides_Verb, cur(p).span, word, place_text(p.src, given_at, p.alloc), "", line_with(p, cur(p).span, fmt.aprintf("my%s", word, allocator = p.alloc)))
}

// The verb or taught verb the cursor is at, matching a phrase longest first, and how many words it used.
@(private)
find_callee :: proc(p: ^Parser, statement := false) -> (info: Call_Info, used: int, ok: bool) {
	if cur(p).kind != .Name {
		return
	}
	// A name of the sketch's that is also a word of the language is the sketch's wherever a value is due.
	// At the start of a line a verb is due, so the verb wins there (`count = 0` is read as a name before this).
	if !statement && is_shadowed(p, text_of(p, cur(p))) {
		hide_hint(p)
		return
	}
	words: [4]string
	n := 0
	for i := p.at; i < len(p.tokens) && n < len(words) && p.tokens[i].kind == .Name; i += 1 {
		words[n] = text_of(p, p.tokens[i])
		n += 1
	}
	if verb, count := registry.match_phrase_in(p.verbs, words[:n]); verb != nil {
		return info_of_verb(verb), count, true
	}
	// `physics.push ball`: the verb of one library, named with it.
	if n >= 1 && p.at + 2 < len(p.tokens) && p.tokens[p.at + 1].kind == .Dot && p.tokens[p.at + 2].kind == .Name && p.tokens[p.at].span.end == p.tokens[p.at + 1].span.start && p.tokens[p.at + 1].span.end == p.tokens[p.at + 2].span.start {
		library, verb := words[0], text_of(p, p.tokens[p.at + 2])
		for &t in p.taught {
			if t.library == library && t.name == verb {
				return info_of_taught(&t), 3, true
			}
		}
	}
	if t := taught_for(p, words[0]); t != nil {
		return info_of_taught(t), 1, true
	}
	return
}

// The verb a plain name means at the cursor when several files teach it: one of the
// library the call is written in, else the sketch's own (which wins over a library's),
// else one of the libraries, a visible one first. The checker says so when that leaves
// two libraries to choose between.
@(private)
taught_for :: proc(p: ^Parser, name: string) -> ^Taught_Verb {
	caller := ""
	if part, found := part_of(p.src, cur(p).span.start); found {
		caller = part.library
	}
	chosen: ^Taught_Verb
	rank := 4
	for &t in p.taught {
		if t.name != name {
			continue
		}
		r := 3
		switch {
		case t.library == caller:  r = 0
		case t.library == "":      r = 1
		case !t.hidden:            r = 2
		}
		if r < rank {
			chosen, rank = &t, r
		}
	}
	return chosen
}

// Whether `word` is a connecting word of this call once `given` arguments are in,
// and how many arguments it takes (a connecting word counts only when
// some shape with that many arguments lists it).
@(private)
option_arity :: proc(info: Call_Info, word: string, given: int) -> (n: int, ok: bool) {
	kinds, found := option_kinds(info, word, given)
	return len(kinds), found
}

// The same, with what each argument of the word is: a block that holds an
// expression (`from 0 [ result + it ]`) is read as one.
@(private)
option_kinds :: proc(info: Call_Info, word: string, given: int) -> (kinds: []registry.Kind, ok: bool) {
	if info.taught != nil {
		if given == len(info.taught.params) && slice.contains(info.taught.words, word) {
			return TAUGHT_WORD_KINDS[:], true
		}
		return nil, false
	}
	// A label word writes inputs of the verb (`circle at 100 100 radius 50`): as many
	// items as it writes in its longest form, which the checker then sorts out.
	if registry.is_label_word(info.verb.name, word) {
		return LABEL_KINDS[:registry.label_max_count(info.verb.name, word)], true
	}
	// A verb written with labels takes no positional values, so its other words (`fill`, `at`,
	// `title`) belong to any of its forms.
	labelled := given == registry.label_lead(info.verb.name) && registry.has_label_forms(info.verb.name)
	for shape in info.verb.shapes {
		if len(shape.params) != given && !labelled {
			continue
		}
		for option in shape.options {
			if option.word == word {
				return option.kinds, true
			}
		}
	}
	return nil, false
}

// What the items after a label word are, until the checker knows the form.
@(private)
LABEL_KINDS := [4]registry.Kind{.Any, .Any, .Any, .Any}

// A word after `with` in a `learn` header takes one value of any kind.
@(private)
TAUGHT_WORD_KINDS := [1]registry.Kind{.Any}

// Whether argument `index` of the verb is a block in some shape, so a `[ ]` there is one.
@(private)
param_is_block :: proc(info: Call_Info, index: int) -> bool {
	return param_kind_is(info, index, .Block)
}

@(private)
param_is_expr_block :: proc(info: Call_Info, index: int) -> bool {
	return param_kind_is(info, index, .Expr_Block)
}

@(private)
param_kind_is :: proc(info: Call_Info, index: int, kind: registry.Kind) -> bool {
	if info.verb == nil {
		return false
	}
	for shape in info.verb.shapes {
		if index < len(shape.params) && shape.params[index].kind == kind {
			return true
		}
	}
	return false
}

// Words that end a call because they can never be an argument: keywords (except
// `it` and `result`, which are values) and the connecting words that are not also
// values.
@(private)
is_stop_word :: proc(p: ^Parser, word: string) -> bool {
	if slice.contains(p.taken[:], word) {
		return false // said to be taken where it was given as a name: a use is that name
	}
	if slice.contains(registry.KEYWORDS[:], word) {
		return word != "it" && word != "result"
	}
	if !slice.contains(registry.CONNECTING_WORDS[:], word) || registry.is_free_as_parameter(word) {
		return false
	}
	// A word that goes with a verb is one only where that verb takes it; a sketch's own name is a value anywhere else.
	return slice.contains(registry.GRAMMAR_WORDS[:], word) || !is_shadowed(p, word)
}

// A connecting word the call does not take, where the call still needs a value
// (`cos angle`): it is read as a value, so the checker says it cannot be a name,
// instead of the call ending early and every bracket after it looking wrong. A
// call nested without brackets keeps stopping there, since the word is most likely
// its outer call's.
@(private)
misplaced_word :: proc(info: Call_Info, word: string, given: int, nested: bool) -> bool {
	if nested || slice.contains(registry.KEYWORDS[:], word) || !slice.contains(registry.CONNECTING_WORDS[:], word) {
		return false
	}
	if _, is_option := option_arity(info, word, given); is_option {
		return false
	}
	return option_could_be_value(info, given)
}

@(private)
is_argument_start :: proc(p: ^Parser, t: Token) -> bool {
	#partial switch t.kind {
	case .Number, .Text, .Colour, .Open_Round, .Open_Curly, .Open_Square, .Minus_Prefix, .Invalid:
		return true
	case .Name:
		return !is_stop_word(p, text_of(p, t))
	}
	return false
}

@(private)
is_binary_operator :: proc(kind: Token_Kind) -> bool {
	#partial switch kind {
	case .Plus, .Minus, .Star, .Slash, .Percent, .Caret, .Less, .Less_Equal, .Greater, .Greater_Equal:
		return true
	}
	return false
}

@(private)
binary_op_of :: proc(kind: Token_Kind) -> Binary_Op {
	#partial switch kind {
	case .Plus:          return .Add
	case .Minus:         return .Subtract
	case .Star:          return .Multiply
	case .Slash:         return .Divide
	case .Percent:       return .Modulo
	case .Caret:         return .Power
	case .Less:          return .Less
	case .Less_Equal:    return .Less_Equal
	case .Greater:       return .Greater
	case .Greater_Equal: return .Greater_Equal
	}
	return .Add
}

// Where a call has to stop collecting arguments: the end of the line, a closing
// bracket, or, inside a one-line block, two spaces (decided 2026-10-28).
@(private)
call_ends_at :: proc(p: ^Parser, t: Token) -> bool {
	#partial switch t.kind {
	case .Newline, .End_Of_File, .Close_Square, .Close_Round, .Close_Curly:
		return true
	}
	return t.spaces >= 2 && !starts_line(p, p.at) && len(p.groups) > 0 && p.groups[len(p.groups) - 1] == .Block && p.one_line
}

// ---- calls ----

// The cursor is at the verb's first word. `nested` is a call that sits in an
// argument position without brackets: it takes exactly the arguments its verb
// needs and no connecting words, so where it ends is not in doubt.
@(private)
parse_call :: proc(p: ^Parser, info: Call_Info, used: int, nested: bool) -> ^Expr {
	first := cur(p)
	for _ in 0 ..< used {
		advance(p)
	}
	args := make([dynamic]^Expr, p.alloc)
	options := make([dynamic]Option_Use, p.alloc)
	if open := p.tokens[p.at]; open.kind == .Open_Round && open.spaces == 0 && info.max_args > 0 && skip_call_parentheses(p, first) {
		return new_expr(p, span_from(p, first.span), Error_Expr{})
	}
	commas := make([dynamic]Span, context.temp_allocator)
	for {
		t := cur(p)
		if call_ends_at(p, t) {
			break
		}
		if t.kind == .Name {
			word := text_of(p, t)
			if !nested {
				if _, is_option := option_arity(info, word, len(args)); is_option {
					break
				}
			}
			if is_stop_word(p, word) && !param_kind_is(info, len(args), .Name) && !misplaced_word(info, word, len(args), nested) {
				break
			}
		}
		if t.kind == .Comma {
			if len(p.groups) > 0 && p.groups[len(p.groups) - 1] == .Curly {
				break
			}
			append(&commas, t.span)
			advance(p)
			continue
		}
		if len(args) >= info.max_args {
			break
		}
		if is_binary_operator(t.kind) {
			// Where some shape is already complete, the arithmetic is on the result: `dist a b + 1`.
			if len(args) == 0 || nested || shape_takes(info, len(args)) {
				break
			}
			// Arithmetic where arguments are still due: `circle x + 1 2 3`.
			last := len(args) - 1
			chain := args[last]
			for is_binary_operator(cur(p).kind) {
				op := advance(p)
				rhs := parse_argument(p)
				chain = new_expr(p, span_join(chain.span, rhs.span), Binary{op = binary_op_of(op.kind), lhs = chain, rhs = rhs})
			}
			args[last] = chain
			append(&p.wraps, chain.span)
			continue
		}
		// A word where the verb takes a word (`caps round`, `joins miter`) is that word, even when it is also a verb or a keyword.
		if t.kind == .Name && param_kind_is(info, len(args), .Name) {
			advance(p)
			parts := make([]string, 1, p.alloc)
			parts[0] = text_of(p, t)
			append(&args, new_expr(p, t.span, Path{parts = parts}))
			if !nested {
				p.last_value = t.span
			}
			continue
		}
		if !is_argument_start(p, t) && !(t.kind == .Name && misplaced_word(info, text_of(p, t), len(args), nested)) {
			break
		}
		append(&args, parse_argument(p, expect_block = param_is_block(info, len(args)), expr_block = param_is_expr_block(info, len(args))))
		if !nested {
			p.last_value = args[len(args) - 1].span
		}
	}
	for !nested {
		t := cur(p)
		if t.kind != .Name || call_ends_at(p, t) {
			break
		}
		word := text_of(p, t)
		kinds, is_option := option_kinds(info, word, len(args))
		if !is_option {
			break
		}
		n := len(kinds)
		if slice.contains(registry.VALUES[:], word) && option_could_be_value(info, len(args)) {
			report(p, .Ambiguous_Word, t.span, word, line_with(p, t.span, fmt.tprintf("(%s)", word)))
		}
		advance(p)
		option_args := make([dynamic]^Expr, p.alloc)
		for len(option_args) < n {
			next := cur(p)
			if call_ends_at(p, next) {
				break
			}
			// A comma between the values of a word: one error for the call, as in the arguments.
			if next.kind == .Comma && !(len(p.groups) > 0 && p.groups[len(p.groups) - 1] == .Curly) {
				append(&commas, next.span)
				advance(p)
				continue
			}
			// A word where the word takes one (`cursor none`, `as center`) is that word, even
			// when it is also a verb or a keyword (`cursor hidden`).
			if kinds[len(option_args)] == .Name && next.kind == .Name {
				advance(p)
				parts := make([]string, 1, p.alloc)
				parts[0] = text_of(p, next)
				append(&option_args, new_expr(p, next.span, Path{parts = parts}))
				p.last_value = next.span
				continue
			}
			if !is_argument_start(p, next) {
				break
			}
			// `rect at p size 10 20`: `size` is a value in places, but here it starts the next word.
			// Straight after a word that has no value yet, a word that is free as a name is that
			// value (`play rain speed speed`, where `speed` is the sketch's own number), since a
			// word with nothing after it could only be a mistake.
			if next.kind == .Name {
				name := text_of(p, next)
				if _, starts_option := option_kinds(info, name, len(args)); starts_option && !(len(option_args) == 0 && (registry.is_free_as_parameter(name) || is_shadowed(p, name))) {
					break
				}
			}
			value := parse_argument(p, expr_block = kinds[len(option_args)] == .Expr_Block)
			// Arithmetic where values are still due: `at x + 1 100` needs brackets.
			if len(option_args) + 1 < n && is_binary_operator(cur(p).kind) {
				for is_binary_operator(cur(p).kind) {
					op := advance(p)
					rhs := parse_argument(p)
					value = new_expr(p, span_join(value.span, rhs.span), Binary{op = binary_op_of(op.kind), lhs = value, rhs = rhs})
				}
				append(&p.wraps, value.span)
			}
			append(&option_args, value)
			p.last_value = value.span
		}
		used := Option_Use{word = word, span = Span{t.span.file, t.span.start, p.last_end}, args = option_args[:]}
		if word == "fill" || word == "stroke" {
			used.with = parse_paint_words(p)
			used.span.end = p.last_end
		}
		append(&options, used)
	}
	if len(commas) > 0 {
		report(p, .Comma_In_Call, commas[0], "", line_without(p, commas[:]))
	}
	call := Call{name = info.name, verb = info.verb, taught = info.taught, args = args[:], options = options[:]}
	if !nested {
		p.last_call = info
	}
	return new_expr(p, span_from(p, first.span), call)
}

// The words of a paint (see `Option_Use.with`): after the value of a `fill` or `stroke`, an
// `as` belongs to the value (not the shape's origin, unless it is `corner`, which no paint
// has), and then so do the `size`, `at`, `in`, `angle` and `stops` that follow it. Whether
// the value is a color, a gradient or a picture is for the checker, which sends an
// `as center` after a plain color back to the shape.
@(private)
parse_paint_words :: proc(p: ^Parser) -> []Option_Use {
	words := make([dynamic]Option_Use, p.alloc)
	for {
		t := cur(p)
		if t.kind != .Name || call_ends_at(p, t) {
			break
		}
		word := text_of(p, t)
		n := 0
		switch word {
		case "as", "size", "in", "angle", "stops": n = 1
		case "at": n = 2
		case: return words[:]
		}
		if len(words) == 0 && word != "as" {
			break
		}
		if word == "as" {
			next := p.tokens[p.at + 1]
			if next.kind == .Name && text_of(p, next) == "corner" {
				break
			}
		}
		advance(p)
		args := make([dynamic]^Expr, p.alloc)
		for len(args) < n {
			next := cur(p)
			if call_ends_at(p, next) {
				break
			}
			if word == "as" || word == "in" {
				if next.kind != .Name {
					break
				}
				advance(p)
				parts := make([]string, 1, p.alloc)
				parts[0] = text_of(p, next)
				append(&args, new_expr(p, next.span, Path{parts = parts}))
				p.last_value = next.span
				continue
			}
			if !is_argument_start(p, next) {
				break
			}
			append(&args, parse_argument(p, plain = true))
			p.last_value = args[len(args) - 1].span
		}
		append(&words, Option_Use{word = word, span = Span{t.span.file, t.span.start, p.last_end}, args = args[:]})
	}
	return words[:]
}

// `circle(100, 100, 50)`: a verb is not called with round brackets.
// Says so, with the call written the right way, and steps over the brackets.
@(private)
skip_call_parentheses :: proc(p: ^Parser, verb: Token) -> bool {
	open := p.at
	depth := 0
	close := -1
	for i := open; i < len(p.tokens); i += 1 {
		#partial switch p.tokens[i].kind {
		case .Open_Round:
			depth += 1
		case .Close_Round:
			depth -= 1
			if depth == 0 {
				close = i
			}
		case .Newline, .End_Of_File:
			depth = -1
		}
		if close >= 0 || depth < 0 {
			break
		}
	}
	if close < 0 {
		// No closing bracket on this line: the bracket checks will say so.
		return false
	}
	inner := span_text(p.src, Span{verb.span.file, p.tokens[open].span.end, p.tokens[close].span.start})
	words, _ := strings.replace_all(inner, ",", " ", context.temp_allocator)
	fields := strings.fields(words, context.temp_allocator)
	whole := Span{verb.span.file, verb.span.start, p.tokens[close].span.end}
	fixed := fmt.aprintf("%s %s", text_of(p, verb), strings.join(fields, " ", context.temp_allocator), allocator = p.alloc)
	if labelled, ok := registry.write_with_labels(text_of(p, verb), fields); ok {
		fixed = strings.clone(labelled, p.alloc)
	}
	report(p, .Call_Parentheses, whole, fixed)
	for p.at <= close {
		advance(p)
	}
	return true
}

// Whether some shape of the verb takes exactly `count` arguments.
@(private)
shape_takes :: proc(info: Call_Info, count: int) -> bool {
	if info.verb == nil {
		return count == info.max_args
	}
	for shape in info.verb.shapes {
		if len(shape.params) == count {
			return true
		}
	}
	return false
}

// Whether a shape takes more arguments than have been given, so the word could
// still have been one of them.
@(private)
option_could_be_value :: proc(info: Call_Info, given: int) -> bool {
	if info.verb == nil || (registry.has_label_forms(info.verb.name) && given >= registry.label_lead(info.verb.name)) {
		return false
	}
	for shape in info.verb.shapes {
		if len(shape.params) > given {
			return true
		}
	}
	return false
}

// ---- arguments ----

// One item. With `plain`, a word is only ever a name, as inside a list.
@(private)
parse_argument :: proc(p: ^Parser, expect_block := false, plain := false, expr_block := false) -> ^Expr {
	t := cur(p)
	#partial switch t.kind {
	case .Number:
		advance(p)
		value, _ := strconv.parse_f64(text_of(p, t))
		return new_expr(p, t.span, Number_Lit{value = value})
	case .Text:
		advance(p)
		return parse_text_literal(p, t)
	case .Colour:
		advance(p)
		return new_expr(p, t.span, Colour_Lit{text = text_of(p, t)})
	case .Name:
		if !plain {
			if info, used, ok := find_callee(p); ok {
				return parse_nested_call(p, info, used)
			}
		}
		return parse_path(p)
	case .Open_Round:
		return parse_group(p)
	case .Open_Curly:
		return parse_vector_or_record(p)
	case .Open_Square:
		if expr_block {
			return parse_expr_block(p)
		}
		if expect_block {
			block := parse_block(p)
			return new_expr(p, block.span, Block_Lit{block = block})
		}
		return parse_list(p)
	case .Invalid:
		// The lexer has already said what is wrong with it.
		advance(p)
		return new_expr(p, t.span, Error_Expr{})
	case .Minus_Prefix:
		advance(p)
		operand := parse_argument(p, plain = plain)
		return new_expr(p, span_join(t.span, operand.span), Unary{op = .Negate, operand = operand})
	}
	// Nothing that can be an item: say so once, and step over it so parsing goes on.
	if t.kind != .Newline && t.kind != .End_Of_File {
		report(p, .Unexpected_Token, t.span, text_of(p, t), line_split_at(p, t.span))
		advance(p)
	}
	return new_expr(p, t.span, Error_Expr{})
}

@(private)
parse_nested_call :: proc(p: ^Parser, info: Call_Info, used: int) -> ^Expr {
	if info.max_args == 0 {
		return parse_call(p, info, used, true)
	}
	p.nest_depth += 1
	defer p.nest_depth -= 1
	start := cur(p).span
	e := parse_call(p, info, used, true)
	append(&p.wraps, e.span)
	if p.nest_depth >= 3 && !p.deep_shown {
		p.deep_shown = true
		report_deep(p, start, e.span, e.span)
	}
	return e
}

// The hint for brackets three deep: name `inner` on the line above and use the name in `whole`'s place. When `inner`
// reads `it` or `result` it belongs to a list block (`keep`, `collect`), where the line above knows neither, so the
// value to name is the round bracket that holds the block, written outside it.
@(private)
report_deep :: proc(p: ^Parser, anchor, inner, whole: Span) {
	text := text_of_span(p, inner)
	if len(p.block_marks) > 0 && mentions_block_name(text) {
		mark := p.block_marks[len(p.block_marks) - 1]
		if mark == 0 {
			return
		}
		open_i := p.round_opens[mark - 1]
		depth := 0
		for i := open_i; i < len(p.tokens); i += 1 {
			#partial switch p.tokens[i].kind {
			case .Open_Round:
				depth += 1
			case .Close_Round:
				depth -= 1
				if depth == 0 {
					outer := span_join(p.tokens[open_i].span, p.tokens[i].span)
					inside := Span{file = outer.file, start = p.tokens[open_i].span.end, end = p.tokens[i].span.start}
					named := fmt.aprintf("value = %s\n%s", strings.trim_space(text_of_span(p, inside)), line_with(p, outer, "value"), allocator = p.alloc)
					report(p, .Deep_Nesting, anchor, "", named)
					return
				}
			}
		}
		return
	}
	named := fmt.aprintf("value = %s\n%s", text, line_with(p, whole, "value"), allocator = p.alloc)
	report(p, .Deep_Nesting, anchor, "", named)
}

// Whether `text` uses `it` or `result` as a name of its own.
@(private)
mentions_block_name :: proc(text: string) -> bool {
	i := 0
	for i < len(text) {
		c := text[i]
		if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || (c >= '0' && c <= '9') {
			j := i
			for j < len(text) && ((text[j] >= 'a' && text[j] <= 'z') || (text[j] >= 'A' && text[j] <= 'Z') || text[j] == '_' || (text[j] >= '0' && text[j] <= '9')) {
				j += 1
			}
			word := text[i:j]
			if (word == "it" || word == "result") && (i == 0 || text[i - 1] != '.') {
				return true
			}
			i = j
		} else {
			i += 1
		}
	}
	return false
}

@(private)
parse_path :: proc(p: ^Parser) -> ^Expr {
	first := advance(p)
	parts := make([dynamic]string, p.alloc)
	append(&parts, text_of(p, first))
	for cur(p).kind == .Dot {
		dot := advance(p)
		t := cur(p)
		if t.kind != .Name {
			report(p, .Unexpected_Token, dot.span, ".", line_without(p, {dot.span}))
			break
		}
		append(&parts, text_of(p, advance(p)))
	}
	path := new_expr(p, span_from(p, first.span), Path{parts = parts[:]})
	// `colors[1]` is how other languages read an item; here it is `item 1 of colors`.
	if open := cur(p); open.kind == .Open_Square && open.spaces == 0 {
		depth, close := 0, -1
		for i := p.at; i < len(p.tokens); i += 1 {
			t := p.tokens[i]
			if t.kind == .Newline || t.kind == .End_Of_File {
				break
			}
			if t.kind == .Open_Square {
				depth += 1
			} else if t.kind == .Close_Square {
				depth -= 1
				if depth == 0 {
					close = i
					break
				}
			}
		}
		if close >= 0 {
			index := strings.trim_space(p.src.text[open.span.end:p.tokens[close].span.start])
			if index == "" {
				index = "1"
			} else if strings.contains_rune(index, ' ') {
				index = strings.concatenate({"(", index, ")"}, context.temp_allocator)
			}
			whole := Span{first.span.file, first.span.start, p.tokens[close].span.end}
			named := strings.join(parts[:], ".", context.temp_allocator)
			report(p, .Index_Brackets, whole, span_text(p.src, whole), line_with(p, whole, fmt.tprintf("(item %s of %s)", index, named)))
			p.at = close + 1
			p.last_end = p.tokens[close].span.end
		}
	}
	return path
}

@(private)
parse_group :: proc(p: ^Parser) -> ^Expr {
	append(&p.round_opens, p.at)
	defer pop(&p.round_opens)
	open := advance(p)
	append(&p.groups, Group_Kind.Round)
	defer pop(&p.groups)
	// Only brackets that hold a call of a verb count toward the hint: the grouping of arithmetic reads well as it is.
	holds_call := starts_with_verb(p)
	if holds_call {
		p.call_rounds += 1
	}
	defer if holds_call {
		p.call_rounds -= 1
	}
	rounds := p.call_rounds
	inner := parse_expression(p)
	if cur(p).kind == .Close_Round {
		advance(p)
	} else {
		report(p, .Missing_Close_Round, open.span, "", insertion(p, line_end_of(p, open.span), ")"))
	}
	group := new_expr(p, span_from(p, open.span), Group{inner = inner})
	if holds_call && rounds >= 3 && !p.deep_shown {
		p.deep_shown = true
		report_deep(p, open.span, inner.span, group.span)
	}
	return group
}

// The offset where the line holding `span` ends, for adding a closing bracket there.
@(private)
line_end_of :: proc(p: ^Parser, span: Span) -> int {
	pos := position_of(p.src, span.start)
	return p.src.line_starts[pos.line - 1] + len(strings.trim_right_space(line_text(p.src, pos.line)))
}

// The line with `text` put in at `offset`.
@(private)
insertion :: proc(p: ^Parser, offset: int, text: string) -> string {
	return line_with(p, Span{p.src.file, offset, offset}, text)
}

@(private)
parse_vector_or_record :: proc(p: ^Parser) -> ^Expr {
	open := advance(p)
	append(&p.groups, Group_Kind.Curly)
	defer pop(&p.groups)
	items := make([dynamic]^Expr, p.alloc)
	fields := make([dynamic]Field, p.alloc)
	mixed_at: Maybe(Span)
	for {
		t := cur(p)
		if t.kind == .Close_Curly {
			advance(p)
			break
		}
		if t.kind == .End_Of_File || is_closer(t.kind) || !is_argument_start(p, t) && t.kind != .Name && t.kind != .Minus_Prefix {
			report(p, .Missing_Close_Curly, open.span, "", insertion(p, line_end_of(p, open.span), " }"))
			break
		}
		is_field := t.kind == .Name && peek_at(p, 1).kind == .Colon
		if is_field {
			name := advance(p)
			advance(p) // the colon
			value := parse_expression(p)
			append(&fields, Field{name = text_of(p, name), span = name.span, value = value})
		} else {
			append(&items, parse_expression(p))
		}
		if len(items) > 0 && len(fields) > 0 && mixed_at == nil {
			mixed_at = t.span
		}
		next := cur(p)
		switch {
		case next.kind == .Comma:
			advance(p)
		case next.kind == .Close_Curly:
		case next.kind == .End_Of_File || is_closer(next.kind):
		case next.kind == .Name && peek_at(p, 1).kind == .Colon && starts_line(p, p.at):
			// A field on its own line: the line break separates it from the one before.
		case is_argument_start(p, next):
			report(p, .Missing_Comma, next.span, "", insertion(p, p.last_end, ","))
		}
	}
	if at, mixed := mixed_at.?; mixed {
		names := make([dynamic]Span, context.temp_allocator)
		for f in fields {
			append(&names, Span{f.span.file, f.span.start, f.value.span.start})
		}
		report(p, .Mixed_Braces, at, "", line_without(p, names[:]))
	}
	span := span_from(p, open.span)
	if len(fields) > 0 && len(items) == 0 {
		return new_expr(p, span, Record_Lit{fields = fields[:]})
	}
	return new_expr(p, span, Vector_Lit{items = items[:]})
}

// `[ it.life > 0 ]`: a block that holds one expression, for the list verbs (section
// 5.2). The tree keeps it as a block with one statement that is that expression.
@(private)
parse_expr_block :: proc(p: ^Parser) -> ^Expr {
	append(&p.block_marks, len(p.round_opens))
	defer pop(&p.block_marks)
	open := advance(p)
	append(&p.groups, Group_Kind.List)
	defer pop(&p.groups)
	value := parse_expression(p)
	if cur(p).kind == .Close_Square {
		advance(p)
	} else {
		report(p, .Missing_Close_Square, open.span, "A block ends with a closing square bracket.", insertion(p, line_end_of(p, open.span), " ]"))
	}
	span := span_from(p, open.span)
	stmts := make([]^Stmt, 1, p.alloc)
	stmts[0] = new_stmt(p, value.span, Expr_Stmt{expr = value})
	return new_expr(p, span, Block_Lit{block = Block{span = span, stmts = stmts}})
}

@(private)
parse_list :: proc(p: ^Parser) -> ^Expr {
	open := advance(p)
	append(&p.groups, Group_Kind.List)
	defer pop(&p.groups)
	items := make([dynamic]^Expr, p.alloc)
	commas := make([dynamic]Span, context.temp_allocator)
	for {
		t := cur(p)
		#partial switch t.kind {
		case .Close_Square:
			advance(p)
			if len(commas) > 0 {
				report(p, .List_Comma, commas[0], "", line_without(p, commas[:]))
			}
			return new_expr(p, span_from(p, open.span), List_Lit{items = items[:]})
		case .End_Of_File, .Close_Round, .Close_Curly:
			if len(commas) > 0 {
				report(p, .List_Comma, commas[0], "", line_without(p, commas[:]))
			}
			report(p, .Missing_Close_Square, open.span, "A list ends with a closing square bracket.", insertion(p, line_end_of(p, open.span), " ]"))
			return new_expr(p, span_from(p, open.span), List_Lit{items = items[:]})
		case .Comma:
			append(&commas, t.span)
			advance(p)
			continue
		}
		if t.kind == .Name {
			if call := call_without_brackets(p); call.end > call.start {
				report(p, .Call_In_List, call, text_of(p, t), line_with(p, call, strings.concatenate({"( ", text_of_span(p, call), " )"}, p.alloc)))
				p.at = call_end_token
				p.last_end = call.end
				continue
			}
		}
		append(&items, parse_argument(p, plain = true))
	}
}

// Set by `call_without_brackets`: the token just after the call it found.
@(private, thread_local)
call_end_token: int

// The span of a call written as an item of a list without round brackets (`resize pic size 10 10`),
// or an empty span when the item is not one. The call runs to the end of its line or its list.
@(private)
call_without_brackets :: proc(p: ^Parser) -> Span {
	info, used, ok := find_callee(p)
	if !ok {
		return {}
	}
	next := p.tokens[min(p.at + used, len(p.tokens) - 1)]
	takes_values := false
	if info.taught != nil {
		takes_values = len(info.taught.params) > 0 && is_argument_start(p, next)
	} else if info.verb != nil {
		for shape in info.verb.shapes {
			takes_values ||= len(shape.params) > 0 && is_argument_start(p, next)
		}
		if next.kind == .Name {
			_, is_option := option_arity(info, text_of(p, next), 0)
			takes_values ||= is_option
		}
	}
	if !takes_values {
		return {}
	}
	depth := 0
	i := p.at
	last := p.tokens[p.at]
	loop: for ; i < len(p.tokens); i += 1 {
		#partial switch p.tokens[i].kind {
		case .Open_Round, .Open_Curly, .Open_Square:
			depth += 1
		case .Close_Round, .Close_Curly:
			depth -= 1
		case .Close_Square:
			if depth == 0 {
				break loop
			}
			depth -= 1
		case .Newline:
			if depth == 0 {
				break loop
			}
		case .End_Of_File:
			break loop
		}
		last = p.tokens[i]
	}
	call_end_token = i
	return Span{p.src.file, p.tokens[p.at].span.start, last.span.end}
}

// ---- expressions ----

@(private)
parse_expression :: proc(p: ^Parser) -> ^Expr {
	return parse_or(p)
}

@(private)
parse_or :: proc(p: ^Parser) -> ^Expr {
	lhs := parse_and(p)
	for is_word(p, cur(p), "or") {
		advance(p)
		rhs := parse_and(p)
		lhs = new_expr(p, span_join(lhs.span, rhs.span), Binary{op = .Or, lhs = lhs, rhs = rhs})
	}
	return lhs
}

@(private)
parse_and :: proc(p: ^Parser) -> ^Expr {
	lhs := parse_comparison(p)
	for is_word(p, cur(p), "and") {
		advance(p)
		rhs := parse_comparison(p)
		lhs = new_expr(p, span_join(lhs.span, rhs.span), Binary{op = .And, lhs = lhs, rhs = rhs})
	}
	return lhs
}

@(private)
parse_comparison :: proc(p: ^Parser) -> ^Expr {
	lhs := parse_sum(p)
	for {
		t := cur(p)
		op: Binary_Op
		written_is := false // the word `is`, which `not` may follow, and not `==`
		#partial switch t.kind {
		case .Less:          op = .Less
		case .Less_Equal:    op = .Less_Equal
		case .Greater:       op = .Greater
		case .Greater_Equal: op = .Greater_Equal
		case .Habit_Is:      op = .Is
		case .Habit_Is_Not:  op = .Is_Not
		case .Name:
			if !is_word(p, t, "is") {
				return lhs
			}
			op = .Is
			written_is = true
		case:
			return lhs
		}
		advance(p)
		if written_is && is_word(p, cur(p), "not") {
			advance(p)
			op = .Is_Not
		}
		rhs := parse_sum(p)
		lhs = new_expr(p, span_join(lhs.span, rhs.span), Binary{op = op, lhs = lhs, rhs = rhs})
	}
}

@(private)
parse_sum :: proc(p: ^Parser) -> ^Expr {
	lhs := parse_product(p)
	for {
		t := cur(p)
		#partial switch t.kind {
		case .Plus, .Minus:
			advance(p)
			rhs := parse_product(p)
			lhs = new_expr(p, span_join(lhs.span, rhs.span), Binary{op = binary_op_of(t.kind), lhs = lhs, rhs = rhs})
		case .Minus_Prefix:
			// `x -10`: two values side by side. Read it as a subtraction to go on.
			advance(p)
			rhs := parse_product(p)
			bad := Span{t.span.file, t.span.start, rhs.span.end}
			fixed := fmt.aprintf("%s - %s", text_of_span(p, lhs.span), text_of_span(p, Span{t.span.file, t.span.end, rhs.span.end}), allocator = p.alloc)
			report(p, .Sign_Instead_Of_Minus, bad, text_of_span(p, bad), fixed)
			lhs = new_expr(p, span_join(lhs.span, rhs.span), Binary{op = .Subtract, lhs = lhs, rhs = rhs})
		case:
			return lhs
		}
	}
}

@(private)
parse_product :: proc(p: ^Parser) -> ^Expr {
	lhs := parse_power(p)
	for {
		t := cur(p)
		#partial switch t.kind {
		case .Star, .Slash, .Percent:
			advance(p)
			rhs := parse_power(p)
			lhs = new_expr(p, span_join(lhs.span, rhs.span), Binary{op = binary_op_of(t.kind), lhs = lhs, rhs = rhs})
		case:
			return lhs
		}
	}
}

// `a ^ b`: the power, which binds tighter than a product and groups to the right, so `2 ^ 3 ^ 2` is
// `2 ^ (3 ^ 2)`; a sign in front is taken after it, as in mathematics, so `-2 ^ 2` is -4.
@(private)
parse_power :: proc(p: ^Parser) -> ^Expr {
	lhs := parse_unary(p)
	if cur(p).kind == .Caret {
		t := cur(p)
		advance(p)
		rhs := parse_power(p)
		return new_expr(p, span_join(lhs.span, rhs.span), Binary{op = binary_op_of(t.kind), lhs = lhs, rhs = rhs})
	}
	return lhs
}

@(private)
parse_unary :: proc(p: ^Parser) -> ^Expr {
	t := cur(p)
	if t.kind == .Minus_Prefix {
		advance(p)
		operand := parse_power(p)
		return new_expr(p, span_join(t.span, operand.span), Unary{op = .Negate, operand = operand})
	}
	if is_word(p, t, "not") {
		advance(p)
		operand := parse_unary(p)
		return new_expr(p, span_join(t.span, operand.span), Unary{op = .Not, operand = operand})
	}
	if info, used, ok := find_callee(p); ok {
		return parse_call(p, info, used, false)
	}
	return parse_argument(p)
}

@(private)
text_of_span :: proc(p: ^Parser, span: Span) -> string {
	return span_text(p.src, span)
}

// The line that holds `span`, with `replacement` put where the span was.
@(private)
line_with :: proc(p: ^Parser, span: Span, replacement: string) -> string {
	pos := position_of(p.src, span.start)
	line := line_text(p.src, pos.line)
	start := span.start - p.src.line_starts[pos.line - 1]
	end := clamp(span.end - p.src.line_starts[pos.line - 1], start, len(line))
	return strings.trim_space(fmt.aprintf("%s%s%s", line[:start], replacement, line[end:], allocator = p.alloc))
}

// The line that holds the first span with every span taken out of it (the others
// must be on the same line).
@(private)
line_without :: proc(p: ^Parser, spans: []Span) -> string {
	if len(spans) == 0 {
		return ""
	}
	pos := position_of(p.src, spans[0].start)
	line_start := p.src.line_starts[pos.line - 1]
	line := line_text(p.src, pos.line)
	b := strings.builder_make(p.alloc)
	at := 0
	for span in spans {
		start := clamp(span.start - line_start, at, len(line))
		strings.write_string(&b, line[at:start])
		at = clamp(span.end - line_start, start, len(line))
		// Taking out a word between two spaces takes one of the spaces with it.
		if start > 0 && at < len(line) && line[start - 1] == ' ' && line[at] == ' ' {
			at += 1
		}
	}
	strings.write_string(&b, line[at:])
	return strings.trim_space(strings.to_string(b))
}

// The line that holds `at`, cut in two there: what comes before, and what comes
// from it on. For showing a statement put on its own line.
@(private)
line_split_at :: proc(p: ^Parser, at: Span) -> string {
	pos := position_of(p.src, at.start)
	line := line_text(p.src, pos.line)
	cut := clamp(at.start - p.src.line_starts[pos.line - 1], 0, len(line))
	return fmt.aprintf("%s\n%s", strings.trim_space(line[:cut]), strings.trim_space(line[cut:]), allocator = p.alloc)
}

// Lines `first` to `last` of the sketch, as an example. A long stretch keeps its
// first three and last three lines.
@(private)
lines_between :: proc(p: ^Parser, first, last: int) -> string {
	lines := make([dynamic]string, context.temp_allocator)
	for n in first ..= min(last, len(p.src.line_starts)) {
		append(&lines, line_text(p.src, n))
	}
	for len(lines) > 1 && strings.trim_space(lines[len(lines) - 1]) == "" {
		pop(&lines)
	}
	if len(lines) > 8 {
		kept := make([dynamic]string, context.temp_allocator)
		append(&kept, ..lines[:3])
		append(&kept, "  ...")
		append(&kept, ..lines[len(lines) - 3:])
		return strings.join(kept[:], "\n", p.alloc)
	}
	return strings.join(lines[:], "\n", p.alloc)
}

// Reports the calls of a statement that need round brackets as one error, with the
// line as it should be written.
@(private)
flush_wraps :: proc(p: ^Parser, mark: int) {
	if len(p.wraps) <= mark {
		return
	}
	first := p.wraps[mark]
	pos := position_of(p.src, first.start)
	line_start := p.src.line_starts[pos.line - 1]
	line := line_text(p.src, pos.line)
	Insert :: struct {
		at:    int,
		order: int, // a closing bracket goes before an opening one at the same place
		text:  string,
	}
	inserts := make([dynamic]Insert, context.temp_allocator)
	for span in p.wraps[mark:] {
		if position_of(p.src, span.start).line != pos.line {
			continue
		}
		append(&inserts, Insert{span.start - line_start, 1, "("}, Insert{clamp(span.end - line_start, 0, len(line)), 0, ")"})
	}
	slice.sort_by(inserts[:], proc(a, b: Insert) -> bool {
		return a.at != b.at ? a.at < b.at : a.order < b.order
	})
	b := strings.builder_make(p.alloc)
	next := 0
	for i in 0 ..= len(line) {
		for next < len(inserts) && inserts[next].at == i {
			strings.write_string(&b, inserts[next].text)
			next += 1
		}
		if i < len(line) {
			strings.write_byte(&b, line[i])
		}
	}
	resize(&p.wraps, mark)
	report(p, .Needs_Brackets, first, text_of_span(p, first), strings.trim_space(strings.to_string(b)))
}

// A text literal: plain text, or text with holes, which are expressions in curly brackets. Each hole
// is lexed and parsed on its own from where it stands in the file, so its errors point at the
// right place in the line.
@(private)
parse_text_literal :: proc(p: ^Parser, t: Token) -> ^Expr {
	text := text_of(p, t)
	closed := len(text) >= 2 && text[len(text) - 1] == '"' && !ends_in_escaped_quote(text)
	body_end := len(text) - 1 if closed else len(text)
	if !has_hole(text[:body_end]) {
		return new_expr(p, t.span, Text_Lit{value = unescape(text, p.alloc)})
	}
	parts := make([dynamic]Text_Part, p.alloc)
	literal_start := 1
	i := 1
	for i < body_end {
		switch text[i] {
		case '\\':
			i += 2
			continue
		case '{':
			close := hole_end(text[:body_end], i)
			if close < 0 {
				// the lexer said so already
				return new_expr(p, t.span, Error_Expr{})
			}
			if i > literal_start {
				append(&parts, Text_Part{literal = unescape(text[literal_start:i], p.alloc)})
			}
			base := t.span.start
			append(&parts, Text_Part{expr = parse_hole(p, base + i + 1, base + close, Span{t.span.file, base + i, base + close + 1})})
			i = close + 1
			literal_start = i
			continue
		}
		i += 1
	}
	if body_end > literal_start {
		append(&parts, Text_Part{literal = unescape(text[literal_start:body_end], p.alloc)})
	}
	return new_expr(p, t.span, Text_Interp{parts = parts[:]})
}

// Whether text (without its quotes) has a hole: a curly bracket no backslash escapes.
@(private)
has_hole :: proc(body: string) -> bool {
	for i := 1; i < len(body); i += 1 {
		switch body[i] {
		case '\\':
			i += 1
		case '{':
			return true
		}
	}
	return false
}

// The expression between the curly brackets of a hole, from offset `from` to `to` of the file.
@(private)
parse_hole :: proc(p: ^Parser, from, to: int, hole: Span) -> ^Expr {
	l := Lexer{src = p.src, text = p.src.text[:to], at = from, line_empty = false}
	l.tokens = make([dynamic]Token, p.alloc)
	l.comments = make([dynamic]Comment, p.alloc)
	l.problems = make([dynamic]Lex_Problem, p.alloc)
	for l.at < to {
		lex_one(&l)
	}
	if len(l.tokens) == 0 {
		report(p, .Empty_Hole, hole, "", line_with(p, hole, "{score}"))
		return new_expr(p, hole, Error_Expr{})
	}
	append(&l.tokens, Token{kind = .End_Of_File, span = Span{p.src.file, to, to}})
	sub := Parser{
		src    = p.src,
		tokens = l.tokens[:],
		verbs  = p.verbs,
		taught = p.taught,
		alloc  = p.alloc,
		diags  = make([dynamic]Diagnostic, p.alloc),
		groups = make([dynamic]Group_Kind, p.alloc),
		wraps  = make([dynamic]Span, p.alloc),
		round_opens = make([dynamic]int, p.alloc),
		block_marks = make([dynamic]int, p.alloc),
		shadowed = p.shadowed,
		taken    = p.taken,
		untaught = p.untaught,
	}
	report_lexer_problems(&sub, Lexed{tokens = l.tokens[:], comments = l.comments[:], problems = l.problems[:]})
	e := parse_expression(&sub)
	if rest := cur(&sub); rest.kind != .End_Of_File {
		extra := text_of_span(&sub, Span{p.src.file, rest.span.start, to})
		first := text_of_span(&sub, e.span)
		two := fmt.aprintf("{{%s}} {{%s}}", first, extra, allocator = p.alloc)
		report(&sub, .Hole_Extra, Span{p.src.file, rest.span.start, to}, extra, first, line_with(p, hole, two))
	}
	append(&p.diags, ..sub.diags[:])
	return e
}

// Whether the word at the cursor is a verb of the language or one the sketch teaches, so a bracket that opens here holds a
// call. It looks only, and says nothing.
@(private)
starts_with_verb :: proc(p: ^Parser) -> bool {
	if cur(p).kind != .Name {
		return false
	}
	word := text_of(p, cur(p))
	if _, is_verb := registry.find_in(p.verbs, word); is_verb {
		return true
	}
	for &t in p.taught {
		if t.name == word {
			return true
		}
	}
	return false
}
