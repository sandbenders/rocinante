// SPDX-License-Identifier: 0BSD
//
// Draws a frame's batches through SDL's GPU API (Vulkan, Metal or Direct3D 12).
// The command list, the batcher and the mesh builder know nothing of the GPU;
// this file is the only part of package gfx that does. It is checked by hand and
// by the golden images (tests/golden), not by `ci`, which has no GPU.
//
// Two pipelines draw a frame: the shapes pipeline (one instanced quad per shape,
// the shape worked out from a signed distance, shaders/shapes.hlsl) and the mesh
// pipeline (triangles made by package geom, shaders/mesh.hlsl). Both draw into a
// multisampled target that is resolved onto the window's texture, which smooths
// the edges of meshes; where the computer cannot multisample, the frame is drawn
// without.
//
// Pipelines are made the first time they are needed, for the format of the
// target being drawn to, and a pipeline that cannot be made is reported once and
// not retried every frame, so a broken shader never takes the window down.
package gfx

import "core:math"
import "core:mem"
import "core:strings"
import sdl "vendor:sdl3"

// The shaders, compiled from shaders/*.hlsl by shaders/compile.sh (and
// compile-dxil.sh for Windows). The DXIL files are made on a Windows computer;
// until they are committed, Direct3D 12 reports that plainly.
SHAPES_VERT_SPV :: #load("../../shaders/compiled/shapes.vert.spv")
SHAPES_FRAG_SPV :: #load("../../shaders/compiled/shapes.frag.spv")
SHAPES_VERT_MSL :: #load("../../shaders/compiled/shapes.vert.msl")
SHAPES_FRAG_MSL :: #load("../../shaders/compiled/shapes.frag.msl")
SCENE3_VERT_SPV :: #load("../../shaders/compiled/scene3.vert.spv")
SCENE3_FRAG_SPV :: #load("../../shaders/compiled/scene3.frag.spv")
SCENE3_VERT_MSL :: #load("../../shaders/compiled/scene3.vert.msl")
SCENE3_FRAG_MSL :: #load("../../shaders/compiled/scene3.frag.msl")
// Like the typeset shader, the 3D shader has its own DXIL guard: until compile-dxil.sh has made it on Windows, 3D is the only thing Direct3D 12 cannot draw.
when #exists("../../shaders/compiled/scene3.vert.dxil") && #exists("../../shaders/compiled/scene3.frag.dxil") {
	SCENE3_VERT_DXIL :: #load("../../shaders/compiled/scene3.vert.dxil")
	SCENE3_FRAG_DXIL :: #load("../../shaders/compiled/scene3.frag.dxil")
} else {
	SCENE3_VERT_DXIL :: []byte{}
	SCENE3_FRAG_DXIL :: []byte{}
}
SHADOW3_VERT_SPV :: #load("../../shaders/compiled/shadow3.vert.spv")
SHADOW3_FRAG_SPV :: #load("../../shaders/compiled/shadow3.frag.spv")
SHADOW3_VERT_MSL :: #load("../../shaders/compiled/shadow3.vert.msl")
SHADOW3_FRAG_MSL :: #load("../../shaders/compiled/shadow3.frag.msl")
when #exists("../../shaders/compiled/shadow3.vert.dxil") && #exists("../../shaders/compiled/shadow3.frag.dxil") {
	SHADOW3_VERT_DXIL :: #load("../../shaders/compiled/shadow3.vert.dxil")
	SHADOW3_FRAG_DXIL :: #load("../../shaders/compiled/shadow3.frag.dxil")
} else {
	SHADOW3_VERT_DXIL :: []byte{}
	SHADOW3_FRAG_DXIL :: []byte{}
}
MESH_VERT_SPV :: #load("../../shaders/compiled/mesh.vert.spv")
MESH_FRAG_SPV :: #load("../../shaders/compiled/mesh.frag.spv")
MESH_VERT_MSL :: #load("../../shaders/compiled/mesh.vert.msl")
MESH_FRAG_MSL :: #load("../../shaders/compiled/mesh.frag.msl")
TEXT_VERT_SPV :: #load("../../shaders/compiled/text.vert.spv")
TEXT_FRAG_SPV :: #load("../../shaders/compiled/text.frag.spv")
TEXT_VERT_MSL :: #load("../../shaders/compiled/text.vert.msl")
TEXT_FRAG_MSL :: #load("../../shaders/compiled/text.frag.msl")
TYPESET_VERT_SPV :: #load("../../shaders/compiled/typeset.vert.spv")
TYPESET_FRAG_SPV :: #load("../../shaders/compiled/typeset.frag.spv")
TYPESET_VERT_MSL :: #load("../../shaders/compiled/typeset.vert.msl")
TYPESET_FRAG_MSL :: #load("../../shaders/compiled/typeset.frag.msl")
// The typeset shader has its own DXIL guard: until compile-dxil.sh has made it on Windows, text is the only thing Direct3D 12 cannot draw.
when #exists("../../shaders/compiled/typeset.vert.dxil") && #exists("../../shaders/compiled/typeset.frag.dxil") {
	TYPESET_VERT_DXIL :: #load("../../shaders/compiled/typeset.vert.dxil")
	TYPESET_FRAG_DXIL :: #load("../../shaders/compiled/typeset.frag.dxil")
} else {
	TYPESET_VERT_DXIL :: []byte{}
	TYPESET_FRAG_DXIL :: []byte{}
}
when #exists("../../shaders/compiled/shapes.vert.dxil") && #exists("../../shaders/compiled/shapes.frag.dxil") && #exists("../../shaders/compiled/mesh.vert.dxil") && #exists("../../shaders/compiled/mesh.frag.dxil") && #exists("../../shaders/compiled/text.vert.dxil") && #exists("../../shaders/compiled/text.frag.dxil") {
	SHAPES_VERT_DXIL :: #load("../../shaders/compiled/shapes.vert.dxil")
	SHAPES_FRAG_DXIL :: #load("../../shaders/compiled/shapes.frag.dxil")
	MESH_VERT_DXIL :: #load("../../shaders/compiled/mesh.vert.dxil")
	MESH_FRAG_DXIL :: #load("../../shaders/compiled/mesh.frag.dxil")
	TEXT_VERT_DXIL :: #load("../../shaders/compiled/text.vert.dxil")
	TEXT_FRAG_DXIL :: #load("../../shaders/compiled/text.frag.dxil")
} else {
	SHAPES_VERT_DXIL :: []byte{}
	SHAPES_FRAG_DXIL :: []byte{}
	MESH_VERT_DXIL :: []byte{}
	MESH_FRAG_DXIL :: []byte{}
	TEXT_VERT_DXIL :: []byte{}
	TEXT_FRAG_DXIL :: []byte{}
}

// What the vertex shaders' uniform buffer holds (register b0, space1).
Frame_Uniforms :: struct {
	canvas_size: [2]f32, // the window in logical pixels, as sketches see it
	unused:      [2]f32,
}

// How many samples a pixel gets. Four is the usual choice: it makes the edges of
// meshes smooth and every GPU that can multisample at all supports it.
MSAA_SAMPLES :: sdl.GPUSampleCount._4

Program :: enum {
	Shapes,
	Mesh,
	Text,
	Typeset,
	Scene3, // the 3D shapes (scene3.odin, renderer_scene.odin)
	Shadow3, // the scene as a light sees it (renderer_scene.odin)
	Scene3_Glass, // the 3D shapes whose fill is see-through: the scene's own shader, blended by a constant and writing no depth (renderer_scene.odin)
}

// How a pipeline meets the stencil buffer. A frame that draws inside a clip shape has one on its 2D pass, and
// every pipeline of that pass is made to fit it; a frame that does not has none, and `Off` is what it uses.
Stencil_Mode :: enum u8 {
	Off,      // the pass has no stencil
	Attached, // it has one, and this pipeline leaves it alone
	Write,    // where it equals the reference it adds one, and draws no color
	Erase,    // where it equals the reference it takes one away, and draws no color
	Test,     // draws only where it equals the reference
}

// The stencil buffer's format: 32 bits of depth beside the 8 of stencil, which Vulkan, Metal and Direct3D 12 all have.
STENCIL_FORMAT :: sdl.GPUTextureFormat.D32_FLOAT_S8_UINT

