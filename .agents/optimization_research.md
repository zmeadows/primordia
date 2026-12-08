# Optimization research

Hardware-specific findings from GPU optimization experiments. The general
workflow is in `optimization.md`. Findings hold for the environment stated with
each; revisit them on other hardware.

## Workgroup geometry (2026-12)

RX 6900 XT (Navi 21, RDNA2, 80 CUs), Mesa 25.0.7 radeonsi with LLVM 19.1.7,
kernel 6.12.118, i5-12600K, Odin dev-2026-12:709b1cf, automatic DPM; protocol
1, standard tier. Baseline: `rds_gpu_euler_baseline`.

### Implementation facts

- The geometry is 16x16, declared twice: `local_size` in `euler.comp` and
  `EULER_WORKGROUP_SIZE` in `gpu.odin`. Dispatch rounds up per axis, and the shader
  returns early for invocations outside the texture, so no dimension
  constraint exists. Periodic neighbours come from the REPEAT sampler, not
  from workgroup indexing, so geometry cannot affect boundary handling. All
  workloads are multiples of 16; 2160 is not a multiple of 32.
- radeonsi reports limits of 1024 invocations per workgroup and 64 KiB of
  shared memory.
- radeonsi compiles the integrator as Wave64 for workgroups of 64 or more
  invocations and as Wave32 for 32 (8x4, 4x8). `AMD_DEBUG` reported 20 VGPRs
  (24 for Wave32), 32 SGPRs, no LDS and 16 waves per SIMD, the maximum it
  reports for this GPU, so register and LDS use do not limit theoretical
  occupancy at any geometry. Achieved occupancy was not measured; maximal
  theoretical occupancy does not show that scheduling, latency hiding or
  resource use cannot improve.
- Assuming each wave takes 64 consecutive local invocation indices, x fastest
  (not verified on this driver), a 16x16 Wave64 group runs as four 16x4 tiles.
