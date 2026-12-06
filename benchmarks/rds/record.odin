package main

/*
import "core:encoding/csv"
import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import sysinfo "core:sys/info"

// Increment when the measurement methodology changes materially,
// not for integrator optimizations under the same measurement contract.
PROTOCOL_VERSION :: 1

CSV_HEADER :: "timestamp_utc,git_commit,git_tag,protocol_version,width,height,dt,warmup_steps,bench_steps,samples,elapsed_sec,converged,mcups_median,mcups_mad,mcups_ci_lower,mcups_ci_upper,p_median,p_mad,p_ci_lower,p_ci_upper,compiler_version,cpu,cpu_affinity,nice\n"

// Quick comparisons only use these columns, after validating CSV_HEADER.
Column :: enum {
	Timestamp,
	Commit,
	Tag,
	Protocol,
	Width,
	Height,
	Dt,
	Warmup_Steps,
	Bench_Steps,
	MCUPS_Median = 12,
	Compiler = 20,
	CPU,
	Affinity,
	Nice,
}

Record_Options :: struct {
	path, timestamp, commit, tag: string,
	compiler, cpu, affinity:      string,
	nice:                         int,
}

// The private --record invocation receives provenance from the Just recipe.
// Git and date supply the commit and UTC timestamp formats used in the CSV.
parse_record_options :: proc(args: []string) -> Record_Options {
	if len(args) == 1 {
		return {}
	}
	if len(args) != 10 || args[1] != "--record" {
		fmt.eprintln("Invalid benchmark arguments. Use `just bench rds` or `just bench-record rds`.")
		os.exit(2)
	}

	path, timestamp, commit, tag := args[2], args[3], args[4], args[5]
	compiler, cpu, affinity := args[6], args[7], args[8]
	nice, nice_ok := strconv.parse_int(strings.trim_space(args[9]), 10)
	if path == "" || timestamp == "" || commit == "" || compiler == "" || cpu == "" || affinity == "" || !nice_ok {
		fmt.eprintln("Invalid benchmark recording destination or provenance. Use `just bench-record rds`.")
		os.exit(2)
	}
	return {path, timestamp, commit, tag, compiler, cpu, affinity, nice}
}

// The returned rows use the temporary allocator and live for the quick suite.
read_reference :: proc() -> [][]string {
	HISTORY_PATH :: "benchmarks/history/rds.csv"
	context.allocator = context.temp_allocator
	data, read_err := os.read_entire_file(HISTORY_PATH, context.allocator)
	if read_err == .Not_Exist {
		fmt.println("Reference: no recorded RDS suite (history file missing)")
		return nil
	}
	if read_err != nil {
		fmt.printfln("Reference unavailable: could not read %s (%v)", HISTORY_PATH, read_err)
		return nil
	}

	records, csv_err := csv.read_all_from_string(string(data))
	header, _ := strings.split(strings.trim_suffix(CSV_HEADER, "\n"), ",")
	if csv_err != nil || len(records) == 0 || !slice.equal(records[0], header) {
		fmt.printfln("Reference unavailable: malformed benchmark history in %s", HISTORY_PATH)
		return nil
	}
	if len(records) == 1 {
		fmt.println("Reference: no recorded RDS suite")
		return nil
	}

	// Publication appends a complete batch. Use the final contiguous suite,
	// including when the same commit was measured in earlier batches.
	last := records[len(records) - 1]
	start := len(records) - 1
	for start > 1 && slice.equal(records[start - 1][:Column.Tag], last[:Column.Tag]) {
		start -= 1
	}
	latest := records[start:]

	timestamp, commit, tag := last[Column.Timestamp], last[Column.Commit], last[Column.Tag]
	compiler, cpu, affinity := last[Column.Compiler], last[Column.CPU], last[Column.Affinity]
	nice, nice_ok := strconv.parse_int(last[Column.Nice], 10)
	if timestamp == "" || commit == "" || compiler == "" || cpu == "" || affinity == "" || !nice_ok {
		fmt.println("Reference unavailable: invalid provenance in the latest RDS suite")
		return nil
	}
	provenance := [?]string{timestamp, commit, tag, compiler, cpu, affinity}
	for field in provenance {
		if strings.contains_any(field, "\r\n\x1b") {
			fmt.println("Reference unavailable: invalid provenance in the latest RDS suite")
			return nil
		}
	}
	for row in latest {
		if !slice.equal(row[Column.Tag:Column.Width], last[Column.Tag:Column.Width]) ||
		   !slice.equal(row[Column.Compiler:], last[Column.Compiler:]) {
			fmt.println("Reference unavailable: inconsistent provenance in the latest RDS suite")
			return nil
		}
	}

	short_commit := commit[:min(len(commit), 7)]
	if tag != "" {
		fmt.printfln("Reference: %s (%s, %s)", tag, short_commit, timestamp)
	} else {
		fmt.printfln("Reference: %s (%s)", short_commit, timestamp)
	}
	protocol, protocol_ok := strconv.parse_int(last[Column.Protocol], 10)
	if !protocol_ok || protocol != PROTOCOL_VERSION {
		fmt.eprintln("Warning: the latest RDS suite has an incompatible reference protocol.")
		return nil
	}

	// The built-in version omits packaging suffixes such as "-nightly".
	compiler_matches := compiler == "odin version " + ODIN_VERSION
	if ODIN_VERSION_HASH != "" {
		compiler_matches = strings.has_suffix(compiler, ":" + ODIN_VERSION_HASH)
	}
	process, _ := os.process_info(os.get_pid(), {.Priority}, context.allocator)
	defer os.free_process_info(process, context.allocator)
	if !compiler_matches ||
	   cpu != sysinfo.cpu_name() ||
	   affinity != os.get_env("default_cpu", context.allocator) ||
	   .Priority not_in process.fields ||
	   nice != process.priority {
		fmt.eprintfln(
			"Warning: reference environment differs or could not be verified (%s, %s, affinity %s, nice %d).",
			compiler,
			cpu,
			affinity,
			nice,
		)
	}
	return latest
}

// Zero indicates a missing, ambiguous, or unusable comparison.
reference_median :: proc(rows: [][]string, result: Benchmark_Result) -> f64 {
	match: []string
	for row in rows {
		width, width_ok := strconv.parse_int(row[Column.Width], 10)
		height, height_ok := strconv.parse_int(row[Column.Height], 10)
		if !width_ok || !height_ok || width <= 0 || height <= 0 {
			return 0
		}
		if width == result.width && height == result.height {
			if match != nil {
				return 0
			}
			match = row
		}
	}
	if match == nil {
		return 0
	}

	dt, dt_ok := strconv.parse_f64(match[Column.Dt])
	warmup, warmup_ok := strconv.parse_int(match[Column.Warmup_Steps], 10)
	steps, steps_ok := strconv.parse_int(match[Column.Bench_Steps], 10)
	median, median_ok := strconv.parse_f64(match[Column.MCUPS_Median])
	if dt_ok &&
	   dt == result.dt &&
	   warmup_ok &&
	   warmup == result.warmup_steps &&
	   steps_ok &&
	   steps == result.bench_steps &&
	   median_ok &&
	   median > 0 &&
	   median <= math.F64_MAX {
		return median
	}
	return 0
}

write_batch :: proc(record: Record_Options, results: []Benchmark_Result) {
	batch := strings.builder_make()
	defer strings.builder_destroy(&batch)
	if _, err := strings.write_string(&batch, CSV_HEADER); err != nil {
		fmt.panicf("Could not serialize benchmark CSV header: %v", err)
	}

	writer: csv.Writer
	csv.writer_init(&writer, strings.to_writer(&batch))
	for result in results {
		mcups_lower, mcups_upper, p_lower, p_upper: string
		if result.has_interval {
			mcups_lower = fmt.tprintf("%.17g", result.mcups.ci[0])
			mcups_upper = fmt.tprintf("%.17g", result.mcups.ci[1])
			p_lower = fmt.tprintf("%.17g", result.p.ci[0])
			p_upper = fmt.tprintf("%.17g", result.p.ci[1])
		}
		row := [?]string {
			record.timestamp,
			record.commit,
			record.tag,
			fmt.tprintf("%d", PROTOCOL_VERSION),
			fmt.tprintf("%d", result.width),
			fmt.tprintf("%d", result.height),
			fmt.tprintf("%.17g", result.dt),
			fmt.tprintf("%d", result.warmup_steps),
			fmt.tprintf("%d", result.bench_steps),
			fmt.tprintf("%d", result.samples),
			fmt.tprintf("%.17g", result.elapsed_sec),
			fmt.tprintf("%t", result.converged),
			fmt.tprintf("%.17g", result.mcups.median),
			fmt.tprintf("%.17g", result.mcups.mad),
			mcups_lower,
			mcups_upper,
			fmt.tprintf("%.17g", result.p.median),
			fmt.tprintf("%.17g", result.p.mad),
			p_lower,
			p_upper,
			record.compiler,
			record.cpu,
			record.affinity,
			fmt.tprintf("%d", record.nice),
		}
		if err := csv.write(&writer, row[:]); err != nil {
			fmt.panicf("Could not serialize benchmark CSV row: %v", err)
		}
	}
	if err := os.write_entire_file(record.path, strings.to_string(batch)); err != nil {
		fmt.panicf("Could not write benchmark CSV batch to %s: %v", record.path, err)
	}
}
*/
