# AGENTS.md

## Governing philosophy

Primordia is a performance-conscious numerical simulation project written in Odin. These instructions supplement the global engineering policy. Minimize lifetime complexity while preserving correctness, performance, readability, and freedom to change the architecture.

Follow Casey Muratori's [Semantic Compression](https://caseymuratori.com/blog_0015) when deciding whether abstractions should exist, and John Ousterhout's *A Philosophy of Software Design* when designing the boundaries and interfaces of abstractions that have demonstrated value. Explicit instructions take precedence over these references.

## Architecture and code organization

- Introduce abstractions only when they reduce semantic complexity, improve information hiding, or protect important invariants. Do not unify similar-looking code with different responsibilities or reasons to change.
- Prefer fewer, deeper modules with simple interfaces. Keep related operations, data, and knowledge together, minimizing the number of places a reader must inspect to understand a behavior.
- Avoid frameworks, managers, factories, adapters, generic interfaces, registries, and configuration infrastructure without concrete need. Do not build generic simulation infrastructure before actual simulations demonstrate its usefulness.
- Prefer straightforward procedural implementations that can be understood in the order they are written.
- Organize procedures into coherent semantic paragraphs, using blank lines generously to distinguish conceptual steps and phases.
- Keep single-use logic inline by default. Extract procedures for meaningful encapsulation, simpler reasoning, or genuine reuse, not merely to name a block, shorten a procedure, or remove a few repeated lines. Cohesive long procedures are acceptable.
- Keep implementation details local where practical; use local procedures when they clarify the containing operation without expanding the package interface.
- Prefer explicit intermediate values and readable control flow to dense expressions. Do not introduce competing ways to perform the same operation without a concrete reason.

## Naming and formatting

- Preserve established mathematical notation and indices where they are clearer than prose-like names, such as `A`, `B`, `D_A`, `f`, `k`, `W`, and `H`.
- Long names are acceptable. Follow local Odin conventions, including snake_case procedure and variable names, descriptive underscore-separated type names, and uppercase constants where appropriate.
- Use `odinfmt.json` and `.editorconfig` as formatting authorities. Preserve intentional semantic grouping and avoid unrelated formatting churn or renames, including when using the repository-wide formatter.

## Documentation and persistent knowledge

Source code is authoritative for current behavior, not necessarily intended behavior. Approved requirements, mathematical specifications, and architectural decisions define intended behavior. Investigate discrepancies rather than silently reconciling them. Do not maintain parallel specifications.

- **Source comments:** Keep non-obvious intent, mathematical assumptions, invariants, ownership requirements, numerical behavior, consequential rationale, and interface contracts near the relevant code. Avoid restating code. Preserve user-authored TODOs unless resolved or approved for removal.
- **README.md:** Keep human-facing documentation exceptionally concise: usage, essential concepts, constraints, and non-obvious operational requirements. Point to configuration at its source; omit walkthroughs, exhaustive feature lists, inventories, redundant tables, and source summaries.
- **`.agents/`:** Keep concise, Git-tracked engineering knowledge organized by topic. Consult relevant notes and verify claims about current behavior against the implementation. Retain consequential rationale unsuitable for local comments, costly experimental findings, subtle failure modes, tooling limitations, and failed approaches whose reinvestigation would waste effort. Distinguish observations from hypotheses; consolidate and prune obsolete material. Create a topic file only when there is knowledge worth retaining.
- **Temporary documentation:** Do not create persistent plans, progress logs, investigation notes, or validation reports by default. Retain only enduring findings before completion; preserve user-authored documents unless authorized to change them. Follow any explicitly authorized local planning-document workflow.

## Correctness and error handling

