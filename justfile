export ODIN_CLANG_PATH := "/usr/bin/clang-22"

# Preserve the boundaries of additional command-line arguments.
set positional-arguments

vet_flags := "-strict-style -vet -vet-cast -vet-tabs -vet-using-param -warnings-as-errors"
check_flags := "-collection:primordia=src " + vet_flags
common_flags := check_flags + " -microarch:native"

# Share the optimization level between release, profiling and test builds.
optimized_flags := "-o:speed"

# Release and profiling builds deliberately disable runtime safety checks.
release_flags := optimized_flags + " -no-bounds-check -no-type-assert -disable-assert"
debug_flags := "-debug -o:none"
profile_flags := release_flags + " -debug"

# GLFW requires the main thread, so GPU tests run inline, one at a time.
test_runner_flags := "-define:ODIN_TEST_INLINE=true -define:ODIN_TEST_LOG_LEVEL=info -define:ODIN_TEST_SHORT_LOGS=true -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true"

# i5-12600K: logical CPUs 0-11 are P-cores; 12-15 are E-cores.
# Override on the command line, e.g. just default_cpu=2 default_nice=-10 bench rds.
export default_cpu := "2"
export default_nice := "-10"

# Target sampling frequency in Hz; override with e.g. just profile_freq=999 profile rds.
export profile_freq := "499"

# Build the optimized application without scheduling restrictions (default recipe).
# Apply affinity and priority when running it.
run *extra:
    mkdir -p build
    odin build src/program {{common_flags}} {{release_flags}} -out:build/primordia "$@"
    @renice --priority "$default_nice" -p "$$" >/dev/null && \
        exec taskset -c "$default_cpu" build/primordia

# Run the debug application; optional compiler flags follow the recipe name.
run-debug *extra:
    odin run src/program {{common_flags}} {{debug_flags}} "$@"

# Profile an exploratory benchmark using userspace cycle sampling and DWARF stacks.
# Only the latest recording is retained.
profile simulation *extra:
    @mkdir -p build/benchmarks
    @simulation="$1"; shift; \
        odin build "benchmarks/$simulation" {{common_flags}} {{profile_flags}} "-out:build/benchmarks/$simulation-profile" "$@"
    @renice --priority "$default_nice" -p "$$" >/dev/null && \
        taskset -pc "$default_cpu" "$$" >/dev/null && \
        rm -f -- perf.data perf.data.old && \
        exec perf record --event cycles:u --freq "$profile_freq" --call-graph dwarf --output perf.data -- "build/benchmarks/$1-profile"

# Run an exploratory benchmark, e.g. `just bench rds`, with optional compiler flags.
# Add future benchmark packages under benchmarks/<simulation>/; no recipe changes needed.
# Compile without scheduling restrictions; apply affinity and priority only at execution.
bench simulation *extra:
    @mkdir -p build/benchmarks
    @simulation="$1"; shift; \
        if [ "$#" -gt 0 ]; then printf '%s\n' 'Warning: extra Odin compiler flags may affect comparability.' >&2; fi; \
        odin build "benchmarks/$simulation" {{common_flags}} {{release_flags}} "-out:build/benchmarks/$simulation" "$@"
    @renice --priority "$default_nice" -p "$$" >/dev/null && \
        exec taskset -c "$default_cpu" "build/benchmarks/$1"

# Record a Git-associated RDS suite with the standard release flags and scheduling.
bench-record simulation: && _publish-rds-record
    #!/bin/sh
    set -eu
    export LC_ALL=C

    die() {
        printf '%s\n' "$*" >&2
        exit 1
    }

    [ "$1" = rds ] || die 'Only `just bench-record rds` is supported.'
    root=$(git rev-parse --show-toplevel)
    cd "$root"
    history=benchmarks/history/rds.csv

    status=$(git status --porcelain=v1 --untracked-files=all --no-renames -- . ":(exclude,top,literal)$history")
    [ -z "$status" ] || die "Benchmark recording requires a clean source tree. Changed paths:
    $status"
    [ -f "$history" ] || die "Benchmark history file is missing or invalid: $history"
    commit=$(git rev-parse --verify HEAD)
    tags=$(git tag --points-at "$commit" --sort=refname)
    tag=$(printf '%s\n' "$tags" | head -n 1)
    compiler=$(odin version)
    compiler=$(printf '%s' "$compiler" | tr '\r\n' '  ')
    cpu=$(awk '/^model name[[:space:]]*:/ { sub(/^[^:]*:[[:space:]]*/, ""); print; exit }' /proc/cpuinfo)
    [ -n "$compiler" ] && [ -n "$cpu" ] || die 'Could not determine the Odin version or CPU model.'
    timestamp=$(date -u '+%Y-%m-%dT%H:%M:%S.%NZ')

    mkdir -p build/benchmarks
    batch=build/benchmarks/rds-batch.{{just_pid()}}
    binary="$batch.bin"
    (set -C; : > "$batch") || die "Could not reserve benchmark CSV batch: $batch"
    trap 'rm -f -- "$batch" "$binary"' EXIT
    trap 'die "Benchmark recording interrupted."' HUP INT QUIT TERM

    odin build benchmarks/rds {{common_flags}} {{release_flags}} "-out:$binary"
    renice --priority "$default_nice" -p "$$" >/dev/null
    nice=$(ps -o ni= -p "$$")
    printf 'Measuring RDS for %s at %s%s\n' "$history" "$commit" "${tag:+ ($tag)}"
    taskset -c "$default_cpu" "$binary" --record \
        "$batch" "$timestamp" "$commit" "$tag" "$compiler" "$cpu" "$default_cpu" "$nice"
    rm -f -- "$binary"
    trap - EXIT

