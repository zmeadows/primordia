package program

import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"

import rds_gpu "primordia:rds/gpu"
import "primordia:visualization"

import "vendor:glfw"

import "../../vendor/imgui"

// The export dialog is one modal popup whose content follows the stage, so the
// application stays dimmed between stages. While it is open, the caller
// ignores lifecycle keys and navigation, and the modal blocks other widgets.
Export_Stage :: enum {
	Closed,
	Configuring,
	Exporting,
	Succeeded,
	Failed,
}

Export_Region :: enum {
	Entire_Simulation,
	Current_View,
}

@(rodata)
EXPORT_REGION_NAMES := [Export_Region]cstring {
	.Entire_Simulation = "Entire simulation",
	.Current_View      = "Current view",
}

@(rodata)
EXPORT_REGION_DESCRIPTIONS := [Export_Region]cstring {
	.Entire_Simulation = "The complete simulation domain, whatever the camera shows. Contours have the width they have at Fit to View.",
	.Current_View      = "The region the camera shows, with contours as wide relative to the image as in the view.",
}

// A tier sets the shorter side, so the 16:9 tiers have the familiar video
// dimensions and 43:18 has 3440 × 1440 at QHD. The longer side follows the
// grid's aspect ratio, which both regions share.
Export_Resolution :: enum {
	Grid_Scale,
	Tier_480p,
	Tier_720p,
	Full_HD,
	QHD,
	UHD_4K,
	Tier_5K,
	UHD_8K,
	UHD_16K,
	Custom,
}

Export_Tier :: struct {
	short_side: int,
	name:       cstring, // widescreen or its transpose
}

@(rodata)
EXPORT_TIERS := [Export_Resolution]Export_Tier {
	.Grid_Scale = {},
	.Tier_480p  = {480, "480p SD"},
	.Tier_720p  = {720, "720p HD"},
	.Full_HD    = {1080, "Full HD"},
	.QHD        = {1440, "QHD"},
	.UHD_4K     = {2160, "4K UHD"},
	.Tier_5K    = {2880, "5K"},
	.UHD_8K     = {4320, "8K UHD"},
	.UHD_16K    = {8640, "16K"},
	.Custom     = {},
}

@(rodata)
COLOR_DEPTH_NAMES := [visualization.Color_Depth]cstring {
	.Eight   = "8-bit RGB",
	.Sixteen = "16-bit RGB",
}

@(rodata)
COLOR_DEPTH_DESCRIPTIONS := [visualization.Color_Depth]cstring {
	.Eight   = "256 levels per channel.",
	.Sixteen = "65,536 levels per channel, rendered and read back at 16 bits for smooth gradients.",
}

@(rodata)
COMPRESSION_NAMES := [PNG_Compression]cstring {
	.Fast     = "Fast",
	.Balanced = "Balanced",
	.Maximum  = "Maximum",
}

@(rodata)
COMPRESSION_DESCRIPTIONS := [PNG_Compression]cstring {
	.Fast     = "The quickest encoding and the largest file.",
	.Balanced = "Smaller files at moderate encoding time.",
	.Maximum  = "The smallest files and the slowest encoding.",
}

Export_Field :: enum {
	None,
	Multiplier,
	Width,
	Height,
	Density,
}

// The progress dialog first appears, at its own size, in its second frame.
// With vsync, swapping the frame after that waits until the compositor has
// taken it, so the dialog is on screen before the export blocks the application.
EXPORT_PROGRESS_FRAMES :: 3

// Settings persist for the session. The custom dimension entered last is
// authoritative, and the other follows the aspect ratio.
Export_Options :: struct {
	region:         Export_Region,
	resolution:     Export_Resolution,
	custom_axis:    int, // 0 for width, 1 for height
	custom_length:  int,
	grid_scale:     f64,
	sampling:       visualization.Sampling,
	feedback_field: Export_Field, // a rejected edit's field and reason, until the next edit
	feedback:       cstring,
}

// Text buffers keep headroom beyond the longest accepted text, since
// ImGui truncates an overflowing insertion without marking it.
Export_File_Fields :: struct {
	directory: [PATH_MAX + 8]u8,
	stem:      [NAME_MAX + 8]u8,
	accepted:  [PATH_MAX]u8,
}

Image_Export_Dialog :: struct {
	stage:            Export_Stage,
	options:          Export_Options,
	ppi:              int,
	depth:            visualization.Color_Depth,
	compression:      PNG_Compression,
	embed_simulation: bool,
	file:             Export_File_Fields,
	request:          Image_Export_Request,
	drawn_stage:      Export_Stage, // the stage of the previous frame's dialog
	progress_frames:  int,
	failure:          [8192]u8,
}

