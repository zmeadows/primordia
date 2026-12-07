package main

import "core:fmt"
import "core:os"

// Increment when the measurement methodology changes in a way that invalidates
// historical comparisons: the workloads, initial states, references, accuracy
// evaluation, timestep candidates, schedules, timing boundaries, sampling or
// statistics. Not when an integrator's implementation changes, which history
// exists to compare.
PROTOCOL_VERSION :: 1

Summary :: struct {
	median, mad: f64,
}

fatal :: proc(format: string, args: ..any) -> ! {
	fmt.eprintfln(format, ..args)
	os.exit(1)
}

// The first argument selects a mode; without one, the benchmark measures
// performance in quick mode. `just bench-record` passes the batch file, Git
// commit and tag before the remaining arguments.
main :: proc() {
	mode := os.args[1] if len(os.args) > 1 else ""
	switch {
	case mode == "--prepare":
		prepare_initial_states(os.args[2:])
	case mode == "--reference" && len(os.args) >= 3:
		prepare_references(os.args[2:])
	case mode == "--accuracy":
		evaluate_accuracy(os.args[2:])
	case mode == "--record" && len(os.args) >= 5:
		measure_performance(os.args[5:], Recording{os.args[2], os.args[3], os.args[4]})
	case mode == "--reference" || mode == "--record":
		fatal(
			"Use `just bench rds`, `just bench-record rds`, `just bench-prepare rds`, `just bench-reference rds` or `just bench-accuracy rds`.",
		)
	case:
		measure_performance(os.args[1:], nil)
	}
}
