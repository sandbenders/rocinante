// SPDX-License-Identifier: 0BSD
//
// An SVG drawing as a solid: each filled shape of the drawing pushed back into the scene by a depth, as the lettering of a sign is. The shapes
// are the fills of `svg_read` (even-odd by nesting, so a hole in a shape is a hole in the solid), each in its own color: the front face and
// the back are the shape cut into triangles, and the sides are a wall along every contour. The drawing's top left is at the point given
// and it lies in the plane of z = 0, its depth half in front of that plane and half behind. Strokes, gradients (the first color is used),
// opacities, clips, masks and the rest are left out, as `svg` leaves some of them out too.
package gfx

import "../geom"
import "../maths"
import "core:hash"
import "core:math"

// A hash of what a solid made of this drawing, here, this big and this deep would be, which says whether it is the one made before.
svg_solid_hash :: proc(d: ^Svg_Drawing, at, size: [2]f64, depth: f64) -> i64 {
	h := hash.fnv64a(([^]u8)(&d.width)[:size_of(f32)])
	numbers := [5]f64{at.x, at.y, size.x, size.y, depth}
	h = hash.fnv64a(([^]u8)(&numbers)[:size_of(numbers)], h)
	for item in d.items {
		if !item.fill_on {
			continue
		}
		colour := item.fill
		h = hash.fnv64a(([^]u8)(&colour)[:size_of(maths.Colour)], h)
		for contour in item.fill_contours {
			if len(contour.points) > 0 {
				h = hash.fnv64a(([^]u8)(raw_data(contour.points))[:len(contour.points) * size_of([2]f32)], h)
			}
		}
	}
	return i64(h)
}

