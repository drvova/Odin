// Files and directories. Paths are written with `/` on every operating system.
package fs

import "std:c"

foreign import impl "fs.c"
@(private)
foreign impl {
	fs_kind           :: proc(path: cstring, follow: c.int) -> c.int ---
	fs_open           :: proc(path: cstring, writing: c.int, error: ^c.int) -> rawptr ---
	fs_read           :: proc(file: rawptr, to: [^]u8, size: i64, error: ^c.int) -> i64 ---
	fs_write          :: proc(file: rawptr, from: [^]u8, size: i64) -> c.int ---
	fs_close          :: proc(file: rawptr) -> c.int ---
	fs_make_directory :: proc(path: cstring) -> c.int ---
	fs_remove         :: proc(path: cstring) -> c.int ---
	fs_remove_all     :: proc(path: cstring) -> c.int ---
	fs_rename         :: proc(from, to: cstring) -> c.int ---
	fs_copy_mode      :: proc(from, to: cstring) ---
	fs_list           :: proc(path: cstring, error: ^c.int) -> rawptr ---
	fs_list_next      :: proc(listing: rawptr, error: ^c.int) -> cstring ---
	fs_list_end       :: proc(listing: rawptr) ---
	fs_read_link      :: proc(path: cstring, error: ^c.int) -> cstring ---
	fs_absolute       :: proc(path: cstring, error: ^c.int) -> cstring ---
	fs_release        :: proc(text: cstring) ---
}

// In the order of the codes in fs.c.
Error :: enum { None, Not_Found, Permission_Denied, Exists, Is_A_Directory, Not_A_Directory, Not_Empty, Invalid_Path, Other }

Kind :: enum { None, File, Directory, Symlink, Other }

Entry :: struct {
	name: String,
	kind: Kind, // of the entry itself: a link is a `Symlink`, whatever it leads to
}

@(private)
error_of :: proc(code: c.int) -> Error { return Error(code) if code >= 0 && code <= c.int(Error.Other) else .Other }

// A path the way C wants it. One with a zero byte inside would name something else there.
@(private)
c_path :: proc(path: string) -> (text: [dynamic]u8, ok: bool) {
	out := make([dynamic]u8, 0, len(path)+1)
	for i in 0..<len(path) {
		if path[i] == 0 { return out, false }
		append(inout out, path[i])
	}
	append(inout out, 0)
	return out, len(path) > 0
}

// A copy made byte by byte, for text that C is about to change or free. (In stage 0, `String(x)` is `x` itself.)
@(private)
copy_text :: proc(s: string) -> String {
	out := make([dynamic]u8, 0, len(s))
	for i in 0..<len(s) { append(inout out, s[i]) }
	return String(sink out)
}

@(private)
look :: proc(path: string, follow: bool) -> Kind {
	text, ok := c_path(path)
	if !ok { return .None }
	code: c.int
	unsafe { code = fs_kind(cstring(raw_data(text)), 1 if follow else 0) }
	return Kind(code) if code >= 0 && code <= c.int(Kind.Other) else .Other
}

// What `path` leads to, and what is there itself.
kind      :: proc(path: string) -> Kind { return look(path, true) }
link_kind :: proc(path: string) -> Kind { return look(path, false) }
exists    :: proc(path: string) -> bool { return look(path, true) != .None }
is_file   :: proc(path: string) -> bool { return look(path, true) == .File }
is_dir    :: proc(path: string) -> bool { return look(path, true) == .Directory }

read_entire_file :: proc(path: string) -> (data: [dynamic]u8, err: Error) {
	out: [dynamic]u8
	text, ok := c_path(path)
	if !ok { return out, .Invalid_Path }
	code, closed: c.int
	unsafe {
		file := fs_open(cstring(raw_data(text)), 0, &code)
		if code == 0 {
			chunk: [16384]u8
			for {
				n := fs_read(file, raw_data(chunk[:]), i64(len(chunk)), &code)
				append_all(inout out, chunk[:n])
				if code != 0 || n < i64(len(chunk)) { break }
			}
			closed = fs_close(file)
		}
	}
	if code == 0 { code = closed }
	return out, error_of(code)
}

