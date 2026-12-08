package main

import "primordia:rds"
import rds_cpu "primordia:rds/cpu"

import "core:crypto/hash"
import "core:encoding/hex"
import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import sysinfo "core:sys/info"
import "core:time"

// The error of concentrations V against U over logical cells, for each field
// separately: max = max |U - V| and rms = sqrt(sum (U - V)^2 / N), in FP64.
Field_Error :: struct {
	max, rms: f64,
}

Concentration_Error :: struct {
	A, B: Field_Error,
}

// Logical concentrations in row-major order.
Concentrations :: struct {
	A, B: []f64,
}

// Fails on unequal lengths and on nonfinite concentrations, differences or
// metrics, rather than discarding them.
compare_fields :: proc(U, V: []f64) -> (error: Field_Error, problem: string) {
	if len(U) != len(V) do return {}, fmt.tprintf("field lengths %d and %d differ", len(U), len(V))

	sum_squares := 0.0
	for i in 0 ..< len(U) {
		if math.is_nan(U[i]) || math.is_inf(U[i]) || math.is_nan(V[i]) || math.is_inf(V[i]) {
			return {}, fmt.tprintf("nonfinite concentration in cell %d", i)
		}
		difference := abs(U[i] - V[i])
		if math.is_inf(difference) do return {}, fmt.tprintf("nonfinite difference in cell %d", i)

		error.max = max(error.max, difference)
		sum_squares += difference * difference
	}
	error.rms = math.sqrt(sum_squares / f64(len(U)))

	if math.is_nan(error.rms) || math.is_inf(error.rms) do return {}, "nonfinite RMS error"
	return error, ""
}

compare_concentrations :: proc(U, V: Concentrations) -> (error: Concentration_Error, problem: string) {
	if error.A, problem = compare_fields(U.A, V.A); problem != "" do return {}, fmt.tprintf("A: %s", problem)
	if error.B, problem = compare_fields(U.B, V.B); problem != "" do return {}, fmt.tprintf("B: %s", problem)
	return error, ""
}

// A reference is the FP64 CPU solution of a workload's initial-value problem
// at the comparison checkpoints: fixed-timestep classical RK4 from the frozen
// FP32 initial state and the canonical FP32 coefficients, both promoted
// exactly to FP64.
//
// Independent trajectories are integrated at h0 = 1 / s^2, h0 / 2, h0 / 4 and
// h0 / 8, and the first whose max and RMS differences from its predecessor are
// within budget for both fields at every checkpoint is stored, unextrapolated.
// The differences are empirical evidence of convergence, not bounds on the
// error. The budgets are a tenth of the strict accuracy thresholds.
//
// Increment when the integration method or the acceptance policy changes.
REFERENCE_POLICY_VERSION :: 1
REFERENCE_INTEGRATOR :: "cpu_f64_classical_rk4"
REFERENCE_DIRECTORY :: "benchmarks/cache/rds/references"

REFERENCE_LEVELS :: 4
REFERENCE_MAX_ERROR :: 1e-5
REFERENCE_RMS_ERROR :: 1e-6

#assert(COMPARISON_CHECKPOINTS[len(COMPARISON_CHECKPOINTS) - 1] == COMPARISON_HORIZON)

// Concentrations at each of COMPARISON_CHECKPOINTS.
Trajectory :: [len(COMPARISON_CHECKPOINTS)]Concentrations

trajectory_make :: proc(N: int) -> (trajectory: Trajectory) {
	for &checkpoint in trajectory {
		checkpoint.A = make([]f64, N)
		checkpoint.B = make([]f64, N)
	}
	return
}

trajectory_delete :: proc(trajectory: Trajectory) {
	for checkpoint in trajectory {
		delete(checkpoint.A)
		delete(checkpoint.B)
	}
}

within_reference_budget :: proc(error: Field_Error) -> bool {
	return 0 <= error.max && error.max <= REFERENCE_MAX_ERROR && 0 <= error.rms && error.rms <= REFERENCE_RMS_ERROR
}

// Level L takes s^2 2^L steps per unit time. The workloads' spatial scales are
// powers of two, so the timestep is exact and its steps reach every
// checkpoint exactly; integration checks this.
reference_step :: proc(workload: Workload, level: int) -> (h: f64, steps_per_unit: int) {
	steps_per_unit = workload.s * workload.s << uint(level)
	return 1 / f64(steps_per_unit), steps_per_unit
}

