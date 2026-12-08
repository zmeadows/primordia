# Dear ImGui

| Source | Version | Git revision |
| --- | --- | --- |
| [L4's Odin bindings](https://gitlab.com/L-4/odin-imgui) | Dear ImGui 1.93.0 | `bbb0a7c6ed72dc80444eee6ce05238b55937dd53` |
| [Dear ImGui](https://github.com/ocornut/imgui) | `v1.93.0-docking` | `b916186e66aa3c02b72c6ca17455516512ed8049` |
| [dear_bindings](https://github.com/dearimgui/dear_bindings) | `DearBindings_v0.27_ImGui_v1.93.0-docking` | `67ede4170679575167aee8c29a5c68931d112d3f` |
| [GLFW](https://github.com/glfw/glfw) | `3.4` headers | `7b6aead9fb88b3623e3b3725ebb42670cbe4c579` |

The Odin files and native C wrappers come from L4's checkout. The four
`native/dcimgui` source and header files match the dear_bindings release hashes.
`native/imgui` contains the matching C++ core and the GLFW and OpenGL3 backends.
The generated C wrappers reference functions in the upstream core
`imgui_demo.cpp` translation unit, which is part of the archive.
`native/glfw` contains the GLFW headers used to compile the backend. The
application and backend use the same system GLFW 3.4 through Odin's `vendor:glfw`.

The Linux foreign imports point at `build/libimgui.a` and link `libdl` for
the backend's OpenGL loader. The Just recipe selects Clang's GNU C++ headers.
The resulting archive links with GLFW and the usual C libraries, so L4's
explicit `libc++` import is removed. The other Odin changes are tabs for four
OpenGL3 struct fields and explicit C calling convention for `GetRenderState`.
The upstream GLFW backend detects Wayland and X11 support at compile time
using the system Wayland, Xlib and Xrandr development headers.

To update, select an L4 revision that passes the project's Odin diagnostics.
Copy its Odin files and matching C wrappers and the core, backends and GLFW
headers pinned by its `build.py`. If the Odin files need regeneration, run
L4's `gen_odin.py` in the upstream checkout with the public and internal
`dcimgui_nodefaultargfunctions` JSON from the corresponding dear_bindings
release. Copy the applicable licenses, reapply the local adjustments above
and validate a clean application build. Normal builds compile the vendored
sources through Just.
