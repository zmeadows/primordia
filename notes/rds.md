# TASK LIST

## Upcoming
[x] compression/pruning of .agents folder documentation
[x] re-organize plan and this file after recent consolidation of notes/ideas
[x] validate presets derived from munafo/pearson
[ ] font with more glyph/symbol support
[ ] serialize/save/load files (full specification of simulation + visuals/shader)
[ ] undo/redo system?
[ ] establish coherent numerical integration/scheduling/accuracy setup (see below)
[ ] establish a high-quality set of initial shaders
[ ] investigate alternate boundary conditions
[ ] explore necessity of struct padding/alignment considerations across project (likely irrelevant with GPU impl)
[ ] consolidate/simplify grid resolutions and output video/image resolutions
[ ] ultra high-resolution image export (consider aliasing, super sampling, compression, etc)
[ ] add video rendering capability
[ ] incorporate nvidia profiling tools/data, if useful, once nvidia gpu installed
[ ] parameter key-framing and choreographed animation framework
[ ] reproducible simulation states
[ ] automated parameter space exploration with low-res outputs?
[ ] remove negative spot clusters init cond

## Backlog


# ROUGH VIDEO PLAN

## 0. Hook / Montage
- Leibniz quote: "god maximizes complexity of world, minimizes complexity of underlying rules/concepts" (Collapse I, pg 33)
- "What's in a square?" -> show pearson square evolve unexpectedly complexly

## 1. Introduction / Overview
1. Alan Turing and the reaction diffusion system ODE
  - "in between inventing the computer and winning WW2 with his mind, Alan Turing had fun with ODEs"

2. transition to computer science / discrete
  - space/time discretization
  - stencil
  - initial conditions
  - boundary conditions

3. CPU/GPU optimization stages
  - MCUPS definition and show progress
  a. CPU naive 
  b. CPU simd
  c. GPU initial
  d. GPU optimized

4. Solution Families
  - pearson/munafo extended classification
  - wolfram/munafo classes: https://www.mrob.com/pub/comp/xmorphia/pde-uc-classes.html

5. GPU shaders
  - visualize different quantities (hessian shape, curvature, total activity, etc...)

6. Results

# RANDOM IDEAS
  !* quickly show Pearson/Munafo extended classifications
  !* visualize different functions of A/B (e.g. sqrt(B), log(A))
  !* title-card "DIFFUSION REACTION SYSTEMS" that surprisingly turns out to be simulation input and morphs/evolves
  !* time-varying, space-varying f/k or other parameters
  !* add different types random noise (more organic results?)
  !* side-by-side video/image of natural phenomena like mitosis/coral/etc
  !* systematic discovery of new phenomena?
  !* accent color map from perlin noise (treat as generic input, could be used for other things?)
  * higher variety of initial conditions (gaussian, etc)
  * choose timestep based on sim input parameters?
  * liquid dnb atmoshperic 90's music, or deep drone music?
  * Quick montage of cool effects/animations/whatever (sync'd to dnb music)
  * quick explanation of math (including history)
  * transition into computer simulation

# QUESTIONS / INVESTIGATIONS
* what are Turing patterns?

# REFERENCES
* https://www.cs.virginia.edu/~cr4bd/3330/F2021/smooth.html
* https://www.degruyterbrill.com/document/doi/10.1515/comp-2025-0052/html
* https://www.mrob.com/pub/comp/xmorphia/pearson-classes.html
