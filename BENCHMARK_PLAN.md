# Primordia benchmark system — implementation plan

## Objective

Turn the existing reaction-diffusion benchmark into a stable performance-history system for the upcoming integrator optimization campaign. Preserve its actual numerical workload and build/execution conditions; improve the measurement policy and reporting, and add an explicit way to record a complete suite against a Git revision.

Follow `AGENTS.md` throughout. In particular, minimize lifetime complexity, work from concrete requirements, prefer straightforward Odin procedures and explicit ownership, and avoid speculative abstractions. No permanent tests or new third-party dependencies are authorized. Temporary validation is encouraged and must be removed before completion.

The user authorizes incremental commits of the implementation and directly relevant documentation. Proceed through all stages without approval gates unless a decision genuinely requires user input or conflicts with `AGENTS.md`.

## 1. Starting point and scope

This plan was prepared against the archive at commit `a47dc6305c8ba037cfb0cb54f9d640e715bab81a` (clean working tree in the supplied snapshot). Inspect the live working tree before editing; the live repository takes precedence.

Relevant files:

- `AGENTS.md`: binding project conventions, particularly the permanent-test approval policy, semantic compression, performance, and numerical correctness.
- `benchmarks/rds/main.odin`: eight explicit benchmark calls, a forced-inline benchmark procedure, fixed work per sample, fresh simulation per sample, five-second time limit, MCUPS median/MAD reporting.
- `src/common/stats.odin`: existing destructive median and MAD implementations; reuse rather than invent another statistics library.
- `src/rds/rds.odin`: production f32 integrator, `MAX_DT = 1` in the snapshot, allocation and state ownership.
- `src/common/common.odin`, `src/common/init.odin`: resolution mapping and FTZ/DAZ initialization.
- `src/rds/init_cond.odin`: deterministic boundary-seed initializer.
- `justfile`: optimized benchmark build, existing positional compiler-argument forwarding, CPU affinity and process priority.
- `tests/rds/main.odin`: existing numerical validation; do not add cases without explicit approval.

Do not optimize the integrator as part of this work. Do not change numerical methods, initial conditions, floating-point settings, compiler flags, resolution presets, existing CLI/Just command semantics, or the reference integrator. The unresolved compilation-context-dependent throughput anomaly is not the subject of this implementation. Preserve the complete suite and explicit call structure initially, and measure whether the infrastructure change itself affects throughput. Do not hide a material difference.

## 2. Fixed workload and measurement definitions

Keep this suite, in this order, using the current warmup and timed integration counts:

| Preset | Width | Height | Warmup steps | Timed steps |
|---|---:|---:|---:|---:|
| Square_32 | 32 | 32 | 2048 | 8192 |
| Square_64 | 64 | 64 | 512 | 2048 |
| Square_256 | 256 | 256 | 32 | 128 |
| Square_384 | 384 | 384 | 16 | 64 |
| Square_960 | 960 | 960 | 4 | 12 |
| Square_1536 | 1536 | 1536 | 2 | 5 |
| Landscape_2048 | 2048 | 1152 | 2 | 5 |
| Landscape_3840 | 3840 | 2160 | 1 | 2 |

Use the existing `BENCH_SIM_SETTINGS` (`.A_Double`, `.Coral`, `.Boundary_Seeds`), `rds.MAX_DT`, and production `rds.sim_integrate`. For each sample create the same initial state, warm up, time only the fixed number of integration steps, and destroy the simulation. Do not replace fresh initialization with continuous integration or adaptive batch sizing.

For a sample with elapsed integration time `t` (seconds), width `W`, height `H`, and `S` timed steps:

```
cell_updates = W * H * S
simulation_time_advanced = S * f64(dt)
MCUPS = 1e-6 * cell_updates / t
P = simulation_time_advanced / t
```

A cell update means advancing both species at one logical grid cell by one complete integration step; do not count halo cells, species separately, or internal stages as additional logical updates. `P` is simulation-time units per wall-clock second, not a dimensionless percentage or display FPS. It may be greater than one. If the integration method or dt becomes variable later, P must use actual simulation time advanced. Comparisons of P across different numerical methods require comparable accuracy; do not claim such equivalence here.