Pipeline_Key :: struct {
	program: Program,
	format:  sdl.GPUTextureFormat,
	samples: sdl.GPUSampleCount,
	blend:   Blend_Mode,
	stencil: Stencil_Mode,
}

Msaa_Key :: struct {
	width, height: u32,
	format:        sdl.GPUTextureFormat,
}

// A GPU buffer that grows, remembering how big it is.
Gpu_Buffer :: struct {
	buffer:   ^sdl.GPUBuffer,
	capacity: int, // bytes
}

Renderer :: struct {
	device:    ^sdl.GPUDevice,
	pipelines: map[Pipeline_Key]^sdl.GPUGraphicsPipeline,
	msaa:      map[Msaa_Key]^sdl.GPUTexture,
	samples:   sdl.GPUSampleCount, // what to ask for; ._1 turns multisampling off
	failed:    bool,              // a pipeline could not be made; `error` says why
	error:     string,

	instances:     Gpu_Buffer,
	mesh_vertices: Gpu_Buffer,
	mesh_indices:  Gpu_Buffer,
	glyphs:        Gpu_Buffer,
	scene_vertices: Gpu_Buffer, // the 3D shapes' triangles, uploaded once
	scene_indices:  Gpu_Buffer,
	scene_instances: Gpu_Buffer, // one for each shape of the frame
	shadow_map:     ^sdl.GPUTexture, // what the light sees, as depths in a color (SHADOW_SIZE square), made when a scene first has shadows
	point_map:      ^sdl.GPUTexture, // the same for a point light: six faces in a texture three wide and two high, made when a scene first has them
	shadow_blank:   ^sdl.GPUTexture, // a texture to bind when there are none, so the shader always has one
	model_sampler:  ^sdl.GPUSampler, // linear, repeating, mipmapped: how a model's pictures are read
	blank_white:    ^sdl.GPUTexture, // bound for a picture a part has not got (one white pixel, which changes nothing it multiplies)
	blank_flat:     ^sdl.GPUTexture, // and for a missing normal map (one pixel that leaves the surface as it is)
	shadow_sampler: ^sdl.GPUSampler,
	model_gpu:      map[Model_Id]Model_Gpu, // the loaded models on the card (renderer_scene.odin)
	model_gpu_epoch: int,
	scene_ranges:  [Shape3]Shape_Range, // where each shape's triangles are
	scene_ready:   bool,
	depth:         map[Depth_Key]^sdl.GPUTexture,
	stencils:      map[Depth_Key]^sdl.GPUTexture, // the stencil buffers of the 2D passes that draw inside a clip shape
	transfer:      ^sdl.GPUTransferBuffer,
	transfer_capacity: int,

	// The gradient atlas as a texture: 256 colours wide, two rows to a gradient.
	gradient_texture: ^sdl.GPUTexture,
	gradient_sampler: ^sdl.GPUSampler,
	uploaded_atlas:   u64, // the atlas version on the GPU

	// The overlay font's glyphs, one texture made the first time text is drawn.
	font_texture: ^sdl.GPUTexture,
	font_sampler: ^sdl.GPUSampler,
	uploaded_glyphs:       u64,
	typeset: Typeset_State, // real text (typeset.odin)
	effects: Effect_Gpu,    // shaders of the sketch's own run over the frame (renderer_effect.odin)
	images:  map[Image_Id]^sdl.GPUTexture, // the textures of the pictures drawn so far (typeset.odin)
	canvases: map[Image_Id]Canvas_Gpu,     // the textures of the canvases (renderer_canvas.odin)
	mask_pool: [dynamic]Pooled_Texture,   // textures of masks let go, kept to draw the next masks of their size into (renderer_mask.odin)
	canvas_rounds: int,                    // canvas rounds submitted since the GPU was last waited for (renderer_canvas.odin)
	text_fills: map[u64]Text_Fill_Texture, // the textures of texts filled with a picture (textfill.odin)
	released_seen: int, // how many of `released_images` this renderer has dropped the textures of
	uploaded_glyph_count:  int,

	// Hashes of what is on the GPU now, so an unchanged scene uploads nothing.
	uploaded_instances: u64,
	uploaded_instance_count: int,
	uploaded_mesh: u64,
	uploaded_mesh_vertex_count: int,
	uploaded_mesh_index_count: int,

	// Drawn on top of a finished frame, in a pass of its own, when set: the user interface.
	// `overlay_user` is handed back to it. It gives false when it could not draw.
	overlay:      Overlay_Proc,
	overlay_user: rawptr,

	// What the last frame did, for tests and benchmarks.
	stats: Render_Stats,
}

Overlay_Proc :: proc(user: rawptr, device: ^sdl.GPUDevice, commands: ^sdl.GPUCommandBuffer, target: ^sdl.GPUTexture, format: sdl.GPUTextureFormat) -> bool

Render_Stats :: struct {
	draws:              int,
	uploaded_instances: bool, // false when the instances were the same as last frame and were kept
	uploaded_mesh:      bool,
	uploaded_gradients: bool,
	uploaded_glyphs:    bool,
	samples:            int,  // per pixel
}

renderer_init :: proc(r: ^Renderer, device: ^sdl.GPUDevice) {
	r.device = device
	r.samples = MSAA_SAMPLES
	r.pipelines = make(map[Pipeline_Key]^sdl.GPUGraphicsPipeline)
	r.msaa = make(map[Msaa_Key]^sdl.GPUTexture)
	r.depth = make(map[Depth_Key]^sdl.GPUTexture)
	r.stencils = make(map[Depth_Key]^sdl.GPUTexture)
	r.model_gpu = make(map[Model_Id]Model_Gpu)
	image_reader_add(&r.released_seen)
}

renderer_destroy :: proc(r: ^Renderer) {
	image_reader_remove(&r.released_seen)
	for _, pipeline in r.pipelines {
		sdl.ReleaseGPUGraphicsPipeline(r.device, pipeline)
	}
	delete(r.pipelines)
	release_msaa(r)
	delete(r.msaa)
	scene_gpu_destroy(r)
	for buffer in ([?]^Gpu_Buffer{&r.instances, &r.mesh_vertices, &r.mesh_indices, &r.glyphs}) {
		if buffer.buffer != nil {
			sdl.ReleaseGPUBuffer(r.device, buffer.buffer)
		}
	}
	if r.transfer != nil {
		sdl.ReleaseGPUTransferBuffer(r.device, r.transfer)
	}
	if r.gradient_texture != nil {
		sdl.ReleaseGPUTexture(r.device, r.gradient_texture)
	}
	if r.gradient_sampler != nil {
		sdl.ReleaseGPUSampler(r.device, r.gradient_sampler)
	}
	if r.font_texture != nil {
		sdl.ReleaseGPUTexture(r.device, r.font_texture)
	}
	if r.font_sampler != nil {
		sdl.ReleaseGPUSampler(r.device, r.font_sampler)
	}
	typeset_destroy(r)
	for _, texture in r.images {
		sdl.ReleaseGPUTexture(r.device, texture)
	}
	delete(r.images)
	for _, made in r.text_fills {
		if made.texture != nil {
			sdl.ReleaseGPUTexture(r.device, made.texture)
		}
	}
	delete(r.text_fills)
	for _, gpu in r.canvases {
		for texture in gpu.textures {
			if texture != nil {
				sdl.ReleaseGPUTexture(r.device, texture)
			}
		}
	}
	delete(r.canvases)
	for pooled in r.mask_pool {
		sdl.ReleaseGPUTexture(r.device, pooled.texture)
	}
	delete(r.mask_pool)
	effect_gpu_destroy(r)
	delete(r.error)
	r^ = {}
}

@(private)
set_error :: proc(r: ^Renderer, what: string) {
	delete(r.error)
	r.error = strings.concatenate({what, ": ", string(sdl.GetError())})
	r.failed = true
}

@(private)
set_plain_error :: proc(r: ^Renderer, message: string) {
	delete(r.error)
	r.error = strings.clone(message)
	r.failed = true
}

// ---- shaders and pipelines ----

// Which shader format the device takes, and the code and entry points for one program.
Shader_Source :: struct {
	format:         sdl.GPUShaderFormat,
	vertex:         []byte,
	fragment:       []byte,
	vertex_entry:   cstring,
	fragment_entry: cstring,
}

