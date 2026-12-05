# RDS benchmarks

```sh
just bench rds
just bench rds <additional Odin compiler flags>
just bench-record rds
```

`bench` runs the quick suite from any working tree and accepts extra Odin
compiler flags. `bench-record` runs the reference suite with detailed statistics
and appends one eight-row suite to `benchmarks/history/rds.csv`. Recording uses
the fixed release flags and a clean Git source tree. Staged, unstaged, and
untracked non-ignored changes are checked before the build and after the run.
The history CSV may have local changes.

Both commands use `ODIN_CLANG_PATH=/usr/bin/clang-22` and compile with
`-collection:primordia=src -microarch:native -strict-style -vet -vet-cast -vet-tabs -vet-using-param -warnings-as-errors -o:speed -no-bounds-check -no-type-assert -disable-assert`.
The build runs before `renice` and `taskset` apply the execution settings. The
defaults are logical CPU 2 and nice −10. Override them with Just variables such as
`just default_cpu=2 default_nice=0 bench-record rds`. For comparisons, match the
CPU, affinity, priority, compiler, and protocol. Keep the full suite and its
call order when comparing throughput. The compilation context can change the
generated integration code even when the integrator source is identical.

## Quick mode

`QUICK_BENCH_SECONDS` in `rds/main.odin` sets the total sampling target, currently
20 seconds. Each of the eight grids gets an equal share and runs for at least
eight complete samples. The monotonic clock includes sample setup, warmup,
integration, and destruction. A grid can overrun its share to finish a sample
or meet the minimum. Build time, history reading, and final statistics and
output are outside the target.

Each grid prints its median MCUPS, unscaled median absolute deviation (MAD), and
percentage change in median MCUPS as it completes. Positive changes mean higher
throughput. Quick mode opens the history CSV read-only and uses the last appended
batch, grouped by timestamp and commit. The grid dimensions, time step, warmup
steps, timed steps, and reference protocol must match. Missing or unusable
reference data produces `N/A`. A reference that reached the time cap is usable.
Quick deltas describe observed throughput and carry no significance estimate.

Delta colors follow the unrounded change. Changes at or below −10% are bright
red, changes between −10% and −2% are red, and changes from −2% to +2% inclusive
are gray, as is `N/A`. Changes between +2% and +10% are green, and changes at
or above +10% are bright green. Redirected stdout, a nonempty `NO_COLOR`, or
`TERM=dumb` gives plain text.

Quick mode warns when the recorded compiler build, CPU model, requested
affinity, or applied nice differs from the current run or cannot be verified.
The compiler check uses the build hash when available. The affinity check
compares the requested Just setting. Extra compiler flags can affect
comparability and are absent from history.

## Workload

Each sample creates a fresh production `f32` simulation with `.A_Double`,
`.Coral`, and the deterministic `.Boundary_Seeds` initializer. The simulation
uses a periodic nine-point Mehrstellen stencil, forward Euler at `rds.MAX_DT`
(currently 1), and the common package's FTZ/DAZ initialization. Only the timed
steps enter the throughput measurement.

| Preset | Logical grid | Warmup steps | Timed steps |
| --- | ---: | ---: | ---: |
| Square_32 | 32×32 | 2048 | 8192 |
| Square_64 | 64×64 | 512 | 2048 |
| Square_256 | 256×256 | 32 | 128 |
| Square_384 | 384×384 | 16 | 64 |
| Square_960 | 960×960 | 4 | 12 |
| Square_1536 | 1536×1536 | 2 | 5 |
| Landscape_2048 | 2048×1152 | 2 | 5 |
| Landscape_3840 | 3840×2160 | 1 | 2 |

For a sample taking `t` seconds to integrate `S` steps on a `W × H` grid,
`MCUPS = 1e-6 × W × H × S / t`. A logical cell update advances both species by
one complete step. `P = S × dt / t` measures simulation-time units per wall-clock
second. Fixed `dt` makes every P statistic the corresponding MCUPS statistic
scaled by `1e6 × dt / (W × H)`. When comparing different step sizes or methods,
interpret P alongside numerical accuracy and the work performed per step.

## Reference mode (protocol v1)

Each configuration requires at least five monotonic seconds and 32 samples
to converge. Check at sample 32 and every 16 samples after that once the minimum
time is reached. Stop when both median interval endpoints are within 0.5% of
the median, or at the 60-second cap. An in-progress sample finishes, and the cap
triggers a final check at the actual sample count. Allow 40–480 seconds for
sampling the suite, plus any final-sample overrun. Configuration elapsed time
includes setup, warmup, timed integration, destruction, and convergence checks.
Final MAD calculation and output take place after sampling.

The sequentially adjusted 95% median interval uses sorted sample values at
one-based ranks `k` and `n+1-k`. The largest usable `k` in `1..floor(n/2)` satisfies
`2 × Pr(Binomial(n, 0.5) ≤ k−1) ≤ 0.05 × 32 / ((n+31) × (n+32))`. These per-count
error budgets telescope to 0.05. Spending across all counts covers the
data-dependent final look, which can fall between scheduled checkpoints. The
bound also holds with ties. Coverage applies to repeated looks within one
configuration under approximately independent draws from a stable timing
distribution. CPU frequency drift and serial correlation can affect the results.
Treat measured precision as conditional on the run's timing conditions.

MAD is the unscaled median absolute deviation. The relative MAD shown in the
console measures sample dispersion. A configuration that reaches the cap can
still be recorded. Its row includes the achieved interval when finite bounds
are available.

## History CSV

The header in `history/rds.csv` defines column order. Each suite shares a UTC
ISO 8601 start timestamp captured before the build, full Git commit ID,
lexicographically first exact tag at HEAD if present, and integer protocol
version. Rows report logical dimensions, actual `dt`, the two step counts,
sample count, elapsed seconds, and `true` or `false` convergence. MCUPS and P
each have a median, absolute MAD, and two interval endpoints in their respective
units. Float fields use 17 significant digits. Missing tags and unavailable
bounds are empty fields. The last columns contain the single-line `odin version`,
CPU model, requested affinity specification, and applied nice value.

Run one recording at a time. Odin writes the complete, CSV-escaped batch after
all configurations finish. Just runs publication only after successful
measurement. It verifies the source revision and matching CSV header, then
renames a temporary sibling file over the existing history. The rename
publishes the batch atomically, preserving old bytes and allowing repeated
records at one revision.

To cancel, interrupt the process group (for example, with Ctrl-C). Just 1.40
can let sampling finish if only the launcher receives SIGTERM. In that case
Just skips publication and can leave a CSV batch under the ignored
`build/benchmarks` directory. `just clean` removes build artifacts.
Power-loss durability is unspecified. Keep the CSV tracked and commit results
when desired. Increment the protocol version when the measurement methodology
changes materially. Integrator optimizations within the same measurement
contract use the existing version.
