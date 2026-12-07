package main

import "primordia:graphics"
import "primordia:rds"
import rds_gpu "primordia:rds/gpu"

import "core:crypto/hash"
import "core:encoding/hex"
import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"

import gl "vendor:OpenGL"

// Every workload starts from a developed pattern rather than from its seeds:
// the seeded field is evolved to t = 500 by the production GPU integrator, and
// the FP32 result is frozen on disk. Development need not be reproducible
// across GPUs or drivers, so a state is identified by its content, never
// regenerated implicitly, and serves unchanged on any GPU.
//
// Increment when the seed construction or the development procedure changes.
// A regenerated state with different content is a different initial-value
// problem, whatever its version.
INITIAL_STATE_VERSION :: 1
INITIAL_STATE_DIRECTORY :: "benchmarks/cache/rds/initial_states"

DEVELOPMENT_TIME :: 500

// A developed pattern has patterned and unpatterned regions; development that
// collapses to a homogeneous state leaves one of them nearly empty.
PATTERNED_B_THRESHOLD :: 0.05
MIN_REGION_FRACTION :: 0.1

// Forward Euler at the production timestep 0.5 / s^2. The timestep is a power
// of two, exact in FP32, so the steps reach DEVELOPMENT_TIME exactly.
development_step :: proc(workload: Workload) -> (dt: f32, steps: int) {
	s2 := workload.s * workload.s
	return f32(0.5 / f64(s2)), DEVELOPMENT_TIME * 2 * s2
}

// Seeds a smooth disc in some blocks of a tiling of the physical plane, and
// sets every other cell to the trivial equilibrium A = 1, B = 0.
//
// The spatial scale s is the number of cells per physical unit. Cell (x, y)
// covers the physical square [x / s, (x + 1) / s) x [y / s, (y + 1) / s) and is
// sampled at its center ((x + 0.5) / s, (y + 0.5) / s). The plane is tiled
// with 16 x 16-unit blocks of 16s x 16s cells; block (bx, by) is centered at
// (16 bx + 8, 16 by + 8). A block is seeded when the SplitMix64 hash of its
// coordinates is a multiple of 4. With rho the physical distance from the
// block center, its seed has weight w = 1 for rho <= 4, w = cos^2(pi/2 (rho - 4) / 4)
// for 4 < rho < 8 and w = 0 beyond, and sets A = 1 - w/2 and B = w/4,
// evaluated in FP64 and rounded to FP32.
//
// Seeds therefore have the same physical size and spacing at every scale, and
// every grid crops one physical field. A seed vanishes before its block's
// edges, and only blocks lying wholly inside the grid are seeded, so the field
// is smooth across the periodic boundaries.
seed_initial_state :: proc(workload: Workload, A, B: []f32) {
	BLOCK_UNITS :: 16
	SEEDED_ONE_IN :: 4
	CORE_RADIUS :: 4.0
	TAPER_WIDTH :: 4.0

	W, H, s := workload.width, workload.height, workload.s
	block_cells := BLOCK_UNITS * s

	slice.fill(A, 1)
	slice.fill(B, 0)

	for by in 0 ..< H / block_cells {
		for bx in 0 ..< W / block_cells {
			z := (u64(bx) | u64(by) << 32) + 0x9e3779b97f4a7c15
			z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
			z = (z ~ (z >> 27)) * 0x94d049bb133111eb
			z ~= z >> 31
			if z % SEEDED_ONE_IN != 0 do continue

			center_x := f64(BLOCK_UNITS * bx) + BLOCK_UNITS / 2
			center_y := f64(BLOCK_UNITS * by) + BLOCK_UNITS / 2

			for y in by * block_cells ..< (by + 1) * block_cells {
				for x in bx * block_cells ..< (bx + 1) * block_cells {
					dx := (f64(x) + 0.5) / f64(s) - center_x
					dy := (f64(y) + 0.5) / f64(s) - center_y
					rho := math.sqrt(dx * dx + dy * dy)

					w := 0.0
					if rho <= CORE_RADIUS {
						w = 1
					} else if rho < CORE_RADIUS + TAPER_WIDTH {
						c := math.cos(0.5 * math.PI * (rho - CORE_RADIUS) / TAPER_WIDTH)
						w = c * c
					}

					i := y * W + x
					A[i] = f32(1 - w / 2)
					B[i] = f32(w / 4)
				}
			}
		}
	}
}

