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
is a robustness heuristic. Its tolerances and coefficient evaluation
should be assessed separately for Primordia. [2, lines 275, 380–381] [7, §3.5]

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

## Subsequent research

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
