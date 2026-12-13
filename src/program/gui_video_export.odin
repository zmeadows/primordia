package program

import "core:fmt"
import "core:time"

import "primordia:visualization"

import "../../vendor/imgui"

Frame_Rate :: enum {
	FPS_24,
	FPS_30,
	FPS_60,
}

@(rodata)
VIDEO_FPS := [Frame_Rate]int {
	.FPS_24 = 24,
	.FPS_30 = 30,
	.FPS_60 = 60,
}

@(rodata)
PROFILE_NAMES := [Video_Profile]cstring {
	.H264 = "H.264 — Compatibility",
	.HEVC = "HEVC — High Fidelity",
}

Video_Dialog :: struct {
	job:                  Video_Export,
	options:              Export_Options,
	start, end, duration: f64,
	rate:                 Frame_Rate,
	profile:              Video_Profile,
	file:                 Export_File_Fields,
	check:                FFmpeg_Check,
	edit_issue:           cstring,
	// Previous frame's overflow. The settings always reserve the scrollbar
	// gutter so their width never shifts; the grab is hidden when nothing scrolls.
	settings_overflow:    bool,
}

video_dialog_create :: proc() -> (dialog: Video_Dialog) {
	dialog.options = {
		resolution = .Grid_Scale,
		grid_scale = 1,
		sampling   = .X2,
	}
	dialog.duration, dialog.rate = 10, .FPS_60
	copy(dialog.file.directory[:len(dialog.file.directory) - 1], default_export_directory(context.temp_allocator))
	return
}

video_dialog_open :: proc(dialog: ^Video_Dialog, current: f64) {
	dialog.job = {
		stage = .Configuring,
	}
	dialog.start, dialog.end = 0, current if current > 0 else 9000
	dialog.edit_issue = nil
	dialog.options.feedback_field, dialog.options.feedback = .None, nil
	directory, _, _ := export_directory_status(buffer_text(dialog.file.directory[:]))
	suggest_stem(&dialog.file, directory, ".mp4")
	dropdown_clear_focus()
}

// Run more than one cheap step per presentation, with a time budget even
// when minimized. Service cancellation and publication on separate turns.
video_dialog_update :: proc(dialog: ^Video_Dialog, sim: ^Simulation_Instance) {
	job := &dialog.job
	ffmpeg_check_update(&dialog.check, job.stage == .Closed)
	if job.stage == .Closed {
		if dialog.check.checked do dialog.check = {}
		return
	}
	start := time.tick_now()
	for video_active(job) {
		video_update(job, sim)
		if job.stage == .Publishing || time.tick_since(start) >= 14 * time.Millisecond do break
	}
}

video_dialog_shutdown :: proc(dialog: ^Video_Dialog, sim: ^Simulation_Instance) {
	job := &dialog.job
	if !video_active(job) && dialog.check.encoder.pid == 0 do return
	if video_active(job) do video_stop(job)
	for video_active(job) || dialog.check.encoder.pid != 0 {
		ffmpeg_check_update(&dialog.check, true)
		video_update(job, sim)
	}
	if job.stage == .Failed do fmt.eprintln(cstring(&job.failure[0]))
}