// Replaces A and B, row-major, with the developed FP32 state.
develop_initial_state :: proc(workload: Workload, A, B: []f32) {
	name := workload_name(workload)

	settings := rds.Reaction_Diffusion_Settings {
		diffusion = rds.Diffusion_Explicit{r = DIFFUSION_RATIO, s = f64(workload.s)},
		fk = rds.Feed_Kill_Rate_Explicit{f = f64(FEED_RATE), k = f64(KILL_RATE)},
		dims = [2]int{workload.width, workload.height},
		// Initializers cannot receive the spatial scale; the seeds replace this state below.
		init = proc(w, h: int, A, B: []f64) {
			slice.fill(A, 1)
			slice.fill(B, 0)
		},
	}
	sim, created := rds_gpu.sim_create(settings)
	if !created do fatal("Could not create the %s GPU simulation", name)
	defer rds_gpu.sim_destroy(&sim)

	// The shared model derives these; the workload must not change with it.
	D_A, D_B, f, k := workload_coefficients(workload)
	if sim.D_A != D_A || sim.D_B != D_B || sim.f != f || sim.k != k {
		fatal("GPU simulation coefficients differ from the %s workload", name)
	}

	seed_initial_state(workload, A, B)
	if !rds_gpu.sim_write_state(&sim, A, B) do fatal("Could not upload the %s seeds", name)

	dt, steps := development_step(workload)
	if f64(dt) * f64(steps) != DEVELOPMENT_TIME {
		fatal("%s development does not reach t = %v", name, DEVELOPMENT_TIME)
	}
	for _ in 0 ..< steps {
		rds_gpu.sim_integrate(&sim, dt)
	}

	if !rds_gpu.sim_read_state(&sim, A, B) do fatal("Could not read the developed %s state", name)
	if err := gl.GetError(); err != gl.NO_ERROR {
		fatal("OpenGL error %#x while developing the %s state", err, name)
	}
}

// A frozen state is one file: an ASCII header of newline-terminated lines,
// ending with the line "end", followed directly by the payload. The payload
// holds width * height A values and then as many B values, as little-endian
// IEEE 754 binary32 in row-major order from row 0, the solvers' logical cell
// order.
//
// The header begins with the workload identity below, which a loaded file must
// match exactly. Next comes the SHA-256 digest of the payload, which
// identifies the actual initial values, and then generation provenance, which
// loading ignores. Hardware, drivers and builds are deliberately absent from
// the identity: a state generated on one machine serves every other.
#assert(ODIN_ENDIAN == .Little)

initial_state_path :: proc(workload: Workload) -> string {
	return fmt.tprintf("%s/%s.bin", INITIAL_STATE_DIRECTORY, workload_name(workload))
}

initial_state_identity :: proc(workload: Workload) -> string {
	D_A, D_B, f, k := workload_coefficients(workload)
	dt, steps := development_step(workload)

	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintln(&b, "primordia rds initial state")
	fmt.sbprintln(&b, "format 1")
	fmt.sbprintln(&b, "payload A then B, f32 little-endian, row-major from row 0")
	fmt.sbprintfln(&b, "workload %s", workload_name(workload))
	fmt.sbprintfln(&b, "width %d", workload.width)
	fmt.sbprintfln(&b, "height %d", workload.height)
	fmt.sbprintfln(&b, "spatial_scale %d", workload.s)
	fmt.sbprintln(&b, "model gray_scott, nine-point mehrstellen laplacian, periodic")
	// Hexadecimal FP32 bit patterns are the exact coefficients; decimals are for reading.
	fmt.sbprintfln(&b, "D_A 0x%08x %v", transmute(u32)D_A, D_A)
	fmt.sbprintfln(&b, "D_B 0x%08x %v", transmute(u32)D_B, D_B)
	fmt.sbprintfln(&b, "f 0x%08x %v", transmute(u32)f, f)
	fmt.sbprintfln(&b, "k 0x%08x %v", transmute(u32)k, k)
	fmt.sbprintfln(&b, "initial_condition smooth_hashed_seeds, version %d", INITIAL_STATE_VERSION)
	fmt.sbprintfln(
		&b,
		"development gpu_f32_forward_euler, dt 0x%08x %v, %d steps to t = %v",
		transmute(u32)dt,
		dt,
		steps,
		DEVELOPMENT_TIME,
	)
	return strings.to_string(b)
}

