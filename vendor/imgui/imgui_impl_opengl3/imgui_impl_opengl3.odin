package imgui_impl_opengl3

import imgui "../"

foreign import lib { "../../../build/libimgui.a", "system:dl" }

// imgui_impl_opengl3.h
// Last checked `v1.93.0-docking` (a3f3e49)
@(link_prefix="ImGui_ImplOpenGL3_")
foreign lib {
	// Backend API
	Init           :: proc(glsl_version: cstring = nil) -> bool ---
	Shutdown       :: proc() ---
	NewFrame       :: proc() ---
	RenderDrawData :: proc(draw_data: ^imgui.DrawData) ---

	// (Optional) Called by Init/NewFrame/Shutdown
	CreateDeviceObjects  :: proc() -> bool ---
	DestroyDeviceObjects :: proc() ---

	// (Advanced) Use e.g. if you need to precisely control the timing of texture updates (e.g. for staged rendering), by setting ImDrawData::Textures = nullptr to handle this manually.
	UpdateTexture :: proc(tex: ^imgui.TextureData) ---

	// (Advanced) Specify clip origin, same value as glClipControl() or 0 for auto-detection.
	SetClipOrigin :: proc(gl_clip_origin: u32) ---
}

// [BETA] Selected render state data shared with callbacks.
// This is temporarily stored in GetPlatformIO().Renderer_RenderState during the ImGui_ImplOpenGL3_RenderDrawData() call.
// (Please open an issue if you feel you need access to more data)
RenderState :: struct {
	UseBindSampler: bool,
	UseTexParameterFilter: bool,
	CurrentSampler: u32,                 // (GLuint) Used if UseBindSampler == true (and are available), otherwise always 0
	CurrentTexParameterFilter: u32,      // (GLuint) Used if UseTexParameterFilter == true
}

@(link_prefix="ImGui_ImplOpenGL3_")
foreign lib {
	GetRenderState :: proc "c" () -> ^RenderState ---
}