For the current fixed-step workload, `P = MCUPS * (1e6 * dt / (W * H))` per sample. The factor is positive and constant within a configuration, so median, MAD, and both confidence bounds can all be obtained by scaling the corresponding MCUPS statistics. Maintain one sample array rather than duplicating it for P. Document this assumption beside the derivation.

Use the unscaled median absolute deviation (MAD), not standard deviation or a standard error. Relative MAD is a display-only derived percentage. Distinguish dispersion from uncertainty in the median. Check actual elapsed durations and computed values are positive and finite; impossible results must fail clearly even in release mode. Ordinary assertions are disabled by the release flags.

## 3. Automatic stopping policy

Replace `wall_clock_sec` with a fixed, shared policy local to the RDS benchmark:

```odin
BENCH_MIN_SECONDS   :: 5.0
BENCH_MAX_SECONDS   :: 60.0
BENCH_MIN_SAMPLES   :: 32
BENCH_CONFIDENCE    :: 0.95
BENCH_REL_PRECISION :: 0.005
BENCH_CHECK_EVERY   :: 16
```

Use monotonic wall-clock time for duration limits. These limits cover the entire configuration's sampling loop, including setup, warmup, timed integration, cleanup, and intermediate convergence checks. Time only the integration steps for MCUPS/P. No per-sample output or file/Git operations in the timed region.

- Collect at least 32 samples and run for at least five seconds before declaring convergence.
- Check at sample 32 and every 16 samples thereafter when the minimum elapsed time has been reached. Also evaluate once on reaching the maximum duration, even if between checkpoints.
- Converge when **both** endpoints of the confidence interval are within 0.5% of the positive median: `(median - lower) / median <= 0.005` and `(upper - median) / median <= 0.005`.
- Stop at the first qualifying check, or at the 60-second cap. Do not start another sample once the cap is reached; allow the in-progress sample to finish. The cap is soft, not a timeout that interrupts integration.
- At the final check, if all minimum and precision requirements hold, mark converged; otherwise report `converged=false` and the actual achieved interval, including at the time cap. A nonconverged result is a valid measurement, not an execution failure.
- If very slow future configurations provide too few samples for any finite interval at the required confidence level, report the median/MAD of available samples, mark not converged, and leave the unavailable CI endpoints empty in CSV (not zero, NaN, or a fabricated interval).

Fixed sample workloads remain unchanged. Faster integrators will generally yield more samples in the minimum time. Slower/noisier configurations can run longer. The eight-configuration suite can take approximately 40–480 seconds plus final-sample overrun, setup outside configuration timers, build, and reporting. Do not shorten the policy for convenience during real measurements.

### Confidence interval: exact distribution-free order-statistic construction

Use a two-sided nonparametric confidence interval for the population median, not a normal approximation, MAD-based standard error, or bootstrap.

For `n` sorted observations `x[0 .. n-1]`, define `B ~ Binomial(n, 0.5)`. Find the largest integer `k >= 1`, with `k <= floor(n/2)`, satisfying

```
2 * Pr(B <= k - 1) <= alpha_n
```

The interval is `[x[k-1], x[n-k]]`. If no such `k` exists, report that no finite two-sided interval is available. These rank conventions are zero-based for array indices; be careful with off-by-one errors. Under independent, identically distributed samples this is a conservative distribution-free interval, also valid in the presence of ties. A one-sample median is still reportable even though this CI construction cannot provide useful finite bounds.

### Repeated looks: account for optional stopping

An ordinary fixed-sample 95% interval is not a valid 95% guarantee if repeatedly inspected and used to decide when to stop. Use this deliberately simple conservative alpha-spending schedule, defined for **every possible sample count** `n >= 1`:

```
alpha = 1 - BENCH_CONFIDENCE
m = BENCH_MIN_SAMPLES
alpha_n = alpha * m / ((n + m - 1) * (n + m))
```