- At 4K one step takes about 116 us (71,400 MCUPS). Logical traffic of 8 bytes
  read and 8 written per cell at that rate is about 1.14 TB/s, above the
  GPU's specified peak DRAM bandwidth of 512 GB/s; the two state textures
  (127 MiB) about fill its 128 MB Infinity Cache (AMD's specifications). This
  is an estimate from logical data movement
  and measured throughput, not measured memory traffic, and does not show a
  bandwidth bottleneck.

### Results

GPU integration efficiency at dt = 0.5/s^2, relative to 16x16 measured in the
same session. Screening used quick runs of single binaries per geometry,
interleaved, with 16x16 repeated every 4-6 runs. Rows marked * were confirmed
with the full suite at recorded sampling, twice each in ABCD-DCBA order. The 4K
column is s = 16. s = 1, 4 and 8 agreed with it within about 0.7 points, and
1.1875/s^2 agreed with 0.5/s^2 within 0.5 points: for this Euler shader,
per-step cost barely depends on s or the timestep.

| Geometry | 256^2 | 1024^2 | 4K |
| --- | ---: | ---: | ---: |
| 8x4, 4x8 (Wave32) | +16% | -0.9% | -1.4%, -2.4% |
| 8x8 * | +8.7% | +0.7% | -0.1 to -0.4% |
| 16x4, 32x2 | +7.5%, +8.2% | +0.5%, 0% | -0.3%, -1.1% |
| 16x8, 32x4 | +9% | +0.5% | -0.6%, -1.6% |
| 4x16, 8x16 | +6% | 0% | -0.7%, -1.1% |
| 32x8 | +3.0% | +0.5% | +0.2% |
| 64x4, 8x32 | -1.2%, -2.4% | -1.7%, -0.6% | -1.5%, -0.9% |
| 32x16 * | +4% | +0.7% | +0.5 to +0.7% |
| 16x32, 64x8 | 0% | - | 0%, -1.0% |
| 64x16 | +2.6% | - | -1.6% |
| 32x32 * | +4% | +1.0% | +0.8 to +1.1% |
| 64x1, 4x64 | +2.3%, -0.5% | -9.5%, -2.6% | -17%, -8% |

- Elongated tiles lose heavily at large grids, consistent with texture-cache
  locality. Among compact tiles, 4K throughput varies by about ±1%, and
  neither total size nor Wave64 footprint orders it: 32x4 and 32x16 have the
  same 32x2 footprint but differ by 2.2 points.
- At 256^2 a step takes about 1.9 us. Groups of 128 or fewer invocations
  gained 6-16%. 32-wide groups gained 3-4% at every size, including 32x32 with
  only 64 workgroups, so workgroup count alone does not explain it. The
  mechanism was not isolated: dispatch overhead, scheduling, occupancy, clocks
  and cache locality all remain candidates.
- Forcing Wave32 (`AMD_DEBUG=w32cs`) probes sensitivity to execution width on
  this GPU. At 4K, relative to Wave64 16x16: 16x16 -1.5%, 8x8 -2.4%, 32x16
  -3.3%, 32x32 -24%. A 1024-invocation Wave32 group needs 32 waves on one CU,
  so 32x32 then runs one group per CU. The 32-wide tiles that win under Wave64
  lose under Wave32. This argues for caution about adopting large groups on
  AMD evidence alone. It is not a proxy for NVIDIA, whose scheduling, caches
  and occupancy limits differ, and predicts nothing about the shapes' relative
  performance there.
- Variability: single-run MADs were 0.02-0.1% (within-run). Repeated 16x16
  quick runs over 40 minutes stayed within ±0.4% at 256^2 and ±0.2% elsewhere
  (between-run), and systematic offsets between quick passes reached 0.5% at
  4K (drift). Recorded 16x16 sessions agreed with the baseline record within
  0.1% at 4K and 0.5% at 256^2. Differences under about 1% were therefore
  treated as unresolved until they reproduced in reversed order. GPU
  temperature rose from 45 C to about 63 C during the first run, then stayed
  between 61 and 67 C.

### Numerical behaviour

All 20 geometries produced bitwise-identical states after 300 steps on nine
grids: 256^2, 1024^2, 3840x2160, 257x131, 1000x999, 33x7, 3x3, 4099x3 and
5x1037. Every benchmark run reported identical worst errors and step counts.
Geometry changes neither coverage nor arithmetic on this driver.

### Decision

16x16 was retained: no geometry change was justified. The best Wave64 shapes
(32x16, 32x32) gain 0.5-1.1% on the sustained 4K workloads. That is
reproducible, but small, and they are the shapes most sensitive to forced
Wave32. Small groups help only the 256^2 workload and cost up to 1.6% at 4K.
32x16 is the runner-up if this AMD GPU were the long-term target: +4% at 256^2
and +0.5 to +0.7% elsewhere.

### Repeat on NVIDIA

- First follow New GPU or driver in `benchmarking.md`: validate, keep the
  caches, record a new baseline with approval.
- Rerun the screen with 16x16, 8x8, 16x8, 32x8 and 32x16 on 256^2 and one 4K
  workload, plus a bitwise check against 16x16 on the new driver. The AMD
  results, including forced Wave32, do not predict the ranking there.
- Determine the actual GPU's per-SM limits rather than assuming an
  architecture's. As examples, the CUDA C++ Programming Guide (12.8,
  technical specifications per compute capability) lists 1536 resident threads
  per SM for compute capabilities 8.6 (consumer Ampere) and 8.9 (Ada), with 16
  and 24 resident blocks. A 1024-invocation group then caps theoretical
  occupancy at two-thirds on both, and 64-invocation groups cap it at
  two-thirds on 8.6; 128 and 256 invocations hit neither limit. These are CUDA
  limits, assumed to apply to OpenGL compute, and theoretical occupancy only.