// The data of a model made of the drawing `d` pushed back by `depth`, its top left at `at`, stretched from its own size to `size`.
// Nothing when no shape of it can be filled, or the depth is not above 0.
svg_solid_data :: proc(d: ^Svg_Drawing, at, size: [2]f64, depth: f64) -> (data: Model_Data, ok: bool) {
	if !(depth > 0) || math.is_inf(depth) || d == nil || d.width <= 0 || d.height <= 0 {
		return {}, false
	}
	sx, sy := size.x / f64(d.width), size.y / f64(d.height)
	if !(sx > 0) || !(sy > 0) || math.is_inf(sx) || math.is_inf(sy) {
		return {}, false
	}
	front, back := depth / 2, -depth / 2
	// a shape drawn later is a little nearer, in front and behind, than the one before, so where two overlap the later is the one seen
	// and the two faces do not flicker against each other
	// (a hundredth of the depth, and never more in all than a quarter of it however many shapes there are)
	shapes := 0
	for item in d.items {
		if item.fill_on && item.fill[3] > 0 && len(item.fill_contours) > 0 {
			shapes += 1
		}
	}
	layer := min(depth / 100, depth * 0.25 / f64(max(shapes, 1)))
	drawn := 0
	low, high := [3]f32{max(f32), max(f32), max(f32)}, [3]f32{min(f32), min(f32), min(f32)}
	vertex :: proc(data: ^Model_Data, low, high: ^[3]f32, p: [3]f32, n: [3]f32, colour: [4]u8) -> u32 {
		append(&data.vertices, Vertex3{position = p, normal = n, colour = colour})
		low^ = {min(low.x, p.x), min(low.y, p.y), min(low.z, p.z)}
		high^ = {max(high.x, p.x), max(high.y, p.y), max(high.z, p.z)}
		return u32(len(data.vertices) - 1)
	}
	for item in d.items {
		if !item.fill_on || item.fill[3] <= 0 || len(item.fill_contours) == 0 {
			continue
		}
		paint := [4]u8{u8(clamp(item.fill[0] + 0.5, 0, 255)), u8(clamp(item.fill[1] + 0.5, 0, 255)), u8(clamp(item.fill[2] + 0.5, 0, 255)), 255}
		// the contours in the placed, stretched units, with a corner repeated at the end taken off
		contours := make([dynamic][]geom.Point, context.temp_allocator)
		for contour in item.fill_contours {
			points := make([dynamic]geom.Point, 0, len(contour.points), context.temp_allocator)
			for p in contour.points {
				append(&points, geom.Point{at.x + f64(p.x) * sx, at.y + f64(p.y) * sy})
			}
			if len(points) > 1 && points[0] == points[len(points) - 1] {
				resize(&points, len(points) - 1)
			}
			if len(points) >= 3 {
				append(&contours, points[:])
			}
		}
		if len(contours) == 0 {
			continue
		}
		z_front, z_back := front + f64(drawn) * layer, back - f64(drawn) * layer
		drawn += 1
		// the faces: the shape cut into triangles, in front and behind
		tri: geom.Triangulation
		triangles := geom.triangulate(contours[:], &tri)
		if triangles > 0 {
			front_first := u32(len(data.vertices))
			for p in tri.points {
				vertex(&data, &low, &high, {f32(p.x), f32(p.y), f32(z_front)}, {0, 0, 1}, paint)
			}
			back_first := u32(len(data.vertices))
			for p in tri.points {
				vertex(&data, &low, &high, {f32(p.x), f32(p.y), f32(z_back)}, {0, 0, -1}, paint)
			}
			for i := 0; i + 2 < len(tri.indices); i += 3 {
				append(&data.indices, front_first + tri.indices[i], front_first + tri.indices[i + 1], front_first + tri.indices[i + 2])
				// the back faces the other way
				append(&data.indices, back_first + tri.indices[i], back_first + tri.indices[i + 2], back_first + tri.indices[i + 1])
			}
		}
		geom.triangulation_destroy(&tri)
		// the walls: along every edge of every contour, facing away from what is filled. A contour with an even number of contours
		// round it is an outside, whose wall faces away from its middle; one with an odd number is a hole, whose wall faces into it.
		for contour, i in contours {
			round := 0
			for other, j in contours {
				if i != j && geom.point_in_polygon(contour[0], other) {
					round += 1
				}
			}
			// shoelace: with y down the screen, a positive sum winds one way and a negative the other
			winding := geom.signed_area(contour)
			faces_right := (winding > 0) == (round % 2 == 0)
			for k in 0 ..< len(contour) {
				a, b := contour[k], contour[(k + 1) % len(contour)]
				dx, dy := b.x - a.x, b.y - a.y
				length := math.sqrt(dx * dx + dy * dy)
				if !(length > 0) {
					continue
				}
				nx, ny := dy / length, -dx / length
				if !faces_right {
					nx, ny = -nx, -ny
				}
				n := [3]f32{f32(nx), f32(ny), 0}
				first := u32(len(data.vertices))
				vertex(&data, &low, &high, {f32(a.x), f32(a.y), f32(z_front)}, n, paint)
				vertex(&data, &low, &high, {f32(b.x), f32(b.y), f32(z_front)}, n, paint)
				vertex(&data, &low, &high, {f32(b.x), f32(b.y), f32(z_back)}, n, paint)
				vertex(&data, &low, &high, {f32(a.x), f32(a.y), f32(z_back)}, n, paint)
				append(&data.indices, first, first + 1, first + 2, first, first + 2, first + 3)
			}
		}
	}
	if len(data.indices) == 0 {
		model_data_destroy(&data)
		return {}, false
	}
	part := model_part_default()
	part.index_count = u32(len(data.indices))
	part.metallic = 0
	part.roughness = 0.6
	append(&data.parts, part)
	data.low, data.high = low, high
	return data, true
}

// Keeps the solid of a drawing under `key` and gives its number, or 0 when there is none to make. The same key with the same solid gives
// the same number without making anything, so a drawing set every frame is sent to the graphics card once.
svg_solid_keep :: proc(key: string, d: ^Svg_Drawing, at, size: [2]f64, depth: f64) -> Model_Id {
	stamp := svg_solid_hash(d, at, size, depth)
	if id, found := model_find(key, stamp); found {
		return id
	}
	data, ok := svg_solid_data(d, at, size, depth)
	if !ok {
		return 0
	}
	return model_add(key, stamp, data)
}
