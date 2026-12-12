package program

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sys/linux"
import "core:sys/posix"
import "core:time"

Video_Profile :: enum {
	H264,
	HEVC,
}

ffmpeg_pixel_bytes :: proc(profile: Video_Profile) -> int {
	return 3 if profile == .H264 else 6
}

// Annex A level 6.2 ceilings. At up to 60 fps the maximum picture
// fits the sample rate too. The encoder selects the actual level.
ffmpeg_dimensions_problem :: proc(profile: Video_Profile, size: [2]int) -> cstring {
	if size.x % 2 != 0 || size.y % 2 != 0 {
		return "Both dimensions must be even for 4:2:0 video. Adjust the resolution."
	}
	if profile == .H264 {
		if min(size.x, size.y) < 2 || max(size.x, size.y) > 16384 {
			return "H.264 needs 2 to 16384 pixels on each axis."
		}
		mb := (size + 15) / 16
		if mb.x * mb.y > 139264 {
			return "H.264 supports up to 139264 blocks of 16 × 16 pixels."
		}
	} else {
		if min(size.x, size.y) < 16 do return "HEVC needs at least 16 pixels on each axis."
		// Below 32 pixels FFmpeg selects 16-pixel coding tree units.
		// These require level 4.1 or lower (long axis at most 4216
		// after rounding up to a multiple of eight).
		if min(size.x, size.y) < 32 && max(size.x, size.y) > 4216 {
			return "HEVC needs at least 32 pixels on the short side above 4216 pixels on the long side."
		}
		// x265 pads to the minimum coding block before signaling the display window.
		coded := (size + 7) / 8 * 8
		if max(coded.x, coded.y) > 16888 || coded.x * coded.y > 35651584 {
			return "HEVC supports up to 35651584 coded pixels, at most 16888 per axis."
		}
	}
	return nil
}

// A single full-duplex Unix stream connects stdin and stderr. Only our end
// uses nonblocking I/O. MSG_NOSIGNAL is local to each send. stdout is the
// seekable MP4 file, never a pipe or a user-supplied command argument.
FFmpeg_Encoder :: struct {
	pid:         linux.Pid,
	socket:      linux.Fd,
	diagnostics: [4096]u8,
	used:        int,
	eof:         bool,
}