Perform the arithmetic in f64, converting `n` before multiplication. The terms telescope and sum to `alpha` across all positive `n`. The union bound therefore provides at least 95% simultaneous coverage over all inspected sample counts under the stated sampling assumptions, including the data-dependent count reached at the time cap. No mutable alpha budget, bootstrap, or extra statistical framework is required. The actual per-look interval is wider than a nominal fixed-n 95% interval; describe the result as a **sequentially adjusted 95% median interval**. This conservative choice trades some additional runtime for simple defensible inference.

Implement the binomial rank calculation accurately in f64. Do not use factorials, integer binomial coefficients, or a recurrence that starts at `2^-n` in ordinary floating point and becomes stuck at zero for large n. One straightforward option is a log-PMF recurrence starting at `log_p = -f64(n) * log(2)`, incrementing `log_p` by `log(n-j) - log(j+1)` from j to j+1, and summing `exp(log_p)` in the lower tail until the permitted probability is exceeded. Underflow of individually negligible far-tail terms is harmless; ensure the recurrence itself remains finite. Use a stable equivalent if simpler with verified Odin core APIs. Work in the lower tail only and handle numerical threshold comparisons conservatively. Validate rank selection against independent known values.

Statistical assumptions matter: repeated benchmark samples may be correlated, CPU frequency may drift, and compilation can change the kernel. The interval is conditional on approximately independent draws from a stable timing distribution and is not a bound on systematic measurement error. The correction is per configuration, not simultaneous coverage across all eight resolutions or across commits. Do not describe convergence as proof of a performance difference.

### Implementation structure

Keep the stopping logic and sample collection explicit and readable in the benchmark package. The statistical rank calculation is a coherent operation suitable for a small helper; do not construct a general-purpose benchmarking framework.

The sample array may be sorted in place at checkpoints; its chronological order is not required. Append subsequent observations normally and sort again at the next check. Compute the final median and interval before calling `mad_in_place`, since MAD overwrites the observations. Compute MAD once, after stopping, not at every convergence check. Avoid an extra sample allocation unless a concrete requirement arises. Reuse existing `median_in_place` and `mad_in_place`, adapting only directly necessary helpers if useful. Do not change unrelated `mean` or other math procedures.

A small result struct containing actual dimensions, counts, elapsed time, convergence state and metric summaries is justified by the requirement to report and record the same data. Return/store one result per resolution; keep fixed-size suite results where practical. Keep recording out of the measurement loop. Prefer a single implementation in `benchmarks/rds`; split files only along meaningful responsibilities (e.g. statistical sampling versus CSV recording) if that genuinely improves the code.

## 4. Human-readable output

Both normal and recording runs print the same statistics for all eight resolutions. Preserve the useful existing MCUPS median ± MAD and relative MAD presentation; add P, sequentially adjusted 95% CI endpoints, sample count, elapsed seconds and an explicit convergence status. One compact block per configuration is fine. Label MAD and CI unambiguously. Print enough precision to distinguish small differences, and clearly distinguish missing intervals.

Output is untimed. Do not add automated plots, comparison dashboards, or raw-sample persistence.

## 5. Persistent CSV schema

Path: `benchmarks/history/rds.csv`. Track it in Git, with one header row and one row per configuration per intentionally recorded suite. History is logically append-only: never rewrite old values, deduplicate commits, or synthesize historical results. An atomic replacement that preserves all old bytes/rows and appends the new suite is compatible with this requirement.

Use this exact initial column order:

```csv
timestamp_utc,git_commit,git_tag,protocol_version,width,height,dt,warmup_steps,bench_steps,samples,elapsed_sec,converged,mcups_median,mcups_mad,mcups_ci_lower,mcups_ci_upper,p_median,p_mad,p_ci_lower,p_ci_upper,compiler_version,cpu,cpu_affinity,nice
```