export_dialog_create :: proc() -> (dialog: Image_Export_Dialog) {
	dialog.options = {
		region     = .Entire_Simulation,
		resolution = .UHD_4K,
		grid_scale = 1,
		sampling   = .X2,
	}
	dialog.ppi = 300
	dialog.depth = .Sixteen
	dialog.compression = .Balanced
	dialog.embed_simulation = true
	copy(dialog.file.directory[:len(dialog.file.directory) - 1], default_export_directory(context.temp_allocator))
	return dialog
}

// Opens the dialog and suggests the next numbered file name in its directory.
export_dialog_open :: proc(dialog: ^Image_Export_Dialog) {
	dialog.stage = .Configuring
	dialog.options.feedback_field, dialog.options.feedback = .None, nil
	suggest_stem(&dialog.file, ".png")
}

suggest_stem :: proc(dialog: ^Export_File_Fields, extension: string) {
	dialog.stem = {}
	stem := next_export_stem(buffer_text(dialog.directory[:]), extension, context.temp_allocator)
	copy(dialog.stem[:len(dialog.stem) - 1], stem)
}

// Whether a stem has the form of a suggestion, primordia_N, or is empty.
@(private = "file")
is_suggested_stem :: proc(stem: string) -> bool {
	if stem == "" do return true
	if !strings.has_prefix(stem, EXPORT_STEM_PREFIX) do return false
	digits := stem[len(EXPORT_STEM_PREFIX):]
	return digits != "" && strings.trim_left(digits, "0123456789") == ""
}

@(private = "file")
buffer_text :: proc(buffer: []u8) -> string {
	return string(cstring(raw_data(buffer)))
}

// Runs the requested export, blocking until the image is saved or the export
// fails. Call once the progress dialog has been presented, before the frame
// begins. Discards the window's queued input, including the application's
// key presses, which the caller then clears.
export_dialog_run :: proc(
	dialog: ^Image_Export_Dialog,
	visual: ^visualization.Engine,
	sim: ^rds_gpu.Reaction_Diffusion_Sim,
) {
	assert(dialog.stage == .Exporting)
	failure := export_image(visual, sim, dialog.request)
	if failure == "" {
		dialog.stage = .Succeeded
	} else {
		dialog.failure = {}
		copy(dialog.failure[:len(dialog.failure) - 1], failure)
		dialog.stage = .Failed
	}

	// Input that arrived while the application was blocked was meant for nothing.
	glfw.PollEvents()
	io := imgui.GetIO()
	imgui.IO_ClearEventsQueue(io)
	imgui.IO_ClearInputKeys(io)
	imgui.IO_ClearInputMouse(io)
}

// The Export section at the bottom of the simulation sidebar, which does not
// scroll with it. Only one dialog can be opened at a time.
gui_export_footer :: proc(layout: Gui_Layout, simulation_available: bool) -> (image, video: bool) {
	height := layout.sidebar_height - layout.footer_y
	if height <= 0 do return
	defer imgui.End()
	if !sidebar_begin("Simulation Export", {0, layout.footer_y}, height, {.NoScrollbar, .NoScrollWithMouse}) {
		return
	}

	imgui.PushStyleColorImVec4(.Text, SECTION_COLOR)
	imgui.SeparatorText("Export")
	imgui.PopStyleColor()
	width := (imgui.GetContentRegionAvail().x - imgui.GetStyle().ItemSpacing.x) / 2
	hovered :: imgui.HoveredFlags_ForTooltip | imgui.HoveredFlags_AllowWhenDisabled

	imgui.BeginDisabled(!simulation_available)
	image = imgui.Button("Export Image", {width, 0})
	imgui.EndDisabled()
	if imgui.IsItemHovered(hovered) {
		if simulation_available {
			imgui.SetTooltip("Open image export (Ctrl+S).")
		} else {
			imgui.SetTooltip("Export needs a valid simulation. Correct the settings above.")
		}
	}

	imgui.SameLine()
	imgui.BeginDisabled(!simulation_available)
	video = imgui.Button("Export Video", {width, 0})
	imgui.EndDisabled()
	if imgui.IsItemHovered(hovered) {
		if simulation_available {
			imgui.SetTooltip("Export an independent simulation as an MP4 video.")
		} else {
			imgui.SetTooltip("Export needs a valid simulation. Correct the settings above.")
		}
	}
	return
}