DIGEST_KEY :: "content_sha256 "

// Lowercase hexadecimal SHA-256 of the payload bytes.
concentration_digest :: proc(A, B: []f32) -> string {
	ctx: hash.Context
	hash.init(&ctx, .SHA256)
	hash.update(&ctx, slice.to_bytes(A))
	hash.update(&ctx, slice.to_bytes(B))
	digest: [32]byte
	hash.final(&ctx, digest[:])
	return string(hex.encode(digest[:], context.temp_allocator))
}

Initial_State :: struct {
	A, B:       []f32,
	digest:     string,
	file_bytes: int,
}

// Reads and validates a frozen state. On failure, returns a description of why
// the file is missing, incompatible or corrupt. The caller owns A and B.
load_initial_state :: proc(workload: Workload) -> (state: Initial_State, problem: string) {
	path := initial_state_path(workload)
	if !os.exists(path) do return {}, "missing"

	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil do return {}, fmt.tprintf("unreadable: %v", read_err)
	defer delete(data)

	identity := initial_state_identity(workload)
	text := string(data)
	if !strings.has_prefix(text, identity) {
		// Name the first differing line; the header is short.
		expected, found := identity, text
		for expected_line in strings.split_lines_iterator(&expected) {
			found_line, _ := strings.split_lines_iterator(&found)
			if expected_line != found_line {
				return {}, fmt.tprintf("incompatible header: found %q, expected %q", found_line, expected_line)
			}
		}
		return {}, "incompatible header"
	}

	rest := text[len(identity):]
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
	payload_bytes := 2 * N * size_of(f32)
	if len(rest) != payload_bytes {
		return {}, fmt.tprintf("corrupt payload: %d bytes, expected %d", len(rest), payload_bytes)
	}

	state.A = make([]f32, N)
	state.B = make([]f32, N)
	copy(slice.to_bytes(state.A), rest[:N * size_of(f32)])
	copy(slice.to_bytes(state.B), rest[N * size_of(f32):])
	state.digest = concentration_digest(state.A, state.B)
	state.file_bytes = len(data)

	if state.digest != recorded_digest {
		problem = fmt.tprintf("corrupt payload: content digest %s, recorded %s", state.digest, recorded_digest)
	} else if i, finite := find_nonfinite(state.A, state.B); !finite {
		problem = fmt.tprintf("nonfinite concentration in cell %d", i)
	}
	if problem != "" {
		delete(state.A)
		delete(state.B)
		return {}, problem
	}
	return state, ""
}

find_nonfinite :: proc(A, B: []f32) -> (index: int, finite: bool) {
	for i in 0 ..< len(A) {
		if math.is_nan(A[i]) || math.is_inf(A[i]) || math.is_nan(B[i]) || math.is_inf(B[i]) {
			return i, false
		}
	}
	return 0, true
}

// Writes a complete file beside the destination, then publishes it with one
// link or rename, so the destination is either absent, the old state or the
// whole new state. Without replace, an existing file is never overwritten.
publish_initial_state :: proc(workload: Workload, A, B: []f32, provenance: string, replace: bool) {
	path := initial_state_path(workload)

	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, initial_state_identity(workload))
	fmt.sbprintfln(&b, "%s%s", DIGEST_KEY, concentration_digest(A, B))
	strings.write_string(&b, provenance)
	fmt.sbprintln(&b, "end")
	header := strings.to_string(b)

	if err := os.make_directory_all(INITIAL_STATE_DIRECTORY); err != nil && err != .Exist {
		fatal("Could not create %s: %v", INITIAL_STATE_DIRECTORY, err)
	}
	file, create_err := os.create_temp_file(INITIAL_STATE_DIRECTORY, ".partial-*")
	if create_err != nil do fatal("Could not create a file in %s: %v", INITIAL_STATE_DIRECTORY, create_err)
	partial := strings.clone(os.name(file), context.temp_allocator)
	defer os.remove(partial)

	write_err: os.Error
	for bytes in ([?][]byte{transmute([]byte)header, slice.to_bytes(A), slice.to_bytes(B)}) {
		if write_err == nil do _, write_err = os.write(file, bytes)
	}
	if write_err == nil do write_err = os.sync(file)
	if close_err := os.close(file); write_err == nil do write_err = close_err
	if write_err != nil do fatal("Could not write %s: %v", partial, write_err)

	publish_err: os.Error
	if replace {
		publish_err = os.rename(partial, path)
	} else {
		publish_err = os.link(partial, path)
	}
	if publish_err != nil do fatal("Could not publish %s: %v", path, publish_err)
}