// A reference is one file in the frozen initial-state layout: an ASCII header
// of newline-terminated lines, ending with the line "end", followed directly
// by the payload. The payload holds, for each checkpoint in ascending time,
// width * height A values and then as many B values, as little-endian IEEE 754
// binary64 in row-major order from row 0.
//
// The header begins with the identity below, which a loaded file must match
// exactly, including the digest of the frozen initial state it was integrated
// from. Next come the measurements, the payload's SHA-256 digest, and
// generation provenance, which loading ignores. Hexadecimal FP64 bit patterns
// are exact; decimals are for reading.
reference_path :: proc(workload: Workload) -> string {
	return fmt.tprintf("%s/%s.bin", REFERENCE_DIRECTORY, workload_name(workload))
}

reference_identity :: proc(workload: Workload, initial_state_digest: string) -> string {
	D_A, D_B, f, k := workload_coefficients(workload)
	h0, _ := reference_step(workload, 0)

	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintln(&b, "primordia rds reference")
	fmt.sbprintln(&b, "format 1")
	fmt.sbprintln(&b, "payload A then B at each checkpoint, f64 little-endian, row-major from row 0")
	fmt.sbprintfln(&b, "workload %s", workload_name(workload))
	fmt.sbprintfln(&b, "width %d", workload.width)
	fmt.sbprintfln(&b, "height %d", workload.height)
	fmt.sbprintfln(&b, "spatial_scale %d", workload.s)
	fmt.sbprintfln(&b, "model %s", MODEL)
	fmt.sbprintfln(&b, "D_A 0x%016x %v", transmute(u64)f64(D_A), f64(D_A))
	fmt.sbprintfln(&b, "D_B 0x%016x %v", transmute(u64)f64(D_B), f64(D_B))
	fmt.sbprintfln(&b, "f 0x%016x %v", transmute(u64)f64(f), f64(f))
	fmt.sbprintfln(&b, "k 0x%016x %v", transmute(u64)f64(k), f64(k))
	fmt.sbprintfln(&b, "initial_state_sha256 %s", initial_state_digest)
	fmt.sbprintfln(&b, "policy %d", REFERENCE_POLICY_VERSION)
	fmt.sbprintfln(&b, "integrator %s, fixed timestep", REFERENCE_INTEGRATOR)
	fmt.sbprintfln(&b, "horizon %v", COMPARISON_HORIZON)
	fmt.sbprint(&b, "checkpoints")
	for t in COMPARISON_CHECKPOINTS do fmt.sbprintf(&b, " %v", t)
	fmt.sbprintln(&b)
	fmt.sbprintfln(&b, "initial_timestep 0x%016x %v", transmute(u64)h0, h0)
	fmt.sbprintfln(&b, "refinement halving, at most %d levels, successive-solution differences", REFERENCE_LEVELS)
	fmt.sbprintfln(
		&b,
		"budget max 0x%016x %v, rms 0x%016x %v",
		transmute(u64)f64(REFERENCE_MAX_ERROR),
		REFERENCE_MAX_ERROR,
		transmute(u64)f64(REFERENCE_RMS_ERROR),
		REFERENCE_RMS_ERROR,
	)
	return strings.to_string(b)
}

// The accepted level and its differences from the preceding level, one line
// per checkpoint and field. The text is derived from these values alone.
reference_measurements :: proc(
	workload: Workload,
	level: int,
	convergence: [len(COMPARISON_CHECKPOINTS)]Concentration_Error,
) -> string {
	h, steps_per_unit := reference_step(workload, level)

	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintfln(&b, "accepted_level %d", level)
	fmt.sbprintfln(&b, "accepted_timestep 0x%016x %v", transmute(u64)h, h)
	fmt.sbprintfln(&b, "accepted_steps %d", int(COMPARISON_HORIZON) * steps_per_unit)
	for t, c in COMPARISON_CHECKPOINTS {
		LINE :: "difference t %v %s max 0x%016x %.3e rms 0x%016x %.3e"
		A, B := convergence[c].A, convergence[c].B
		fmt.sbprintfln(&b, LINE, t, "A", transmute(u64)A.max, A.max, transmute(u64)A.rms, A.rms)
		fmt.sbprintfln(&b, LINE, t, "B", transmute(u64)B.max, B.max, transmute(u64)B.rms, B.rms)
	}
	return strings.to_string(b)
}

// Lowercase hexadecimal SHA-256 of the payload bytes.
reference_digest :: proc(trajectory: Trajectory) -> string {
	ctx: hash.Context
	hash.init(&ctx, .SHA256)
	for checkpoint in trajectory {
		hash.update(&ctx, slice.to_bytes(checkpoint.A))
		hash.update(&ctx, slice.to_bytes(checkpoint.B))
	}
	digest: [32]byte
	hash.final(&ctx, digest[:])
	return string(hex.encode(digest[:], context.temp_allocator))
}