gui_video_dialog :: proc(
	dialog: ^Video_Dialog,
	sim: ^Simulation_Instance,
	visual: ^visualization.Engine,
	camera_view: visualization.Visible_Region,
	view_size: [2]i32,
	settings: visualization.Settings,
	bold_font: ^imgui.Font,
) {
	job := &dialog.job
	POPUP :: "##video_export"
	if !imgui.IsPopupOpen(POPUP) do imgui.OpenPopup(POPUP)
	display := imgui.GetIO().DisplaySize
	font := imgui.GetFontSize()
	available := display - 32
	imgui.SetNextWindowPos(display / 2, .Always, {0.5, 0.5})
	popup_width := min(32 * font, max(1, available.x))
	flags := imgui.WindowFlags{.NoTitleBar, .NoMove, .NoResize, .NoSavedSettings}
	if job.stage == .Configuring {
		imgui.SetNextWindowSize({min(36 * font, max(1, available.x)), min(57 * font, max(1, available.y))})
	} else {
		height := 18 * font if video_active(job) || job.stage == .Failed else 11 * font
		imgui.SetNextWindowSize({popup_width, min(height, max(1, available.y))})
	}
	if !imgui.BeginPopupModal(POPUP, nil, flags) do return
	defer imgui.EndPopup()

	switch job.stage {
	case .Closed:
	case .Configuring:
		gui_video_configuration(dialog, sim, visual, camera_view, view_size, settings, bold_font)
	case .Preparing, .Rendering, .Finalizing, .Publishing, .Stopping:
		gui_video_progress(job, bold_font)
	case .Succeeded, .Failed, .Cancelled:
		height := max(
			1,
			imgui.GetContentRegionAvail().y - imgui.GetFrameHeightWithSpacing() - imgui.GetStyle().ItemSpacing.y,
		)
		imgui.BeginChild("Result", {0, height})
		if job.stage == .Failed {
			dialog_heading(bold_font, "Video export failed")
			error_text(cstring(&job.failure[0]))
		} else if job.stage == .Cancelled {
			dialog_heading(bold_font, "Video export cancelled")
			imgui.TextUnformatted("No video was published.")
		} else {
			dialog_heading(bold_font, "Video exported")
			imgui.TextDisabledUnformatted(fmt.ctprintf("%d frames · %.2f seconds elapsed", job.sent, job.elapsed))
		}
		imgui.TextWrappedUnformatted(fmt.ctprint(job.request.destination.path))
		imgui.EndChild()

		if job.stage == .Succeeded {
			width := dialog_buttons({"OK"})
			if accent_button("OK", width) || dialog_escape() || imgui.IsKeyPressed(.Enter, false) do job.stage = .Closed
		} else {
			width := dialog_buttons({"Close", "Back to Export"})
			if imgui.Button("Close", {width, 0}) || dialog_escape() do job.stage = .Closed
			imgui.SameLine()
			if accent_button("Back to Export", width) {
				dialog.check = {}
				job.stage = .Configuring
			}
		}
	}
	if job.stage == .Closed do imgui.CloseCurrentPopup()
}

