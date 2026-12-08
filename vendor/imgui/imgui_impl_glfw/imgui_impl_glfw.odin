package imgui_impl_glfw

import "vendor:glfw"

foreign import lib { "../../../build/libimgui.a", "system:dl" }

// imgui_impl_glfw.h
// Last checked `v1.93.0-docking` (5fe48b6)
@(link_prefix="ImGui_ImplGlfw_")
foreign lib {
	InitForOpenGL :: proc(window: glfw.WindowHandle, install_callbacks: bool) -> bool ---
	InitForVulkan :: proc(window: glfw.WindowHandle, install_callbacks: bool) -> bool ---
	InitForOther  :: proc(window: glfw.WindowHandle, install_callbacks: bool) -> bool ---
	Shutdown      :: proc() ---
	NewFrame      :: proc() ---

	// GLFW callbacks install
	// - When calling Init with 'install_callbacks=true': ImGui_ImplGlfw_InstallCallbacks() is called. GLFW callbacks will be installed for you. They will chain-call user's previously installed callbacks, if any.
	// - When calling Init with 'install_callbacks=false': GLFW callbacks won't be installed. You will need to call individual function yourself from your own GLFW callbacks.
	InstallCallbacks :: proc(window: glfw.WindowHandle) ---
	RestoreCallbacks :: proc(window: glfw.WindowHandle) ---

	// GLFW callbacks options:
	// - Set 'chain_for_all_windows=true' to enable chaining callbacks for all windows (including secondary viewports created by backends or by user)
	SetCallbacksChainForAllWindows :: proc(chain_for_all_windows: bool) ---

	// GLFW callbacks (individual callbacks to call yourself if you didn't install callbacks)
	WindowFocusCallback :: proc(window: glfw.WindowHandle, focused: i32) --- // Since 1.84
	CursorEnterCallback :: proc(window: glfw.WindowHandle, entered: i32) --- // Since 1.84
	CursorPosCallback   :: proc(window: glfw.WindowHandle, x: f64, y: f64) --- // Since 1.87
	MouseButtonCallback :: proc(window: glfw.WindowHandle, button: i32, action: i32, mods: i32) ---
	ScrollCallback      :: proc(window: glfw.WindowHandle, xoffset: f64, yoffset: f64) ---
	KeyCallback         :: proc(window: glfw.WindowHandle, key: i32, scancode: i32, action: i32, mods: i32) ---
	CharCallback        :: proc(window: glfw.WindowHandle, c: u32) ---
	MonitorCallback     :: proc(monitor: glfw.MonitorHandle, event: i32) ---

	// GLFW helpers
	Sleep                     :: proc(milliseconds: i32) ---
	GetContentScaleForWindow  :: proc(window: glfw.WindowHandle) -> f32 ---
	GetContentScaleForMonitor :: proc(monitor: glfw.MonitorHandle) -> f32 ---
}
