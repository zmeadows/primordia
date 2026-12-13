# Video export

Findings from qualifying the FFmpeg video export (December 2026: Debian
FFmpeg 7.1.6, x264, x265 4.1, zimg, Mesa 25.0.7 radeonsi, RX 6900 XT).
Re-measure before relying on them with other versions or hardware.

## Color

- The exporter keeps sRGB code values and tags the transfer as
  `iec61966-2-1`; only the matrix and range are converted (full RGB to
  limited BT.709 YCbCr, BT.709 primaries). Owner-approved in Phase 3.
- zimg's `709` transfer is the display-referred BT.1886 curve (gamma 2.4).
  Converting sRGB to it raised dark values: gray 16, 32 and 64 became 28, 43
  and 74 when shown without transfer conversion.
- mpv (gpu-next, default `target-trc=auto`) and Kdenlive/MLT show SDR code
  values as they are. With the BT.709 transfer, both displayed the same
  frames about 6 levels lighter on average and up to 9 in the shadows. With
  the sRGB tag the mean difference from the source was at most 0.6 levels.
- Browsers and other players that convert between transfers were not tested.

## Fidelity limits

Measured on 640 × 360 scenes rendered with 2 × 2 sampling, in 8-bit levels
against the raw exporter frames:

- Full-resolution (4:4:4) conversion error is at most 2 levels (H.264) and 1
  (HEVC). The conversion is correct; differences come from 4:2:0 and
  compression.
- 4:2:0 chroma dominates at saturated edges (99.9th percentile about 55
  levels, maximum about 100). No CRF fixes it. Only 4:4:4 would, at the cost
  of compatibility.
- HEVC at CRF 17 softens thin dark contours in B-frames: the 99.9th
  percentile on edges was 35 levels, against 17 for H.264 at CRF 16. Matching
  H.264 needed about CRF 11 at 2.1 times the size. The profiles were not
  retuned.
- Elsewhere, compression alone stays within about 13 levels at the 99.9th
  percentile, and frame-to-frame flicker in static regions within about 5.

## Export eligibility

PNG and MP4 require valid committed settings and no rejected proposals in
either sidebar or the active dialog. Reopening retains outstanding reasons,
including separate video timing errors. An unsubmitted draft never blocks
export. Only a changed custom dimension takes over the aspect calculation.
For example, at 3:1 a width of 641 displays a height of 214. Confirming 214
must leave the width at 641.

## Export destinations and publication

PNG and MP4 resolve the entered directory through the filesystem before
suggesting or accepting a name. The dialogs retain the entered text and
show the resolved directory when it differs. The destination check uses
`lstat` on the filename so replacement applies to the named entry. The
dialog freezes that pathname before confirmation and owns it through
publication. Redirecting the entered symlink cannot change the accepted
pathname. Canonical directory components can still be renamed or replaced
concurrently because the exporter holds no directory identity.

Both formats write a temporary file in the resolved destination directory.
Successful encoding, file sync and close precede atomic publication. Use
`RENAME_NOREPLACE` unless the user confirmed replacement, so a competing
writer cannot be overwritten by an unconfirmed export. File sync covers
the contents. Crash durability of the renamed directory entry would also
require a directory sync.

Only the configured missing `~/Pictures/Primordia` can be created during
export. Resolve its existing ancestor first and append the missing suffix
without creating anything during validation. Filename suggestion checks the
directory type before opening it, since Odin's path-based enumeration can
block on a FIFO.

Creation checks the final pathname and the temporary pathname separately
against Linux's 4096-byte limit including the null terminator. Odin replaces
the pattern's asterisk with ten digits. Its Linux file initialization reads
the full name from `/proc/self/fd` after exclusive creation. The resolved
length check prevents the demonstrated orphan from an overlong pathname.
Other initialization errors after creation can still leave an entry behind
when Odin closes the descriptor without returning a file owner.

PNG builds all metadata before opening a destination temporary file. Odin's
dynamic append can write a prefix and return an allocation error. Discard the
whole buffer on any error. The JSON builder converts partial writes to
allocation errors for the simulation description's supported field types.

## Graphics failures

Video owns its simulation, timer and renderer independently of the
viewport. PNG borrows the paused simulation and its renderer while the
application is blocked. Only a completed target can supply a frame. Both
formats require a submitted draw, successful readback and restored GL
state before encoding. A skipped draw is legitimate only for an empty
interactive view.
See [GL ownership and failure](visualization.md#gl-ownership-and-failure).

## Resources

- FFmpeg memory is dominated by encoder frame threads and lookahead, not by
  the filters. Peak RSS for H.264 was about 1.1 GB at 1080p, 3.4 GB at 4K
  and 10 to 11 GB at 8K (filters alone: 0.46 GB at 8K). HEVC at 8K: 9.7 GB.
  Fewer threads or a shorter lookahead lower it at a cost in speed.
- Nonfragmented MP4 grows FFmpeg memory by about 68 bytes per frame, about
  14 MiB per hour at 60 FPS. The `moov` atom takes about 12 bytes per frame.
  Primordia's own memory stays flat.
- After an export, VRAM stays at the size of the last export because Mesa's
  buffer cache keeps freed buffers until another allocation reuses them. The
  process's anonymous memory likewise plateaus after a few exports. Neither
  accumulates.
- The hardware decoders here (AMD VCN, Intel iHD) did not accept the 8K
  H.264 export (level 6.1); FFmpeg fell back to software. 8K HEVC and smaller
  exports of both profiles decoded in hardware.

## Qualification method

- Desktop behavior was tested in a nested headless sway, started with the
  session's sockets and display variables removed. It was addressed only
  through its own socket and stopped by its own PID (see `AGENTS.md`).
  `wayvnc -u` on a Unix socket, with a small RFB client, provided pointer and
  keyboard input.
- ImGui ignored a synthetic pointer jump into the window until the next
  motion event, probably because GLFW on Wayland reports no position on
  pointer enter. Follow each jump with a one-pixel move. The application
  window has a fixed size; a compositor resize only crops it.
- For real `ENOSPC`, use `unshare -rm` with a small tmpfs. Applying
  `RLIMIT_FSIZE` to the whole application kills it through Mesa's shader
  cache, so limit only FFmpeg by putting a wrapper first in `PATH`.
- Kdenlive's AppImage did not exit on SIGTERM with an unsaved project, and
  its process is named `AppRun.wrapped`. Give it its own HOME and XDG
  directories and run it under `dbus-run-session`.