// Scale in visible cells, rounding each axis independently as for the
// original one-pixel-per-cell output. Check before narrowing to GL sizes.
export_dimensions :: proc(
	options: ^Export_Options,
	resolution: Export_Resolution,
	grid: [2]int,
	region: visualization.Visible_Region,
) -> (
	dims: [2]int,
	problem: cstring,
) {
	switch resolution {
	case .Grid_Scale:
		for length, axis in region.size {
			pixels := math.round(length * options.grid_scale)
			if !(pixels >= 1 && pixels <= f64(max(i32))) {
				return {}, "Grid Scale must give 1 to 2147483647 pixels on each axis."
			}
			dims[axis] = int(pixels)
		}
	case .Custom:
		axis := options.custom_axis
		dims[axis] = options.custom_length
		dims[1 - axis] = scale_length(options.custom_length, grid[1 - axis], grid[axis])
	case .Tier_480p, .Tier_720p, .Full_HD, .QHD, .UHD_4K, .Tier_5K, .UHD_8K, .UHD_16K:
		short_axis := 1 if grid.x >= grid.y else 0
		short_side := EXPORT_TIERS[resolution].short_side
		dims[short_axis] = short_side
		dims[1 - short_axis] = scale_length(short_side, grid[1 - short_axis], grid[short_axis])
		// Conventional widescreen SD rounds the long side to 854.
		landscape := grid if grid.x >= grid.y else grid.yx
		if resolution == .Tier_480p && landscape / math.gcd(grid.x, grid.y) == {16, 9} {
			dims[1 - short_axis] = 854
		}
	}
	return dims, nil
}

// length * numerator / denominator, rounded half up, at least one. Derived
// from the exact ratio rather than from earlier rounded dimensions.
@(private = "file")
scale_length :: proc(length, numerator, denominator: int) -> int {
	scaled := (2 * i128(length) * i128(numerator) + i128(denominator)) / (2 * i128(denominator))
	return int(clamp(scaled, 1, i128(max(int))))
}

@(private = "file")
aspect_label :: proc(grid: [2]int) -> cstring {
	if index := grid_aspect_index(grid); index >= 0 do return GRID_ASPECTS[index].labels[int(grid.y > grid.x)]
	reduced := grid / math.gcd(grid.x, grid.y)
	return fmt.ctprintf("%d:%d", reduced.x, reduced.y)
}

@(private = "file")
resolution_label :: proc(resolution: Export_Resolution, dims: [2]int, grid: [2]int) -> cstring {
	#partial switch resolution {
	case .Grid_Scale:
		if dims.x == 0 do return "Grid Scale"
		return fmt.ctprintf("Grid Scale — %d × %d", dims.x, dims.y)
	case .Custom:
		return "Custom"
	}
	reduced := grid / math.gcd(grid.x, grid.y)
	name: cstring
	if reduced == {16, 9} || reduced == {9, 16} {
		name = EXPORT_TIERS[resolution].name
	} else if reduced == {43, 18} && resolution == .QHD {
		name = "UWQHD"
	} else if reduced == {6, 13} || reduced == {9, 20} {
		if resolution == .Full_HD do name = "FHD+"
		if resolution == .QHD do name = "QHD+"
	}
	if name != nil do return fmt.ctprintf("%s — %d × %d", name, dims.x, dims.y)
	return fmt.ctprintf("%d × %d", dims.x, dims.y)
}

dialog_heading :: proc(bold_font: ^imgui.Font, text: cstring) {
	imgui.PushFontFloat(bold_font, 0)
	imgui.TextUnformatted(text)
	imgui.PopFont()
}

// Places a row of buttons at the right edge, each at least a common width.
dialog_buttons :: proc(labels: []cstring) -> (width: f32) {
	style := imgui.GetStyle()
	width = 6 * imgui.GetFontSize()
	for label in labels do width = max(width, imgui.CalcTextSize(label).x + 2 * style.FramePadding.x)
	total := f32(len(labels)) * width + f32(len(labels) - 1) * style.ItemSpacing.x
	imgui.Spacing()
	imgui.SetCursorPosX(imgui.GetCursorPosX() + max(0, imgui.GetContentRegionAvail().x - total))
	return width
}

accent_button :: proc(label: cstring, width: f32) -> bool {
	imgui.PushStyleColorImVec4(.Button, ACCENT)
	imgui.PushStyleColorImVec4(.ButtonHovered, ACCENT_HOVERED)
	imgui.PushStyleColorImVec4(.ButtonActive, ACCENT_ACTIVE)
	defer imgui.PopStyleColor(3)
	return imgui.Button(label, {width, 0})
}

