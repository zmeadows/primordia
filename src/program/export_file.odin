package program

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"

// The default destination, within the home directory. The application
// creates only this directory if it is missing.
EXPORT_PICTURES :: "Pictures"
EXPORT_FOLDER :: "Primordia"
DEFAULT_EXPORT_DIRECTORY :: EXPORT_PICTURES + "/" + EXPORT_FOLDER
EXPORT_STEM_PREFIX :: "primordia_"
NAME_MAX :: 255 // bytes in a Linux file name
PATH_MAX :: 4096 // bytes in a Linux path, including the terminating null

EXPORT_TEMP_PATTERN :: ".primordia-export-*.tmp"
// Odin's create_temp_file replaces the last * with ten decimal digits.
EXPORT_TEMP_NAME_LEN :: len(EXPORT_TEMP_PATTERN) - 1 + 10

// The stem following the highest index N of the directory's primordia_N
// files. Indices are decimal digit strings compared and incremented as text,
// so none can overflow. Gaps are not filled. An unreadable or missing
// directory suggests primordia_1.
next_export_stem :: proc(directory, extension: string, allocator: runtime.Allocator) -> string {
	highest := "0"
	// The path-based enumeration opens for ordinary reading and can block
	// on a FIFO. Validate the type here, even for callers with a resolved path.
	info, stat_error := os.stat(directory, context.temp_allocator)
	if stat_error == nil && info.type == .Directory {
		file, open_error := os.open(directory, {.Read, .Non_Blocking})
		if open_error != nil do return EXPORT_STEM_PREFIX + "1"
		defer os.close(file)
		entries, err := os.read_all_directory(file, context.temp_allocator)
		if err != nil do return EXPORT_STEM_PREFIX + "1"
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
	directory, _ := strings.concatenate({strings.trim_right(home, "/"), "/", DEFAULT_EXPORT_DIRECTORY}, allocator)
	return directory
}

// Resolve before accepting a file name. Linux Odin's stat uses O_PATH
// and /proc/self/fd, so fullpath reflects filesystem traversal and opening
// it for metadata cannot block on a FIFO.
export_directory_status :: proc(directory: string) -> (resolved: string, create_from: int, problem: cstring) {
	if directory == "" do return "", 0, "Enter a directory."
	if !os.is_absolute_path(directory) {
		return "", 0, "Enter an absolute path, starting with /. ~ is not expanded."
	}
	if len(directory) >= PATH_MAX do return "", 0, "The directory path is too long."
	allocator := context.temp_allocator
	info, err := os.stat(directory, allocator)
	if err == nil {
		if info.type != .Directory do return "", 0, "This path is not a directory."
		resolved = info.fullpath
	} else if err == .Not_Exist {
		// Only the configured spelling of the default may be missing. Resolve
		// its existing ancestor before appending the missing components.
		if strings.trim_right(directory, "/") != default_export_directory(allocator) {
			return "", 0, "The directory does not exist."
		}
		pictures, _ := os.split_path(strings.trim_right(directory, "/"))
		ancestor, ancestor_error := os.stat(pictures, allocator)
		suffix := EXPORT_FOLDER
		if ancestor_error == .Not_Exist {
			home, _ := os.split_path(pictures)
			ancestor, ancestor_error = os.stat(home, allocator)
			suffix = DEFAULT_EXPORT_DIRECTORY
		}
		if ancestor_error != nil || ancestor.type != .Directory || ancestor.fullpath == "" {
			return "", 0, "Could not resolve an existing directory for the default export location."
		}
		// Trailing slashes can make a dangling symlink look absent to stat.
		// Creation is allowed only where the first missing entry is absent.
		first_missing := EXPORT_PICTURES if suffix == DEFAULT_EXPORT_DIRECTORY else EXPORT_FOLDER
		parent := strings.trim_right(ancestor.fullpath, "/")
		missing, alloc_error := strings.concatenate({parent, "/", first_missing}, allocator)
		if alloc_error != nil do return "", 0, "Could not store the export directory path."
		if _, issue := os.lstat(missing, allocator); issue != .Not_Exist {
			return "", 0, "Could not create the default export directory at this path."
		}
		resolved, alloc_error = strings.concatenate({parent, "/", suffix}, allocator)
		if alloc_error != nil do return "", 0, "Could not store the export directory path."
		create_from = len(ancestor.fullpath)
	} else {
		return "", 0, fmt.ctprintf("The directory is inaccessible: %s.", os.error_string(err))
	}
	if resolved == "" || len(resolved) >= PATH_MAX do return "", 0, "Could not represent the resolved directory path."

	writable := resolved if create_from == 0 else resolved[:create_from]
	writable_cstr, alloc_error := strings.clone_to_cstring(writable, allocator)
	if alloc_error != nil do return "", 0, "Could not store the export directory path."
	if issue := linux.access(writable_cstr, linux.W_OK | linux.X_OK); issue != nil {
		return "", 0, fmt.ctprintf("The directory is inaccessible (%v).", issue)
	}
	return
}

// Both strings borrow the same path buffer. The GUI freezes the validated
// pathname in dialog storage before asking for replacement authorization.
Export_Destination :: struct {
	directory, path: string,
	create_from:     int, // length of the existing ancestor, or zero for an existing directory
	replace:         bool,
}

export_path_problem :: proc(directory: string, path_len: int) -> cstring {
	if path_len >= PATH_MAX do return "The destination path is too long."
	prefix_len := len(directory)
	if !strings.has_suffix(directory, "/") do prefix_len += 1
	// _new_file reads /proc/self/fd after O_EXCL succeeds. A pathname
	// beyond Linux's path buffer can leave an entry with no returned owner.
	if prefix_len + EXPORT_TEMP_NAME_LEN >= PATH_MAX {
		return "The resolved directory path is too long for the temporary export file."
	}
	return nil
}

export_destination_status :: proc(
	directory: string,
	create_from: int,
	stem, extension: string,
) -> (
	destination: Export_Destination,
	exists: bool,
	problem: cstring,
) {
	if problem = export_stem_problem(stem, extension); problem != nil do return
	prefix := strings.trim_right(directory, "/")
	if problem = export_path_problem(directory, len(prefix) + 1 + len(stem) + len(extension)); problem != nil do return
	path, alloc_error := strings.concatenate({prefix, "/", stem, extension}, context.temp_allocator)
	if alloc_error != nil do return {}, false, "Could not store the destination path."
	// Inspect the named entry, leaving any final symlink's referent alone.
	info, err := os.lstat(path, context.temp_allocator)
	if err == nil {
		if info.type == .Directory do return {}, false, "A directory with this name exists."
		exists = true
	} else if err != .Not_Exist {
		return {}, false, fmt.ctprintf("The destination is inaccessible: %s.", os.error_string(err))
	}
	destination = {
		directory   = path[:len(directory)],
		path        = path,
		create_from = create_from,
	}
	return
}

@(require_results)
export_file_create :: proc(dest: Export_Destination) -> (file: ^os.File, failure: string) {
	if problem := export_path_problem(dest.directory, len(dest.path)); problem != nil do return nil, string(problem)
	if dest.create_from != 0 {
		// At most Pictures and Primordia are missing. Create them at their
		// accepted names, refusing to traverse a newly appeared symlink.
		parent, _ := os.split_path(dest.directory)
		for directory in ([2]string{parent, dest.directory}) {
			if len(directory) <= dest.create_from do continue
			err := os.make_directory(directory)
			if err == .Exist {
				info, stat_error := os.lstat(directory, context.temp_allocator)
				if stat_error == nil && info.type == .Directory do continue
			}
			if err != nil {
				return nil, fmt.tprintf("Could not create the directory %s: %s.", directory, os.error_string(err))
			}
		}
	}
	result, err := os.create_temp_file(dest.directory, EXPORT_TEMP_PATTERN)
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
