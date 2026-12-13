package graphics

import "core:fmt"
import gl "vendor:OpenGL"

// Requires a current OpenGL context. Returns zero on failure. The caller owns
// the linked program and releases it with gl.DeleteProgram.
compute_program_create :: proc(source: string) -> u32 {
	shader := shader_compile(gl.COMPUTE_SHADER, "compute", source)
	if shader == 0 do return 0
	defer gl.DeleteShader(shader)

	return program_link({shader}, "compute")
}

// Requires a current OpenGL context. Returns zero on failure. The caller owns
// the linked program and releases it with gl.DeleteProgram.
render_program_create :: proc(vertex_source, fragment_source: string) -> u32 {
	vertex_shader := shader_compile(gl.VERTEX_SHADER, "vertex", vertex_source)
	if vertex_shader == 0 do return 0
	defer gl.DeleteShader(vertex_shader)

	fragment_shader := shader_compile(gl.FRAGMENT_SHADER, "fragment", fragment_source)
	if fragment_shader == 0 do return 0
	defer gl.DeleteShader(fragment_shader)

	return program_link({vertex_shader, fragment_shader}, "render")
}

// Returns zero on failure. The caller owns the compiled shader.
@(private)
shader_compile :: proc(stage: u32, stage_name: string, source: string) -> u32 {
	if len(source) == 0 || len(source) > int(max(i32)) {
		fmt.eprintfln("Invalid %s shader source length: %d bytes", stage_name, len(source))
		return 0
	}

	shader := gl.impl_CreateShader(stage)
	if !gl_succeeded("creating a shader") || shader == 0 {
		if shader != 0 do gl.DeleteShader(shader)
		fmt.eprintfln("OpenGL could not create a %s shader", stage_name)
		return 0
	}

	source_data := cstring(raw_data(source))
	source_length := i32(len(source))
	gl.impl_ShaderSource(shader, 1, &source_data, &source_length)
	gl.impl_CompileShader(shader)

	compiled: i32
	gl.impl_GetShaderiv(shader, gl.COMPILE_STATUS, &compiled)
	if !gl_succeeded("compiling a shader") || compiled == 0 {
		log: [4096]u8
		written: i32
		gl.impl_GetShaderInfoLog(shader, len(log), &written, raw_data(&log))
		_ = gl_succeeded("reading the shader log")
		fmt.eprintfln("The %s shader failed to compile: %s", stage_name, string(log[:written]))
		gl.DeleteShader(shader)
		return 0
	}

	return shader
}

// Returns zero on failure. The shaders remain owned by the caller; the linked
// program does not need them once linking completes.
@(private)
program_link :: proc(shaders: []u32, program_name: string) -> u32 {
	program := gl.impl_CreateProgram()
	if !gl_succeeded("creating a program") || program == 0 {
		if program != 0 do gl.DeleteProgram(program)
		fmt.eprintfln("OpenGL could not create a %s program", program_name)
		return 0
	}
	for shader in shaders do gl.impl_AttachShader(program, shader)
	gl.impl_LinkProgram(program)
	for shader in shaders do gl.impl_DetachShader(program, shader)

	linked: i32
	gl.impl_GetProgramiv(program, gl.LINK_STATUS, &linked)
	if !gl_succeeded("linking a program") || linked == 0 {
		log: [4096]u8
		written: i32
		gl.impl_GetProgramInfoLog(program, len(log), &written, raw_data(&log))
		_ = gl_succeeded("reading the program log")
		fmt.eprintfln("The %s program failed to link: %s", program_name, string(log[:written]))
		gl.DeleteProgram(program)
		return 0
	}

	return program
}
