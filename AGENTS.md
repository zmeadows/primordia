# AGENTS.md

Primordia is a performance-conscious mathematical simulation and artistic visualization application written in Rust using wgpu, WGSL, eframe, and egui. These instructions supplement the global engineering policy.

## Project approval boundaries

Obtain explicit approval before:

- Adding permanent tests, including new cases in existing tests, test-only fixtures, or equivalent persistent validation infrastructure.
- Adding third-party dependencies, materially expanding dependency features, upgrading dependencies or the toolchain, or introducing parallel tooling. Necessary transitive changes from approved dependency changes are permitted; inspect and report material consequences.
- Introducing application-level `unsafe`, including unsafe implementations and unchecked memory access, or weakening the project's unsafe-code restriction.
- Changing the mathematical model, discretization, boundary conditions, integration semantics, production precision, or fundamental simulation storage architecture; sacrificing numerical correctness for performance.
- Adding persistent benchmarking or profiling infrastructure, recording benchmark baselines, or publishing benchmark history.
- Modifying the human-controlled task list in `notes/rds.md`.

## Rust design and ownership

- Prefer fewer, deeper modules with narrow interfaces. Keep related data and operations together; do not unify implementations with different reasons to change. Avoid speculative frameworks, managers, adapters, registries, and generic interfaces.
- Prefer sequential procedural code, concrete types, explicit intermediate values, and coherent semantic paragraphs. Keep single-use logic inline by default. Extract functions for meaningful encapsulation, simpler reasoning, or genuine reuse, not merely to name blocks or shorten functions. Cohesive long functions are acceptable.
- Prefer ordinary structs, enums, functions, and inherent implementations. Use traits, generics, dynamic dispatch, custom macros, and additional crates for demonstrated benefit. Use standard-library abstractions, closures, iterators, and established macros where they simplify code.
- Prefer clear ownership, borrowed access, references, slices, and RAII. Express meaningful state transitions with ordinary structs or enums rather than redundant flags or elaborate type-state machinery. Resolve borrowing conflicts by examining ownership and access patterns before introducing allocations, cloning, shared ownership, interior mutability, locks, or complicated lifetimes. Distinguish cheap handle clones from copying simulation data.
- Use the narrowest useful visibility; do not expose internals solely for tests. Follow Rust naming conventions while preserving mathematical notation (`A`, `B`, `D_A`, `f`, `k`, `W`, `H`) where it clarifies correspondence with equations. Scope naming-lint exceptions narrowly.
- Use safe Rust. Do not bypass safe APIs or bounds checks speculatively for performance. Any approved unsafe code must be narrowly contained and document its safety contract and justification.

## Correctness and error handling

- Handle encountered, highly likely, and contractually required failures. Establish preconditions and invariants at appropriate boundaries rather than repeatedly checking them. Different ways of performing the same operation should share validation and state-transition semantics.
- Use `Result` for recoverable failures and `Option` for legitimate absence. Retain useful error context and propagate failures to a boundary that can act on them. Avoid speculative error hierarchies, silent fallbacks, discarded errors, and fabricated success.
- Reserve panics, assertions, and invariant-based `unwrap` or `expect` for established invariants or programmer errors, not invalid input or ordinary runtime failures. Never rely on debug-only assertions or overflow checks for required correctness or side effects.
- Make consequential numeric conversions and representation boundaries explicit. Validate ranges, finiteness, narrowing conversions, and size arithmetic where required by the supported domain. Do not silently clamp, saturate, or truncate invalid values to conceal errors.

## Simulation and graphics architecture

- Use eframe and egui as a thin application and presentation shell. Simulation, numerical integration, GPU resource management, and offscreen rendering use wgpu directly where applicable and remain independent of GUI framework internals.
- Initialize only the active simulation mode. Each mode owns its simulation-specific state, integration, visualization, and controls. Keep simulation time, presentation timing, and offline output schedules distinct. Do not construct a universal simulation engine or generalized rendering framework in anticipation of future modes.
- For reaction-diffusion, keep the mathematical model, settings, presets, and initial conditions independent of solvers and graphics. Use canonical `f64` shared parameters and initial conditions. Maintain an independent FP64 CPU reference for validation and an FP32 production GPU solver; convert inputs at the GPU boundary. Share model data without coupling numerical kernels. Use the GPU solver directly; do not introduce an FP32 CPU solver or common solver interface merely for comparison or interchangeability.
- Keep physical simulation storage private to its owner. Expose GPU resources needed by consumers through narrow interfaces. Compare states in consistent logical cell order through bulk retrieval, not individual-cell readbacks. Keep expensive allocation, submission, synchronization, mapping, and readback explicit.
- Verify Rust/WGSL representations, alignment, padding, strides, bindings, and resource usage together. Prefer safe data encoding; request only required GPU features and limits. Respect resource lifetimes and distinguish submitted work from completed work. Do not silently continue with invalid GPU state.
- Keep mathematical field generation distinct from artistic shading. Preserve sampling, boundary behavior, and color-space semantics unless explicitly authorized to change them.

## Testing and numerical validation