// Escape answers the dialog unless it is meant for an active text field,
// which it reverts, or a dropdown or a dialog stacked above this one.
dialog_escape :: proc() -> bool {
	return(
		!dropdown_escape_pending() &&
		imgui.IsKeyPressed(.Escape, false) &&
		!imgui.IsAnyItemActive() &&
		!imgui.IsPopupOpen("", imgui.PopupFlags_AnyPopupId) \
	)
}

@(private = "file")
value_column :: proc() {
	imgui.SetCursorPosX(imgui.GetStyle().WindowPadding.x + LABEL_COLUMN_WIDTH * imgui.GetFontSize())
}

// Submits the export dialog while it is open. A simulation is available only
// while one exists, and the view is the framebuffer size of the interactive
// simulation viewport, which sets the scale of pixel-sized artistic settings.
gui_export_dialog :: proc(
	dialog: ^Image_Export_Dialog,
	visual: ^visualization.Engine,
	simulation_available: bool,
	provenance: Simulation_Provenance,
	camera_view: visualization.Visible_Region,
	view_size: [2]i32,
	settings: visualization.Settings,
	bold_font: ^imgui.Font,
) {
	if dialog.stage == .Closed {
		dialog.drawn_stage = .Closed
		return
	}

	POPUP :: "##image_export"
	if !imgui.IsPopupOpen(POPUP) {
		dropdown_clear_focus()
		imgui.OpenPopup(POPUP)
	}
	font_size := imgui.GetFontSize()
	MARGIN :: 16
	display := imgui.GetIO().DisplaySize
	width := 34 * font_size if dialog.stage == .Configuring else 26 * font_size
	width = max(1, min(width, display.x - 2 * MARGIN))
	imgui.SetNextWindowPos(display / 2, .Always, {0.5, 0.5})
	imgui.SetNextWindowSizeConstraints({width, 0}, {width, max(1, display.y - 2 * MARGIN)})
	flags := imgui.WindowFlags{.NoTitleBar, .NoMove, .NoResize, .NoSavedSettings, .AlwaysAutoResize}

	// Automatic resizing fits the previous frame's content, so the first frame
	// of a new stage is invisible rather than misshapen. Hiding the popup would
	// also drop the dimming and skip the content, as would an alpha of exactly
	// zero; this alpha rounds every 8-bit color to transparent.
	resizing := dialog.drawn_stage != .Closed && dialog.drawn_stage != dialog.stage
	dialog.drawn_stage = dialog.stage
	if resizing do imgui.PushStyleVar(.Alpha, 0.001)
	defer if resizing do imgui.PopStyleVar()
	if !imgui.BeginPopupModal(POPUP, nil, flags) do return
	defer imgui.EndPopup()

	request := &dialog.request
	description := fmt.ctprintf("%d × %d · %s PNG", request.size.x, request.size.y, COLOR_DEPTH_NAMES[request.depth])
	samples := fmt.ctprintf("%d × %d samples per pixel", int(request.sampling), int(request.sampling))
	switch dialog.stage {
	case .Closed:
	case .Configuring:
		gui_export_configuration(
			dialog,
			visual,
			simulation_available,
			provenance,
			camera_view,
			view_size,
			settings,
			bold_font,
		)
	case .Exporting:
		dialog_heading(bold_font, "Exporting image...")
		imgui.Spacing()
		imgui.TextUnformatted(description)
		imgui.TextUnformatted(samples)
		dialog.progress_frames += 1
	case .Succeeded:
		dialog_heading(bold_font, "Image exported")
		imgui.Spacing()
		imgui.TextWrappedUnformatted(fmt.ctprintf("%s", request.path))
		imgui.TextDisabledUnformatted(description)
		button_width := dialog_buttons({"OK"})
		if accent_button("OK", button_width) || dialog_escape() || imgui.IsKeyPressed(.Enter, false) {
			dialog.stage = .Closed
		}
	case .Failed:
		dialog_heading(bold_font, "Export failed")
		imgui.Spacing()
		error_text(cstring(raw_data(dialog.failure[:])))
		imgui.PushStyleColorImVec4(.Text, imgui.GetStyle().Colors[imgui.Col.TextDisabled])
		imgui.TextWrappedUnformatted(fmt.ctprintf("%s", request.path))
		imgui.TextUnformatted(description)
		imgui.TextUnformatted(samples)
		imgui.PopStyleColor()
		button_width := dialog_buttons({"Cancel", "Back to Export"})
		if imgui.Button("Cancel", {button_width, 0}) || dialog_escape() do dialog.stage = .Closed
		imgui.SameLine()
		if accent_button("Back to Export", button_width) do dialog.stage = .Configuring
	}
	if dialog.stage == .Closed do imgui.CloseCurrentPopup()
}