// Each program's compiled code in every format. A package variable, so the slices
// handed out point at the program's own data, never at a copy on the stack.
Program_Code :: struct {
	spv_v, spv_f, msl_v, msl_f, dxil_v, dxil_f: []byte,
}

PROGRAM_CODE := [Program]Program_Code{
	.Shapes = {SHAPES_VERT_SPV, SHAPES_FRAG_SPV, SHAPES_VERT_MSL, SHAPES_FRAG_MSL, SHAPES_VERT_DXIL, SHAPES_FRAG_DXIL},
	.Mesh   = {MESH_VERT_SPV, MESH_FRAG_SPV, MESH_VERT_MSL, MESH_FRAG_MSL, MESH_VERT_DXIL, MESH_FRAG_DXIL},
	.Text   = {TEXT_VERT_SPV, TEXT_FRAG_SPV, TEXT_VERT_MSL, TEXT_FRAG_MSL, TEXT_VERT_DXIL, TEXT_FRAG_DXIL},
	.Typeset = {TYPESET_VERT_SPV, TYPESET_FRAG_SPV, TYPESET_VERT_MSL, TYPESET_FRAG_MSL, TYPESET_VERT_DXIL, TYPESET_FRAG_DXIL},
	.Scene3 = {SCENE3_VERT_SPV, SCENE3_FRAG_SPV, SCENE3_VERT_MSL, SCENE3_FRAG_MSL, SCENE3_VERT_DXIL, SCENE3_FRAG_DXIL},
	.Shadow3 = {SHADOW3_VERT_SPV, SHADOW3_FRAG_SPV, SHADOW3_VERT_MSL, SHADOW3_FRAG_MSL, SHADOW3_VERT_DXIL, SHADOW3_FRAG_DXIL},
	.Scene3_Glass = {SCENE3_VERT_SPV, SCENE3_FRAG_SPV, SCENE3_VERT_MSL, SCENE3_FRAG_MSL, SCENE3_VERT_DXIL, SCENE3_FRAG_DXIL},
}

shader_source_for :: proc(program: Program, formats: sdl.GPUShaderFormat) -> (source: Shader_Source, ok: bool) {
	switch {
	case .SPIRV in formats:
		return {{.SPIRV}, PROGRAM_CODE[program].spv_v, PROGRAM_CODE[program].spv_f, "main", "main"}, true
	case .MSL in formats:
		// SPIRV-Cross renames the entry point main to main0 in Metal.
		return {{.MSL}, PROGRAM_CODE[program].msl_v, PROGRAM_CODE[program].msl_f, "main0", "main0"}, true
	case .DXIL in formats:
		if len(PROGRAM_CODE[program].dxil_v) == 0 || len(PROGRAM_CODE[program].dxil_f) == 0 {
			return {}, false
		}
		return {{.DXIL}, PROGRAM_CODE[program].dxil_v, PROGRAM_CODE[program].dxil_f, "vs_main", "ps_main"}, true
	}
	return {}, false
}

@(private)
create_shader :: proc(r: ^Renderer, code: []byte, entry: cstring, format: sdl.GPUShaderFormat, stage: sdl.GPUShaderStage, uniform_buffers, samplers: u32) -> ^sdl.GPUShader {
	return sdl.CreateGPUShader(r.device, sdl.GPUShaderCreateInfo{
		code_size           = len(code),
		code                = raw_data(code),
		entrypoint          = entry,
		format              = format,
		stage               = stage,
		num_samplers        = samplers,
		num_uniform_buffers = uniform_buffers,
	})
}

// The sample count to draw with into a target of this format: what was asked
// for, if the GPU can do it, else one.
@(private)
samples_for :: proc(r: ^Renderer, format: sdl.GPUTextureFormat) -> sdl.GPUSampleCount {
	if r.samples != ._1 && sdl.GPUTextureSupportsSampleCount(r.device, format, r.samples) {
		return r.samples
	}
	return ._1
}

// What the GPU does with a shader's colour (already multiplied by its alpha) and what is
// behind it. Normal is the shape over its background by its alpha; the others change how
// the colours combine and leave the alpha channel as Normal does. Multiply keeps the
// background where the shape is clear, and Screen is `s + d - s * d`.
blend_state_for :: proc(mode: Blend_Mode) -> sdl.GPUColorTargetBlendState {
	state := sdl.GPUColorTargetBlendState{
		src_color_blendfactor = .ONE,
		dst_color_blendfactor = .ONE_MINUS_SRC_ALPHA,
		color_blend_op        = .ADD,
		src_alpha_blendfactor = .ONE,
		dst_alpha_blendfactor = .ONE_MINUS_SRC_ALPHA,
		alpha_blend_op        = .ADD,
		enable_blend          = true,
	}
	switch mode {
	case .Normal:
	case .Add:
		state.dst_color_blendfactor = .ONE
	case .Multiply:
		state.src_color_blendfactor = .DST_COLOR
	case .Screen:
		state.dst_color_blendfactor = .ONE_MINUS_SRC_COLOR
	case .Subtract:
		state.dst_color_blendfactor = .ONE
		state.color_blend_op = .REVERSE_SUBTRACT
	case .Lighten:
		state.color_blend_op = .MAX
	}
	return state
}