| Column(s) | Definition |
|---|---|
| `timestamp_utc` | Shared UTC ISO 8601 run-start timestamp, captured once for the suite; use as the grouping key for this serial recording workflow |
| `git_commit` | Full Git HEAD object ID of the source actually built |
| `git_tag` | Exact tag at HEAD, empty if none; if multiple, use the lexicographically first exact tag, deterministically |
| `protocol_version` | Integer, initially 1 |
| `width`, `height` | Actual logical grid dimensions, not padded strides |
| `dt` | Actual fixed integration step used, not merely a requested value |
| `warmup_steps`, `bench_steps` | Actual per-sample step counts |
| `samples` | Total complete timed samples used in the summary |
| `elapsed_sec` | Actual configuration sampling duration, including setup/cleanup/check overhead, excluding final MAD/reporting and build |
| `converged` | `true` or `false`, using the stated stopping criteria |
| `mcups_median`, `mcups_mad` | MCUPS median and absolute (unscaled) MAD |
| `mcups_ci_lower`, `mcups_ci_upper` | Sequentially adjusted 95% median interval, in MCUPS |
| `p_median`, `p_mad` | P median and absolute MAD |
| `p_ci_lower`, `p_ci_upper` | Corresponding P interval |
| `compiler_version` | Actual `odin version` output, normalized to a single line if necessary |
| `cpu` | Actual CPU model string |
| `cpu_affinity`, `nice` | Affinity specification and successfully applied scheduling priority for this run |

The last two fields are deliberately included because the Justfile permits overrides of `default_cpu` and `default_nice`; otherwise two runs on different core classes or scheduling conditions would appear equivalent. Fixed release flags and the full workload are documented by protocol version; recording disallows arbitrary additional compiler flags for v1. Normal benchmarking continues to accept them. Use full usable f64 precision (e.g. 17 significant decimal digits or a verified round-trip formatter), locale-independent decimal points, ordinary CSV quoting/escaping for text, and empty fields for unavailable bounds and absent tags. Do not persist formatted console strings or derived relative MAD.

Use a small README at `benchmarks/README.md` to document schema, units, command syntax, statistical assumptions, policy, workload and execution conditions. Keep it the canonical description of protocol v1, including compiler flags, initial condition, presets, FTZ/DAZ and suite order. Increment the protocol version if benchmark methodology changes materially; ordinary integrator optimizations under the same measurement contract do not require a version bump. A different dt or numerical method must be interpreted in light of accuracy and workload, not blindly compared.

Do not add a schema migration system or a configurable schema. If an existing file has an incompatible header, refuse to append and explain the mismatch.

## 6. Justfile and recording workflow

The current public commands and their behavior are constraints. In particular:

```sh
just bench rds
just bench rds <additional Odin compiler flags>
just bench-record rds
```

The third command is the only new public recipe needed. `bench-record` must compile the same benchmark package with the existing `common_flags` and `release_flags`, to the same kind of executable, and run with the same `renice`/`taskset` policy. Recording is a runtime `--record` option (not a compile-time define or separate benchmark kernel). Normal invocation never reads/writes history, requires no clean Git tree, and retains its existing compiler flag forwarding behavior.

Do **not** introduce `bench-pinned`, `run-pinned`, `bench-unpinned`, or a new scheduling toggle. Preserve current `default_cpu=2`, `default_nice=-10`, `ODIN_CLANG_PATH`, `-microarch:native`, optimization level, and runtime safety policy. Honor existing user overrides. Do not alter debug/run/profile/test/build/format/clean recipes' behavior. The existing `run-profile` TODO about benchmark profiling is outside this task and should remain.

Recording is a small concrete extension of the existing workflow. It is acceptable to duplicate the short build and pinned-execution recipe bodies if that is simpler than a new generic shell layer; use the existing shared flag variables, keep them consistent, and retain argument boundaries. Extract a common helper only if it really reduces complexity without changing the existing `*extra` forwarding. No additional build system, runner, or scripting language.

### Recording contract

Implement one deliberate, serial recording path:

