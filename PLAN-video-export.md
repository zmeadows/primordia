# Primordia — Video export

Phases 1 and 2 were independently accepted at `445f913` and `78b9069`. Phase 3 qualification is complete locally and awaits independent final review.

## 1. Objective and workflow

Add polished, configurable offline video export of the reaction–diffusion simulation. Match the existing image export experience while preserving the original simulation, numerical behavior of interactive playback, and the existing visualization pipeline. The exported video runs on its own simulated-time schedule, independent of interactive speed or render throughput. Aim for broad playback compatibility, high visual quality, bounded resources, and low lifetime maintenance.

This is a user-authorized, temporary exception to the repository's planning-document policy. Keep this file at the repository root, tracked and committed. It is the working design and phase record; do not create parallel plans or persistent validation logs. Follow the applicable `AGENTS.md` files and global engineering instructions. Read relevant `.agents/` notes (especially application fidelity, benchmark research, and visualization), and inspect the actual implementation before making changes. Establish the local revision and working-tree state before each phase. Preserve unrelated user work and leave the owner-controlled task list untouched.

Work directly on local `main`. The user authorizes as many local commits as useful, following repository commit conventions. Do not push, rewrite history, discard unrelated changes, or open a PR. The user will push review revisions. At the end of each phase, commit the implementation and the updated plan, report the starting and ending revisions, working-tree status, validation and limitations, and **stop for independent review and explicit authorization before starting the next phase**. A review may require corrections within the phase. Completion by the implementing agent is not acceptance by the reviewer. Commit useful intermediate steps freely; a commit is not itself a phase boundary.

### Decision authority

The feature contracts and architectural boundaries in this document are binding for the planned implementation unless the owner approves a change. The concrete representations, procedure names, file splits, algorithms within the provisional timing policy, and internal preset parameters are design suggestions or implementation discretion, not requirements to reproduce a sketch. Inspect alternatives and choose the simplest coherent implementation. Record material deviations, rationale, and validation in this file; ordinary implementation choices need no approval. Pause before a consequential change in user-visible semantics, numerical method/precision, scope, dependency, supported profiles, or ownership boundary. Do not add permanent tests without explicit prior approval. The owner approved FFmpeg as an optional runtime executable for Phase 2. No additional dependencies or automatic installation are authorized.

## 2. Architecture and scope

Use existing production GPU integration and visualization. No competing solver, shaders, numerical model, or rendering implementation. Keep `rds` independent of graphics; the CPU reference and benchmarks remain separate. Video export orchestrates shared operations; neither the numerical nor visualization package knows about video, and FFmpeg knows nothing about simulation, OpenGL, or ImGui. Keep the main loop responsible for application coordination, not codec or export-job internals. No generic simulation interfaces, media framework, job manager, resource pool, runtime polymorphism, generic subprocess library, speculative keyframe infrastructure, or parallel build system. Favor direct, coherent procedural code and explicit resource lifetimes over small wrappers and excessive decomposition.

### Implementation boundaries

| Area | Responsibility |
| --- | --- |
| `src/program/simulation.odin` | Application-level simulation ownership, settings and time/step bookkeeping; create, destroy, independent clone |
| `src/program/schedule.odin` | Interactive and target-time advancement policies; shared integration batch execution/completion |
| `src/rds/gpu/gpu.odin` | Production GPU state ownership and copying, resource initialization |
| `src/visualization/export.odin` | Reusable offscreen resources and single render/readback path |
| `src/program/gui_export.odin` and shared helpers | Composition, resolution, sampling and common file controls; PNG dialog |
| `src/program/export_file.odin` | Shared destination naming, temporary files, sync, cleanup and atomic publication |
| `src/program/image_export.odin` | PNG-specific encoding, metadata and export |
| `src/program/video_export.odin` | Validated immutable request and active export resources, frame targets, progress, cancellation, publication |
| `src/program/ffmpeg.odin` | Profiles, capability checks, argv, subprocess and transport lifecycle |
| `src/program/gui_video_export.odin` | Video configuration and lifecycle presentation |
| `src/program/main.odin` | Dialog opening, modal coordination, event servicing, export updates |

Keep the interactive and export call sites direct. Share utilities only when behavior and reasons to change coincide.

Out of scope: realtime screen recording, audio, GUI capture, timeline/keyframes, simulation history/checkpoints, new production integrators/precision, alternate boundary conditions, advanced codec tuning, hardware-specific encoding/interop, arbitrary FFmpeg arguments, temporary image sequences, serialization or new video-specific provenance format, broad performance refactoring, model-specific device catalogs. These are not prerequisites. Future numerical, shader and animation work should inherit or extend the appropriate shared contracts without requiring a rewrite of the exporter.

## 3. Behavioral contracts

### 3.1 Source simulation and temporal controls

The video dialog is modal and opens on the selected, completed simulation, after any same-frame committed edits and outstanding integration have been resolved. Opening pauses a running simulation (same convention as PNG); it remains paused after success, cancellation or failure. An unevolved configuring preview remains in its original lifecycle state. Export never evolves, replaces, restores, or changes the original concentrations, seed, settings, camera or visualization settings. It owns an independent evolving simulation and snapshots the necessary creation settings and view configuration. Use the original applied settings, not stale or uncommitted GUI edits. Randomized initial conditions already derive from `settings.seed`; preserve it.

The Timing section contains editable absolute simulated start and end times, each with a **Use Current** button; no starting-state selector. The buttons use the authoritative completed time at full precision, not a parsed rounded display value. Display current simulated time. Determine source automatically:

| Requested start | Source |
| --- | --- |
| `0 <= start < current` | Regenerate initial conditions with original applied settings/seed, advance to start |
| `start == current` | Independently clone the current state (at zero, cloning or equivalent regeneration is fine) |
| `start > current` | Clone current state and advance to start |

Default interval on opening for an evolved simulation: `[0, current)`. For a zero-time preview, use `[0, 9000)` (ten seconds at the current interactive target; just a default, not an export constraint). Reject nonfinite or negative times, empty/reversed intervals, and values not safely representable/advanceable. No backward integration. Communicate that regenerating from the initial conditions is a fresh trajectory using the export integration policy, not a recording or replay of previously displayed states; even matching seed and parameters does not guarantee identical evolved fields. Display a concise source explanation. Future parameter animation/history is not implemented here.

User edits video playback duration in seconds and output FPS (initial choices 24, 30, 60; defaults 10 s and 60 FPS). Display simulated duration, actual video duration, frame count, and effective playback speed (simulated units per video second). Do not add a separately editable speed control or tie it to interactive rate. Establish one frame-count rounding rule and use it in validation, display and actual encoding. Baseline contract:

- `N = round(D * F)` using documented positive half-up rounding; require `N >= 1` and safely representable arithmetic. Actual playback duration `D_actual = N/F`; display when quantized.
- `span = end - start`, `speed = span / D_actual`. Frame `n` for `0 <= n < N` has target `start + (n/N)*span`, calculated directly from frame index, not incremental additions. Frame 0 is at `start`; the end is exclusive and no extra terminal frame or integration is needed. Tooltip explains that the final frame precedes the end by one frame interval (a one-frame video shows the start). User-facing end convention is the baseline recommendation, not an invitation to add modes; flag any proposed change for approval.
- Validate finite, positive and safe derived quantities, representable increasing targets and frame/byte counts, including extreme input or values beyond FP64 resolution. Reject unsupported values with meaningful feedback rather than overflow, hang, or pretend progress. No arbitrary practical-duration limit unless justified.

