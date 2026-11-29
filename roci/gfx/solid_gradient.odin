// SPDX-License-Identifier: 0BSD
//
// A gradient as the fill of a 3D solid. Every solid has texture coordinates that cover a picture (its height is the picture's
// height, the top of the solid the first row), so a gradient is painted on a solid as a picture: a thin one of the gradient's colors,
// the first at the bottom of the solid and the last at its top, lit like any other color. One picture is made for each gradient the
// sketch uses and kept, so a sketch that fills a hundred spheres with one gradient makes one picture.
package gfx


// How many rows the picture has: the gradient's colors at this many places along the height. The picture is as wide as it is high:
// one only two pixels wide gave a top face (seen almost edge on, so read from the small copies of the picture) colors that depended on
// what the graphics system had drawn before, and a square one does not.
SOLID_GRADIENT_ROWS :: 256

// How many gradient pictures are kept before the ones not used for a while are let go, and how long a frame count not used is a while.
SOLID_GRADIENTS_KEPT :: 24
SOLID_GRADIENT_STALE_FRAMES :: 120

@(private)
Solid_Gradient :: struct {
	gradient: Gradient,
	picture:  Image_Id,
	used:     u64, // `images_clock` when it was last asked for
}

@(thread_local) @(private) solid_gradients: [dynamic]Solid_Gradient
@(thread_local) @(private) solid_gradients_epoch: int

// The picture a gradient paints a solid with: made the first time, then found. False when the store of pictures is full.
solid_gradient_picture :: proc(g: Gradient) -> (Image_Id, bool) {
	if g.count == 0 {
		return 0, false
	}
	// the store was emptied (a sketch reloaded, a test ended): what was kept names nothing now
	if solid_gradients_epoch != image_epoch {
		clear(&solid_gradients)
		solid_gradients_epoch = image_epoch
	}
	for &kept in solid_gradients {
		if gradient_same(kept.gradient, g) && image_data(kept.picture) != nil {
			kept.used = images_clock
			image_touch(kept.picture)
			return kept.picture, true
		}
	}
	solid_gradients_trim()
	pixels := make([]u8, SOLID_GRADIENT_ROWS * SOLID_GRADIENT_ROWS * 4, context.temp_allocator)
	for row in 0 ..< SOLID_GRADIENT_ROWS {
		// row 0 is the top of the solid, which is the last color; the bottom row is the first
		percent := (1 - f32(row) / f32(SOLID_GRADIENT_ROWS - 1)) * 100
		colour := gradient_colour_at(g, percent)
		for column in 0 ..< SOLID_GRADIENT_ROWS {
			at := (row * SOLID_GRADIENT_ROWS + column) * 4
			for k in 0 ..< 4 {
				pixels[at + k] = u8(clamp(colour[k] + 0.5, 0, 255))
			}
		}
	}
	id, made := image_add_pixels(SOLID_GRADIENT_ROWS, SOLID_GRADIENT_ROWS, pixels)
	if !made {
		return 0, false
	}
	append(&solid_gradients, Solid_Gradient{gradient = g, picture = id, used = images_clock})
	return id, true
}

// Lets go of the pictures nobody has asked for lately when there are many, so a gradient that changes every frame does not fill the
// store of pictures.
@(private)
solid_gradients_trim :: proc() {
	if len(solid_gradients) < SOLID_GRADIENTS_KEPT {
		return
	}
	kept := 0
	for entry in solid_gradients {
		if images_clock - entry.used > SOLID_GRADIENT_STALE_FRAMES {
			image_release(entry.picture)
			continue
		}
		solid_gradients[kept] = entry
		kept += 1
	}
	resize(&solid_gradients, kept)
}

// How many gradient pictures are kept, for tests.
solid_gradient_pictures_kept :: proc() -> int {
	return len(solid_gradients)
}
