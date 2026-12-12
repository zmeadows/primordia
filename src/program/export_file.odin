package program

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"

// The default destination, within the home directory. The application
// creates only this directory if it is missing.
DEFAULT_EXPORT_DIRECTORY :: "Pictures/Primordia"
EXPORT_STEM_PREFIX :: "primordia_"
NAME_MAX :: 255 // bytes in a Linux file name
PATH_MAX :: 4096 // bytes in a Linux path, including the terminating null

// The stem following the highest index N of the directory's primordia_N
// files. Indices are decimal digit strings compared and incremented as text,
// so none can overflow. Gaps are not filled. An unreadable or missing
// directory suggests primordia_1.
next_export_stem :: proc(directory, extension: string, allocator: runtime.Allocator) -> string {
	highest := "0"
	entries, err := os.read_all_directory_by_path(directory, context.temp_allocator)
	if err == nil {
		for entry in entries {
			name := entry.name
			if !strings.has_prefix(name, EXPORT_STEM_PREFIX) || !strings.has_suffix(name, extension) do continue
			digits := name[len(EXPORT_STEM_PREFIX):len(name) - len(extension)]
			if len(digits) == 0 || strings.trim_left(digits, "0123456789") != "" do continue

			digits = strings.trim_left(digits, "0")
			if digits == "" do digits = "0"
			if len(digits) > len(highest) || (len(digits) == len(highest) && digits > highest) do highest = digits
		}
	}

	// A leading zero absorbs the carry out of the most significant digit.
	next := make([]u8, len(highest) + 1, context.temp_allocator)
	next[0] = '0'
	copy(next[1:], highest)
	i := len(next) - 1
	for next[i] == '9' {
		next[i] = '0'
		i -= 1
	}
	next[i] += 1
	digits := string(next[1:]) if next[0] == '0' else string(next)
	return strings.concatenate({EXPORT_STEM_PREFIX, digits}, allocator)
}

// The reason a stem cannot name an export directly within a directory, or
// nil. The appended extension rules out the names . and ..
export_stem_problem :: proc(stem, extension: string) -> cstring {
	if stem == "" do return "Enter a file name."
	if strings.contains_rune(stem, '/') do return "The file name cannot contain /."
	if len(stem) + len(extension) > NAME_MAX do return "The file name is too long."
	return nil
}

// The default export directory, or an empty string without a home directory.
// Paths are used as given, without shell expansion.
default_export_directory :: proc(allocator: runtime.Allocator) -> string {
	home, found := os.lookup_env("HOME", context.temp_allocator)
	if !found || !os.is_absolute_path(home) do return ""
	directory, _ := os.join_path({home, DEFAULT_EXPORT_DIRECTORY}, allocator)
	return directory
}

// Both strings point into the accepted path, independent of the text fields.
Export_Destination :: struct {
	directory, path:  string, // an absolute directory, and the file to write in it
	create_directory: bool,
	replace:          bool, // replacing an existing file at path was confirmed
}

@(require_results)
export_file_create :: proc(dest: Export_Destination) -> (file: ^os.File, failure: string) {
	if dest.create_directory {
		if err := os.make_directory_all(dest.directory); err != nil && err != .Exist {
			return nil, fmt.tprintf("Could not create the directory %s: %s.", dest.directory, os.error_string(err))
		}
	}
	result, err := os.create_temp_file(dest.directory, ".primordia-export-*.tmp")
	if err != nil {
		return nil, fmt.tprintf("Could not create a file in %s: %s.", dest.directory, os.error_string(err))
	}
	return result, ""
}

// Always consumes file. Only a confirmed replacement may overwrite a path.
// RENAME_NOREPLACE makes publication and removal of the temporary name
// one atomic operation, even if a competing export won the race.
@(require_results)
export_file_close :: proc(file: ^os.File, dest: Export_Destination, publish: bool) -> (failure: string) {
	temporary := strings.clone_to_cstring(os.name(file), context.temp_allocator)
	err: os.Error
	if publish do err = os.sync(file)
	close_error := os.close(file)
	if err == nil do err = close_error
	if err != nil {
		failure = fmt.tprintf("Could not finish the file in %s: %s.", dest.directory, os.error_string(err))
	} else if publish {
		path := strings.clone_to_cstring(dest.path, context.temp_allocator)
		flags: linux.Rename_Flags
		if !dest.replace do flags = {.NOREPLACE}
		issue := linux.renameat2(linux.AT_FDCWD, temporary, linux.AT_FDCWD, path, flags)
		if issue == nil do return ""
		if issue == .EEXIST {
			failure = fmt.tprintf("A file named %s appeared during the export. It was not replaced.", dest.path)
		} else {
			failure = fmt.tprintf("Could not publish %s (%v).", dest.path, issue)
		}
	}
	if remove_error := os.remove(string(temporary)); remove_error != nil {
		failure = fmt.tprintf("Could not remove %s: %s. %s", temporary, os.error_string(remove_error), failure)
	}
	return
}
