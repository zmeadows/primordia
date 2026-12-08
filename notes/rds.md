# PLAN
1. overview/montage
2. math background
3. transition to computer science / discrete
4. CPU optimization stages (use naive initial impl as reference speed)
  A. naive impl with modulo operator
  A0. compiler speed flags
  A0. @(fast_math= {...}) options in odin
  A1. subnormal eliminiation (if not just odin quirk)
  A2. power-of-two modulo optimization?
  A3. inline contextless stencil?
  B. use modulo only on edges
  C. ghost cells?
  D. SIMD
5. Solution families (periodic, chaotic, stable, whatever)
6. GPU shaders
7. Run sim on the GPU?
8. Universality-Complexity Classes for Partial Differential Equation Systems (https://www.mrob.com/pub/comp/xmorphia/pde-uc-classes.html)

# IDEAS
  !* Collapse I, pg 33, Leibniz "god maximizes complexity of world, minimizes complexity of underlying rules/concepts"
  !* show Pearson/Munafo extended classifications
  !* visualize different functions of A/B (e.g. sqrt(B), log(A))
  !* title-card "DIFFUSION REACTION SYSTEMS" that surprisingly turns out to be simulation input and morphs/evolves
  !* time-varying, space-varying f/k or other parameters
  !* random noise (vs. floating point error) (more organic/life-like?)
  !* side-by-side video/image of natural phenomena like mitosis/coral/etc
  !* systematic discovery of new phenomena?
  !* accent color map from perlin noise (treat as generic input, could be used for other things?)
  * higher variety of initial conditions (gaussian, etc)
  * choose timestep based on sim input parameters?
  * liquid dnb atmoshperic 90's music, or deep drone music?
  * Quick montage of cool effects/animations/whatever (sync'd to dnb music)
  * quick explanation of math (including history)
  * transition into computer simulation
  * initial naive implementation (modulo operator?)
  * GUI for selecting initial conditions, f/k, etc
  * RKC or Spectral Integration?
  * Perf overlay (FPS, MCUPS, P, whatever)

# REFERENCES
* https://www.cs.virginia.edu/~cr4bd/3330/F2021/smooth.html
* https://www.degruyterbrill.com/document/doi/10.1515/comp-2025-0052/html
* https://www.mrob.com/pub/comp/xmorphia/pearson-classes.html

# QUESTIONS
* what are Turing patterns?




# ORGANIZATIONAL SET POINT (Dec. 12th, 2026)

```
Milestone	Status	Remaining work
A — Fidelity research configurations	Mostly complete	Visually validate the 18 implemented pattern presets and establish phenomenon-specific measurements.
B — Work–precision analysis	Pending	Compare actual achieved accuracy against computational cost for Euler, fixed RKC2 and adaptive RKC2. Identify optimal operating points and FP32 accuracy floors.
C — Long-term mathematical fidelity	Partially complete	Symmetry and rounding behavior have been investigated. Periodicity, propagation, replication, phase drift and other phenomenon-specific properties remain.
D — Alternative integration methods	Pending	Determine whether RK4, ROCK4 or exponential integration would address demonstrated deficiencies.
E — Spatial discretization fidelity	Pending	Investigate spatial convergence, directional anisotropy and resolution-dependent dynamics.
F — Application integration	Partially complete	Interactive configuration and scheduling are implemented. Adjustable simulation speed, numerical quality controls, RKC2 integration and offline video production remain.
```

```
Feature	Priority
Exceptional artistic shaders	Very high
Offline video rendering	Very high
Ultra-high-resolution image export	Very high
Parameter keyframing and choreography	Very high
Reproducible simulation states	High
Automated parameter-space exploration	High
Batch rendering	High
Seamless animation generation	High
Additional simulation families	High
WebGPU migration	Optional
Cross-platform support	Low
Public browser simulations	Deferred
```