gui_export_composition :: proc(
	options: ^Export_Options,
	grid: [2]int,
	camera_view: visualization.Visible_Region,
) -> visualization.Visible_Region {
	section("Composition")
	row_label("Region", "The part of the simulation domain to render.")
	choice_combo("##region", &options.region, EXPORT_REGION_NAMES, EXPORT_REGION_DESCRIPTIONS)
	region := camera_view
	if options.region == .Entire_Simulation do region = {{0, 0}, {f64(grid.x), f64(grid.y)}}
	row_label("Aspect ratio", "The simulation grid's aspect ratio, which both regions share.")
	imgui.TextUnformatted(aspect_label(grid))

	return region
}

gui_export_resolution :: proc(
	options: ^Export_Options,
	grid: [2]int,
	region: visualization.Visible_Region,
) -> (
	dims: [2]int,
	problem: cstring,
) {
	section("Resolution")
	dims, problem = export_dimensions(options, options.resolution, grid, region)
	row_label(
		"Preset",
		"Tiers set the shorter side; the longer side follows the aspect ratio. Grid Scale multiplies the visible region in cells.",
	)
	resolution_combo := dropdown_begin(
		"##resolution",
		resolution_label(options.resolution, dims, grid),
		{.HeightLargest},
	)
	next_resolution := options.resolution
	if resolution_combo.open {
		for resolution in Export_Resolution {
			selected := resolution == options.resolution
			candidate, _ := export_dimensions(options, resolution, grid, region)
			if dropdown_selectable(resolution_combo, resolution_label(resolution, candidate, grid), selected) {
				next_resolution = resolution
			}
			if selected do imgui.SetItemDefaultFocus()
		}
		dropdown_end(resolution_combo)
	} else if resolution_combo.step != 0 {
		next_resolution = dropdown_cycle_enum(options.resolution, resolution_combo.step)
	}
	if next_resolution != options.resolution {
		options.feedback_field, options.feedback = .None, nil
		if next_resolution == .Custom {
			// Start from the shorter side, falling back to the grid when
			// the multiplier cannot produce valid dimensions.
			if problem != nil do dims = grid
			options.custom_axis = 1 if dims.x >= dims.y else 0
			options.custom_length = dims[options.custom_axis]
		}
		options.resolution = next_resolution
		dims, problem = export_dimensions(options, next_resolution, grid, region)
	}

	if options.resolution == .Grid_Scale {
		row_label(
			"Grid multiplier",
			"Pixels per visible cell. Use 1 for the original grid scale or a fraction to downsample.",
		)
		// Entered text and steps propose a multiplier the same way.
		propose_multiplier :: proc(options: ^Export_Options, value: f64, issue: cstring) {
			issue := issue
			if issue == nil && value <= 0 do issue = "Enter a positive grid multiplier."
			options.feedback_field, options.feedback = .Multiplier, issue
			if issue == nil do options.grid_scale = value
		}

		imgui.SetNextItemWidth(step_field_width())
		applied, value, issue := numeric_field("##grid_scale", options.grid_scale, false)
		if applied do propose_multiplier(options, value, issue)
		direction, fine := step_buttons(
			"Multiply or divide by 2, or by 2^0.1 (about 1.072) with Shift.",
			applied && options.feedback != nil,
		)
		if direction != 0 {
			value, issue = number_in_range(scale_number(options.grid_scale, false, 2, direction, fine), single = false)
			propose_multiplier(options, value, issue)
		}
		if applied || direction != 0 do dims, problem = export_dimensions(options, options.resolution, grid, region)
		show_export_feedback(options, .Multiplier)
		if problem != nil do return {}, problem
	}

	row_label(
		"Dimensions",
		"Output pixels, independent of the grid and the window. Choose Custom to enter either dimension; the other follows the aspect ratio.",
	)
	custom := options.resolution == .Custom
	times_width := imgui.CalcTextSize("×").x
	input_width := (imgui.GetContentRegionAvail().x - times_width - 2 * imgui.GetStyle().ItemSpacing.x) / 2
	imgui.BeginDisabled(!custom)
	for axis in 0 ..< 2 {
		if axis == 1 {
			imgui.SameLine()
			imgui.TextUnformatted("×")
			imgui.SameLine()
		}
		label: cstring = "##width" if axis == 0 else "##height"
		imgui.SetNextItemWidth(input_width)
		applied, value, issue := input_count(
			label,
			dims[axis],
			int(max(i32)),
			"Dimensions are limited to 2147483647 pixels.",
		)
		field := Export_Field.Width if axis == 0 else Export_Field.Height
		if applied && custom {
			options.feedback_field, options.feedback = field, issue
			if issue == nil {
				options.custom_axis, options.custom_length = axis, value
				dims, problem = export_dimensions(options, .Custom, grid, region)
			}
		}
	}
	imgui.EndDisabled()
	show_export_feedback(options, .Width)
	show_export_feedback(options, .Height)

	return dims, problem
}