@(private = "file")
gui_video_configuration :: proc(
	dialog: ^Video_Dialog,
	sim: ^Simulation_Instance,
	visual: ^visualization.Engine,
	camera_view: visualization.Visible_Region,
	view_size: [2]i32,
	settings: visualization.Settings,
	bold_font: ^imgui.Font,
) {
	job := &dialog.job
	if dialog_escape() do job.stage = .Closed
	dialog_heading(bold_font, "Export Video")
	font := imgui.GetFontSize()
	// Keep validation and actions visible while the settings scroll.
	height := max(1, imgui.GetContentRegionAvail().y - imgui.GetFrameHeightWithSpacing() - 3.5 * font)
	if imgui.GetContentRegionAvail().x < 23 * font do imgui.SetNextWindowContentSize({23 * font, 0})
	if !dialog.settings_overflow {
		imgui.PushStyleColorImVec4(.ScrollbarGrab, {0, 0, 0, 0})
		imgui.PushStyleColorImVec4(.ScrollbarGrabHovered, {0, 0, 0, 0})
		imgui.PushStyleColorImVec4(.ScrollbarGrabActive, {0, 0, 0, 0})
	}
	imgui.BeginChild("Settings", {0, height}, {}, {.HorizontalScrollbar, .AlwaysVerticalScrollbar})
	if !dialog.settings_overflow do imgui.PopStyleColor(3)
	dialog.settings_overflow = imgui.GetScrollMaxY() > 0
	options := &dialog.options
	grid := sim.settings.dims
	region := gui_export_composition(options, grid, camera_view)

	section("Timing")
	current := simulated_time(sim)
	row_label("Current time", "Completed simulated time. Use Current copies its full precision.")
	imgui.TextUnformatted(format_number(current, false, 9))
	for field in 0 ..< 3 {
		imgui.PushIDInt(i32(field))
		value := &dialog.start
		switch field {
		case 0:
			row_label("Start time", "Absolute simulated time of the first frame.")
		case 1:
			value = &dialog.end
			row_label(
				"End time",
				"Exclusive. The last frame is one frame interval before this time. A one-frame video shows only the start.",
			)
		case 2:
			value = &dialog.duration
			row_label(
				"Duration (s)",
				"Playback seconds. Frame count rounds to the nearest whole frame, with halves rounded up.",
			)
		}
		button_width := imgui.CalcTextSize("Use Current").x + 2 * imgui.GetStyle().FramePadding.x
		if field < 2 {
			imgui.SetNextItemWidth(imgui.GetContentRegionAvail().x - button_width - imgui.GetStyle().ItemSpacing.x)
		} else {
			imgui.SetNextItemWidth(step_field_width())
		}
		applied, number, issue := numeric_field("##time", value^, false, 9)
		if applied {
			dialog.edit_issue = issue
			if issue == nil do value^ = number
		}
		if field < 2 {
			imgui.SameLine()
			if imgui.Button("Use Current", {button_width, 0}) {
				value^ = current
				dialog.edit_issue = nil
			}
		} else {
			// Timing validation reports an unusable duration, as for entered text.
			direction, fine := step_buttons("Step by 1 s, or by 0.1 s with Shift.", applied && issue != nil)
			if direction != 0 {
				number, issue = number_in_range(
					add_decimal(value^, f64(direction) * (0.1 if fine else 1)),
					single = false,
				)
				dialog.edit_issue = issue
				if issue == nil do value^ = number
			}
		}
		imgui.PopID()
	}
	row_label(
		"Frame rate",
		"Frames per playback second. Frame spacing changes the integration steps and may change the result.",
	)
	choice_combo(
		"##fps",
		&dialog.rate,
		[Frame_Rate]cstring{.FPS_24 = "24 FPS", .FPS_30 = "30 FPS", .FPS_60 = "60 FPS"},
		{},
	)
	timing, problem := video_timing(sim, dialog.start, dialog.end, dialog.duration, VIDEO_FPS[dialog.rate])
	if dialog.edit_issue != nil do problem = fmt.ctprintf("Not applied. %s", dialog.edit_issue)
	if problem == nil {
		actual := f64(timing.frames) / f64(timing.fps)
		row_label(
			"Simulation",
			"Simulated duration and effective playback speed, independent of interactive playback.",
		)
		imgui.TextUnformatted(fmt.ctprintf("%.7g units · %.7g units/s", timing.span, timing.span / actual))
		row_label("Video", "Frame count and actual playback duration after rounding.")
		imgui.TextUnformatted(fmt.ctprintf("%d frames · %.9g s", timing.frames, actual))
		if timing.start < current {
			imgui.TextWrappedUnformatted(
				"Regenerates from the original seed. This fresh trajectory can differ from interactive playback.",
			)
		} else if timing.start == current {
			imgui.TextWrappedUnformatted("Starts from a copy of the current simulation.")
		} else {
			imgui.TextWrappedUnformatted("Advances a copy of the current simulation to the start time.")
		}
	}

	dims, resolution_problem := gui_export_resolution(options, grid, region)
	section("Quality")
	gui_export_sampling(options)
	row_label(
		"Encoding",
		"Both profiles use lossy 4:2:0 SDR video. Playback support depends on device, dimensions and frame rate.",
	)
	choice_combo(
		"##profile",
		&dialog.profile,
		PROFILE_NAMES,
		[Video_Profile]cstring {
			.H264 = "8-bit H.264 SDR for broad playback compatibility.",
			.HEVC = "10-bit HEVC SDR for smooth gradients. Requires Main 10 playback support.",
		},
	)
	support := ffmpeg_check(&dialog.check, dialog.profile)
	if support != nil && dialog.check.checked do error_text(support)

	section("File")
	row_label("Format", "Square pixels, constant frame rate, sRGB color in BT.709 YCbCr. No audio.")
	imgui.TextUnformatted("MP4")
	destination, exists, file_issue := gui_export_file(&dialog.file, ".mp4")
	imgui.EndChild()

	if problem == nil && (view_size.x <= 0 || view_size.y <= 0) do problem = "Enlarge the window to show the simulation. Contour widths scale from the view."
	if problem == nil && options.feedback != nil do problem = "Correct the rejected resolution edit before exporting."
	if problem == nil do problem = resolution_problem
	if problem == nil do problem = visualization.export_problem(visual, sim.settings.fk, settings.field, dims, options.sampling)
	if problem == nil do problem = ffmpeg_dimensions_problem(dialog.profile, dims)
	if problem == nil && support != nil {
		problem = "FFmpeg cannot encode this profile. See Quality for details." if dialog.check.checked else support
	}
	if problem == nil do problem = file_issue
	// Keep the action row stationary as support checks and edits resolve.
	imgui.BeginChild("Validation", {0, 2 * imgui.GetTextLineHeight()}, {})
	if problem != nil {
		if problem == support {
			imgui.TextDisabledUnformatted(problem)
		} else {
			error_text(problem)
		}
	}
	imgui.EndChild()
	width := dialog_buttons({"Cancel", "Export Video"})
	if imgui.Button("Cancel", {width, 0}) do job.stage = .Closed
	imgui.SameLine()
	imgui.BeginDisabled(problem != nil)
	if accent_button("Export Video", width) {
		job.request = {
			destination = accept_export_destination(&dialog.file, destination),
			timing      = timing,
			profile     = dialog.profile,
			region      = region,
			settings    = settings,
			sampling    = options.sampling,
			pixel_scale = f32(f64(max(dims.x, dims.y)) / f64(max(view_size.x, view_size.y))),
			size        = dims,
		}
		dropdown_clear_focus()
		if exists {
			imgui.OpenPopup("##replace_export")
		} else {
			job.stage = .Preparing
		}
	}
	imgui.EndDisabled()
	if gui_confirm_replace(job.request.destination.path, bold_font) {
		job.request.destination.replace = true
		job.stage = .Preparing
	}
	if job.stage == .Preparing do job^ = {
		stage   = .Preparing,
		request = job.request,
		started = time.tick_now(),
	}
}

