# GPU optimization research

December 2026 measurements used an RX 6900 XT (Navi 21, RDNA2, 80 CUs, 128 MB Infinity Cache),
Mesa 25.0.7 radeonsi with LLVM 19.1.7, kernel 6.12.118, i5-12600K, Odin dev-2026-12:709b1cf
and automatic DPM. Protocol 1, Euler, standard tier unless specified. Hardware rankings and
precision observations require revalidation on other drivers.

## Euler workgroup geometry

Retained 16×16. Compact alternatives gained at most 1.1% at 4K in Wave64, and the fastest were
sensitive to Wave32. The small-grid gains did not justify sacrificing sustained throughput. A
4K step took about 116 µs (71,400 MCUPS), versus about 1.9 µs at 256². The minimum logical
state traffic at 4K, one read and write per cell, implies 1.14 TB/s versus 512 GB/s peak DRAM
bandwidth. The 127 MiB texture pair fits roughly within the Infinity Cache. This estimate uses
no traffic counters and cannot identify the limiting resource.

GPU integration efficiency change versus same-session 16×16 at (0.5/s^2), with recorded-length
full-suite confirmation of the starred rows in ABCD–DCBA order. The 4K column is s = 16, other
scales were within 0.7 percentage points. Results at (1.1875/s^2) were within 0.5 points of
(0.5/s^2).

| Shape | 256² | 1024² | 4K |
| --- | ---: | ---: | ---: |
| 8×4, 4×8 (Wave32) | +16% | −0.9% | −1.4%, −2.4% |
| 8×8 * | +8.7% | +0.7% | −0.1 to −0.4% |
| 16×8 | +9% | +0.5% | −0.6% |
| 32×8 | +3% | +0.5% | +0.2% |
| 32×16 * | +4% | +0.7% | +0.5 to +0.7% |
| 32×32 * | +4% | +1.0% | +0.8 to +1.1% |
| 64×1, 4×64 | +2.3%, −0.5% | −9.5%, −2.6% | −17%, −8% |

- Elongated tiles lose at large grids, consistent with cache locality. The assumed contiguous,
  x-fastest Wave64 footprint does not order performance (32×4 and 32×16 differ by 2.2 points
  despite the same assumed footprint). The small-grid gain has several possible causes. Even
  32×32 with only 64 workgroups gained 4%.
- Radeonsi selected Wave64 at 64 or more invocations, Wave32 at 32. It reported 20 VGPRs (24
  for Wave32), 32 SGPRs, zero LDS and 16 waves per SIMD. This establishes theoretical resource
  limits, without measuring achieved occupancy. Forcing Wave32 via `AMD_DEBUG=w32cs` changed
  4K results versus Wave64 16×16 to −1.5%, −2.4%, −3.3% and −24% for 16×16, 8×8, 32×16 and
  32×32. A 1024-invocation Wave32 group consumes 32 waves and runs one group per CU. The
  forced result probes RDNA2 and cannot predict NVIDIA rankings.
- Single-run MAD was 0.02–0.1%. Repeated 16×16 over 40 min stayed within ±0.4% at 256² and
  ±0.2% elsewhere, while quick-pass offsets reached 0.5% at 4K. Temperature rose from 45 to 63
  °C in the first run, then stayed at 61–67 °C. Recorded 16×16 sessions were within 0.1% of
  history at 4K and 0.5% at 256². Gains under about 1% needed reversed-order confirmation.
- All 20 geometries matched bitwise at 300 steps on nine grids, including 257×131, 33×7, 3×3,
  4099×3 and 5×1037. That covers partial dispatch and periodic wrapping on this driver. On a
  new environment, start with 16×16, 8×8, 16×8, 32×8 and 32×16 across a small and 4K grid.
  Query actual limits. As an illustration, CUDA 12.8 lists 1536 threads per SM for 8.6 and
  8.9, which would cap a 1024-invocation group at two-thirds theoretical occupancy if those
  limits apply to OpenGL.

## Euler arithmetic

Adopted opposite-pair neighbor differences in `euler.comp`. Each reflection or quarter turn
swaps operands within a pair or the two pairs within a group. `precise` preserves those
groups. Pairs summed before subtracting the center retain symmetry but lose small differences
to cancellation. Adjacent or sequential differences give similar local accuracy while breaking
some lattice symmetries. Neighbor-minus-center subtraction of nearby same-sign values is exact
by Sterbenz's lemma. The two FP32 weights share a +1.49e-8 relative rounding, preserving the
zero center sum of the weighted operator in exact arithmetic.

