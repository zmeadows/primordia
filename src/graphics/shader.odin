package graphics

import "core:fmt"
import gl "vendor:OpenGL"

// Requires a current OpenGL context. Returns zero on failure. The caller owns
// the linked program and releases it with gl.DeleteProgram.
compute_program_create :: proc(source: string) -> u32 {
	if len(source) == 0 || len(source) > int(max(i32)) {
		fmt.eprintfln("Invalid compute shader source length: %d bytes", len(source))
		return 0
	}

	shader := gl.CreateShader(gl.COMPUTE_SHADER)
	if shader == 0 {
		fmt.eprintfln("OpenGL could not create a compute shader")
		return 0
	}
	defer gl.DeleteShader(shader)

	source_data := cstring(raw_data(source))
	source_length := i32(len(source))
	gl.ShaderSource(shader, 1, &source_data, &source_length)
	gl.CompileShader(shader)

	compiled: i32
	gl.GetShaderiv(shader, gl.COMPILE_STATUS, &compiled)
	if compiled == 0 {
		capacity, written: i32
		gl.GetShaderiv(shader, gl.INFO_LOG_LENGTH, &capacity)
		log := make([]u8, capacity)
		defer delete(log)
		gl.GetShaderInfoLog(shader, capacity, &written, raw_data(log))
		fmt.eprintfln("Compute shader compilation failed: %s", string(log[:written]))
		return 0
	}

	program := gl.CreateProgram()
	if program == 0 {
		fmt.eprintfln("OpenGL could not create a compute program")
		return 0
	}
	gl.AttachShader(program, shader)
	gl.LinkProgram(program)
	gl.DetachShader(program, shader)

	linked: i32
	gl.GetProgramiv(program, gl.LINK_STATUS, &linked)
	if linked == 0 {
		capacity, written: i32
		gl.GetProgramiv(program, gl.INFO_LOG_LENGTH, &capacity)
		log := make([]u8, capacity)
		defer delete(log)
		gl.GetProgramInfoLog(program, capacity, &written, raw_data(log))
		fmt.eprintfln("Compute program linking failed: %s", string(log[:written]))
		gl.DeleteProgram(program)
		return 0
	}

	return program
}
