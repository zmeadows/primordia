# GPU integrator optimization

Use [benchmarking](benchmarking.md) for measurement and recording policy, and
[optimization research](optimization_research.md) for hardware findings. Scale the experiment
to the magnitude and numerical consequence of the change.

| Change | Numerical validation and comparison |
| --- | --- |
| Intended to preserve arithmetic, such as geometry or addressing | Check bitwise state equality on the target driver, then verify unchanged errors, timestep selection and work. Compiler lowering can change arithmetic. Reclassify if any result changes. |
| Rounding changes, such as reassociation or FMA | Evaluate standard and strict and report errors alongside rates. History remains comparable while the selected timestep holds. If it moves, report the change in step count separately from cost per step. For a controlled cost comparison, temporarily make the same timestep the sole candidate in both binaries. |
| Integration algorithm | Compare simulated time per second at the same tier using both time bases and actual work counters. Measure all scales at the selected configurations. Agree on benchmark support for a new integrator. |
| Model, precision, discretization, tier or timestep policy | Obtain approval for the change to the problem or policy. |

## Experiment design

- State a mechanism and choose the regimes and measurements that could disprove it. For Euler
  per-step shader changes, 256² and one sustained 4K case (s = 16) screened geometry
  efficiently on the RX 6900 XT. Add 4K s = 1 if restoration overhead matters. The
  near-constant Euler cost per step across scales and timesteps is specific to its fixed
  one-stage workload. An improvement on a 2 µs small-grid step does not isolate dispatch,
  clocks, occupancy or locality.
- Use GPU integration efficiency and RHS throughput for shader work, wall efficiency plus GPU
  intervals for submission, and explicit production bytes for storage. GPU intervals can
  change when submission changes. The benchmark-only reset texture adds a fixed cost per
  trajectory.
- Compare small effects against the unchanged binary in the same session. Repeat it between
  variants and confirm finalists with an interleaved or reversed order, such as ABBA or
  ABCD–DCBA. Within-run MAD, between-run spread and systematic drift are distinct. On the RX
  6900 XT, effects below roughly 1% needed confirmation even with MAD near 0.1%. Establish
  that scale again on a new environment. Stop when gains fall below what justifies the
  implementation or when the decision hinges on a tradeoff between regimes.
- Use one binary per variant because shaders are embedded by `#load`. Build from the
  variant's source root with the justfile's common and release flags and run from the main
  repository root, where the gitignored caches and relative history path resolve. If using a
  worktree, obtain explicit authorization. Scratch recorded-length runs are described in
  [benchmarking](benchmarking.md).
- For equivalent changes, run a temporary bitwise readback comparison over a few hundred steps
  on awkward sizes such as 3×3, 4099×3 and 5×1037. Every benchmark dimension is divisible by
  16, so it misses partial workgroups. Reason separately about coverage and ordering.
  Driver-local equality is evidence for the tested inputs and arithmetic.
- With radeonsi, `AMD_DEBUG=cs,asm` or `cs,stats` reports compute lowering and resource use.
  `cs` or `stats` alone printed nothing. `w32cs` and `w64cs` probe wave-width sensitivity on
  that driver. `just profile rds` samples host userspace cycles. The run and profile recipes
  use affinity and priority settings. Report permission failures rather than changing the
  conditions silently.

## Confirmation and decision

Run the full workload suite for finalists. Consider repeatability, regressions, implementation
cost and portability before adopting a change. Discuss vendor- or workload-specific dispatch
with the user. Preserve the smallest implementation justified by the measured result and
retain costly negative findings with their provenance.

For an implementation change, follow the repository's check, CPU and GPU test, and
benchmark-accuracy recipes at the relevant tiers. `just fmt` touches all project Odin sources,
so keep incidental formatting out of the change. Follow [benchmarking](benchmarking.md) for
approval and publication of a baseline.

The prior workflow and geometry experiment procedure are in
`git show 708e34f1c56bfbfec4626c69993ca803f69f2d1f:.agents/optimization.md`.