### 3.2 Provisional target-time advancement

Keep numerical policy localized and easy to replace following the planned integration studies on the new GPU. Preserve the current interactive FP32 Euler method, nominal timestep `dt = 1/(1+max(D_A,D_B))`, wall-time demand, fractional step carry, batch caps and discarded excess demand. Retain its accurate step-count-based clock where practical; establish one authoritative representation for each instance, avoid redundant clocks and summation drift. Distinguish submitted versus completed work in bookkeeping and presentation; use completed state for export captures, provenance and rates.

Target advancement uses the same GPU integrator and shared batch machinery with bounded work; it does not discard outstanding demand, and does not use the interactive target rate. Start with nominal full steps and a shortened final step where necessary to reach each logical target. Document the rounding/termination contract: f64 logical endpoints vs the actual f32 step argument and summed realized duration, avoiding zero, subnormal/no-progress or purely roundoff residual steps. Do not claim exact mathematical timing or force meaningless steps. Choose a simple defensible endpoint tolerance/representation, quantify its effects in temporary validation, and document the policy. If the requested target cannot be advanced meaningfully under that contract, fail clearly. No elaborate endpoint optimization, dense output, or adaptive integrator now. Prefer a straightforward policy that remains replaceable without changing video frame scheduling or UI.

`.agents/application_fidelity.md` documents FP32 endpoint rounding that can suppress instabilities and increase errors at small steps. Output FPS and simulated span can change timestep partitioning and consequently the numerical trajectory. Target-time scheduling should be an explicit workload in future numerical studies (precision, stability, endpoint resolution, timestep partitioning, error/throughput, replay); the initial feature does not promise trajectory invariance across frame rates, bitwise identity with interactive evolution, or enhanced numerical fidelity. Keep this limitation clear but concise in source and user-facing documentation where appropriate.

### 3.3 Composition, resolution and sampling

Reuse the image export composition behavior: Entire Simulation (default) or Current View, with the region and aspect ratio captured at export start. No periodic tiling outside the domain, no crop/pad/stretch to conventional video formats, no simulation grid resizing. Freeze field configuration, artistic settings, region, sampling, output dimensions, and the contour `pixel_scale` derived from the interactive viewport at acceptance. A window resize, fullscreen change or minimization must not change the exported composition. Retain the existing visual meaning of line widths; validate the viewport scale before accepting.

Unify the genuinely shared resolution settings/calculation and controls for PNG and video. Existing `gui_export.odin` uses shorter-axis tiers and derives the longer side from the grid ratio; Custom edits either axis and derives the other. `gui_grid.odin` owns existing aspect ratios (including portrait and mobile). Preserve that design. Use **Grid Scale**; positive finite multiplier, default 1.0 for video, allows fractional scaling up/down. Apply to the visible region in cell units (entire domain or current view); 1.0 reproduces the former Native behavior including rounding. Custom dimensions remain aspect-locked; editing either axis makes that axis authoritative. Do not add independent aspect-changing dimensions. Video opens with Grid Scale 1.0 initially; persist preferences within session following image export conventions. The existing PNG default is 4K: preserve it unless the owner explicitly elects to change that default too. The default multiplier is 1.0 for both when Grid Scale is selected.

Shared baseline preset catalog (shorter axis; orientation follows composition):

| Tier | Short axis | Familiar widescreen size |
| --- | ---: | --- |
| 480p / SD preview | 480 | 854 x 480 (conventional rounded preset) |
| 720p / HD | 720 | 1280 x 720 |
| 1080p / Full HD | 1080 | 1920 x 1080 |
| 1440p / QHD | 1440 | 2560 x 1440 |
| 4K UHD | 2160 | 3840 x 2160 |
| 5K | 2880 | 5120 x 2880 |
| 8K UHD | 4320 | 7680 x 4320 |
| 16K | 8640 | 15360 x 8640 |

Include Grid Scale and Custom, not a redundant Native option. Use deterministic, checked rounding. Preserve existing preset calculation except for intentional conventional named dimensions (e.g. 854 rather than 853 at 480p); transpose as appropriate. Don't mislabel QHD as cinema 2K. Show actual dimensions always; familiar aspect-aware labels only where appropriate (e.g. 3440 x 1440 UWQHD at 43:18; 1080 x 2340/2400 FHD+ and 1440 x 3120/3200 QHD+ for existing 9:19.5/9:20 portrait ratios; 1080 x 1920 vertical Full HD). No phone-model resolution catalog or device-specific categorization: resolutions vary across models, and custom dimensions already suffice. Conditional 16:10 tiers 1200/1600, additional ultrawide ratios, and broader grid changes are optional future ideas, not current scope. Avoid redundant preset rows and preserve dropdown keyboard cycling. Use actual dimensions rather than a misleading label for unfamiliar ratios.

Spatial sampling is independent of output dimensions and grid scale: explicit 1 x 1, 2 x 2, 4 x 4 (default 2 x 2 as in PNG), existing per-sample shading/linear-light resolve. No automatic sampling or new shader pipeline. Display dimensions and useful validation; an optional field-memory estimate is `8*W*H*sampling_factor^2` bytes for the current RG32F field only, not total VRAM or an allocation guarantee. Avoid excessive UI metrics.

Image and video share GPU validation, including positive dimensions, actual texture/viewport limits, sampled dimensions, safe byte counts, and meaningful runtime allocation errors. Existing validation is conservative for viewport limits; preserve or improve only as justified. Video additionally validates the selected profile's constraints (even axes for chosen 4:2:0 profiles, supported minimum/maximum sizes, pixel counts and codec level/frame-rate constraints where known, executable/encoder/filter availability). Do not maintain a comprehensive decoder/device compatibility database. Use encoder initialization/error reporting for remaining constraints; distinguish encode support from device playback support. Never silently resize, crop, pad or lower sampling to make an invalid request work. High tiers remain valid choices for PNG even if unsupported by a particular video profile. Show why Export is disabled, rather than imposing conventional aspect ratios.

### 3.4 Encoding profiles and destination

Two profiles, at most three in the future by owner decision. No advanced settings. Resolution, FPS, duration and spatial sampling remain separate. Initial profiles:

| UI profile | Output | Intended encoding |
| --- | --- | --- |
| H.264 — Compatibility (default) | MP4 | `libx264`, high-quality 8-bit SDR, YCbCr 4:2:0 |
| HEVC — High Fidelity | MP4 | `libx265`, high-quality 10-bit SDR, YCbCr 4:2:0 (input 16-bit RGB to preserve precision) |

The profile defines the codec, container/extension, raw RGB precision and byte order, encoded pixel format, color conversion/range/metadata, quality and effort. Choose concrete internal quality and effort parameters through focused validation, balancing encoding speed and visible gradients/contours. HEVC is not universally playable, and 10-bit SDR is not HDR; neither profile is lossless. H.264 prioritizes compatibility, not a guarantee of playback for arbitrary dimensions/rates. No exposed quality slider, bitrate, pixel format, bit depth, arbitrary codec/container choice, hardware encoder switch, audio, or lossless third profile. Use square pixels and consistent constant frame rate; consider common MP4 signaling/HEVC tags and fast-start if compatible and justified, including finalization cost. No frame interpolation or duplicate/drop behavior caused by mismatched rates.