# Just skips this step if the measurement recipe fails or Just is interrupted.
[private]
_publish-rds-record:
    #!/bin/sh
    set -eu
    export LC_ALL=C

    die() {
        printf '%s\n' "$*" >&2
        exit 1
    }

    root=$(git rev-parse --show-toplevel)
    cd "$root"
    history=benchmarks/history/rds.csv
    batch=build/benchmarks/rds-batch.{{just_pid()}}
    pending=''
    trap 'rm -f -- "$batch" "$pending"' EXIT
    trap 'die "Benchmark recording interrupted."' HUP INT QUIT TERM

    # The measurement recipe succeeds only after Odin writes the whole suite.
    {
        IFS= read -r batch_header || die 'Could not read the benchmark CSV header.'
        # The timestamp and commit fields never require CSV quoting.
        IFS=, read -r timestamp commit rest || die 'Could not read the first benchmark CSV row.'
    } < "$batch"
    history_header=$(head -n 1 -- "$history")
    [ "$history_header" = "$batch_header" ] || die "Benchmark CSV header mismatch: $history"

    status=$(git status --porcelain=v1 --untracked-files=all --no-renames -- . ":(exclude,top,literal)$history")
    [ -z "$status" ] || die "Benchmark recording requires a clean source tree. Changed paths:
    $status"
    [ "$(git rev-parse --verify HEAD)" = "$commit" ] || die 'Git HEAD changed during benchmark recording.'

    pending=$(mktemp "${history}.XXXXXXXX")
    last_byte=$(tail -c 1 -- "$history")
    {
        cat -- "$history"
        if [ -n "$last_byte" ]; then
            printf '\n'
        fi
        tail -n +2 -- "$batch"
    } > "$pending"
    chmod --reference="$history" "$pending"
    mv -fT -- "$pending" "$history"
    printf 'Recorded RDS benchmark suite in %s at %s\n' "$history" "$commit"

# Run a simulation's optimized, safety-checked tests, e.g. `just test rds_cpu`.
# Optionally select debug, release, or asan after the simulation name.
# Additional Odin compiler arguments may follow the simulation name or configuration.
test simulation *extra:
    simulation="$1"; shift; \
        case "${1-}" in \
            debug)   build_flags='{{debug_flags}}'; shift ;; \
            release) build_flags='{{release_flags}}'; shift ;; \
            asan)    build_flags='{{debug_flags}} -sanitize:address'; shift ;; \
            *)       build_flags='{{optimized_flags}}' ;; \
        esac; \
        odin test "tests/$simulation" {{common_flags}} $build_flags {{test_runner_flags}} "$@"

# Check the application and its imported packages without generating an executable.
check:
    odin check src/program {{check_flags}} -debug

# Build a persistent release executable.
build *extra:
    mkdir -p build
    odin build src/program {{common_flags}} {{release_flags}} -out:build/primordia "$@"

# Build a persistent debug executable for a debugger.
build-debug *extra:
    mkdir -p build
    odin build src/program {{common_flags}} {{debug_flags}} -out:build/primordia-debug "$@"

# Build an optimized executable with debug symbols (also enables ODIN_DEBUG).
build-profile *extra:
    mkdir -p build
    odin build src/program {{common_flags}} {{profile_flags}} -out:build/primordia-profile "$@"

# Format all project source files recursively using the root configuration.
fmt:
    odinfmt -w -config:odinfmt.json src
    odinfmt -w -config:odinfmt.json benchmarks
    odinfmt -w -config:odinfmt.json tests

# Remove persistent build artifacts.
clean:
    rm -rf -- build
