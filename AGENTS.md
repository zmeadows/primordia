# AGENTS.md

## Governing philosophy

Primordia is a performance-conscious numerical simulation project written in Odin. These instructions supplement the global engineering policy. Minimize lifetime complexity while preserving correctness, performance, readability, and architectural flexibility.

Follow Casey Muratori's [Semantic Compression](https://caseymuratori.com/blog_0015) when deciding whether to introduce abstractions, and John Ousterhout's *A Philosophy of Software Design* when designing abstractions of demonstrated value. Explicit instructions take precedence.

## Architecture and code organization

- Prefer fewer, deeper modules with simple interfaces. Keep related operations, data, and knowledge together. Introduce abstractions only to reduce semantic complexity, improve information hiding, or protect invariants. Do not unify similar-looking code with different responsibilities or reasons to change.
- Avoid frameworks, managers, factories, adapters, registries, generic interfaces, and configuration infrastructure without concrete need. Do not generalize simulation infrastructure before actual simulations demonstrate its usefulness.
- Prefer sequential procedural implementations, explicit intermediate values, and coherent semantic paragraphs separated by blank lines.
- Keep single-use logic inline by default. Extract procedures for meaningful encapsulation, simpler reasoning, or genuine reuse, not merely to name blocks, shorten procedures, or eliminate a few repeated lines. Cohesive long procedures are acceptable. Use local procedures where they clarify the operation without expanding the package interface.
- Preserve useful mathematical notation (`A`, `B`, `D_A`, `f`, `k`, `W`, `H`). Long descriptive names are acceptable. Follow local Odin conventions: snake_case procedures and variables, descriptive underscore-separated types, and uppercase constants where appropriate.
- Use `odinfmt.json` and `.editorconfig` as formatting authorities. Preserve semantic grouping; avoid unrelated formatting churn or renames, including when running the repository-wide formatter.

## Documentation and persistent knowledge

Source code defines current behavior; approved requirements, mathematical specifications, and architectural decisions define intended behavior. Investigate discrepancies rather than silently reconciling them. Do not maintain parallel specifications.

- **Source comments:** Record non-obvious intent, assumptions, invariants, ownership, numerical behavior, rationale, and contracts near the relevant code. Avoid restating code. Preserve user-authored TODOs unless resolved or approved for removal.
- **`README.md`:** Keep human-facing documentation exceptionally concise: usage, essential concepts, constraints, and non-obvious operational requirements. Refer to configuration at its source; omit walkthroughs, exhaustive feature lists, inventories, redundant tables, and source summaries.
- **`.agents/`:** Maintain concise, Git-tracked, topic-specific engineering knowledge. Consult relevant notes and verify current-behavior claims against source. Retain consequential rationale unsuitable for comments, costly experimental findings, subtle failure modes, tooling limitations, and failed approaches worth avoiding. Distinguish observations from hypotheses; consolidate and prune obsolete material. Create topic files only for enduring knowledge.
- **Temporary documentation:** Do not retain plans, progress logs, investigation notes, or validation reports by default. Preserve user-authored documents unless authorized to change them; follow explicitly authorized local planning-document workflows.

## Correctness and error handling

- Handle encountered, highly likely, and contractually required failure modes. Establish explicit preconditions and invariants at appropriate boundaries rather than repeatedly checking them. Prefer interfaces that eliminate unnecessary error conditions.
- Different ways of performing the same operation should share validation and state-transition semantics. Keep interaction-specific behavior separate; share implementation where it reduces complexity, without forcing distinct responsibilities into one abstraction.
- Distinguish runtime failures from programmer errors. Assert or fail fast on violated internal invariants. Do not propagate recoverable errors through unrelated layers, silently swallow failures, fabricate success, or mask invalid states with fallbacks.
- Simplicity does not justify undefined behavior, memory unsafety, or incorrect results for supported inputs. Release builds disable ordinary assertions, bounds checks, and type assertions; never rely on them for required behavior, untrusted-input validation, or necessary side effects.

## Testing and validation

**Do not add permanent tests without explicit prior user approval**, including new cases in existing procedures, test-only fixtures, or equivalent persistent validation infrastructure. A TODO is not approval.

- Propose permanent tests only for significant, concrete risks; explain why existing validation is insufficient and why maintenance is justified. Prefer broad behavioral, integration, and mathematical checks over incidental implementation details. Coverage targets are not justification.
- Run and maintain relevant existing tests for authorized changes. Do not expand coverage without approval or weaken checks, loosen tolerances, skip failures, or remove tests merely to pass validation.
- Temporary tests, scripts, benchmarks, diagnostic programs, instrumentation, and experiments need no separate approval, subject to other operational restrictions. Prefer artifacts outside the repository; do not stage, commit, or leave them in the final working tree. Restore temporary test changes and remove instrumentation while preserving pre-existing work. Obtain approval before retaining temporary tests permanently. Report results and limitations.

## Performance and optimization

- Be performance-conscious by default, especially in hot paths: consider layout, locality, allocations, ownership, and unnecessary work. Prefer inexpensive improvements consistent with correctness and readability.
- Balance numerical fidelity, throughput, and implementation complexity against demonstrated application requirements. Require a concrete performance problem and empirical justification for complicated optimizations. Profile or benchmark rather than assuming compiler or hardware behavior; compare equivalent workloads, initial conditions, compiler options, and execution conditions.
- Preserve numerical semantics. Document consequential changes to precision, floating-point behavior, operation ordering, or stability assumptions. Obtain explicit approval before sacrificing correctness for performance.
- Use existing profiling and benchmarking infrastructure; do not add persistent infrastructure speculatively. For GPU integrator optimization, follow `.agents/optimization.md` and `.agents/benchmarking.md`, consulting relevant findings in `.agents/optimization_research.md`.

