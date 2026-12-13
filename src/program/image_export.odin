package program

import "base:runtime"
import "core:compress"
import "core:compress/deflate"
import "core:encoding/json"
import "core:fmt"
import "core:hash"
import "core:image"
import "core:image/png"
import "core:os"
import "core:strings"
import "core:time"

import "primordia:rds"
import rds_gpu "primordia:rds/gpu"
import "primordia:visualization"

// The largest density whose pixels per meter fit the PNG pHYs chunk.
MAX_PPI :: (int(max(i32)) * 254 + 126) / 10000

PNG_Compression :: enum {
	Fast,
	Balanced,
	Maximum,
}

// Every level is lossless. The encoder chooses row filters adaptively.
@(rodata)
PNG_COMPRESSION_LEVELS := [PNG_Compression]deflate.Deflate_Level {
	.Fast     = .Level_1,
	.Balanced = .Level_6,
	.Maximum  = .Level_9,
}

// The simulation that an exported image shows, for its optional metadata.
Simulation_Provenance :: struct {
	preset:          rds.Pattern_Preset,
	preset_modified: bool,
	settings:        rds.Reaction_Diffusion_Settings,
	steps:           int,
	simulated_time:  f64,
}

// The strings refer to storage that must outlive the export.
Image_Export_Request :: struct {
	using destination: Export_Destination,
	region:            visualization.Visible_Region,
	settings:          visualization.Settings,
	sampling:          visualization.Sampling,
	pixel_scale:       f32,
	size:              [2]int,
	depth:             visualization.Color_Depth,
	compression:       PNG_Compression,
	ppi:               int,
	provenance:        Simulation_Provenance,
	embed_simulation:  bool,
}

// The reason the PNG encoder cannot encode an RGB image of size pixels, or nil.
png_problem :: proc(size: [2]int, depth: visualization.Color_Depth) -> cstring {
	MAX_AXIS :: int(max(i32))
	if size.x < 1 || size.y < 1 || size.x > MAX_AXIS || size.y > MAX_AXIS do return "Invalid image dimensions."
	pixels := size.x * size.y
	if pixels > image.MAX_DIMENSIONS {
		return fmt.ctprintf(
			"The PNG encoder accepts at most %d pixels; this image has %d.",
			image.MAX_DIMENSIONS,
			pixels,
		)
	}
	row_bytes := (6 if depth == .Sixteen else 3) * size.x
	if deflate.compress_zlib_bound((row_bytes + 1) * size.y) > compress.COMPRESS_OUTPUT_ALLOCATE_MAX {
		return "The image is too large for the PNG encoder's output buffer."
	}
	return nil
}

// Renders, encodes and saves the requested image. Returns an empty string
// once the complete PNG is at request.path. Otherwise returns the reason in
// temporary memory, with any existing file at request.path unchanged and the
// temporary file removed.
export_image :: proc(
	visual: ^visualization.Engine,
	sim: ^rds_gpu.Reaction_Diffusion_Sim,
	request: Image_Export_Request,
) -> (
	failure: string,
) {
	channel_bytes := 1 if request.depth == .Eight else 2
	img := image.Image {
		width    = request.size.x,
		height   = request.size.y,
		channels = 3,
		depth    = 8 * channel_bytes,
	}
	defer delete(img.pixels)

	// Release the offscreen allocations before encoding the PNG.
	{
		rates := request.provenance.settings.fk
		target, problem := visualization.export_create(
			visual,
			rates,
			request.settings.field,
			request.size,
			request.sampling,
			request.depth,
		)
		if problem != nil do return string(problem)
		defer visualization.export_destroy(&target)

		byte_count := 3 * channel_bytes * img.width * img.height
		err: runtime.Allocator_Error
		img.pixels, err = non_zero_make([dynamic]u8, byte_count)
		if err != nil do return fmt.tprintf("Could not allocate %s for the image.", format_bytes(byte_count))

		problem = visualization.export_render(
			&target,
			sim,
			rates,
			request.region,
			request.settings,
			request.pixel_scale,
			img.pixels[:],
		)
		if problem != nil do return string(problem)
	}

	encoded: [dynamic]u8
	defer delete(encoded)
	encoder_error := png.save_to_buffer(&encoded, &img, level = PNG_COMPRESSION_LEVELS[request.compression])
	if encoder_error != nil do return fmt.tprintf("The PNG encoder failed: %v.", encoder_error)
	delete(img.pixels)
	img.pixels = nil

	metadata, ok := png_metadata(request)
	if !ok do return "Could not construct the PNG metadata."
	defer delete(metadata)
	return save_png(request, encoded[:], metadata[:])
}

