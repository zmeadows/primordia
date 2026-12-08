# RKC2 research

## Phase 1A · formulation and scope

Use the classical damped second-order formula in Sommeijer, Shampine and
Verwer §2, Eq. (2.1), and Netlib's `STEP`, with damping $\epsilon=2/13$.
It gives a long negative-real stability interval with a three-term
recurrence and an explicit treatment of the full Gray–Scott RHS. Let $m$
denote stages, $h$ the time step and $s$ Primordia's spatial scale.
RKC1 instead takes $a_j=0$, $b_j=1/T_j(w_0)$ and
$w_1=T_m(w_0)/T'_m(w_0)$ to match first order. ROCK2 uses different
orthogonal polynomials and a finishing procedure. RKL2 uses Legendre
polynomials and their recurrence. The coefficients below are specific
to classical RKC2. [1] [2] [3] [5] [6]

### Coefficients, stages and order

For $m\ge2$ and $\epsilon\ge0$, put $w_0=1+\epsilon/m^2$ and
$x=w_0+w_1 z$ for $z=h\lambda$. Use $T_0(x)=1$, $T_1(x)=x$ and
$T_j(x)=2xT_{j-1}(x)-T_{j-2}(x)$.

The stage polynomials are $P_j(z)=a_j+b_jT_j(x)$ and the final stability
polynomial is $R_m=P_m$. Matching $R_m(0)=R'_m(0)=R''_m(0)=1$ to
$e^z$ gives $a_m=1-b_mT_m(w_0)$,
$b_m w_1T'_m(w_0)=1$ and $b_m w_1^2T''_m(w_0)=1$. In particular,

