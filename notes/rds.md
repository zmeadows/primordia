# Primordia :: Reaction Diffusion Systems

## Rough Video Plan

### 0. Hook / Montage

- Leibniz paraphrase: "God maximizes complexity of world, minimizes complexity of underlying rules/concepts" (*Collapse I*, p. 33)
- "What's in a square?" — show a Pearson square evolve unexpectedly complexly
- [Leibniz in His World — The New Yorker](https://www.newyorker.com/magazine/2025/01/13/leibniz-in-his-world-the-making-of-a-savant-audrey-borowski-book-review-the-best-of-all-possible-worlds-a-life-of-leibniz-in-seven-pivotal-days-michael-kempe)

### 1. Introduction / Overview

1. Alan Turing and the reaction–diffusion system (PDEs)
   - "In between inventing the computer and winning WW2 with his mind, Alan Turing had fun with PDEs"
2. Transition to computer science / discretization
   - Space/time discretization
   - Stencil
   - Initial conditions
   - Boundary conditions
3. CPU/GPU optimization stages
   - MCUPS definition and show progress
   - CPU: naive
   - CPU: SIMD
   - GPU: initial
   - GPU: optimized
4. Solution families
   - Pearson/Munafo extended classification
   - [Wolfram/Munafo classes](https://www.mrob.com/pub/comp/xmorphia/pde-uc-classes.html)
5. GPU shaders
   - Visualize different quantities (Hessian shape, curvature, total activity, etc.)
6. Results

## Random Ideas

### High Priority

- Quickly show Pearson/Munafo extended classifications
- Visualize different functions of $A$/$B$ (e.g., $\sqrt{B}$, $\log A$)
- Title card "DIFFUSION REACTION SYSTEMS" that surprisingly turns out to be simulation input and morphs/evolves
- Time-varying or space-varying $f$, $k$, or other parameters
- Add different types of random noise (more organic results?)
- Side-by-side video/image of natural phenomena like mitosis, coral, etc.
- Systematic discovery of new phenomena?
- Accent color map from Perlin noise (treat as generic input; could be used for other things?)

### Other Ideas

- Greater variety of initial conditions (Gaussian, etc.)
- Choose timestep based on simulation input parameters?
- Liquid DnB, atmospheric 90s music, or deep drone music?
- Quick montage of cool effects/animations (synchronized to DnB music)
- Quick explanation of mathematics (including history)
- Transition into computer simulation
- Separate video about Primordia software?

## Questions / Investigations

- What are Turing patterns?

## References

- <https://www.cs.virginia.edu/~cr4bd/3330/F2021/smooth.html>
- <https://www.degruyterbrill.com/document/doi/10.1515/comp-2025-0052/html>
- [Pearson's Classification of Gray–Scott Patterns](https://www.mrob.com/pub/comp/xmorphia/pearson-classes.html)

## Math

### Gray–Scott Equations

$$
\begin{aligned}
\frac{\partial A}{\partial t} &= D_A \nabla^2 A - AB^2 + f(1-A) \\
\frac{\partial B}{\partial t} &= D_B \nabla^2 B + AB^2 - (f+k)B
\end{aligned}
$$