Reference :: struct {
	trajectory:           Trajectory,
	level:                int, // the number of halvings of h0
	timestep:             f64,
	steps:                int, // RK4 steps to the horizon
	convergence:          [len(COMPARISON_CHECKPOINTS)]Concentration_Error, // differences from the preceding level
	initial_state_digest: string,
	digest:               string,
	file_bytes:           int,
}

// Reads and validates the reference of the frozen initial state with the given
// digest. On failure, returns a description of why the file is missing,
// stale, incompatible or corrupt. The caller owns the trajectory.
load_reference :: proc(workload: Workload, initial_state_digest: string) -> (reference: Reference, problem: string) {
	path := reference_path(workload)
	if !os.exists(path) do return {}, "missing"

	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil do return {}, fmt.tprintf("unreadable: %v", read_err)
	defer delete(data)

	identity := reference_identity(workload, initial_state_digest)
	text := string(data)
	if !strings.has_prefix(text, identity) do return {}, header_mismatch(identity, text)
	measured := text[len(identity):]

	// Parse the measured values, then require the text to be exactly what
	// those values produce, which checks the timestep and step count lines.
	lines := measured
	level_line, _ := strings.split_lines_iterator(&lines)
	level, level_ok := strconv.parse_int(strings.trim_prefix(level_line, "accepted_level "), 10)
	if !level_ok || level < 1 || level >= REFERENCE_LEVELS {
		return {}, fmt.tprintf("corrupt header: accepted level line %q", level_line)
	}
	for _ in 0 ..< 2 do _, _ = strings.split_lines_iterator(&lines)
	for c in 0 ..< len(COMPARISON_CHECKPOINTS) {
		for error in ([2]^Field_Error{&reference.convergence[c].A, &reference.convergence[c].B}) {
			line, _ := strings.split_lines_iterator(&lines)
			fields := strings.fields(line, context.temp_allocator)
			if len(fields) != 10 do return {}, fmt.tprintf("corrupt header: difference line %q", line)
			max_bits, max_ok := strconv.parse_u64_of_base(strings.trim_prefix(fields[5], "0x"), 16)
			rms_bits, rms_ok := strconv.parse_u64_of_base(strings.trim_prefix(fields[8], "0x"), 16)
			if !max_ok || !rms_ok do return {}, fmt.tprintf("corrupt header: difference line %q", line)
			error^ = {transmute(f64)max_bits, transmute(f64)rms_bits}
		}
	}
	expected := reference_measurements(workload, level, reference.convergence)
	if !strings.has_prefix(measured, expected) do return {}, header_mismatch(expected, measured)
	for t, c in COMPARISON_CHECKPOINTS {
		convergence := reference.convergence[c]
		if !within_reference_budget(convergence.A) || !within_reference_budget(convergence.B) {
			return {}, fmt.tprintf("recorded differences at t = %v exceed the budgets", t)
		}
	}

	rest := measured[len(expected):]
	digest_line, _ := strings.split_lines_iterator(&rest)
	if !strings.has_prefix(digest_line, DIGEST_KEY) do return {}, "corrupt header: no content digest"
	recorded_digest := digest_line[len(DIGEST_KEY):]

	// Skip provenance.
	for {
		line, more := strings.split_lines_iterator(&rest)
		if !more do return {}, "corrupt header: no end line"
		if line == "end" do break
	}

	N := workload.width * workload.height
	payload_bytes := 2 * len(COMPARISON_CHECKPOINTS) * N * size_of(f64)
	if len(rest) != payload_bytes {
		return {}, fmt.tprintf("corrupt payload: %d bytes, expected %d", len(rest), payload_bytes)
	}

	reference.trajectory = trajectory_make(N)
	payload := transmute([]byte)rest
	for checkpoint in reference.trajectory {
		for field in ([2][]f64{checkpoint.A, checkpoint.B}) {
			payload = payload[copy(slice.to_bytes(field), payload):]
		}
	}
	reference.digest = reference_digest(reference.trajectory)

	if reference.digest != recorded_digest {
		problem = fmt.tprintf("corrupt payload: content digest %s, recorded %s", reference.digest, recorded_digest)
	} else {
		for t, c in COMPARISON_CHECKPOINTS {
			if i, finite := find_nonfinite(reference.trajectory[c].A, reference.trajectory[c].B); !finite {
				problem = fmt.tprintf("nonfinite concentration at t = %v in cell %d", t, i)
				break
			}
		}
	}
	if problem != "" {
		trajectory_delete(reference.trajectory)
		return {}, problem
	}

	h, steps_per_unit := reference_step(workload, level)
	reference.level = level
	reference.timestep = h
	reference.steps = int(COMPARISON_HORIZON) * steps_per_unit
	reference.initial_state_digest = initial_state_digest
	reference.file_bytes = len(data)
	return reference, ""
}

