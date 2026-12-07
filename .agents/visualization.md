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
  and color exactly. The grayscale trivial state (A = 1, B = 0) is black, like
  the letterbox, so layout checks need a non-trivial initial condition.
- Under sway, GLFW never reports a window as iconified. A hidden window (for
  example, in sway's scratchpad) blocks in `SwapBuffers` with swap interval 1
  until it is shown again.
- GLFW's libdecor plugin prints `Gtk-WARNING ... gtk_disable_setlocale()` on
  Wayland, including in the hidden-context tests. It is harmless.