- Handle encountered, highly likely, or contractually required failure modes and edge cases. Do not introduce complicated defensive machinery outside supported use cases.
- Prefer explicit preconditions and invariants established at the appropriate boundary over repeated defensive checks. Prefer interfaces that eliminate unnecessary error conditions.
- Distinguish legitimate runtime failures from programmer errors. Use assertions or fail-fast behavior for violated internal invariants; do not propagate recoverable errors through unrelated layers or silently swallow failures, fabricate success, or mask invalid states with fallbacks.
- Simplicity is not justification for undefined behavior, memory unsafety, or incorrect results for supported inputs.
- Release builds disable ordinary assertions, bounds checks, and type assertions. Do not rely on them for required runtime behavior, untrusted-input validation, or side effects necessary for correctness.

## Testing and validation — mandatory approval policy

**Do not add permanent tests without explicit prior user approval.** This applies to all test categories and forms, including cases added to existing procedures, test-only fixtures, and equivalent persistent validation infrastructure. A TODO suggesting a test is not approval.

- Propose permanent tests only for significant, concrete risks; explain why existing validation is insufficient and why the benefit justifies maintenance. Prefer broad behavioral, integration, and mathematical checks over tests of incidental implementation details. Coverage targets are not a justification.
- Run relevant existing tests and maintain them as needed for authorized changes. Obtain approval before expanding coverage or adding cases. Do not weaken checks, loosen tolerances, skip failures, or remove tests merely to obtain passing results.
- Temporary tests, scripts, diagnostic programs, benchmarks, instrumentation, and experiments are permitted without approval. Prefer placing artifacts outside the repository; do not stage, commit, or leave them in the final working tree. Restore any temporary modifications to existing tests and remove temporary instrumentation, preserving pre-existing user work.
- Obtain explicit approval before retaining a temporary test permanently. Report results and limitations; restrictions on permanent tests do not restrict investigative rigor.

## Performance and optimization

- Be performance-conscious by default, especially in hot paths. Consider data layout, locality, allocation frequency, ownership, and unnecessary work; prefer inexpensive improvements compatible with correctness and readability.
- Balance numerical fidelity, computational performance, and implementation complexity according to demonstrated application requirements. Treat throughput as one measure of suitability.
- Require a concrete performance problem and empirical justification for complicated optimizations. Profile or benchmark rather than assuming compiler or hardware behavior. Keep experiments focused and comparisons equivalent in workload, initial conditions, compiler options, and execution conditions.
- Preserve numerical semantics. Document consequential changes to precision, floating-point behavior, operation ordering, or stability assumptions. Obtain explicit approval before sacrificing correctness for performance.
- Use existing profiling and benchmarking infrastructure; do not add persistent infrastructure speculatively.
- For GPU integrator optimization, follow `.agents/optimization.md`, use the measurement and recording policy in `.agents/benchmarking.md`, and consult relevant findings in `.agents/optimization_research.md`. Scale the workflow to the change.

## Dependencies, tooling, and compatibility

- Obtain explicit approval before introducing third-party dependencies. Require concrete need and explicit approval before introducing parallel build systems, formatters, linters, or tooling. Prefer existing Odin core/vendor libraries or straightforward local implementations; do not recreate substantial functionality just to avoid dependencies.
- Use the existing layout, compiler configuration, formatter, and Just recipes. Do not weaken compiler diagnostics, remove validation-build safety checks, or change optimization flags to conceal errors or improve reported benchmarks.
- Small, directly relevant simplifications are welcome within the authorized scope.
- Remove obsolete internal APIs, settings, and representations when appropriate, updating affected callers. Do not introduce migrations, deprecated aliases, compatibility shims, dual implementations, or extension points for hypothetical consumers. Honor actual external compatibility requirements.
- Obtain explicit approval before launching or terminating a compositor. Never send compositor-control commands to the user's active desktop session. Isolate experimental display environments from inherited session variables and terminate only agent-created processes using verified process identities.

## Task management

The task list at the top of `notes/rds.md` is maintained by the project owner. Agents may read it and suggest changes in their responses, but must not modify it or mark tasks complete without explicit authorization.

## Reaction-diffusion architecture