1. Before compiling, require a clean Git working tree (staged, unstaged and untracked non-ignored files), except the exact history CSV. Verify the source revision and collect full commit, exact tag, toolchain/CPU metadata and a shared UTC timestamp. Use normal Git commands and existing Linux utilities; do not introduce a Git library. Resolve metadata from the repository root, not from an arbitrary caller directory. Fail clearly if required metadata or scheduling cannot be established. Do not silently fall back to unpinned execution. History-only edits are allowed so multiple deliberate records can be collected before committing the data.
2. Build with the same release flags as `just bench rds`. For v1 `bench-record rds` accepts no extra compiler flags; experiments using such flags belong in ordinary `bench`. Verify that the source revision/worktree is still valid at the end of the run before publishing.
3. Run the same benchmark executable with `--record` and an explicit output destination and provenance supplied by the Just recipe. Use simple runtime argument handling or narrowly scoped environment variables for metadata, whichever is clearer in the installed Odin version. Reject malformed recording invocations rather than generating anonymous history. No record-specific changes inside the numerical hot path.
4. Collect all eight result rows before publication. The simplest robust division of responsibilities is for the executable to emit a complete CSV batch to a unique temporary file under `build/benchmarks` only after all eight configurations finish; the Just recipe owns Git preflight/postflight and publishing the batch. The staging file should contain the same header as history, with the eight data rows. On failure, interruption, changed HEAD or dirty source tree, do not publish the batch. Clean up the staging artifact on normal and handled failure paths. Treat `converged=false` as recordable data, not failure.
5. Check the existing history header before appending. Publish the complete suite without risking a partially appended record from a handled write error: for example, copy the existing history and the new data rows (without a duplicate header) into a temporary sibling file, then rename it over the history file on success. Keep old data unchanged. The initial history may be a committed header-only CSV. Assume one recording process at a time; document this instead of introducing locking/concurrent-writer support. Do not claim crash/power-loss durability beyond the actual implementation.
6. Report the history path, commit/tag and whether recording succeeded. Make filesystem/Git/build/scheduling failures visible via a nonzero exit status. Normal `bench` must not modify the history even when the source tree is dirty.

The temporary-file and pre/postflight design is a proposed implementation, not a requirement to add numerous wrappers: a simpler equivalent satisfying the same guarantees is welcome. Do not auto-tag, auto-commit, push, or manufacture results as a side effect of `bench-record`. Source commits by the implementing agent are a separate concern.

### Directly relevant Justfile cleanup

- The `run` recipe currently says it builds without scheduling restrictions, then runs the optimized application. Clarify that the *execution* is pinned and priority-adjusted, as is already implemented. The benchmark comments already correctly distinguish build and execution.
- Document the distinction between `bench` (exploratory, accepts extra compiler flags) and `bench-record` (canonical, Git-associated, same scheduling and optimization flags).
- Retain `set positional-arguments` and the existing generic `bench simulation *extra` interface. If the new record recipe takes a simulation argument, only promise recording for `rds` today; do not implement hypothetical support for other simulations.
- Preserve unrelated comments/TODOs and existing commands. Resolve the RDS history and untimed-output TODOs only once their requirements are actually met. Avoid unrelated formatting or structural churn.

## 7. Staged implementation and commits

Each stage should be a coherent commit, with directly relevant validation before committing. The agent is authorized to create commits freely and may adjust stage boundaries for correctness and reviewability. Use concise commit messages consistent with the repository's history. Do not stage unrelated user changes. If the user has placed this plan in the root as a new untracked file, it is authorized to commit the plan separately before recording validation; never evade the clean-tree rule by ignoring all Markdown/untracked files.

### Stage 0 — Inspect and baseline

- Read live `AGENTS.md`, `git status`, the files listed above, and installed Odin/Just versions. Confirm actual command syntax and core API availability against the installed toolchain; do not invent API names.
- Run the current full `just bench rds` with the existing pinned conditions; preserve the console results outside the tracked history. Run existing validation as relevant. No record of the old five-second policy should be relabeled as v1.
- Note any pre-existing failures or deviations from the snapshot. Preserve the current eight-call suite and settings.

### Stage 1 — Statistics and adaptive measurement

- Implement the exact rank calculation and stopping policy; replace the arbitrary duration argument, retain warmup/step counts, and reuse the existing sample statistics.
- Add the minimal result representation and print MCUPS, P, intervals, convergence status, sample counts and elapsed time from one source of truth.
- Temporarily validate binomial rank selection against independent calculations (e.g. Python standard-library exact integer binomial sums at modest n, a stable independent calculation for large n), ties, odd/even lengths, insufficient samples, no finite bounds, positive scaling of P, and stopping at the time limit. Include sizes where `2^-n` underflows in f64. Confirm alpha spending and both endpoint precision checks.
- Use temporary policy overrides/source experiments for cap and convergence cases, outside permanent code. Restore all changes, and run a real full suite with final policy. Compare observed MCUPS with the initial baseline and investigate materially changed performance; report any remaining compilation-context issue rather than silently changing numerical code.
- Commit the statistics/benchmark changes. Example: `feat: add adaptive reaction diffusion benchmark statistics`.