// Arguments, executable and environment are resolved before fork. Unlike
// os.process_start we need close_range and child-only scheduling before
// exec. Use only raw Linux syscalls in the forked, possibly multithreaded
// application's child. Never run an allocator, libc or application cleanup.
@(require_results)
ffmpeg_start :: proc(
	enc: ^FFmpeg_Encoder,
	profile: Video_Profile,
	size: [2]int,
	fps, frames: int,
	output: linux.Fd,
) -> string {
	assert(enc.pid == 0)
	enc^ = {}
	executable: cstring
	path := os.get_env("PATH", context.temp_allocator)
	for dir in strings.split_iterator(&path, ":") {
		candidate := fmt.ctprintf("%s/ffmpeg", dir if dir != "" else ".")
		if linux.access(candidate, linux.X_OK) == nil && !os.is_dir(string(candidate)) {
			executable = candidate
			break
		}
	}
	if executable == nil do return "Video export needs the optional ffmpeg executable in PATH."

	// Explicit packed to planar conversion at source precision, then
	// full-range RGB to limited BT.709 YCbCr. '+' forbids pixel format
	// substitution and implicit conversions. Keep raw frame timestamps.
	// Keep and signal the sRGB transfer instead of converting it. Players
	// and editors commonly show SDR code values as they are. Converting
	// to BT.709 (BT.1886 in zimg) made shadows up to 12 levels lighter
	// than the PNG in mpv and Kdenlive.
	#assert(ODIN_ENDIAN == .Little)
	raw, planar, yuv := "rgb24", "gbrp", "yuv420p"
	codec, tag, crf, b_frames := "libx264", "avc1", "16", "3"
	if profile == .HEVC {
		raw, planar, yuv = "rgb48le", "gbrp16le", "yuv420p10le"
		codec, tag, crf, b_frames = "libx265", "hvc1", "17", "4"
		// x265 4.1 can supply invalid DTS for sequences shorter than
		// its reorder delay (observed at 1280 × 720 with FFmpeg 7.1).
		if frames < 3 do b_frames = "0"
	}
	filter := fmt.ctprintf(
		"scale=iw:ih,format=%s,zscale=pin=709:tin=iec61966-2-1:min=gbr:rin=full:p=709:t=iec61966-2-1:m=709:r=limited:chromal=left:dither=ordered,format=%s,setsar=1",
		planar,
		yuv,
	)
	args := make([dynamic]cstring, context.temp_allocator)
	append(
		&args,
		"ffmpeg",
		"-nostdin",
		"-hide_banner",
		"-v",
		"error",
		"-xerror",
		"-abort_on",
		"empty_output",
		"-f",
		"rawvideo",
		"-video_size",
		fmt.ctprintf("%dx%d", size.x, size.y),
		"-framerate",
		fmt.ctprintf("%d", fps),
		"-pixel_format",
		fmt.ctprint(raw),
		"-i",
		"pipe:0",
		"-vf",
		filter,
		"-c:v",
		fmt.ctprint(codec),
		"-preset",
		"fast",
		"-crf",
		fmt.ctprint(crf),
		"-bf",
		fmt.ctprint(b_frames),
		"-tag:v",
		fmt.ctprint(tag),
		"-pix_fmt",
		fmt.ctprintf("+%s", yuv),
		"-color_range",
		"tv",
		"-colorspace",
		"bt709",
		"-color_trc",
		"iec61966-2-1",
		"-color_primaries",
		"bt709",
		"-fps_mode",
		"passthrough",
	)
	// x265 logs its banner and statistics regardless of -v, ahead of the
	// cause of a failure in the retained diagnostics. Keep its warnings.
	if profile == .HEVC do append(&args, "-x265-params", "log-level=warning")
	append(&args, "-f", "mp4", "-fd", "1", "fd:", nil)
	env := posix.environ

	// just run pins the application. Restore the launcher's allowed mask
	// for software encoding only. Direct launches retain their own policy.
	launcher, _ := strconv.parse_int(os.get_env("PRIMORDIA_LAUNCHER_PID", context.temp_allocator))
	mask: [128]u64
	restore := launcher > 0 && launcher == int(linux.getppid())
	if restore {
		if _, err := linux.sched_getaffinity(linux.Pid(launcher), size_of(mask), &mask); err != nil {
			fmt.eprintfln("Cannot read launcher CPU affinity for FFmpeg: %v", err)
			restore = false
		}
	}

	pair: [2]linux.Fd
	if err := linux.socketpair(.UNIX, .STREAM, .UNSPECIFIED, &pair); err != nil {
		return fmt.tprintf("Could not open the FFmpeg stream (%v).", err)
	}
	defer linux.close(pair[1])
	if output < 3 || pair[1] < 3 {
		linux.close(pair[0])
		return "FFmpeg needs the standard file descriptors to be open."
	}
	pid, err := linux.fork()
	if err != nil {
		linux.close(pair[0])
		return fmt.tprintf("Could not start FFmpeg (%v).", err)
	}
	if pid == 0 {
		if _, e := linux.dup2(pair[1], 0); e != nil do linux.exit_group(126)
		if _, e := linux.dup2(output, 1); e != nil do linux.exit_group(126)
		if _, e := linux.dup2(pair[1], 2); e != nil do linux.exit_group(126)
		if linux.close_range(3, max(linux.Fd), {}) != nil do linux.exit_group(126)
		if restore {
			if _, e := linux.sched_setaffinity(0, size_of(mask), &mask); e != nil do linux.exit_group(125)
			if nice, e := linux.getpriority(.PROCESS, 0); e == nil && nice < 0 {
				if linux.setpriority(.PROCESS, 0, 0) != nil do linux.exit_group(125)
			}
		}
		linux.execve(executable, raw_data(args), env)
		linux.exit_group(127)
	}
	enc.pid, enc.socket = pid, pair[0]
	return ""
}

// Keep the first errors, including the cause before FFmpeg's cascading
// failures. Bound the work even if the child writes continuously.
@(private = "file")
ffmpeg_drain :: proc(enc: ^FFmpeg_Encoder) {
	buffer: [8192]u8
	for _ in 0 ..< 8 {
		n, err := linux.recv(enc.socket, buffer[:], {.DONTWAIT})
		if err == .EINTR do continue
		if err != nil || n == 0 do break
		enc.used += copy(enc.diagnostics[enc.used:], buffer[:n])
	}
}

// Poll, drain and reap exactly once. Only wait briefly when the producer
// has no work. A successful exit before EOF is also a failed export.
@(require_results)
ffmpeg_poll :: proc(enc: ^FFmpeg_Encoder, wait := false) -> (done: bool, failure: string) {
	assert(enc.pid > 0)
	if wait {
		fds := [1]linux.Poll_Fd{{fd = enc.socket, events = {.IN}}}
		linux.poll(fds[:], 4)
		// The stream can hang up shortly before the process becomes waitable.
		if .HUP in fds[0].revents do time.sleep(time.Millisecond)
	}
	ffmpeg_drain(enc)
	status: u32
	pid, err := linux.wait4(enc.pid, &status, {.WNOHANG}, nil)
	if err == .EINTR || (err == nil && pid == 0) do return false, ""
	ffmpeg_drain(enc)
	linux.close(enc.socket)
	enc.pid = 0
	if err != nil do return true, fmt.tprintf("Could not wait for FFmpeg (%v).", err)
	if status == 0 && enc.eof do return true, ""

	message := "FFmpeg stopped before receiving all frames."
	if status & 127 != 0 {
		message = fmt.tprintf("FFmpeg stopped on signal %d.", status & 127)
	} else if status != 0 {
		switch code := status >> 8; code {
		case 125:
			message = "Could not restore the launcher's CPU settings for FFmpeg."
		case 126:
			message = "Could not set up FFmpeg file descriptors."
		case 127:
			message = "Could not execute ffmpeg from PATH."
		case:
			message = fmt.tprintf("FFmpeg exited with code %d.", code)
		}
	}
	return true, fmt.tprintf("%s\n%s", message, string(enc.diagnostics[:enc.used]))
}

