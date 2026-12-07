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
`gpu/integrate.comp` under `src/rds/`, and `benchmarks/rds/{workloads,initial_states}.odin`.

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
written grouping. As an intermediate option, two pairs each summed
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
  as fallback. Retain shared GPU simulation ownership, separate
  integrator-specific procedures and explicit Euler and RKC2
  naming. The eventual shader rename is `integrate.comp` to
  `euler.comp`.

- [10] R. A. Trompert and J. G. Verwer, *A static-regridding
  method for two-dimensional parabolic partial differential equations*,
  Applied Numerical Mathematics 8, 65–90 (1991), §§6–7.
  [CWI full text](https://ir.cwi.nl/pub/1597/1597D.pdf)
- [11] L. F. Shampine, B. P. Sommeijer and J. G. Verwer,
  *IRKC: An IMEX solver for stiff diffusion–reaction PDEs*,
  JCAM 196, 485–497 (2006).
  [Journal record](https://doi.org/10.1016/j.cam.2005.09.014)