### Stage 2 — CSV and explicit recording

- Implement one CSV serializer and the complete-suite recording path; keep normal benchmark execution free of persistent writes and Git requirements.
- Add the new `bench-record` recipe, metadata/preflight/postflight, and any directly relevant Justfile comment clarifications. Preserve every existing public command and flag behavior.
- Add the header-only `benchmarks/history/rds.csv` and the concise README documenting the complete protocol.
- Validate the normal and recording paths, header/field ordering, actual Git metadata, consistent run timestamp, eight rows, quoting/round-trip numbers, nonconverged rows, repeated recordings, and refusal to publish on dirty source or invalid destination/header. Check that history-only changes are accepted. Test failed/incomplete suite handling with temporary artifacts.
- Use a disposable clean worktree or temporary validation destination/fixture (not a permanent public option) for recordings used solely to validate functionality. Do not leave smoke-test measurements in tracked history.
- Commit the recording implementation and documentation. Example: `feat: record benchmark history against git revisions`.

### Stage 3 — Final validation and simplification

- Run the relevant existing commands: `just check`, `just build`, `just test rds`, `just bench rds`, and formatting via the existing `just fmt` workflow (avoid unrelated formatter churn). Confirm normal `bench` still forwards additional compiler arguments as before. Validate `bench-record rds` end to end from a clean committed state using a disposable worktree if needed; run with the actual pinned settings, not an unreported fallback.
- Compare throughput and measurement overhead against the old baseline. Confirm that normal and record executions share the same binary/build flags and workload, and that CSV/Git work is outside the integration timing. If the infrastructure changes the generated hot loop materially, investigate, document, and avoid pretending historical results are equivalent.
- Review for unnecessary helper layers, code duplication that actually matters, repeated work, allocation/ownership mistakes, unneeded dependencies, release-mode error paths and documentation drift. Remove all temporary tests, scripts, generated diagnostic files and instrumentation. Preserve pre-existing user changes.
- Commit any directly relevant corrections. Leave history header-only if no genuine canonical recording was specifically requested; the user's first intentional `just bench-record rds` will establish the v1 baseline. Do not create a Git tag on the user's behalf.

## 8. Completion criteria and boundaries

The task is complete when:

- All existing public Just commands remain intact; `just bench rds` remains pinned and read-only with respect to history.
- `just bench-record rds` records exactly one complete eight-row suite using the same build flags and runtime conditions, with verifiable source provenance.
- The benchmark uses the adaptive policy, correctly distinguishes MAD from uncertainty, and reports achieved precision even when not converged.
- The CSV schema is stable, documented, and directly plottable; no raw-sample history or plotting subsystem is added.
- The integrator, numerical reference, and fixed sample workload remain unchanged.
- Relevant existing validation and temporary checks have been run where possible, and no new permanent tests, dependencies, or temporary artifacts remain.
- All authorized implementation changes are committed, unrelated user changes are untouched, and the final report lists commits, measured before/after behavior, validation performed, any convergence or permission issues, and remaining limitations.

Do not ask for approval at the end of each stage. Use the user's explicit authorization to continue and commit. Ask only if completing the agreed scope truly requires a decision not already covered (e.g. a necessary dependency, changing numerical semantics, retaining permanent tests, changing existing command semantics, or a substantial unrelated architectural change). Report environmental blockers honestly; do not weaken flags, reduce the canonical duration, or bypass the clean-tree requirement to make validation pass.

Out of scope: fixing the current integer division/modulo performance anomaly, SIMD/halo-cell optimization, profiling command redesign, adaptive batch sizing, raw sample history, automated plotting, additional metrics, generic benchmark frameworks, historical migrations, and automated Git tagging or pushes.