## Euler arithmetic (2026-12)

Same environment as above; Euler only, protocol 1. A rounding-changing
investigation of `euler.comp` with the model, discretization, timesteps and
resources unchanged. Adopted: the opposite-pair neighbor-difference Laplacian
(`24eced6`). Temporary tooling, since removed: variant shaders compiled at
run time on the production textures, sampler and dispatch; diagnostic builds
writing L and the RHS to an extra image (bitwise equal to their plain builds);
`r64`, which evaluates the RHS in FP64 from the FP32 state and rounds the
update once (the ideal for FP32 storage); and `e64`, FP64 forward Euler on
the GPU with the GPU-rounded coefficients and weights, within 5e-16 of the CPU
reference over 200 steps at dt = 0.5. Errors below are against `e64` on the
identical tick-exact schedule unless marked as against the RK4 references.

### Executed arithmetic (radeonsi)

- `AMD_DEBUG=cs,asm` showed the previous shader summing in source order,
  ((n + w) + e) + s and ((nw + ne) + sw) + se, then fma(-4, C, sum) and
  L = fma(0.2, axial, 0.05 diagonal). The driver contracts the whole RHS into
  FMAs, computes the reaction product (A B) B once for both fields, and fuses
  the update, fma(dt, rhs, A). The update was therefore already rounded once;
  explicit `fma` or `precise` on it changed nothing worth keeping
  (forcing no contraction raised RHS error about 10%).
- Opposite pairs compile as written without `precise`: 16 subtractions, pair
  sums, group sums, the same weight FMA. Production marks the two group sums
  `precise` so another compiler cannot reassociate them; that is bitwise equal
  here (8 grids, 300 steps) and costs nothing, because additions cannot
  contract. Marking L `precise` as well blocks the weight FMA and raised L
  error about 25%. VGPRs rose from 20 to 24; 16 waves per SIMD either way.
- The stencil weights 0.2f and 0.05f share one relative rounding, +1.49e-8,
  so they scale the exact Laplacian uniformly and keep the zero center sum.
- FP32 denormals survived on this driver (B reached 5.9e-39 in decaying
  seeds); no result depended on them.

### Formulations and single-step error

Variants: the previous sums (control); neighbor differences grouped as
adjacent pairs (n + w) + (e + s) (the RKC2 grouping), sequentially, and as
opposite pairs; opposite pair sums before subtracting 4C; opposite pairs with
one weight, 0.05 (4 axial + diagonal); and `precise`, no-contraction and
explicit-FMA forms. One step from frozen 4K s = 16 at 1.1875/s^2 (A, RMS):

| | L error | RHS error | stored A error | stored A not correctly rounded |
| --- | ---: | ---: | ---: | ---: |
| previous | 1.96e-8 | 5.02e-6 | 2.76e-8 | 33.6% |
| opposite pair sums, then 4C | 1.68e-8 | 4.31e-6 | 2.48e-8 | 29.2% |
| neighbor differences, any grouping | 7.1e-13 | 1.14e-9 | 1.49e-8 | 0.008% |
| `r64` | - | 2e-11 | 1.49e-8 | 0% |

- The previous arithmetic's A RHS error was 2.0e-8, 3.2e-7, 1.3e-6, 5.0e-6
  RMS at s = 1, 4, 8, 16 (it scales with D_A = s^2; this reproduces Phase 1B
  in `rkc2_research.md`), so dt times it is about 2.4e-8 at 1.1875/s^2 at
  every s, comparable to half an ulp of A. It left about a third of stored A
  values different from the correctly rounded FP64 update at every s; neighbor
  differences leave 2.5% at s = 1 and 0.008% at s = 16, from the reaction
  terms (RHS error about 1.2e-9, a twenty-fifth of an ulp of A).
