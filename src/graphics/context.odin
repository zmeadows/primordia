package graphics

import "core:fmt"
import gl "vendor:OpenGL"
import "vendor:glfw"

// Call on the main thread with GLFW uninitialized. On success, the caller owns
// GLFW and the returned window until context_destroy. On failure, returns nil.
// The default is a hidden context for offscreen work. A visible window has a
// fixed size in screen coordinates, which tiling compositors such as sway float.
context_create :: proc(
	visible := false,
	width: i32 = 1,
	height: i32 = 1,
	title: cstring = "Primordia",
) -> glfw.WindowHandle {
	if !glfw.Init() {
		description, code := glfw.GetError()
		fmt.eprintfln("GLFW initialization failed (%#x): %s", code, description)
		return nil
	}

	MAJOR :: 4
	MINOR :: 6
	glfw.WindowHint(glfw.CONTEXT_VERSION_MAJOR, MAJOR)
	glfw.WindowHint(glfw.CONTEXT_VERSION_MINOR, MINOR)
	glfw.WindowHint(glfw.OPENGL_PROFILE, glfw.OPENGL_CORE_PROFILE)
	glfw.WindowHint(glfw.VISIBLE, b32(visible))
	glfw.WindowHint(glfw.RESIZABLE, false)

	window := glfw.CreateWindow(width, height, title, nil, nil)
	if window == nil {
		description, code := glfw.GetError()
		fmt.eprintfln("GLFW could not create an OpenGL %d.%d core context (%#x): %s", MAJOR, MINOR, code, description)
		glfw.Terminate()
		return nil
	}

	glfw.MakeContextCurrent(window)
	if glfw.GetCurrentContext() != window {
		description, code := glfw.GetError()
		fmt.eprintfln("GLFW could not make the OpenGL context current (%#x): %s", code, description)
		context_destroy(window)
		return nil
	}

	gl.load_up_to(MAJOR, MINOR, glfw.gl_set_proc_address)
	if gl.impl_GetString == nil || gl.impl_GetError == nil {
		fmt.eprintfln("OpenGL loader could not resolve glGetString or glGetError")
		context_destroy(window)
		return nil
	}
	return window
}

// Call on the main thread with the handle returned by a successful context_create.
context_destroy :: proc(window: glfw.WindowHandle) {
	glfw.DestroyWindow(window)
	glfw.Terminate()
}

// Use gl.impl_* throughout a checked group. The debug wrappers (even
// gl.GetError) drain the flags themselves. Any pending error fails the
// group. This checks submission, not completion or numerical validity.
gl_succeeded :: proc(operation: string) -> bool {
	ok := true
	for {
		err := gl.impl_GetError()
		if err == gl.NO_ERROR do return ok
		fmt.eprintfln("OpenGL error %#x while %s", err, operation)
		ok = false
	}
}
