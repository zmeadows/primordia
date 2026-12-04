package main

import "core:encoding/csv"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"

PROTOCOL_VERSION :: 1
CSV_HEADER :: "timestamp_utc,git_commit,git_tag,protocol_version,width,height,dt,warmup_steps,bench_steps,samples,elapsed_sec,converged,mcups_median,mcups_mad,mcups_ci_lower,mcups_ci_upper,p_median,p_mad,p_ci_lower,p_ci_upper,compiler_version,cpu,cpu_affinity,nice\n"

Record_Options :: struct {
	path, timestamp, commit, tag: string,
	compiler, cpu, affinity:      string,
	nice:                         int,
}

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
	_, consumed := time.iso8601_to_time_utc(timestamp)
	commit_ok := len(commit) == 40 || len(commit) == 64
	for c in commit {
		commit_ok = commit_ok && ('0' <= c && c <= '9' || 'a' <= c && c <= 'f')
	}
	if path == "" ||
	   consumed != len(timestamp) ||
	   !strings.has_suffix(timestamp, "Z") ||
	   !commit_ok ||
	   strings.trim_space(compiler) == "" ||
	   strings.trim_space(cpu) == "" ||
	   strings.trim_space(affinity) == "" ||
	   !nice_ok ||
	   nice < -20 ||
	   nice > 19 {
		fmt.eprintln("Invalid benchmark recording destination or provenance. Use `just bench-record rds`.")
		os.exit(2)
	}
	return {path, timestamp, commit, tag, compiler, cpu, affinity, nice}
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
