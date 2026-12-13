package program

import "core:fmt"
import "core:math"
import "core:os"
import "core:sys/linux"
import "core:time"

import "primordia:visualization"

Video_Timing :: struct {
	start, span: f64,
	frames, fps: int,
}

@(require_results)
video_timing :: proc(
	sim: ^Simulation_Instance,
	start, end, duration: f64,
	fps: int,
) -> (
	timing: Video_Timing,
	problem: cstring,
) {
	// Positive half frames round up. MP4 sample tables and the encoders
	// use 32-bit counts. Bound before narrowing, even on overflow or NaN.
	count := math.round(duration * f64(fps))
	if !(count >= 1 && count <= f64(max(i32))) {
		return {}, "Choose a duration that rounds to 1 through 2147483647 frames."
	}
	if issue := target_range_problem(sim, start, end, int(count)); issue != nil do return {}, issue
	span := end - start
	speed := span / (count / f64(fps))
	if !(speed > 0 && speed <= max(f64)) do return {}, "The playback speed is out of range."
	return {start, span, int(count), fps}, nil
}

Video_Export_Request :: struct {
	destination: Export_Destination,
	timing:      Video_Timing,
	profile:     Video_Profile,
	region:      visualization.Visible_Region,
	settings:    visualization.Settings,
	sampling:    visualization.Sampling,
	pixel_scale: f32,
	size:        [2]int,
}

Video_Stage :: enum {
	Closed,
	Configuring,
	Preparing,
	Rendering,
	Finalizing,
	Publishing,
	Stopping,
	Cancelled,
	Failed,
	Succeeded,
}

// Keep in place from acceptance through cleanup. The target exclusively
// borrows this engine, and the destination borrows the frozen path buffer.
Video_Export :: struct {
	stage:                Video_Stage,
	request:              Video_Export_Request,
	sim:                  Simulation_Instance,
	engine:               visualization.Engine,
	target:               visualization.Export_Target,
	pixels:               []u8,
	encoder:              FFmpeg_Encoder,
	file:                 ^os.File,
	sent:                 int,
	pending:              []u8,
	started, first_frame: time.Tick,
	elapsed:              f64,
	failure:              [8192]u8,
}

video_active :: proc(job: ^Video_Export) -> bool {
	return job.stage >= .Preparing && job.stage <= .Stopping
}

video_stop :: proc(job: ^Video_Export, failure := "") {
	if job.stage == .Stopping do return
	job.stage = .Stopping
	copy(job.failure[:len(job.failure) - 1], failure)
	ffmpeg_abort(&job.encoder)
}

@(private = "file")
video_prepare :: proc(job: ^Video_Export, source: ^Simulation_Instance) -> string {
	r := &job.request
	ok: bool
	if r.timing.start < simulated_time(source) {
		issue: cstring
		job.sim, issue = simulation_create(source.settings)
		if issue != nil do return string(issue)
	} else {
		job.sim, ok = simulation_clone(source)
		if !ok do return "Could not allocate an independent simulation for video export."
	}

	job.engine, ok = visualization.create()
	if !ok do return "Could not initialize the video renderer."
	depth := visualization.Color_Depth.Eight if r.profile == .H264 else visualization.Color_Depth.Sixteen
	problem: cstring
	job.target, problem = visualization.export_create(
		&job.engine,
		job.sim.settings.fk,
		r.settings.field,
		r.size,
		r.sampling,
		depth,
	)
	if problem != nil do return string(problem)

	bytes := r.size.x * r.size.y * ffmpeg_pixel_bytes(r.profile)
	pixels, err := non_zero_make([]u8, bytes)
	if err != nil do return fmt.tprintf("Could not allocate %s for the video frame.", format_bytes(bytes))
	job.pixels = pixels

	failure: string
	job.file, failure = export_file_create(r.destination)
	if failure != "" do return failure
	return ffmpeg_start(&job.encoder, r.profile, r.size, r.timing.fps, r.timing.frames, linux.Fd(os.fd(job.file)))
}

// A step submits one integration batch, captures one completed frame, or
// transfers part of that frame. No further evolution until the whole buffer
// is accepted. The last frame precedes the exclusive end by one interval.
@(private = "file")
video_render_step :: proc(job: ^Video_Export) -> string {
	r := &job.request
	timing := r.timing
	if len(job.pending) == 0 {
		_, completion_error := integration_batch_complete(&job.sim)
		if completion_error != nil do return string(completion_error)
		target := timing.start + (f64(job.sent) / f64(timing.frames)) * timing.span
		reached, issue := advance_toward_time(&job.sim, target)
		if issue != nil do return string(issue)
		if !reached do return ""
		if job.sent == 0 do job.first_frame = time.tick_now()
		issue = visualization.export_render(
			&job.target,
			&job.sim.gpu,
			job.sim.settings.fk,
			r.region,
			r.settings,
			r.pixel_scale,
			job.pixels,
		)
		if issue != nil do return string(issue)
		job.pending = job.pixels
	}

	n, failure := ffmpeg_send(&job.encoder, job.pending)
	if failure != "" do return failure
	job.pending = job.pending[n:]
	if len(job.pending) == 0 {
		job.sent += 1
		job.pending = nil
		if job.sent == timing.frames {
			job.stage = .Finalizing
			return ffmpeg_finish(&job.encoder)
		}
	}
	return ""
}

// Service from the context thread, even without a drawable window. Give
// the event loop another turn before the atomic publication commit.
video_update :: proc(job: ^Video_Export, source: ^Simulation_Instance) {
	failure: string
	switch job.stage {
	case .Closed, .Configuring, .Cancelled, .Failed, .Succeeded:
		return
	case .Preparing:
		failure = video_prepare(job, source)
		if failure == "" do job.stage = .Rendering
	case .Rendering, .Finalizing:
		done, issue := ffmpeg_poll(&job.encoder, job.stage == .Finalizing)
		if done {
			failure = issue
			if failure == "" {
				if size, err := os.file_size(job.file); err != nil || size == 0 {
					failure = "FFmpeg produced no readable MP4 file."
				} else {
					job.stage = .Publishing
				}
			}
		} else if job.stage == .Rendering {
			failure = video_render_step(job)
		}
	case .Stopping, .Publishing:
		if job.encoder.pid != 0 {
			done, _ := ffmpeg_poll(&job.encoder, true)
			if !done do return
		}
		if _, issue := integration_batch_complete(&job.sim); issue != nil && job.failure[0] == 0 {
			job.stage = .Stopping
			copy(job.failure[:len(job.failure) - 1], string(issue))
		}
		visualization.export_destroy(&job.target)
		visualization.destroy(&job.engine)
		simulation_destroy(&job.sim)
		delete(job.pixels)
		job.pixels, job.pending = nil, nil

		if job.file != nil {
			result := export_file_close(job.file, job.request.destination, job.stage == .Publishing)
			job.file = nil
			if result != "" {
				message := fmt.tprintf("%s\n%s", result, cstring(&job.failure[0]))
				copy(job.failure[:len(job.failure) - 1], message)
			}
		}
		job.elapsed = time.duration_seconds(time.tick_since(job.started))
		if job.failure[0] != 0 {
			job.stage = .Failed
		} else if job.stage == .Stopping {
			job.stage = .Cancelled
		} else {
			job.stage = .Succeeded
		}
	}
	if failure != "" do video_stop(job, failure)
}