@(private)
append_all :: proc(inout to: [dynamic]u8, from: []u8) { for x in from { append(inout to, x) } }

// Creates the file, or replaces what is in it.
write_entire_file :: proc(path: string, data: []u8) -> Error { return write(path, data, 1) }

// Creates a file that only this user can read. It is an error if there is something of that name.
write_private :: proc(path, text: string) -> Error {
	data := make([dynamic]u8, 0, len(text))
	for i in 0..<len(text) { append(inout data, text[i]) }
	return write(path, data[:], 2)
}

@(private)
write :: proc(path: string, data: []u8, mode: c.int) -> Error {
	text, ok := c_path(path)
	if !ok { return .Invalid_Path }
	code: c.int
	unsafe {
		file := fs_open(cstring(raw_data(text)), mode, &code)
		if code == 0 {
			if len(data) > 0 { code = fs_write(file, raw_data(data), i64(len(data))) }
			closed := fs_close(file)
			if code == 0 { code = closed }
		}
	}
	return error_of(code)
}

read_text :: proc(path: string) -> (text: String, err: Error) {
	data, failed := read_entire_file(path)
	return String(sink data), failed
}

write_text :: proc(path, text: string) -> Error {
	data := make([dynamic]u8, 0, len(text))
	for i in 0..<len(text) { append(inout data, text[i]) }
	return write_entire_file(path, data[:])
}

// Puts a new file in the place of whatever has that name, be it a link. Nobody else ever sees half of it.
// It may be read, written and run by the same people as the file before it. `staged` is what the file is called until it is complete, in the same directory and unique to the caller.
replace_text :: proc(path, staged, text: string) -> Error {
	if has_text(path, text) { return .None }
	remove(staged)
	err := write_text(staged, text)
	copy_mode(path, staged)
	if err == .None { err = rename(staged, path) }
	if err == .None { return .None }
	remove(staged)
	return .None if has_text(path, text) else err // somebody else did the same
}

@(private)
copy_mode :: proc(from, to: string) {
	a, a_ok := c_path(from)
	b, b_ok := c_path(to)
	if !a_ok || !b_ok { return }
	unsafe { fs_copy_mode(cstring(raw_data(a)), cstring(raw_data(b))) }
}

@(private)
has_text :: proc(path, text: string) -> bool {
	if link_kind(path) != .File { return false }
	old, err := read_text(path)
	return err == .None && old == text
}

make_directory :: proc(path: string) -> Error {
	text, ok := c_path(path)
	if !ok { return .Invalid_Path }
	code: c.int
	unsafe { code = fs_make_directory(cstring(raw_data(text))) }
	return error_of(code)
}

// Along with every directory above it that is missing. Those that are there already are fine.
make_directory_all :: proc(path: string) -> Error {
	for i in 1..<len(path) {
		if path[i] != '/' || path[i-1] == '/' || is_dir(path[:i]) { continue }
		err := make_directory(path[:i])
		if err != .None && err != .Exists { return err }
	}
	if is_dir(path) { return .None }
	err := make_directory(path)
	return .None if err == .Exists && is_dir(path) else err
}

// A file, a link or an empty directory.
remove :: proc(path: string) -> Error {
	text, ok := c_path(path)
	if !ok { return .Invalid_Path }
	code: c.int
	unsafe { code = fs_remove(cstring(raw_data(text))) }
	return error_of(code)
}

// Along with everything inside of it. Links are removed, never followed, even if `path` is one and
// ends in a slash. If there is nothing, that is fine. The root, `.` and `..` are an Invalid_Path.
remove_all :: proc(path: string) -> Error {
	text, ok := c_path(path)
	if !ok { return .Invalid_Path }
	code: c.int
	unsafe { code = fs_remove_all(cstring(raw_data(text))) }
	return error_of(code)
}