// An aborted MP4 is discarded, so there is nothing to flush. Kill directly
// even if a stopped encoder would never handle SIGTERM. Reap via ffmpeg_poll.
ffmpeg_abort :: proc(enc: ^FFmpeg_Encoder) {
	if enc.pid == 0 do return
	if err := linux.kill(enc.pid, .SIGKILL); err != nil && err != .ESRCH {
		fmt.eprintfln("Could not terminate FFmpeg: %v", err)
	}
}

@(require_results)
ffmpeg_send :: proc(enc: ^FFmpeg_Encoder, bytes: []u8) -> (sent: int, failure: string) {
	n, err := linux.send(enc.socket, bytes, {.DONTWAIT, .NOSIGNAL})
	if err == nil && n > 0 do return n, ""
	if err == .EINTR do return 0, ""
	if err == .EAGAIN {
		fds := [1]linux.Poll_Fd{{fd = enc.socket, events = {.OUT, .IN}}}
		linux.poll(fds[:], 4)
		return 0, ""
	}
	ffmpeg_drain(enc)
	return 0, fmt.tprintf("FFmpeg stopped accepting pixels (%v).\n%s", err, string(enc.diagnostics[:enc.used]))
}

@(require_results)
ffmpeg_finish :: proc(enc: ^FFmpeg_Encoder) -> string {
	if err := linux.shutdown(enc.socket, .WR); err != nil {
		return fmt.tprintf("Could not finish the FFmpeg stream (%v).", err)
	}
	enc.eof = true
	return ""
}

// Exercise the exact filter graph, encoder, pixel format and MP4 muxer
// with one black frame. A capability listing alone cannot establish that
// the installed library supports the selected bit depth.
FFmpeg_Check :: struct {
	profile: Video_Profile,
	started: time.Tick,
	encoder: FFmpeg_Encoder,
	output:  linux.Fd,
	sent:    int,
	problem: [1024]u8,
	checked: bool,
}

ffmpeg_check :: proc(check: ^FFmpeg_Check, profile: Video_Profile) -> cstring {
	if check.profile != profile && check.encoder.pid == 0 do check^ = {}
	if !check.checked && check.encoder.pid == 0 {
		check^ = {
			profile = profile,
			started = time.tick_now(),
		}
		fd, err := linux.memfd_create("primordia-ffmpeg-check", {})
		if err != nil {
			check.checked = true
			fmt.bprintf(check.problem[:], "Could not prepare the FFmpeg check (%v).", err)
		} else {
			check.output = fd
			if failure := ffmpeg_start(&check.encoder, profile, {16, 16}, 60, 1, fd); failure != "" {
				linux.close(fd)
				check.checked = true
				copy(check.problem[:len(check.problem) - 1], failure)
			}
		}
	}
	if !check.checked do return "Checking FFmpeg support..."
	if check.problem[0] != 0 do return cstring(&check.problem[0])
	return nil
}

// Service independently of dialog visibility, including an interrupted check.
ffmpeg_check_update :: proc(check: ^FFmpeg_Check, cancel: bool) {
	enc := &check.encoder
	if enc.pid == 0 do return
	failure: string
	if cancel || check.problem[0] != 0 {
		ffmpeg_abort(enc)
	} else if time.tick_since(check.started) > 5 * time.Second {
		failure = "FFmpeg did not complete its test encode within five seconds."
	} else if !enc.eof {
		black: [16 * 16 * 6]u8
		size := 16 * 16 * ffmpeg_pixel_bytes(check.profile)
		n: int
		n, failure = ffmpeg_send(enc, black[check.sent:size])
		check.sent += n
		if check.sent == size do failure = ffmpeg_finish(enc)
	}
	if failure != "" {
		copy(check.problem[:len(check.problem) - 1], failure)
		ffmpeg_abort(enc)
	}
	done, issue := ffmpeg_poll(enc, cancel)
	if !done do return
	defer linux.close(check.output)
	check.checked = true
	if check.problem[0] == 0 {
		length, err := linux.lseek(check.output, 0, .END)
		if issue == "" && (err != nil || length == 0) do issue = "FFmpeg produced no MP4 output."
		copy(check.problem[:len(check.problem) - 1], issue)
	}
}
