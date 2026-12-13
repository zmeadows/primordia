# Visualization

## Mathematical field

- The visualization owns one viewport-aligned RG32F field. R is the
  normalized signal (signed or unsigned) and G is local mathematical
  confidence. Reserve `(0, -1)` for invalid evaluations or normalization.
  Valid confidence is in [0, 1]. The squared Hill ratio can underflow to
  zero, so even `(0, 0)` is valid. Normalize valid signals at any confidence.
  Artistic shading treats invalid samples as zero signal and zero confidence
  for color and blending. It resolves colors in linear light and encodes
  for a framebuffer with `GL_FRAMEBUFFER_SRGB` disabled.
- Rates use the instantaneous lattice operator and the Euler parameters:
  round f and k individually, then add in FP32. The Phase 2.1 prototype
  rounded the canonical f+k once. Frozen Kappa differs by one FP32 ulp in
  that sum, which shows up near hard logarithmic floors and nodal lines.
  Equilibrium references are canonical FP64, split before the shader
  reconstructs concentration differences.
- Native-resolution axes need a scale of exactly one. A division lowered
  to a reciprocal in the shader could move native centers off their knots.
  The host rounds the scale before dispatch. Geometry uses cubic B-spline
  derivatives in cell units and masks invalid samples only within their
  local support. The storage precision limits weak signals even when their
  confidence is one, as seen on Eta below the provisional 1e-7 activity floor.
- Linear, logarithmic and asinh normalization preserve sign for signed
  observables. `visualization.update` receives mathematical configuration
  and sampling. Shader selection and settings reach only `visualization.draw`.
  Field storage is
  eight bytes per sample, so 4×4 at 2560×1440 is 450 MiB. Automatic sampling
  lowers its factor if needed to fit the GL dimension limit. A rejected size
  or allocation leaves the viewport blank with an error in the sidebar.

## GL ownership and failure

- Keep partial construction local. Odin evaluates return values before
  deferred cleanup, so returning a provisional owner on failure can hand
  the caller names already deleted by the defer.
- Within a checked operation use raw GL entry points through
  `graphics.gl_succeeded`. Even one debug wrapper in between drains pending
  errors. Check the first writable image binding before dispatch because
  a failed bind can leave another owner's image selected. Publish the field
  key only after dispatch and barriers pass. Shading failure leaves the
  mathematical cache usable.
- Simulation identity and concentration changes are outside the field key.
  The application invalidates on recreation and Euler submission. An export
  invalidates before each render because its source can advance between frames.
- Same-frame visualization can sample a successfully submitted Euler batch.
  Only successful timer retrieval credits its steps and endpoint. Failure
  retires the GPU owner and timer, since any earlier state may already be
  overwritten. Restart or edit settings to recreate. GL checks cannot
  establish numerical validity or recover a lost or undefined context.

## Scientific Visualization

- Palette stops and picker colors are sRGB. Native hex editing can yield a
  negative component (e.g. `#-1FF80`). Validate before live preview so Cancel
  and Done always operate on valid colors. The renderer stores decoded stops
  and interpolates them in FP32. Hardware linear filtering on Radeon with Mesa
  introduces interpolation quantization, most noticeable with widely spaced
  stops. Texture rows retain each palette's original sample count. Palette
  lookup, contours and confidence blending precede sample resolution.
  ImGui interpolates display-encoded colors. Use the original dense stops
  as gradient vertices to avoid smearing sharp transitions, and sample
  sparse ramps more finely to approximate linear-light interpolation.
- The nearest level in signal space can be absent locally, leaving gaps
  in thick strokes. Probe adjacent samples and endpoints in four axial
  directions for either boundary of the containing interval. Rank exits
  by estimated spatial distance and bisect one bracket. At exact levels,
  search through equality to the plateau edge. A wide centered gradient
  alone missed clipped ramps and overpainted plateaus.
- In all interpretations skip invalid centers and reject invalid probes
  during search or bisection. Interpolate only adjacent valid samples.
  Project onto the estimated normal, using axial distance if a transverse
  tap is invalid. A rejected bracket can lose another crossing, a narrow
  ridge can fall between probes and a real stroke can reach across an
  unprobed invalid hole. Exhaustive tracing and exact unions would give
  up the bounded probe count and logarithmic bisection cost.
- On developed Kappa at 256², two-sided search greatly reduced thick-stroke
  gaps with slightly more error in some thin cases. At 768² on an RX 6900 XT
  with Mesa 25.0.7, contour draws cost about 0.02 ms more at 2×2 and ran
  4–10% faster at 4×4. An extra midpoint probe recovered a ridge but increased
  cost and more than doubled mean absolute error at 20 levels, 2×2, 4 px.
  Keep the uniform contour gate separate from center validity and fetch
  normal taps independently. Combining the gate and short-circuiting reads
  more than doubled 4×4 palette-only time in qualification.

