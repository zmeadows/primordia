package program

import "core:fmt"
import "vendor:glfw"

import "../../vendor/imgui"
import imgui_glfw "../../vendor/imgui/imgui_impl_glfw"
import imgui_opengl3 "../../vendor/imgui/imgui_impl_opengl3"

// Call with the window's OpenGL context current and application callbacks installed.
gui_create :: proc(window: glfw.WindowHandle) -> (gui: ^imgui.Context) {
	imgui.CHECKVERSION()
	imgui_context := imgui.CreateContext()
	if imgui_context == nil {
		fmt.eprintln("Could not create the Dear ImGui context")
		return nil
	}
	defer if gui == nil do imgui.DestroyContext(imgui_context)
	imgui.GetIO().IniFilename = nil

	// The GLFW backend chains the existing callbacks and restores them at shutdown.
	if !imgui_glfw.InitForOpenGL(window, true) {
		fmt.eprintln("Could not initialize the Dear ImGui GLFW backend")
		return nil
	}
	defer if gui == nil do imgui_glfw.Shutdown()

	if !imgui_opengl3.Init("#version 460 core") {
		fmt.eprintln("Could not initialize the Dear ImGui OpenGL backend")
		return nil
	}
	defer if gui == nil do imgui_opengl3.Shutdown()

	if !imgui_opengl3.CreateDeviceObjects() {
		fmt.eprintln("Could not create the Dear ImGui OpenGL resources")
		return nil
	}
	return imgui_context
}

gui_destroy :: proc(gui: ^imgui.Context) {
	imgui_opengl3.Shutdown()
	imgui_glfw.Shutdown()
	imgui.DestroyContext(gui)
}

gui_begin_frame :: proc() {
	imgui_opengl3.NewFrame()
	imgui_glfw.NewFrame()
	imgui.NewFrame()
}

gui_render :: proc() {
	imgui.Render()
	imgui_opengl3.RenderDrawData(imgui.GetDrawData())
}