FFmpeg is an optional runtime executable in PATH; no libav bindings, development headers, CUDA, NVENC SDK or package installation automation. Validate the actual installed binary and profile capabilities (including required filters such as zscale if chosen). Missing executable or missing profile support must not break startup, interactive simulation or PNG export. Explain the limitation in the video dialog; do not silently substitute an encoder or profile. `ffprobe` is a temporary validation tool, not a runtime dependency. Use established options supported by the installed Debian build, not newest-version features. Refer to official FFmpeg formats/filters/codecs/protocols docs and installed help when implementing.

Use existing directory/path conventions (`Pictures/Primordia` by default, absolute path, numbered `primordia_N` stems, explicit `.mp4`, only create the default directory if absent). Reuse semantically identical validation and publication logic with PNG; avoid collisions within each target extension, ask before replacing existing file, and handle a competing creation after the check. Respect the destination's existing content on all failure/cancel paths. No estimate of compressed size is necessary; report filesystem/space errors. Do not add PPI or PNG metadata controls to video.

### 3.5 Rendering resources and export lifecycle

A video operation owns its independent simulation, offscreen rendering resources, frozen request, reusable RGB pixel buffer, encoder/process and temporary output, and frame progress. No ownership sharing of GL handles through shallow copies. All GL work on existing context-owning thread; no second context or concurrent solver. Clone operation belongs in GPU package, preserves concentration precision and numerical parameters, uses fresh resources/scratch/caches as appropriate; future adaptive continuation state may require a richer cloning contract. Prefer direct GPU copy if simple and correct; otherwise existing bulk read/write is a valid baseline. Avoid unnecessary initial-condition generation in a clone if a shared private resource allocation path can simplify it. Observe synchronization/barriers and resource lifetime before copying. Cloning the application instance preserves time and step bookkeeping with fresh scheduling resources.

`visualization/export.odin` already renders RGB8 or native-endian RGB16, tightly packed top-down, sRGB encoded, using the same field and artistic pipeline. Separate allocate/render/destroy lifetime; PNG uses once, video repeatedly. Reuse the same render/readback implementation. Keep offscreen color target/FBO and field storage stable across same-size video frames. A dedicated export `Engine` is a reasonable baseline because cache validity depends on explicit invalidation when the simulation changes, not on its identity. The visualization package may encapsulate ownership differently if simpler; ensure correct invalidation, GL state restoration, no stale field or dependence on previous simulation identity, no leak, and no unnecessary duplicate peak allocation. Retain existing PNG behavior and avoid needless per-frame creation or shader recompilation. Reuse one buffer unless measured need justifies more. Explicitly validate byte order for 16-bit raw input. Synchronous GPU readback is acceptable initially; measure before adding PBOs or asynchronous readback.

Logical export operation:

1. Capture/validate immutable configuration, source and destination; acquire independent simulation and renderer resources, check encoder availability and launch before lengthy pre-roll (some encoder errors may only appear when input arrives).
2. Advance toward start if necessary; for each indexed frame target, advance in bounded batches, complete needed GPU work, invalidate field on state change, render RGB and transmit entire frame. Do not generate the next frame while the buffer is still being sent. Poll child status, diagnostics and cancellation throughout. Advance frame count only after the entire frame is accepted by the pipe, not after partial write or GPU submission. This counts submitted frames, not confirmed encoded frames.
3. Close stdin after the final full frame; wait/poll for successful encoder exit and complete container finalization. No blocking wait in a GUI update.
4. Publish only the successfully finalized output, using the existing safe file-publication semantics, and report success only after publication. Release all resources. On failure/cancel, stop work, clean up and report accurately.

Keep lifecycle small and explicit; one incremental update procedure and private helpers as needed, not a generic asynchronous framework. Avoid dual authoritative phase/progress representations between GUI and operation. Own all persistent strings, paths, diagnostics and buffers explicitly: `main.odin` resets `context.temp_allocator` every loop. Do not retain slices into temporary storage or editable dialog buffers. Error strings displayed across frames must likewise survive allocator resets.

### 3.6 FFmpeg transport and safe publication

Keep subprocess and codec knowledge in `ffmpeg.odin` (or an equally coherent small boundary). Launch with direct argv, never a shell or interpolated shell command. Feed `rawvideo` via stdin with explicit `-pixel_format`, `-video_size`, `-framerate`, and matching byte order. Use the declared profile and explicit output format if the temporary filename lacks the usual extension. Capture bounded useful diagnostics; prevent stdout/stderr pipe deadlocks. Do not parse an FFmpeg progress stream just to estimate frame completion: the exporter already knows how many full frames it has supplied.

Preferred baseline: nonblocking pipe writes with a single persistent buffer and byte offset, plus polling/appropriate bounded waits. Verify Odin's actual process APIs and platform behavior in a small temporary experiment. A narrowly scoped worker for blocking I/O is allowed if demonstrably simpler/reliable; no application-wide threading infrastructure. Handle partial writes, EAGAIN, EINTR as appropriate, closed pipes/EPIPE and SIGPIPE without killing Primordia, early exit, invalid encoder/configuration, disk exhaustion, and normal completion. Prevent child descriptor inheritance or accidental interaction with terminal/stdin; drain or redirect diagnostics in a bounded way. Monitor the specific owned process, close descriptors once, and reap it on every exit path. Cancellation must terminate a stuck encoder with a bounded grace/escalation if needed, not hang waiting for EOF or a blocked worker. No orphan process or unbounded log/buffer growth. Use a safe mechanism appropriate to the installed toolchain; do not alter process-global signal policy without understanding/documenting its impact.

Create a uniquely owned temporary file in the destination directory; arrange FFmpeg output so it writes only that temporary path. Use explicit format/appropriate suffix and overwrite policy for the owned temp, not the requested final destination. After encoder success, close/sync as appropriate to existing PNG contract and publish atomically: confirmed replacement by rename, no-replace publication using same-directory link or equivalent atomic no-clobber mechanism. Do not rely on an earlier existence check alone. Failed publication leaves previous destination intact; remove the temporary file on ordinary failure or cancellation. Report cleanup failures rather than claiming deletion when it failed. Normal application shutdown follows cancellation/cleanup before destroying GL context. No crash-recovery framework; SIGKILL, power loss, or unrecoverable OS failures cannot guarantee cleanup. Success publication is the commit point; cancel before it preserves destination, after it operation is complete.

`just run` currently pins Primordia to CPU 2 by default and applies niceness -10; both are inherited without the child-specific correction recorded below. Respect permitted cpuset/affinity and scheduling permissions. Do not silently change Primordia's own policy, system scheduling, benchmark configuration or launch recipes. Keep any child-specific policy isolated and documented. No direct hardware encoding optimization now.

### 3.7 Responsive application and GUI

Keep modal configuration and progress UI responsive and clickable. Share the simple active-export condition in `main.odin` for existing keyboard shortcuts, navigation, fullscreen, restart and other mutations; image and video dialogs mutually exclusive. Preserve existing input/focus/commit behavior, including Up/Down cycling and Escape precedence. Avoid accidental cancellation on numeric edit or dropdown Escape; explicit Cancel is primary during active export. No automatic resume. Capture settings only after committed edits, and hold them stable. Maintain ordinary app shutdown semantics with cleanup before context destruction.

Work on export in bounded chunks while servicing GLFW events. Interactive playback uses `SwapInterval(1)` and suspends during minimized/zero-framebuffer `WaitEvents`. Offline export must not be tied to swap rate or stop when minimized. Avoid busy-spinning under backpressure/minimization, and avoid unnecessary background viewport work where justified. May process several cheap frames or integration batches between GUI presentations; do not dispatch an unbounded loop of GPU work. Do not introduce threading or complex asynchronous GPU transport simply to achieve a hypothetical speedup. Measure worst-case responsiveness during expensive single rendering/readback operations, acknowledge unavoidable single-operation latency, and correct real shortcomings before acceptance. Restore presentation state when returning to the interactive application. App FPS/rates must not misattribute export work to the interactive simulation.