@(private = "file")
gui_video_progress :: proc(job: ^Video_Export, bold_font: ^imgui.Font) {
	dialog_heading(bold_font, "Exporting video")
	t := job.request.timing
	elapsed := time.duration_seconds(time.tick_since(job.started))
	height := max(
		1,
		imgui.GetContentRegionAvail().y - imgui.GetFrameHeightWithSpacing() - imgui.GetStyle().ItemSpacing.y,
	)
	imgui.BeginChild("Progress", {0, height})
	stages := [3]Video_Stage{.Rendering, .Finalizing, .Publishing}
	for label, i in ([3]cstring{"Rendering and encoding", "Finalizing video", "Publishing completed file"}) {
		stage := stages[i]
		active := job.stage == stage || (job.stage == .Preparing && i == 0)
		if active {
			imgui.TextColoredUnformatted(MODIFIED_COLOR, fmt.ctprintf("%d   %s", i + 1, label))
		} else if job.stage < stage || job.stage == .Stopping {
			imgui.TextDisabledUnformatted(fmt.ctprintf("%d   %s", i + 1, label))
		} else {
			imgui.TextUnformatted(fmt.ctprintf("Done   %s", label))
		}
	}
	imgui.Spacing()
	#partial switch job.stage {
	case .Preparing:
		imgui.TextUnformatted("Preparing an independent simulation...")
	case .Rendering:
		now := simulated_time(&job.sim)
		if now < t.start {
			imgui.TextWrappedUnformatted(
				fmt.ctprintf("Advancing to start · %.9g / %.9g simulated units", now, t.start),
			)
			imgui.ProgressBar(-f32(elapsed + 1), {FILL, 0}, "")
		} else {
			fraction := f64(job.sent) / f64(t.frames)
			imgui.TextUnformatted(fmt.ctprintf("%d / %d frames sent to FFmpeg", job.sent, t.frames))
			imgui.ProgressBar(f32(fraction), {FILL, 0}, fmt.ctprintf("%.1f%%", 100 * fraction))
			if job.sent > 0 {
				seconds := time.duration_seconds(time.tick_since(job.first_frame))
				if seconds >= 0.5 {
					fps := f64(job.sent) / seconds
					imgui.TextUnformatted(
						fmt.ctprintf(
							"%.2f frames/s · about %.1f s left to send",
							fps,
							f64(t.frames - job.sent) / fps,
						),
					)
				}
			}
		}
	case .Finalizing:
		imgui.TextWrappedUnformatted("All frames sent. Waiting for FFmpeg to finish...")
		imgui.ProgressBar(-f32(elapsed + 1), {FILL, 0}, "")
	case .Publishing:
		imgui.TextUnformatted("Saving the completed MP4...")
	case .Stopping:
		if job.failure[0] == 0 {
			imgui.TextUnformatted("Cancelling export...")
		} else {
			imgui.TextUnformatted("Cleaning up after an error...")
		}
	}
	if job.stage != .Publishing do imgui.TextDisabledUnformatted(fmt.ctprintf("%.1f s elapsed", elapsed))
	imgui.EndChild()
	width := dialog_buttons({"Cancel"})
	imgui.BeginDisabled(job.stage == .Stopping)
	if imgui.Button("Cancel", {width, 0}) || imgui.IsItemActivated() || dialog_escape() do video_stop(job)
	imgui.EndDisabled()
}
