# Visualization

## Window validation (sway 1.10, GLFW 3.4, Mesa 25.0.7, 2026-12)

- A nested headless sway is an isolated Wayland display that still renders on
  the physical GPU, with any output scale for HiDPI checks and no focus theft
  from the desktop: `WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 sway -c
  <config>`, with `output HEADLESS-1 mode 1600x1000 scale 2` and floating
  windows in the config. Resize through its own `SWAYSOCK` with
  `swaymsg '[title="Primordia"] resize set W H'`, and capture with `grim` on
  its `WAYLAND_DISPLAY`. With `xwayland enable`, setting `DISPLAY` and
  unsetting `WAYLAND_DISPLAY` exercises GLFW's X11 path.
- Isolate it from the desktop session. A nested sway inherits the session's
  `SWAYSOCK`, `I3SOCK`, `WAYLAND_DISPLAY` and `DISPLAY`; start it with them
  unset, and give clients and `swaymsg` only the socket and display that
  instance reports. Stop it by killing its own PID, never with `swaymsg exit`:
  in 2026-12 an exit sent to a socket guessed with `ls -t` ended the real
  session.
- Reading the back buffer with `glReadPixels` before swapping checks layout
  and color exactly. The grayscale trivial state (A = 1, B = 0) is uniform
  black, which is hard to tell from the dark letterbox, so layout checks need
  a non-trivial initial condition.
- Under sway, GLFW never reports a window as iconified. A hidden window (for
  example, in sway's scratchpad) blocks in `SwapBuffers` with swap interval 1
  until it is shown again.
- GLFW's libdecor plugin prints `Gtk-WARNING ... gtk_disable_setlocale()` on
  Wayland, including in the hidden-context tests. It is harmless.

## Interface validation without a display (Dear ImGui 1.93, 2026-12)

- A scripted copy of the application can run with a hidden window and no
  compositor: queue input with `ImGuiIO_AddMousePosEvent`,
  `AddMouseButtonEvent`, `AddInputCharactersUTF8` and `AddKeyEvent` before
  `NewFrame`, a few frames apart because ImGui trickles queued events, and
  locate widgets with `GetItemRectMin/Max`. The GLFW backend leaves the mouse
  alone in an unfocused window. Move the mouse away before capturing, since
  tooltips extend over the simulation.
- A hidden Wayland window that never swaps keeps its first back buffer size
  after `SetWindowSize`, so reads beyond it are invalid. Render into an FBO of
  the framebuffer size instead. Sizing it to twice the window and setting
  `io.DisplayFramebufferScale` to 2 after the GLFW backend's `NewFrame`
  emulates a HiDPI output, including font rasterization.
- Without vsync, such a harness runs many frames per simulation step, so
  lifecycle checks should wait for state, such as an evolved simulation, rather
  than for a frame count.

## Interactive integration scheduling (RX 6900 XT, Mesa 25.0.7, 2026-12)

Measured in a hidden context with a 60 Hz swap emulated by sleeping, so
compositor effects are excluded.

- Submission time says nothing about GPU time. The former scheduler's
  per-frame demand at 1440x1440, s = 7 (4,500 Euler steps for its 0.1 s frame
  credit) took 3.3 ms to submit and 124.5 ms to complete.
- At `INTEGRATION_SHARE` 0.5, every acceptance workload, from 256x256 to
  4096x4096, held 60 FPS with p99 frames of 16.7 ms and batches of at most
  9 ms. 1440x1440, s = 7 measured about 45 us per step: 230 simulated time
  per second and 24,000 MCUPS. The benchmark's full-load rate implies about
  29 us; the GPU probably clocks lower at half duty (clocks not measured).
- Very small timesteps on small grids (256x256, s = 20; 64x64, s = 30) are
  bound by CPU submission at 1.5-2 us per step, which is why the step cost is
  the larger of a batch's GPU and submission times. Single submissions
  occasionally took 15 ms.
- In the scripted interface harness, `imgui_glfw.KeyCallback` delivers
  synthetic keys to both ImGui and the application's chained callback.
  Characters queued with `AddInputCharactersUTF8` did not replace the
  20-digit seed field's text, though they did in the width and f fields
  (unexplained).