// The pipeline for drawing a program into a target of this format and sample
// count, made on first use. Gives nil, with `r.error` set, when it cannot be made.
get_pipeline :: proc(r: ^Renderer, program: Program, format: sdl.GPUTextureFormat, samples: sdl.GPUSampleCount, blend_mode := Blend_Mode.Normal, stencil := Stencil_Mode.Off) -> ^sdl.GPUGraphicsPipeline {
	key := Pipeline_Key{program, format, samples, blend_mode, stencil}
	if existing, found := r.pipelines[key]; found {
		return existing
	}
	if program == .Scene3 || program == .Shadow3 || program == .Scene3_Glass {
		return make_scene_pipeline(r, key)
	}
	if r.failed {
		return nil
	}
	source, ok := shader_source_for(program, sdl.GetGPUShaderFormats(r.device))
	if !ok {
		set_plain_error(r, "the shaders are not built for this computer's graphics system yet (DXIL for Direct3D 12 comes from compile-dxil.sh on Windows)")
		return nil
	}
	// The vertex shaders read one uniform buffer; the fragment shaders one sampler,
	// the gradient atlas.
	vertex := create_shader(r, source.vertex, source.vertex_entry, source.format, .VERTEX, 1, 0)
	fragment := create_shader(r, source.fragment, source.fragment_entry, source.format, .FRAGMENT, 0, 1)
	if vertex == nil || fragment == nil {
		set_error(r, "creating the shaders")
		if vertex != nil {sdl.ReleaseGPUShader(r.device, vertex)}
		if fragment != nil {sdl.ReleaseGPUShader(r.device, fragment)}
		return nil
	}
	// The pipeline keeps what it needs; the shaders can go.
	defer sdl.ReleaseGPUShader(r.device, vertex)
	defer sdl.ReleaseGPUShader(r.device, fragment)

	blend := blend_state_for(blend_mode)
	if stencil == .Write || stencil == .Erase {
		blend.enable_color_write_mask = true // the outline of a clip is not drawn, only kept
		blend.color_write_mask = {}
	}
	target := sdl.GPUColorTargetDescription{format = format, blend_state = blend}
	info := sdl.GPUGraphicsPipelineCreateInfo{
		vertex_shader     = vertex,
		fragment_shader   = fragment,
		primitive_type    = .TRIANGLELIST,
		multisample_state = {sample_count = samples},
		target_info       = {color_target_descriptions = &target, num_color_targets = 1},
	}
	if stencil != .Off {
		info.target_info.depth_stencil_format = STENCIL_FORMAT
		info.target_info.has_depth_stencil_target = true
		info.depth_stencil_state = stencil_state_for(stencil)
	}
	// The vertex layouts are the structs Instance (batch.odin) and Mesh_Vertex
	// (mesh.odin); the shaders read them as TEXCOORD0, 1, 2 ... in order.
	instance_buffers := [1]sdl.GPUVertexBufferDescription{{slot = 0, pitch = size_of(Instance), input_rate = .INSTANCE}}
	instance_attributes := [11]sdl.GPUVertexAttribute{
		{location = 0, format = .FLOAT4, offset = u32(offset_of(Instance, transform))},
		{location = 1, format = .FLOAT4, offset = u32(offset_of(Instance, transform)) + 16}, // e f, then half
		{location = 2, format = .FLOAT4, offset = u32(offset_of(Instance, shape))},
		{location = 3, format = .FLOAT2, offset = u32(offset_of(Instance, shape)) + 16},
		{location = 4, format = .FLOAT4, offset = u32(offset_of(Instance, fill))},
		{location = 5, format = .FLOAT4, offset = u32(offset_of(Instance, stroke))},
		{location = 6, format = .FLOAT, offset = u32(offset_of(Instance, thickness))},
		{location = 7, format = .UINT, offset = u32(offset_of(Instance, kind))},
		{location = 8, format = .UINT, offset = u32(offset_of(Instance, flags))},
		{location = 9, format = .UINT, offset = u32(offset_of(Instance, fill_gradient))},
		{location = 10, format = .UINT, offset = u32(offset_of(Instance, stroke_gradient))},
	}
	// The shader reads the transform's e and f together with the half size, so the
	// two must sit side by side in the instance.
	#assert(offset_of(Instance, half) == offset_of(Instance, transform) + 24)
	#assert(offset_of(Instance, shape) == offset_of(Instance, half) + 8)
	mesh_buffers := [1]sdl.GPUVertexBufferDescription{{slot = 0, pitch = size_of(Mesh_Vertex), input_rate = .VERTEX}}
	mesh_attributes := [5]sdl.GPUVertexAttribute{
		{location = 0, format = .FLOAT2, offset = u32(offset_of(Mesh_Vertex, position))},
		{location = 1, format = .FLOAT4, offset = u32(offset_of(Mesh_Vertex, colour))},
		{location = 2, format = .FLOAT2, offset = u32(offset_of(Mesh_Vertex, local))},
		{location = 3, format = .FLOAT2, offset = u32(offset_of(Mesh_Vertex, box))},
		{location = 4, format = .UINT, offset = u32(offset_of(Mesh_Vertex, gradient))},
	}
	glyph_buffers := [1]sdl.GPUVertexBufferDescription{{slot = 0, pitch = size_of(Glyph_Instance), input_rate = .INSTANCE}}
	glyph_attributes := [4]sdl.GPUVertexAttribute{
		{location = 0, format = .FLOAT4, offset = u32(offset_of(Glyph_Instance, transform))},
		{location = 1, format = .FLOAT2, offset = u32(offset_of(Glyph_Instance, transform)) + 16}, // e, f
		{location = 2, format = .FLOAT4, offset = u32(offset_of(Glyph_Instance, colour))},
		{location = 3, format = .UINT, offset = u32(offset_of(Glyph_Instance, glyph))},
	}
	typeset_buffers := [1]sdl.GPUVertexBufferDescription{{slot = 0, pitch = size_of(Typeset_Vertex), input_rate = .VERTEX}}
	typeset_attributes := [4]sdl.GPUVertexAttribute{
		{location = 0, format = .FLOAT2, offset = u32(offset_of(Typeset_Vertex, position))},
		{location = 1, format = .FLOAT2, offset = u32(offset_of(Typeset_Vertex, uv))},
		{location = 2, format = .FLOAT4, offset = u32(offset_of(Typeset_Vertex, colour))},
		{location = 3, format = .FLOAT, offset = u32(offset_of(Typeset_Vertex, coloured))},
	}
	switch program {
	case .Scene3, .Shadow3, .Scene3_Glass:
		return nil // made by make_scene_pipeline above
	case .Text:
		info.vertex_input_state = {
			vertex_buffer_descriptions = raw_data(glyph_buffers[:]),
			num_vertex_buffers         = 1,
			vertex_attributes          = raw_data(glyph_attributes[:]),
			num_vertex_attributes      = len(glyph_attributes),
		}
	case .Typeset:
		info.vertex_input_state = {
			vertex_buffer_descriptions = raw_data(typeset_buffers[:]),
			num_vertex_buffers         = 1,
			vertex_attributes          = raw_data(typeset_attributes[:]),
			num_vertex_attributes      = len(typeset_attributes),
		}
	case .Shapes:
		info.vertex_input_state = {
			vertex_buffer_descriptions = raw_data(instance_buffers[:]),
			num_vertex_buffers         = 1,
			vertex_attributes          = raw_data(instance_attributes[:]),
			num_vertex_attributes      = len(instance_attributes),
		}
	case .Mesh:
		info.vertex_input_state = {
			vertex_buffer_descriptions = raw_data(mesh_buffers[:]),
			num_vertex_buffers         = 1,
			vertex_attributes          = raw_data(mesh_attributes[:]),
			num_vertex_attributes      = len(mesh_attributes),
		}
	}
	pipeline := sdl.CreateGPUGraphicsPipeline(r.device, info)
	if pipeline == nil {
		set_error(r, "creating a pipeline")
		return nil
	}
	r.pipelines[key] = pipeline
	return pipeline
}

// The stencil state of a pipeline: where the stencil equals the reference it adds one, or takes one away, or draws only there.
@(private)
stencil_state_for :: proc(mode: Stencil_Mode) -> sdl.GPUDepthStencilState {
	state := sdl.GPUDepthStencilState{compare_mask = 0xFF, write_mask = 0xFF}
	ops := sdl.GPUStencilOpState{fail_op = .KEEP, pass_op = .KEEP, depth_fail_op = .KEEP, compare_op = .ALWAYS}
	switch mode {
	case .Off, .Attached:
		return {}
	case .Write:
		ops.compare_op = .EQUAL
		ops.pass_op = .INCREMENT_AND_CLAMP
	case .Erase:
		ops.compare_op = .EQUAL
		ops.pass_op = .DECREMENT_AND_CLAMP
	case .Test:
		ops.compare_op = .EQUAL
		state.write_mask = 0
	}
	state.front_stencil_state = ops
	state.back_stencil_state = ops
	state.enable_stencil_test = true
	return state
}

// The stencil buffer for a target of this size, kept for the next frame like the depth buffer of a 3D scene.
@(private)
stencil_texture :: proc(r: ^Renderer, width, height: u32, samples: sdl.GPUSampleCount) -> ^sdl.GPUTexture {
	key := Depth_Key{width, height, samples}
	if existing, found := r.stencils[key]; found {
		return existing
	}
	if len(r.stencils) >= 8 {
		for _, texture in r.stencils {
			sdl.ReleaseGPUTexture(r.device, texture)
		}
		clear(&r.stencils)
	}
	texture := sdl.CreateGPUTexture(r.device, {
		type                 = .D2,
		format               = STENCIL_FORMAT,
		usage                = {.DEPTH_STENCIL_TARGET},
		width                = width,
		height               = height,
		layer_count_or_depth = 1,
		num_levels           = 1,
		sample_count         = samples,
	})
	if texture == nil {
		return nil
	}
	r.stencils[key] = texture
	return texture
}

// ---- the gradient atlas ----

GRADIENT_TEXTURE_FORMAT :: sdl.GPUTextureFormat.R16G16B16A16_FLOAT
GRADIENT_TEXTURE_HEIGHT :: MAX_GRADIENTS * 2

// Makes the gradient texture and its sampler, once. Every pipeline reads them
// whether a frame has gradients or not, so they must exist.
@(private)
ensure_gradient_texture :: proc(r: ^Renderer) -> bool {
	if r.gradient_texture != nil {
		return true
	}
	if !sdl.GPUTextureSupportsFormat(r.device, GRADIENT_TEXTURE_FORMAT, .D2, {.SAMPLER}) {
		set_plain_error(r, "this computer's graphics cannot sample 16-bit float textures, which gradients need")
		return false
	}
	texture := sdl.CreateGPUTexture(r.device, {
		type                 = .D2,
		format               = GRADIENT_TEXTURE_FORMAT,
		usage                = {.SAMPLER},
		width                = RAMP_WIDTH,
		height               = GRADIENT_TEXTURE_HEIGHT,
		layer_count_or_depth = 1,
		num_levels           = 1,
	})
	sampler := sdl.CreateGPUSampler(r.device, {
		min_filter     = .LINEAR,
		mag_filter     = .LINEAR,
		mipmap_mode    = .NEAREST,
		address_mode_u = .CLAMP_TO_EDGE,
		address_mode_v = .CLAMP_TO_EDGE,
		address_mode_w = .CLAMP_TO_EDGE,
	})
	if texture == nil || sampler == nil {
		set_error(r, "creating the gradient texture")
		if texture != nil {sdl.ReleaseGPUTexture(r.device, texture)}
		if sampler != nil {sdl.ReleaseGPUSampler(r.device, sampler)}
		return false
	}
	r.gradient_texture, r.gradient_sampler = texture, sampler
	r.uploaded_atlas = 0
	return true
}