## Dependencies, tooling, and compatibility

- Obtain explicit approval before adding third-party dependencies or parallel build systems, formatters, linters, or tooling. Require concrete need for parallel tooling. Prefer existing Odin core/vendor libraries or straightforward local code; do not recreate substantial functionality merely to avoid dependencies.
- Follow the existing layout, compiler configuration, formatter, and `justfile`. Use relevant validation and formatting recipes. Do not weaken compiler diagnostics, remove validation-build safety checks, or change optimization flags to conceal errors or improve reported benchmarks.
- Small, directly relevant simplifications are welcome within authorized scope. Remove obsolete internal APIs, settings, and representations where appropriate, updating callers. Do not introduce migrations, deprecated aliases, compatibility shims, dual implementations, and extension points for hypothetical consumers. Honor actual external compatibility requirements.
- Obtain explicit approval before launching or terminating a compositor. Never send compositor-control commands to the user's active desktop session. Isolate experimental displays from inherited session variables; terminate only agent-created processes using verified identities.

## Reaction-diffusion architecture

Keep simulation state, integration, visualization, and benchmarking responsibilities distinct.

- `src/rds/` (`rds`) owns the implementation-independent model, settings, presets, initial conditions, parameter derivation, and numerical constants. It must not depend on solvers or graphics. Shared floating-point parameters and initial conditions use canonical `f64`.
- `src/rds/cpu/` (`rds_cpu`) owns the independent `f64` CPU reference for numerical computation and validation, not production visualization or real-time performance. Preserve accuracy, direct implementation, and useful optimizations. Do not maintain an FP32 CPU solver merely for comparison.
- `src/rds/gpu/` (`rds_gpu`) owns production GPU integration and simulation resources. FP32 is the current production precision; convert shared parameters and initial conditions at this boundary. Keep GPU execution and storage details out of the shared model. Research may explore FP64, mixed precision, and compensated arithmetic; permanent changes to production precision or storage architecture require explicit approval.
- The application uses the GPU solver directly. Do not introduce common solver interfaces, runtime polymorphism, procedure-pointer dispatch, wrappers, or adapters merely to make solvers interchangeable. Prefer independent types and similarly named procedures where semantics agree.
- Preserve explicit allocation, destruction, and ownership. Do not hide expensive operations, especially GPU synchronization and readback, behind innocuous interfaces.
- Keep concentration storage private to its owning implementation. Callers, including tests, must not depend on physical sizes, layouts, strides, or indices. Logical dimensions and scalar parameters may be accessed directly. Compare using consistent logical cell ordering and bulk state retrieval, not shared physical representations or individual GPU cell readbacks.
- Preserve independent numerical kernels for error detection. Share model parameters, initial-condition generation, and state-conversion utilities without coupling kernels.
- Preserve the mathematical model, discretization, boundary conditions, and integration semantics unless explicitly tasked with changing them. Never silently change the scientific problem to simplify or accelerate it.

## Numerical validation

- Preserve analytical validation of the FP64 CPU reference in `tests/rds_cpu` and comparisons of the production GPU integrator against that reference in `tests/rds_gpu`.
- Preserve single-step comparisons from equivalent starting states to isolate integration errors and multi-step comparisons of independently evolved states to measure accumulated differences. Match model parameters, initial conditions, and timesteps, accounting for precision differences; do not require bitwise equality across precisions or execution architectures.
- For integration research or changes to integrators, timesteps, accuracy tiers, or benchmark workloads, consult `.agents/benchmark_research.md` and `.agents/application_fidelity.md`.

## Benchmarking

- `benchmarks/rds` measures GPU integrators at one accuracy-selected configuration per integrator, workload, and tier. The CPU reference is not benchmarked. Define workloads within the benchmark package, independently of application presets and defaults. Recorded history currently covers production Euler only.
- `benchmarks/history/rds_cpu_history.csv` is an immutable retired archive; do not modify, read, or compare against it. Preserve the schema and column order of `benchmarks/history/rds_gpu_history.csv` unless approved otherwise.
- Increment `PROTOCOL_VERSION` for workload or methodology changes that invalidate historical comparisons, not merely integrator changes. Obtain explicit approval before recording baselines or publishing benchmark history.
- Measure completed GPU integration, not asynchronous submission alone. Exclude unrelated initialization, rendering, and state readback from throughput. Record GPU and driver provenance; identify incompatible protocols, hardware, or drivers in comparisons.
- Use `justfile` for commands and build flags. Run and profile recipes configure CPU affinity and process priority; report permission or platform limitations rather than silently changing conditions. Do not change benchmark execution conditions without measuring their effect.

## Git conventions

- Use unscoped Conventional Commit subjects (`<type>: <summary>`), with a concise lowercase imperative summary and a type matching the change.
- Use the user's configured Git identity; do not change Git configuration or set AI agents as authors or committers. Never add AI attribution to commits or pull requests, including `Co-Authored-By` or generated-with notices naming agents, even if requested by the agent harness.