// Integrates successively halved timesteps until a trajectory is accepted,
// then publishes it. Fails if no level is accepted.
generate_reference :: proc(workload: Workload, initial_state: Initial_State, git_commit: string, replace: bool) {
	name := workload_name(workload)
	start := time.tick_now()

	settings := rds.Reaction_Diffusion_Settings {
		diffusion = {r = DIFFUSION_RATIO, s = f64(workload.s)},
		fk = {f = f64(FEED_RATE), k = f64(KILL_RATE)},
		dims = [2]int{workload.width, workload.height},
		// Every trajectory starts from the frozen state instead.
		init = proc(_: rds.Reaction_Diffusion_Settings, A, B: []f64) -> bool {
			slice.fill(A, 1)
			slice.fill(B, 0)
			return true
		},
		seed = 0,
	}
	sim, created := rds_cpu.sim_create(settings)
	if !created do fatal("Could not create the %s CPU simulation", name)
	defer rds_cpu.sim_destroy(&sim)

	// The shared model derives these; the workload must not change with it.
	D_A, D_B, f, k := workload_coefficients(workload)
	if sim.D_A != f64(D_A) || sim.D_B != f64(D_B) || sim.f != f64(f) || sim.k != f64(k) {
		fatal("CPU simulation coefficients differ from the promoted %s workload coefficients", name)
	}
	if sim.width_logical != workload.width || sim.height_logical != workload.height {
		fatal("CPU simulation dimensions differ from the %s workload", name)
	}

	N := workload.width * workload.height
	initial := Concentrations{make([]f64, N), make([]f64, N)}
	defer delete(initial.A)
	defer delete(initial.B)
	for i in 0 ..< N {
		initial.A[i] = f64(initial_state.A[i])
		initial.B[i] = f64(initial_state.B[i])
	}

	// Only the current and preceding levels are kept: each level overwrites
	// the storage of the level before its predecessor.
	previous := trajectory_make(N)
	defer trajectory_delete(previous)
	current := trajectory_make(N)
	defer trajectory_delete(current)

	convergence: [len(COMPARISON_CHECKPOINTS)]Concentration_Error
	accepted := false
	level := 0
	for ; level < REFERENCE_LEVELS; level += 1 {
		h, steps_per_unit := reference_step(workload, level)
		fmt.printfln(
			"  level %d: h = %v, %d RK4 steps to t = %v",
			level,
			h,
			int(COMPARISON_HORIZON) * steps_per_unit,
			COMPARISON_HORIZON,
		)
		level_start := time.tick_now()

		rds_cpu.sim_write_state(&sim, initial.A, initial.B)
		step := 0
		for t, c in COMPARISON_CHECKPOINTS {
			checkpoint_step := int(t * f64(steps_per_unit))
			if f64(checkpoint_step) * h != t do fatal("%s timestep %v does not reach t = %v exactly", name, h, t)
			for ; step < checkpoint_step; step += 1 {
				rds_cpu.sim_integrate_rk4(&sim, h)
			}

			rds_cpu.sim_read_state(&sim, current[c].A, current[c].B)
			if i, finite := find_nonfinite(current[c].A, current[c].B); !finite {
				fatal("%s level %d produced a nonfinite concentration at t = %v in cell %d", name, level, t, i)
			}
		}
		fmt.printfln("  level %d: integrated in %.2f s", level, time.duration_seconds(time.tick_since(level_start)))

		if level > 0 {
			accepted = true
			for t, c in COMPARISON_CHECKPOINTS {
				problem: string
				convergence[c], problem = compare_concentrations(previous[c], current[c])
				if problem != "" do fatal("%s level %d at t = %v: %s", name, level, t, problem)

				within_budget := within_reference_budget(convergence[c].A) && within_reference_budget(convergence[c].B)
				accepted &&= within_budget
				fmt.printfln(
					"    t = %-2v  A max %.3e rms %.3e  B max %.3e rms %.3e  %s",
					t,
					convergence[c].A.max,
					convergence[c].A.rms,
					convergence[c].B.max,
					convergence[c].B.rms,
					"within budget" if within_budget else "exceeds budget",
				)
			}
			fmt.printfln("  level %d: %s", level, "accepted" if accepted else "rejected")
			if accepted do break
		}

		previous, current = current, previous
	}

	if !accepted {
		h, _ := reference_step(workload, REFERENCE_LEVELS - 1)
		b := strings.builder_make(context.temp_allocator)
		fmt.sbprintf(&b, "%s reference did not converge in %d levels; at h = %v:", name, REFERENCE_LEVELS, h)
		for t, c in COMPARISON_CHECKPOINTS {
			field_names := [2]string{"A", "B"}
			for error, field in ([2]Field_Error{convergence[c].A, convergence[c].B}) {
				if within_reference_budget(error) do continue
				fmt.sbprintf(
					&b,
					"\n  t = %v, %s: max difference %.3e (budget %v), rms %.3e (budget %v)",
					t,
					field_names[field],
					error.max,
					REFERENCE_MAX_ERROR,
					error.rms,
					REFERENCE_RMS_ERROR,
				)
			}
		}
		fatal("%s", strings.to_string(b))
	}

	run_utc, _ := time.time_to_rfc3339(time.now(), allocator = context.temp_allocator)
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, reference_identity(workload, initial_state.digest))
	strings.write_string(&b, reference_measurements(workload, level, convergence))
	fmt.sbprintfln(&b, "%s%s", DIGEST_KEY, reference_digest(current))
	fmt.sbprintfln(&b, "generated_utc %s", run_utc)
	fmt.sbprintfln(&b, "generation_seconds %.2f", time.duration_seconds(time.tick_since(start)))
	fmt.sbprintfln(&b, "cpu %s", strings.trim_space(sysinfo.cpu_name()))
	fmt.sbprintfln(&b, "odin %s:%s", ODIN_VERSION, ODIN_VERSION_HASH)
	fmt.sbprintfln(&b, "git_commit %s", git_commit)
	fmt.sbprintln(&b, "end")
	header := strings.to_string(b)

	parts: [1 + 2 * len(Trajectory)][]byte
	parts[0] = transmute([]byte)header
	for checkpoint, c in current {
		parts[1 + 2 * c] = slice.to_bytes(checkpoint.A)
		parts[2 + 2 * c] = slice.to_bytes(checkpoint.B)
	}
	publish_cache_file(REFERENCE_DIRECTORY, reference_path(workload), parts[:], replace)
}

