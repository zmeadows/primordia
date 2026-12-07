# Optimization research

Hardware-specific findings from GPU optimization experiments. The general
workflow is in `optimization.md`. Findings hold for the environment stated with
each; revisit them on other hardware.

## Workgroup geometry (2026-12)

RX 6900 XT (Navi 21, RDNA2, 80 CUs), Mesa 25.0.7 radeonsi with LLVM 19.1.7,
kernel 6.12.118, i5-12600K, Odin dev-2026-12:709b1cf, automatic DPM; protocol
1, standard tier. Baseline: `rds_gpu_euler_baseline`.

### Implementation facts

- The geometry is 16x16, declared twice: `local_size` in `integrate.comp` and
  `WORKGROUP_SIZE` in `gpu.odin`. Dispatch rounds up per axis, and the shader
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

GPU integration efficiency, production timestep, relative to 16x16 measured
in the same session. Screening used quick runs of single binaries per
geometry, interleaved, with 16x16 repeated every 4-6 runs. Rows marked *
were confirmed with the full suite at recorded sampling, twice each in
ABCD-DCBA order. The 4K column is s = 16. s = 1, 4 and 8 agreed with it within
about 0.7 points, and tuned agreed with production within 0.5 points: for this
Euler shader, per-step cost barely depends on s or the timestep.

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
