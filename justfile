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
# Override on the command line, e.g. just default_cpu=2 default_nice=-10 run.
export default_cpu := "2"
export default_nice := "-10"

# Target sampling frequency in Hz; override with e.g. just profile_freq=999 profile rds.
export profile_freq := "499"

# Extra Odin compiler flags for exploratory `bench` and `profile` builds, e.g.
# just bench_flags=-debug bench rds. Arguments after a benchmark recipe's
# simulation name always go to the benchmark itself, never to the compiler.
export bench_flags := ""

# Build the optimized application without scheduling restrictions (default recipe).
# Apply affinity and priority when running it.
run *extra: _build-imgui
    mkdir -p build
    odin build src/program {{common_flags}} {{release_flags}} -out:build/primordia "$@"
    @export PRIMORDIA_LAUNCHER_PID={{just_pid()}} && \
        renice --priority "$default_nice" -p "$$" >/dev/null && \
        exec taskset -c "$default_cpu" build/primordia

# Run the debug application; optional compiler flags follow the recipe name.
run-debug *extra: _build-imgui
    odin run src/program {{common_flags}} {{debug_flags}} "$@"

# Profile the quick benchmark using userspace cycle sampling and DWARF stacks, e.g.
# `just profile rds 256x256_s1`, with the arguments of `just bench`. The build
# disables the OpenGL debug wrappers that -debug would enable, so GL calls take the
# release path. Only the latest recording is retained.
profile simulation *args:
    @mkdir -p build/benchmarks
    @odin build "benchmarks/$1" {{common_flags}} {{profile_flags}} -define:GL_DEBUG=false $bench_flags "-out:build/benchmarks/$1-profile"
    @renice --priority "$default_nice" -p "$$" >/dev/null && \
        taskset -pc "$default_cpu" "$$" >/dev/null && \
        rm -f -- perf.data perf.data.old && \
        simulation="$1" && shift && \
        exec perf record --event cycles:u --freq "$profile_freq" --call-graph dwarf --output perf.data -- "build/benchmarks/$simulation-profile" "$@"

# Measure quick accuracy-constrained performance without recording it, e.g. `just bench rds`.
# Name workloads to select them, add --tier relaxed or strict to change the default
# standard tier, and --integrator rkc2-fixed, rkc2-adaptive or all instead of Euler.
# Add future benchmark packages under benchmarks/<simulation>/.
# GPU benchmarks run without CPU affinity or priority changes: pinning the process to one
# CPU lowered RDS wall-clock throughput by up to 3.5% without reducing dispersion.
bench simulation *args:
    @mkdir -p build/benchmarks
    @if [ -n "$bench_flags" ]; then printf '%s\n' 'Warning: extra Odin compiler flags may affect comparability.' >&2; fi
    @odin build "benchmarks/$1" {{common_flags}} {{release_flags}} $bench_flags "-out:build/benchmarks/$1"
    @simulation="$1"; shift; \
        exec "build/benchmarks/$simulation" "$@"

# Generate missing frozen benchmark initial states and validate existing ones,
# e.g. `just bench-prepare rds`. Name workloads, such as 3840x2160_s16, to prepare
# only those; --replace deliberately regenerates and replaces their states.
bench-prepare simulation *args:
    @mkdir -p build/benchmarks
    @odin build "benchmarks/$1" {{common_flags}} {{release_flags}} "-out:build/benchmarks/$1"
    @simulation="$1"; shift; \
        exec "build/benchmarks/$simulation" --prepare "$@"

# Generate missing FP64 CPU references for the frozen initial states and validate
# existing ones, e.g. `just bench-reference rds`. Needs no GPU. Name workloads to
# select them; --replace deliberately regenerates their references.
bench-reference simulation *args:
    @mkdir -p build/benchmarks
    @odin build "benchmarks/$1" {{common_flags}} {{release_flags}} "-out:build/benchmarks/$1"
    @simulation="$1"; shift; \
        commit=$(git describe --always --dirty --abbrev=40 --exclude='*'); \
        exec "build/benchmarks/$simulation" --reference "$commit" "$@"

# Evaluate the GPU integrators' accuracy against the cached FP64 references,
# e.g. `just bench-accuracy rds`. Name workloads to select them, add --tier
# relaxed or strict to change the default standard tier, and --integrator
# rkc2-fixed, rkc2-adaptive or all instead of Euler. Caches are validated and
# never generated.
bench-accuracy simulation *args:
    @mkdir -p build/benchmarks
    @odin build "benchmarks/$1" {{common_flags}} {{release_flags}} "-out:build/benchmarks/$1"
    @simulation="$1"; shift; \
        exec "build/benchmarks/$simulation" --accuracy "$@"