- Of the 4,400x RHS improvement at s = 16, the per-step stored error keeps a
  1.85x reduction: it falls to the storage rounding floor, 1.49e-8 RMS. Below
  that, RHS arithmetic cannot help, so reaction reformulations were not
  pursued. At 0.125/s^2 the previous arithmetic was already within 2% of the
  floor per step.
- Groupings of the differences agree to a few percent on smooth fields; one
  weight was no better. Homogeneous fields gave exact zeros with every
  variant, and dyadic sharp fields (checkerboard, random binary) gave
  identical results with every FP32 variant. White noise (random uniform
  preset) still favored differences, 5.0e-9 against 2.3e-8 L error RMS.

### Symmetry

Opposite pairs make each reflection and quarter turn swap only operands of
commutative additions, so the computed Laplacian, and the whole update, is
invariant. Adjacent or sequential groupings are not, and opposite pair sums
before subtracting 4C are invariant but keep the cancellation error.

- Exactly symmetric states (every cell copied from its orbit's canonical
  cell, reflections x -> W - 1 - x): D4 on 256^2 and 255^2 at s = 1, 512^2 at
  s = 4 and 1024^2 at s = 16 (developed crops); reflections on 385x217 at
  s = 4; a large square seed growing into coral on 512^2. Opposite pairs,
  their pair-sum form and `r64` kept every symmetry exactly to t = 4096 at
  s = 1, 1024 at s = 4 and 256 at s = 16. The previous shader broke them at
  once (1.8-3.0e-7 max at t = 1) and the defects grew to 6.6e-5 and 9.8e-5
  max by t = 4096 on the developed 256^2 and 255^2 fields, and 4.0e-5 on the
  growing seed. Adjacent and sequential differences broke them at s = 1 but
  not on the smoother s >= 4 fields.
- Equivariance: from nonsymmetric developed states, T(run(u)) and run(T(u))
  were bitwise equal for flips, quarter and half turns and transposes on
  256^2 s = 1 to t = 1024, 512^2 s = 16 and 385x217 s = 4. The previous shader
  differed by 1e-7 at t = 1 and up to 2e-5 at t = 1024.
- Translation (a 39x37 tile on 975x999) was exact for every variant,
  confirming exact periodic addressing on awkward sizes.
- Calibration: on the growing seed and the developed 256^2 field, the previous
  shader's defects matched those of a deliberate uniform random perturbation
  of amplitude 1e-7 under exact arithmetic within a factor of two to
  t = 2048; at t = 4096 on the developed field they lay between the 1e-9 and
  1e-7 cases (6.6e-5 against 2.9e-5 and 2.8e-4). None of these Gray-Scott
  regimes amplified defects explosively; all stayed below one 8-bit gray
  level (1.8e-3). The value is exactness, not a visible change at these
  horizons.

### Trajectories and the round-to-nearest floor

Against `e64` at t = 16, the larger of the A and B maxima / of the RMS errors:

| Workload, dt s^2 | previous | opposite pairs | `r64` |
| --- | ---: | ---: | ---: |
| 256^2 s = 1, 1.1875 | 1.7e-7 / 3.8e-8 | 1.0e-7 / 2.4e-8 | 1.0e-7 / 2.4e-8 |
| 256^2 s = 1, 0.03125 | 5.5e-6 / 1.6e-6 | 5.5e-6 / 1.7e-6 | 5.5e-6 / 1.7e-6 |
| 4K s = 4, 1.1875 | 1.5e-6 / 6.0e-8 | 7.6e-7 / 8.2e-8 | same |
| 4K s = 4, 0.03125 | 9.0e-5 / 2.2e-5 | 8.9e-5 / 2.2e-5 | same |
| 4K s = 8, 1.1875 | 6.6e-6 / 3.0e-7 | 3.3e-6 / 4.9e-7 | same |
| 4K s = 8, 0.03125 | 3.6e-4 / 7.9e-5 | 3.6e-4 / 7.9e-5 | same |
| 4K s = 16, 1.1875 | 3.9e-5 / 4.3e-6 | 1.5e-5 / 1.7e-6 | same |
| 4K s = 16, 0.03125 | 1.4e-3 / 3.9e-4 | 1.4e-3 / 3.8e-4 | - |