// ---- the overlay font ----

// Makes the font texture and its sampler, once, and gives whether it was just
// made (so the caller uploads the glyphs). Sampling is nearest, so the pixels of
// the font stay sharp.
@(private)
ensure_font_texture :: proc(r: ^Renderer) -> (made, ok: bool) {
	if r.font_texture != nil {
		return false, true
	}
	texture := sdl.CreateGPUTexture(r.device, {
		type                 = .D2,
		format               = .R8_UNORM,
		usage                = {.SAMPLER},
		width                = ATLAS_WIDTH,
		height               = ATLAS_HEIGHT,
		layer_count_or_depth = 1,
		num_levels           = 1,
	})
	sampler := sdl.CreateGPUSampler(r.device, {
		min_filter     = .NEAREST,
		mag_filter     = .NEAREST,
		mipmap_mode    = .NEAREST,
		address_mode_u = .CLAMP_TO_EDGE,
		address_mode_v = .CLAMP_TO_EDGE,
		address_mode_w = .CLAMP_TO_EDGE,
	})
	if texture == nil || sampler == nil {
		set_error(r, "creating the font texture")
		if texture != nil {sdl.ReleaseGPUTexture(r.device, texture)}
		if sampler != nil {sdl.ReleaseGPUSampler(r.device, sampler)}
		return false, false
	}
	r.font_texture, r.font_sampler = texture, sampler
	return true, true
}

// ---- multisampled targets ----

@(private)
release_msaa :: proc(r: ^Renderer) {
	for _, texture in r.msaa {
		sdl.ReleaseGPUTexture(r.device, texture)
	}
	clear(&r.msaa)
}

// The multisampled texture to draw into for a target of this size and format,
// kept for the next frame. A handful are kept (a few windows, a few sizes); when
// resizing a window has left too many, all are released and the one in use is made again.
@(private)
msaa_texture :: proc(r: ^Renderer, width, height: u32, format: sdl.GPUTextureFormat, samples: sdl.GPUSampleCount) -> ^sdl.GPUTexture {
	key := Msaa_Key{width, height, format}
	if existing, found := r.msaa[key]; found {
		return existing
	}
	if len(r.msaa) >= 8 {
		release_msaa(r)
	}
	texture := sdl.CreateGPUTexture(r.device, {
		type                 = .D2,
		format               = format,
		usage                = {.COLOR_TARGET},
		width                = width,
		height               = height,
		layer_count_or_depth = 1,
		num_levels           = 1,
		sample_count         = samples,
	})
	if texture == nil {
		return nil
	}
	r.msaa[key] = texture
	return texture
}

// ---- buffers ----

// Makes sure a GPU buffer holds `bytes`, growing it (by doubling) when it does
// not. Gives whether it was made new, which leaves it empty.
@(private)
ensure_buffer :: proc(r: ^Renderer, buffer: ^Gpu_Buffer, usage: sdl.GPUBufferUsageFlags, bytes: int) -> (grew, ok: bool) {
	if buffer.buffer != nil && bytes <= buffer.capacity {
		return false, true
	}
	capacity := max(buffer.capacity * 2, bytes, 4096)
	made := sdl.CreateGPUBuffer(r.device, {usage = usage, size = u32(capacity)})
	if made == nil {
		set_error(r, "creating a buffer")
		return false, false
	}
	if buffer.buffer != nil {
		sdl.ReleaseGPUBuffer(r.device, buffer.buffer)
	}
	buffer.buffer, buffer.capacity = made, capacity
	return true, true
}

@(private)
ensure_transfer :: proc(r: ^Renderer, bytes: int) -> bool {
	if r.transfer != nil && bytes <= r.transfer_capacity {
		return true
	}
	capacity := max(r.transfer_capacity * 2, bytes, 4096)
	made := sdl.CreateGPUTransferBuffer(r.device, {usage = .UPLOAD, size = u32(capacity)})
	if made == nil {
		set_error(r, "creating the transfer buffer")
		return false
	}
	if r.transfer != nil {
		sdl.ReleaseGPUTransferBuffer(r.device, r.transfer)
	}
	r.transfer, r.transfer_capacity = made, capacity
	return true
}

// The hash of what a pipeline's buffer would hold: its batches' hashes.
@(private)
pipeline_hash :: proc(b: ^Batcher, pipeline: Pipeline) -> u64 {
	h := FNV_OFFSET
	for batch in b.batches {
		if batch.pipeline == pipeline {
			h = hash_u64(h, batch.hash)
		}
	}
	return h
}