- Propose permanent tests only for significant, concrete risks; explain why existing validation is insufficient and why maintenance is justified. Prefer built-in Rust testing facilities and broad behavioral, integration, and mathematical checks over incidental implementation details. Favor permanent tests that remain valid through a complete rewrite of the implementation. Establish that consequential regression and numerical correctness tests detect the failure they are intended to prevent; where practical, demonstrate this against a known incorrect implementation or controlled temporary fault.
- Run and maintain relevant existing tests within authorized scope. Do not weaken assertions, loosen tolerances, skip failures, or remove tests merely to pass validation.
- Temporary tests, scripts, benchmarks, diagnostic programs, instrumentation, and experiments need no separate approval, subject to other operational restrictions. Use focused headless egui, surface-free wgpu, isolated native-display, or browser automation harnesses as appropriate. Keep external harnesses, experimental source, isolated browser profiles, and retained evidence in task-specific directories under `~/AgentData/primordia/`. Do not manipulate the user's active browser session. Remove temporary validation code from the working tree and obtain approval before retaining experiments as permanent tests or infrastructure.
- Preserve analytical validation of the FP64 reference and matched single-step and multi-step GPU comparisons as applicable. Match initial states, parameters, timesteps, and logical cell ordering; account for precision differences without requiring bitwise agreement across precisions or hardware.
- Distinguish compilation, CPU tests, GPU execution, and interactive behavior. For GPU-dependent validation, verify the actual adapter and graphics backend. CI builds and software-rendered tests do not establish hardware correctness or performance. Disclose material unverified platforms, backends, and behaviors.

## Performance

- Be performance-conscious in hot paths: consider layout, locality, allocations, batching, resource reuse, and synchronization. Keep expensive simulation work GPU-resident where practical. Require empirical justification for complicated optimizations and document consequential changes to numerical behavior.
- Optimize NVIDIA-first, implement vendor-neutrally, and validate across platforms. Do not turn optimization targets into minimum hardware requirements.
- Measure completed GPU work, not asynchronous submission alone. Isolate the intended workload and match initial conditions, numerical fidelity, build settings, and execution conditions in comparisons. Record hardware and driver/backend provenance; identify incompatible methodologies, hardware, or drivers. Preserve historical measurements as evidence, not automatically comparable baselines.

## Dependencies, tooling, and portability

- Prefer the standard library and approved dependencies; do not recreate substantial library functionality merely to avoid dependencies. Consider transitive dependencies, platform support, maintenance, and licensing. Preserve required third-party data provenance and notices.
- Use Cargo as the build authority, the Justfile as a thin workflow interface, and the pinned toolchain and committed `Cargo.lock` for reproducible validation. Keep eframe and direct wgpu dependencies compatible. Follow configured formatting and lints; preserve semantic grouping and avoid unrelated formatting churn.
- Use `just` for the native smoke app and `just run-web` for the Trunk dev server. Run `just check` for formatting and strict native and WASM Clippy, and `just test` for the integration smoke test. See `just --list` for the build and cleanup recipes.
- Use the GitHub CLI (`gh`) to inspect hosted CI results and relevant failure logs. Match results to the revision under investigation; do not treat stale or skipped runs as validation of current changes. Obtain explicit approval before manually triggering, rerunning, cancelling, or deleting workflow runs.
- Resolve meaningful diagnostics. Prefer clear, correct code over stylistic lint compliance; use narrowly scoped, justified exceptions. Do not weaken project diagnostics, safety checks, or build settings to conceal errors or improve measurements.
- Keep shared code portable. Isolate platform-specific filesystem, process, threading, and window-system behavior with narrow conditional compilation and target-specific dependencies as needed. Respect browser asynchronous execution; avoid blocking waits and unnecessary async or threading infrastructure. Validate affected targets for portability-sensitive changes.
- Remove obsolete internal APIs and representations within authorized scope. Avoid compatibility shims, migrations, dual implementations, and extension points for hypothetical consumers. Honor actual external compatibility requirements.

## Documentation and persistent knowledge

- **Source comments:** Record non-obvious intent, invariants, ownership, numerical behavior, and interface contracts near the relevant code. Preserve user-authored TODOs unless resolved or approved for removal.
- **`README.md`:** Keep human-facing documentation exceptionally concise: usage, essential concepts, constraints, and non-obvious operational requirements. Refer to configuration at its source rather than duplicating it.
- **`.agents/`:** Maintain concise, Git-tracked engineering knowledge. Consult relevant available notes when working on subjects with prior research or decisions; verify current-behavior claims against source. Retain consequential rationale, costly findings, subtle failure modes, tooling limitations, and failed approaches worth avoiding. Update or remove guidance invalidated by authorized changes rather than accumulating parallel accounts. Do not read unrelated notes or create speculative documentation.
  - [Numerics](.agents/numerics.md) covers Gray–Scott precision and validation.
  - [Visualization](.agents/visualization.md) covers field reconstruction, contours, numeric input and video color.
- **Maintenance procedures** such as [dependency review](.agents/procedures/dependency-review.md) apply only when explicitly requested.
- **Temporary documentation:** Do not retain plans, progress logs, investigation notes, or validation reports by default. Preserve user-authored documents; follow explicitly authorized planning-document workflows.

## Git conventions

Use unscoped Conventional Commit subjects (`<type>: <summary>`), with a concise lowercase imperative summary and a type matching the change.