gui_export_sampling :: proc(options: ^Export_Options) {
	row_label(
		"Sampling",
		"Field samples per output pixel, averaged in linear light. Independent of the view's sampling.",
	)
	// Export always uses explicit sampling, after Automatic in the view list.
	sampling_combo("##export_sampling", &options.sampling, SAMPLING_CHOICES[1:])
}

@(private = "file")
gui_export_configuration :: proc(
	dialog: ^Image_Export_Dialog,
	visual: ^visualization.Engine,
	simulation_available: bool,
	provenance: Simulation_Provenance,
	camera_view: visualization.Visible_Region,
	view_size: [2]i32,
	settings: visualization.Settings,
	bold_font: ^imgui.Font,
) {
	if dialog_escape() do dialog.stage = .Closed
	grid := provenance.settings.dims

	dialog_heading(bold_font, "Export Image")

	options := &dialog.options
	region := gui_export_composition(options, grid, camera_view)
	dims, resolution_problem := gui_export_resolution(options, grid, region)

	row_label(
		"Print density",
		"Pixels per inch, stored in the PNG. It sets the printed size, not the pixel dimensions or the rendering.",
	)
	imgui.SetNextItemWidth(5 * imgui.GetFontSize())
	if applied, value, problem := input_count("##ppi", dialog.ppi, MAX_PPI, "PNG stores at most 54546084 PPI.");
	   applied {
		options.feedback_field, options.feedback = .Density, problem
		if problem == nil do dialog.ppi = value
	}
	imgui.SameLine()
	imgui.TextUnformatted("PPI")
	show_export_feedback(options, .Density)
	if resolution_problem == nil {
		inches := [2]f64{f64(dims.x), f64(dims.y)} / f64(dialog.ppi)
		value_column()
		imgui.TextDisabledUnformatted(fmt.ctprintf("%.2f × %.2f in", inches.x, inches.y))
		value_column()
		imgui.TextDisabledUnformatted(fmt.ctprintf("%.2f × %.2f cm", 2.54 * inches.x, 2.54 * inches.y))
	}

	section("Quality")
	gui_export_sampling(options)
	row_label("Bit depth", "Bits per color channel. The image is opaque RGB without alpha.")
	choice_combo("##depth", &dialog.depth, COLOR_DEPTH_NAMES, COLOR_DEPTH_DESCRIPTIONS)
	row_label("Compression", "Lossless at every setting; only file size and encoding time differ.")
	choice_combo("##compression", &dialog.compression, COMPRESSION_NAMES, COMPRESSION_DESCRIPTIONS)

	section("File")
	row_label("Format", "Lossless PNG with sRGB color, print density and creation time.")
	imgui.TextUnformatted("PNG (lossless)")

	file_problem, destination_exists, create_directory := gui_export_file(&dialog.file, ".png")
	imgui.Checkbox("Embed simulation parameters", &dialog.embed_simulation)
	tooltip(
		"Store the preset, grid, f, k, r, s, initial condition, seed, simulated time and step count in the PNG. Standard metadata is always stored.",
	)

	if resolution_problem == nil {
		section("Summary")
		sample_bytes := 8 * int(options.sampling) * int(options.sampling)
		channel_bytes := 1 if dialog.depth == .Eight else 2
		pixel_count := f64(dims.x) * f64(dims.y)
		row_label("Image", "Output megapixels.")
		imgui.TextUnformatted(fmt.ctprintf("%.2f MP", pixel_count / 1e6))
		row_label("Color data", "The uncompressed RGB image in memory. The file is smaller.")
		imgui.TextUnformatted(format_byte_estimate(pixel_count * f64(3 * channel_bytes)))
		row_label(
			"Sample field",
			"The GPU allocation for the visualization field, separate from the image. Total memory use is higher, and available memory is not checked.",
		)
		imgui.TextUnformatted(format_byte_estimate(pixel_count * f64(sample_bytes)))
	}

	// The first problem that prevents exporting, in the order of the controls.
	problem: cstring
	if !simulation_available {
		problem = "There is no valid simulation to export."
	} else if view_size.x <= 0 || view_size.y <= 0 {
		problem = "Enlarge the window to show the simulation. Line widths in the image scale from the view."
	} else if resolution_problem != nil {
		problem = resolution_problem
	} else if problem = visualization.export_problem(
		visual,
		provenance.settings.fk,
		settings.field,
		dims,
		options.sampling,
	); problem == nil {
		problem = png_problem(dims, dialog.depth)
	}
	if problem == nil do problem = file_problem
	if problem != nil do error_text(problem)

	width := dialog_buttons({"Cancel", "Export PNG"})
	if imgui.Button("Cancel", {width, 0}) do dialog.stage = .Closed
	imgui.SameLine()
	imgui.BeginDisabled(problem != nil)
	if accent_button("Export PNG", width) {
		// The longer side is the reference for both images, which share the
		// view's aspect ratio. The full domain appears as at Fit to View.
		pixel_scale := f64(max(dims.x, dims.y)) / f64(max(view_size.x, view_size.y))
		dialog.request = {
			destination      = export_destination(&dialog.file, ".png", create_directory),
			region           = region,
			settings         = settings,
			sampling         = options.sampling,
			pixel_scale      = f32(pixel_scale),
			size             = dims,
			depth            = dialog.depth,
			compression      = dialog.compression,
			ppi              = dialog.ppi,
			provenance       = provenance,
			embed_simulation = dialog.embed_simulation,
		}
		if destination_exists {
			dropdown_clear_focus()
			imgui.OpenPopup("##replace_export")
		} else {
			dialog.stage, dialog.progress_frames = .Exporting, 0
		}
	}
	imgui.EndDisabled()

	if gui_confirm_replace(dialog.request.path, bold_font) {
		dialog.request.replace = true
		dialog.stage, dialog.progress_frames = .Exporting, 0
	}
}