Configuration layout (match existing ImGui style, section and row conventions, persistent settings; scrolling body with accessible action buttons at smaller window sizes):

```text
Export Video

Composition
  Region                 Entire Simulation [v]
  Aspect ratio           16:9

Timing
  Current simulated time 10000
  Start time             [0             ] [Use Current]
  End time               [10000         ] [Use Current]
  Video duration         [10            ] seconds
  Frame rate             [60 FPS        v]
  Simulated duration     10000
  Playback speed         1000 units/s
  Video frames           600
  (Regenerates original initial conditions.)

Resolution
  Preset                 [Grid Scale    v]
  Grid multiplier        [1.0           ] x
  Dimensions             1024 x 576
  (Custom permits editing either dimension.)

Quality
  Sampling               [2 x 2         v]
  Encoding profile       [H.264 — Compatibility v]

File
  Format                 MP4
  Directory              [/home/zac/Pictures/Primordia]
  File name              [primordia_1    ] .mp4

                     [Cancel] [Export Video]
```

Display contextual validation and appropriate disabled states. The layout is illustrative, not a pixel-level spec. No separate timing dialog. Match existing GUI styles rather than introducing a new theme. Progress presentation has three distinct major milestones, adapting information to the active stage:

| Milestone | Display |
| --- | --- |
| Rendering and encoding | Pre-roll substage if needed: current/target simulated time, indeterminate or natural progress. Frame-generation substage: full frames sent/total, percentage, elapsed, throughput, reasonable ETA if available. Distinguish frames sent from encoding completion. |
| Finalizing video | Indeterminate activity and status, elapsed if helpful; no fabricated percentage or ETA |
| Publishing completed file | Status only, no artificial delay or fake percentage |

Completed milestones may show checks, active milestone highlighted, later ones pending. Success displays path and elapsed time. Cancellation/failure returns clear feedback, retry/configuration access consistent with PNG, and original simulation unchanged. Cancellation remains available during rendering/transmission and finalization, up to successful publication; a brief synchronous atomic publish is a commit point, not an artificial cancellation window. Stop work promptly, finish outstanding GPU work as needed for safe destruction, terminate/reap FFmpeg, delete temp, release CPU/GPU resources. Show cancellation in progress if cleanup takes appreciable time. Do not pretend cancellation is complete before cleanup succeeds. No artificial stage durations or complicated percent calculations for stages that cannot naturally report completion.

## 4. Phases and review gates

### Phase 1 — Shared foundations

**Objective:** Make independent offline simulation/rendering possible and improve shared export configuration without introducing video-specific subprocess or GUI logic yet. Independently review these architectural changes before building the feature on them.

Implement:

- Consolidate application simulation ownership, creation/destruction and temporal accounting; preserve lifecycle/interactive behavior, shortcuts and measured-rate semantics. Add independent copying at the appropriate boundary and provisional target-time policy with reusable batch execution. Keep numerical limitations localized.
- Separate offscreen allocation/lifetime from rendering, adopting it in existing PNG path. Support repeated frames without repeated allocation; ensure proper cache invalidation and GL state restoration.
- Consolidate the shared composition/resolution/sampling controls where useful, introduce Grid Scale and expanded aspect-aware presets as specified. Preserve PNG-specific controls and existing default unless approved otherwise. Common file-publication extraction may be done here if naturally useful, or deferred to Phase 2.
- Inspect intended Phase 2 call sites while designing shared interfaces, but do not create unused generic infrastructure or implement the video exporter in this phase. Document consequential choices and known limitations in this plan; enduring numerical rationale near source or existing `.agents/` topic as appropriate.

**Acceptance evidence:**

- Existing format/check/release/debug build and relevant CPU/GPU tests pass. Exercise interactive lifecycle, settings edits, seed/restart, pause/resume, measured time and rates, viewport/export interactions. Compare equivalent interactive steps/timing and PNG pixel output (including RGB8/RGB16 and nontrivial contours, sampling and current view) against baseline, accounting for metadata differences. Preserve output semantics except intentional resolution UI changes.
- Temporary validation demonstrates clone equivalence of concentrations/parameters, independent evolution and unchanged original, fresh resources and correct destruction on partial failure. Include relevant GPU state/storage checks; no cross-GPU bitwise claim. Regeneration preserves applied seed.
- Target-time advancement terminates, respects bounded batches and reaches logical target under documented numerical contract; check exact/full-step, fractional, near-boundary, very small and multi-batch intervals, no-progress/extreme rejection, completed vs submitted state, realized f32 duration. Demonstrate representative integration behavior without embarking on fidelity research. Explain frame-rate-dependent trajectories.
- Repeated offscreen renders reuse resources, avoid stale caches, preserve row orientation/precision/appearance and restore state; exercise cleanup and allocation failure paths where practical. Validate shared grid scaling, aspect naming, portrait/ultrawide, odd/custom dimensions, overflow/GL limits and dropdown/focus behavior. Image export works normally without FFmpeg.

**Gate passed.** The owner accepted Phase 1 and explicitly authorized Phase 2 and the optional FFmpeg executable.

### Phase 2 — Complete video export

**Objective:** Implement a usable, polished end-to-end export subsystem on the accepted shared foundation.

Implement the two profiles, actual FFmpeg capability/transport investigation, encoder/process boundary, immutable configuration and independent operation, frame schedule and start-time source selection, reusable offscreen rendering and raw stream, safe temporary file publication, responsive modal GUI and adaptive progress, cancellation and shutdown. Integrate minimally into existing main loop; keep unrelated app behavior unchanged. Establish internal encoding quality/effort, actual filter conversion/signaling and support checks using temporary validation. Basic correctness and failure handling are part of implementation, not deferred to Phase 3. Avoid introducing permanent tests or new dependencies without approval. Investigate child affinity/nice and fix narrowly if evidence warrants it.

**Acceptance evidence:**

- Both profiles successfully encode representative outputs with correct requested dimensions, constant FPS, frame count and duration; use `ffprobe` and decoded frames as appropriate. Exercise current and historical start, pre-roll, future start, unevolved defaults, duration rounding, independent simulation preservation, frozen visual composition under window changes. Check profile-dependent validity, missing FFmpeg/encoder/filter and no silent fallback.
- Full GUI configuration and progress lifecycle function, including modal input precedence, accessible buttons, resize/narrow displays and keyboard controls. Progress tracks fully transmitted frames and differentiates finalization/publication. Export continues when minimized and is not limited by vsync. Responsiveness is observed under ordinary and heavier workloads; record known limitations.
- Cancellation, ordinary close/shutdown, early exit, partial pipe writes, backpressure, diagnostic output, finalization and filesystem failures exercise correct cleanup and error feedback. Verify no orphan child, leaked resources or incomplete file, and existing target is untouched before publication. Confirm no-clobber race behavior and normal replace behavior. Check that long-lived data survives temp allocator resets and that retries/second exports work.
- Existing PNG and interactive behavior and relevant tests/builds pass. Record any unresolved qualification measurements separately; do not claim successful implementation with known fundamental correctness failures.

**Stop:** Commit changes and updated plan and report the review revision. Wait for independent source and behavior review before Phase 3. If a proposed change requires owner approval, stop before implementing it.

