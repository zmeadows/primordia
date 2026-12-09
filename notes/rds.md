# TASK LIST

## Upcoming
[x] compression/pruning of .agents folder documentation
[x] re-organize plan and this file after recent consolidation of notes/ideas
[x] validate presets derived from munafo/pearson
[ ] establish coherent numerical integration/scheduling/accuracy setup (see below)
[ ] establish a high-quality set of initial shaders
[ ] explore necessity of struct padding/alignment considerations across project
[ ] ultra high-resolution image export (consider aliasing, super sampling, compression, etc)
[ ] add video rendering capability
[ ] incorporate nvidia profiling tools/data, if useful, once nvidia gpu installed
[ ] parameter key-framing and choreographed animation framework
[ ] reproducible simulation states
[ ] automated parameter space exploration with low-res outputs?
[ ] remove negative spot clusters init cond

## Backlog


# FIRST VIDEO PLAN

## 0. Hook / Montage
- Leibniz quote: "god maximizes complexity of world, minimizes complexity of underlying rules/concepts"

## 1. Introduction / Overview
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

# RANDOM IDEAS
  !* Collapse I, pg 33, 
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

# QUESTIONS / INVESTIGATIONS
* what are Turing patterns?

# REFERENCES
* https://www.cs.virginia.edu/~cr4bd/3330/F2021/smooth.html
* https://www.degruyterbrill.com/document/doi/10.1515/comp-2025-0052/html
* https://www.mrob.com/pub/comp/xmorphia/pearson-classes.html