$$
w_1=\frac{T'_m(w_0)}{T''_m(w_0)},\qquad
b_j=\frac{T''_j(w_0)}{T'_j(w_0)^2}\ (2\le j\le m),\qquad
b_0=b_1=b_2=\frac{1}{4w_0^2},\qquad
a_j=1-b_jT_j(w_0)\ (0\le j\le m).
$$

The choice for $b_j$ at $j\ge2$ makes $P''_j(0)=P'_j(0)^2$.
The abscissas are $c_j=P'_j(0)=b_j w_1T'_j(w_0)$, including
$c_0=0$, $c_1=b_1w_1=c_2/(4w_0)$ and $c_m=1$. For $j\ge2$,
$(j^2-1)/(m^2-1)$ is exact at zero damping and serves as an approximation
for small damping. Stage 1 has only first-order stage accuracy.

For $y'=F(t,y)$, use $Y_0=y_n$, $F_j=F(t_n+c_jh,Y_j)$,
$Y_1=Y_0+h b_1 w_1F_0$, and for $j=2,\ldots,m$,

$$
\begin{aligned}
\mu_j &=2w_0 b_j/b_{j-1}, & \nu_j &=-b_j/b_{j-2},\quad
\widetilde\mu_j=2w_1 b_j/b_{j-1},\
Y_j &=(1-\mu_j-\nu_j)Y_0+\mu_jY_{j-1}+\nu_jY_{j-2}
       +h\widetilde\mu_j(F_{j-1}-a_{j-1}F_0),\
y_{n+1}&=Y_m.
\end{aligned}
$$

On the scalar test equation subtract $a_j$ from each stage polynomial and
divide by $b_j$ to recover the Chebyshev recurrence. For a smooth nonlinear
RHS, write the stages as an explicit RK tableau with row sums $c$ and final
weights $\boldsymbol\beta$. Expanding $F(t_n+c_i h,Y_i)$ gives
$F_0+h c_i(F_t+F_yF_0)+O(h^2)$. The full order-two conditions are
$\boldsymbol\beta^T\mathbf 1=1$ and $\boldsymbol\beta^T c=1/2$. They
coincide here with the linear and quadratic coefficients of $R_m$, since
the recurrence uses its own row sums for stage times. Thus the nonlinear
local defect is $O(h^3)$ for fixed $m$ and smooth $F$. Polynomial matching
alone supplies no nonlinear order-three conditions or stiff nonlinear
convergence result. The cited stiff error analysis concerns a class of
linear parabolic semidiscretizations with symmetric dissipative matrices
and regularity assumptions. [1, §2] [3, §§2–5]

### Fixed-step pseudocode

```text
coefficients(m, epsilon):
    require m >= 2 and epsilon >= 0
    w0 = 1 + epsilon / m^2
    T[0], D[0], DD[0] = 1, 0, 0
    T[1], D[1], DD[1] = w0, 1, 0
    for j = 2 through m:
        T[j]  = 2*w0*T[j-1] - T[j-2]
        D[j]  = 2*w0*D[j-1] - D[j-2] + 2*T[j-1]
        DD[j] = 2*w0*DD[j-1] - DD[j-2] + 4*D[j-1]
        b[j] = DD[j] / D[j]^2
    w1 = D[m] / DD[m]
    b[0] = b[2]
    b[1] = b[2]
    for j = 0 through m:
        a[j] = 1 - b[j]*T[j]
        c[j] = b[j]*w1*D[j]
    return w0, w1, a, b, c

step(F, t, Y0, h, m, w0, w1, a, b, c):
    F0 = F(t, Y0)
    prev2 = Y0
    prev = Y0 + h*b[1]*w1*F0
    for j = 2 through m:
        mu  = 2*w0*b[j]/b[j-1]
        nu  = -b[j]/b[j-2]
        mus = 2*w1*b[j]/b[j-1]
        Fprev = F(t + h*c[j-1], prev)
        next = (1-mu-nu)*Y0 + mu*prev + nu*prev2
               + h*mus*(Fprev - a[j-1]*F0)
        prev2, prev = prev, next
    return prev
```

The coefficient recurrence differentiates $T_j$ twice at $w_0$. For
$w_0=1$ the exact derivatives are $j^2$ and $j^2(j^2-1)/3$.
Equivalently, for $w_0>1$ and $\alpha=\operatorname{acosh}(w_0)$,
$T_j(w_0)=\cosh(j\alpha)$ and $T'_j(w_0)=j\sinh(j\alpha)/\sinh\alpha$.
Netlib computes $w_1$ from this ratio after differentiating once more.
With $d=\sqrt{w_0^2-1}$, its expression is
$d^2\sinh(m\alpha)/(md\cosh(m\alpha)-w_0\sinh(m\alpha))$.
It advances $c_j$ by the same recurrence applied to the constant RHS.

The standalone step takes $m$ RHS evaluations, one at each of $Y_0$ through
$Y_{m-1}$. `RKClow` passes a cached $F_0$ to `STEP`, which takes $m-1$
evaluations, then evaluates $F(t+h,Y_m)$ for error estimation and potential
reuse. Startup and spectral estimation add work in the full solver.
The recurrence can use five full-state vectors including $Y_0$, $F_0$, two
rolling stages and an output vector that also holds $F_{j-1}$ before the
pointwise update. Stage 2 can reference $Y_0$ for its second predecessor.
Direct RHS fusion or overwrite after a whole RHS evaluation can change the
storage count. The stencil requires the RHS input to remain readable during
that evaluation. Scalar coefficient storage can be $O(1)$ when generating
stage coefficients in a second pass, or $O(m)$ when tabulated. [1, §3.4] [2, lines 451–469, 549–632]

### Real and complex absolute stability

Let $L_m=2w_0/w_1$. For $x$ real in $[-w_0,w_0]$,
$|T_m(x)|\le T_m(w_0)$ and $0\le a_m<1$. The latter follows from
$(\log T_m)''<0$ beyond its roots, giving $b_mT_m(w_0)<1$.
Thus $[-L_m,0]$ lies in $|R_m(z)|\le1$. The exact length $\beta_m$ of
the contiguous negative-real interval is

$$
\beta_m =
\begin{cases}
L_m & m\text{ even},\\
\big[w_0+\cosh\big(m^{-1}\operatorname{acosh}((1+a_m)/b_m)\big)\big]/w_1
  & m\text{ odd}.
\end{cases}
$$

Beyond $x=-w_0$, $T_m(x)=(-1)^m\cosh(m\operatorname{acosh}(-x))$.
The left crossing is $R_m=1$ for even $m$ and $R_m=-1$ for odd $m$.
In particular $R_2=1+z+z^2/2$ for every damping value and $\beta_2=2$.
At zero damping $L_m=2(m^2-1)/3$. The large-$m$ limit at fixed damping,
obtained by substituting $w_0=\cosh\alpha$ into the derivative ratio, is
$L_m/m^2\to 2(\xi\coth\xi-1)/\xi^2$ where $\xi=\sqrt{2\epsilon}$
(with the continuous limit at zero). The small-damping expansion of this
constant is $(2/3)(1-2\epsilon/15+O(\epsilon^2))$. Its value at $2/13$
is $0.6533802$. The polynomial's upper crest on $x\in[-1,1]$ is
$1-b_m[T_m(w_0)-1]$, with a large-$m$, small-damping deficit of
$\epsilon/3+O(\epsilon^2)$. This is the rationale for roughly 5% damping
at a roughly 2% real-length cost. The cost and damping vary with $m$.
[1, §3.3] [3, Eqs. (2.19)–(2.21)] [4, §2]

| $m$ | Symmetric length $L_m$ | Exact $\beta_m$ | Paper $0.653m^2$ | Code $(m^2-1)/1.54$ |
| ---: | ---: | ---: | ---: | ---: |
| 2 | 2.0000 | 2.0000 | 2.612 | 1.9481 |
| 3 | 5.2747 | 6.1802 | 5.877 | 5.1948 |
| 4 | 9.8512 | 9.8512 | 10.448 | 9.7403 |
| 8 | 41.2161 | 41.2161 | 41.792 | 40.9091 |
| 16 | 166.6658 | 166.6658 | 167.168 | 165.5844 |
| 32 | 668.4620 | 668.4620 | 668.672 | 664.2857 |
| 63 | 2592.6668 | 2593.5176 | 2591.757 | 2576.6234 |
| 64 | 2675.6461 | 2675.6461 | 2674.688 | 2659.0909 |

The paper's estimate exceeds $L_m$ by 31% at $m=2$, 6% at $m=4$ and
1.4% at $m=8$, and agrees within 0.04% at $m=32,64$. Netlib uses
$m=1+\lfloor\sqrt{1+1.54 h\widehat\rho}\rfloor$, with a minimum of two
and conservative rounding at exact ties. Its nominal bound was below
$L_m$ at every integer $2\le m\le64$. The original power iteration
inflates its finite-difference norm estimate by 1.2 and normally refreshes
every 25 accepted steps or after failures with a stale estimate. With a
user-supplied radius bound the iterations can be bypassed. The Netlib stage
formula and published recurrence agree algebraically. The stage-selection
heuristics differ as shown above. The cited convergence analysis also uses
$(w_0+1)/w_1$ as a real stability bound, which is shorter for $\epsilon>0$.
[1, §3.3] [2, lines 400–469, 508–511, 699–819] [3, §2] [7, Eq. (12)]

For $\epsilon>0$, an exact sufficient complex region is the ellipse
centered at $-w_0/w_1$ with real semiaxis $w_0/w_1$ and imaginary semiaxis
$\sqrt{w_0^2-1}/w_1$. Under $x=(\zeta+\zeta^{-1})/2$ its boundary is
$|\zeta|=e^\alpha$ and $T_j(x)=(\zeta^j+\zeta^{-j})/2$, so
$|T_j(x)|\le T_j(w_0)$ throughout. This bounds all $|P_j|$ by 1 in the
ellipse. Its middle width grows linearly in $m$ while its length grows
quadratically. The exact region can reach farther and has lobes, with
strong variation in imaginary headroom along the axis. Near the origin,
$|R_m(iy)|^2=1+(1/4-2r_3+2r_4)y^4+O(y^6)$ for Taylor coefficients
$r_3,r_4$. That coefficient was positive for the sampled default degrees,
from $0.25$ at $m=2$ to $0.06980$ at 64. Even small imaginary components
require checking when decay is very weak.

FP64 vertical boundary samples below use the first crossing of $|R_m|=1$
above the real axis. The interior positive crest closest to zero is at
$\Re z=(\cos(2\pi/m)-w_0)/w_1$ for these degrees. The undamped crest has
zero vertical width. Increasing damping to 2 is a sensitivity experiment.

| $m$ | Crest half-width, $\epsilon=2/13$ | Middle half-width, $\epsilon=2/13$ | Crest half-width, $\epsilon=2$ | $L_m$ at $\epsilon=2$ |
| ---: | ---: | ---: | ---: | ---: |
| 4 | 0.678 | 0.678 | 1.973 | 8.612 |
| 8 | 1.012 | 1.426 | 3.088 | 34.452 |
| 16 | 1.110 | 2.888 | 3.458 | 137.630 |
| 32 | 1.136 | 5.793 | 3.558 | 550.290 |
| 64 | 1.142 | 11.595 | 3.583 | 2200.922 |

With $m$ equal Euler substeps the polynomial is $(1+z/m)^m$. Its region
is the disk $|1+z/m|\le1$, with real length $2m$ and a larger relative
imaginary width. Its interval-length comparison with RKC2 at equal RHS
count is $\beta_m/(2m)\sim0.327m$. The composition remains first order.
RKC2 is weakly dissipative for some fast modes, especially near positive
crests or the left endpoint. Maximum stable advance therefore gives a
poor proxy for error or physically correct decay.

### Internal perturbations

With exact starting data and additive post-stage residuals $r_k$ on the
scalar test problem, the normalized error $e_j/b_j$ obeys the same homogeneous
two-term propagation as $T_j(x)$, plus $r_j/b_j$. Hence

$$
e_j=\sum_{k=1}^j (b_j/b_k)\,U_{j-k}(x)\,r_k,\qquad
U_0=1,\quad U_1=2x,\quad U_d=2xU_{d-1}-U_{d-2}.
$$

A perturbation in the starting state consistently propagated through
$F_0$ adds $P_j(z)e_0$. An error in a cached $F_0$ acts repeatedly as a
forcing term. On the real interval $[-L_m,0]$, $|U_d(x)|$ is bounded by
$U_d(w_0)=\sinh((d+1)\alpha)/\sinh\alpha$ with the zero-damping limit
$d+1$. The same bound holds on the ellipse by summing the powers
$\zeta^d,\zeta^{d-2},\ldots,\zeta^{-d}$. At fixed damping the ratios
$b_j/b_k$ are uniformly bounded, and a single residual can grow as $O(m)$.
Coherent residuals can accumulate as $O(m^2)$, even though $P_j(0)=1$.
The formula also holds with a constant matrix in place of $\lambda$.
For a normal matrix the polynomial norm follows from the spectral maximum.
In the nonlinear recurrence the stage Jacobians can vary, so the
constant-matrix expression describes a frozen linearization. [1, §3.5] [3, §3] [4, §3] [7, §3.5]

At $z=0$ for $m=8,32,64$, the measured or evaluated largest single-stage
gains were $10.33,41.79,83.62$ and sums of absolute gains
$40.69,541.40,2076.48$ with default damping. At $m=64$ the sum was
$2144.56$ undamped and $1527.84$ at $\epsilon=2$. These are worst-case
additive residual gains for this recurrence, with no assumption about
rounding-error correlations. Netlib's stage cap
$\max(2,\operatorname{nint}\sqrt{\mathrm{rtol}/(10\,\mathrm{uround})})$
is a robustness heuristic. The original code sets `uround` to
$2.22\times10^{-16}$, the binary64 spacing at one. See Phase 1B for
the implications of Primordia's FP32 fields and absolute trajectory
budgets. [2, lines 272–274, 378–380] [7, §3.5]

## Primordia's semidiscrete system

Repository baseline `31a0ab4`. The CPU reference uses FP64 RK4 with
periodic halos and also exposes Euler. The production GPU uses FP32 Euler
with nearest/repeat texture sampling. Both evaluate
$A'=D_A LA-AB^2+f(1-A)$ and $B'=D_B LB+AB^2-(f+k)B$ using axial weight
$1/5$, diagonals $1/20$ and center $-1$. The analysis uses the ideal
stencil weights. Their GPU literals share a relative rounding of about
$1.5\times10^{-8}$ before per-operation rounding. The shared model sets
$D_A=s^2$, $D_B=s^2/r$, with $r>0$, $s\ge0$. Benchmarks use $r=2$, the
FP32 representations of $f=0.0545$, $k=0.062$, and frozen developed fields.
The FP64 benchmark reference promotes the exact benchmark rate bits.
See `src/rds/rds.odin`, `cpu/cpu.odin`, `gpu/gpu.odin` and
`gpu/euler.comp` under `src/rds/`, and `benchmarks/rds/{workloads,initial_states}.odin`.

### Diffusion spectrum

Apply the stencil to $e^{i(x\theta+y\phi)}$ with
$\theta=2\pi p/W$, $\phi=2\pi q/H$. The two opposite neighbors in each
direction give $2\cos$ and the four diagonals give $4\cos\theta\cos\phi$.
Writing $u=\cos\theta$, $v=\cos\phi$, the symbol is
$\ell(u,v)=0.4(u+v)+0.2uv-1$. Its partial derivatives lie in
$[0.2,0.6]$, so it increases in each cosine. The range is $[-1.6,0]$,
with the DC maximum and the checkerboard minimum. On a finite grid use
the least allowed cosine in each direction for the exact minimum
($-1$ for even size and $-\cos(\pi/W)$ for odd $W$, similarly for $H$).
Both dimensions are even on all six workloads. At low physical
wavenumbers $\ell=-0.3(\theta^2+\phi^2)+O((\theta^2+\phi^2)^2)$,
with the spatial scale already included in $D_A,D_B$.

The two diffusion blocks are symmetric negative semidefinite. On these
grids $\rho_D=1.6\max(D_A,D_B)=1.6s^2\max(1,1/r)$. For $\rho_D>0$,
pure diffusion is Euler-stable in the Euclidean norm for $h\le2/\rho_D$
and final-state RKC2-stable for $h\le\beta_m/\rho_D$. The exact full
negative-real interval is a uniform guarantee for all modes up to
$\rho_D$ and the checkerboard exits at its endpoint. Using $L_m$ gives
the stage guarantee too. The smallest $m\ge2$ satisfying
$h\rho_D\le L_m$ can be looked up or computed. The large-$m$ estimate is
$m\simeq\sqrt{h\rho_D/0.65338}$, proportional to $s$ at fixed $h,r$.
At $s=0$ diffusion imposes no restriction. At the trivial equilibrium,
reaction shifts the two blocks by $-f$ and $-(f+k)$, so their actual
largest decay rate is $\max(1.6D_A+f,1.6D_B+f+k)$.

The semidiscrete flow preserves nonnegativity for nonnegative initial
data by the inward vector field at a zero component. With nonnegative
$B$, $A$ stays below $\max(1,\max_i A_i(0))$. The unit box for both fields
is not invariant. Homogeneous $A=B=1$ gives $B'=1-f-k>0$ at benchmark
rates. The periodic sum satisfies
$(\sum_i(A_i+B_i))'=Nf-f\sum_i(A_i+B_i)-k\sum_i B_i$, giving a global
mass bound for nonnegative data and $f>0$, with little pointwise control
on large grids. Linear stability also permits negative numerical
concentrations. For example, $m=2$ at $hD_A=1.25$ applied to a unit impulse
on a benchmark grid gives $-0.03125$ at an axial neighbor. There
$(L^2)_{i0}=-0.36$ and the update is $I+1.25L+(1.25)^2L^2/2$.

### Coupled Jacobian

With field-major ordering define $G_i=G(A_i,B_i)$ and let $G_{ab}$
denote the diagonal matrix of entries $(G_i)_{ab}$.

$$
G(A,B)=
\begin{pmatrix}-f-B^2&-2AB\\ B^2&2AB-(f+k)\end{pmatrix},\qquad
J=
\begin{pmatrix}D_A L+G_{11}&G_{12}\\G_{21}&D_B L+G_{22}\end{pmatrix}.
$$

For a homogeneous state the Fourier blocks are
$M(\ell)=G+\ell\operatorname{diag}(D_A,D_B)$. With
$p=M_{11}$, $d=M_{22}$, the eigenvalues are
$(p+d)/2\pm\sqrt{(p-d)^2-8AB^3}/2$. Positive $A,B$ can give complex
pairs. At benchmark rates the nontrivial homogeneous equilibria satisfy
$AB=f+k$, $A(1-A)=(f+k)^2/f$. The zero mode at
$(A,B)\approx(0.531111,0.219352)$ has eigenvalues $-0.02120,0.03509$.
At $(0.468889,0.248460)$ they are $0.0001339\pm0.0290264i$.
Diffusion lowers the trace and changes the discriminant, and can increase
the real part of an individual mode. For the latter equilibrium at $s=1$,
a scan of the continuous symbol range found maximum real part $0.01001$.
Actual discrete modes use the grid's symbol samples.

For heterogeneous fields, multiplication by the cellwise coefficients
mixes Fourier modes. The opposite-sign cross-derivatives, unequal
diagonal blocks and spatial variation can give nonnormality. A frozen
matrix's eigenvalues determine asymptotic modal growth, while singular
values of $e^{hJ}$ or $R_m(hJ)$ expose one-step amplification. For
a diagonalizable matrix the eigenvector condition number bounds the
possible gap between the polynomial norm and its spectral maximum.
Defective modes on a stability boundary can grow through Jordan terms.
Positive real parts of the exact linearized dynamics represent physical
growth or local sensitivity. Check whether $R_m(hJ)$ reproduces that
growth, and whether it decays on modes with negative real parts. Along
a nonlinear trajectory the stage Jacobians change, and a frozen-step
comparison is a diagnostic.

A homogeneous frozen example at the benchmark rates uses $B=0.25$ and
$A=(B^2+2f+k-2\times10^{-8})/(2B)=0.46699995$. Its zero mode has
$\lambda=-10^{-8}\pm0.0300791i$ and the largest eigenvalue of
$(J+J^T)/2$ for this block is $0.14491$. At $h=4,m=4$ the pair has
$|R_m(h\lambda)|-1=1.0065\times10^{-5}$ despite $|h\lambda|\approx0.1203$
and $L_4=9.8512$. The exact and numerical one-step 2-norms are $1.7334$
and $1.7345$. This simultaneously demonstrates numerical amplification of
a decaying mode and real transient amplification of the frozen dynamics.

### Analytical bounds and provisional strategy

For a current field, set $g=\max_i\|G_i\|_2$, the exact 2-norm of the
cellwise reaction operator. Eigenvalues of $J$ lie within distance $g$ of
the real diffusion spectrum. Indeed, outside those disks the resolvent
of the normal diffusion matrix has norm less than $1/g$, and the
Neumann series gives invertibility after adding reaction. In particular
$\rho(J)\le\rho_D+g$. This is a frozen-field bound, independent of a
power method or the sign of the concentrations.

A cheap alternative on these grids is $\rho(J)\le\|J\|_\infty$.
Gershgorin disks for rows $A_i$ have center $-D_A-f-B_i^2$ and radius
$D_A+|2A_iB_i|$. Rows $B_i$ have center $-D_B+2A_iB_i-(f+k)$ and radius
$D_B+B_i^2$. Maximize center modulus plus radius for the row norm,
or use the signed left and right extents for spectral bounds. The
diffusion part of the row norm is $2D_{\max}$, 25% above $\rho_D$.
Separate absolute concentration envelopes can bound the reaction row
terms by $f+B_*^2+2A_*B_*$ and $f+k+B_*^2+2A_*B_*$ if
$|A_i|\le A_*$ and $|B_i|\le B_*$. Such envelopes must apply to the
states under consideration.

For imaginary and transient estimates, let $G_{i,H}=(G_i+G_i^T)/2$.
The numerical range of $J$ is enclosed by the rectangle with real limits
$-\rho_D+\min_i\lambda_{\min}(G_{i,H})$ and
$\max_i\lambda_{\max}(G_{i,H})$, and imaginary magnitude at most
$\max_i|B_i^2+2A_iB_i|/2$. Every eigenvalue lies in the numerical
range. Its real upper bound $\gamma$ also gives
$\|e^{hJ}\|_2\le e^{h\gamma}$ by the Euclidean energy inequality.
For a frozen $J$, bounding $|R_m|$ on a numerical-range enclosure yields
$\|R_m(hJ)\|_2\le(1+\sqrt{2})\max|R_m|$ over the scaled enclosure.
This need not establish contractivity and can be loose near the
imaginary axis or on the positive real side. Gershgorin and radius
bounds by themselves provide eigenvalue location or magnitude,
respectively. They do not control polynomial norms or establish that
the eigenvalues fall inside the actual stability region. [8, Thm. 3.1]

Read-only FP64 analysis of the six frozen cache payloads verified their
stored SHA-256 digests and measured the following pointwise block extrema.
$g/\rho_D$ compares the reaction norm with the stiff diffusion scale.

| Workload | $\min A$, $\max B$ | $g$ | Imaginary bound | $g/\rho_D$ |
| --- | --- | ---: | ---: | ---: |
| 256², $s=1$ | 0.29508, 0.42915 | 0.45263 | 0.23672 | 28.29% |
| 1024², $s=1$ | 0.28713, 0.43492 | 0.45413 | 0.23674 | 28.38% |
| 3840×2160, $s=1$ | 0.28177, 0.43545 | 0.45467 | 0.23713 | 28.42% |
| 3840×2160, $s=4$ | 0.28069, 0.43622 | 0.45517 | 0.23777 | 1.78% |
| 3840×2160, $s=8$ | 0.28848, 0.43525 | 0.45447 | 0.23730 | 0.444% |
| 3840×2160, $s=16$ | 0.28825, 0.43538 | 0.45455 | 0.23737 | 0.111% |

The numerical-range real bounds used reaction contributions between
$-0.2492$ and $+0.2288$ across these snapshots. At $s\ge4$ the analytical
reaction correction to the stiff diffusion scale is small, yet low modes
can be reaction-dominated at every scale. Snapshot extrema do not
certify subsequent trajectory or stage extrema.

For initial research, select $h$ from an accuracy study and seed stage
selection using $h(\rho_D+g)\le\sigma L_m$, with $\sigma=0.9$ as an
illustrative starting margin. The absolute value of the margin has no
nonlinear guarantee. This can plausibly replace runtime spectral-radius
iteration for the diffusion-dominated benchmark cases. Calculate $g$
from a verified current-state envelope or reduction. A snapshot-based
constant is useful for experiments under a stated envelope, with that
envelope checked through the step. Use the symmetric length to retain
the proven diffusion-stage bound and its complex neighborhood. Validate
scaled eigenvalue placement and one-step amplification on representative
states, including $s=1$, weakly damped complex modes, and initial
transients. Compare trajectories, stage extrema and perturbation growth
against the FP64 reference on frozen states and on sharper seeds. If
near-axis behavior or error limits the step, reduce $h$ and re-evaluate.
Additional stages primarily extend the stiff real interval. A spectral
power iteration alone would leave the same complex and nonnormal risks.

## Reproducible FP64 checks

Temporary Python 3 / NumPy 2.2.4 programs used the pseudocode above
and NumPy's Chebyshev-series evaluation independently for polynomial
values. The Netlib check transcribed `STEP` including its hyperbolic
$w_1$, running abscissa recurrence and RHS grouping. There was no native
Fortran compiler available. The first transcription erroneously used
$d$ in the numerator instead of $d^2$ and failed the comparison. After
correcting that transcription, the maximum absolute difference was
$3.65\times10^{-14}$ for $F(t,y)=t-y^2$ from $(t,y)=(0.3,0.6)$ with
$h=0.25$ and all integer $m=2$ through 64.

- **Scalar polynomial and order.** For each $m=2,\ldots,64$ compared all
  stages to $P_j$ on 71 equally spaced samples along the complex segment
  from $-0.98L_m-0.07i$ to $0.07i$. The worst difference was
  $6.72\times10^{-14}$. Integrating $y'=-2y$, $y'=-y^2$ and $y'=ty$
  from $y(0)=1$ to $t=1$ used $16,32,64,128$ equal steps for each of
  $m=2,8,32$. The last two grids gave observed orders 1.989–2.017.
  At 128 steps their absolute errors for $m=8$ were
  $4.69\times10^{-6},3.24\times10^{-6},1.23\times10^{-5}$ respectively.
- **Stability shape and internal gain.** Sampled 20,001 points along
  $[-\beta_m,0]$ and independently bisected $|R_m(-x)|-1$ on
  $\beta_m(1\pm10^{-5})$ for each $m=2,\ldots,64$. Numerical crossings
  agreed within $4.6\times10^{-13}$ and all sampled points were within
  $2\times10^{-12}$ of the stability criterion. For $m=2,4,8,16,32,64$
  and $\epsilon=0,2/13,2$, bisected the vertical unit-modulus boundary
  at the listed crest and midpoint and also at $-0.01L_m,-0.9L_m$.
  Verified each positive crossing against 10,001 equally spaced lower
  ordinates up to 99.9% of the computed boundary.
  Injected a unit residual at stage $\lfloor m/2\rfloor$ with zero
  initial data at Chebyshev coordinates $x=-1,0,1,w_0$. Final outputs
  matched the $U_{m-k}$ expression within $2\times10^{-10}$.
- **Stencil spectrum.** Assembled an $8\times6$ periodic stencil by
  applying offsets to unit vectors, and compared the 48 symmetric
  eigenvalues to the sampled symbol (max error $1.56\times10^{-15}$).
  FFTs of the impulse stencil on all three benchmark dimensions agreed
  modewise within $6.8\times10^{-16}$ and attained $-1.6$. An odd $7\times5$
  control gave $-1.53821452$.
- **Heterogeneous Jacobian.** On an $8\times6$ grid set
  $A=0.65+0.25\cos X\cos Y$ and $B=0.20+0.13\sin(X+0.4)\cos Y$,
  $X=2\pi x/8,Y=2\pi y/6$. Use the canonical benchmark rates and each
  $s$ below. A centered RHS directional difference with offsets
  $\pm10^{-5}v$ for a standard normal vector $v$ (NumPy seed 211)
  verified $Jv$ within $1.84\times10^{-9}$ in max norm. Use dense
  eigendecomposition for $e^{hJ}$ and the RK recurrence on the identity
  for $R_m(hJ)$. At $h=0.5$, stages used the row-norm bound with a 0.9
  margin. The two amplification norms below are close despite positive
  physical growth. The maximum scalar gain over decaying modes alone
  was 0.99026 at $s=1$ and 0.98261–0.98266 at larger scales. The defect
  between the two propagators is much larger on some fast modes.

| $s$ | $m$ | Range of $\Re\lambda$ | $\max\lvert\Im\lambda\rvert$ | $\lVert e^{hJ}\rVert_2$ | $\lVert R_m(hJ)\rVert_2$ | $\lVert R_m(hJ)-e^{hJ}\rVert_2$ |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 2 | -1.6874 to 0.13551 | 0.00922 | 1.14015 | 1.13975 | 0.0861 |
| 4 | 6 | -25.6979 to 0.08883 | 0.00082 | 1.10301 | 1.10283 | 0.9486 |
| 8 | 11 | -102.4985 to 0.08678 | 0.03529 | 1.10130 | 1.10128 | 0.9514 |
| 16 | 21 | -409.6987 to 0.08627 | 0.00013 | 1.10091 | 1.10090 | 0.9476 |

For the frozen-cache measurements, read $N$ little-endian FP32 values
per species after the `end\n` header, verify the payload digest, then
promote before computing block norms and the real/imaginary bounds.
Use the larger singular value of each $2\times2$ block for $g$ and
the extreme eigenvalues of its symmetric part for the real bounds.
The read-only stats concern the initial fields only. Neither the small
coupled example nor the continuous Fourier scans qualify an RKC2
configuration for the benchmark.

## Theoretical advancement per RHS

The prior benchmark selected the largest tested Euler timestep that passed
each tier at $t=1,4,16$. The relaxed and standard tiers selected
$1.1875/s^2$ for all six workloads. Strict selected $0.25$ at $s=1$ and
$1.1875/s^2$ at larger scales. These are empirical selections for the
frozen developed fields on RX 6900 XT / Mesa 25.0.7. The candidate ceiling
was 95% of the diffusion-only Euler limit. The relaxed and standard tiers
passed at that ceiling, as did strict at larger scales. At $s=1$ strict
was error-limited. `.agents/benchmark_research.md` also records nonmonotone
FP32 Euler errors and increased accumulation at very small steps.
See `benchmarks/rds/accuracy.odin` and `.agents/benchmarking.md`.

The following candidates deliberately hold $h=1$ for RKC2 and use the
smallest $m$ satisfying $h\rho_D\le0.9 L_m$. The factor uses actual
advancement per RHS over $[0,16]$. Euler includes shortened steps at
checkpoints, so the divisor is 15, 217, 863 or 3450 as appropriate.
The RKC2 schedule has 16 equal steps. The candidates have a diffusion
stability margin and have no established coupled stability or accuracy
qualification. No production timing was performed.

| Workload | Euler mathematical limit | Euler nominal relaxed/standard | Euler nominal strict | RKC2 $m$ at $h=1$ | RKC2 $h/m$ | Ratio to standard Euler |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 256², $s=1$ | 1.25 | 1.1875 | 0.25 | 2 | 0.5000 | 0.469× |
| 1024², $s=1$ | 1.25 | 1.1875 | 0.25 | 2 | 0.5000 | 0.469× |
| 3840×2160, $s=1$ | 1.25 | 1.1875 | 0.25 | 2 | 0.5000 | 0.469× |
| 3840×2160, $s=4$ | 0.078125 | 0.07421875 | 0.07421875 | 7 | 0.14286 | 1.938× |
| 3840×2160, $s=8$ | 0.01953125 | 0.01855469 | 0.01855469 | 14 | 0.07143 | 3.853× |
| 3840×2160, $s=16$ | 0.00488281 | 0.00463867 | 0.00463867 | 27 | 0.03704 | 7.986× |

Against strict Euler at $s=1$, the hypothetical $m=2,h=1$ factor is
2.0 by RHS count. Including the initial reaction norm in the illustrative
0.9 margin raises these $s=1$ candidates to $m=3$, giving $1/3$ time
unit per RHS and a strict ratio of 1.33. The other stage selections in
the table stay the same with the initial reaction norm.

Under the same diffusion margin, targeting $h=0.25$ requires
$m=(2,4,7,14)$ at $s=(1,4,8,16)$, and $h=0.5$ requires
$(2,5,10,19)$. For fixed $m=8$, the diffusion caps are
$(23.184,1.449,0.3623,0.09056)$, and for $m=16$ they are
$(93.750,5.859,1.465,0.3662)$. A configuration at fixed $m$ changes from
accuracy-limited to diffusion-limited when its empirically permitted step
crosses this cap. For example, **if** $h=0.5$ met an accuracy target at
every scale, that change would occur between $s=4$ and $8$ for eight
stages, and between $s=8$ and $16$ for 16 stages. With $m$ free and
accuracy imposing a scale-independent step, $m$ grows approximately as
$s$, yielding $O(1/s)$ time per RHS versus Euler's $O(1/s^2)$ under
diffusion limitation. This assumption is plausible for smooth developed
fields over a fixed physical time, subject to stiff transients, weak
numerical damping and precision effects. The advancement ratios count
RHS evaluations only. Per-stage execution cost and measured GPU
performance remain open.

## Phase 1A handoff

- Phase 1B should compare the state recurrence with its algebraically
  equivalent increment recurrence obtained by substituting
  $Y_j=Y_0+d_j$. Measure preservation of uniform and nearly stationary
  states, accumulation of base-RHS error, and the role of coefficient
  rounding, operation grouping and FMA. The coefficient recurrences and
  the Netlib hyperbolic expression each contain subtraction that can
  lose precision as $w_0$ approaches 1.
- Measure the FP32 error floor, stage-count dependence and stiff-mode
  noise on frozen fields and seeded transients. Determine effective
  stability margin and useful stage cap from those data. Near $z=0$ the
  residual gains permit coherent growth while the true solution changes
  little, and fast diffusion errors may persist near stable crests.
- Subsequent accuracy and stability validation needs trajectory and
  stage envelopes, detection of departures from them, and comparison
  against the independent FP64 reference using the existing checkpoint
  metrics. The present frozen spectra and operator norms cover selected
  linearizations. No coupled production stability envelope or
  accuracy-qualified RKC2 benchmark configuration has been established.

## Primary sources

- [1] B. P. Sommeijer, L. F. Shampine and J. G. Verwer, *RKC: An explicit
  solver for parabolic PDEs*, JCAM 88(2), 315–326 (1998). Eq. (2.1) and
  coefficients on p. 317, stability and storage on pp. 320–321.
  [CWI full text](https://ir.cwi.nl/pub/109/0109D.pdf)
- [2] Original double-precision RKC Fortran. `STEP` starts at line 549
  and `RKCRHO` at 699, counting the first line as 1.
  [Netlib rkc.f](https://www.netlib.org/ode/rkc.f)
- [3] J. G. Verwer, W. Hundsdorfer and B. P. Sommeijer, *Convergence
  properties of the Runge–Kutta–Chebyshev method*. The 1989 CWI report
  and the 1990 journal version cover the stage consistency conditions,
  internal residuals and linear stiff convergence. Equation numbers here
  follow the journal version, Numer. Math. 57, 157–178.
  [1989 report](https://ir.cwi.nl/pub/5910/5910D.pdf)
  [1990 article](https://ir.cwi.nl/pub/1652/1652D.pdf)
- [4] P. J. van der Houwen and B. P. Sommeijer, *On the Internal Stability
  of Explicit, m-Stage Runge-Kutta Methods for Large m-Values*, ZAMM 60,
  479–485 (1980). Sections 2–3 of the accessible preprint develop damping
  and derive internal stability polynomials.
  [CWI preprint](https://ir.cwi.nl/pub/8996/8996D.pdf)
  [Journal record](https://doi.org/10.1002/zamm.19800601005)
- [5] A. Abdulle and A. A. Medovikov, *Second order Chebyshev methods based
  on orthogonal polynomials*, Numer. Math. 90, 1–18 (2001), §§3, 5–6.
  [Author-hosted full text](https://www.dumkaland.org/publications/content.pdf)
- [6] C. D. Meyer, D. S. Balsara and T. D. Aslam, *A second-order accurate
  Super TimeStepping formulation for anisotropic thermal conduction*,
  MNRAS 422, 2102–2115 (2012), §3.1, Eqs. (16)–(17).
  [Full text](https://academic.oup.com/mnras/article-pdf/422/3/2102/18453759/mnras0422-2102.pdf)
- [7] M. Croci and G. Rosilho de Souza, *Mixed-precision explicit stabilized
  Runge–Kutta methods for single- and multi-scale differential equations*,
  §2.2, Eqs. (5)–(12), and §3.5 on internal error propagation. Reference
  for evaluating alternative recurrence forms in Phase 1B.
  [arXiv v2](https://arxiv.org/pdf/2109.12153v2)
- [8] M. Crouzeix and C. Palencia, *The Numerical Range is a
  $(1+\sqrt{2})$-Spectral Set*, SIAM J. Matrix Anal. Appl. 38, 649–655
  (2017), Thm. 3.1. [Author-hosted full text](https://perso.univ-rennes1.fr/michel.crouzeix/publis/CrouzeixPalencia2017.pdf)

## Phase 1B · FP32 numerical formulation

Use the increment recurrence with a direct Gray–Scott RHS difference (C
below), FP64 host coefficients, and FP32 field arithmetic and storage.
Evaluate the stencil by subtracting the center from each neighbor before
summing. This preserves computed equilibria and small stage increments,
and needs a stencil read of the previous increment alone after stage 1.
The conventional recurrence accumulated concentration-sized rounding
errors even on a constant field. Ordinary increments with a reconstructed
RHS (B) are a viable simpler fallback for the tested frozen workloads.

### Equivalent recurrences

A denotes the full-state recurrence in Phase 1A. Its state coefficient
for the base is $W_j=1-\mu_j-\nu_j$. The three state coefficients sum to
one in exact arithmetic. Independently rounding them can change that
sum, and even an exactly representable sum would leave the rounding of
the weighted products and their cancellation. Computing $W_j$ last in
FP32 ties it to the stored $\mu_j,\nu_j$ and the chosen operation order.
Stationarity requires the state update itself to preserve the identity
for every concentration. B and C enforce it structurally.

Substitute $Y_j=Y_0+d_j$ in A. The three base contributions add to
$Y_0$ and cancel with the left-hand base. For the autonomous model put
$q_j=1-a_j=b_jT_j(w_0)$, $H_1=h b_1w_1$, $H_j=h\widetilde\mu_j$ and
$K_j=H_j q_{j-1}$ for $j\ge2$. Then

$$
\begin{aligned}
F_0 &= F(Y_0),\quad d_0=0,\quad d_1=H_1F_0,\\
d_j &=\mu_jd_{j-1}+\nu_jd_{j-2}
       +K_j F_0 + H_j\Delta F(d_{j-1}),\qquad 2\le j\le m,\\
Y_{n+1}&=Y_0+d_m,\qquad \Delta F(d)=F(Y_0+d)-F(Y_0).
\end{aligned}
$$

The RHS grouping follows from
$F(Y_0+d)-a_{j-1}F_0=\Delta F(d)+q_{j-1}F_0$. In B, reconstruct
$Y_0+d$ at the center and all eight neighbors in FP32, apply the same
full RHS used at the base, and difference the two RHS values. B can
equivalently use $H_j(F(Y_0+d)-a_{j-1}F_0)$, the grouping in [7, Eq. (5)].
With two similarly sized RHS values, the subtraction itself may be exact
by Sterbenz's lemma. Rounding in the reconstructed states and RHS values
can already have erased information. Both increment forms still round
the base RHS, coefficients, stage updates and final addition. A computed
zero $F_0$ yields zero increments for B and C with finite coefficients
and consistent RHS arithmetic. A nonzero physical increment can still
round away at the final FP32 addition, and independent steps from that
same rounded state can stagnate.

For C, use $Y_0=(A,B)$ and $d=(\alpha,\beta)$ at each cell. Linearity
gives $L(Y_0+d)=L(Y_0)+L(d)$ with the same periodic stencil. The
reaction identity follows by adding and subtracting $A(B+\beta)^2$
and factoring the difference of squares.

$$
\begin{aligned}
\Delta Q
  &=(A+\alpha)(B+\beta)^2-AB^2\\
  &=\alpha(B+\beta)^2+AB\,(2\beta)+A\beta^2
    =\alpha(B+\beta)^2+A\beta(2B+\beta),\\
\Delta F_A &= D_A L(\alpha)-\Delta Q-f\alpha,\\
\Delta F_B &= D_B L(\beta)+\Delta Q-(f+k)\beta.
\end{aligned}
$$

C performs an exact algebraic difference in real arithmetic, including
the nonlinear terms. Rounding $B+\beta$ inside the product still leaves
the explicit small factors $\alpha,\beta$ intact. The feed constant
cancels and there is no separate base Laplacian to store. An equivalent
split evaluation uses $F_0+\Delta F$ as a stage RHS, but forming that
sum and then subtracting $a_{j-1}F_0$ can erase the small difference
again. Use $K_j F_0+H_j\Delta F$ directly. Applying $L$ to the increment
also avoids injecting independent concentration-sized stencil errors on
the nine reconstructed samples at each stage. This makes a practical
difference even with a good stencil grouping in B.

The internal residual transfer from Phase 1A still applies to
additive residuals in the increment recurrence on the linear test
equation. What changes is the size and structure of the residuals. For
example with $F(y)=\lambda y$ and exact direct difference $\lambda d$,
replace only $F_0$ by $F_0+e$ in C. The error after stage $j$ is
$e(P_j(h\lambda)-1)/\lambda$ with limit $h c_j e$ at $\lambda=0$.
This follows by solving the same affine increment recurrence with a
constant forcing $e$. At the final stage the coherent base-RHS bias is
$he$ in the zero mode, and its transfer is bounded by $2/|\lambda|$
on stable nonzero real modes. This calculation covers a single error
in the cached RHS. Coefficient errors, varying stage roundoff and
changes in a nonlinear Jacobian have separate effects. A scalar
injection of $e=10^{-3}$ at $h=1$ agreed with this transfer to
$3.8\times10^{-14}$ in FP64 for the tested degrees and real intervals.

### Literature and coefficient arithmetic

- Croci and Rosilho de Souza [7, §§2.2, 3.1–3.2, 3.5] use delta form
  for lower rounding error and isolate the initial slope from subsequent
  slope corrections. Their low-precision RHS-difference discussion
  explains why subtracting nearly equal independently evaluated slopes
  can cause stagnation, and why taking a true difference is effective.
  Their order-preservation results assume the high-precision operations
  exact and impose accuracy requirements on the low-precision
  corrections. In particular, their second-order mixed-precision
  construction retains two high-precision evaluations. The
  FP64/bfloat16 and other mixed-format results do not establish the
  error floor or stability of Primordia's all-FP32 field operations.
  C evaluates an algebraic difference in one precision throughout.
- Verwer et al. [3, §§3–5] distinguish the propagation of stage
  residuals from the final stability polynomial, clarifying the
  earlier analysis in [4, §§2.3, 4]. Their manufactured
  problem exhibits visible growth in roughly seven-digit arithmetic.
  The stiffness-independent convergence result concerns a class of
  symmetric dissipative linear problems and local defects with specific
  structure. It gives no FP32 tolerance guarantee for heterogeneous
  Gray–Scott. Phase 1A's gain of 2,076.48 at $m=64$ multiplies a
  prescribed coherent stage residual. Neither that gain nor its product
  with unit roundoff predicts the observed error of C.
- Sommeijer et al. [1, §3.5] use $10m^2u$ as a conservative relative
  within-step roundoff allowance. Netlib [2, `RKClow`] takes
  $\max(2,\operatorname{nint}\sqrt{\mathrm{rtol}/(10u)})$ and reduces
  $h$ to the capped stage count's stability bound when necessary.
  With $u=2^{-24}$, relative tolerances of $10^{-2},10^{-3},10^{-4},10^{-5}$
  would give 130, 41, 13 and 4 stages respectively. Primordia's
  per-field absolute max/RMS trajectory budgets are a different
  accuracy criterion.

Use the Phase 1A differentiated Chebyshev recurrence in FP64. Near
$w_0=1$ the recurrence has nearly coincident roots, so roundoff in
$T_j,T'_j,T''_j$ and perturbations in $w_0$ can persist across stages.
In particular, rounding $w_0$ first discards bits of the small
damping offset $\delta=\epsilon/m^2$. The Netlib hyperbolic expression
also subtracts close quantities in $w_0^2-1$ and in the denominator
for $w_1$. A cancellation-avoiding coefficient check let
$U\in\{T,T',T''\}$ and $\nabla U_j=U_j-U_{j-1}$. Advance
$\nabla U_j=\nabla U_{j-1}+2\delta U_{j-1}+S_{j-1}$, then
$U_j=U_{j-1}+\nabla U_j$, with $S=0,2T,4T'$ respectively and first
differences $(\delta,1,0)$. This keeps the offset explicit and sums
nonnegative terms. FP64 with the ordinary recurrence was already
sufficient through 64 stages.

At $m=64,h=0.3$, relative errors in $\mu,\nu,H,K$ from the
ordinary FP64 recurrence peaked at $2.5\times10^{-13}$ before casting,
compared with an x86 extended-precision first-difference recurrence.
Generating them in FP32 peaked at $3.95\times10^{-5}$ with the ordinary
recurrence and $3.91\times10^{-7}$ with the first-difference variant.
The Netlib expression for $w_1$ differed by $2.18\times10^{-5}$
relative in FP32 and $4.25\times10^{-14}$ in FP64 at that degree.
Cast $H_1,H_j,K_j$ once after multiplying by $h$ in FP64. At $m=64$
the maximum relative error of the $H_j,K_j$ pack for $h=0.3$ was
$4.62\times10^{-8}$, versus $1.31\times10^{-7}$ with individual FP32
casts of $h,\widetilde\mu_j,q_{j-1}$ followed by FP32 multiplication.
Use the FP64 $q_{j-1}=b_{j-1}T_{j-1}(w_0)$ directly. Preserve the
analytic $\mu_j,\nu_j$ without forcing their sum to one. Repack for
each distinct step size, including shortened steps.

On 1,001 equally spaced scalar $z\in[-L_m,0]$ samples at $h=1$, the table
shows the maximum absolute final polynomial error caused by coefficients
alone. Execute C with the rounded coefficients promoted back to FP64 and
compare with the extended-precision polynomial from the first-difference
coefficients. The rounded packs give different effective stability
polynomials, with the stiff left region particularly sensitive.

| $m$ | FP64 then FP32 cast | Direct FP32 | FP32 first differences |
| ---: | ---: | ---: | ---: |
| 7 | 1.45e-6 | 6.42e-6 | 2.70e-6 |
| 14 | 1.07e-6 | 1.63e-4 | 1.28e-5 |
| 27 | 7.18e-6 | 2.86e-3 | 1.61e-5 |
| 32 | 4.38e-6 | 3.04e-3 | 3.62e-5 |
| 64 | 1.54e-5 | 2.70e-2 | 1.51e-4 |

These stress results use unit-amplitude modes across the entire interval.
On the smooth scale-16 benchmark at $h=1,m=27$, C's first-step A-field
RMS error changed from $1.508\times10^{-8}$ to $1.511\times10^{-8}$ with
direct FP32 coefficient generation. The scalar stress test exposes
sensitivity that the smooth field barely probes.

### Reproducible experiments

Temporary standalone C++20 kernels ran on the i5-12600K with Clang 19.1.7
and `-O3 -march=native -fno-fast-math -ffp-contract=off`. All values in
the FP32 field and coefficient paths used typed FP32 operands and
destinations. Checks required IEEE binary32, `FLT_EVAL_METHOD == 0`,
round-to-nearest and disabled x86 flush-to-zero and denormals-are-zero.
Disassembly confirmed the corresponding packed and scalar precisions
and the difference between separate operations and explicit `std::fma`.
FP64 equivalents of A, B, C and B with the classical RHS bracket were
checked on $128^2$ sharp seeds
to $t=4$ with $h=0.5$, using $m=2,7,14,27$ for the four scales. The
largest difference between A and C was $1.16\times10^{-14}$. B and its
classical grouping agreed with C within $1.0\times10^{-15}$.

Read the original cache payloads after the `end` line in
`benchmarks/cache/rds/{initial_states,references}`. All six pairs
passed payload-length and SHA-256 checks, and each reference named its
matching initial-state digest. The 4K initial hashes at $s=1,4,8,16$
begin `82eca870`, `089410ee`, `fe2702b4` and `08d6b281` respectively.
Initial A then B are row-major
little-endian FP32. The FP64 RK4 caches repeat the same ordering at
$t=1,4,16$ with accepted timestep $1/(2s^2)$. Use $D_A=s^2$,
$D_B=s^2/2$ and the exact FP32 rates with bits `0x3d5f3b64`
and `0x3d7df3b6`. Promote the inputs exactly for FP64 and
use the stencil weights in the arithmetic's own precision.
Use nominal $h$ within each checkpoint interval and shorten its
last step as needed, retaining $m$ and regenerating the scaled
coefficients. The reported first-step error is at the actual first
step size. Every field metric is accumulated in FP64 over its own
logical cells as in `compare_fields`. Rounding error compares to
FP64 C with the identical schedule. Total error compares to the
independent RK4 trajectory.

In the tables A uses the shader stencil and
$((W_jY_0+\mu_jY_{j-1})+\nu_jY_{j-2})
+H_j(F_{j-1}-a_{j-1}F_0)$. B and C both use the centered stencil below
for the base RHS and subsequent evaluations. Both use
$((\mu_jd_{j-1}+\nu_jd_{j-2})+K_jF_0)+H_j\Delta F$. The no-FMA case
rounds each product separately. In the explicit FMA control group
from the inner stage product outward:
`fma(H, delta_rhs, fma(K, F0, fma(mu, prev, nu*prev2)))`.
Stencil and reaction arithmetic retain separate operations in that
control.

### Laplacian arithmetic

The existing shader uses two four-neighbor sums minus $4C$, with
weights $0.2$ and $0.05$. It gives an exact zero on the homogeneous
fields tested. On smooth fields the separate sums incur
concentration-sized rounding before subtracting the center. Instead
form four neighbor-minus-center terms in each group and sum
pairwise, keeping the same two weights and offset ordering.
Neighbor-minus-center subtraction is exact for nearby same-sign
samples within a factor of two in IEEE arithmetic. Each group uses
three more add/subtract operations per species than the shader's
written grouping. Adjacent pairs are not reflection-symmetric in FP32;
Euler later adopted opposite pairs (`optimization_research.md`, Euler
arithmetic). As an intermediate option, two pairs each summed
before subtracting $2C$ still incur rounding before cancellation.

The table gives single RHS error on the full frozen fields at $t=0$,
against FP64 with the same stencil weights evaluated in FP64. At
$s=16$ the individual neighbor differences cut A's RHS RMS error
roughly 4,000-fold. This is an RHS improvement independently of RKC2.

| Scale and grid | Shader A max/RMS | Pair sums A max/RMS | Neighbor differences A max/RMS | Shader B max/RMS | Neighbor differences B max/RMS |
| --- | ---: | ---: | ---: | ---: | ---: |
| $1$, $256^2$ | 7.54e-8 / 1.99e-8 | 3.18e-8 / 1.09e-8 | 8.92e-9 / 1.38e-9 | 2.09e-8 / 3.23e-9 | 7.73e-9 / 1.22e-9 |
| $4$, 4K | 1.19e-6 / 3.16e-7 | 4.82e-7 / 1.73e-7 | 1.10e-8 / 1.39e-9 | 3.03e-7 / 4.88e-8 | 8.85e-9 / 1.23e-9 |
| $8$, 4K | 4.77e-6 / 1.28e-6 | 1.91e-6 / 6.95e-7 | 1.10e-8 / 1.35e-9 | 1.20e-6 / 1.89e-7 | 8.50e-9 / 1.19e-9 |
| $16$, 4K | 1.91e-5 / 5.02e-6 | 7.64e-6 / 2.74e-6 | 1.05e-8 / 1.26e-9 | 4.77e-6 / 7.06e-7 | 8.82e-9 / 1.11e-9 |

At $s=16,h=1,m=27$, A's final A-field RMS rounding error was
$4.06\times10^{-5}$ with either stencil ordering. B's was
$7.47\times10^{-7}$ with the shader ordering and $2.70\times10^{-7}$
with individual neighbor differences. C's first-step A-field RMS
went from $5.43\times10^{-7}$ to $1.51\times10^{-8}$ with the same
stencil change. This last comparison changes the stencil in both
the base RHS and the increment RHS. C's use of the algebraic reaction
difference had little effect on that frozen-field first step compared
with subtracting the two reaction products while keeping $L(d)$
($1.5077\times10^{-8}$ A RMS for both). With $A=0.531111$,
$B=0.2193515$ rounded to FP32 and $(\alpha,\beta)=(2^{-27},-2^{-27})$,
reconstructing and subtracting the products gave zero. The direct
identity gave $-1.377500\times10^{-9}$, agreeing with extended precision.
That identity uses local arithmetic and the same stored vectors.

### Controlled problems

- **Stationarity and near-stationarity.** For homogeneous Gray–Scott
  $(A,B)=(1,0)$, both increment formulations returned the input
  exactly at each of 16 steps with $h=1$, on $16^2$ grids at $s=1,16$ and
  $m=2,27,64$. A's A-field change was zero, $+7.55\times10^{-5}$ and
  $-3.17\times10^{-4}$ respectively. A scalar $F=0$ from $y_0=1$
  gave one-step A errors $+7.63\times10^{-6}$ at $m=27$ and
  $-2.65\times10^{-5}$ at 64. Explicit FMA changed them to
  $-3.46\times10^{-6}$ and $-4.11\times10^{-5}$. For
  $y'=-0.125(y-y_0)+g$, $y_0=\mathrm{FP32}(0.6)$, $h=1,m=27$ and
  $g=2^{-24}$, A returned a change of $8.82\times10^{-6}$ while B
  and C both committed one ULP ($5.96\times10^{-8}$). Before committing,
  B and C carried $5.789\times10^{-8}$ and $5.597\times10^{-8}$,
  versus $5.597\times10^{-8}$ in FP64. With $g=2^{-26}$ both stalled
  at the committed endpoint although C carried the correct
  $1.3993\times10^{-8}$ change. At the nearby nontrivial homogeneous
  state with $A=\mathrm{FP32}(0.531111)$ and
  $B=\mathrm{FP32}((f+k)/A)$ using the promoted rates for the initial
  quotient, FP64 moved $(2.08\times10^{-8},-1.14\times10^{-8})$
  in 32 steps of $h=0.5$ with $m=64$. B and C stayed at the initial
  rounded state. A's errors were $1.33\times10^{-4}$ and
  $6.01\times10^{-4}$.
- **Normalized diffusion modes.** For $y'=\lambda y,y_0=1,h=1,m=64$,
  use the FP32-rounded $z$ in both the experiment and the comparison
  polynomial. At $z\approx-10^{-7}$, A missed the exact RKC2
  polynomial by $2.64\times10^{-5}$ and B/C by
  $1.92\times10^{-8}$. At the first interior positive crest
  $z\approx-6.492$, $R_m=0.951003$ and $\exp(z)=0.001516$.
  A, B and C's absolute errors against $R_m$ were $5.10\times10^{-6}$,
  $1.10\times10^{-6}$ and $1.10\times10^{-6}$. At $-0.999L_{64}$
  they were $7.42\times10^{-6}$, $2.30\times10^{-5}$ and
  $2.06\times10^{-6}$. C with entirely FP32 coefficients missed
  that last result by $5.00\times10^{-3}$. Explicit FMA changed C's
  last two errors to $3.28\times10^{-7}$ and $9.26\times10^{-7}$,
  but increased the near-left-edge error at $m=27$ from
  $6.46\times10^{-6}$ to $1.41\times10^{-5}$.
- **Checkerboard noise on a DC background.** Use a parity pair
  $y_\pm=0.75\pm a$, apply $F=-409.6(y-\bar y)$ with the same
  start-of-step mean $\bar y$ for both parities, and measure half
  their difference. This models the scale-16 A checkerboard mode
  and its independent DC component. At $m=27$, pick $h=0.979127447$
  to put the eigenvalue on the interior positive crest closest to
  $z=-409.6$. From $a=2^{-14}$, FP64 retains
  $2.735\times10^{-5}$ after 16 steps and C gives
  $2.736\times10^{-5}$. Exact diffusion has already removed the
  checkerboard at the first checkpoint to FP32 resolution. With
  $a=2^{-22}$, the first-step amplitudes for FP64, A, B and C were
  $(2.27,3.58,-0.596,2.38)\times10^{-7}$. After 16 steps B's
  amplitude was $-9.54\times10^{-7}$ and C still held
  $2.38\times10^{-7}$, versus $1.07\times10^{-7}$ in FP64.
  The latter is an example of endpoint quantization blocking
  weak attenuation. A displaced the DC by $2.35\times10^{-6}$.

### Frozen benchmark trajectories

All rows use the original $3840\times2160$ fields and $h=1$.
Each table entry is the four separate metrics
$(A_{\max},A_{\mathrm{rms}},B_{\max},B_{\mathrm{rms}})$ in units of
$10^{-6}$.

| $s$ | $m$ | Form | Rounding at first step | Rounding at $t=16$ |
| ---: | ---: | --- | --- | --- |
| 1 | 2 | A | 0.441, 0.0873, 0.154, 0.0209 | 1.13, 0.437, 1.10, 0.396 |
| 1 | 2 | B | 0.147, 0.0394, 0.0507, 0.00730 | 0.243, 0.0513, 0.114, 0.0127 |
| 1 | 2 | C | 0.0331, 0.0152, 0.0213, 0.00501 | 0.164, 0.0226, 0.0877, 0.0101 |
| 4 | 7 | A | 1.89, 0.421, 0.669, 0.120 | 8.33, 4.04, 8.92, 3.80 |
| 4 | 7 | B | 0.408, 0.0725, 0.102, 0.0125 | 0.909, 0.132, 0.162, 0.0187 |
| 4 | 7 | C | 0.0308, 0.0151, 0.0168, 0.00494 | 0.207, 0.0286, 0.0614, 0.00804 |
| 8 | 14 | A | 8.44, 3.45, 2.87, 1.03 | 54.5, 39.1, 79.8, 35.1 |
| 8 | 14 | B | 0.545, 0.0958, 0.139, 0.0159 | 1.05, 0.168, 0.269, 0.0285 |
| 8 | 14 | C | 0.0310, 0.0153, 0.0164, 0.00478 | 0.154, 0.0271, 0.0650, 0.00824 |
| 16 | 27 | A | 8.83, 3.67, 3.28, 0.896 | 78.5, 40.6, 75.1, 31.0 |
| 16 | 27 | B | 0.881, 0.143, 0.192, 0.0206 | 1.91, 0.270, 0.356, 0.0372 |
| 16 | 27 | C | 0.0311, 0.0151, 0.0167, 0.00443 | 0.143, 0.0272, 0.0723, 0.00786 |
| 16 | 64 | A | 48.2, 21.5, 18.9, 6.47 | 342, 234, 516, 214 |
| 16 | 64 | B | 0.337, 0.0549, 0.114, 0.0116 | 0.742, 0.111, 0.205, 0.0226 |
| 16 | 64 | C | 0.0355, 0.0151, 0.0197, 0.00448 | 0.171, 0.0313, 0.0903, 0.0123 |

| $s$ | $m$ | C total at $t=1$ | C total at $t=4$ | C total at $t=16$ |
| ---: | ---: | --- | --- | --- |
| 1 | 2 | 0.286, 0.0282, 0.242, 0.0254 | 1.05, 0.0854, 0.921, 0.0879 | 4.22, 0.249, 3.62, 0.242 |
| 4 | 7 | 0.172, 0.0232, 0.0777, 0.00915 | 0.176, 0.0285, 0.172, 0.0166 | 0.457, 0.0595, 0.474, 0.0477 |
| 8 | 14 | 0.436, 0.0338, 0.204, 0.0144 | 0.222, 0.0303, 0.153, 0.0168 | 0.393, 0.0541, 0.408, 0.0436 |
| 16 | 27 | 1.67, 0.128, 0.934, 0.0334 | 0.936, 0.0680, 0.504, 0.0240 | 0.425, 0.0579, 0.422, 0.0430 |
| 16 | 64 | 1.67, 0.128, 0.934, 0.0334 | 0.936, 0.0685, 0.504, 0.0250 | 0.467, 0.0693, 0.472, 0.0516 |

B and C passed all three checkpoint tiers in these CPU simulations.
The relaxed, standard and strict bands are each a factor of ten
apart, with max/RMS limits of $10^{-2}/10^{-3}$,
$10^{-3}/10^{-4}$ and $10^{-4}/10^{-5}$ respectively. A passed strict
at $s=1,4$, standard at $s=8,16$ with the Phase 1A stage choices,
and only relaxed at $s=16,m=64$. Changing C's $m$ from 27 to 64 at
the same $h$ barely changed the temporal error and increased
rounding only slightly in these fields. B's rounding actually
decreased. Stage count alone was a poor predictor of accuracy.

At $h=0.5$, use $m=5,10,19$ for $s=4,8,16$. At $t=16$, C's A-field
RMS total was $3.25,3.26,3.41\times10^{-8}$ respectively, with FP64
temporal RMS $1.41,1.24,1.28\times10^{-8}$. For $s=16,h=0.25,m=14$,
C and FP64 had A RMS $2.95\times10^{-8}$ and $8.83\times10^{-9}$ at
$t=4$. At $h=0.15625,m=10$, $h\rho_D/L_m=0.9886$. The corresponding
errors at $t=4$ were $3.83\times10^{-8}$ and $1.16\times10^{-9}$.
Further lowering truncation error on developed fields can expose
accumulated FP32 error. At $256^2,s=1$, reducing $h$ from 1 to 0.25
at $m=2$ increased C's A-field rounding RMS at $t=16$ from
$2.18\times10^{-8}$ to $9.00\times10^{-8}$, while total RMS fell
from $2.57\times10^{-7}$ to $9.12\times10^{-8}$.

The 4K scale-16 field also passed strict at nominal $(h,m)=(4,53)$
and $(6.5,64)$ with B and C. The largest $h\rho_D/L_m$ values were
0.8930 and 0.9950. The latter schedule took steps $(1,3,6.5,5.5)$.
At $t=16$ for that schedule, C's A max/RMS and B max/RMS
total errors were $(1.11\times10^{-5},1.42\times10^{-6})$ and
$(1.34\times10^{-5},1.36\times10^{-6})$. FP64 RKC2's corresponding
values were $(1.10\times10^{-5},1.41\times10^{-6})$ and
$(1.34\times10^{-5},1.36\times10^{-6})$. This is a diffusion-limit
probe on one developed state. The model's coupled stability and
accuracy under arbitrary starts require separate qualification.

At $s=16,h=1,m=27$, B with the classical RHS bracket instead of
$K_jF_0+H_j\Delta F$ had A rounding RMS of $2.13\times10^{-7}$
at $t=4$, the same to three digits. FMA or entirely FP32 coefficient
generation made little difference to B or C's RMS on that schedule.
For C at $m=64$, FMA also left final A rounding RMS nearly unchanged
($3.1290\times10^{-8}$ separate, $3.1296\times10^{-8}$ fused).
Use the specified grouping as the numerical baseline. FMA is a
hardware-validation variable, with gains and losses in individual
scalar cases and little measured trajectory effect here.

### Sharp transients and usable stage counts

On the $128^2$ periodic grid, use zero-based $x,y$ and
$p=(-1)^{x+y}$. Inside $|x-64|<s,|y-64|<s$ set
$(A,B)=(0.5+p/2048,0.25+p/64)$. Outside set $(A,B)=(1-1/1024+p/2048,0)$.
Compare with standalone FP64 classical RK4 using $1/(8s^2)$ and
confirm by comparison with $1/(4s^2)$ at $t=1,4$ where reached.
At $t=1$ and $s=16$ their difference was below $4.4\times10^{-12}$
max and $1.2\times10^{-12}$ RMS in both fields. At $s=1$ the
largest refinement difference was $1.43\times10^{-5}$ in A,
well below the defects being compared.

At $t=1$ with $h=1,m=2,7,14,27$ at the four scales, the FP64 RKC2
A max errors were $0.0977,0.230,0.236,0.243$. At $s=16,h=1,m=27$,
the FP64 A max/RMS was $0.243/0.0404$, and B was $0.131/0.0172$.
C's difference from the identical FP64 RKC2 was
$3.04\times10^{-7}/3.97\times10^{-8}$ for A and
$8.91\times10^{-8}/1.49\times10^{-8}$ for B. At $m=64$ the
large total defect persisted. With $m=27$ the largest intermediate
A concentration was 1.0832 in both precisions. A smaller nominal
$h=0.15625,m=10$ gave A max/RMS $0.0475/0.00658$ at $t=1$,
failing relaxed. The same schedule stayed far within strict on the
developed field. At $h=1/64,m=4$, FP64 A max/RMS at $t=1$ fell to
$0.00334/0.000329$ and passed relaxed on the sharp seed. At $h=1/256,m=2$
the FP64 A result was $4.54\times10^{-7}/1.25\times10^{-7}$, and the
FP32 C result was $5.30\times10^{-6}/2.33\times10^{-6}$, both
passing strict at that checkpoint. At this small step B had lower
A rounding error than C despite larger first-step error. A much
smaller step reduced underdamping at the cost of more FP32 endpoint
roundings. These seed results assess an early transient only.

Select the smallest degree that meets the intended stability margin
at a timestep justified by temporal accuracy. Extra stages at fixed
$h$ change the placement of weakly damped modes and can do little
for an underresolved transient. Defer an algorithmic cap. The
increment formulations had usable roundoff through 64 stages on
the tested developed trajectories. The near-endpoint scalar tests
and sharp transients support retaining a stability margin and
checking temporal accuracy independently. Treat degrees 2–64 as
the initial validation range. To decide whether a cap is useful,
sweep the minimal and increased degrees around $m=27$–64 on GPU at
matched physical horizons. Include steps moving stiff modes through
a crest and toward the left endpoint, with smooth fields, sharp
seeds and one-ULP seeded perturbations. Track both per-field errors
against the matched FP64 RKC2 schedule and checkpoint error against
RK4, plus stage extrema and nonfinite states. Compare to all three
tier budgets. The CPU data give no cutoff for other devices,
larger degrees or longer horizons.

### Endpoint estimate and implementation handoff

The classical local estimate in [1, §3.1] and [2, `RKClow`] is
$E=-0.8(Y_m-Y_0)+0.4h(F_0+F_m)$. Use the retained $d_m$ for its first
term in Phase 1C experiments. Subtracting nearby FP32 endpoints can
be exact for the stored values while losing the rounding of
$Y_0+d_m$ that preceded the subtraction. The retained increment
avoids that loss. The two terms in $E$ each have scale $hF_0$
near a smooth trajectory, and cancel through second order in exact
arithmetic. Their finite-precision errors do not cancel in general.
On a linear mode the exact-arithmetic estimate divided by the
initial amplitude is
$-0.8(R_m(z)-1)+0.4z(1+R_m(z))$. This can be large at stiff crests,
where the endpoint slope remains large and the concentration
change is small.

For $y'=-y/8$, $y_0=1,m=27$, with $h=1/16$ the FP64 estimator was
$-5.6824\times10^{-8}$. C gave $-4.750\times10^{-8}$ from the stored
endpoints and $-5.681\times10^{-8}$ from the retained increment
with the same rounded endpoint RHS. At $h=1/64$ FP64 gave
$-8.89\times10^{-10}$ and the retained version
$-2.21\times10^{-9}$. At $h=2^{-22}$ the accepted value was
exactly 1 even though $d_m=-2.9802\times10^{-8}$. The stored
endpoint estimate was $-2.3842\times10^{-8}$ and the retained
one was $-3.55\times10^{-15}$. A small retained-increment estimate
can accompany a stalled accepted state. Evaluating the endpoint
slope via $2F_0+\Delta F(d_m)$ in the estimator matched the retained
version in these scalar cases. This supplement can preserve
sub-ULP changes in the slope on fields, but describes the
unrounded stage. Phase 1C should measure the estimator with
$F_m=F(\mathrm{FP32}(Y_0+d_m))$ as the committed-endpoint baseline
and compare the direct difference variant on actual fields.
Measure noise near steady states and on stiff seeds, including
endpoints that fail to advance. Reusing an endpoint slope in the
next step requires a slope consistent with the stored base state.
Tolerance calibration and the step policy remain Phase 1C work.

For the initial fixed-step implementation use this operation order
as a baseline. The centered stencil has the shader's neighbor
order and periodic boundaries. Each scalar coefficient is
computed in FP64 before its one conversion to FP32.

```text
L(X, cell):
    C = X[cell]
    axial    = ((N-C)  + (W-C))  + ((E-C)  + (S-C))
    diagonal = ((NW-C) + (NE-C)) + ((SW-C) + (SE-C))
    return 0.2f * axial + 0.05f * diagonal

step(Y0, h, m):
    w0, w1, b, T = phase_1a_coefficients_in_fp64(m, epsilon = 2/13)
    H1 = fp32(h * (b[1] * w1))
    for j = 2 through m:
        mu[j] = fp32(2 * w0 * b[j] / b[j-1])
        nu[j] = fp32(-b[j] / b[j-2])
        H64 = h * (2 * w1 * b[j] / b[j-1])
        H[j] = fp32(H64)
        K[j] = fp32(H64 * (b[j-1] * T[j-1]))

    for each cell:
        A, B = Y0[cell]
        Q = (A * B) * B
        F0[cell] = ((D_A * L(Y0.A, cell) - Q) + f * (1 - A),
                    (D_B * L(Y0.B, cell) + Q) - (f + k) * B)
    prev2 = 0
    prev = H1 * F0
    for j = 2 through m:
        for each cell:
            A, B = Y0[cell]
            alpha, beta = prev[cell]
            B_stage = B + beta
            dQ = (alpha * B_stage) * B_stage + (A * beta) * (2 * B + beta)
            delta_rhs = ((D_A * L(prev.A, cell) - dQ) - f * alpha,
                         (D_B * L(prev.B, cell) + dQ) - (f + k) * beta)
            base_term = mu[j] * prev[cell] + nu[j] * prev2[cell]
            next[cell] = (base_term + K[j] * F0[cell]) + H[j] * delta_rhs
        prev2, prev = prev, next
    return Y0 + prev
```

Here `prev2` is the mathematical zero field at stage 2. Each step
requires $Y_0$, one cached $F_0$, two rolling increment vectors,
and a destination while the stencil source remains readable.
The accepted state is reconstructed once per step. C reads the
base concentrations at the center and the nine increment samples
in later stages. B either reads base and increment neighborhoods
or separately forms a reconstructed field. C's local reaction
difference adds a few operations but needs no additional field
beyond those needed by B. The fallback is B with the centered
stencil and the classical $H_j(F_{j-1}-a_{j-1}F_0)$ bracket.
Use the full ordinary RHS on the reconstructed stage, preserving
the direct increment storage and final reconstruction. Field FP64
has no demonstrated need here.

For Phase 1D, verify representative dispatches and readback against
the CPU experiment. Desktop GLSL 4.60 §4.9 permits reassociation
and contraction in ordinary expressions. A local `precise` result
constrains contributing operations within its function.
GLSL permits implementation-dependent `fma` precision, rounding
and handling of subnormals. The x86 `std::fma` probe specifically
used one rounding. Check shader lowering on each target driver and
verify that the neighbor differences survive optimization. Compare
ordinary, `precise` and explicitly fused arithmetic on stationary,
smooth and high-frequency inputs and on the benchmark checkpoints.
Measure actual GPU traffic and completed work before choosing
between C and B based on cost. The experiment used no GPU shader,
GPU timing or new benchmark qualification. [9]

- [9] Khronos Group, *The OpenGL Shading Language*, 4.60.8,
  §§4.7.1, 4.9 and 8.3.
  [Specification](https://registry.khronos.org/OpenGL/specs/gl/GLSLangSpec.4.60.pdf)

## Phase 1C · adaptive integration

Use formulation C, the difference stencil and one rounded candidate
reconstruction per attempt. Control temporal error with the retained
increment and a full RHS at the rounded endpoint. Add a pointwise
guard to per-field weighted RMS and a local correction for cancellation
between the two third-order Gray–Scott error terms. Start with a
proportional timestep controller and the smallest degree in 2–64
meeting the real-axis margin. Use an additional reaction-based step cap
for imaginary modes. These choices qualify the CPU prototype on the
frozen suite and improve startup on seeds. Device arithmetic, coupled
stability outside the tested cases, and the cost of reductions and
synchronization remain open.

### Original RKC controller

The paper's §§3.1–3.5 and Netlib's `RKClow` are the sources for the
baseline [1] [2]. The paper approximates the two third-order defect
coefficients by a common limiting value and uses a third-derivative
estimate proportional to the difference between the trapezoidal
increment and the RKC increment. The following details refer to Netlib.

- Start from the smaller of the available horizon and $1/\widehat\rho$,
  subject to a time-resolution floor. With probe $p$, estimate the
  scaled curvature by $e_p=p\|F(t+p,y+pF_0)-F_0\|_w$. Start at
  $0.1p/\sqrt{e_p}$, clipped to the interval and the minimum step.
  This is a conservative estimate based on the leading $O(h^2)$
  Euler defect. The extra RHS evaluation is setup work.
- The error test uses one RMS over all components, weighted by
  $\mathrm{atol}_i+\mathrm{rtol}\max(|y_i|,|y_{m,i}|)$.
  Absolute tolerance can be scalar or componentwise. The paper
  describes endpoint-only scaling. Netlib requires a nonzero weight
  and bounds relative tolerance using its binary64 spacing.
- Accept for $e\le1$ and retain the endpoint RHS. On rejection,
  retain the old state and slope and retry with $0.8h/e^{1/3}$.
  After the first accepted step use the same cubic prediction.
  With history, multiply that prediction by
  $(h/h_{\rm old})(e_{\rm old}/e)^{1/3}$. The multiplier on acceptance
  is bounded to $[0.1,10]$. The history term extrapolates a changing
  local error coefficient and assumes cubic scaling over adjacent
  steps. Abrupt degree changes, clipped steps and estimator noise
  weaken that assumption. The paper's $\mathrm{tol}^{2/3}$ global
  error scaling describes an asymptotic accuracy-limited regime.
- The code attempts the boundary step when it is within $1.1h$,
  including a possible 10% increase. It then selects
  $1+\lfloor\sqrt{1+1.54h\widehat\rho}\rfloor$ stages and shortens
  $h$ if the degree cap binds. Netlib bounds the degree using the
  within-step roundoff heuristic from Phase 1A and fails on a
  rejected step below its $10\,\mathrm{uround}$ time-resolution floor.
  That degree heuristic predates formulation C and supplies no
  Primordia FP32 accuracy criterion.
- The radius must bound the stiff eigenvalues and assumes a spectrum
  close to the negative real axis. The original nonlinear power
  iteration warms up from its saved vector, inflates its estimate
  by 20%, and normally refreshes every 25 accepted steps or when
  rejecting with a stale bound. A supplied bound is called for each
  new accepted base, with an option to reuse a constant Jacobian
  estimate. Endpoint slope reuse reduces the cost of each attempt
  from $m+1$ to $m$ RHS evaluations after startup.

Trompert and Verwer [10, §§6–7] found the original estimator satisfactory
on fixed grids and oversensitive to stiff transients injected by regridding.
Their cheaper slope indicator deliberately gave up some sensitivity to
emerging instabilities. Primordia's sharp input can excite the same kind
of high frequencies, where rapid detection is valuable. ROCK2 extends
the stability interval with a different polynomial and finishing scheme.
The IRKC solver treats stiff reaction implicitly for a class with
negative-real reaction spectra. Neither supplies a reason to replace
the present recurrence or radius policy for the cases tested here.
[5, §§5–6] [11]

### Endpoint estimator and normalization

Let $Z=\operatorname{fp32}(Y_0+d_m)$, $q=(Z-Y_0)-d_m$ and
$F_m=F(Z)$, with differences in sufficient precision for a diagnostic
of the stored operands. Three variants are identical in exact
arithmetic.

| Variant | Estimate | Finite-precision interpretation |
| --- | --- | --- |
| Full endpoint RHS | $-0.8d_m+0.4h(F_0+F(Z))$ | Retains the numerical increment and samples the slope at the actual stored candidate. The slope term includes $0.4h\,Jq$ to leading order. Reuse $F(Z)$ on acceptance. |
| Direct difference | $-0.8d_m+0.4h(2F_0+\Delta F(d_m))$ | Estimates the defect of the unrounded candidate, subject to base RHS, coefficient and recurrence rounding. Evaluate $F(Z)$ separately to cache a consistent slope. |
| Stored difference | $-0.8(Z-Y_0)+0.4h(F_0+F(Z))$ | Adds $-0.8q$ to the full endpoint estimate. It sees some effects of committing $Z$, while its cancellation is contaminated by endpoint quantization. |

None measures the whole defect of the rounded candidate. In particular
the full endpoint estimate can vanish on a sub-ULP update while $q$
accounts for nearly the entire local error. Keep the full endpoint
variant and measure $q$ separately as a resolution diagnostic. Never
cache the RHS of the algebraic unrounded candidate.

For a smooth autonomous system write $U=J(JF_0)$, $V=F''[F_0,F_0]$
and let $r_3,r_{32}$ be the coefficients of $h^3 U,h^3 V$ in
formulation C in exact arithmetic. The exact-minus-numerical local
defect is $h^3[(1/6-r_3)U+(1/6-r_{32})V]+O(h^4)$.
The classical estimate is
$h^3[(0.2-0.8r_3)U+(0.2-0.8r_{32})V]+O(h^4)$.
This explains both cubic scaling and possible cancellation in
different proportions from the actual error. At $m=2$,
$r_3=0$ and $r_{32}=1/(16w_0)$. For any $m$ the four coefficients
of $(hF_0,h^2 JF_0,h^3U,h^3V)$ can be propagated through the
Phase 1B recurrence. Start at $(0,0,0,0)$ for stage 0 and
$(b_1w_1,0,0,0)$ for stage 1. At stage $j$ apply the same
$\mu_j,\nu_j$ to each coefficient and add
$(K_j,H_j c_{j-1},H_j u_{j-1},H_j c_{j-1}^2/2)$ using $h=1$,
where $c,u$ are the first two coefficients. Compute once per degree.

A cheap companion to the classical estimate is

$$
E_c=E + h^3 \frac{r_3-r_{32}}{15(1/6-r_3)} V,\qquad
V=(-Q'',Q''),\quad Q''=2A F_{0,B}^2+4B F_{0,A}F_{0,B}.
$$

The leading term of $E_c$ is the leading defect times
$(0.2-0.8r_3)/(1/6-r_3)$. The diffusion stencil is linear and contributes
nothing to $V$. Evaluate $\max(|E|,|E_c|)$ componentwise so the original
stiff-mode sensor remains in the acceptance test. This correction
costs local arithmetic in the existing reduction. At finite $h$ it
still admits underestimates. Use the double-half-step comparator for
diagnostics when qualifying unusual trajectories, with an independent
reference to verify its prediction. A shared faulty stability polynomial
on the two halves can also spoil extrapolation in the stiff regime.

Use $w_X=\mathrm{atol}_X+\mathrm{rtol}\max(|X_0|,|X_m|)$ for
$X=A,B$ and $e_X=\max(|E_X|,|E_{c,X}|)/w_X$. Reduce
$R_X=\sqrt{\sum_i e_{X,i}^2/N}$ and $M_X=\max_i e_{X,i}$, then set
$e=\max(R_A,R_B,M_A/4,M_B/4)$. A shared positive absolute tolerance
and shared relative tolerance suffice for the initial settings.
The separate RMS values make a one-species error visible. The
pointwise allowance of four bounds diluted peaks while keeping the
controller less sensitive than max-only. For a localized error of
equal size in $n$ cells, its RMS contribution scales as $\sqrt{n/N}$.
Per-cell tolerance is scale-dependent and this is a bound on an error
indicator. The checkpoint tiers independently use per-field
unnormalized max and RMS of global trajectory error.

### Evidence and reproducibility

Standalone C++20 kernels used GCC 14.2, `-O3 -march=native
-fno-fast-math -ffp-contract=off`, periodic halos, FP32 round-to-nearest
and disabled FTZ/DAZ on x86. Repeat with the Phase 1B arithmetic and FP64
scalar coefficients, then round the packs once. Initial and stage fields
were FP32. The final policy used a separate-product FP32 endpoint bracket
and FP64 scalar diagnostics and reductions. Reference solves used a
separate FP64 classical RK4 routine on the same semidiscrete model
with the FP32 input state and rate bits promoted exactly. For local
experiments restart both methods at those same bits, with
$n=\max(16,\lceil8h(\rho_D+g)\rceil)$ and $2n$ RK4 substeps across
the attempted interval. For small-grid trajectory comparisons restart
RK4 at the original state and use
$\lceil8t\max(1,\rho_D+g_0)\rceil$ and twice as many substeps to each
checkpoint. Report the finer result and use coarse/fine agreement
to judge resolvable digits. Full-field one-step tests from the frozen
input at $h=1$ used the independently converged first checkpoint of
the unchanged RK4 cache. Qualifying whole trajectories used the same
three cached checkpoints as Euler. All six cache pairs passed payload
length, SHA-256 and initial-to-reference linkage checks.

**Local errors.** On real scalar decays evaluate $R_m(z)$,
$\exp(z)$ and $E=-0.8(R_m-1)+0.4z(1+R_m)$ per unit mode.
On 100,001 samples from $-0.9L_m$ to $-0.01$ for
$m=2,3,4,8,16,32,64$, the magnitude ratio $|E|/|R_m-e^z|$
ranged from 1.20 to about 3,750. This is a sample of linear real
modes. A stiff mode left almost intact at a positive crest yields
an estimate of order $|z|$ times its amplitude, even if its actual
error is of order its amplitude. Phase 1A's odd-degree extension to
$R_m=-1$ is especially unattractive for estimation because it cancels
the two endpoint slopes there. Negative-real stability supplies
neither accurate high-frequency damping nor a nonlinear error bound.

The table uses the larger absolute max over A and B. The scale-16 sharp
case uses the Phase 1B seed on $64^2$. The aged case initializes the
same sharp seed on $32^2$, evolves to $t=1$ by FP64 RK4 with
$\lceil4\rho_D\rceil$ steps, casts the state once, and independently
restarts each method.

| Same-state one-step experiment | $h,m$ | Actual FP32 defect | Full endpoint | Direct difference | Stored difference |
| --- | --- | ---: | ---: | ---: | ---: |
| 256² frozen | $1,3$ | 7.04e-8 | 9.04e-8 | 8.94e-8 | 1.07e-7 |
| 4K frozen, $s=1$ | $1,3$ | 2.23e-7 | 3.25e-7 | 3.23e-7 | 3.31e-7 |
| 4K frozen, $s=4$ | $1,7$ | 1.72e-7 | 1.51e-6 | 1.34e-6 | 1.53e-6 |
| 4K frozen, $s=8$ | $1,14$ | 4.36e-7 | 5.98e-6 | 5.24e-6 | 6.00e-6 |
| 4K frozen, $s=16$ | $1,27$ | 1.67e-6 | 2.21e-5 | 2.17e-5 | 2.22e-5 |
| 256² frozen, very small step | $2^{-12},2$ | 2.98e-8 | 5.65e-12 | 3.59e-14 | 2.38e-8 |
| Sharp, $s=16$ | $1/2048,2$ | 9.89e-5 | 1.23e-4 | 1.23e-4 | 1.23e-4 |
| Sharp, $s=16$ | $1,27$ | 0.241 | 46.8 | 46.8 | 46.8 |
| Aged sharp, $s=16$ | $0.2,13$ | 3.20e-5 | 6.58e-5 | 6.52e-5 | 6.58e-5 |
| Near-equilibrium homogeneous, $s=1$ | $0.5,2$ | 5.39e-10 | 1.91e-11 | 3.17e-14 | 7.45e-10 |
| Reaction-only cancellation below | $0.25,2$ | 5.14e-5 | 4.47e-8 | 4.47e-8 | 5.22e-8 |

At $h=2^{-12}$ on 256², FP64 truncation was at reference roundoff
($\lesssim2\times10^{-15}$) and the precommit FP32 defect was
$2.2\times10^{-12}$. At $h=1$ on 4K $s=16$, the full endpoint
A RMS estimate was $4.35\times10^{-6}$ versus $4.01\times10^{-6}$
with the direct difference. FP64 RKC2 predicted essentially the
latter and had an actual RMS defect $1.28\times10^{-7}$. Removing
the rounding contribution therefore does little for decisions
dominated by stiff temporal error. At the homogeneous $(1,0)$
equilibrium, all three estimates and the actual defect were zero.
For the nearby nontrivial state use the Phase 1B initialization.
Its nonzero FP32 slope and several sub-ULP proposals left the
whole state unchanged.

**A nonlinear miss and the correction.** Scan 201 evenly spaced
values of $A\in[0.05,1.05]$ and $B\in[0.001,1.25]$ with diffusion
zero, $(f,k)=(0.0545,0.062),(0.04,0.055),(0,0)$,
$h=0.25,1,2,4$ and $m=2,4,8$. Compare to RK4 with 128 and 256
substeps and consider trials satisfying the real margin and the
imaginary cap. Some nonlinear defects were substantially
underestimated, including with ordinary nonzero feed and kill.
The most instructive small-degree cancellation starts at the FP32
values of $(0.765,0.6255)$ with $f=k=D_A=D_B=0$. At $h=0.25,m=2$
the corrected indicator is $3.27\times10^{-5}$ versus
$5.14\times10^{-5}$ actual defect and $4.47\times10^{-8}$ classical
estimate. The 16/32-substep reference difference is $1.18\times10^{-11}$.
Two FP64 half steps missed by $9.32\times10^{-6}$, making
$4/3$ times the full-to-half difference about $5.61\times10^{-5}$.
With a forced initial proposal of 0.25 and
$(\mathrm{atol},\mathrm{rtol})=(10^{-6},10^{-5})$, the classical
controller accepted with $e=0.00555$. The correction gave $e=4.06$,
rejected twice, then accepted $h=0.09083$. At $h=0.125$ the
corrected estimate was $1.02\times10^{-5}$ for a
$9.94\times10^{-6}$ defect. Use the correction without a cutoff
based on global diffusion stiffness. Such a cutoff would remove
protection from a spatially smooth reaction mode on a fine grid.
Finite-step higher-order cancellation remains possible.

**Localized error.** A single cell at $(A,B)=(0.5,0.25)$ on
background $(1,0)$ at $s=1$ was tested at $h=0.5,m=2$ on 128²
and 4K. The peak normalized estimate was 264.1 on both grids.
A RMS fell from 2.333 to 0.1037, exactly the area dilution to
rounding. The same local trial on 128² missed by 0.01448 max A
against refined RK4 (reference difference $2.8\times10^{-9}$).
On 4K, RMS-only would accept the trial and the pointwise guard
rejects by a factor of 66. This compares an actual 4K reduction
with the resolved small-grid error at the identical isolated seed.
Over $[0,4]$ on 128² with this spot, shared $(10^{-5},10^{-4})$
gave worst checkpoint max errors of $3.71\times10^{-3}$,
$4.72\times10^{-4}$ and $2.00\times10^{-4}$ with per-field RMS,
RMS plus max/4 and pure max respectively. The corresponding counts
were 26, 56 and 80 RHS equivalents with the growth-2 baseline.
Combining both fields into one RMS diluted a one-field defect and
gave $3.42\times10^{-3}$ on this case with 26 RHS. Reducing B's
absolute tolerance alone to $10^{-6}$ improved the scale-16 sharp
max from $1.05\times10^{-4}$ to $5.68\times10^{-5}$ on 64² at
the cost of 463 instead of 390 RHS. Shared tolerances and the
pointwise guard are a reasonable first setting. Keep distinct
per-field statistics to see when B would justify separate scaling.

### Stability and controller decisions

On the accepted state reduce $g^2=\max_i\|G_i\|_F^2$ with
the Phase 1A reaction block and
$\omega=\tfrac12\max_i|B_i^2+2A_iB_i|$. The Frobenius norm
bounds the reaction operator's 2-norm, giving
$\rho\le\rho_D+g$ for the frozen linearization. The skew-part norm
bounds $|\Im\lambda|$ independently. Both use the actual current
fields and can be updated with an endpoint reduction. The exact
$\rho_D$ comes from the least periodic cosine in each dimension and
the larger diffusion coefficient. On even grids it is
$1.6\max(D_A,D_B)$. Using a full row norm instead would give
$2\max(D_A,D_B)$ for diffusion alone. On the frozen snapshots the
reaction correction is material at $s=1$ and small at $s\ge4$.
Refreshing each step, every eight steps or only at initialization
gave the same RHS counts on 256² $s=1$ and 4K $s=16$ with the
middle test tolerances. The accepted-field bound is nearly constant
there. Sharp and reaction-only starts move substantially. Keep
the fresh reductions and reuse their values for retries from the
same state. A stale field bound or a fixed unit-box bound is
inappropriate for the broad configuration range.

Use the smallest $m$ with $h(\rho_D+g)\le0.9L_m$ and cap
$h$ at $0.9L_{64}/(\rho_D+g)$. Tabulate $L_m=2w_0/w_1$ in
FP64. Prefer this to exploiting the odd-degree interval beyond
$L_m$ or using the large-$m$ approximation at small degrees.
Margins 0.8, 0.9 and 1.0 used 408, 390 and 375 RHS on the 64²
scale-16 sharp control with the growth-2 baseline. Max errors were
$1.05,1.05,1.10\times10^{-4}$. At $h=1$ on the early scale-16
sharp seed, raising $m=27$ to 64 increased the actual local error
from 0.241 to 0.244 in the sampled grid. Adding four stages at every
step cost 666 versus 390 RHS on the 64² scale-16 seed for
essentially the same error. Degree changes alter stiff-mode damping
and can affect step predictions. Increasing degree mainly buys real
stability rather than tighter error control. Treat 64 as the cap of
the tested range.

Also limit $h\omega\le1$ as an inexpensive reaction time-scale
restriction. It is provisional. A sampled rectangle
$-0.9L_m\le\Re z\le0$, $0\le\Im z\le1$ contained gains above
1 for every tested $m=2,3,4,8,16,32,64$, with peak excesses about
0.118 at $m=2$ and 0.251 at $m=3$. Even widths below 0.5 do not
remove instability close to the imaginary axis. For the Phase 1A
decaying pair $-10^{-8}\pm0.0300791i$, the numerical gain at
$h=4,m=4$ is $1+1.01\times10^{-5}$ and at $m=64$ it is still
$1+7.27\times10^{-6}$. At $h=1,m=4$ the excess is
$2.95\times10^{-8}$. Smaller $h$ reduces artificial growth by
orders of magnitude, although decay arbitrarily close to zero
precludes a uniform absolute stability guarantee. A physical
growing mode should grow. Its presence alone is no rejection test.

A 32² reaction-only control with $f=0.055,k=0.062$, centered at
$(0.46669698,0.25069800)$ with A and B perturbed by orthogonal
periodic sinusoids of amplitude 0.001, has a stable equilibrium
pair $-0.00042474\pm0.03030197i$. At $t\le64$, caps $h\omega\le1$
and $\le0.5$ used 37 and 48 RHS, with max/RMS
$3.70\times10^{-5}/1.47\times10^{-5}$ and
$1.68\times10^{-5}/6.39\times10^{-6}$. A different
near-Hopf control at $f=0.0544,k=0.062$ started about
$(0.468889,0.248460)$ with those perturbations. Removing the cap
with loose tolerances allowed steps up to 24 and gave
$1.36\times10^{-4}$ max error instead of $3.55\times10^{-5}$
for the cap near 6.7. The cap reduced growth and phase defects in
these tests. A tighter cap can needlessly restrict real reaction
modes. At $s=f=k=0$ with a single central high-B seed
($(0.92,1.2)$ inside, $(0.8,0.18)$ outside), the cap of 1 used
567 RHS through $t=64$ (221 accepted, 3 rejected, degrees 2–3)
and the cap of 0.5 used 676. Max errors were $1.46\times10^{-4}$
and $1.24\times10^{-4}$. With the cap of 1, $g$ reached 3.74 and
the largest stage and endpoint B were both 2.12. Diagonal
balancing gives a second imaginary bound
$\sqrt{\max_i|2A_iB_i|\,\max_i B_i^2}$ by rescaling the two
fields to equal off-diagonal bounds. Using the smaller of the
two bounds reduced the high-B case to 318 RHS at similar error
but increased error on the stable equilibrium control to
$4.93\times10^{-5}$ max. Keep the simpler single skew bound for
initial GPU validation. The cap, analytic real margin, and error
test are complementary heuristics for the coupled system. None
controls a nonlinear step or nonnormal transient in isolation.
A spectral-radius iteration would still miss the needed imaginary
placement information.

Use the Netlib curvature probe with formulation C's direct
difference. It avoids noise from constructing a rounded Euler
probe endpoint. A $1/\rho$ start with no probe gave one early
rejection on each 64² sharp scale test but slightly fewer total
RHS, and more work on the 4K scale-16 developed control. Keep the
one-evaluation probe for predictable first attempts. For a successful
step propose $0.8h/e^{1/3}$ with a multiplier in $[0.1,4]$.
Compare checkpoint shortening on the same terms across controllers.
With the same growth limit of 10, history and proportional control
gave the same work on the four sharp seeds and the 256² and 4K
scale-1 and scale-16 samples. With limit 4, proportional control
used 52 versus 50 RHS at $s=1$ and 366 versus 364 at $s=16$ on
the sharp seeds. On the 4K scale-16 frozen field it used 297
versus 325 with growth 2, while growth 10 also used 297.
Use 4 initially, keeping the proportional controller. A clean
comparison with more varied rejection-heavy trajectories belongs
in GPU validation. Reject $e>1$, shrink by $\max(0.1,0.8/e^{1/3})$,
and prevent growth on the first accepted retry. Nonfinite attempts
shrink by a factor of 1/4. Twelve consecutive rejected attempts
at one base are a provisional maximum.

### Frozen-suite qualification and work

Initial tolerance profiles use shared $(\mathrm{atol},\mathrm{rtol})$
of $(10^{-3},10^{-2})$, $(10^{-4},10^{-3})$ and
$(10^{-5},10^{-4})$. The last is a reasonable initial application
setting for testing, including fresh seeds. Expose a single accuracy
preference mapped to a pair, with separate internal A/B absolute
tolerances available for research. Each of the three profiles met
each of the three existing tiers on all six workloads at $t=1,4,16$.
No workload-specific calibration was required to meet the tiers in
this experiment. Across all profiles the largest max error was
$4.49\times10^{-5}$ and the largest RMS was $9.96\times10^{-7}$.
The tightest profile is unnecessary solely to meet the frozen
strict tier. On these trajectories the skew cap, the degree cap or
a time boundary can bind before the error test. This explains both
the surplus accuracy and the nonmonotonic work and checkpoint errors.
Tighter experiments at $(10^{-6},10^{-5})$ and $(10^{-7},10^{-6})$
with the earlier growth-2 controller showed smaller errors in many
cases, typically at higher work. They were unnecessary for tier
qualification and do not establish a usable lower tolerance floor.

| Frozen workload | Accepted steps / RHS, loose | Middle | Tight | Tight worst max / RMS |
| --- | ---: | ---: | ---: | ---: |
| 256² $s=1$ | 5 / 21 | 7 / 24 | 6 / 22 | 8.25e-6 / 9.95e-7 |
| 1024² $s=1$ | 5 / 21 | 7 / 24 | 8 / 26 | 1.69e-5 / 8.90e-7 |
| 4K $s=1$ | 5 / 21 | 7 / 24 | 8 / 26 | 4.14e-5 / 8.92e-7 |
| 4K $s=4$ | 5 / 62 | 7 / 71 | 8 / 74 | 6.10e-6 / 6.15e-7 |
| 4K $s=8$ | 7 / 137 | 6 / 126 | 8 / 138 | 5.53e-6 / 6.14e-7 |
| 4K $s=16$ | 8 / 265 | 8 / 271 | 10 / 297 | 4.00e-6 / 4.44e-7 |

No frozen qualification attempts were rejected. Compare each
field separately, at every checkpoint, to the repository's
$10^{-2}/10^{-3}$, $10^{-3}/10^{-4}$ and $10^{-4}/10^{-5}$
max/RMS bands. Summary errors maximize each metric independently
over fields and checkpoints. This is empirical qualification of the
controller and the frozen horizons on this arithmetic. It establishes
no global error guarantee for other starts, drivers or longer runs.

One integrator attempt with cached $F_0$ costs $m-1$ direct
differences and one full endpoint RHS, plus the pointwise stage 1,
candidate reconstruction and error/bound reduction. The adaptive
total is $2+\sum_{\rm attempts}m$ in these runs, including one
initial RHS and one startup difference. Count the work of rejected
attempts, and count a direct RHS difference as one RHS equivalent.
The direct endpoint estimator comparator adds another difference
per attempt if it also computes the cacheable endpoint RHS.
A standalone fixed schedule can omit the final endpoint RHS and
use $\sum m$ equivalents, the same count as evaluating a fresh
$F_0$ before each step without an endpoint evaluation. The temporary
fixed runs computed the extra final RHS for diagnostics.

The next table uses the tight adaptive profile. Euler counts are the
existing GPU selections (Phase 1A and `benchmark_research.md`).
The fixed comparison uses the best RHS count among the sampled
fixed schedules $h=1,4,6$ (use 5.75 in place of 6 at $s=16$)
that passed strict, with $m$ fixed across checkpoint-shortened steps.
Both comparisons count actual advancement $16$.

| Frozen workload | Adaptive $h$ min / mean / max | Adaptive $m$ range (mean) | Adaptive time/RHS | Fixed $h,m$ (RHS) | Fixed time/RHS | Euler relaxed/standard, strict time/RHS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 256² $s=1$ | 0.208 / 2.667 / 4.236 | 2–4 (3.33) | 0.7273 | 4,4 (20) | 0.8000 | 1.0667, 0.2500 |
| 1024² $s=1$ | 0.187 / 2.000 / 4.228 | 2–4 (3.00) | 0.6154 | 4,4 (20) | 0.8000 | 1.0667, 0.2500 |
| 4K $s=1$ | 0.0823 / 2.000 / 4.223 | 2–4 (3.00) | 0.6154 | 4,4 (20) | 0.8000 | 1.0667, 0.2500 |
| 4K $s=4$ | 0.188 / 2.000 / 4.206 | 4–14 (9.00) | 0.2162 | 6,17 (68) | 0.2353 | 0.07373, 0.07373 |
| 4K $s=8$ | 0.0684 / 2.000 / 4.213 | 4–28 (17.00) | 0.1159 | 6,33 (132) | 0.1212 | 0.01854, 0.01854 |
| 4K $s=16$ | 0.0169 / 1.600 / 4.211 | 4–55 (29.50) | 0.05387 | 4,53 (265) | 0.06038 | 0.004638, 0.004638 |

The sampled fixed schedules in the table had worst per-workload
errors from $6.02\times10^{-6}$ to $4.44\times10^{-5}$ max and
from $6.49\times10^{-7}$ to $1.42\times10^{-6}$ RMS. All sampled
fixed schedules passed strict, including the alternate 4K
scale-16 schedule $(5.75,64)$. The tight adaptive settings took
about 5–30% more RHS than the best fixed schedules on these smooth
starts. The loose profile matched fixed scale-16 work and beat
the chosen fixed schedule at scale 4 by six RHS. Against Euler
the tight profile was 2.46–2.91× ahead at scale 1 under strict
and behind under relaxed or standard. It advanced 2.93×, 6.25×
and 11.62× as far per RHS at scales 4, 8 and 16 at any Euler
tier. These are numerical work comparisons. Fixed RKC2 remains a
legitimate option on a qualified workload.

In the tight full-cache runs, accepted A was within $[0.2806,1]$
and B within approximately $[2.7\times10^{-17},0.4376]$,
with sampled implied intermediate-stage bounds within the same
rounded envelope. The scale-16 run used 1 base RHS,
1 probe difference, 285 stage differences and 10 full endpoint
RHS evaluations. The tight runs had one accept/reject decision
per accepted step. A CPU sample of stage extrema incurred
extra scans. None is counted as an RHS or used to infer GPU time.

### Transients, parameters and FP32 limitations

Repeat the Phase 1B seed on 128² with the tight profile. Refine the
FP64 references as above. The largest coarse/fine max was about
$4.5\times10^{-8}$ on these checkpoint trajectories, at $s=1$.
To compare schedules on the transients use the illustrative
checkpoint target $5\times10^{-4}$ max and $5\times10^{-5}$ RMS
through $t=4$. This target is independent of the benchmark tiers.

| Scale | Adaptive steps (rejected) / RHS | Adaptive $h$ min / mean / max | Adaptive $m$ range (mean) | Adaptive max / RMS | Passing fixed $h,m$ (RHS) | Adaptive time/RHS, fixed |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 25 (0) / 52 | 0.00202 / 0.160 / 0.299 | 2–2 (2.00) | 4.93e-4 / 4.63e-6 | 7/64,2 (76) | 0.07692, 0.05263 |
| 4 | 48 (0) / 122 | 0.000183 / 0.0833 / 0.347 | 2–5 (2.50) | 1.28e-4 / 6.32e-6 | 1/16,2 (128) | 0.03279, 0.03125 |
| 8 | 58 (0) / 205 | 0.0000458 / 0.0690 / 0.377 | 2–9 (3.50) | 1.30e-4 / 1.32e-5 | 1/32,3 (384) | 0.01951, 0.01042 |
| 16 | 70 (0) / 366 | 0.0000115 / 0.0571 / 0.391 | 2–17 (5.20) | 1.23e-4 / 2.54e-5 | 1/128,3 (1536) | 0.01093, 0.002604 |

The fixed selection is targeted and establishes no optimum.
For scales 4, 8 and 16, the next larger sampled step doubled
$h$ and added one stage. It failed by yielding max errors
$0.00571,0.0467,0.00334$ respectively. Fixed passing errors differ
from adaptive, particularly at $s=16$ where the fixed choice is
much more accurate. Qualify another fixed schedule if comparing
at closer accuracy. Comparing the Phase 1B developed schedule
$(1,27)$ on the sharp scale-16 seed gives about 0.24 max error in
its first step. The automatic controller starts small and uses
more stages as the fast transients decay. At $s=16$ its implied
A and B stage ranges were $[0.499512,0.999512]$ and
$[0,0.26562]$. Endpoints stayed within $[0.499514,0.999510]$
and $[0,0.26559]$. Early underresolved sharp trials reached much
larger extrema, including the overshoot in Phase 1B.

As controls, the growth-2 baseline with the tight profile ran
the sharp seed on 32² at $(s,r,f,k)=(1,0.5,0.02,0.05)$ and
64² at $(4,4,0.037,0.060)$ to $t=16$. It used respectively
119 and 216 RHS with max errors $1.67\times10^{-4}$ and
$1.42\times10^{-4}$. A smooth disc on 64² at $s=1,r=2$,
$f=0.037,k=0.060$ used $A=1-w/2, B=w/4$,
with $w=1$ within radius 4, tapering by
$\cos^2(\pi(R-4)/8)$ out to radius 8. It used 217 RHS through
$t=160$ with max/RMS $7.35\times10^{-4}/1.72\times10^{-4}$
over checkpoints $1,4,16,64,160$. There was no rejection on
these three controls. No long-time pattern statistics or
arbitrary-parameter coverage were established.

**Two distinct precision limits.** Hold time and the controller
arithmetic in binary64. Test the representable next time before
work; at $t=10^{16}$ a requested step 0.3 could not advance time.
Return a time-resolution failure. For ordinary steps use the
actual clock interval for coefficient generation. Rounding the
clock addition upward must not exceed the step limit. For an
exact requested boundary use its binary64 difference from $t$
and assign the endpoint time only after acceptance.

FP32 stage coefficients represent a slightly different integration
map for each degree and step length. Compute the packed constant-RHS
response $h_{\rm eff}$ in FP64 with $p_0=0,p_1=H_1$ and
$p_j=\mu_jp_{j-1}+\nu_jp_{j-2}+K_j$, using the actual FP32
pack. This is the linear-in-RHS response with exact field operations,
so other test modes and real FP32 execution can differ. At $h=1$
over degrees 2–64, $\max|h_{\rm eff}/h-1|=3.12\times10^{-6}$.
Running the same unit-RHS response with FP32 operations gave
$6.91\times10^{-6}$. The tight frozen trajectories had packed
relative discrepancy at most $1.43\times10^{-6}$. Use
$h_{\rm eff}$ in the slope bracket to avoid interpreting its
leading mismatch as truncation error, retain $h$ in the truncation
analysis and in the clock, and track $|h_{\rm eff}-h|$ as a
coefficient precision diagnostic. Comparing the nominal and
effective slope scaling on the 4K scale-16 field used 297 RHS
in both cases and changed max error by about $3\times10^{-8}$.
No one scalar can repair the FP32 polynomial. An all-zero,
nonfinite or seriously distorted time coefficient pack is itself
a precision failure. Repack every attempt.

Concentration stagnation can occur at representable times. From
uniform $(A,B)=(0.75,0)$ with $f=10^{-7}, k=s=0$, the exact
solution is $A(t)=1-0.25\exp(-ft)$. At $h=1$ the per-step
change of about $2.5\times10^{-8}$ is below half an A ULP.
With 64 such steps the state stayed constant while the total defect
grew to $1.60\times10^{-6}$. Shorter steps stalled as well.
The full estimator's maximum normalized signal at $h=1$ was
about $2.3\times10^{-11}$. The stored-difference signal was
$2.4\times10^{-4}$ and would still pass this tolerance.
Allowing larger steps (as large as 4 in this control) lowered the
$t=64$ defect to $3.07\times10^{-7}$. Treat a completely unchanged
candidate with a nonzero computed base RHS as unresolvable unless
a bounded growth retry moves it and passes the error test.
A forced boundary can make that retry unavailable. The nearby
nontrivial equilibrium example could not resolve a change up to
the first requested boundary $t=1$ and reported such a failure.
The genuine $(1,0)$ equilibrium advanced with zero defect;
zero computed RHS is valid stationarity at the working precision.
Rounding can still erase a physical slope before the integrator
sees it. A changing field can also contain stalled cells. The
whole-field flag and the one-step rounding residual do not
guarantee trajectory accuracy in those cells. Compensated
accumulation or wider fields would require separate evidence.

Reduce the normalized magnitude of $q$ using the same per-field
RMS/max policy as the truncation indicator. When it alone exceeds
the error budget, report an unresolvable tolerance in this FP32
configuration. Shrinking indefinitely cannot resolve an accuracy
request below storage resolution. With $(10^{-10},10^{-9})$ on
the 256² frozen input the rounding score was 18.1 on the first
attempt although the estimator score was 0.00559. At supported
profiles, the measured rounding scores were well below 1.
A deliberately injected invalid attempt rolled back and retried
at a quarter step, then advanced normally. Extreme inputs giving a
nonfinite initial RHS caused the exploratory loop to exhaust its
retry limit without advancing. The proposed initialization rejects
such a base immediately. A finite, representable but slightly
negative concentration is possible for RKC2. Positivity is not an
invariant of this explicit scheme. Clamping concentrations would
change the model and conceal temporal error.

### Proposed algorithm

A *proposed* step is the controller's next preferred interval at
the current accepted state. An *attempted* step is the actual
forward clock interval after applying the stability, degree,
caller and boundary limits. An *accepted* step commits exactly
this interval and its rounded candidate. A rejected attempt
changes the proposal and work counters while the accepted state,
cached RHS and clock remain available for retry. The requested
boundary limits accumulated advancement. Optional `max_dt` limits
individual attempts independently of the boundary. Report the
committed advance even if a later attempt fails.

The following pseudocode specifies the Phase 1C starting policy.
Use binary64 for the clock, proposal, limits, coefficient construction
and scaling. The tolerance test must flag nonfinite values explicitly.
Use the error arithmetic measured here (FP32 endpoint bracket with
FP64-reduced scalar diagnostics) as a comparison point for a GPU
implementation. Bound and normalization arithmetic may use a
validated GPU precision. `score` accepts per-component signed inputs
and uses their absolute values. In the startup probe its two fields
are $p\Delta F$ and its weights use the old state alone.

```text
reset(state, model, time, tolerances):
    validate finite state, physical model parameters, time and tolerance inputs
    require atol_A > 0, atol_B > 0, rtol >= 0
    set accepted state and accepted time
    compute exact diffusion radius from dimensions and rounded diffusivities
    invalidate the cached RHS, accepted reaction statistics and proposal

limit(accepted_stats, max_dt):
    rho = diffusion_radius + accepted_stats.g
    # A zero denominator imposes no cap.
    real_cap = 0.9 * L[64] / rho
    real_cap = round inward if needed so real_cap * rho <= 0.9 * L[64]
    return min(max_dt, real_cap, 1 / accepted_stats.omega)

advance_to(boundary, max_dt = infinity):
    require a finite boundary >= time and max_dt > 0
    if boundary == time:
        return success with zero advancement
    t_start = time
    if cache invalid:
        F0 = full_rhs(accepted state)
        record the initial RHS evaluation
        accepted_stats = reduce g, omega, nonzero_rhs and validity of state and F0
        if accepted_stats is invalid:
            return invalid_base with no advancement
    if proposal invalid:
        rho = diffusion_radius + accepted_stats.g
        cap = limit(accepted_stats, max_dt)
        p = min(boundary - time, max_dt, 1 / rho)
        probe_delta = direct_rhs_difference(accepted state, fp32(p) * F0)
        record the startup RHS difference
        probe_error = score(p * probe_delta, atol + rtol * abs(accepted state))
        if probe evaluation is invalid:
            return invalid_startup with no advancement
        if probe_error == 0:
            propose the available stability / caller cap, or boundary - time
            if that cap is unbounded
        else:
            propose min(available cap, 0.1 * p / sqrt(probe_error))

    while time < boundary:
        failures = 0
        grew_to_escape_stall = false
        repeat:
            if failures == 12:
                return retry_limit with time - t_start advanced
            rho = diffusion_radius + accepted_stats.g
            cap = limit(accepted_stats, max_dt)
            natural = min(proposal, cap)
            remaining = boundary - time
            shortened = remaining <= natural
            if shortened:
                target = boundary
            else:
                wanted = natural
                if remaining < 1.1 * natural:
                    wanted = remaining / 2
                    shortened = true
                target = fp64(time + wanted)
                if target - time > wanted:
                    target = previous_fp64_toward(target, time)
            h = target - time
            if target <= time or h <= 0:
                return time_resolution with time - t_start advanced

            m = smallest degree in 2..64 with h * rho <= 0.9 * L[m]
            pack FP32 H1, mu, nu, H, K from FP64 coefficients with this h
            derive h_eff from the FP32 pack's constant-RHS response
            if a required scaled coefficient is zero or nonfinite,
               or h_eff is nonpositive, nonfinite or differs from h by > 1e-5 relative:
                return coefficient_resolution with time - t_start advanced

            compute d_m by formulation C from accepted state and F0
            reconstruct candidate Z = fp32(accepted state + d_m)
            compute Fm = full_rhs(Z)
            record the attempt, degree, stage RHS differences and endpoint RHS
            in the endpoint reduction compute:
                error = score(max_abs(E, Ec), atol + rtol * max(abs(old), abs(Z)))
                rounding = score((Z - old) - d_m, same weights)
                next_stats = candidate bound, omega, Fm nonzero flag
                changed = any concentration differs between old and Z
                valid = all candidate, RHS, stage and reduction data finite
            if invalid or error is nonfinite:
                record rejection
                failures += 1
                proposal = 0.25 * h
                continue
            if rounding > 1:
                record rejection
                return concentration_resolution with time - t_start advanced
            if error > 1:
                record rejection
                failures += 1
                proposal = h * max(0.1, 0.8 / cbrt(error))
                continue
            if not changed and accepted_stats.nonzero_rhs:
                record rejection
                larger = min(cap, remaining)
                if grew_to_escape_stall or larger <= h:
                    return concentration_resolution with time - t_start advanced
                grew_to_escape_stall = true
                failures += 1
                proposal = larger
                continue

            commit Z and Fm together as accepted state and F0
            replace accepted_stats with next_stats
            time = target
            factor = 4 if error is zero else clamp(0.8 / cbrt(error), 0.1, 4)
            proposal = h * factor
            if shortened and proposal >= h:
                proposal = max(proposal, natural)
            if failures > 0:
                proposal = min(proposal, h)
            record acceptance with h, m and actual work
            break

    return success with time - t_start advanced
```

`E` uses $d_m,F_0,F_m$ and $h_{\rm eff}$ in the slope bracket.
`Ec` uses the precomputed third-order correction coefficient
and nominal $h^3$. The exact sign of a zero error has no significance.
Treat underflows or overflows in required host scalar operations as
a failed setup or attempt as appropriate. Rejecting a candidate
leaves the accepted data intact. In the case where a failed
preparation could be recalculated using a smaller representable
probe, the caller may reset and retry with a smaller first bound.
The relative coefficient test of $10^{-5}$ is a provisional sanity
limit motivated by packed response, independent of the local
tolerances. Hardware subnormal handling and an appropriate
application time origin require Phase 1D tests.

Splitting only when the remaining time lies between one and
1.1 natural steps avoids likely tiny terminal fragments without
enlarging a step beyond its accuracy or stability prediction.
A stationary test with proposal 0.96 to boundary 1 took two
accepted steps of 0.5. On shortened or split steps, preserve
the natural scale if the error prediction would grow the short
step, and honor any proposed reduction. A retry can lower that
scale. A deliberately rejected boundary step is followed by
regular attempts until the boundary is reached. Re-select the
degree and repack coefficients using the actual interval on each
attempt. Endpoint clipping cannot be expected to preserve the
same trajectory as an uninterrupted advance. Initialization is
deterministic for the same state, model, tolerance, first
advancement request and arithmetic. Changing the state or
parameters resets the controller even at the same clock time.
A tolerance change discards the proposal and reruns the accuracy
startup, and can reuse the consistent RHS and model bounds.
A new caller limit alone constrains future steps without a reset.

### Phase 1D and GPU validation

- Keep the accepted concentrations and their matching base RHS
  immutable during an attempt. The recurrence needs two rolling
  increment inputs and an output, with the final increment
  retained through verification. The rounded candidate and its
  corresponding full RHS become the next accepted pair together.
  A rejection discards the candidate pair and its reaction
  statistics. Reset invalidates the cache when required by
  changed data or model parameters.
- Candidate reconstruction, endpoint RHS and error reduction
  are separate numerical operations. Reductions need per-field
  squared error sums and maxima, rounding scores, a changed
  flag, endpoint validity and nonzero RHS, and maxima for $g^2$
  and $\omega$. They can share one endpoint reduction.
  Organize the arithmetic so NaNs cannot be hidden by a max
  reduction. Benchmark diagnostically with stage and endpoint
  extrema. This information should flow as scalars and flags,
  with no host concentration readback in the integration loop.
- Under the specified IEEE recurrence an invalid stored increment
  typically propagates through the nonzero coefficients to the
  final stage. Reassociation, device-specific arithmetic and
  implied concentration overflow need validation. Begin with a
  sticky stage-invalid flag included in the endpoint decision,
  with no intermediate host synchronization. Validate whether
  endpoint-only finiteness catches the same cases before dropping
  stage monitoring. Stage extrema are useful in qualification
  and are not a controller condition.
- There is a startup dependency on the initial RHS and analytical
  bound, then on the probe, and a decision dependency on completed
  endpoint statistics per attempt. This work includes more than
  the RHS equivalents. One stage operation is driven by a
  stencil in stages 2 through $m$, stage 1 is pointwise, and
  reconstruction, reductions and scalar transfers have their
  own costs. Work counts predict neither GPU dispatch counts nor
  wall speed. Compare effective mixed-precision arithmetic,
  cancellation behavior, shader lowering, reduction noise and
  measured completed integration on the target hardware.
- Compare the actual adaptive controller and fixed RKC2 against
  Euler on the same frozen problem, tier and checkpoint horizon.
  Timed trajectories must execute the controller with reductions,
  retries and actual accepted time. A prerecorded step schedule
  cannot measure these costs. Update the measurement protocol
  only if the eventual measurement methodology changes.
- Validate complex reaction and nonnormal transients, repeated
  short advancement requests near the FP32 floor, and the
  real/imaginary safety caps with longer and more varied runs.
  Very low tolerances, relative-only scaling, degrees above 64,
  arbitrary signed inputs and long pattern evolution have no
  qualification here. Direct versus reconstructed RHS differences
  remain a device-dependent performance choice, with formulation B
  as fallback. Retain shared GPU simulation ownership and separate
  integrator-specific entry points.

- [10] R. A. Trompert and J. G. Verwer, *A static-regridding
  method for two-dimensional parabolic partial differential equations*,
  Applied Numerical Mathematics 8, 65–90 (1991), §§6–7.
  [CWI full text](https://ir.cwi.nl/pub/1597/1597D.pdf)
- [11] L. F. Shampine, B. P. Sommeijer and J. G. Verwer,
  *IRKC: An IMEX solver for stiff diffusion–reaction PDEs*,
  JCAM 196, 485–497 (2006).
  [Journal record](https://doi.org/10.1016/j.cam.2005.09.014)

## Phase 1D · GPU execution and implementation design

Use host-controlled adaptation on one OpenGL 4.6 context. Dispatch one
global pass per stage, reconstruct the rounded candidate in its own pass,
then evaluate its full RHS and reduce the decision statistics. Read one
scalar record per attempt. Fixed RKC2 uses the same recurrence and texture
pool with a submission-only path. Keep Euler as an independent entry
point and retain its shader arithmetic.

### Texture ownership

Use one immutable-storage, level-zero RG32F texture per field, with A in
red and B in green. A live RKC2 simulation owns five distinct names.
`Y` is always the current concentration texture. `F` is reserved for the
accepted RHS and can hold undefined data while its cache is invalid.
Three scratch names have attempt-local meanings. Compute their permutation
with local variables. Only successful commitment changes ownership.

| Operation | Accepted roles | Scratch roles and accesses |
| --- | --- | --- |
| Create or upload/reset | `Y` receives the initial state. `F` is invalid. | All three are available. Initialization only uploads `Y`. |
| Initialize adaptive cache | Sample `Y`, write full RHS to `F` and reduce base statistics. | All three remain available. Publish the cache only after a valid result. |
| Startup probe | Read `Y` and `F`. | No texture writes. Form the nine probe increments from slope samples in registers. |
| Stage 1 | Sample `F`, and `Y` for the adaptive validity check. | Write `d₁` to scratch 0. `d₀=0` has no storage. |
| Stage 2 | Read `Y,F`. | Stencil-read scratch 0, write `d₂` to scratch 1. Scratch 2 is free. |
| Stages 3 through `m` | Read `Y,F`. | Read `prev2` pointwise and `prev` as a stencil, write the third scratch. Rotate `(prev2, prev, out) = (prev, out, prev2)` after each dispatch. Enter stage 3 with scratch roles `(0,1,2)`. |
| After the final stage | `Y,F` remain intact. | Retain `prev = dₘ`. At `m=2` the two free names are scratch 0 and 2. At any degree use the local `prev2,out` names for the two dead outputs. |
| Reconstruct | Read `Y`. | Sample `dₘ`, write the rounded candidate `Z` to `prev2`. |
| Endpoint evaluation | Read `Y,F`. | Stencil-read `Z`, read `dₘ` pointwise, write `Fₘ=F(Z)` to `out`. Reduction reads/writes use their own buffers. |
| Adaptively accept | `(Y,F) = (Z,Fₘ)`, with the candidate statistics. | Old `Y`, old `F` and `dₘ` become the three scratch names. |
| Adaptively reject | Keep `Y,F`, accepted statistics and time. | Discard all attempt-local roles. Reuse the same three owned scratch names on retry. |
| Advance with Euler | Read `Y`, then swap `Y` with scratch 0 after the dispatch barrier and invalidate any adaptive cache and proposal. | Euler's destination is scratch 0. It is the existing second texture on an Euler-only simulation. |
| Advance with fixed RKC2 | Invalidate adaptive metadata, compute fresh `F` from `Y` while producing `d₁`. Keep both immutable through the recurrence. | Stages and reconstruction use the same rotation. Omit the endpoint evaluation. Swap only `Y` with the slot holding `Z`. |
| Return to adaptive RKC2 | Initialize `F`, statistics and proposal from the latest `Y` after any Euler or fixed advance. | Keep the allocation and current scratch permutation. |

Ownership rotation orders no GPU accesses by itself. The barriers below
order every last read before reuse of that storage. Rejected trials need
no restoration copy, and accepting a trial writes no further texels.
Rendering and bulk transfer always use the current `Y` handle. Fetch it
again after integration.

Fully separate out-of-place buffers need seven fields (the two accepted
fields, three increment fields and two candidate fields). Lifetime reuse
saves two fields with the same dispatches and no aliasing. Four fields
are possible in principle. Use two rolling increments and overwrite
`dⱼ₋₂` through a single read/write image after each invocation has loaded
its own texel, with `dⱼ₋₁` in a distinct stencil source. After the final
stage the free increment field holds `Z`. Then the endpoint pass can load
its own `dₘ` through a read/write image and replace it with `Fₘ` after
forming the diagnostics. This depends on the older and final increments
remaining strictly pointwise and trades sampler reads for image loads.
Start with five fields and disjoint storage in each pass. A stencil
input cannot be overwritten in that pass because neighboring invocations
can still need it. Binding the same storage through another name, texture
view or SSBO range does not remove that dependency. A read/write image
uses one access path with `GL_READ_WRITE` and matching GLSL qualifiers.
`restrict` promises access through one variable in the shader stage.
Ordering is a separate requirement. Reduction input and output
buffers are distinct. [12, §§7.8, 7.12–7.13] [9, §§4.10, 8.12]

Select resources explicitly at simulation creation. Euler-only allocates
its two textures and program. A fixed-capable simulation adds three
textures and the two RKC2 field programs. Adaptive capability adds the
reduction program and buffers and includes both fixed methods. Keep the
existing sampler. Allocate and compile once, outside timed integration,
and unwind partial GL and host allocation with the existing create/destroy
pattern. Unconditional allocation costs three full fields for Euler-only
callers. Lazy allocation saves the same memory but introduces compilation,
allocation and failure on the first step or mode switch. Creation-time
selection retains predictable failure behavior. A capable simulation can
switch methods without allocation or copying.

### Programs and field dispatches

Euler submission stays in `gpu.odin` and loads `euler.comp` with the
original uniform locations and shader math. The RKC2 programs have
their own source, workgroup and uniform declarations in `rkc2.odin`.
Both methods use `#load` and `graphics.compute_program_create`.

Use `16×16` workgroups for the field passes and dispatch
`(ceil(W/16), ceil(H/16), 1)`. This is a starting geometry with existing
Euler evidence, subject to RKC2 measurements. Use level-zero
`texelFetch` with integer coordinates, wrapping each of the one-cell
offsets explicitly (use `size-1` at the low edge and `0` at the high
edge). A direct fetch performs no periodic wrapping. Use the shared
nearest sampler for input units, and bind level-zero, nonlayered RG32F
output images with `GL_WRITE_ONLY`. Take dimensions from an input
texture and preserve Phase 1B's neighbor order, individual subtractions
and pairwise grouping. [12, §§8.11, 8.17, 11.1.3.2, 19]
[9, §§8.9, 8.12]

| Program and mode | Sampler units 0–3, in order | Image outputs | Work |
| --- | --- | --- | --- |
| `rkc2.comp`, first | `F, Y, –, –` | 0 = `d₁` | Pointwise `H₁*F`, initialize adaptive stage flags. |
| `rkc2.comp`, second | `d₁, Y, F, –` | 0 = `d₂` | Formulation C with literal zero for `d₀`. |
| `rkc2.comp`, recurrence | `prev, Y, F, prev2` | 0 = `out` | Formulation C, with the same body as stage 2 after selecting `prev2`. |
| `rkc2.comp`, reconstruct | `dₘ, Y, –, –` | 0 = `Z` | One FP32 addition per component. |
| `rkc2_error.comp`, fixed base | `Y, –, –, –` | 0 = `F`, 1 = `d₁` | Full RHS and `H₁*F` from that FP32 result. No reduction. |
| `rkc2_error.comp`, adaptive base | `Y, –, –, –` | 0 = `F` | Same full RHS, plus accepted reaction bounds, nonzero RHS and validity. |
| `rkc2_error.comp`, startup probe | `F, Y, –, –` | None | Direct difference at `fp32(p)*F`, normalized curvature probe and first reduction. |
| `rkc2_error.comp`, adaptive endpoint | `Z, Y, F, dₘ` | 0 = `Fₘ` | Full RHS, error, curvature, rounding, validity and reaction statistics, and first reduction. |
| `rkc2_reduce.comp` | None | None | Merge reduction records in a `256×1×1` workgroup. |

Use one dispatch-uniform integer mode per field program. Inactive operands
are never fetched. Stage 2 needs a uniform branch or selection that skips
the `prev2` load. Stage 1 and reconstruction take uniform pointwise
branches before any stencil loads. Set an adaptive monitoring flag
uniformly and mark the final recurrence dispatch. The final stage
validates its increment. The reconstruction pass forms and validates
`Z`, so the final addition occurs once. Group-dependent work for
finiteness never changes the number or order of workgroup barriers.
Isolated pointwise shaders could reduce register allocation for these
passes, at the cost of program switches and more source. Start with the
two field programs and measure register pressure before splitting them.

Use explicit uniform locations with matching Odin declarations. In
`rkc2.comp`, use locations 0–4 for the model `vec4(D_A,D_B,f,k)`, mode,
stage `vec4(mu,nu,H,K)`, FP32 `H1` and a uint mask for monitoring and
final-stage mode. In `rkc2_error.comp`, use locations 0–8 for the model,
mode, FP32 `H1`, FP32 probe interval, FP64 probe interval, FP32 slope
scale, FP64 curvature scale, FP64 `dvec2` absolute tolerances and FP64
relative tolerance. The reducer takes the input record count at
location 0. Upload model and other per-attempt values outside the stage
loop. Supply the four coefficients with one `ProgramUniform4f` per
recurrence dispatch. A host-side coefficient pack and ordinary uniforms
keep the GPU data path free of coefficient-buffer updates. Consider
uploading a packed array once only if stage submission profiles warrant it.

Generate the Phase 1A differentiated Chebyshev tables once in FP64 for
`m=2..64` with damping $2/13$. Retain $b_1w_1$,
$(\mu_j,\nu_j,\widetilde\mu_j,q_{j-1})$,
$L_m$ and the Phase 1C degree-dependent correction factor
$\kappa_m=(r_3-r_{32})/[15(1/6-r_3)]$. Compute the third-order coefficients
with the four-component recurrence in **Endpoint estimator and
normalization**. For actual $h$, compute $H_{j,64}=h\widetilde\mu_j$
and $K_{j,64}=H_{j,64}q_{j-1}$ in that order before the FP32 casts.
Use $h(b_1w_1)$ for stage 1. Derive $h_{\rm eff}$ in FP64 from the pack
and apply Phase 1C's coefficient-resolution checks. Supply
$\mathrm{fp32}(0.4h_{\rm eff})$ and the FP64 $h^3\kappa_m$ to the
endpoint program. Match the separate-product FP32 bracket when checking
against the Phase 1C experiment. Treat unrepresentable required scalar
packs as setup failures. Probe the device at the normal/subnormal
boundary before claiming support for steps that rely on subnormal time
coefficients.

For fixed integration the sequence is fused base plus stage 1, stage 2
through `m`, then reconstruction and the concentration swap. The fused
base must use the same FP32 scalar/vector RHS both for the store and the
pointwise product. Check this against separate base and stage-one
dispatches on GPU, including subnormals. For adaptive startup the host
needs the accepted reaction bound before sizing the probe, so the two
startup dispatches cannot be folded together in this design. The probe
evaluates the exact Phase 1B direct RHS difference using the nine
pointwise products `fp32(p)*F[neighbor]`, rounded before taking their
differences. Check that the FP32 probe coefficient is positive and
finite, and flag any nonfinite product. Multiply the result by
nominal `p` for the Phase 1C score with old-state weights. The probe
uses increments throughout and writes only reduction records.
The adaptive attempt takes stages 1 through `m`, reconstruction,
endpoint plus first reduction, then the partial-record reductions.

Combining the fixed base RHS with its pointwise stage-one product is
legal because both outputs are distinct and each uses that invocation's
own full RHS. Fixed final-stage fusion could write only the rounded
endpoint into the distinct stage destination when no diagnostics use
`dₘ`. Defer it until the shared sequence is verified. In adaptive mode
a fused final-stage pass would need a second destination while both
predecessors are live at degrees above two, or a pointwise in-place
overwrite. The endpoint stencil must see the completed rounded
candidate, so reconstruction and endpoint stencil evaluation use
different dispatches. An extra halo calculation or multi-stage tile
kernel is outside the initial design. Small repeated snippets for the
difference stencil, direct-difference reaction and reduction join may
live in their respective GLSL files. Keep their operation order in
sync and use one full-RHS routine within `rkc2_error.comp` for both base
and endpoint.

Requested traffic counts 8 bytes per RG32F access, before cache
reuse, driver write policies or metadata. The center of a stencil is
reused in registers. Per-workgroup flag and record traffic is additional.

| Pass | RG32F reads + writes per valid cell | Requested bytes/cell |
| --- | ---: | ---: |
| Euler | 9 + 1 | 80 |
| Fixed base plus stage 1 | 9 + 2 | 88 |
| Adaptive base | 9 + 1 | 80 |
| Adaptive startup probe | 10 + 0 | 80 |
| Adaptive stage 1, including `Y` for validity | 2 + 1 | 24 |
| Formulation C stage 2 | 11 + 1 | 96 |
| Formulation C stage 3 through `m` | 12 + 1 | 104 |
| Reconstruction | 2 + 1 | 24 |
| Adaptive endpoint and first reduction | 12 + 1 | 104 |
| Reconstructed-RHS formulation B, stage 3 onward with both neighborhoods sampled | 20 + 1 | 168 |

Euler scans one input field and writes one. Each usual C stage scans
the prior increment texture and needs point samples from three other
fields. The common lower count of one read per distinct sampled field
would be 16 B/cell for Euler and 40 B/cell for a usual C stage, including
one write per cell. Both are logical access models. Cache residency,
stencil reuse, spills and synchronization determine external memory
traffic. At 4K the five textures total 316.406 MiB, making the Euler
cache/geometry measurements poor predictors of RKC2 throughput.

### Endpoint diagnostics and reduction

In the endpoint dispatch stencil-read the round-tripped `Z` texture
and evaluate its full centered RHS once, with the same code and
grouping as adaptive base initialization. Store that `Fₘ`. Use the
in-register FP32 RHS value for diagnostics, checking the consistency
of the store/read path in validation. For each valid cell compute the
Phase 1C quantities

$$
\begin{aligned}
E &= -0.8d_m+0.4h_{\rm eff}(F_0+F_m),&
E_c &= E+h^3\kappa_m(-Q'',Q''),\\
Q'' &= 2A F_{0,B}^2+4B F_{0,A}F_{0,B},&
q &= (Z-Y_0)-d_m,\\
w_X &= \mathrm{atol}_X+\mathrm{rtol}\max(|Y_{0,X}|,|Z_X|),&
e_X &= \max(|E_X|,|E_{c,X}|)/w_X,\quad
u_X=|q_X|/w_X.
\end{aligned}
$$

The reaction curvature uses `Y,F`. With the Phase 1A block $G(Z)$
reduce its squared Frobenius norm and
$\frac12|Z_B^2+2Z_AZ_B|$. The corresponding base mode uses `Y,F` and
leaves the unused error and rounding fields zero. For the probe reduce
the two magnitudes of $p\Delta F(\mathrm{fp32}(p)F)$ divided by
old-state weights, using the same error sum and max slots. Initially
use FP32 for the endpoint bracket and for the candidate reaction
bounds, and FP64 for the local curvature correction, weight and
rounding-residual arithmetic and the outer probe scale. This preserves
the residual of the stored operands on the qualified range and keeps
the nominal cubic and probe scales in FP64. Compare the mixed path
with a wide diagnostic reference before changing precision. FP32
reaction-bound roundoff and the real/imaginary safety policy need
device validation. Use shared application defaults
$\mathrm{atol}_A=\mathrm{atol}_B=10^{-5}$ and
$\mathrm{rtol}=10^{-4}$ for initial qualification.

Use one 48-byte `std430` struct in a runtime-sized SSBO array. The
members and the wire representation in Odin are as follows.

| Byte offset | GLSL | Odin | Merge |
| ---: | --- | --- | --- |
| 0 | `vec2 error_squared_sum` | `[2]f32` | Sum |
| 8 | `vec2 error_max` | `[2]f32` | Max |
| 16 | `vec2 rounding_squared_sum` | `[2]f32` | Sum |
| 24 | `vec2 rounding_max` | `[2]f32` | Max |
| 32 | `float g_squared` | `f32` | Max |
| 36 | `float omega` | `f32` | Max |
| 40 | `uint flags` | `u32` | Bitwise OR |
| 44 | `uint padding` | `u32` | Zero |

Check offsets and size at compile time in Odin, and verify GLSL
offsets/array stride with GL reflection during bring-up. Bits 0 through
5 hold changed concentration, nonzero RHS, invalid concentration,
invalid RHS, invalid diagnostic and invalid stage, in that order.
Compare stored concentrations and computed RHS at working
precision with signed zero treated as zero. The accepted base's
nonzero flag, rather than the candidate's, is used in the stagnation
decision. On device, validate operands before comparisons or maxima
that could hide invalid data. Check candidate, slope, both estimates,
weights (positive and finite), normalized magnitudes, squares and
reaction-bound computations. Detect range overflow before narrowing a
wide result to FP32. Report invalidity with OR flags and use zero as
the contribution of a bad lane. Check sum overflow at tree merges
and check the returned record again on the host. In particular, a
validity check of a post-`max` result alone would miss NaNs discarded
by the max operation.

During adaptive stage 1 and nonfinal recurrence stages, check each
in-bounds result increment and the implied FP32 concentration
`Y + increment`. Check the direct RHS difference as well in the
recurrence and probe. Observe overflowing intermediate values before
an operation could mask them. Check the last increment in its own
pass and the pre-store `Z` in reconstruction. Use one uint SSBO slot per
field workgroup for sticky invalidity, indexed by
`group_y * gl_NumWorkGroups.x + group_x`. Each monitored group uses
one shared uint initialized by lane 0, a barrier, a shared
`atomicOr` only on invalid lanes and a second barrier. Lane 0
overwrites its slot in stage 1 every attempt, then sets it in a later
stage or reconstruction only on invalidity. There are no competing
global writers to a slot within a dispatch. The endpoint group adds
that bit to its record. The buffer needs no CPU clear or readback.
Evaluate adversarial overflow and injected nonfinites even on drivers
whose arithmetic normally propagates them. Diagnostics can add
stage extrema in a temporary build without using them as acceptance
criteria.

Field workgroups produce the first records into SSBO A at binding 0
using the same group index. Use binding 1 for the field programs'
stage flags. The reducer uses binding 0 for input and 1 for output
with the two buffers swapped between passes. Initialize shared
records with one record per lane, use `barrier()`, and halve the
active width from 128 to 1 with a barrier after each merge level.
All invocations reach every barrier, including excess field lanes
and partial input groups, which contribute zero/clear records.
A reduction lane reads `group_x * 256 + lane` only if that index is
below the actual input length. Lane 0 writes one output record.
Use $N=W H$ for all RMS divisors, independent of dispatch padding.
The base and probe use the same reduction tree. No global atomics
operate on sums or maxima.

At each level use `ceil(input_count/256)` workgroups in one dimension.
At creation check texture and dispatch limits, shader storage block
size, index products and byte counts using wide host arithmetic.
Check the first reduction's output group count against the device's
X limit. The listed grids and ordinary GL 4.6 limits leave ample room.
Report oversized configurations as creation failures. Later passes
read only initialized records of the preceding pass, regardless of
unused capacity. Read record zero from whichever buffer completes
the tree. If the field pass makes one record, it is already final.
GLSL's `barrier()` supplies both the rendezvous and the required
visibility for the `shared` array. In particular the Euler early return
for out-of-bounds lanes would be invalid in a partial group that reaches
this rendezvous. [12, §§7.6.2.2, 7.8, 7.13.2, 19] [9, §§4.3.8, 8.11,
8.16–8.17]

The nominal shared payload per group is $256\cdot48=12{,}288$ bytes
for either reduction, and four bytes for stage monitoring. Report
actual compiler resource usage separately. Pairwise FP32 sums of
nonnegative terms avoid cancellation. At 4K a complete padded path
has 24 adds, so the sum-only relative error bound under nearest
rounding with normal finite operands is about $24\cdot2^{-24}$, before
the error in forming the terms. Compute each RMS and the final
$\max(R_A,R_B,M_A/4,M_B/4)$ in FP64 on the host, for both error and
rounding. Take the square root of the returned maximum $g^2$ there too.
Validate the scores and decisions against an FP64 reference, especially
near 1 and with one bad cell. FP64 accumulation preserves small terms
and gives a better oracle for substantial dynamic range, but four wider
sums would raise shared/record storage and device-dependent arithmetic
cost. If needed, compare FP64 sums alone and also isolate the cost of
wide *local* diagnostic arithmetic. Sensitivity near a threshold is a
measurement question and the controller has no score hysteresis in this
phase.

| Grid | First-level records → later levels | Extra dispatches per reduction | SSBO A bytes | SSBO B bytes | Sticky bytes |
| --- | --- | ---: | ---: | ---: | ---: |
| 256² | 256 → 1 | 1 | 12,288 | 48 | 1,024 |
| 1024² | 4,096 → 16 → 1 | 2 | 196,608 | 768 | 16,384 |
| 3840×2160 | 32,400 → 127 → 1 | 2 | 1,555,200 | 6,096 | 129,600 |

A CPU merge of the first level would read 12 KiB, 192 KiB or about
1.48 MiB per decision. It could avoid a dispatch for small grids,
but still waits for the GPU and shifts work and transfer to the host.
The hierarchy has the same 48-byte download at every size. Core
integral atomics are suitable for flags. Float sums need facilities
outside core or a contended CAS loop with unspecified merge order.
Even an integer-bit maximum of positive finite floats needs prior
validation and cannot supply the sums. Avoid both in the decision
path. [9, §§8.3, 8.11–8.12]

### Explicit GPU storage

The field payload is $8WH$ bytes. The adaptive buffer payload is
$52G+48\lceil G/256\rceil$ bytes, where
$G=\lceil W/16\rceil\lceil H/16\rceil$. Use separate A and B data
stores at those capacities. A benchmark adds one immutable restoration
texture, irrespective of integrator. The figures count explicit
texture and buffer storage, excluding driver backing/metadata, programs,
queries, uniform state and transient per-workgroup shared memory.
Coefficient tables and per-attempt packs are host data.

| Grid | One RG32F field / reset | Euler production / with reset | Fixed RKC2 production / with reset | Adaptive buffers | Adaptive production / with reset |
| --- | ---: | ---: | ---: | ---: | ---: |
| 256² | 0.500 MiB | 1.000 / 1.500 MiB | 2.500 / 3.000 MiB | 13,360 B | 2.513 / 3.013 MiB |
| 1024² | 8.000 MiB | 16.000 / 24.000 MiB | 40.000 / 48.000 MiB | 213,760 B | 40.204 / 48.204 MiB |
| 3840×2160 | 63.281 MiB | 126.563 / 189.844 MiB | 316.406 / 379.688 MiB | 1,690,896 B | 318.019 / 381.300 MiB |

At 4K the five-texture adaptive allocation is 333,466,896 bytes, or
399,822,096 bytes including the restore. Seven separate adaptive fields
would use 444.581 MiB for production with the same buffers. The
four-field variant would save another 63.281 MiB at 4K. Fixed or Euler
execution on an adaptive-capable owner keeps that owner's full allocation.
Create each measured integrator at its own capability when reporting memory.

### Synchronization and arithmetic guarantees

All operations use the simulation's creating context. GL command order
makes the intended producers precede the consumers in the stream.
Shader stores are incoherent with later accesses unless the appropriate
barrier is issued. Workgroups execute independently in unspecified
order. Use the following host barriers, with the bits named for the
*subsequent* accesses they synchronize. [12, §§2.1, 4.1, 7.13.2, 19]

| Producer or boundary | Barrier before the consumer | Purpose |
| --- | --- | --- |
| Every pass writing a field, including final reconstruction or endpoint | `TEXTURE_FETCH_BARRIER_BIT \| SHADER_IMAGE_ACCESS_BARRIER_BIT` | Make new texels visible to later sampler fetches, including rendering, and prevent later image stores from overwriting storage that earlier commands still access. |
| Adaptive stage → next stage or reconstruction → endpoint | Add `SHADER_STORAGE_BARRIER_BIT` to the field barrier | Publish sticky stage flags and order later flag writes on reuse. |
| Adaptive endpoint/base/probe → first record reduction, and each record reduction → another | `SHADER_STORAGE_BARRIER_BIT`, combined with field bits if needed | Publish SSBO assignments and order later writes when swapping reducer buffers. A probe writes only the record buffer. |
| Final record → host readback | `BUFFER_UPDATE_BARRIER_BIT`, combined with storage or field bits where those consumers also follow | Publish the shader data to an ordinary read mapping. Read precisely 48 bytes at offset zero. Keep the storage bit at the final producer for reuse by subsequent integration. |
| Transfer of the current field through the existing state API | Existing `TEXTURE_UPDATE_BARRIER_BIT` at transfer | Order API transfers with shader stores. Preserve the pixel-store discipline. |
| Timed benchmark restoration | Existing `ALL_BARRIER_BITS` before `CopyImageSubData` | Preserve protocol 1's existing restore path and validate the copy on each driver as below. |

When a field pass also produces the final decision record, combine its
applicable bits in one barrier. No per-stage CPU wait follows a memory
barrier. The workgroup barrier only synchronizes the group and its
shared data. `groupMemoryBarrier` and the other GLSL memory functions
provide memory ordering for their access domains, without providing
a global execution rendezvous. `coherent` does not make shader-written
data automatically visible to a later sampler or CPU read. There is
no grid-wide shader spinlock or atomic-counter rendezvous. Between
simulations, calls bind the inputs, outputs, samplers and SSBOs that
their modes access, independent of previous context bindings.
[12, §7.13.2] [9, §§4.10, 8.16–8.17]

Use desktop GLSL 4.60 with FP32 field operands and explicit
parentheses. Put `precise` on the local results of the Laplacian,
full RHS, direct difference, stage recurrence, probe products,
candidate addition and classical endpoint bracket. Qualify inside
each function that performs these calculations, or use a `precise
out` parameter. Qualifying a caller's destination does not constrain
arithmetic inside a callee. In particular, avoid contraction and
reassociation in the separate-product baseline. The specification
treats explicit `fma` consumed by a precise destination as a single
operation and permits its precision to differ from separate
multiplication and addition. This does not promise an x86
`std::fma`-equivalent single rounding on every implementation.

GLSL specifies floating-point encodings and operation accuracy, but
rounding mode is not application-selectable, subnormals may flush to
zero, and NaN generation and propagation are not universal. Check
`isnan` and `isinf` explicitly, including intermediate operands
where required before a subsequently finite result can hide them.
The flags record observed invalid values and detected overflow.
No GLSL qualifier makes this a fully IEEE-enforced trap mechanism.
A computed zero slope can also be a device precision limit. Validate
floating-texture round trips, the zero and near-stationary cases,
underflow, exceptional operands, and whether drivers preserve the
operation grouping. Use consistent code for the full base and
endpoint RHS. Cross-driver bitwise identity is not a requirement.
[12, §2.3.4] [9, §§4.1.4, 4.7.1, 4.9, 8.3]

### Controller placement and readback

Let `R` be the number of record passes after the first-level field
reduction (one at 256² and two at 1024² and 4K). Ordinary adaptive
startup takes $2(1+R)$ dispatches with two sequential scalar waits.
An attempt with a cached base takes $m+2+R$ dispatches and one
scalar wait. Its RHS equivalents are $m-1$ stencil differences
and one endpoint RHS. Each standalone fixed step takes $m+1$
dispatches and $m$ RHS equivalents, including its full base
evaluation. It needs no scalar wait. Euler takes one of each.

| Execution model | Work and synchronization | Consequences |
| --- | --- | --- |
| Host adaptive | Odin packs coefficients and submits precisely the selected stages and reductions. It synchronizes twice on cold startup and once for each attempted step. | Direct translation of the FP64 controller. Small-grid cases with low `m` may be latency dominated. At large grids, stencil, endpoint and reduction work may dominate, with a wait still visible at every decision. Uses the five-field allocation and listed buffers. |
| GPU-resident controller | A controller dispatch could write the next coefficient pack, role indices and preallocated indirect commands. The host would still submit a bounded sequence of stage, reduction and decision slots, including inactive slots. | Removes per-attempt host readback inside a batch, adds control dispatches, persistent state and command storage, and must reproduce clock, coefficient, failure and retry semantics on GPU. Fixed bindings and shader-side handle selection complicate the five-field pool and reporting the committed texture. Empty commands still occupy slots in the submitted sequence. |
| Fixed or occasional adaptation | Fixed submits qualified `(h,m)` intervals with no per-step readback. Updating the choice between blocks could sample statistics occasionally. | Cheapest submission dependency and easiest batched timing. A bound or accuracy estimate taken only at block boundaries cannot provide Phase 1C acceptance, invalidity and stagnation checks for every intervening step. A block with rollback and replay would be another algorithm with extra storage/work. |

OpenGL 4.6 indirect compute reads three uint group counts at a
four-byte-aligned buffer offset, with equivalent zero-count behavior
to direct dispatch. A shader can fill those words through an SSBO.
Use `COMMAND_BARRIER_BIT` after production and also the storage bit
for accompanying shader-read state. Clamp or construct the counts
within queried limits before consumption. Excess indirect counts
have undefined results. The buffer supplies only counts. The host
still selects the program and binds resources and cannot ask a
core GLSL shader to launch more dispatches. There is no unbounded
GPU-generated command loop. A bounded resident controller merits
revisiting only if latency measurements warrant its extra GPU
control, debugging and verification work. An occasional adaptation
prototype belongs with qualified fixed blocks. [12, §§7.13.2, 19]

Allocate both reduction buffers with `MAP_READ_BIT` if using immutable
storage. After the buffer-update barrier, use `MapNamedBufferRange`
with offset 0, size 48 and `MAP_READ_BIT`, copy to a local record and
call `UnmapNamedBuffer`. The map synchronizes pending buffer operations
and replaces an explicit completion wait. Reject a null map or a
failed unmap before consuming data. Core §7.13.2 explicitly includes
the mapping commands in §6.3. A direct `GetNamedBufferSubData` would
be a single blocking copy, and the Khronos barrier reference page
and original extension name `GetBufferSubData`. The 4.6 core barrier
cross-references omit §6.7, which defines that getter and its DSA
variant. Prefer the explicit core mapping guarantee initially.
An API copy of the record into a separate staging buffer before
the getter would also provide an explicitly ordered path (§6.6).
[12, §§6.2–6.3, 6.6–6.7, 7.13.2] [13]

A persistent read mapping needs a fence and a successful client wait
before dereferencing the record. A noncoherent persistent map requires
`CLIENT_MAPPED_BUFFER_BARRIER_BIT` before the fence. A coherent
persistent map still requires completion of the fence. Guarantee
submission when waiting, for example with a same-context
`ClientWaitSync` using `SYNC_FLUSH_COMMANDS_BIT`, and handle wait
failure. A persistently mapped result slot must stay live and must
not be overwritten while the CPU reads it. None of these options
removes the dependency of acceptance and the next interval on the
completed reduction. Independent CPU work or simulations can overlap
the wait in principle. There is little independent work in the
single-simulation loop. Revisit persistent mapping if measurements
justify its additional sync and lifetime management. [12, §§4.1,
6.2–6.3, 7.13.2]

### Odin interface and state changes

Keep shared resource ownership and transfers in `gpu.odin`. Keep
coefficient generation, RKC2 resources, dispatch sequences and
adaptation in `rkc2.odin`. The proposed layout is structural
pseudocode. Keep zero handles and nil pointers usable for destruction
after any partial creation failure.

```text
Reaction_Diffusion_Sim
    width_logical, height_logical, N_logical
    D_A, D_B, f, k: f32
    current_texture: u32
    scratch_textures: [3]u32             # Euler owns only scratch[0]
    euler_program, sampler: u32
    rkc2: RKC2_Resources

RKC2_Resources
    base_rhs, stage_program, error_program: u32
    coefficients: owned host table for degrees 2..64
    # The remaining GPU handles are present only for adaptive capability.
    reduce_program, reduction_a, reduction_b, stage_flags: u32
    adaptive: RKC2_Controller

RKC2_Controller
    cache_valid, proposal_valid: bool
    model_bits: [4]u32
    diffusion_radius, accepted_g, accepted_omega: f64
    accepted_nonzero_rhs: bool
    tolerances: RKC2_Tolerances
    proposal: f64

sim_create(settings, rkc2_capability = None) -> (sim, ok)
sim_destroy(sim)
sim_read_state(sim, A, B) -> ok
sim_write_state(sim, A, B) -> ok
sim_current_texture(sim) -> u32
sim_invalidate_rkc2_after_state_replacement(sim)

sim_integrate_euler(sim, dt: f32)
sim_integrate_rkc2_fixed(sim, h: f64, stages: int) -> RKC2_Status
sim_integrate_rkc2_adaptive(sim, time: f64, boundary: f64,
                            tolerances: RKC2_Tolerances, max_dt: f64 = +inf)
    -> RKC2_Advance

RKC2_Tolerances
    atol: [2]f64
    rtol: f64

RKC2_Advance
    time, advanced: f64
    status: RKC2_Status
    work: RKC2_Work

RKC2_Work
    accepted_steps, rejected_attempts, total_stages, max_stages
    base_rhs_evaluations, endpoint_rhs_evaluations
    stage_rhs_differences, startup_rhs_differences
    dispatches, scalar_waits
```

A table can use contiguous host-owned rows indexed by degree and
stage. It is immutable after creation. Attempt coefficients and
texture roles are local. Keep counters in the returned per-call
work record (or derive fixed counts from its submitted schedule)
rather than making measurement state part of the controller.
Use capability values `None`, `Fixed` and `Adaptive` as allocation
choices. They do not dispatch integration implicitly. Preserve the
caller's responsibility to supply a current context. Check program,
texture and buffer creation with the repository's error-handling
convention, including raw binding calls where debug wrappers consume
GL errors. Delete each owned name once after its current permutation.
Keep dimensions and rounded model parameters available to the current
application and reference comparison callers.

The adaptive public operation advances to an exact boundary. Use a
private loop for one accepted step and all retries from that base.
Expose a separate accepted-step API only when application scheduling
has a demonstrated need. The current caller owns the clock, passing
the accepted time of its current field, and uses the returned absolute
`time` as its next start. Inside the adaptive call use one FP64 clock.
A successful call returns the requested boundary, including an
immediate zero-work success at the same time. A numerical failure
reports the last accepted time and `advanced = time - call_start`,
even if earlier attempts in that call progressed. Only acceptance
mutates `Y,F`, their associated statistics and the clock. Fixed
submits one step with exactly the supplied interval and degree,
committing by submission order. Its result reports host validation
and pack failure. Fixed is a qualified-configuration path without
per-step GPU numeric checks or adaptive rejection. For fixed
qualification, use checkpoint validity and temporary stage checks
to catch finite endpoints following failed intermediates. Keep the
fixed and adaptive semantics explicit to callers.

Implement **Proposed algorithm** verbatim for adaptive interval,
degree and controller decisions. Compute $\rho_D$ in FP64 from logical
dimensions and the rounded diffusivities using the finite-grid
cosine minimum from Phase 1A. Use fresh accepted-state $g,\omega$,
the smallest degree in the experimental range satisfying the
$0.9L_m$ inequality, the inward-rounded real cap, the $1/\omega$
cap and the independent caller limit. Preserve clock rounding,
boundary splitting and the natural proposal across shortened steps
exactly as specified. Report time resolution, coefficient resolution,
invalid base, invalid startup, concentration resolution and retry
limit distinctly. Distinguish invalid inputs or resource/GL failure
from numeric rejection. No GL error or lost context is treated as an
accepted result. Finite slightly negative concentrations are possible.

Test validity before using scores. On invalid attempts shrink by
a quarter. Respect the rounding floor, separately from the
truncation test. Use the proportional factors, the one bounded
stagnation-growth retry, the no-growth-after-rejection rule and the
12-failure limit from the pseudocode. Count rejected work, leave time
unchanged on rejection, and count only attempts actually dispatched.
A real/imaginary bound is a frozen-field heuristic for the coupled
problem, with no general nonlinear stability guarantee. One edge
case for Phase 2 coverage is a stagnation retry subject to the
near-boundary split. The prescribed split can prevent the larger
proposal from producing a longer attempted interval. Keep the
Phase 1C outcome and measure whether that combination warrants
revisiting the controller policy.

A state upload or direct restoration invalidates RHS, statistics and
proposal. Invalidate before a texture replacement can occur, or
immediately after an externally ordered copy. Do the same on Euler
and fixed advances when the owner has adaptive resources. At adaptive
entry compare the four rounded model values with the cached snapshot.
A model change invalidates the cache and proposal and recomputes the
diffusion bound on initialization. Verify finite, physical rounded inputs and
valid times and tolerances at the API boundary. The initial-field
pass checks that the uploaded field and computed slope are finite,
with no extra field readback. A tolerance change resets the proposal
and repeats the probe while reusing a valid RHS and bounds. A caller
limit change only constrains future intervals. For a new trajectory
start the caller clock at its new origin. The autonomous model and
its RHS require no time tag on the textures.

### Benchmark and application integration

For benchmark experiments, add an explicit quick-mode integrator
choice parsed in `accuracy.odin` and `performance.odin`. Keep the
existing Euler default, schedule and selection. Preserve the
frozen FP32 input and independent FP64 RK4 reference and verify
their existing digests. `workloads.odin` remains the workload source.
Allow its simulation creator to request RKC2 resources. Change the
Euler call in `initial_states.odin` only for the rename. Frozen-state
development itself remains Euler, and cached payloads need no change.

Reuse checkpoint comparison and near-threshold reporting at $t=1,4,16$
over $[0,16]$. Require finite, complete trajectories and both the
existing max and RMS tier thresholds per field at every checkpoint.
For fixed RKC2 begin with the Phase 1B/1C candidate pairs and bracket
them with a small explicit list. Prefer dyadic nominal intervals
to reuse exact tick-based checkpoint scheduling. At a shortened
step keep the chosen degree and repack using the shortened interval.
Inspect the real margin and reaction cap against actual trajectory
diagnostics, and fail configurations showing unstable or invalid
stages. Mark any fixed schedule exceeding the adaptive caps and
qualify it independently. For the first quick comparison, select the
passing fixed pair with the fewest scheduled dispatches, using a
declared list order to break ties. Report that rule and measure the
selected pair afresh. A dispatch count is a screening criterion.
Subsequent exploratory timing can distinguish passing configurations
whose stages or dispatches have different costs.
For adaptive RKC2 try the three Phase 1C profiles in loose, middle,
tight order and select the first passing profile. Use the same
checkpoint calls in accuracy and timing. A local tolerance is an
input to the controller, and pass/fail comes from measured trajectory
error. Report configuration, actual errors and near-threshold results.

In `performance.odin` keep one benchmark-only restoration texture.
Each trajectory restores into the *current* handle, invokes
`sim_invalidate_rkc2_after_state_replacement`, and restarts the
controller clock at zero. The existing same-format
`CopyImageSubData` path and the issued barrier are validated on
radeonsi according to `benchmarking.md`. The spec enables same-format
copying, and its generic API synchronization covers the copy's
relationship to other API writes. The list of texture-update barrier
consumers does not expressly name `CopyImageSubData` after
incoherent shader stores. `ALL_BARRIER_BITS` combines the listed
guarantees. Validate exact restoration after recent compute writes
and role rotation on each target driver. For an incompatible driver
a pointwise compute copy with the field barriers gives a specified
image-store/fetch path. Evaluate the resulting change in restoration
cost and protocol comparability before adopting it. [12, §§7.13.2,
18.3.2]

Keep `performance.odin`'s current wall interval, timestamp boundaries,
sample calibration and median/MAD. Put reset and host invalidation
outside the integration timestamp pair. Include initialization of
the accepted RHS, the probe, all attempted steps, GPU reductions,
required scalar readbacks and actual controller decisions inside the
pair. The wall result includes restoration, submission, decision
waits and the sample-end completion wait. GPU integration timestamps
exclude restores and include intervals where the GPU waits on host
decision or submission. They do not report isolated shader duration.
The accuracy pass reads checkpoint concentrations. Timing makes the
same integration calls to reach those checkpoints.
The adaptive trajectory executes its actual controller every time.
Report latency breakdowns in diagnostic runs using additional
timestamps and host measurements, without modifying the headline
intervals. Keep the same sampling policy even though adaptive
decisions prevent queuing those attempts ahead of completion.
Do not infer speed from the number of stages or submitted commands.
[12, §4.3]

Measure actual accepted simulated time in both efficiency numerators.
Require each timed trajectory to reach all boundaries and the horizon
or report it as a failed configuration. Report accepted steps,
rejected attempts, total internal stages (sum of attempted degrees),
mean and maximum degree over attempts, full base and endpoint RHS
evaluations, direct stage differences, startup differences, GPU
dispatches and scalar waits. An RHS equivalent is one full RHS or
one direct RHS difference. Stage 1 and reconstruction are not
additional RHS equivalents. For a cold adaptive run that reuses
accepted RHS, the total is one base RHS plus one probe difference
plus the sum of degrees across all attempts. Count additional
refreshes if they occur. For fixed, sum the provided degrees.
For Euler, each accepted step counts one stage and one full RHS.
Report accepted-step MCUPS and RHS-equivalent MCUPS as descriptive
diagnostics alongside simulated time per wall/GPU second. Include
explicit field and buffer bytes separately from restoration bytes.

Use side-by-side quick output or a scratch report from the same
session, at equal workload and tier, with build and GL vendor,
renderer and version provenance and the actual method parameters.
Preserve the Euler history comparability path. `history.odin`
currently serializes a scalar Euler timestep with exact-match
integrator and timestep columns. It cannot uniquely identify a
fixed `(h,m)` pair or an adaptive policy/profile as written. Keep
the RKC2 experiments outside permanent history, including the
existing `--record` route, until schema/protocol decisions are
approved. Keep the current protocol for unchanged Euler measurements.
Reassess its version only if an eventual methodology change
invalidates historical comparisons.

Application scheduling remains deferred. Initially keep the
main loop's Euler behavior with the renamed call. Once qualified,
request adaptive resources for an adaptive application mode and
render the handle returned by `sim_current_texture` after advancement
or a failure. Track actual returned time, debit actual accepted
advance from accumulated simulated-time credit, and display the last
accepted field if a failure pauses advancement. Reset discards
credit and reinitializes time, concentrations and adaptive metadata.
Paused or minimized wall time does not build credit. Cap elapsed
wall-time credit and backlog, and bound work per frame so slow
hardware slows simulation instead of causing runaway catch-up.
A decision readback can block, so such a budget is best effort.

Hard frame-by-frame target times would repeatedly shorten steps and
can turn a resolvable change into concentration stagnation. Use exact
boundary calls for explicit targets such as benchmark checkpoints.
For interactive pacing retain credit across render frames and
allow a natural accepted step to span the render target, with a
bounded overshoot debited against later credit. Alternatively wait
until sufficient credit accrues for a natural step. A small
accepted-step entry point sharing the existing internal adaptive
loop is the likely application seam if qualification supports it.
It would use a genuine safety limit on step size and a bounded
catch-up budget, with a finite initial probe horizon, rather than
the current render-frame clock as a compulsory endpoint. Measure
the rate, render lag, retries and precision-floor cases before
selecting that policy. Keep a single context and main thread.

### Implementation sequence

1. **Name and establish ownership.** Rename the Euler shader and
   Odin names and update direct callers in `src/program/main.odin`,
   `benchmarks/rds/{accuracy,initial_states}.odin` and
   `tests/rds_gpu/main.odin`. Keep Euler math, storage footprint
   and benchmark configuration. Add explicit optional RKC2 resources
   and verify failure cleanup and awkward grid sizes. Run
   `just check`, `just test rds_cpu` and `just test rds_gpu`
   as applicable. Establish unchanged Euler results before relying
   on them as a baseline.
2. **Validate fixed RKC2.** Add `rkc2.odin`, `rkc2.comp` and the
   fixed-base mode in `rkc2_error.comp`. Check coefficients and
   packed constant-slope response against Phases 1A–1C. Temporarily
   compare each relevant GPU stage and the rounded endpoint to
   Phase 1B arithmetic and the independent FP64 RKC2 map, and
   check second-order behavior against refined FP64 RK4 above the
   FP32 floor. Cover degree 2 and wraparound permutations up to
   64, awkward and odd periodic grids, stationary and near-stationary
   fields, diffusion modes, sharp seeds, stiff crests and subnormals.
   Verify the fused fixed base against the split version. Establish
   the candidate and barrier invariants before adding adaptive
   acceptance.
3. **Complete adaptive RKC2.** Add the remaining error shader
   modes, `rkc2_reduce.comp`, sticky validation and the host
   controller. Check record layouts and reduce known synthetic
   diagnostics with partial groups, a single bad lane, localized
   errors and FP64 aggregation as an oracle. Check that rejected
   attempts preserve both accepted textures and time, and that
   subsequent retry, acceptance, explicit restoration, model
   change, tolerance change and mode switches use the right base and
   proposal. Exercise time/coefficients/rounding floors, growth
   retry, invalid startup, retry limit and partial advancement before
   failure. Validate curvature on the reaction cancellation case,
   and retain complex/nonnormal, high-frequency and sharp-transient
   controls. A valid fixed path and agreement of the device diagnostics
   with the Phase 1C contract gate adaptive qualification.
4. **Phase 4, qualify and measure.** Add quick comparison support in
   `benchmarks/rds/{accuracy,performance,main,workloads}.odin` where
   needed and verify exact restored input for every role on each
   target driver before timing. Qualify all six workloads, all
   requested tiers and the identical checkpoint calls. Use
   `just bench-accuracy rds`, existing validation and same-session
   quick measurements as extended by the experiment. Measure
   completed integration, checkpoint errors, timing drift, actual
   stage/dispatch counts, scalar round trips and resource use on
   AMD and NVIDIA where available. Retain the existing workloads,
   caches and history. Use temporary validation and scratch reports.
   Permanent tests require separate approval.
5. **Phase 5, integrate the application.** Use the measured results to
   inform application scheduling and any default integrator change.
6. **Phase 6, optimize.** Assess scalar readback overhead,
   local FP64 diagnostics and FP32 reduction sensitivity, precise
   GLSL lowering, register/shared-memory pressure, alternative
   workgroup geometries, in-place storage and fixed final-stage
   fusion. Consider formulation B, alternate coefficient upload or
   resident adaptation only if an identified bottleneck and numerical
   evidence warrant them.

Phase 1D checked the specifications, texture-role permutations for
degrees 2–64 with mode switches and rejections, and static memory
and reduction counts. Phase 2 records the first device execution below.

- [12] Khronos Group, *The OpenGL Graphics System*, 4.6 Core Profile,
  May 5, 2022. Execution and completion §§2.1, 4.1, 4.3, buffers
  §§6.2–6.3 and 6.6–6.7, block layout and shader memory §§7.6.2.2, 7.8,
  7.12–7.13, textures §§8.11, 8.17 and 11.1.3.2, image copy
  §18.3.2, compute dispatch chapter 19.
  [Core specification](https://registry.khronos.org/OpenGL/specs/gl/glspec46.core.pdf)
- [13] Khronos Group, `glMemoryBarrier` reference page and the
  original `ARB_shader_image_load_store` text.
  [Reference-page source](https://github.com/KhronosGroup/OpenGL-Refpages/blob/main/gl4/glMemoryBarrier.xml)
  [Extension specification](https://registry.khronos.org/OpenGL/extensions/ARB/ARB_shader_image_load_store.txt)
- [9] GLSL 4.60.8, the language sections cited above and the linked PDF
  in Phase 1B are also available in the
  [official HTML specification](https://registry.khronos.org/OpenGL/specs/gl/GLSLangSpec.4.60.html).

## Phase 2 · fixed-step GPU implementation and validation

Fixed RKC2 uses formulation C and the Phase 1D five-texture schedule.
The default simulation still owns two textures and compiles only Euler.
A fixed-capable owner compiles both RKC2 field programs and builds its
immutable FP64 degree table at creation. The fixed call publishes the
rounded candidate by submission order after $m+1$ dispatches and
leaves stability, accuracy and clock advancement to the caller.
It reports host input, coefficient resolution and GL submission failures
separately. The application and benchmark use Euler.

On the Radeon RX 6900 XT (Navi 21), Mesa 25.0.7-2+deb13u1 radeonsi
with LLVM 19.1.7, OpenGL 4.6 core and GLSL 4.60, all three shaders
compiled and linked. The Euler shader remained byte-identical across the
rename. Pre/post readback hashes matched on 3×3, 385×217, 4099×3 and
5×1037 through 200 steps. The existing CPU and GPU tests passed, with
identical Euler comparison diagnostics. All six Euler benchmark
workloads retained their standard and strict selections.

- The differentiated table agreed with the independent first-difference
  construction within $1.96\times10^{-13}$ relative over degrees 2–64.
  Absolute first- and second-order residuals were below
  $1.56\times10^{-14}$ and $5.22\times10^{-15}$. At $h=1$,
  the maximum packed unit-slope response discrepancy was
  $3.118\times10^{-6}$ in FP64 and $6.914\times10^{-6}$ in the GPU
  constant-slope fixture, matching Phase 1C.
- Sampled normal base RHS values, increments and candidates matched
  Phase 1B FP32 arithmetic bit for bit on this driver. Fused and split
  stage 1 agreed, including the flushed-zero underflow cases. The
  sub-ULP reaction fixture returned $-1.377500\times10^{-9}$ for
  `dQ`, agreeing with the independent FP64 difference. The trivial
  equilibrium was exact for all degrees, and the Phase 1B near-equilibrium
  state stayed at its original rounded concentration after 32 steps.
- On a 31×19 nonlinear periodic field at $t=2,m=7$, the 32-to-64
  step refinement gave RMS orders 2.026 (A) and 2.019 (B). The
  1,024- and 2,048-step FP64 RK4 references differed by $1.13\times10^{-14}$
  max. B's apparent order fell to 1.50 at 128 steps as its RMS reached
  $9.97\times10^{-8}$. The $m=64$ scale-16 checkerboard missed the
  exact RKC2 polynomial by $9.24\times10^{-7}$ at the first positive
  crest and $1.10\times10^{-5}$ at $-0.999L_{64}$, using the stencil
  and adjusted $h$. The weak damping near both points matched Phase 1B.
- The Phase 1B sharp scale-16 seed at $(h,m)=(1,27)$ reproduced the
  $0.243$ max A defect against refined RK4 and the $3.04\times10^{-7}$
  max A difference from a matched FP64 RKC2 step. This run's peak
  intermediate A was 1.00813 in both the GPU trace and an independently
  computed FP64 state recurrence. It did not reproduce the earlier
  reported 1.0832. At $(h,m)=(1/256,2)$ the GPU A max/RMS defect at $t=1$
  was $5.30\times10^{-6}/2.33\times10^{-6}$.
- Temporary tracing verified geometry, active bindings, dispatch counts
  and ownership for all degrees 2–64, including poisoned unused scratch
  at stage 2. An alternating batch with no intermediate host waits matched
  the traced sequence. State replacement, readback, immediate fragment
  sampling and the benchmark's same-format restore copy worked across
  rotations. Injected partial texture creation and storage, program
  link, host allocation and late sampler failures released acquired
  resources. An injected GL dispatch error prevented candidate publication.

The following are independently maximized over both fields and
$t=1,4,16$ against the existing digest-verified 4K FP64 RK4 caches.
Separate per-field comparisons met strict at every checkpoint.
Temporary shader instrumentation observed finite base values, RHS,
increments, implied stage states and candidates throughout these runs.
The instrumented and uninstrumented checkpoint metrics agreed.

| Scale | Nominal $(h,m)$ | Max error | RMS error |
| ---: | ---: | ---: | ---: |
| 1 | 1, 2 | 4.22e-6 | 2.49e-7 |
| 4 | 1, 7 | 4.74e-7 | 5.95e-8 |
| 8 | 1, 14 | 4.36e-7 | 5.41e-8 |
| 16 | 1, 27 | 1.67e-6 | 1.28e-7 |
| 16 | 1, 64 | 1.67e-6 | 1.28e-7 |
| 16 | 4, 53 | 6.02e-6 | 6.49e-7 |
| 16 | 6.5, 64 | 1.34e-5 | 1.42e-6 |

The 6.5 trial used steps $(1,3,6.5,5.5)$, reaching
$h\rho_D/L_{64}=0.995$ on one developed state. The sharp seed and
checkerboard results illustrate why this finding is specific to that
trajectory.

RG32F transfer preserved subnormal bits on radeonsi,
while shader arithmetic flushed subnormal inputs and products, including
the candidate addition. The fixed pack therefore rejects subnormal
`H1`, `H` or `K` as coefficient resolution failures even if their host
response would pass. Phase 3 should apply the same reasoning to its
new probe and estimator coefficients and distinguish flushing from
endpoint concentration stagnation.

A secondary check on Intel UHD 770 (ADL-S GT1) with Mesa 25.0.7 iris
found a batching-dependent stationary failure. A 17×19 scale-16
$(1,0)$ field reached $A=0.7403$ after 16 asynchronous steps at
$h=0.002,m=64$. Per-step readback or `glFlush` avoided the failure
in the tested sequences. The failure persisted with `ALL_BARRIER_BITS`
after every dispatch. The same hardware and solver passed the stationary,
stage, convergence and rotation controls using process-local Mesa 26.1.6.
The prescribed field barriers cover the producer and consumer
accesses under OpenGL 4.6 §7.13.2. The result is consistent with a
driver batching defect. Mesa 25.1.6 lists two iris fixes for compute
batch state, although the specific cause was unconfirmed. Use the
qualified AMD configuration for Phase 3 and repeat asynchronous
rotation, readback and numerical diagnostics on NVIDIA.
[OpenGL 4.6 core specification](https://registry.khronos.org/OpenGL/specs/gl/glspec46.core.pdf)
· [Mesa 25.1.6 release notes](https://docs.mesa3d.org/relnotes/25.1.6.html)

## Phase 3 · adaptive GPU implementation and validation

Adaptive RKC2 implements **Proposed algorithm** and the Phase 1D
design on the Phase 2 AMD configuration. An adaptive owner adds the
adaptive variants of both field programs, the record reducer, the two
reduction buffers and the validity buffer to the fixed allocation, at
the Phase 1D byte counts. Each field source compiles twice, as written
for fixed integration and with `ADAPTIVE` defined. An active storage
block without a bound buffer is undefined under OpenGL 4.6 §7.8, so
the fixed programs declare none and carry no barrier or validity code.
Euler and fixed RKC2 matched the Phase 2 build bit for bit on six grids
through all degrees, on fixed and adaptive owners. Dispatches and
texture footprints were unchanged. The only ISA change removed the
fixed base program's old mode test. An attempt of degree $m$ makes
$m+1$ stage dispatches, one endpoint dispatch and one reduction level
per factor of 256 records, then maps one 48-byte record. Cache and
proposal initialization add one evaluation and wait each. RHS work
is $2+\sum m$ over attempts, as in Phase 1C. The adaptive programs
used 24–32 VGPRs, no scratch and 16 waves. The record trees used their
nominal 12,288 bytes of LDS.

Refinements within the Phase 1C contract:

- The FP32 probe scale $\mathrm{fp32}(p)$ and slope scale
  $\mathrm{fp32}(0.4h_{\rm eff})$ must be normal. The FP64 curvature
  scale must be zero or normal, and each `atol` must be normal.
  Otherwise the call returns coefficient resolution or invalid input
  before GPU work. Radeonsi preserved FP64 subnormals in shader
  arithmetic and flushed FP32 subnormal products, so the FP64
  conditions are portable margins on this driver. An unbounded zero
  system with boundary $10^{300}$ fails the probe scale.
- Euler, fixed RKC2 and state uploads invalidate the cache on entry.
  A caller restoring the current texture directly calls
  `sim_invalidate_rkc2_after_state_replacement` after its copy. On a 200×120 field, restore plus invalidation
  reproduced the first adaptive trajectory, work and state bit for bit
  three times. Without the call the stale RHS and proposal were reused.
  The Euler benchmark path is unchanged and does not call it yet.

**Device diagnostics.** Base, probe and endpoint records were compared
with FP64 recomputation from read-back operands on grids from 3×3 to
256², odd and partial-group sizes, and $s=1$–16. Base RHS agreed
within $1.5\times10^{-7}$ absolute, the rounding level of the
concentrations. Reaction bounds agreed within $2\times10^{-7}$
relative. Probe scores agreed with the FP64 difference within
$10^{-6}$ relative. Endpoint error scores matched
an FP32 emulation of the shader bracket within $10^{-7}$ relative.
They matched the FP64 bracket within $6\times10^{-5}$ above 0.05.
Below $10^{-3}$, FP32 bracket cancellation reached 7% relative,
irrelevant to decisions. Rounding scores matched FP64. Candidates
equalled $\mathrm{fp32}(Y+d_m)$ bitwise. A committed endpoint RHS
equalled a fresh base RHS of the same state bitwise. GL reflection
gave the table's offsets and stride 48 in all three programs.
Synthetic reductions of 2 to 32,400 records spanning over 25 decades
matched FP64 sums within $16\cdot2^{-24}$ relative. Maxima and flags
were exact, merge overflow was flagged and the host rejected NaN,
infinite and negative fields.

**Trajectories** against refined FP64 RK4 reproduced Phase 1C
(tight unless noted):

- Reaction cancellation from forced proposal 0.25: scores 4.061 and
  1.346 were rejected and $h=0.090833$ accepted.
- 128² sharp seed through $t=4$: $s=1,4,16$ matched the steps, RHS,
  $h$ and degree statistics exactly (52, 122, 366 RHS), with errors
  within 1%. At $s=8$ one attempt chose one more stage from the FP32
  $g$ bound: 206 instead of 205 RHS, max error $1.29\times10^{-4}$.
- Near-Hopf $f=0.055$ (37 RHS, $3.70\times10^{-5}$/$1.47\times10^{-5}$)
  and the high-B seed (221 accepted, 3 rejected, 567 RHS,
  $1.46\times10^{-4}$) were identical. The growth-2 baseline controls
  took 219, 115 and 211 RHS instead of 217, 119 and 216, with errors
  within 2%.
- Checkerboard noise at $s=4,16$ had max errors below $6.5\times10^{-6}$.
  An odd 33×17 $(1,0)$ field at $s=16$ stayed exactly unchanged.

All 18 frozen-suite runs reproduced the Phase 1C step and RHS table
and the tight $h$ and degree statistics exactly, with no rejections,
strict at every checkpoint. Worst max and RMS were
$4.49\times10^{-5}$ and $9.95\times10^{-7}$. The largest rounding
score was $1.9\times10^{-4}$. The caches were byte-identical afterward.

**Ownership and failures.** A rejected attempt left the accepted
names and contents unchanged. The following attempt equalled a fresh
one bitwise, and commits permuted the five texture names. Flag-only,
NaN and infinite faults injected at every stage and at reconstruction
were rejected through the stage flag and retried at $h/4$. Stage 1
cleared the slot for the next attempt. A fault in every attempt
exhausted 12 retries without advancing. After three acceptances it
reported their time and the unpoisoned trajectory's state. Injected
creation failures at ten points and 90 create/destroy cycles left no
names, and free memory stayed flat after the driver's first-use drop.
A failed map returned the GL error with the accepted state and an
invalid cache. The work counters confirmed the reuse and
reinitialization rules for continuation, tolerance, `max_dt`, Euler,
fixed, upload, model and explicit invalidation.

**FP32 limits.**

- At $t=10^{16}$ a stationary field advanced by 4, but `max_dt` 0.3
  gave time resolution. Tolerance $(10^{-10},10^{-9})$ gave rounding
  score 9.75 and concentration resolution on the first attempt.
- The $(0.75,0)$, $f=10^{-7}$ control failed to $t=1$. Its growth
  retry from proposal 1 to `max_dt` 4 reached $t=64$ with defect
  $3.07\times10^{-7}$, as in Phase 1C.
- A 64×48 $s=4$ pattern decaying to $(1,0)$ under `max_dt` 0.37
  stopped near $t=650$ with concentration resolution. A's
  $1.1\times10^{-6}$ deficit changed by less than half an ULP per step.
  B, near $2\times10^{-36}$, did not change, consistent with flushed
  subnormal increments. Without `max_dt` the growth retry reached
  $t=5000$.
- Any forced interval below FP32 resolution fails, including the
  $10^{-15}$ remainder left by a caller clock accumulated by repeated
  addition. Exact multiples avoided it.
- Requests of $10^{-5}$ advanced to $t=0.02$ in 2,000 calls with
  $4.7\times10^{-5}$ max error against $5.5\times10^{-8}$ for one call.
  Requests of 1/60 to $t=2$ gave $8.5\times10^{-7}$, below the
  tolerance-limited $2.8\times10^{-5}$ of one call.

**Stagnation retry and split.** The retry's larger proposal passes
through the near-boundary split. From the $(0.75,0)$ control with cap
1.25 and 1.3 remaining, the stalled split step 0.65 repeated
identically before concentration resolution. With proposal 1.125 and
1.3125 remaining, the retry shrank to 0.65625. A binding `max_dt`
repeats the attempt the same way, since the inward-rounded $h$ is one
ULP below the proposal. Exempting the retry is no clear improvement.
Within 1.1 caps of the boundary the leftover fragment cannot move a
field whose split half stalled. When the halves can move, the split
lets both reach the boundary. The interaction costs one futile attempt
and can forgo one capped step before the same status, so the policy is
unchanged.

**Phase 4 requirements and risks.**

- Restoration must call the invalidation procedure.
- Callers need exact boundaries.
- Converged or dying patterns can end in concentration resolution,
  especially under `max_dt`. Application scheduling must handle that
  status.
- The cost of per-attempt scalar waits, reduction-threshold
  sensitivity in rejection-heavy runs and NVIDIA behavior remain
  unmeasured.

## Phase 4 · comparative GPU benchmarking

Measured on the RX 6900 XT (Navi 21, 128 MB Infinity Cache), Mesa 25.0.7
radeonsi, automatic DPM, idle desktop, protocol 1 sampling. `just bench rds
--integrator ...` and `just bench-accuracy rds --integrator ...` implement
the comparison; `benchmarking.md` defines the methodology.

### Frozen-suite selections

Fixed candidates (`RKC2_FIXED_CANDIDATES`) cover h = 1, 2, 4 and 6 (6.5 at
s = 16) with the smallest degree satisfying $h(\rho_D+g)\le0.9L_m$, plus
the shortest m = 2 and 3 steps at s = 1. Configurations past the adaptive
controller's limits ($h\omega\le1$, so $h\le4.2$, or m = 64 under its
safety margin) are marked `*`; they are qualified only by the accuracy
evaluation, which checks every checkpoint.

- Every candidate passed strict on every workload. Temporary stage-validity
  readbacks found no nonfinite stage and no stage outside the accepted
  envelope (A ∈ [0.28, 1], B ∈ [~0, 0.44]), so each tier selects the same
  fixed configuration: (6, 5)* at s = 1, (6, 17)* at s = 4, (6, 33)* at s = 8
  and (6.5, 64)* at s = 16, all four steps (24, 72, 136, 260 dispatches).
  Worst strict ratio 0.87 (4K s = 1, A max).
- Adaptive selects loose everywhere, at every tier: 21, 21, 21, 62, 137 and
  265 RHS equivalents with 7–10 blocking waits and no rejections, as in
  Phase 1C. Worst strict ratio 0.45.
- Euler's selections and errors are unchanged: 1.1875/s² at relaxed and
  standard, and 0.25 at s = 1 under strict.

**Dispatches are a good runtime proxy.** Exploratory timing of every
fixed candidate ranked them by dispatch count at all six workloads. The
selections beyond the adaptive limits are only 0–3.5% faster than h = 4,
and h = 2 is 20–30% slower than both.

### Recorded-length rates

Each figure is the median sim time per second over three RKC2 runs and four
Euler runs. The runs were interleaved: all integrators, then each
integrator alone, then all integrators again. Spread across runs was below
3.5%, and Euler was within 1% of history. Selections are tier-independent,
except Euler at strict s = 1.

| workload | Euler wall | fixed wall | adaptive wall | fixed/E | adaptive/E | adaptive/fixed |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 256² s1 | 525 185 | 293 741 | 14 729 | 0.56 | 0.028 | 0.050 |
| 1024² s1 | 64 989 | 29 250 | 6 041 | 0.45 | 0.093 | 0.21 |
| 4K s1 | 8 044 | 1 008 | 689 | 0.13 | 0.086 | 0.68 |
| 4K s4 | 617.2 | 297.6 | 281.5 | 0.48 | 0.46 | 0.95 |
| 4K s8 | 156.3 | 153.1 | 132.6 | 0.98 | 0.85 | 0.87 |
| 4K s16 | 39.64 | 82.58 | 71.96 | 2.08 | 1.82 | 0.87 |

GPU-time ratios are within 0.01–0.02 of the wall ratios. Against strict
Euler at s = 1 (131 003, 15 781 and 2 059), fixed RKC2 is 2.24×, 1.85× and
0.49× and adaptive 0.11×, 0.38× and 0.33×.

Production memory is 2 textures for Euler, 5 for fixed RKC2 and 5 plus
reduction buffers for adaptive RKC2: 126.6, 316.4 and 318.0 MiB at 4K.

### Why RKC2's RHS savings do not become runtime

**4K stages are DRAM-bound (measured).** With random data and GPU
timestamps:

- An RKC2 stage costs 1.16–1.30× an Euler step while its five-field working
  set fits the 128 MB Infinity Cache (up to 1448²).
- Beyond the cache it costs 4.3–5.7×: 768 µs against 137 µs at 3840×2160.
  That is about 40 B/cell, or 332 MB per stage, at roughly 430 GB/s.
- In the benchmark, one 4K RHS equivalent costs 757 µs (fixed) or 839 µs
  (adaptive), against 117 µs per Euler step.

So at 4K RKC2 needs about 6.5× fewer RHS evaluations than Euler to break
even:

- s = 8 has 6.5× fewer (863 against 132) and breaks even.
- s = 16 has 13.5× fewer and is 2.1× faster.
- Smaller s cannot.

The traffic estimate is inferred from the timing; no counters were read.

**Adaptive overhead is latency (measured).** Each attempt adds one endpoint
RHS and a record reduction, then a blocking map. Separately timed loose
trajectories showed:

- GPU-idle gaps of 47–690 µs per wait, totalling 0.3–6.2 ms per trajectory.
- No more than 11 µs of host work after any map.

The gaps are GPU-side restart latency; its cause was not isolated. At 256²
the waits dominate: the benchmark's adaptive trajectory takes 1.09 ms,
against 0.03 ms for fixed RKC2.

A best-of-5 standalone loop measured 0.54 ms. That difference was not
investigated; clocks dropping at the low GPU occupancy are a hypothesis.
At 4K the waits and endpoint evaluations cost adaptive 5–13% of fixed
RKC2's rate.

**Tolerance profiles are non-monotonic in runtime (measured).** The
runtime follows the controller's work, not the tolerance. At 4K s = 8 the
middle profile (6 steps, 126 RHS) is faster than loose (7, 137). At 1024²
tight is the slowest.

### Sharp transients (supplementary, scratch)

The Phase 1B sharp seed was tiled 128-periodic on 1024² and 4096×2048 at
s = 1, 4 and 16, with checkpoints at t = 1 and 4.

- References were CPU FP64 RK4 at h = 1/(16s²). The difference from
  h = 1/(8s²) was at most 7.7×10⁻⁷.
- Euler candidates ran from 1.1875/s² down to 1/64 s².
- Fixed candidates were h = 2⁻ᵉ, with the minimal m, from h = 1 down to
  2⁻¹².
- Every tile matched bitwise and there were no rejections.

The transient forces fixed RKC2 to keep its smallest required step for the
whole run. Adaptive RKC2 grows the step after the transient. Work and wall
rates at relaxed and standard:

| case | Euler | fixed | adaptive |
| --- | --- | --- | --- |
| s1 1024², relaxed | 64 RHS, 4 138 | 2⁻², 32 RHS, 4 513 | loose 20 RHS, 1 063 |
| s1 1024², standard | none passes | 2⁻³, 64 RHS, 2 273 | tight 52 RHS, 414 |
| s4 4096×2048, standard | 512 RHS, 66.6 | 2⁻⁴ m2, 128 RHS, 38.6 | middle 79 RHS, 43.9 |
| s16 1024², standard | 863 RHS, 295 | 2⁻⁷ m3, 1 536 RHS, 95.1 | middle 259 RHS, 178 |
| s16 4096×2048, standard | 863 RHS, 38.7 | 2⁻⁷ m3, 1 536 RHS, 3.29 | middle 259 RHS, 15.1 |

- At s = 16 adaptive does 5–6× less work than fixed and is 1.7–4.6×
  faster.
- Fixed is faster at s = 1, and at s = 4 on 1024², where its few stages
  cost less than the adaptive waits. At s = 4 on 4096×2048 adaptive is
  14–15% faster.
- Euler still wins 9 of the 12 tier, grid and s cases. The transient holds
  fixed RKC2 near Euler's step. At s = 16, adaptive's 3.3× RHS saving does
  not cover its stage cost and waits.
- Fixed RKC2 FP32 error grows again below h ≈ 2⁻⁸ from rounding
  accumulation, as Phase 1B found.

### Restoration

Restoring the reset texture into the current texture is bit-exact into all
five RKC2 texture roles. Restored trajectories after rotation reproduced
the work and final state of an uploaded trajectory for all 18
integrator–workload pairs.

A pure-reaction 64² blob ran with tolerance 10⁻⁵/10⁻⁴ for 220 steps with 3
rejections. Restored after those rejections, it repeated its work and final
state bit for bit. `sim_invalidate_rkc2_after_state_replacement` is
required.

### Recommendations

- **Application.** Keep Euler for mild stiffness: s ≤ 8 at 4K, and every
  in-cache grid run at relaxed or standard accuracy. Fixed RKC2 pays off at
  4K from s ≈ 16, and on in-cache grids at accuracy beyond Euler's largest
  step, such as strict at s = 1. Adaptive RKC2 is worth its latency only
  where the required step changes substantially, such as transients at
  high s, and then only once the grid is large enough to hide the waits.
- **Optimization.** At 4K the limit is the five-field memory traffic, not
  RHS count. The waits limit small grids. Neither was attempted in Phase 4.
- **History.** Before RKC2 is recorded, the history needs columns for the
  stage count or degree, the nominal h, the adaptive profile and its
  tolerances, and the dispatch and wait counts. The `dt` and work columns
  also need meanings that hold for every integrator. Adding columns changes
  the schema, so it needs approval. A protocol bump is needed only if Euler's
  timing semantics change.

## RKC2 stencil symmetry (2026-12)

The periodic nine-point operator assigns equal weights within the four axial
and four diagonal offsets. Permuting the grid by translations, either axial
reflection or a half turn commutes with it. Quarter turns and diagonal
reflections act on a square grid, and transposition maps a rectangle to its
swapped dimensions at the same cell spacing. The cell-local Gray–Scott
reaction commutes with the same maps. This is equivariance of the evolution.
A state fixed by one of the maps therefore preserves that symmetry. The
square lattice supplies no arbitrary-angle rotation symmetry.

Adjacent pairs partition the axial cross along one diagonal and partition the
diagonal offsets along rows. Only identity and the half turn preserve both
trees among the square's eight orientations. Changing the pairs can change
the rounded result even with exact neighbor-minus-center subtractions. With
opposite pairs, every lattice orientation only swaps operands of additions
within a pair or swaps the two pairs. The weights still multiply the same
groups. Bitwise symmetry of the resulting local operations assumes
commutative rounded addition, consistent handling of zeros and subnormals,
and a compiler that honors the source ordering and precision. The existing
`precise` variables protect the grouping and prevent contraction of the
probe's individually rounded products and subtractions. This argument
covers finite, valid stages and identical scalar coefficients.
[GLSL 4.60 §4.9](https://registry.khronos.org/OpenGL/specs/gl/GLSLangSpec.4.60.pdf)

### Fixed integration and accuracy

Temporary variants differed only in the three pair sums. On the RX 6900 XT,
radeonsi Mesa 25.0.7 and LLVM 19.1.7, fixed opposite pairs preserved every
sampled symmetry and passed every tested equivariance comparison bit for bit.
Tests used orbit copies in FP32, asymmetric developed crops, sharp seeds,
and a slow homogeneous control. Scales were 1, 4, 8 and 16, with square and
transposed rectangular grids, odd partial workgroups and periodic shifts
across tile boundaries. The batch included degrees 2–64. Selective readbacks
compared the base RHS, every increment and reconstruction at degrees 2 and 64.
Their reconstructed fields matched the asynchronously submitted runs.

- On the symmetric 127² scale-1 crop at $(h,m)=(0.5,2)$ the original base RHS
  already broke symmetry. After one full step the B max/RMS was
  $1.49\times10^{-8}/5.19\times10^{-10}$ and A matched. At $t=1024$ A was
  $5.96\times10^{-7}/1.18\times10^{-7}$ and B
  $5.07\times10^{-7}/8.93\times10^{-8}$. The nonsymmetric crop's reflection
  reached $8.94\times10^{-7}/1.06\times10^{-7}$ in A and
  $8.05\times10^{-7}/7.96\times10^{-8}$ in B. Both variants matched bit for
  bit under the half turn and translations. A 23×19 repeating tile stayed
  exact. The larger $(4,4)$ step reached $1.91\times10^{-6}$ max A defect
  on a symmetric 131² crop under adjacent pairs.
- The 145² sharp scale-16 seed at $(0.5,27)$ had first-step max/RMS symmetry
  defects of $1.19\times10^{-7}/1.04\times10^{-8}$ in A and
  $5.96\times10^{-8}/3.37\times10^{-9}$ in B under adjacent pairs. On the
  scale-1 symmetric crop, one deliberate $2^{-22}$ A and $2^{-24}$ B
  perturbation was measurable initially and had decayed to bitwise symmetry
  by $t=1024$ with opposite pairs. Adjacent-pair defects remained.
- Independent FP64 RKC2 used differentiated Chebyshev polynomials, full RHS
  evaluations and the state recurrence on each matched schedule. At scale 1
  and $(0.5,2)$, one-step A RMS was $1.53\times10^{-8}$ either way, with
  final increment RMS moving from $8.23\times10^{-10}$ to $8.35\times10^{-10}$.
  At $t=1024$ the A max/RMS went from $1.43\times10^{-6}/1.57\times10^{-7}$
  to $1.25\times10^{-6}/1.52\times10^{-7}$ and B RMS from
  $1.19\times10^{-7}$ to $1.14\times10^{-7}$. The gradient-rich 31×19
  RK4 comparison at $t=2$ gave orders 2.025/1.996 with 16 to 32 steps, and
  its two RK4 refinements agreed to $2.7\times10^{-15}$ max.
- On a rich periodic 113×109 scale-16 crop with $(4,53)$, A RMS at $t=64$
  fell from $2.91\times10^{-7}$ to $5.39\times10^{-8}$, and B RMS from
  $1.66\times10^{-7}$ to $2.39\times10^{-8}$. At $t=1024$ the decaying
  crop's A max/RMS was $8.72\times10^{-7}/4.72\times10^{-7}$ versus
  $8.73\times10^{-7}/4.73\times10^{-7}$. A full FP64 step rounded to FP32
  after each reconstruction gave $4.72\times10^{-7}$ RMS too. A rich
  scale-4 crop at $(2,10)$ had $3.32\times10^{-8}$ A RMS either way at
  $t=1024$. These controls show persistent storage bias without the
  Euler-sized loss of accidental dithering. The $(0.75,0)$ control with
  $f=10^{-7}$ stalled at $h=0.25$ in both variants and missed the exact A
  solution by $1.60\times10^{-6}$ at $t=64$. Both variants also held a
  $2^{-22}$ checkerboard at the degree-27 positive crest after 16 steps,
  when FP64 RKC2 had decayed it to $1.07\times10^{-7}$. Weak attenuation and
  reconstruction quantization remain independent limitations.

### Adaptive equivariance and reductions

A single simulation uses uniform coefficients, so its spatial symmetry held
bit for bit at every sampled checkpoint with opposite pairs, including the
scale-16 sharp seed, the repeating tile and the scale-1 developed crop to
$t=128$. The developed crop's adjacent-pair A and B max/RMS at $t=128$ were
$1.79\times10^{-7}/3.75\times10^{-8}$ and
$1.19\times10^{-7}/2.41\times10^{-8}$. Across separate transformed runs,
initial RHS and per-cell probe and same-step endpoint records matched bit
for bit with opposite pairs. The developed crop matched all 152 steps,
packed coefficients and checkpoint fields across all eight orientations and
the shift. Some other pairs only agreed numerically. On a 71×53 smooth
RMS-controlled field the accepted counts and degrees matched through 516
attempts to $t=128$, but $h$ differed by up to $3.67\times10^{-4}$ after
the trajectories evolved and up to 511 coefficient packs changed. Final
A and B RMS differences were at most $6.30\times10^{-8}$ and
$8.26\times10^{-9}$. A replay of the same accepted schedule made the shifted
fields bitwise equal. On the scale-16 sharp seed, reflections and rotations
matched bitwise, while a shift gave different packs and up to one stored ULP
in the concentrations. Independently accumulated adaptive accuracy was
similar: the scale-1 sharp seed's A max/RMS against refined RK4 at $t=16$
went from $9.763\times10^{-5}/9.321\times10^{-6}$ to
$9.757\times10^{-5}/9.318\times10^{-6}$. Against their own FP64 RKC2
schedules at $t=128$, the developed crop's A RMS went from
$4.95\times10^{-8}$ to $6.07\times10^{-8}$ and the seed's from
$4.18\times10^{-8}$ to $3.68\times10^{-8}$.

The local 16×16 and global 256-record trees were reproduced on the CPU and
matched 60 GPU reductions bit for bit using synthetic and captured records.
Reflections of aligned lanes can just exchange tree branches. Quarter
turns, partial tiles, translations and arbitrary group permutations can
reassociate the sums. Maxima and flag ORs matched in all finite,
nonoverflowing controls. Permuting actual probe and endpoint records
changed squared sums by up to $1.88\times10^{-7}$ relative. A controlling
RMS score is about half as sensitive in relative terms. Maxima dominated
the developed scale-1 probe and its first error score, while RMS dominated
the broad smooth control. Host FP64 accumulation of the already computed
FP32 contributions made both traced fields bitwise equivariant in the
sampled scale-1 and scale-8 rechecks. At scale 8, attempted or accepted
times still differed by up to $2.42\times10^{-13}$, with the same packs.
A separate source of host variation is the ordered product in the
diffusion radius. Transposing 7×5 changed the scale-16 initial probe
interval by about $4.34\times10^{-19}$.

Tuned diagnostics expose discrete decisions that ordinary cases did not:

- With the same first attempted $h=0.25$ on the broad field, transpose moved
  the error score from $1.0000000324$ to $1$, avoiding one rejection. Both
  reached $t=1$ with five accepted steps and differed by $2.38\times10^{-7}$
  max A. Rounding scores of $1$ and $1.0000000324$ under a shift accepted or
  rejected the same $h=0.002$ first attempt. Both eventually reported
  concentration resolution, at $t=0.002$ and $t=0$ respectively.
- With an unforced startup and tolerances tuned to a degree boundary, reflection
  moved the initial step from $0.8848038951$ to $0.8848038721$ and the
  selected degree from 3 to 2. Both trajectories reached $t=4$ in two
  acceptances and differed by $1.93\times10^{-5}$ max A. This fell to
  $3.28\times10^{-6}$ by $t=128$. These controls establish actual decision
  sensitivity. The ordinary trajectories through $t=128$ gave no comparable
  divergence.

The broad control uses coordinates $X=x/71$, $Y=y/53$, with A initialized
to $0.68+0.010\cos(2\pi X)+0.013\sin(2\pi Y)$ and B to
$0.23+0.009\cos(2\pi(2X+Y))+0.013\sin(2\pi X)$ before FP32 rounding.
Shared atol/rtol pairs for the error, rounding and degree boundaries were
$(1.22257863126\times10^{-8},1.22257863126\times10^{-6})$,
$(2.47210282460\times10^{-10},2.47210282460\times10^{-8})$ and
$(0.002821395114444712,0.2821395114444712)$. Probe and endpoint reduction
precision merits a separate decision if bitwise equality of independent
adaptive schedules becomes a requirement. Begin with FP64 accumulation of
the existing terms and check the cost and the residual host arithmetic.
Exact schedule equality would need a stronger guarantee than FP64.

### Qualification and decision

All 28 fixed candidates and 18 adaptive profile/workload combinations
requalified against the existing FP64 RK4 caches at strict. At all three
tiers, fixed selected $(6,5)$ at scale 1, $(6,17)$ at 4, $(6,33)$ at 8,
and $(6.5,64)$ at 16. Adaptive selected the loose profile everywhere. Work
matched, including zero benchmark rejections, 20–256 fixed or 21–265
adaptive RHS equivalents per selected trajectory, 24–260 or 38–301
dispatches and zero or 7–10 scalar waits. The selected worst max/RMS over
both fields stayed $8.7181\times10^{-5}/1.9590\times10^{-6}$ fixed and
$4.4921\times10^{-5}/9.9500\times10^{-7}$ adaptive at the shown precision.
Across all evaluated candidates and profiles, worst-checkpoint max metrics
changed by at most $2.98\times10^{-8}$ and RMS metrics by at most
$1.34\times10^{-10}$.

Quick screening preceded recorded-length ABBA runs at standard on all six
workloads, with identical fixed schedules and actual adaptive integration.
Means of the run medians changed by −0.70% to +0.58% wall and −0.71% to
+0.48% GPU integration efficiency for fixed, and −0.70% to +1.23% wall
and −0.63% to +1.20% GPU for adaptive. The 256² fixed recheck in the reverse
order gave +0.16% wall and +0.14% GPU, consistent with the first round's
run-to-run drift. Adopt opposite pairs in the stage, full RHS and startup
probe stencils. Keep the current controller and reduction trees.

Revalidate on NVIDIA with stage and probe bit comparisons, cross-workgroup
shifts, adaptive near-threshold controls and identical-schedule timings.
The bitwise claims are device observations, with a mathematical argument
for the field arithmetic under the assumptions above. The long-horizon
runs covered selected crops and seeds, with no claim about systematic
fidelity or adaptive behavior beyond those horizons.