### Phase 3 — Qualification and closeout

**Objective:** Demonstrate quality and reliability of the accepted feature; correct concrete defects and optimize only demonstrated problems. This is not an open-ended research or optimization phase.

Perform representative matrix of cases, not a combinatorial explosion. Include portrait, square, widescreen, ultrawide, custom/grid-scale sizes, inexpensive previews, representative large exports, 24/30/60 FPS, both profiles and sampling factors, initial/current/future sources, short and longer durations. Use installed GPU/driver, FFmpeg version and actual launch settings; document provenance. No dependency on the upcoming NVIDIA GPU for feature completion. Record any platform/device validation not performed. Avoid claims of universal playback compatibility.

- **Timing:** Inspect actual frame counts/PTS, FPS, duration, dimensions, pixel formats, square pixels and color signaling with `ffprobe`; compare selected frame targets to temporary integration traces. Test one-frame, rounding and endpoint edge cases; ensure no extra integration after last target, no frame drop/duplication. Validate the provisional logical/realized duration policy; retain nuanced findings for future numerical studies instead of modifying the production integrator now.
- **Color:** Compare decoded video frames with equivalent PNG/raw frames from identical simulation state, region, scale, sampling and visualization settings. PNG output is sRGB; explicitly convert source transfer/primaries/matrix/range to chosen SDR video representation and validate in a common RGB representation (not merely tag without converting, and not compare unrelated gamma encodings). Check gradients, saturated palettes, grayscale, dark values, fine contours, 8/10-bit behavior. Distinguish expected 4:2:0/compression losses from conversion or metadata errors. Select justified internal quality/effort; high fidelity is not lossless.
- **Responsiveness and failure:** Exercise real slow-encoder backpressure, cancellation in pre-roll/integration, partial transfer, and finalization; close while exporting; minimized progress, restart/retry, diagnostic floods, early child failure, no overwrite on cancel, temp cleanup, no orphan processes. Measure/describe latency of individual GL readbacks and event updates; implement more complexity only where needed to meet a defensible responsive baseline. No fake milestones or unnecessary delays.
- **Resources/performance:** Measure end-to-end export throughput (completed frames/time), costs of integration/render/readback/encoding where needed, memory and VRAM peak and repeated-export cleanup. One raw 3840x2160 RGB8 frame is ~23.7 MiB; one minute at 60 FPS would be ~83.4 GiB of uncompressed frame files, hence streaming. RGB16 doubles raw buffer size. Field memory is independent and can dominate; GPU limits do not guarantee available VRAM. Measure actual affinity/nice inheritance and impact before changes; do not change benchmark conditions or record benchmark history without approval. If performance is acceptable, do not introduce extra buffering, PBOs, threading, NVENC or speculative optimization. Record limitations and retain only useful evidence, keeping temporary scratch bounded and cleaning it up.
- Re-run relevant checks, release/debug builds, and existing tests. Review architectural boundaries, remove abandoned scaffolding and temporary instrumentation, keep README concise and `.agents/` knowledge only where enduring. No unrelated refactoring or task-list changes.

**Stop:** Commit implementation corrections and final phase report in this file. Report unresolved issues and evidence honestly. Await independent final review and owner decision on closure. At closure, retain or remove this planning file only as the owner directs; its history remains in Git. Do not automatically add new phases, permanent tests, or optimization work.

## 5. References and investigation starting points