// Generates the selected workloads' missing states and validates existing
// ones. Arguments name workloads to prepare, all by default; --replace
// regenerates and replaces their states.
prepare_initial_states :: proc(args: []string) {
	selected := make([]bool, len(WORKLOADS))
	defer delete(selected)
	replace := false
	for arg in args {
		if arg == "--replace" {
			replace = true
			continue
		}
		index := -1
		for workload, i in WORKLOADS {
			if arg == workload_name(workload) do index = i
		}
		if index < 0 {
			names := make([dynamic]string, context.temp_allocator)
			for workload in WORKLOADS do append(&names, workload_name(workload))
			fatal("Unknown workload %q. Workloads: %s", arg, strings.join(names[:], ", ", context.temp_allocator))
		}
		selected[index] = true
	}
	if !slice.contains(selected, true) do slice.fill(selected, true)

	window := graphics.context_create()
	if window == nil do os.exit(1)
	defer graphics.context_destroy(window)

	gl_vendor := string(gl.GetString(gl.VENDOR))
	gl_renderer := string(gl.GetString(gl.RENDERER))
	gl_version := string(gl.GetString(gl.VERSION))
	fmt.printfln("GPU: %s; %s; %s", gl_vendor, gl_renderer, gl_version)

	for workload, i in WORKLOADS {
		if !selected[i] do continue
		free_all(context.temp_allocator)

		name := workload_name(workload)
		path := initial_state_path(workload)
		dt, steps := development_step(workload)
		start := time.tick_now()

		status := "reused"
		if replace || !os.exists(path) {
			status = "replaced" if os.exists(path) else "generated"

			N := workload.width * workload.height
			A := make([]f32, N)
			defer delete(A)
			B := make([]f32, N)
			defer delete(B)
			develop_initial_state(workload, A, B)

			if index, finite := find_nonfinite(A, B); !finite {
				fatal("%s development produced a nonfinite concentration in cell %d", name, index)
			}
			patterned := patterned_fraction(B)
			if patterned < MIN_REGION_FRACTION || patterned > 1 - MIN_REGION_FRACTION {
				fatal("%s did not develop a pattern: patterned fraction %.4f", name, patterned)
			}

			run_utc, _ := time.time_to_rfc3339(time.now(), allocator = context.temp_allocator)
			provenance := fmt.tprintf(
				"generated_utc %s\ngl_vendor %s\ngl_renderer %s\ngl_version %s\n",
				run_utc,
				gl_vendor,
				gl_renderer,
				gl_version,
			)
			publish_initial_state(workload, A, B, provenance, replace)
		}

		// Generated states are read back too, which validates the published file.
		state, problem := load_initial_state(workload)
		if problem != "" {
			fatal(
				"%s initial state %s: %s\nRun `just bench-prepare rds --replace %s` to regenerate it deliberately.",
				name,
				path,
				problem,
				name,
			)
		}
		defer delete(state.A)
		defer delete(state.B)

		A_min, A_max, _ := slice.min_max(state.A)
		B_min, B_max, _ := slice.min_max(state.B)
		fmt.printfln("\n%s: %s in %.1f s", name, status, time.duration_seconds(time.tick_since(start)))
		fmt.printfln("  grid         %d x %d cells, spatial scale %d", workload.width, workload.height, workload.s)
		fmt.printfln("  development  %d forward Euler steps, dt = %v, to t = %v", steps, dt, DEVELOPMENT_TIME)
		fmt.printfln("  A range      [%.6f, %.6f]", A_min, A_max)
		fmt.printfln("  B range      [%.6f, %.6f]", B_min, B_max)
		fmt.printfln("  patterned    %.4f of cells have B > %v", patterned_fraction(state.B), PATTERNED_B_THRESHOLD)
		fmt.printfln("  sha256       %s", state.digest)
		fmt.printfln("  file         %s (%.1f MiB)", path, f64(state.file_bytes) / (1 << 20))
	}
}

patterned_fraction :: proc(B: []f32) -> f64 {
	patterned := 0
	for b in B {
		if b > PATTERNED_B_THRESHOLD do patterned += 1
	}
	return f64(patterned) / f64(len(B))
}