- Opposite pairs matched `r64` to 3-4 digits on every workload and timestep:
  nothing remains to gain from RHS arithmetic.
- Below about 0.5/s^2 all three agree, and the error grows about linearly
  with the step count, with a large coherent mean (for example +2.8e-5 mean A
  against 7.9e-5 RMS at s = 8, 0.03125/s^2). The FP32 error floor of Euler, and
  its growth as dt falls, is round-to-nearest storage bias, not stencil
  cancellation; this answers the open question in `benchmark_research.md`.
  The interpretation, increments under half an ulp lost the same way every
  step in nearly stationary regions (the threshold |rhs| < ulp / (2 dt) grows
  as dt falls), is inferred; stalled cells were not counted.
- Against the RK4 references every tier selects the same timesteps. Worst
  selected errors fell from 6.6e-6 / 5.5e-7 to 3.3e-6 / 3.2e-7 at s = 8 and
  from 3.9e-5 / 4.3e-6 to 1.5e-5 / 1.7e-6 at s = 16; s = 1 and 4 are
  temporal-error bound and changed by under 1%. B's worst RMS rose at
  s = 16, from 9.9e-8 to 8.0e-7, still a twelfth of the strict threshold;
  at s = 8 it fell from 3.7e-7 to 3.1e-7.
- The GPU tests' single-step maxima fell, for example from 6.7e-8 to 3.5e-8
  on the periodic-boundary case; tolerances unchanged.

### Long-horizon regression: accidental dithering lost

Developed 1024^2 crops (origin 1000, 500) of the 4K s = 4 and s = 16 frozen
states, periodic, so the crop seams are part of the problem; 1.1875/s^2, the
standard selection; against `e64` from the same state. Larger of the A and B
maxima / RMS errors:

| | t = 16 | t = 64 | t = 256 | t = 1024 |
| --- | ---: | ---: | ---: | ---: |
| s = 4 previous | 1.5e-6 / 6.7e-8 | 2.8e-6 / 1.1e-7 | 2.4e-6 / 1.5e-7 | 1.2e-5 / 5.3e-7 |
| s = 4 opposite pairs | 6.2e-7 / 8.7e-8 | 3.1e-6 / 4.1e-7 | 3.2e-5 / 1.5e-6 | 1.9e-4 / 7.0e-6 |
| s = 4 stochastic rounding | 1.5e-7 / 3.0e-8 | 2.3e-7 / 3.8e-8 | 8.4e-7 / 6.8e-8 | 3.5e-6 / 1.5e-7 |
| s = 16 previous | 1.9e-6 / 2.4e-7 | 6.8e-6 / 1.1e-6 | 9.5e-6 / 3.0e-6 | 2.7e-5 / 4.5e-6 |
| s = 16 opposite pairs | 4.8e-6 / 1.3e-6 | 4.3e-5 / 7.2e-6 | 5.8e-5 / 1.8e-5 | 9.5e-5 / 1.9e-5 |
| s = 16 stochastic rounding | 1.7e-7 / 3.2e-8 | 2.0e-7 / 4.0e-8 | 3.6e-7 / 6.0e-8 | 6.0e-7 / 9.0e-8 |

The adopted arithmetic drifts further from FP64 Euler over long horizons:
at t = 1024, 13x the previous RMS at s = 4 and 4x at s = 16 (on the full 4K
s = 16 field at t = 16 it was instead 2.5x better). Evidence that the
previous shader's own rounding noise dithered the update:

- `r64`, an exactly rounded update, reproduces the opposite-pair errors, so
  they belong to correctly rounded FP32 Euler, not to the new arithmetic.