- Existing source: `src/program/main.odin` (applied settings, step clock, frame loop and modal state); `schedule.odin` (one batch in flight, measured CPU/GPU cost); `gui_export.odin` (shared controls, PNG dialog and export buttons); `image_export.odin` (PNG encoding and metadata); `gui_grid.odin` (aspect ratios); `src/rds/init_cond.odin` (seeded initialization); `src/rds/gpu/gpu.odin` (private GPU textures, create/read/write/destroy); `src/visualization/export.odin` (offscreen output, state restoration); `visualization.odin` and `scientific.odin` (cache invalidation, field storage and pixel scale); `justfile` (launch and validation recipes).
- Local engineering knowledge: `.agents/application_fidelity.md`, `.agents/benchmark_research.md`, `.agents/visualization.md`, relevant benchmarking/optimization notes; inspect current instructions rather than treating this plan as a substitute.
- Primary external references: [FFmpeg formats](https://ffmpeg.org/ffmpeg-formats.html), [filters](https://ffmpeg.org/ffmpeg-filters.html), [codecs](https://ffmpeg.org/ffmpeg-codecs.html), [protocols](https://ffmpeg.org/ffmpeg-protocols.html), [ffprobe](https://ffmpeg.org/ffprobe.html), [Linux pipe semantics](https://man7.org/linux/man-pages/man7/pipe.7.html), [GLFW window guide](https://www.glfw.org/docs/latest/window_guide.html). Verify actual installed versions and Odin source/API, not just current online documentation.

## 6. Phase record

Update this section concisely in place at each phase boundary. Include baseline/end commit references (record the implementation revision and identify the final plan-update commit in the report; do not attempt to embed a commit's own hash in itself), scope completed, material design decisions/deviations and rationale, actual commands and results, representative measurements with provenance, unverified behavior/blockers, and working-tree status. Record independent review findings and corrections after review. Do not treat agent self-assessment as reviewer acceptance. Avoid large logs or screenshots in the repository unless separately authorized; summarize evidence with locations where useful.

| Phase | Implementation status | Independent review |
| --- | --- | --- |
| 1 — Shared foundations | Implemented in `0d9a986` | Accepted at `445f913be874010a0c62d7140a0128ac53629167` |
| 2 — Complete video export | Implemented in `37db370` | Accepted at `78b9069c3e4974dffa8ac89cc3b3b2ac9c432e3f` |
| 3 — Qualification and closeout | Corrections in `99f98e5` and `a8ac0b9` | Pending |

### Phase 1 implementation and evidence — 2026-12-12

Local `main` started at `804fa17f1d5ef4014fe9f58281030945d4af575c` with only this plan untracked. Commit `cd74055` tracked it. Implementation `0d9a98626058565fdf5bdf91d6794b9794faffd1` left a clean tree before this record. No push, new dependency, permanent tests, benchmark changes or material change to the agreed design. File publication was left for Phase 2.

**Design decisions**

- `Simulation_Instance` owns applied settings, GPU state, nominal FP32 dt, timer, schedule and completed clock. Submission leaves time and steps unchanged until query completion. Interactive time remains completed steps × dt. Cloning requires a completed source and copies the clock and current concentrations, with fresh scheduling resources and no wall-time debt. GPU creation and cloning share allocation. A direct RG32F copy avoids regeneration and host staging. As in benchmark restoration, use all barriers after shader stores because no individual bit explicitly names `CopyImageSubData`. Verify on other drivers. Scratch and adaptive caches start fresh.
- `advance_toward_time` submits at most one measured-cost batch. Complete and repeat with the same absolute target until reached. Nominal steps are counted from the last logical endpoint to avoid summation drift. Snap a multiple within dt × 2⁻²⁴, otherwise round the final interval once to FP32. An isolated short interval still needs a normal step. Reject backward, nonfinite, subnormal or unresolvable advances. Requiring target × FP64 epsilon ≤ tolerance limits advancing targets to 2²⁸ nominal timesteps from zero. Phase 2 exposes this limit in request validation. Logical time reaches the requested FP64 target on completion. Realized durations can differ, FP32 concentrations can stall and changing frame targets changes the Euler partition.
- `Export_Target` owns color storage and FBO and borrows one engine exclusively. PNG reuses the paused viewport engine to avoid duplicate field storage, releasing the field before encoding. Supply a dedicated engine when interleaving viewport work. Each render invalidates the field, retaining allocations and shader programs. Draw bindings follow ordinary visualization conventions. Framebuffer, viewport, pixel pack buffer, row layout and byte order are restored.
- Shared options and controls cover region, resolution and explicit sampling. Grid Scale rounds each visible extent independently and rejects out-of-range results before conversion. Presets use the shorter axis, including conventional 854 × 480 and its transpose. PNG retains 4K, 2 × 2 and 16-bit defaults.

**Validation**

Odin dev-2026-12-nightly `709b1cf`, RX 6900 XT, OpenGL 4.6, Mesa 25.0.7-2+deb13u1 radeonsi. `just fmt`, `just check`, `just build`, `just build-debug`, `just test rds_cpu` (9/9), `just test rds_gpu` (7/7) and `git diff --check` passed. Temporary hidden-context programs and instrumented source copies were removed.

- Baseline and implementation matched on 14 synthetic frame durations with controlled step costs, stalls and fractional carry. Identical step counts, carry, times and final FP32 fields after 214 steps on seeded 109 × 73 Alpha, t = 125.9526914358139. Clones matched bulk state, parameters and storage bytes with distinct resources across Euler, fixed and adaptive allocations. Independent evolution and destruction preserved the source. Regeneration with the applied seed reproduced the initial field.
- Eight successive targets included nominal multiples, ±1e−12 near boundaries, a 1e−10 interval and 101 steps in 34 batches capped at three. Completed endpoints and separate Euler replay matched. Summing step arguments using the final dt uniform per batch gave 65.306917430692522 versus logical 65.306917427027031, worst interval difference 1.49e−8. Another 80 targets matched in step count and final state with caps of one and sixteen. Zero-distance completed immediately. Backward, nonfinite, subnormal and extreme inputs failed without submission.
- Compared 12 decoded 223 × 149 PNGs with contours, full and fractional current views, RGB8/RGB16 and 1×/2×/4× per axis. Initial cold comparisons differed by up to one channel level. Repeating the unchanged baseline also varied by up to two 16-bit levels. After six passes all 12 matched exactly in debug and release comparisons, excluding timestamp metadata. Warm native-endian RGB16 readback matched decoded top-down pixels. Cold variation remains unexplained.
- Repeated renders kept field, color and FBO names stable across simulation changes and texture reuse. Checked nondefault pack state, draw framebuffer and viewport. Injected texture storage, query creation and readback errors exercised partial cleanup, state restoration and retry. Checked odd Custom sizes, fractional and extreme scales, all tiers, portrait, ultrawide, unfamiliar ratios and sampled limits (16,384 texture axis).
- Scripted hidden ImGui run with synthetic 20 ms ticks exercised a feed edit, Start, measured rates, pause/resume, R/Shift+R, zoom, Ctrl+S, blocked modal shortcuts, dropdown cycling, Escape, multiplier rejection and both Custom axes. With an empty executable search path, Current View at 1.2× zoom and 0.625 scale saved 133 × 133 RGB16 with matching seed and 93 completed steps. Clicking Export Image to commit an edit in configuration saved a 2160² preview with f = 0.039 at step zero. No visible desktop, real presentation timing, other drivers, physical VRAM exhaustion or video behavior qualified.

**Independent review** — Accepted at `445f913be874010a0c62d7140a0128ac53629167` with no corrections required. Retain the scheduler’s clock bound in validation, the exclusive engine borrow and the shared controls. The cold PNG variation was also present in the baseline.

### Phase 2 implementation and evidence — 2026-12-12

Local `main` started clean at the accepted Phase 1 revision. Implementation `37db3701c040a5a0a537ebf0e046a218aa129c3f`. No change to the planned architecture, numerical policy, profile scope, interactive scheduling or benchmark conditions. No new library, permanent test or installation step. Independent Phase 2 review is pending.

**Decisions**

- The scheduler checks the entire requested range including the exclusive end against its existing tolerance. It bounds rounding error across equally spaced targets conservatively and rejects unrepresentable pre-roll or spacing before allocation. The dialog and operation share the rounded positive frame count, limited to signed 32-bit counts for the encoders and MP4 tables. Targets are computed from the index. Only fully sent frames count, and the last target ends integration.
- One modal owns the accepted path and the in-place operation. It freezes applied settings, composition and contour scale, regenerates seeded historical starts or clones the completed simulation, and keeps a dedicated engine alive until after target destruction. The main thread services bounded work for about 14 ms per turn with swap interval zero during export. It continues without a drawable surface and restores synchronized presentation afterwards. Single GL operations can exceed the budget.
- A 16 × 16 asynchronous encode into a Linux memfd checks the selected profile, filters and MP4 muxer on opening or changing profile. The actual command uses rawvideo stdin, passthrough timestamps, square pixels, explicit packed-to-planar RGB and `zscale` with ordered dithering from full sRGB to limited BT.709 SDR, left-sited 4:2:0 and matching color tags. Phase 3 keeps the sRGB transfer instead; see its record. Strict pixel formats prevent implicit fallback. Both use `fast`. H.264 uses RGB24 → libx264 CRF 16, avc1, yuv420p. HEVC uses native little-endian RGB48 → libx265 CRF 17, hvc1, yuv420p10le. Local MP4 needs no fast-start rewrite.
- One end of a Linux socketpair serves as child stdin and stderr. One frame buffer and its unsent suffix, per-send `DONTWAIT | NOSIGNAL`, 4 ms polls, bounded diagnostic draining and 4 KiB retained. Odin’s process descriptor lacks the child setup needed for descriptor isolation and scheduling. Prepare argv before fork, use raw syscalls only until execve, close unrelated descriptors and reap the owned PID with nonblocking wait4. On cancellation the partial movie is disposable, so kill immediately even if the child is stopped. Cleanup also runs before context shutdown.
- FFmpeg’s [seekable fd protocol](https://ffmpeg.org/ffmpeg-protocols.html#fd) writes directly to the exclusively created temporary file via stdout. No output path reaches FFmpeg. After successful finalization, service input once more before sync, close and atomic same-directory rename. PNG shares that path. Linux `RENAME_NOREPLACE` replaces link/unlink for unconfirmed destinations so publication also consumes the temporary name. Report cleanup errors.
- The run recipe passes the Just PID. Only its direct application child uses that launcher’s affinity for FFmpeg and drops inherited negative niceness to zero in the encoder child. Direct launches keep inherited settings. In a 60-frame 1280 × 720 testsrc2 trial at nice −10, CPU 2 versus CPUs 0–15 took 1.096 vs 0.287 s for x264 and 0.882 vs 0.826 s for x265. Under the instrumented `just run` recipe, observed Primordia on CPU 2 at −10 and FFmpeg on 0–15 at 0.

**Validation and observations**

Odin dev-2026-12-nightly `709b1cf`, Debian FFmpeg/FFprobe 7.1.6, i5-12600K, RX 6900 XT, OpenGL 4.6 Mesa 25.0.7-2+deb13u1 radeonsi. `just fmt`, `just check`, `just build`, `just build-debug`, `just test rds_cpu` (9/9), `just test rds_gpu` (7/7) and Git whitespace checks passed. The known GTK warning appeared in hidden GPU tests. Temporary programs, media and logs were removed.

- Checked installed encoder, protocol and filter help. Tested 2 × 2 H.264, HEVC’s 16-pixel minimum and even axes. Enforced [H.264](https://github.com/FFmpeg/FFmpeg/blob/master/libavcodec/h264_levels.c) and [HEVC](https://github.com/FFmpeg/FFmpeg/blob/master/libavcodec/h265_profile_level.c) picture limits. At 60 FPS both maximum pictures fit their respective sample rates. x264 rejected 16386 × 16. For short sides under 32, [FFmpeg selects 16-pixel HEVC coding tree units](https://github.com/FFmpeg/FFmpeg/blob/n7.1/libavcodec/libx265.c), [incompatible with level 5 and up](https://github.com/videolan/x265/blob/master/source/encoder/level.cpp). 4216 × 16 worked and 4218 × 16 failed. x265 4.1 sometimes delivered unsupported MP4 PTS/DTS pairs for one or two frames, including 1280 × 720. Disabling B-frames only for HEVC clips this short fixed both reproducers.
- An optimized hidden-context harness on the normal unrestricted CPU set repeatedly exported seeded Alpha at 192 × 128. Compared the original FP32 A/B fields bitwise, settings, steps and time after each case. Checked indexed targets, no terminal advancement, positive half-frame ties, extreme frame counts, nonfinite and reversed inputs, tiny intervals, collapsed targets and the inclusive clock bound. Regenerated at 80.375, cloned at 378.9898729348793 and advanced a clone another 110.25 units. Reset the temp allocator throughout. Tracked job allocations returned to zero, GL checks passed and wait4 confirmed reaping.
- `ffprobe -show_streams -show_frames` confirmed constant frame timestamps, requested dimensions, avc1 High or hvc1 Main 10, expected pixel formats, square pixels, left chroma and limited BT.709 matrix, primaries and transfer. Examples included 24 frames at 24 and 30 FPS (1.0 and 0.8 s), 120 at 60 FPS (2 s), one-frame H.264 and one/two-frame 720p HEVC. First frames decoded back to sRGB and compared with matching RGB8/16 PNGs at 576 × 384, fractional view and 2 × 2 sampling. Mean absolute channel errors in 8-bit units were 0.32 and 0.20 for current H.264 and HEVC, 0.91 for historical H.264 contours and 0.22 for future HEVC. Flipping vertically raised errors to 4.09–11.58. Fine contour errors reached 42 levels locally. Cold PNG variability was immaterial.
- In a focused 24-frame repeated-image check, CRF 16 vs 23 lowered 99th-percentile H.264 error from 3.35 to 2.49 levels on gradients and 5.12 to 3.46 on contours. HEVC CRF 17 vs 23 lowered gradient error from 2.73 to 1.87. CRF 13 gave diminishing gains with larger files. Medium effort showed little first-frame improvement over fast. These are sample comparisons, not perceptual thresholds.
- End-to-end, 24 current frames at 576 × 384 took 0.104 s H.264 and 0.268 s HEVC. Six 3840 × 2160 HEVC frames at 2 × 2 took 0.765 s including setup and finalization, with 203 partial sends and 197 stalls. Individual synchronous captures took 13.3–26.7 ms on that run. A 192 × 128 H.264 export sent and finalized 120 frames in 0.098 s. Short local trials include startup costs and are not benchmarks.
- A scripted hidden ImGui copy exercised preview defaults, modal shortcut blocking, numeric and dropdown Escape, arrow cycling, Use Current at full precision, pause, resume, restart, overwrite dismissal and confirmation, failure, cancellation, retry and close during integration. Inspected the narrow 520 × 490 layout, simulated minimization and display-size changes, and exercised actual unsynchronized hidden swaps. A 256² HEVC export retained its request and delivered 90 frames at 60 FPS in 0.305 s across 13 active turns, worst observed event interval 25.5 ms including 5 ms synthetic sleeps. Ctrl+S with FFmpeg absent saved a PNG with the unchanged seed 42, 94 steps and time 55.32501399517059.
- Tested missing executable, substituted nonexistent encoder and filter names in a temporary launcher, invalid allocation dimensions, absent directory, exit during transmission, EPIPE, a diagnostic flood of about 3 MiB and a 1 KiB file-size limit causing a muxer error. Tested successful replacement and a competing creation at publication. Existing bytes survived all failures and cancellations, with no temporary files left. Cancellation through cleanup took 6.8 ms with a pre-roll batch outstanding, 3.3 ms after sustained backpressure from a stopped child, 2.4 ms with a child stopped after EOF and 0.08 ms immediately before publication. Shutdown under backpressure took 2.2 ms.

**Limits and gate**

Linux little-endian implementation, requiring close_range, memfd and FFmpeg fd protocol support for video, and filesystem support for atomic no-replace rename for new files. The probe cannot guarantee that a specific large encode will fit memory or play on a particular device. Initialization, individual GPU operations and the final filesystem sync/rename remain synchronous. No physical full disk, exhausted VRAM, real desktop minimization, other drivers or long-run resource qualification tested. The provisional FP32 endpoint and frame-partition caveats remain. Only this plan remained modified after the implementation commit. Both commits are local. Stop here for independent review. Phase 3 has not begun.

**Independent review** — Accepted at `78b9069c3e4974dffa8ac89cc3b3b2ac9c432e3f` with no preliminary corrections required. The review added Phase 3 findings to qualify: long-duration memory of Primordia and FFmpeg separately, localized contour and temporal fidelity, playback in a desktop player and Kdenlive import, desktop responsiveness and controlled resource exhaustion.

### Phase 3 qualification and evidence — 2026-12-12

Local `main` started clean at the accepted Phase 2 revision. Corrections `99f98e5` (x265 diagnostics) and `a8ac0b9` (sRGB transfer, approved by the owner). Enduring findings are in `.agents/video_export.md`. No change to architecture, numerical policy, quality or effort settings, container, scheduling or benchmark conditions. No new dependency or permanent test. A temporary harness outside the repository ran an optimized hidden-context copy of the application, instrumented for target traces, per-turn timing, raw frame dumps, memory sampling and resource limits. Separate scripts checked the results with ffprobe and NumPy.

**Decisions and corrections**

- zimg's `709` transfer is display-referred BT.1886 (gamma 2.4), and mpv and Kdenlive show SDR code values as they are. The Phase 2 conversion therefore displayed videos lighter than the PNG: gray 16, 32 and 64 became 28, 43 and 74. mpv showed +6.0 levels on average (+8.9 at luma 32–64), and MLT +5.9 for H.264 and +8.1 for HEVC. The owner chose to keep the sRGB values and signal the `iec61966-2-1` transfer with BT.709 primaries and matrix in limited range. The matrix and range conversion stays explicit. Afterwards mean signed differences from the source were −0.05 to +0.13 levels in mpv and −0.09 to +0.61 in MLT. The dialog now reads "sRGB color in BT.709 YCbCr".
- x265 prints its banner and statistics regardless of `-v error`. They filled the 4 KiB of retained diagnostics ahead of the cause of an ENOSPC failure. HEVC now passes `-x265-params log-level=warning`, after which the message starts with EPIPE and the ENOSPC errors.
- Retained: CRF, presets and B-frames of both profiles, nonfragmented MP4, FFmpeg's default threading, one frame buffer and synchronous readback. The measurements below bound each limitation. Changing them would trade speed, size or compatibility without a demonstrated need.

**Validation and measurements**

Odin dev-2026-12-nightly `709b1cf`, Debian FFmpeg/FFprobe 7.1.6 (x264, x265 4.1, zimg), i5-12600K (16 logical CPUs), 62 GiB RAM, RX 6900 XT, OpenGL 4.6 Mesa 25.0.7-2+deb13u1 radeonsi, Linux 6.12.121, sway 1.10.1. At the final revision `just fmt`, `just check`, `just build`, `just build-debug`, `just test rds_cpu` (9/9), `just test rds_gpu` (7/7) and `git diff --check` passed. Harness runs used the unrestricted CPU set and desktop runs used `just run`.

- **Timing matrix**, run before and after the transfer change: 512² H.264 60 FPS 2 × 2 from the initial state (600 frames), 1920 × 1080 HEVC 30 current (600), 1080 × 1920 H.264 24 future 1 × 1 (240), 3440 × 1440 HEVC 60 4 × 4 initial (300), 1002 × 668 contours H.264 30 4 × 4 (120), 150 × 150 Current View at scale 0.75 HEVC 24 (120), 854 × 480 H.264 60 (120), and 3840 × 2160 at 2 × 2 in H.264 60 (600) and HEVC 30 (300). ffprobe confirmed dimensions, codec, profile, pixel format, tag, SAR 1:1, color tags, frame rates, N stream and decoded frames, duration N/F and PTS k/F. Traced targets matched start + (n/N) × span bitwise, completed time equaled each target, no step followed the last frame and the source simulation was unchanged. Also one-frame H.264 (zero steps) and HEVC, two-frame HEVC (1.5 rounded up, B-frames off), three-frame HEVC (B-frames on), 1.494 → 1 frame and a rejected empty interval. Intervals of exactly ten steps used only nominal steps (1190). Third-step intervals took one shortened step per frame after a 1283-step pre-roll in three batches.
- **Throughput and turn latency** (harness): 512² H.264 1096 frames/s, 1080p HEVC 72, 3440 × 1440 HEVC 4 × 4 30, 4K H.264 45 and HEVC 18 with longest turns 43 and 56 ms. 8K H.264 7.4 and HEVC 3.9 frames/s, longest turns 108 ms and up to 197 ms. At 8K HEVC one RGB16 readback averaged 60 ms (max 103) and the row flip 26 ms (max 69); at 4K HEVC they stayed under 24 and 14 ms. Exports are encoder-bound and cancellation stayed prompt, so readback stays synchronous.
- **Memory:** peak FFmpeg RSS 1.26 GB for 1080p HEVC, 3.0–3.4 GB at 4K, 10.1 GB for 8K H.264 and 9.7 GB for 8K HEVC. Primordia used 0.23–0.33 GB and 1.2 GB VRAM at 8K. In a synthetic 8K H.264 encode the filters alone took 0.46 GB; four threads lowered 10.6 GB to 7.5 GB (17.4 instead of 11.5 s) and a ten-frame lookahead to 8.3 GB. One hour at 60 FPS (216,000 frames at 256 × 144) took 37 s for H.264 and 182 s for HEVC. FFmpeg grew 67.5 and 68.1 bytes per frame (about 14 MiB per hour), with `moov` atoms of 2.59 and 2.47 MB, while Primordia stayed at 132–134 MiB. Over 16 repeated 4K exports anonymous memory plateaued at 71.3 MB after the third (+72 KB drift). VRAM stays at the last export's size in Mesa's buffer cache and is released when sizes alternate.
- **Fidelity** after the change, six 640 × 360, 120-frame scenes per profile: a smooth Inferno gradient, grayscale, saturated Hessian shape index, Species Dynamics, concentration contours and a contour overlay, decoded and compared with the raw exporter frames. 4:4:4 conversion error was at most 2 levels for H.264 and 1 for HEVC. 4:2:0 at saturated edges reached a 99.9th percentile of 53–56 levels and a maximum near 100. Compression alone stayed within 13 at the 99.9th percentile except for HEVC contours (15, max 68). There, edge pixels reached 35 against 17 for H.264, and HEVC B-frames 17.9 against 9.4 for I-frames. Static-region flicker was 1.2–5.3. The worst crops showed chroma bleed at saturated edges and softened thin dark contours over saturated magenta, with no conversion artifacts. CRF sweeps left overlays and gradients bounded by 4:2:0 (32–34 at any CRF). HEVC needed about CRF 11 at 2.1 times the size to match H.264 on contours, so the profiles were kept.
- **Compatibility:** mpv 0.41 (the installed SVP build) displayed six exports with hardware decoding through Vulkan for both profiles, within the color results above, and decoded ten matrix files to the end in software. Kdenlive 26.08.3 imported H.264 and HEVC clips and a 2048² 60 FPS HEVC export with its usual offer of a matching project profile. It reported 2048 × 2048, pixel aspect 1, 60 FPS, progressive, HEVC yuv420p10le and BT.709. Its bundled MLT 7.43 decoded frames as reported above. FFmpeg VA-API on Intel iHD and AMD VCN decoded every file except 8K H.264 (level 6.1), which fell back to software.
- **Desktop**, in an isolated nested headless sway at 2560 × 1440 with input through wayvnc on a Unix socket: `just run` placed Primordia on CPU 2 at nice −10 and FFmpeg on CPUs 0–15 at nice 0. Real clicks configured and started the exports. 2048² HEVC 4 × 4 sent 37.6 frames/s visible while the app presented 38 FPS, 39.5 hidden in the scratchpad and 36.8 after restoration. An export that completed while hidden was byte-identical to the visible one. 4096² HEVC 2 × 2 sent 8.6–9.0 frames/s while the app presented 36–41 FPS, with FFmpeg at 5.0 GB. Escape cancelled it: FFmpeg exited 82 ms and the temporary file disappeared 113 ms after the key was sent. Cancel by click also reported that no video was published, and existing files were unchanged. Closing the window during an export exited in 70 ms with FFmpeg reaped and the temporary file removed. The window has a fixed size, so a compositor resize only cropped it.
- **Failures and limits:** each case below gave an accurate message, left no temporary file, preserved existing destination bytes and reaped FFmpeg. ENOSPC in a 256 KiB tmpfs inside a user and mount namespace, for H.264 and for HEVC replacing a confirmed existing file. A file-size limit on FFmpeg alone ("FFmpeg stopped on signal 25."). A 1.5 GB address-space limit on FFmpeg at 4K (zscale allocation failure). An address-space limit on Primordia ("Could not allocate 189.8 MiB for the video frame."). Descriptor exhaustion (EMFILE) and a one-process limit (EAGAIN starting FFmpeg). Cancellation took 10 ms in a 2048² pre-roll, 22 ms under 4K HEVC backpressure and 32 ms during 8K HEVC finalization, which otherwise takes about 3.5 s. Physical VRAM and the system disk were not exhausted.

**Limits and gate**

FFmpeg needs about 10 GB at 8K and its memory is not checked against what is available. 8K H.264 may not decode in hardware. Individual synchronous readbacks make turns of up to about 0.2 s at 8K HEVC. HEVC softens thin dark contours more than H.264, and 4:2:0 limits saturated edges in both. Signal terminations are reported by number. Untested: players or browsers that convert the sRGB transfer, other GPUs and drivers, other compositors and minimization on the live desktop. The provisional FP32 endpoint and frame-partition caveats remain. Media, binaries, instrumented source copies and nested-session files were removed. Small harness scripts and result summaries remain outside the repository. All commits are local. Stop here for independent final review; the owner decides whether this plan is retained.
