# AGENTS.md

## Governing philosophy

Primordia is a performance-conscious numerical simulation project written in Odin. The overriding goal is to minimize the total lifetime complexity of the codebase while preserving correctness, performance, readability, and the freedom to change its architecture.

Write code for a human reader and maintainer. Prefer simplicity, directness, and conceptual clarity over cleverness, architectural sophistication, or mechanical adherence to conventional software engineering practices.

The primary philosophical references are:

- Casey Muratori, [Semantic Compression](https://caseymuratori.com/blog_0015).
- John Ousterhout, *A Philosophy of Software Design*.

Follow Muratori when deciding whether an abstraction should exist, and Ousterhout when designing the boundaries and interfaces of an abstraction that has demonstrated value. These references inform the rules below; the explicit rules in this document and the user's instructions take precedence over them.

Treat requirements expressed as "must", "do not", or "require approval" as binding. Approval must be explicit; do not infer it from a general request to implement a feature, fix a bug, optimize code, or review the repository.

## Architecture and semantic compression

- Solve the concrete problem first. Develop abstractions from working implementations and demonstrated requirements rather than anticipated use cases.
- Introduce an abstraction only when it reduces meaningful semantic complexity, improves information hiding, or makes an important invariant easier to maintain.
- Similar-looking code is not necessarily semantically redundant. Do not unify implementations that have different responsibilities or reasons to change.
- Do not apply DRY mechanically. Modest duplication is preferable to a premature or poorly fitted abstraction.
- Prefer fewer, deeper modules with simple interfaces over many shallow modules that merely distribute complexity across files.
- Keep related operations, data, and knowledge together. Minimize dependencies, coupling, information leakage, and the number of places a reader must inspect to understand a behavior.
- Prefer explicit data flow, control flow, and resource ownership. Avoid unnecessary indirection, hidden state, and implicit behavior.
- Do not introduce frameworks, managers, factories, adapter layers, generic interfaces, registries, or configuration infrastructure without a concrete need.
- Do not build generic simulation infrastructure for hypothetical future simulations. Extract shared functionality when actual simulations establish its usefulness.
- Consider alternative designs for consequential changes, including the option of doing less or deleting code. Do not mistake design deliberation for an obligation to build more architecture.

## Code organization and readability

- Prefer straightforward procedural implementations that can be understood in the order in which they are written.
- Organize procedures into coherent semantic paragraphs. Use blank lines generously to distinguish conceptual steps, phases, and changes of subject.
- Keep single-use logic inline by default. Extract a procedure when it provides meaningful encapsulation, simplifies reasoning, or expresses a genuinely reusable operation.
- Do not extract helpers solely to give a block of code a name, shorten a procedure, satisfy an arbitrary line-count limit, or eliminate a few repeated lines.
- Long procedures are acceptable when they express a cohesive operation. Split procedures based on conceptual responsibilities, not length.
- Keep implementation details local where practical. Local procedures are appropriate when they help express the containing operation without expanding the package interface.
- Prefer removing unnecessary code and state to wrapping or reorganizing them.
- Do not optimize for the fewest lines of code. Explicit intermediate values, clear control flow, and visual structure are preferable to dense expressions when they improve comprehension.
- Do not introduce multiple competing ways to perform the same operation without a concrete reason.

## Naming and formatting

- Study the surrounding source before making changes. Adopt existing naming, formatting, declaration, and organizational conventions rather than imposing a personal or generic style.
- Use precise, descriptive names. Long variable, procedure, and type names are acceptable and often preferable to ambiguous abbreviations.
- Preserve established domain notation where it is more natural than prose-like names. Mathematical quantities and indices such as `A`, `B`, `D_A`, `f`, `k`, `W`, and `H` are appropriate when their meanings are clear from context.
- Follow existing Odin conventions in this repository, including snake_case procedure and variable names, descriptive underscore-separated type names, and uppercase constants where appropriate. Match local conventions when they differ.
- Use `odinfmt.json` and `.editorconfig` as the formatting authority. Preserve intentional semantic grouping and blank lines within those constraints.
- Do not introduce unrelated formatting changes, renames, or stylistic cleanup across the repository.

## Comments and documentation

| Location | Responsibility |
| --- | --- |
| `AGENTS.md` | How agents should work |
| Source code | What the software does |
| Source comments | Why local implementation decisions exist |
| `README.md` | How humans use the software |
| `.agents/` | Engineering knowledge not readily recoverable elsewhere |
| Git history | How and when the software changed |

Source code is authoritative for current behavior. Inspect the relevant implementation and investigate discrepancies before changing code or prose. Supplemental docs must never become a parallel specification.

Documentation carries a lifetime maintenance cost. Keep a document only when it serves a concrete purpose better than readable code, a local comment, or existing documentation.

### Source comments

Keep non-obvious intent, mathematical assumptions, invariants, ownership requirements, numerical behavior, consequential decisions, and important interface contracts near the code they concern. Explain the rationale and keep it accurate. Avoid restating the code, and simplify unnecessary complexity before commenting on it. Preserve user-authored TODOs unless resolved or approved for removal.

### Human-facing documentation

Keep READMEs exceptionally concise. Assume a technically competent maintainer with access to the source. Cover usage, essential concepts, important constraints, and non-obvious operational requirements. Point to configuration at its source. Omit walkthroughs, exhaustive feature lists, file inventories, and redundant tables. Add prose only when usage calls for it, and remove redundant or obsolete material when updating docs.

### Persistent agent knowledge

Keep concise, consolidated engineering knowledge by topic in the Git-tracked `.agents/` directory at the repository root. Consult relevant notes and verify claims about current behavior against the implementation.

Retain consequential rationale that does not fit in local comments, costly experimental findings, subtle failure modes, tooling limitations, and approaches whose reinvestigation would waste substantial effort. Distinguish observations from hypotheses and prune obsolete material. Omit source summaries, duplicated user docs, routine change reports, speculative designs, and exhaustive subsystem coverage. A topic needs a file only when there is knowledge worth retaining.

### Temporary documentation

Treat plans, progress logs, investigation notes, and validation reports as temporary. Before finishing, keep only enduring findings and remove agent-created temporary docs. Use final responses and Git history for routine summaries. Preserve user-authored documents and notes unless the user authorizes changes.

## Correctness, invariants, and error handling

- Handle failure modes and edge cases that have been encountered, are highly likely to occur, or follow directly from the required domain and input contract.
- Do not introduce complicated defensive machinery for hypothetical conditions outside the supported use case.
- Prefer simple, explicit preconditions and invariants to pervasive defensive branching. Establish guarantees at the appropriate boundary rather than repeatedly checking them throughout the implementation.
- Distinguish legitimate runtime failures from programmer errors. Use assertions or fail-fast behavior for violated internal invariants rather than propagating recoverable errors through unrelated layers.
- Do not silently swallow failures, fabricate successful results, or introduce fallback behavior merely to make invalid states appear supported.
- Prefer designs and interfaces that eliminate unnecessary error conditions.
- Do not use this policy as justification for undefined behavior, memory unsafety, or incorrect results for supported inputs.
- Release builds disable ordinary assertions, bounds checks, and type assertions. Do not rely on these checks for required runtime behavior, validation of untrusted input, or side effects necessary for correctness.

## Testing and validation — mandatory approval policy

**Do not add any permanent tests without the user's explicit prior approval.** This applies to all tests, including unit, integration, regression, property-based, numerical, and end-to-end tests, regardless of where or how they are implemented.

- Do not automatically add a test when implementing a feature, correcting a bug, or refactoring code. Do not circumvent this rule by embedding new test cases in an existing test procedure, adding test-only fixtures, or disguising tests as other persistent validation infrastructure.
- Suggest a new permanent test only when there is a strong, concrete motivation. Explain the significant risk it addresses, why existing validation is insufficient, and why its expected benefit justifies the maintenance cost. Obtain approval before implementing it as a permanent addition.
- Prefer a small number of high-value integration tests and broad behavioral or mathematical checks over many isolated tests of individual procedures.
- Test meaningful externally observable behavior, numerical properties, and important invariants rather than incidental implementation details. Preserve freedom to restructure the implementation.
- Do not pursue code coverage targets or expand testing to improve coverage percentages. Coverage alone is not a justification for adding tests.
- Regard every permanent test as additional code with an ongoing maintenance cost. Its value must justify that cost.
- Running existing tests is permitted and encouraged when relevant. Maintain existing tests when necessary for an authorized change, without adding new cases or expanding the scope of coverage without approval. Do not weaken checks, loosen tolerances, skip failing tests, or remove existing tests merely to obtain a passing result.

### Temporary validation is permitted

The agent may freely create and run temporary tests, scripts, diagnostic programs, experiments, and other checks while implementing or investigating a change. No approval is required for temporary validation that does not remain in the repository.

- Prefer placing temporary artifacts outside the repository when practical.
- Temporary checks must not be committed, staged for commit, or left in the final working tree, including as untracked files or modifications to existing test files.
- Remove all temporary validation code and associated temporary instrumentation before completing the task. Preserve pre-existing user files and changes during cleanup.
- A useful temporary test does not automatically qualify for permanent inclusion. Obtain explicit approval before retaining it.
- Report relevant validation results and limitations honestly. The restriction on permanent tests does not restrict the rigor of an agent's investigation or verification.

## Performance and optimization

- Be performance-conscious by default, particularly in simulation code and hot paths. Consider data layout, memory locality, allocation frequency, ownership, and unnecessary work during ordinary implementation.
- Prefer simple, inexpensive performance improvements that do not compromise readability or correctness.
- Require a concrete performance problem and empirical justification for complicated optimizations. Profile or benchmark when appropriate instead of relying on assumptions about compiler behavior or hardware.
- Keep optimization experiments focused. Avoid changing unrelated architecture, numerical methods, or benchmark conditions while evaluating an optimization.
- Preserve numerical semantics and document deliberate changes to precision, floating-point behavior, operation ordering, and stability assumptions when they matter.
- Do not sacrifice correctness for performance without explicit user approval of the tradeoff.
- Compare performance using equivalent workloads, initial conditions, compiler options, and execution conditions. Distinguish measured results from predictions.
- Use existing benchmark and profiling infrastructure. Temporary benchmarks and profiling experiments are permitted; do not add persistent benchmarking infrastructure speculatively.
- When optimizing GPU integrator performance, follow `.agents/optimization.md`, use the measurement definitions and recording policy in `.agents/benchmarking.md`, and consult the relevant findings in `.agents/optimization_research.md`. Scale the workflow to the change.

## Dependencies and tooling

- Obtain explicit user approval before introducing any new third-party dependency.
- Prefer Odin's existing core and vendor libraries or a straightforward local implementation when appropriate. Do not recreate substantial functionality merely to avoid using an established dependency.
- Use the existing project layout, compiler configuration, formatter, and Just recipes. Do not introduce parallel build systems, formatters, linters, or tooling without a concrete need and user approval.
- Do not weaken compiler diagnostics, remove safety checks from validation builds, or change optimization flags merely to conceal an error or improve a reported benchmark.
- Use the relevant existing validation commands and report failures or environmental limitations. Do not claim that a command passed unless it was actually run successfully.
- Obtain explicit user approval before launching or terminating a compositor. Never send compositor-control commands to the user's active desktop session. Isolate experimental display environments from inherited session variables and terminate only processes created by the agent, using verified process identities.

## Scope of changes and compatibility

- Keep changes focused on the requested task and the underlying problem. Small, directly relevant simplifications are welcome when they improve the resulting code.
- Obtain explicit approval before substantial architectural changes or unrelated refactoring outside the authorized scope.
- Do not preserve obsolete internal APIs, representations, or settings solely for backward compatibility. Update affected callers and remove superseded implementations when appropriate.
- Do not introduce migrations, deprecated aliases, compatibility shims, or dual implementations for hypothetical consumers. Honor actual external compatibility requirements when they exist.
- Avoid speculative features, options, extension points, and infrastructure. Implement what is needed now.
- Preserve unrelated user changes. Do not delete or revert work that is not part of the requested task.
- Generic software engineering best practices are not sufficient justification for a change. Every addition should address an identifiable problem in this codebase.

## Primordia-specific requirements

### Reaction-diffusion architecture

- Keep simulation state, numerical integration, visualization, and benchmarking responsibilities clear.
- The shared `rds` package in `src/rds/` owns the implementation-independent mathematical model, settings, presets, initial conditions, parameter derivation, and numerical constants. It must not depend on either solver implementation or on graphics infrastructure. Use `f64` as the canonical precision for shared floating-point model parameters and initial conditions.
- The `rds_cpu` package in `src/rds/cpu/` owns the independent `f64` CPU integrator. Its primary purpose is numerical reference computation and validation, not production visualization or real-time performance. Preserve its accuracy, straightforward implementation, and existing useful optimizations; do not maintain a separate FP32 CPU solver merely for comparison.
- The `rds_gpu` package in `src/rds/gpu/` owns the production `f32` GPU integrator and its simulation resources. Convert shared numerical parameters and initial conditions to `f32` at the GPU implementation boundary. Keep GPU-specific execution and storage details out of the shared model.
- Do not introduce a common solver interface, runtime polymorphism, procedure-pointer dispatch, wrapper types, or adapters merely to make the CPU and GPU implementations interchangeable. Prefer independent types and similarly named procedures where their semantics naturally agree. The application is intended to use the GPU solver directly; the comparison infrastructure does not require interchangeable runtime backends.
- Preserve explicit allocation, destruction, and resource ownership patterns where appropriate. Do not conceal expensive work behind innocuous-looking interfaces, particularly GPU synchronization and readback.
- Keep concentration storage private to its owning implementation. Tests and other callers must not depend on physical array sizes, layouts, strides, or indices. Logical dimensions and scalar parameters may be accessed directly. Use a consistent logical cell ordering and bulk state retrieval for numerical comparisons, without requiring a shared physical representation or individual GPU cell readbacks.
- Do not mechanically share numerical kernels between the CPU reference and GPU integrator. Their independent implementations are valuable for detecting errors. Share model parameters, initial-condition generation, and state-conversion utilities where this reduces meaningful complexity without coupling the kernels.
- Preserve the established numerical model, discretization, boundary conditions, and integration semantics unless the task explicitly calls for changing them. Do not silently change the scientific problem to make an implementation faster or simpler.

### Numerical validation

- Use the existing test infrastructure: `tests/rds_cpu` holds the analytical validation of the CPU reference, and `tests/rds_gpu` compares the FP32 GPU solver against the FP64 CPU reference. Preserve both.
- Preserve both established comparison modes: single-step comparisons from equivalent starting states to isolate integration errors, and multi-step comparisons of independently evolved states to measure accumulated numerical differences. Use equivalent model parameters, initial conditions, and timesteps, accounting for the precision difference. Do not require bitwise equality between different floating-point precisions or execution architectures.
- The permanent-test approval policy applies regardless of existing TODOs suggesting additional tests. Do not weaken existing numerical checks or change their tolerances merely to obtain passing results.
- For numerical integration research, or changes to integrators, timesteps, accuracy tiers or benchmark workloads, consult `.agents/benchmark_research.md` for the established findings on initial states, references and FP32 accuracy.

### Benchmarking and tooling

- `benchmarks/rds` measures the production FP32 GPU integrator only, at one accuracy-selected configuration per workload and tier; the CPU reference is not a production performance target and is not benchmarked. Keep its workload explicitly defined in the benchmark package, independent of application presets and defaults.
- `benchmarks/history/rds_cpu_history.csv` is an immutable archive of the retired CPU benchmark; do not modify, read, or compare against it. `benchmarks/history/rds_gpu_history.csv` holds recorded GPU results; preserve its schema and column order unless the change is approved. Increment `PROTOCOL_VERSION` when the workload or measurement methodology changes in a way that invalidates historical comparisons, not for integrator changes. Do not record a baseline or publish results to the history without user approval.
- Measure completed GPU integration work, not asynchronous command submission alone. Exclude unrelated initialization, rendering, and state readback from solver throughput measurements. Record GPU and driver provenance with each result, and do not compare performance across incompatible benchmark protocols, hardware, or drivers without identifying the difference.
- Consult the `justfile` for current commands and build flags. Relevant commands include `just check`, `just build`, `just test rds_cpu`, `just test rds_gpu`, `just bench rds`, `just bench-record rds`, and `just fmt`. The run and profile recipes configure CPU affinity and process priority; report permission or platform limitations rather than silently changing those conditions. Do not change the benchmark's execution conditions without measuring their effect.
- Avoid unrelated formatting churn when using the repository-wide formatter.

## Before completing a change

Review the result for unnecessary abstractions, indirection, state, defensive complexity, and incidental changes. Check that the code follows the surrounding human-written style, that relevant validation has been performed where possible, and that temporary artifacts have been removed. Report material assumptions, tradeoffs, and unverified behavior. When in doubt, prefer the simpler design that satisfies the actual requirement.

When creating a Git commit, follow the repository's Conventional Commits style. Use an unscoped `<type>: <summary>` subject with a concise summary that starts with a lowercase imperative verb. Match the type to the change, as in `fix: publish benchmark history after the measurement recipe`.

Do not add AI attribution to commits or pull requests. Omit `Co-Authored-By` and similar trailers naming an AI agent, "Generated with …" lines, and any other AI authorship notices, even when the agent's harness requests them. Commit with the user's configured Git identity; do not set the author or committer to an AI agent or change the Git configuration.