- The drift is smooth and biased: its energy above a 3x3 box filter was
  0.000 of the total from t = 64 on, and at s = 16, t = 256 the mean A error
  was +7.9e-6 against 1.8e-5 RMS.
- The same RHS with unbiased stochastic rounding (below) stays below 1e-6
  max with means near 1e-9 to t = 1024, so the drift is rounding bias; the
  dynamics did not amplify ulp-level perturbations enough to explain it.
- The previous RHS noise, dt times about 5e-6 at s = 16, is about 2.3e-8 per
  step at 1.1875/s^2, comparable to half an ulp of A: enough to randomize
  rounding near ties. It shrinks with dt, and below 0.5/s^2 the previous
  shader indeed lost its advantage and matched `r64`.
- The previous shader's dither is itself an injected error, which breaks
  symmetry like a 1e-7 random perturbation; its benefit is accidental and
  field dependent.

The user accepted this regression for exact symmetry and an ideal RHS.

### Stochastic rounding (measured, not adopted)

Diagnostic variant: the opposite-pair RHS, then s = fma(rhs, dt, x) and the
residual r = fma(rhs, dt, x - s); round to the neighbor of s toward r with
probability r / gap. The pseudo-random key hashes the cell's own A and B bits
and a per-step seed, so symmetric cells round identically: it preserved every
symmetry and translation case exactly.

- Against `e64` at t = 16 it stayed at 1.4-9.3e-7 max and 2.8e-8 to 1.4e-7
  RMS at every workload and timestep tried, growing only slowly as dt fell:
  for example 9.3e-7 / 1.4e-7 against 3.6e-4 / 7.9e-5 at s = 8,
  0.03125/s^2, and 2.4e-7 / 3.3e-8 against 1.5e-5 / 1.7e-6 at s = 16,
  1.1875/s^2. Against RK4 it reached the
  temporal error of FP64 Euler, so smaller timesteps became more accurate
  again (s = 4 at 0.125/s^2: 1.2e-6 total, against 2.1e-5 with round to
  nearest). Its early error is high-frequency (0.6 of its energy above the box
  filter at t = 16), white noise that diffusion removes.
- Untuned, it cost 22% at 4K s = 16 and 10% at 256^2 (quick runs, seed left
  constant). Adoption would need a per-step seed, a decision about
  deterministic replay after state replacement and benchmark restores, and
  acceptance of deliberate pseudo-random rounding. Not implemented, by
  decision; it is the measured lever for Euler's FP32 floor, and for the
  previously observed loss of accuracy at small timesteps.

### Performance

The changed arithmetic leaves every selection, so the accuracy-qualified and
fixed-schedule comparisons coincide. Recorded-length scratch runs, ABBA,
same session, sim time per wall and per GPU second: 256^2 +0.0% / +0.4%;
1024^2 -1.3% / -1.2%; 4K s = 1, 4, 8, 16 -1.1 to -1.3% / -0.9 to -1.3%.
Baseline repeats agreed within 0.5%, and quick screening agreed (-1.4% at 4K
s = 16), so the cost is reproducible: plausibly the 12 extra VALU operations
per cell, not isolated.

### RKC2 and NVIDIA

- `rkc2.comp` and `rkc2_error.comp` use neighbor differences in adjacent
  pairs, (n + w) + (e + s), which the Euler tests show is not symmetric at
  s = 1. Opposite pairs would make RKC2's Laplacian symmetric at no expected
  accuracy cost; unchanged here. Hypothesis, untested: RKC2's final
  reconstruction, base + increment, meets the same round-to-nearest storage
  bias, and stochastic rounding may help there too.
- On NVIDIA: repeat the bitwise symmetry and equivariance checks (they depend
  on the compiler honoring `precise` and on commutative additions, both
  required by IEEE and GLSL, but untested there), the single-step
  correctly-rounded fraction (contraction may differ), and the -1.2% cost.