// Where a link leads, as it is written in it. `Other` if there is something else than a link.
read_link :: proc(path: string) -> (target: String, err: Error) {
	text, ok := c_path(path)
	if !ok { return String{}, .Invalid_Path }
	code: c.int
	found := String{}
	unsafe {
		p := fs_read_link(cstring(raw_data(text)), &code)
		if code == 0 {
			found = copy_text(string(p))
			fs_release(p)
		}
	}
	return found, error_of(code)
}

// Replaces a file that has the new name already.
rename :: proc(from, to: string) -> Error {
	a, a_ok := c_path(from)
	b, b_ok := c_path(to)
	if !a_ok || !b_ok { return .Invalid_Path }
	code: c.int
	unsafe { code = fs_rename(cstring(raw_data(a)), cstring(raw_data(b))) }
	return error_of(code)
}

// What is in a directory, sorted by name.
read_directory :: proc(path: string) -> (entries: [dynamic]Entry, err: Error) {
	out: [dynamic]Entry
	text, ok := c_path(path)
	if !ok { return out, .Invalid_Path }
	code: c.int
	unsafe {
		listing := fs_list(cstring(raw_data(text)), &code)
		if code == 0 {
			for {
				name := fs_list_next(listing, &code)
				if name == nil { break }
				append(inout out, Entry{copy_text(string(name)), .None})
			}
			fs_list_end(listing)
		}
	}
	for inout e in out { e.kind = link_kind(join(path, e.name)) }
	sort(inout out[:])
	return out, error_of(code)
}

@(private)
sort :: proc(inout list: []Entry) {
	// A heap: no worst case, and no memory of its own.
	sink_down :: proc(inout list: []Entry, from, end: int) {
		at := from
		for 2*at+1 < end {
			child := 2*at + 1
			if child+1 < end && list[child].name < list[child+1].name { child += 1 }
			if list[at].name >= list[child].name { return }
			swap(inout list, at, child)
			at = child
		}
	}
	for i := len(list)/2 - 1; i >= 0; i -= 1 { sink_down(inout list, i, len(list)) }
	for end := len(list) - 1; end > 0; end -= 1 {
		swap(inout list, 0, end)
		sink_down(inout list, 0, end)
	}
}

@(private)
swap :: proc(inout list: []Entry, i, j: int) {
	held := Entry{}
	exchange(inout list[i], inout held)
	exchange(inout list[j], inout held)
	exchange(inout list[i], inout held)
}

@(private)
exchange :: proc(inout a: Entry, inout b: Entry) {
	held := a
	a = b
	b = held
}

// Where `path` really is: absolute, with every link followed.
absolute :: proc(path: string) -> (full: String, err: Error) {
	text, ok := c_path(path)
	if !ok { return String{}, .Invalid_Path }
	code: c.int
	found := String{}
	unsafe {
		p := fs_absolute(cstring(raw_data(text)), &code)
		if code == 0 {
			found = copy_text(string(p))
			fs_release(p)
		}
	}
	return found, error_of(code)
}

// Paths as text.

join :: proc(dir, name: string) -> String {
	if dir == "" { return String(name) }
	out := make([dynamic]u8, 0, len(dir)+len(name)+1)
	for i in 0..<len(dir) { append(inout out, dir[i]) }
	if dir[len(dir)-1] != '/' { append(inout out, '/') }
	for i in 0..<len(name) { append(inout out, name[i]) }
	return String(sink out)
}

base :: proc(path: string) -> string { return path[last_slash(path)+1:] }

// Everything before the last `/`; `.` if there is none.
dir :: proc(path: string) -> string {
	at := last_slash(path)
	return "." if at < 0 else "/" if at == 0 else path[:at]
}

@(private)
last_slash :: proc(path: string) -> int {
	for i := len(path) - 1; i >= 0; i -= 1 { if path[i] == '/' { return i } }
	return -1
}