# Record the complete RDS suite at the current commit with the standard release
# flags and publish it to history, e.g. `just bench-record rds`; add --tier relaxed
# or strict to change the default standard tier.
bench-record simulation *args: && _publish-rds-record
    #!/bin/sh
    set -eu
    export LC_ALL=C

    die() {
        printf '%s\n' "$*" >&2
        exit 1
    }

    [ "$1" = rds ] || die 'Only `just bench-record rds` is supported.'
    shift
    [ -z "$bench_flags" ] || die 'Recording uses the standard release flags; unset bench_flags.'
    root=$(git rev-parse --show-toplevel)
    cd "$root"
    history=benchmarks/history/rds_gpu_history.csv

    status=$(git status --porcelain=v1 --untracked-files=all --no-renames -- . ":(exclude,top,literal)$history")
    [ -z "$status" ] || die "Benchmark recording requires a clean source tree. Changed paths:
    $status"
    [ -f "$history" ] || die "Benchmark history file is missing: $history"
    commit=$(git rev-parse --verify HEAD)
    tag=$(git tag --points-at "$commit" --sort=refname | head -n 1)

    mkdir -p build/benchmarks
    batch=build/benchmarks/rds-batch.{{just_pid()}}
    binary="$batch.bin"
    (set -C; : > "$batch") || die "Could not reserve benchmark CSV batch: $batch"
    trap 'rm -f -- "$batch" "$binary"' EXIT
    trap 'die "Benchmark recording interrupted."' HUP INT QUIT TERM

    odin build benchmarks/rds {{common_flags}} {{release_flags}} "-out:$binary"
    printf 'Measuring RDS for %s at %s%s\n' "$history" "$commit" "${tag:+ ($tag)}"
    "$binary" --record "$batch" "$commit" "$tag" "$@"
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
    history=benchmarks/history/rds_gpu_history.csv
    batch=build/benchmarks/rds-batch.{{just_pid()}}
    pending=''
    trap 'rm -f -- "$batch" "$pending"' EXIT
    trap 'die "Benchmark recording interrupted."' HUP INT QUIT TERM

    # Concurrent publications append in turn rather than losing rows: each
    # reads and replaces the history under an exclusive lock on its directory,
    # whose inode the rename keeps. Concurrent measurements are unsupported.
    exec 9< "$(dirname -- "$history")"
    flock 9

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

# Check the application, the RDS benchmark and their imported packages without generating executables.
check:
    odin check src/program {{check_flags}} -debug
    odin check benchmarks/rds {{check_flags}} -debug

# Build a persistent release executable.
build *extra: _build-imgui
    mkdir -p build
    odin build src/program {{common_flags}} {{release_flags}} -out:build/primordia "$@"

# Build a persistent debug executable for a debugger.
build-debug *extra: _build-imgui
    mkdir -p build
    odin build src/program {{common_flags}} {{debug_flags}} -out:build/primordia-debug "$@"

# Build an optimized executable with debug symbols (also enables ODIN_DEBUG).
build-profile *extra: _build-imgui
    mkdir -p build
    odin build src/program {{common_flags}} {{profile_flags}} -out:build/primordia-profile "$@"

# Publish the archive only after compilation succeeds, including on concurrent builds.
[private]
_build-imgui:
    #!/bin/sh
    set -eu
    native="$PWD/vendor/imgui/native"
    archive=build/libimgui.a
    if [ -f "$archive" ]; then
        changed=$(find justfile "$native" -newer "$archive" -print -quit)
        [ -n "$changed" ] || exit 0
    fi

    mkdir -p build
    staging=$(mktemp -d build/imgui.XXXXXXXX)
    trap 'rm -rf -- "$staging"' EXIT
    (
        cd "$staging"
        /usr/bin/clang++-22 -std=c++11 -stdlib=libstdc++ -O3 -fPIC \
            -fno-exceptions -fno-rtti -fno-threadsafe-statics \
            -DIMGUI_DISABLE_OBSOLETE_FUNCTIONS '-DIMGUI_IMPL_API=extern "C"' -DGLFW_INCLUDE_NONE \
            -I"$native/imgui" -I"$native/glfw/include" -c \
            "$native"/imgui/*.cpp "$native"/dcimgui/*.cpp "$native"/imgui/backends/*.cpp
        /usr/bin/llvm-ar-22 rcs libimgui.a ./*.o
    )
    mv -f -- "$staging/libimgui.a" "$archive"

# Format all project source files recursively using the root configuration.
fmt:
    odinfmt -w -config:odinfmt.json src
    odinfmt -w -config:odinfmt.json benchmarks
    odinfmt -w -config:odinfmt.json tests

# Remove persistent build artifacts.
clean:
    rm -rf -- build