// Copies the batcher's instances and mesh to the GPU, unless they are the same
// as the ones already there (a still scene, or one whose shapes did not change).
@(private)
upload :: proc(r: ^Renderer, commands: ^sdl.GPUCommandBuffer, b: ^Batcher) -> bool {
	r.stats.uploaded_instances, r.stats.uploaded_mesh, r.stats.uploaded_gradients, r.stats.uploaded_glyphs = false, false, false, false
	instance_bytes := len(b.instances) * size_of(Instance)
	glyph_bytes := len(b.glyphs) * size_of(Glyph_Instance)
	vertex_bytes := len(b.mesh.vertices) * size_of(Mesh_Vertex)
	index_bytes := len(b.mesh.indices) * size_of(u32)

	// Grow the buffers first; a new buffer is empty, so what was uploaded is forgotten.
	if instance_bytes > 0 {
		grew, ok := ensure_buffer(r, &r.instances, {.VERTEX}, instance_bytes)
		if !ok {return false}
		if grew {r.uploaded_instances, r.uploaded_instance_count = 0, 0}
	}
	if vertex_bytes > 0 {
		grew_v, ok_v := ensure_buffer(r, &r.mesh_vertices, {.VERTEX}, vertex_bytes)
		grew_i, ok_i := ensure_buffer(r, &r.mesh_indices, {.INDEX}, index_bytes)
		if !ok_v || !ok_i {return false}
		if grew_v || grew_i {r.uploaded_mesh, r.uploaded_mesh_vertex_count, r.uploaded_mesh_index_count = 0, 0, 0}
	}

	if glyph_bytes > 0 {
		grew, ok := ensure_buffer(r, &r.glyphs, {.VERTEX}, glyph_bytes)
		if !ok {return false}
		if grew {r.uploaded_glyphs, r.uploaded_glyph_count = 0, 0}
	}
	font_made, font_ok := false, true
	if glyph_bytes > 0 {
		font_made, font_ok = ensure_font_texture(r)
		if !font_ok {return false}
	}

	instance_hash, mesh_hash, glyph_hash := pipeline_hash(b, .Shapes), pipeline_hash(b, .Paths), pipeline_hash(b, .Text)
	need_glyphs := glyph_bytes > 0 && (glyph_hash != r.uploaded_glyphs || len(b.glyphs) != r.uploaded_glyph_count)
	need_instances := instance_bytes > 0 && (instance_hash != r.uploaded_instances || len(b.instances) != r.uploaded_instance_count)
	need_mesh := vertex_bytes > 0 && (mesh_hash != r.uploaded_mesh || len(b.mesh.vertices) != r.uploaded_mesh_vertex_count || len(b.mesh.indices) != r.uploaded_mesh_index_count)
	// The gradient atlas goes up whole whenever it has changed: it is small, and a
	// texture cycled for the upload does not keep its old rows.
	atlas_rows := len(b.atlas.rows) * 2
	atlas_bytes := atlas_rows * RAMP_WIDTH * size_of([4]f16)
	need_atlas := atlas_rows > 0 && b.atlas.version != r.uploaded_atlas
	if !need_instances && !need_mesh && !need_atlas && !need_glyphs && !font_made {
		return true
	}

	// Each piece starts on a 16-byte boundary: a copy into a texture must begin on a
	// multiple of its texel size, and the rest are tidier for it.
	align :: proc(n: int) -> int {return (n + 15) &~ 15}
	instance_at, vertex_at, index_at, atlas_at, total := 0, 0, 0, 0, 0
	if need_instances {
		instance_at = total
		total += align(instance_bytes)
	}
	if need_mesh {
		vertex_at = total
		total += align(vertex_bytes)
		index_at = total
		total += align(index_bytes)
	}
	if need_atlas {
		atlas_at = total
		total += align(atlas_bytes)
	}
	glyph_at, font_at := 0, 0
	if need_glyphs {
		glyph_at = total
		total += align(glyph_bytes)
	}
	if font_made {
		font_at = total
		total += ATLAS_WIDTH * ATLAS_HEIGHT
	}
	if !ensure_transfer(r, total) {
		return false
	}
	mapped := sdl.MapGPUTransferBuffer(r.device, r.transfer, true)
	if mapped == nil {
		set_error(r, "mapping the transfer buffer")
		return false
	}
	base := ([^]byte)(mapped)
	if need_instances {
		mem.copy(base[instance_at:], raw_data(b.instances), instance_bytes)
	}
	if need_mesh {
		mem.copy(base[vertex_at:], raw_data(b.mesh.vertices), vertex_bytes)
		mem.copy(base[index_at:], raw_data(b.mesh.indices), index_bytes)
	}
	if need_atlas {
		row_bytes := RAMP_WIDTH * size_of([4]f16)
		for gradient, n in b.atlas.rows {
			ramp, params := atlas_at + n * 2 * row_bytes, atlas_at + (n * 2 + 1) * row_bytes
			ramp_data := gradient.ramp
			mem.copy(base[ramp:], &ramp_data, row_bytes)
			mem.zero(base[params:], row_bytes)
			params_data := gradient.params
			mem.copy(base[params:], &params_data, size_of(params_data))
		}
	}
	if need_glyphs {
		mem.copy(base[glyph_at:], raw_data(b.glyphs), glyph_bytes)
	}
	if font_made {
		pixels := font_atlas_pixels(context.temp_allocator)
		mem.copy(base[font_at:], raw_data(pixels), len(pixels))
	}
	sdl.UnmapGPUTransferBuffer(r.device, r.transfer)

	copy_pass := sdl.BeginGPUCopyPass(commands)
	if need_instances {
		sdl.UploadToGPUBuffer(copy_pass, {transfer_buffer = r.transfer, offset = u32(instance_at)}, {buffer = r.instances.buffer, size = u32(instance_bytes)}, true)
		r.uploaded_instances, r.uploaded_instance_count = instance_hash, len(b.instances)
		r.stats.uploaded_instances = true
	}
	if need_mesh {
		sdl.UploadToGPUBuffer(copy_pass, {transfer_buffer = r.transfer, offset = u32(vertex_at)}, {buffer = r.mesh_vertices.buffer, size = u32(vertex_bytes)}, true)
		sdl.UploadToGPUBuffer(copy_pass, {transfer_buffer = r.transfer, offset = u32(index_at)}, {buffer = r.mesh_indices.buffer, size = u32(index_bytes)}, true)
		r.uploaded_mesh, r.uploaded_mesh_vertex_count, r.uploaded_mesh_index_count = mesh_hash, len(b.mesh.vertices), len(b.mesh.indices)
		r.stats.uploaded_mesh = true
	}
	if need_atlas {
		sdl.UploadToGPUTexture(
			copy_pass,
			{transfer_buffer = r.transfer, offset = u32(atlas_at), pixels_per_row = RAMP_WIDTH, rows_per_layer = u32(atlas_rows)},
			{texture = r.gradient_texture, w = RAMP_WIDTH, h = u32(atlas_rows), d = 1},
			true,
		)
		r.uploaded_atlas = b.atlas.version
		r.stats.uploaded_gradients = true
	}
	if need_glyphs {
		sdl.UploadToGPUBuffer(copy_pass, {transfer_buffer = r.transfer, offset = u32(glyph_at)}, {buffer = r.glyphs.buffer, size = u32(glyph_bytes)}, true)
		r.uploaded_glyphs, r.uploaded_glyph_count = glyph_hash, len(b.glyphs)
		r.stats.uploaded_glyphs = true
	}
	if font_made {
		sdl.UploadToGPUTexture(
			copy_pass,
			{transfer_buffer = r.transfer, offset = u32(font_at), pixels_per_row = ATLAS_WIDTH, rows_per_layer = ATLAS_HEIGHT},
			{texture = r.font_texture, w = ATLAS_WIDTH, h = ATLAS_HEIGHT, d = 1},
			false,
		)
	}
	sdl.EndGPUCopyPass(copy_pass)
	return true
}

// ---- drawing ----

// Records the frame into `commands`, drawing to `target`: uploads what changed,
// clears to the background and draws every batch in order. `pixels` is the
// target's size in device pixels; `canvas` is the size the sketch sees (logical
// pixels). Gives false when something failed; `r.error` says what, and the frame
// is left as far as it got but is safe to submit.
render :: proc(r: ^Renderer, commands: ^sdl.GPUCommandBuffer, target: ^sdl.GPUTexture, format: sdl.GPUTextureFormat, pixels: [2]u32, canvas: [2]f32, list: ^Command_List, b: ^Batcher) -> bool {
	ok: bool
	if len(list.effects) > 0 && can_run_effects(r) {
		ok = render_with_effects(r, commands, target, format, pixels, canvas, list, b)
	} else {
		ok = render_scene(r, commands, target, format, pixels, canvas, list, b)
	}
	// the interface goes over everything, effects included
	if r.overlay != nil && !r.overlay(r.overlay_user, r.device, commands, target, format) {
		// said, but not `failed`: that would stop every pipeline from being made
		delete(r.error)
		r.error = strings.clone("drawing the user interface failed")
		ok = false
	}
	return ok
}