gui_export_file :: proc(
	dialog: ^Export_File_Fields,
	extension: cstring,
) -> (
	problem: cstring,
	destination_exists, create: bool,
) {
	style := imgui.GetStyle()
	row_label("Directory", "An absolute path. ~ and environment variables are not expanded.")
	DIRECTORY_CAPACITY :: len(dialog.directory)
	imgui.PushItemFlag({.LiveEditOnInputText}, false)
	directory_applied := imgui.InputText("##directory", cstring(&dialog.directory[0]), DIRECTORY_CAPACITY)
	imgui.PopItemFlag()
	directory := buffer_text(dialog.directory[:])
	if directory_applied && os.is_absolute_path(directory) && len(directory) < PATH_MAX {
		// A clean path names the same directory and shows it plainly.
		cleaned, _ := os.clean_path(directory, context.temp_allocator)
		dialog.directory = {}
		copy(dialog.directory[:DIRECTORY_CAPACITY - 1], cleaned)
		directory = buffer_text(dialog.directory[:])
		// A new directory has its own next index. A name the user entered is kept.
		if is_suggested_stem(buffer_text(dialog.stem[:])) do suggest_stem(dialog, string(extension))
	}
	directory_problem, directory_notice, create_directory := export_directory_status(directory)
	if directory_notice != nil do imgui.TextDisabledUnformatted(directory_notice)

	row_label("File name", "The name of the file within the directory.")
	extension_width := imgui.CalcTextSize(extension).x
	imgui.SetNextItemWidth(imgui.GetContentRegionAvail().x - extension_width - style.ItemInnerSpacing.x)
	imgui.InputText("##file_name", cstring(&dialog.stem[0]), len(dialog.stem))
	imgui.SameLine(0, style.ItemInnerSpacing.x)
	imgui.TextUnformatted(extension)
	stem := buffer_text(dialog.stem[:])
	stem_problem := export_stem_problem(stem, string(extension))
	destination_exists = false
	if stem_problem == nil && directory_problem == nil {
		path := fmt.tprintf("%s/%s%s", strings.trim_right(directory, "/"), stem, extension)
		if len(path) >= PATH_MAX do stem_problem = "The path is too long."
		if info, err := os.lstat(path, context.temp_allocator); err == nil {
			destination_exists = true
			if info.type == .Directory do stem_problem = "A directory with this name exists."
		}
	}
	if stem_problem == nil && destination_exists {
		imgui.TextDisabledUnformatted("A file with this name exists. Exporting asks before replacing it.")
	}
	return directory_problem if directory_problem != nil else stem_problem, destination_exists, create_directory
}