// Generates the selected workloads' missing references and validates existing
// ones. Arguments are the Git commit for provenance, then workloads to
// prepare, all by default; --replace regenerates and replaces their
// references. Initial states are never generated here, and no graphics
// context is created.
prepare_references :: proc(args: []string) {
	git_commit := args[0]
	selected, replace := select_workloads(args[1:])

	for workload, i in WORKLOADS {
		if !selected[i] do continue
		free_all(context.temp_allocator)

		name := workload_name(workload)
		path := reference_path(workload)
		start := time.tick_now()

		initial_state, initial_problem := load_initial_state(workload)
		if initial_problem != "" {
			fatal(
				"%s initial state %s: %s\nRun `just bench-prepare rds%s %s` to prepare it.",
				name,
				initial_state_path(workload),
				initial_problem,
				"" if initial_problem == "missing" else " --replace",
				name,
			)
		}
		defer delete(initial_state.A)
		defer delete(initial_state.B)

		status := "reused"
		if replace || !os.exists(path) {
			status = "replaced" if os.exists(path) else "generated"
			fmt.printfln("\n%s: generating reference", name)
			generate_reference(workload, initial_state, git_commit, replace)
		}

		// Generated references are read back too, which validates the published file.
		reference, problem := load_reference(workload, initial_state.digest)
		if problem != "" {
			fatal(
				"%s reference %s: %s\nRun `just bench-reference rds --replace %s` to regenerate it deliberately.",
				name,
				path,
				problem,
				name,
			)
		}
		defer trajectory_delete(reference.trajectory)

		fmt.printfln("\n%s: %s in %.1f s", name, status, time.duration_seconds(time.tick_since(start)))
		fmt.printfln(
			"  accepted       level %d, h = %v, %d RK4 steps to t = %v",
			reference.level,
			reference.timestep,
			reference.steps,
			COMPARISON_HORIZON,
		)
		for t, c in COMPARISON_CHECKPOINTS {
			convergence := reference.convergence[c]
			fmt.printfln(
				"  t = %-2v         A max %.3e rms %.3e  B max %.3e rms %.3e",
				t,
				convergence.A.max,
				convergence.A.rms,
				convergence.B.max,
				convergence.B.rms,
			)
		}
		fmt.printfln("  initial state  sha256 %s", reference.initial_state_digest)
		fmt.printfln("  reference      sha256 %s", reference.digest)
		fmt.printfln("  file           %s (%.1f MiB)", path, f64(reference.file_bytes) / (1 << 20))
	}
}
