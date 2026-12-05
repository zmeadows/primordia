# Benchmarking

Changing the RDS suite's compilation context changed throughput with identical
integrator source. The original investigation flagged integer division and
remainder code generation, with the cause still unresolved (`d457145`). Check
the generated hot loop before attributing similar shifts to integrator changes.

Just 1.40 could leave sampling running after SIGTERM to the launcher alone.
Publishing in a subsequent recipe prevents that interrupted invocation from
updating history even if the child finishes (`1c11cea`).

In one protocol v1 reference suite at `98a33ea` on an i5-12600K, the five smaller
grids converged near the minimum duration. The three largest hit the 60-second
cap after 209–324 samples, with the farther interval endpoints still about 1%
from their medians. Timing drift or serial correlation can undermine interval
coverage even when the interval narrows.