// The frame the list describes, drawn into `target`.
@(private)
render_scene :: proc(r: ^Renderer, commands: ^sdl.GPUCommandBuffer, target: ^sdl.GPUTexture, format: sdl.GPUTextureFormat, pixels: [2]u32, canvas: [2]f32, list: ^Command_List, b: ^Batcher) -> bool {
	r.stats = {}
	release_stale_textures(r)
	samples := samples_for(r, format)
	msaa: ^sdl.GPUTexture
	if samples != ._1 {
		msaa = msaa_texture(r, pixels.x, pixels.y, format, samples)
		if msaa == nil {
			samples = ._1 // no room for it: draw plainly
		}
	}
	switch samples {
	case ._1: r.stats.samples = 1
	case ._2: r.stats.samples = 2
	case ._4: r.stats.samples = 4
	case ._8: r.stats.samples = 8
	}

	// Each pipeline a batch needs, in the blend it asks for, is made on first use and found
	// again by `batch_pipeline` while drawing. A batch whose pipeline cannot be made fails the frame.
	ok := ensure_gradient_texture(r)
	typeset_ready := can_typeset(r)
	for batch in b.batches {
		if !ok {break}
		if batch.pipeline == .Typeset && !typeset_ready {continue}
		if batch_pipeline(r, batch, format, samples, b.shaped) == nil {
			ok = false
		}
	}
	if ok && typeset_ready && !typeset_prepare(r, commands, b, f32(pixels.x) / max(canvas.x, 1)) {
		ok = false
	}
	if ok && !upload(r, commands, b) {
		ok = false
	}
	// A 3D scene is drawn first, in a pass of its own with a depth buffer; the 2D pass then loads what it drew.
	has_scene := len(list.scene.items) > 0
	sorted := make([dynamic]Instance3, context.temp_allocator)
	runs := make([dynamic]Shape_Run, context.temp_allocator)
	groups := make([dynamic]Model_Group, context.temp_allocator)
	glass := make([dynamic]Glass_Draw, context.temp_allocator)
	scene_done := false
	if ok && has_scene {
		if !scene_prepare(r, commands, list, canvas, &sorted, &runs, &groups, &glass) {
			ok = false
		} else if draw_scene3(r, commands, list, target, msaa, format, pixels, canvas, samples, sorted[:], runs[:], groups[:], glass[:]) {
			scene_done = true
		} else {
			ok = false
		}
	}

	bg := list.background
	colour_target := sdl.GPUColorTargetInfo{
		texture     = msaa if msaa != nil else target,
		clear_color = sdl.FColor{bg.r / 255, bg.g / 255, bg.b / 255, bg.a / 255},
		load_op     = .LOAD if scene_done else .CLEAR,
		store_op    = .STORE,
	}
	if msaa != nil {
		colour_target.resolve_texture = target
		colour_target.store_op = .RESOLVE
	}
	// A frame that draws inside a clip shape has a stencil buffer, cleared to 0, that holds the outline of the shape in force.
	stencil_target: sdl.GPUDepthStencilTargetInfo
	stencil_texture_ptr: ^sdl.GPUTexture
	if ok && b.shaped {
		stencil_texture_ptr = stencil_texture(r, pixels.x, pixels.y, samples)
		if stencil_texture_ptr == nil {
			set_error(r, "creating the stencil buffer a clip to a shape needs")
			ok = false
		}
		stencil_target = {texture = stencil_texture_ptr, load_op = .DONT_CARE, store_op = .DONT_CARE, stencil_load_op = .CLEAR, stencil_store_op = .DONT_CARE}
	}
	pass := sdl.BeginGPURenderPass(commands, &colour_target, 1, &stencil_target if stencil_texture_ptr != nil else nil)
	defer sdl.EndGPURenderPass(pass)
	if !ok {
		return false
	}
	uniforms := Frame_Uniforms{canvas_size = canvas}
	gradients := sdl.GPUTextureSamplerBinding{texture = r.gradient_texture, sampler = r.gradient_sampler}
	bound: Pipeline = .Shapes
	bound_blend := Blend_Mode.Normal
	bound_stencil := Stencil_Mode.Off
	have_bound := false
	clipped := false // a scissor smaller than the target is set
	other_bound := false // a sketch's own shader fill was drawn since the batch's pipeline was bound
	scale := f32(pixels.x) / max(canvas.x, 1)
	for batch in b.batches {
		if batch.pipeline == .Typeset && (!typeset_ready || len(r.typeset.draws) == 0) {continue}
		// A batch inside a clip is cut to its box in device pixels; the next batch without
		// one gets the whole target back.
		if batch.clip.on {
			sdl.SetGPUScissor(pass, scissor_for(batch.clip, scale, pixels))
			clipped = true
		} else if clipped {
			sdl.SetGPUScissor(pass, sdl.Rect{0, 0, i32(pixels.x), i32(pixels.y)})
			clipped = false
		}
		if b.shaped {
			sdl.SetGPUStencilReference(pass, batch.reference)
		}
		if !have_bound || batch.pipeline != bound || batch.blend != bound_blend || stencil_mode_of(batch, b.shaped) != bound_stencil {
			bound, bound_blend, have_bound = batch.pipeline, batch.blend, true
			bound_stencil = stencil_mode_of(batch, b.shaped)
			pipeline := batch_pipeline(r, batch, format, samples, b.shaped)
			switch batch.pipeline {
			case .Shapes:
				sdl.BindGPUGraphicsPipeline(pass, pipeline)
				sdl.BindGPUFragmentSamplers(pass, 0, &gradients, 1)
				sdl.PushGPUVertexUniformData(commands, 0, &uniforms, size_of(Frame_Uniforms))
				binding := sdl.GPUBufferBinding{buffer = r.instances.buffer}
				sdl.BindGPUVertexBuffers(pass, 0, &binding, 1)
			case .Paths:
				sdl.BindGPUGraphicsPipeline(pass, pipeline)
				sdl.BindGPUFragmentSamplers(pass, 0, &gradients, 1)
				sdl.PushGPUVertexUniformData(commands, 0, &uniforms, size_of(Frame_Uniforms))
				vertices := sdl.GPUBufferBinding{buffer = r.mesh_vertices.buffer}
				sdl.BindGPUVertexBuffers(pass, 0, &vertices, 1)
				indices := sdl.GPUBufferBinding{buffer = r.mesh_indices.buffer}
				sdl.BindGPUIndexBuffer(pass, indices, ._32BIT)
			case .Text:
				sdl.BindGPUGraphicsPipeline(pass, pipeline)
				fonts := sdl.GPUTextureSamplerBinding{texture = r.font_texture, sampler = r.font_sampler}
				sdl.BindGPUFragmentSamplers(pass, 0, &fonts, 1)
				sdl.PushGPUVertexUniformData(commands, 0, &uniforms, size_of(Frame_Uniforms))
				glyphs := sdl.GPUBufferBinding{buffer = r.glyphs.buffer}
				sdl.BindGPUVertexBuffers(pass, 0, &glyphs, 1)
			case .Typeset:
				sdl.BindGPUGraphicsPipeline(pass, pipeline)
				sdl.PushGPUVertexUniformData(commands, 0, &uniforms, size_of(Frame_Uniforms))
				glyph_vertices := sdl.GPUBufferBinding{buffer = r.typeset.vertex_buffer.buffer}
				sdl.BindGPUVertexBuffers(pass, 0, &glyph_vertices, 1)
				glyph_indices := sdl.GPUBufferBinding{buffer = r.typeset.index_buffer.buffer}
				sdl.BindGPUIndexBuffer(pass, glyph_indices, ._32BIT)
			}
		}
		switch batch.pipeline {
		case .Shapes:
			sdl.DrawGPUPrimitives(pass, 6, u32(batch.count), 0, u32(batch.first))
		case .Paths:
			sdl.DrawGPUIndexedPrimitives(pass, u32(batch.count), 1, u32(batch.first), 0, 0)
		case .Text:
			sdl.DrawGPUPrimitives(pass, 6, u32(batch.count), 0, u32(batch.first))
		case .Typeset:
			for d in r.typeset.draws {
				if d.item < batch.first || d.item >= batch.first + batch.count {continue}
				if item := b.typeset[d.item]; item.shaded {
					// The sketch's own pipeline draws this one; whatever comes next binds its own again.
					if draw_shader_fill(r, commands, pass, list, item, d, format, samples, canvas, stencil_mode_of(batch, b.shaped)) {
						r.stats.draws += 1
					}
					have_bound = false
					other_bound = true
					continue
				}
				if other_bound {
					other_bound = false
					sdl.BindGPUGraphicsPipeline(pass, batch_pipeline(r, batch, format, samples, b.shaped))
					sdl.PushGPUVertexUniformData(commands, 0, &uniforms, size_of(Frame_Uniforms))
					glyph_vertices := sdl.GPUBufferBinding{buffer = r.typeset.vertex_buffer.buffer}
					sdl.BindGPUVertexBuffers(pass, 0, &glyph_vertices, 1)
					glyph_indices := sdl.GPUBufferBinding{buffer = r.typeset.index_buffer.buffer}
					sdl.BindGPUIndexBuffer(pass, glyph_indices, ._32BIT)
				}
				atlas := sdl.GPUTextureSamplerBinding{texture = d.atlas, sampler = r.typeset.sampler_nearest if d.nearest else r.typeset.sampler}
				sdl.BindGPUFragmentSamplers(pass, 0, &atlas, 1)
				sdl.DrawGPUIndexedPrimitives(pass, d.count, 1, d.first, 0, 0)
				r.stats.draws += 1
			}
		}
		r.stats.draws += 1
	}
	return true
}

// Lets go of the textures of the pictures the sketch has let go of since the last frame.
@(private)
release_stale_textures :: proc(r: ^Renderer) {
	for r.released_seen < released_base + len(released_images) {
		id := released_images[r.released_seen - released_base]
		r.released_seen += 1
		if texture, found := r.images[id]; found {
			if texture != nil {
				sdl.ReleaseGPUTexture(r.device, texture)
			}
			delete_key(&r.images, id)
		}
		if gpu, found := r.canvases[id]; found {
			if gpu.fixed && gpu.textures[0] != nil {
				// a mask's texture is drawn into again by a later mask of its size
				if spilled := mask_pool_put(r, gpu.textures[0], gpu.width, gpu.height); spilled != nil {
					sdl.ReleaseGPUTexture(r.device, spilled)
				}
			} else {
				for texture in gpu.textures {
					if texture != nil {
						sdl.ReleaseGPUTexture(r.device, texture)
					}
				}
			}
			delete_key(&r.canvases, id)
		}
	}
}