## Visualization sidebar

- The sidebar edits preset values spanning the mathematical and artistic
  stages. Sampling stays separate from preset comparison and restoration.
  The visualization package remains the authority for observable classification
  and for accepting limits, midpoints and references; the sidebar adds only
  text parsing, step buttons and the policy that crossing ordered limits
  moves the other limit, keeping a linear window's width or a logarithmic
  range's ratio. Stepped values take the same validation as entered text.
- Field update and rendering take place before sidebar edits so a preset's
  two stages first appear together on the next frame. The sidebar reports
  errors and effective sampling from the completed update. Equilibrium
  rates come from the live simulation.

## Numeric editing and shortcuts

- Only Enter submits numeric text. With `LiveEditOnInputText` off, ImGui can
  still write on blur. Trust `EnterReturnsTrue` and discard the scratch buffer
  otherwise. Escape and loss of focus abandon drafts. ImGui retains active
  items across OS focus loss, so the unfocused frame displays the committed
  value with a different ID so ImGui retires the editable widget.
- Step buttons act immediately on committed values. Each rejection stores
  only a lasting reason for its field. Confirmation (even unchanged), explicit
  replacement or loss of relevance resolves it. Derive the displayed current
  value from settings, since another control may have changed it. Playback
  still uses committed settings. See [export eligibility](video_export.md#export-eligibility).
- Check keyboard capture after NewFrame. Suppress shortcuts on both native
  mouse presses and the frame ImGui delivers them. GUI-02 remains deferred.
  Delivery of the final character around a focus transfer remains unreliable.
- `InputScalar` silently takes a numeric prefix through `sscanf` (`1.2.3` as
  1.2, `1e` as 1, `0x10` as 10), reads `1,5` as 1.5 through
  `LocalizeDecimalPoint`, wraps `-1` to 2^64-1 and saturates overflow for
  U64, and silently discards unparsable text. Its 64-byte buffer also
  truncated a long pasted number into another number. `strconv.parse_int`
  accepts signs and `_` separators (`1_024`). Noto Sans lacks ∂, ∇, − and ≤.
- ImGui character filters also change text silently, typed or pasted:
  `CharsScientific` and `CharsNoBlank` read `1e−3` (Unicode minus) as 1e3 and
  `1 2` as 12, and single-line fields drop pasted control characters other
  than line breaks before any flag or callback sees them (`1<Tab>2` as 12).
  Number fields therefore filter nothing, the clipboard getter pastes control
  characters as spaces, and `parse_number` checks the full syntax before
  `strtod`. This build stores characters beyond U+FFFF as U+FFFD, which the
  parser rejects.
- Reject a nonzero significand converted to zero by `strtod` and a nonzero
  FP64 value lost on the FP32 round trip. Inspect magnitude bits because
  subnormals can compare equal to zero. Model and field constraints still
  apply independently.
- ImGui truncates an overflowing insertion before the UTF-8 character that
  straddles the buffer's end (`STB_TEXTEDIT_INSERTCHARS`), so a full buffer
  does not mark truncated text: a 126-byte number followed by a pasted `−`
  once arrived as 126 bytes and was accepted. `ImTextFindValidUtf8CodepointEnd`
  also drops a whole U+FFFD ending exactly at the boundary, since it treats
  that character as invalid. Either way truncation backs up at most 3 bytes,
  so number fields keep more than 3 bytes of headroom beyond the longest
  accepted text.

## Window validation (sway 1.10, GLFW 3.4, Mesa 25.0.7, 2026-12)

Obtain approval before launching or terminating a compositor (see `AGENTS.md`).

- A nested headless sway is an isolated Wayland display that still renders on
  the physical GPU, with any output scale for HiDPI checks and no focus theft
  from the desktop: `WLR_BACKENDS=headless WLR_LIBINPUT_NO_DEVICES=1 sway -c
  <config>`, with `output HEADLESS-1 mode 1600x1000 scale 2` and floating
  windows in the config. Resize through its own `SWAYSOCK` with
  `swaymsg '[title="Primordia"] resize set W H'`, and capture with `grim` on
  its `WAYLAND_DISPLAY`. With `xwayland enable`, setting `DISPLAY` and
  unsetting `WAYLAND_DISPLAY` exercises GLFW's X11 path.
- A nested sway inherits the session's
  `SWAYSOCK`, `I3SOCK`, `WAYLAND_DISPLAY` and `DISPLAY`. Unset them for
  startup and pass only the nested instance's reported socket and display
  to clients and `swaymsg`. Terminate only the verified nested PID. In
  December 2026, `swaymsg exit` to a socket picked by `ls -t` ended the
  real session.
- Reading the back buffer with `glReadPixels` before swapping checks layout
  and color exactly. The trivial state's B concentration is uniformly black,
  so use a nontrivial initial condition to distinguish the field from the
  dark letterbox.
- Under sway, GLFW never reports a window as iconified. A hidden window (for
  example, in sway's scratchpad) blocks in `SwapBuffers` with swap interval 1
  until it is shown again.
- GLFW's libdecor plugin prints `Gtk-WARNING ... gtk_disable_setlocale()` on
  Wayland, including in the hidden-context tests. It is harmless.

## Hidden-window interface validation (Dear ImGui 1.93, 2026-12)

- A scripted copy of the application can run with a hidden window and no
  separate compositor. Queue input with `ImGuiIO_AddMousePosEvent`,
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
  use an observable state such as an evolved simulation for lifecycle checks.
- Routing the GUI's widget calls through recording wrappers in a patched copy
  locates real widgets and the labels drawn each frame without changing the
  GUI. ImGui delays tooltips in real time, so wait about 150 uncapped frames.
- `imgui_glfw.KeyCallback` delivers synthetic keys to both ImGui and the
  application's chained callback. `AddInputCharactersUTF8` replaced width
  and f text but failed to replace the 20-digit seed text in this harness
  while the seed was an `InputScalar`; the cause was unresolved. The
  `InputText` seed field replaced it in a headless harness.
- Widgets can also be driven without any window: an ImGui context with the
  default font and `RendererHasTextures` set runs `NewFrame` and `Render`
  without a backend, and a temporary `@(test)` file in `src/program`, run
  with `odin test src/program`, reaches the package's widget procedures.

## Interactive integration

### Euler timestep

The application uses `dt = 1 / (1 + D_max)` and aims for 900 simulated time units per second.
This keeps dt = 0.5 at D_max = 1 and adds margin for reaction at weak diffusion. The
pure-diffusion bound 1.25/D_max omits the reaction Jacobian. At D_max = 1, the candidate
`1 / max(1, D_max)` made zero-feed/kill runs settle artificially low (mean B 0.67–0.81 versus
0.87–1.0) or become nonfinite. As B approaches 1, the A decay rate includes B² in addition to
1.6 D_A, enough to exceed the Euler bound at dt = 1. The former constant dt = 0.5 also
diverged in the explicit s ≥ 2 cases tested.

In 462 temporary 256² GPU runs to t = 10,000, the adopted rule stayed finite across the tested
presets and diffusion ratios, including sharp starts. For weaker diffusion, raising dt above
0.5 increased early max error from 0.03–0.06 to 0.10–0.15 at t = 1 against a run with dt/16.
Later pattern statistics were generally similar, with sensitive exceptions. Spirals seeded
from a single square at r = 2, s = 2 died between t = 2000 and 5000 in FP64 at dt =
0.0125–0.16 and survived at dt = 0.2. FP32 and FP64 spirals with boundary seeds differed
completely by t = 10,000 at the same dt. Long-horizon pattern agreement cannot qualify an
application timestep on its own. The exact sweep and its other exceptions are in
`git show 708e34f1c56bfbfec4626c69993ca803f69f2d1f:.agents/benchmark_research.md`, under
Application timestep.

### Scheduling measurements

RX 6900 XT, Mesa 25.0.7, December 2026. Measured in a hidden context with a 60 Hz swap
emulated by sleeping, excluding compositor effects.

- The former scheduler's per-frame demand at 1440x1440, s = 7
  (4,500 Euler steps for its 0.1 s frame credit) took 3.3 ms to submit
  and 124.5 ms to complete.
- At `INTEGRATION_SHARE` 0.5, every acceptance workload, from 256x256 to
  4096x4096, held 60 FPS with p99 frames of 16.7 ms and batches of at most
  9 ms. 1440x1440, s = 7 measured about 45 us per step: 230 simulated time
  per second and 24,000 MCUPS. The benchmark's full-load rate implies about
  29 us. Lower clocks at half duty are a hypothesis (clocks were unmeasured).
- Very small timesteps on small grids (256x256 at s = 20 and 64x64 at s = 30) are
  bound by CPU submission at 1.5-2 us per step, which is why the step cost is
  the larger of a batch's GPU and submission times. Single submissions
  occasionally took 15 ms.
