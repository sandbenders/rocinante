// SPDX-License-Identifier: 0BSD
package ui

import "core:testing"

import imgui "../../vendor/imgui"
import "../gfx"

@(test)
test_the_accent_colors_what_is_pressed_set_and_ticked_and_keeps_their_transparency :: proc(t: ^testing.T) {
	s := create(gfx.INTER_REGULAR)
	defer destroy(s)
	use(s)
	text_before := imgui.get_style().colors[imgui.Col_Text]
	button_alpha := imgui.get_style().colors[imgui.Col_Button].w
	set_accent(s, {255, 0, 0})
	colors := imgui.get_style().colors
	testing.expect_value(t, colors[imgui.Col_Button].xyz, [3]f32{1, 0, 0})
	testing.expect_value(t, colors[imgui.Col_Button].w, button_alpha)
	testing.expect_value(t, colors[imgui.Col_CheckMark].xyz, [3]f32{1, 0, 0})
	testing.expect_value(t, colors[imgui.Col_SliderGrab].xyz, [3]f32{1, 0, 0})
	testing.expect(t, colors[imgui.Col_ButtonHovered].y > 0.1 && colors[imgui.Col_ButtonHovered].x == 1, "lighter under the pointer")
	testing.expect(t, colors[imgui.Col_ButtonActive].x < 1 && colors[imgui.Col_ButtonActive].x > 0.7, "darker while held")
	testing.expect_value(t, colors[imgui.Col_Text], text_before) // the text is not the accent
	// a change of theme keeps it
	set_theme(s, .Light)
	testing.expect_value(t, imgui.get_style().colors[imgui.Col_Button].xyz, [3]f32{1, 0, 0})
	// asked again with the same color, nothing is made again; another color replaces it
	set_accent(s, {255, 0, 0})
	set_accent(s, {0, 0, 255})
	testing.expect_value(t, imgui.get_style().colors[imgui.Col_Button].xyz, [3]f32{0, 0, 1})
}

@(test)
test_the_text_size_is_kept_between_its_limits_and_the_room_grows_with_it :: proc(t: ^testing.T) {
	s := create(gfx.INTER_REGULAR)
	defer destroy(s)
	use(s)
	testing.expect_value(t, imgui.get_style().font_size_base, f32(BASE_FONT_SIZE))
	testing.expect_value(t, imgui.get_style().window_padding, [2]f32{12, 10})
	set_text_size(s, 30)
	testing.expect_value(t, imgui.get_style().font_size_base, f32(30))
	testing.expect_value(t, imgui.get_style().window_padding, [2]f32{24, 20}) // twice the size, twice the room
	set_text_size(s, 1000)
	testing.expect_value(t, s.text_size, f32(MAX_TEXT_SIZE))
	set_text_size(s, 2)
	testing.expect_value(t, s.text_size, f32(MIN_TEXT_SIZE))
	set_text_size(s, 0) // the size they start with
	testing.expect_value(t, imgui.get_style().font_size_base, f32(BASE_FONT_SIZE))
	testing.expect_value(t, imgui.get_style().frame_padding, [2]f32{10, 6})
	set_text_size(s, -5) // a negative size is the start size too
	testing.expect_value(t, s.text_size, f32(0))
	// the accent survives a change of size
	set_accent(s, {0, 255, 0})
	set_text_size(s, 20)
	testing.expect_value(t, imgui.get_style().colors[imgui.Col_Button].xyz, [3]f32{0, 1, 0})
}

@(test)
test_a_font_is_added_once_chosen_again_for_free_and_given_up_for_the_built_in_one :: proc(t: ^testing.T) {
	s := create(gfx.INTER_REGULAR)
	defer destroy(s)
	use(s)
	testing.expect(t, s.current == s.inter)
	set_font(s, "Bold", gfx.INTER_BOLD)
	testing.expect(t, s.current != s.inter && s.current != nil)
	testing.expect_value(t, s.font_name, "Bold")
	testing.expect(t, imgui.get_io().font_default == s.current, "the widgets draw with it")
	bold := s.current
	set_font(s, "Bold", gfx.INTER_BOLD) // asked every frame: nothing more is added
	testing.expect_value(t, len(s.fonts_made), 1)
	set_font(s, "") // back to the built-in font
	testing.expect(t, s.current == s.inter)
	testing.expect_value(t, s.font_name, "")
	set_font(s, "Bold", gfx.INTER_BOLD) // the font it added before is used again
	testing.expect(t, s.current == bold)
	testing.expect_value(t, len(s.fonts_made), 1)
	set_font(s, "Nothing", nil) // a name with no file is the built-in font
	testing.expect(t, s.current == s.inter)
}

@(test)
test_a_font_chosen_after_other_scripts_were_needed_gets_their_fonts_too :: proc(t: ^testing.T) {
	s := create(gfx.INTER_REGULAR)
	defer destroy(s)
	use(s)
	see_text(s, "ascii only")
	testing.expect(t, !s.fallbacks_added)
	set_font(s, "Bold", gfx.INTER_BOLD)
	testing.expect(t, !s.fallbacks_in[s.current], "nothing asked for them yet")
	see_text(s, "日本語")
	testing.expect(t, s.fallbacks_in[s.current], "the font in use has them")
	set_font(s, "")
	testing.expect(t, s.fallbacks_in[s.inter], "and the built-in one, which was asked for them as it came back")
	set_font(s, "Other", gfx.INTER_REGULAR)
	testing.expect(t, s.fallbacks_in[s.current], "a font chosen afterwards gets them as it is chosen")
}