Radeonsi already fused the Euler update and contracted the RHS, including the weighted
Laplacian. Explicit FMA gave no worthwhile change, and preventing contraction raised RHS error
about 10%. Marking the group sums `precise` cost nothing measurable here, but marking their
weighted result `precise` blocked the weight FMA and raised Laplacian error about 25%.
Opposite-pair lowering used 24 instead of 20 VGPRs with the same theoretical wave limit. Euler
observed B subnormals in decaying seeds. The
[RKC2 underflow fixture](rkc2_research.md#gpu-ownership-synchronization-and-portability)
observed flushing on its tested path on the same driver.

Temporary shaders used the production textures, sampler and dispatch. `e64` ran FP64 Euler on
GPU with the GPU-rounded weights and rates, within 5e-16 of the equivalent CPU control over
200 steps. `r64` evaluated the RHS in FP64 from the FP32 state and rounded the update once.
From frozen 4K s = 16 at (1.1875/s^2), with the FP64 update as oracle:

| Stencil | A Laplacian RMS error | A RHS RMS error | Stored A RMS error | Stored A values incorrectly rounded |
| --- | ---: | ---: | ---: | ---: |
| Old sums, then center subtraction | 1.96e-8 | 5.02e-6 | 2.76e-8 | 33.6% |
| Opposite pair sums, then center subtraction | 1.68e-8 | 4.31e-6 | 2.48e-8 | 29.2% |
| Neighbor differences, any tested grouping | 7.1e-13 | 1.14e-9 | 1.49e-8 | 0.008% |

The old RHS error grew as (s^2), so its update error at fixed (dt,s^2) stayed about 2.4e-8,
near half an A ULP. Opposite pairs matched `r64` trajectory errors to 3–4 digits on these
runs. At 4K s = 16 they reduced the selected RK4 checkpoint errors from 3.9e-5/4.3e-6 max/RMS
to 1.5e-5/1.7e-6, though B's individual RMS rose to 8.0e-7 from 9.9e-8. All tiers kept their
previous selections. At (0.03125/s^2) all variants approached 1.4e-3 max and 3.8–3.9e-4 RMS
against matched FP64 Euler at t = 16. Correct RHS arithmetic leaves a storage-rounding floor.
Lost increments below half an ULP in nearly stationary regions explain the trend, although
stalled cells were not counted in this experiment.

Orbit-copied symmetric developed fields, rectangular reflections and a growing square seed
preserved symmetry bit for bit with opposite pairs on this driver through t = 256–4096
(depending on scale). Asymmetric runs transformed by flips, rotations or transposition also
matched bit for bit, and a 39×37 periodic tile on 975×999 confirmed translations. Old-sum
defects were up to 9.8e-5 by t = 4096 on the developed controls and grew similarly to a
deliberate perturbation of order 1e-7. Adjacent differences broke symmetry at s = 1 but not on
the sampled smoother fields at s ≥ 4. These tests establish exactness under their conditions.
No visible difference was established.

### Long-horizon tradeoff and stochastic rounding

On periodic 1024² crops starting at (1000, 500) of the frozen 4K states, (dt=1.1875/s^2), the
adopted variant's RMS versus `e64` at t = 1024 was 7.0e-6 at s = 4 and 1.9e-5 at s = 16,
against 5.3e-7 and 4.5e-6 for the old sums. The artificial periodic seams are part of the
experiment. At 4K s = 16 over the full field and shorter benchmark horizon, the adopted
variant was instead about 2.5× better. The user accepted the crop regression for exact
symmetry and correctly rounded updates.

The old stencil effectively dithered rounding near ties: `r64` tracked the new drift, the
drift was smooth with a coherent mean (+7.9e-6 versus 1.8e-5 RMS at s = 16, t = 256), and the
old benefit disappeared below about (0.5/s^2) as its perturbations shrank. Unbiased stochastic
rounding removed most of the drift, supporting this interpretation. The old dither itself
broke symmetry, and its benefit depended on the field and step.

The diagnostic stochastic variant computed `sum = fma(rhs, dt, x)`,
`residual = fma(rhs, dt, x - sum)` and chose the adjacent float toward the residual with
probability `abs(residual) / gap`. A hash of the cell's own A/B bits and a step seed
preserved tested reflections, turns and translations. At 4K s = 8, (0.03125/s^2), t = 16 it
gave 9.3e-7/1.4e-7 against 3.6e-4/7.9e-5 for nearest rounding. At s = 16 on the long crop it
gave 6.0e-7/9.0e-8 at t = 1024. It restored the benefit of reducing dt until Euler temporal
error dominated. It was deliberately left out. The untuned variant cost 22% at 4K s = 16 and
10% at 256² in quick runs with the seed held constant. Adoption would need a seed and
deterministic-replay policy covering state replacement and benchmark restoration.

Recorded-length ABBA with unchanged selections measured about +0.4% GPU at 256², −1.2% at
1024² and −0.9 to −1.3% at 4K for the adopted stencil. Baseline repeats agreed within 0.5%.
Extra arithmetic is a plausible explanation, without isolation. Recheck lowering,
equivariance, correctly rounded fractions and cost on NVIDIA.
[RKC2 symmetry](rkc2_research.md#spatial-symmetry-and-adaptive-reductions) includes the
distinct reduction and reconstruction limits.

The full geometry grid, exact symmetry fixtures, compiler diagnostics and Euler error and
timing tables are in
`git show 708e34f1c56bfbfec4626c69993ca803f69f2d1f:.agents/optimization_research.md`.