// Ancillary chunks, which precede the image data so that readers find them
// without scanning it. sRGB identifies the encoding the renderer writes. gAMA
// and cHRM repeat it, with the values the PNG specification prescribes, for
// decoders that ignore sRGB.
@(private = "file")
png_metadata :: proc(request: Image_Export_Request) -> (metadata: [dynamic]u8, ok: bool) {
	// Appending can leave a partial chunk on allocation failure. Only the
	// completed buffer can reach save_png.
	chunks: [dynamic]u8
	defer if !ok do delete(chunks)

	append_chunk(&chunks, "sRGB", "\x00") or_return // perceptual rendering intent
	gamma := be32(45455)
	append_chunk(&chunks, "gAMA", string(gamma[:])) or_return
	chromaticities: [32]u8
	for value, i in ([8]u32{31270, 32900, 64000, 33000, 30000, 60000, 15000, 6000}) {
		bytes := be32(value)
		copy(chromaticities[4 * i:], bytes[:])
	}
	append_chunk(&chunks, "cHRM", string(chromaticities[:])) or_return

	// Pixels per meter, rounded to the nearest integer.
	density: [9]u8
	ppm := be32(u32((request.ppi * 10000 + 127) / 254))
	copy(density[0:], ppm[:])
	copy(density[4:], ppm[:])
	density[8] = 1 // the unit is the meter
	append_chunk(&chunks, "pHYs", string(density[:])) or_return

	now := time.now()
	year, month, day := time.date(now)
	hour, minute, second := time.clock(now)
	modified := [7]u8{u8(year >> 8), u8(year), u8(month), u8(day), u8(hour), u8(minute), u8(second)}
	append_chunk(&chunks, "tIME", string(modified[:])) or_return
	created_bytes: [20]u8
	created := fmt.bprintf(
		created_bytes[:],
		"%04d-%02d-%02dT%02d:%02d:%02dZ",
		year,
		int(month),
		day,
		hour,
		minute,
		second,
	)
	if len(created) != len(created_bytes) do return
	append_chunk(&chunks, "tEXt", "Software\x00Primordia") or_return
	append_chunk(&chunks, "tEXt", "Creation Time\x00", created) or_return

	// Settings of the simulation itself, which can differ from its preset's.
	if request.embed_simulation {
		p := request.provenance
		// Some presets start from conditions the sidebar does not list.
		initial_condition := string(initial_condition_name(p.settings.init))
		preset := string(PATTERN_PRESET_NAMES[p.preset])
		preset_condition: string
		if initial_condition == "Custom" && p.settings.init == rds.pattern_preset_settings(p.preset).init {
			err: runtime.Allocator_Error
			preset_condition, err = strings.concatenate({preset, " preset"})
			if err != nil do return
			initial_condition = preset_condition
		}
		defer delete(preset_condition)
		Simulation_Description :: struct {
			preset:            string,
			preset_modified:   bool,
			grid:              [2]int,
			f, k, r, s:        f64,
			initial_condition: string,
			seed:              u64,
			simulated_time:    f64,
			steps:             int,
		}
		description := Simulation_Description {
			preset            = preset,
			preset_modified   = p.preset_modified,
			grid              = p.settings.dims,
			f                 = p.settings.fk.f,
			k                 = p.settings.fk.k,
			r                 = p.settings.diffusion.r,
			s                 = p.settings.diffusion.s,
			initial_condition = initial_condition,
			seed              = p.settings.seed,
			simulated_time    = p.simulated_time,
			steps             = p.steps,
		}
		// Odin's JSON builder reports a partial write as an allocation
		// error. Keep the builder as the owner of its full capacity.
		text: strings.Builder
		defer strings.builder_destroy(&text)
		if json.marshal_to_builder(&text, description, {pretty = true, use_spaces = true, spaces = 2}) != nil do return

		// Uncompressed UTF-8 text with no language tag or translated keyword.
		append_chunk(&chunks, "iTXt", "Primordia Simulation\x00\x00\x00\x00\x00", strings.to_string(text)) or_return
	}
	return chunks, true
}

@(private = "file")
be32 :: proc(value: u32) -> [4]u8 {
	return {u8(value >> 24), u8(value >> 16), u8(value >> 8), u8(value)}
}

// Appends a chunk: data length, type, data and the CRC of type and data.
@(private = "file")
append_chunk :: proc(chunks: ^[dynamic]u8, type: string, data: ..string) -> bool {
	assert(len(type) == 4)
	size: int
	for part in data do size += len(part)
	length := be32(u32(size))
	_, err := append(chunks, ..length[:])
	if err != nil do return false
	start := len(chunks)
	_, err = append(chunks, type)
	if err != nil do return false
	for part in data {
		_, err = append(chunks, part)
		if err != nil do return false
	}
	crc := be32(hash.crc32(chunks[start:]))
	_, err = append(chunks, ..crc[:])
	return err == nil
}

// Writes the encoded PNG, with the metadata chunks after its header chunk, to
// a temporary file in the destination directory and commits it only when it
// is complete.
@(private = "file")
save_png :: proc(request: Image_Export_Request, encoded, metadata: []u8) -> (failure: string) {
	// The encoder writes the signature and then the 13-byte IHDR chunk.
	HEADER_END :: 8 + 4 + 4 + 13 + 4
	assert(len(encoded) > HEADER_END && string(encoded[12:16]) == "IHDR")

	file, problem := export_file_create(request.destination)
	if problem != "" do return problem
	_, err := os.write(file, encoded[:HEADER_END])
	if err == nil do _, err = os.write(file, metadata)
	if err == nil do _, err = os.write(file, encoded[HEADER_END:])
	result := export_file_close(file, request.destination, err == nil)
	if err != nil do return fmt.tprintf("Could not write the image: %s. %s", os.error_string(err), result)
	return result
}

// A byte count in binary units, such as 47.5 MiB.
format_bytes :: proc(bytes: int) -> string {
	UNITS := [?]string{"bytes", "KiB", "MiB", "GiB", "TiB"}
	value := f64(bytes)
	unit := 0
	for value >= 1024 && unit < len(UNITS) - 1 {
		value /= 1024
		unit += 1
	}
	if unit == 0 do return fmt.tprintf("%d bytes", bytes)
	return fmt.tprintf("%.1f %s", value, UNITS[unit])
}