// The pipeline a batch is drawn with, in the blend it asks for: the program of its
// pipeline, made on first use. Nil, with `r.error` set, when it cannot be made.
@(private)
batch_pipeline :: proc(r: ^Renderer, batch: Batch, format: sdl.GPUTextureFormat, samples: sdl.GPUSampleCount, stenciled: bool) -> ^sdl.GPUGraphicsPipeline {
	program: Program
	switch batch.pipeline {
	case .Shapes:  program = .Shapes
	case .Paths:   program = .Mesh
	case .Text:    program = .Text
	case .Typeset: program = .Typeset
	}
	return get_pipeline(r, program, format, samples, batch.blend, stencil_mode_of(batch, stenciled))
}

// How a batch meets the stencil: not at all when the pass has none, otherwise by what it does to it.
@(private)
stencil_mode_of :: proc "contextless" (batch: Batch, stenciled: bool) -> Stencil_Mode {
	switch {
	case !stenciled:                return .Off
	case batch.stencil == .Write:    return .Write
	case batch.stencil == .Erase:    return .Erase
	case batch.clip.shape != 0:      return .Test
	}
	return .Attached
}

// A clip's box in device pixels, cut to the target: `scale` is device pixels per canvas
// pixel. A box that has no area (or lies outside) is an empty scissor, which draws nothing.
scissor_for :: proc "contextless" (clip: Clip, scale: f32, pixels: [2]u32) -> sdl.Rect {
	x0 := clamp(i32(math.floor(clip.rect[0] * scale)), 0, i32(pixels.x))
	y0 := clamp(i32(math.floor(clip.rect[1] * scale)), 0, i32(pixels.y))
	x1 := clamp(i32(math.ceil(clip.rect[2] * scale)), 0, i32(pixels.x))
	y1 := clamp(i32(math.ceil(clip.rect[3] * scale)), 0, i32(pixels.y))
	return sdl.Rect{x0, y0, max(x1 - x0, 0), max(y1 - y0, 0)}
}

// Draws a frame into a window: acquires its swapchain texture, records the
// frame and presents it. A window the system is not showing (minimised) has no
// texture; that frame is skipped and is not an error.
render_window :: proc(r: ^Renderer, window: ^sdl.Window, canvas: [2]f32, list: ^Command_List, b: ^Batcher) -> bool {
	acquired, ok, _ := acquire_window(r, window, wait = true)
	if !ok {
		return false
	}
	return render_acquired(r, window, &acquired, canvas, list, b)
}

// A window's frame waiting to be drawn: the command buffer and the swapchain texture (nil for a
// window the system is not showing).
Acquired :: struct {
	commands:  ^sdl.GPUCommandBuffer,
	swapchain: ^sdl.GPUTexture,
	size:      [2]u32,
}

// Acquires a window's next swapchain texture. With `wait` it blocks until the display has one;
// without, `ready` is false when it has none yet (too many frames are on their way), and nothing is
// held, so the caller can do other work and ask again. ok is false on an error.
acquire_window :: proc(r: ^Renderer, window: ^sdl.Window, wait := false) -> (acquired: Acquired, ok: bool, ready: bool) {
	commands := sdl.AcquireGPUCommandBuffer(r.device)
	if commands == nil {
		set_error(r, "acquiring a command buffer")
		return {}, false, false
	}
	swapchain: ^sdl.GPUTexture
	width, height: u32
	got := sdl.WaitAndAcquireGPUSwapchainTexture(commands, window, &swapchain, &width, &height) if wait else sdl.AcquireGPUSwapchainTexture(commands, window, &swapchain, &width, &height)
	if !got {
		set_error(r, "acquiring the swapchain texture")
		_ = sdl.CancelGPUCommandBuffer(commands)
		return {}, false, false
	}
	if swapchain == nil && !wait {
		// not yet: give the command buffer back, as nothing was acquired on it
		_ = sdl.CancelGPUCommandBuffer(commands)
		return {}, true, false
	}
	return {commands, swapchain, {width, height}}, true, true
}

// Gives back a texture `acquire_window` gave without drawing anything, as a window that is closing
// does: SDL wants an acquired swapchain texture submitted, and drawing a window being torn down
// would read what is already let go of.
release_acquired :: proc(acquired: ^Acquired) {
	if acquired.commands != nil {
		_ = sdl.SubmitGPUCommandBuffer(acquired.commands)
	}
	acquired^ = {}
}

// Draws a frame into the texture `acquire_window` gave and presents it.
render_acquired :: proc(r: ^Renderer, window: ^sdl.Window, acquired: ^Acquired, canvas: [2]f32, list: ^Command_List, b: ^Batcher) -> bool {
	ok := true
	if acquired.swapchain != nil {
		format := sdl.GetGPUSwapchainTextureFormat(r.device, window)
		// a window's shaders are made ready before its frame is drawn, not when each is first drawn with
		prepare_shaders(r, format)
		ok = render(r, acquired.commands, acquired.swapchain, format, acquired.size, canvas, list, b)
	}
	submitted := sdl.SubmitGPUCommandBuffer(acquired.commands)
	acquired^ = {}
	if !submitted {
		set_error(r, "submitting the frame")
		return false
	}
	return ok
}

// A picture read back from the GPU: 8-bit red, green, blue, alpha per pixel,
// rows from the top.
Image :: struct {
	width, height: int,
	pixels:        []u8,
}

image_destroy :: proc(img: ^Image) {
	delete(img.pixels)
	img^ = {}
}

// Draws the frame into an offscreen texture of `width` x `height` pixels and
// reads it back, for tests and for saving pictures. `canvas` is the logical
// size; for a scale of 2, give a texture twice the canvas. No window is needed.
render_offscreen :: proc(r: ^Renderer, width, height: int, canvas: [2]f32, list: ^Command_List, b: ^Batcher) -> (image: Image, ok: bool) {
	if width <= 0 || height <= 0 {
		return {}, false
	}
	format := sdl.GPUTextureFormat.R8G8B8A8_UNORM
	texture := sdl.CreateGPUTexture(r.device, {
		type                 = .D2,
		format               = format,
		usage                = {.COLOR_TARGET},
		width                = u32(width),
		height               = u32(height),
		layer_count_or_depth = 1,
		num_levels           = 1,
	})
	if texture == nil {
		set_error(r, "creating the offscreen texture")
		return {}, false
	}
	defer sdl.ReleaseGPUTexture(r.device, texture)
	bytes := width * height * 4
	download := sdl.CreateGPUTransferBuffer(r.device, {usage = .DOWNLOAD, size = u32(bytes)})
	if download == nil {
		set_error(r, "creating the download buffer")
		return {}, false
	}
	defer sdl.ReleaseGPUTransferBuffer(r.device, download)

	commands := sdl.AcquireGPUCommandBuffer(r.device)
	if commands == nil {
		set_error(r, "acquiring a command buffer")
		return {}, false
	}
	if !render(r, commands, texture, format, {u32(width), u32(height)}, canvas, list, b) {
		_ = sdl.CancelGPUCommandBuffer(commands)
		return {}, false
	}
	copy_pass := sdl.BeginGPUCopyPass(commands)
	sdl.DownloadFromGPUTexture(
		copy_pass,
		{texture = texture, w = u32(width), h = u32(height), d = 1},
		{transfer_buffer = download, pixels_per_row = u32(width), rows_per_layer = u32(height)},
	)
	sdl.EndGPUCopyPass(copy_pass)
	fence := sdl.SubmitGPUCommandBufferAndAcquireFence(commands)
	if fence == nil {
		set_error(r, "submitting the offscreen frame")
		return {}, false
	}
	waited := sdl.WaitForGPUFences(r.device, true, &fence, 1)
	sdl.ReleaseGPUFence(r.device, fence)
	if !waited {
		set_error(r, "waiting for the offscreen frame")
		return {}, false
	}
	mapped := sdl.MapGPUTransferBuffer(r.device, download, false)
	if mapped == nil {
		set_error(r, "mapping the download buffer")
		return {}, false
	}
	pixels := make([]u8, bytes)
	mem.copy(raw_data(pixels), mapped, bytes)
	sdl.UnmapGPUTransferBuffer(r.device, download)
	return Image{width, height, pixels}, true
}