export_destination :: proc(fields: ^Export_File_Fields, extension: string, create: bool) -> Export_Destination {
	directory := strings.trim_right(buffer_text(fields.directory[:]), "/")
	path := fmt.bprintf(fields.accepted[:], "%s/%s%s", directory, buffer_text(fields.stem[:]), extension)
	return {directory = path[:max(1, len(directory))], path = path, create_directory = create}
}

gui_confirm_replace :: proc(path: string, bold_font: ^imgui.Font) -> (confirmed: bool) {
	// Confirming a replacement keeps the configuration beneath it.
	imgui.SetNextWindowPos(imgui.GetIO().DisplaySize / 2, .Always, {0.5, 0.5})
	imgui.SetNextWindowSizeConstraints({26 * imgui.GetFontSize(), 0}, {26 * imgui.GetFontSize(), max(f32)})
	replace_flags := imgui.WindowFlags{.NoTitleBar, .NoMove, .NoResize, .NoSavedSettings, .AlwaysAutoResize}
	if imgui.BeginPopupModal("##replace_export", nil, replace_flags) {
		dialog_heading(bold_font, "Replace existing file?")
		imgui.Spacing()
		imgui.TextWrappedUnformatted(fmt.ctprintf("%s", path))
		imgui.TextDisabledUnformatted("The existing file is replaced only once the new file is complete.")
		buttons_width := dialog_buttons({"Cancel", "Replace"})
		if imgui.Button("Cancel", {buttons_width, 0}) || dialog_escape() do imgui.CloseCurrentPopup()
		imgui.SameLine()
		if accent_button("Replace", buttons_width) {
			confirmed = true
			imgui.CloseCurrentPopup()
		}
		imgui.EndPopup()
	}
	return
}

@(private = "file")
show_export_feedback :: proc(options: ^Export_Options, field: Export_Field) {
	if options.feedback == nil || options.feedback_field != field do return
	error_text(fmt.ctprintf("Not applied. %s", options.feedback))
}

// An estimate of one allocation in binary units.
@(private = "file")
format_byte_estimate :: proc(bytes: f64) -> cstring {
	if bytes >= f64(max(int)) do return "Too large"
	return fmt.ctprint(format_bytes(int(bytes)))
}

// Why a directory cannot receive an export, or a notice about it. Only the
// default directory is created when missing; others must exist.
@(private = "file")
export_directory_status :: proc(directory: string) -> (problem, notice: cstring, create: bool) {
	if directory == "" do return "Enter a directory.", nil, false
	if !os.is_absolute_path(directory) {
		return "Enter an absolute path, starting with /. ~ is not expanded.", nil, false
	}
	if len(directory) >= PATH_MAX do return "The directory path is too long.", nil, false
	info, err := os.stat(directory, context.temp_allocator)
	if err == nil {
		if info.type != .Directory do return "This path is not a directory.", nil, false
		return nil, nil, false
	}
	if err == .Not_Exist {
		default := default_export_directory(context.temp_allocator)
		cleaned, _ := os.clean_path(directory, context.temp_allocator)
		if default != "" && cleaned == default do return nil, "The default directory will be created.", true
		return "The directory does not exist.", nil, false
	}
	return fmt.ctprintf("The directory is inaccessible: %s.", os.error_string(err)), nil, false
}

// A field for a whole number from 1 to maximum that applies its text only on
// Enter or on losing focus. Returns true when text was applied, with its
// value or the reason it was rejected, which outlives the frame. Characters
// are not filtered, so that malformed text is rejected rather than read as
// another number.
@(private = "file")
input_count :: proc(
	label: cstring,
	value, maximum: int,
	too_large: cstring,
) -> (
	applied: bool,
	result: int,
	problem: cstring,
) {
	MAX_LENGTH :: 24
	CAPACITY :: 32
	#assert(CAPACITY - 1 - 3 > MAX_LENGTH)
	buffer: [CAPACITY]u8
	fmt.bprintf(buffer[:CAPACITY - 1], "%d", value)
	text := cstring(raw_data(buffer[:]))

	imgui.PushItemFlag({.LiveEditOnInputText}, false)
	applied = imgui.InputText(label, text, CAPACITY, {.AutoSelectAll})
	imgui.PopItemFlag()
	if !applied do return false, 0, nil

	digits := strings.trim(string(text), " ")
	if len(text) > MAX_LENGTH || digits == "" || strings.trim_left(digits, "0123456789") != "" {
		return true, 0, "Enter a whole number."
	}
	for c in transmute([]u8)digits {
		digit := int(c - '0')
		if result > (maximum - digit) / 10 do return true, 0, too_large
		result = 10 * result + digit
	}
	if result < 1 do return true, 0, "Enter at least 1."
	return true, result, nil
}