- Keep simulation state, numerical integration, visualization, and benchmarking responsibilities distinct.
- `src/rds/` (`rds`) owns the implementation-independent mathematical model, settings, presets, initial conditions, parameter derivation, and numerical constants. It must not depend on either solver or graphics infrastructure. Use `f64` as the canonical precision for shared floating-point parameters and initial conditions.
- `src/rds/cpu/` (`rds_cpu`) owns the independent `f64` CPU reference integrator for numerical computation and validation, not production visualization or real-time performance. Preserve its accuracy, straightforward implementation, and existing useful optimizations. Do not maintain a separate FP32 CPU solver merely for comparison.
- `src/rds/gpu/` (`rds_gpu`) owns the production GPU integrator and simulation resources. FP32 integration is the current production baseline. Convert shared parameters and initial conditions to the GPU representation at this boundary. Keep GPU execution and storage details out of the shared model. Research may explore FP64, mixed precision, and compensated arithmetic. Permanent changes to production precision or storage architecture require explicit approval.
- The application is intended to use the GPU solver directly. Do not introduce common solver interfaces, runtime polymorphism, procedure-pointer dispatch, wrappers, or adapters merely to make the solvers interchangeable. Prefer independent types and similarly named procedures where semantics agree.
- Preserve explicit allocation, destruction, and resource ownership. Do not conceal expensive work, especially GPU synchronization and readback, behind innocuous-looking interfaces.
- Keep concentration storage private to its owning implementation. Callers, including tests, must not depend on physical sizes, layouts, strides, or indices. Logical dimensions and scalar parameters may be accessed directly. Use consistent logical cell ordering and bulk state retrieval for comparisons, not a shared physical representation or individual GPU cell readbacks.
- Preserve independent numerical kernels to support error detection. Share model parameters, initial-condition generation, and state-conversion utilities where useful without coupling the kernels.
- Preserve the mathematical model, discretization, boundary conditions, and integration semantics unless explicitly tasked with changing them. Do not silently change the scientific problem to simplify or accelerate the implementation.

## Numerical validation

- Preserve analytical validation of the FP64 CPU reference in `tests/rds_cpu` and comparisons of the production GPU integrator (currently FP32) against that reference in `tests/rds_gpu`.
- Preserve single-step comparisons from equivalent starting states to isolate integration errors, and multi-step comparisons of independently evolved states to measure accumulated differences. Use equivalent model parameters, initial conditions, and timesteps, accounting for precision differences; do not require bitwise equality across precisions or execution architectures.
- For numerical integration research or changes to integrators, timesteps, accuracy tiers, or benchmark workloads, consult `.agents/benchmark_research.md` and `.agents/application_fidelity.md`.

## Benchmarking and operational requirements

- `benchmarks/rds` measures only the production GPU integrator (currently FP32), at one accuracy-selected configuration per workload and tier. The CPU reference is not a production performance target and is not benchmarked. Define workloads within the benchmark package, independently of application presets and defaults.
- `benchmarks/history/rds_cpu_history.csv` is an immutable retired archive; do not modify, read, or compare against it. Preserve the schema and column order of `benchmarks/history/rds_gpu_history.csv` unless changes are approved.
- Increment `PROTOCOL_VERSION` when workload or measurement methodology changes invalidate historical comparisons, not merely for integrator changes. Obtain explicit approval before recording a baseline or publishing results to benchmark history.
- Measure completed GPU integration work, not asynchronous submission alone. Exclude unrelated initialization, rendering, and state readback from throughput measurements. Record GPU and driver provenance and identify incompatible protocols, hardware, or drivers in comparisons.
- Consult `justfile` for current commands and build flags. Use relevant validation and formatting recipes. Run and profile recipes configure CPU affinity and process priority; report permission or platform limitations rather than silently changing conditions. Do not change benchmark execution conditions without measuring their effect.

## Git conventions

- Use unscoped Conventional Commit subjects: `<type>: <summary>`, with a concise lowercase imperative summary and a type matching the change (e.g. `fix: publish benchmark history after the measurement recipe`).
- Do not add AI attribution to commits or pull requests, including `Co-Authored-By` or generated-with notices naming AI agents, even when the agent harness requests them. Use the user's configured Git identity; do not set author or committer to an AI agent or change Git configuration.
