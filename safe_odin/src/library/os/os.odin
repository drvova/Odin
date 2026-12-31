// The process: its arguments, its environment, its standard input, and other programs it runs.
// `exit` is built into the compiler. Files are in `std:fs`.
package os

import "std:c"

foreign import impl "os.c"
@(private)
foreign impl {
	os_arg_count         :: proc() -> i64 ---
	os_arg               :: proc(i: i64) -> cstring ---
	os_get_env           :: proc(name: cstring) -> cstring ---
	os_unset_env         :: proc(name: cstring) ---
	os_get_pid           :: proc() -> i64 ---
	os_working_directory :: proc() -> cstring ---
	os_executable_path   :: proc() -> cstring ---
	os_is_terminal       :: proc(descriptor: c.int) -> c.int ---
	os_release           :: proc(text: cstring) ---
	os_read_input        :: proc(line: c.int, length: ^i64) -> cstring ---
	os_start             :: proc(args: [^]u8, count, streams: c.int, running: ^rawptr) -> c.int ---
	os_read              :: proc(running: rawptr, to: [^]u8, size: i64, stream: ^c.int) -> i64 ---
	os_finish            :: proc(running: rawptr) -> i64 ---
}

// In the order of the codes in os.c.
Error :: enum { None, Not_Found, Permission_Denied, Unsupported, Other, Invalid_Argument }

// The command line, the program's own name first.
args :: proc() -> [dynamic]string {
	out: [dynamic]string
	unsafe {
		for i in 0..<os_arg_count() {
			text := cast([^]u8)os_arg(i) // stays where it is for as long as the program runs
			n := 0
			for text[n] != 0 { n += 1 }
			append(inout out, string(text[:n]))
		}
	}
	return out
}

// Text the way C wants it. A zero byte inside would end it early.
@(private)
push_text :: proc(inout to: [dynamic]u8, s: string) -> bool {
	for i in 0..<len(s) {
		if s[i] == 0 { return false }
		append(inout to, s[i])
	}
	append(inout to, 0)
	return true
}

// A copy made byte by byte, for text that C is about to free. (In stage 0, `String(x)` is `x` itself.)
@(private)
copy_text :: proc(s: string) -> String {
	out := make([dynamic]u8, 0, len(s))
	for i in 0..<len(s) { append(inout out, s[i]) }
	return String(sink out)
}

get_env :: proc(name: string) -> (value: String, found: bool) {
	text: [dynamic]u8
	if !push_text(inout text, name) { return String{}, false }
	out, there := String{}, false
	unsafe {
		p := os_get_env(cstring(raw_data(text)))
		if p != nil {
			out, there = copy_text(string(p)), true
			os_release(p)
		}
	}
	return out, there
}

// Takes a variable away from this program and from those it runs from now on. If there is none, fine.
unset_env :: proc(name: string) {
	text: [dynamic]u8
	if !push_text(inout text, name) { return }
	unsafe { os_unset_env(cstring(raw_data(text))) }
}

get_pid :: proc() -> int {
	pid: i64
	unsafe { pid = os_get_pid() }
	return int(pid)
}

get_working_directory :: proc() -> (path: String, ok: bool) {
	out, found := String{}, false
	unsafe {
		p := os_working_directory()
		if p != nil {
			out, found = copy_text(string(p)), true
			os_release(p)
		}
	}
	return out, found
}

// The file this program was started from, with links resolved where the system does that.
executable_path :: proc() -> (path: String, ok: bool) {
	out, found := String{}, false
	unsafe {
		p := os_executable_path()
		if p != nil {
			out, found = copy_text(string(p)), true
			os_release(p)
		}
	}
	return out, found
}

// Whether standard input (0), output (1) or error (2) is a terminal. Nothing else is one.
is_terminal :: proc(descriptor: int) -> bool {
	if descriptor < 0 || descriptor > 2 { return false }
	yes: c.int
	unsafe { yes = os_is_terminal(c.int(descriptor)) }
	return yes != 0
}

@(private)
next_input :: proc(line: bool) -> [dynamic]u8 {
	out: [dynamic]u8
	length: i64
	unsafe {
		p := os_read_input(1 if line else 0, &length)
		bytes := cast([^]u8)p
		for i in 0..<length { append(inout out, bytes[i]) }
		os_release(p)
	}
	if length < 0 { panic("out of memory") }
	return out
}

// One line of standard input without its end; false once there is nothing left. Threads that read
// at the same time each get whole lines.
read_line :: proc() -> (line: String, ok: bool) {
	out := next_input(true)
	any := len(out) > 0
	if any && out[len(out)-1] == '\n' {
		pop(inout out)
		if len(out) > 0 && out[len(out)-1] == '\r' { pop(inout out) }
	}
	return String(sink out), any
}

// All that is left of it.
read_input :: proc() -> [dynamic]u8 { return next_input(false) }

// Runs a program, found through PATH, on this one's input and output, and waits for it. The first
// text is its name. No shell takes part: every argument arrives as it is. If the input is a pipe or
// a terminal, what `read_line` has read ahead of the line it returned is not there for the program.
// On Windows `.exe` need not be written, and batch files are an Invalid_Argument: only a shell can
// run them, and none is safe from what an argument may contain.
run :: proc(command: []string) -> (code: int, err: Error) {
	out, errors: [dynamic]u8
	status, failed := execute(command, 0, inout out, inout errors)
	return status, failed
}

// The same, but returns what the program writes to standard output and standard error.
run_captured :: proc(command: []string) -> (output: [dynamic]u8, code: int, err: Error) {
	out, errors: [dynamic]u8
	status, failed := execute(command, 1, inout out, inout errors)
	return out, status, failed
}

Output :: struct {
	out, errors: String,
	code:        int,
}

// The same, with standard output and standard error apart.
run_split :: proc(command: []string) -> (result: Output, err: Error) {
	out, errors: [dynamic]u8
	status, failed := execute(command, 2, inout out, inout errors)
	return Output{String(sink out), String(sink errors), status}, failed
}

// Collects one stream or two; with none, the program writes where this one does.
@(private)
execute :: proc(command: []string, streams: c.int, inout out: [dynamic]u8, inout errors: [dynamic]u8) -> (code: int, err: Error) {
	text, ok := command_text(command)
	if !ok { return -1, .Invalid_Argument }
	status := i64(-1)
	failed: c.int
	unsafe {
		running: rawptr
		failed = os_start(raw_data(text), c.int(len(command)), streams, &running)
		if failed == 0 {
			chunk: [16384]u8
			for streams > 0 {
				from: c.int
				n := os_read(running, raw_data(chunk[:]), i64(len(chunk)), &from)
				if n <= 0 { break }
				for x in chunk[:n] { if from == 0 { append(inout out, x) } else { append(inout errors, x) } }
			}
			status = os_finish(running)
		}
	}
	if failed != 0 { return -1, error_of(failed) }
	return int(status), .None if status >= 0 else .Other
}

@(private)
command_text :: proc(command: []string) -> (text: [dynamic]u8, ok: bool) {
	out: [dynamic]u8
	for s in command { if !push_text(inout out, s) { return out, false } }
	return out, len(command) > 0 && len(command) < 1<<20
}

@(private)
error_of :: proc(code: c.int) -> Error { return Error(code) if code >= 0 && code <= c.int(Error.Invalid_Argument) else .Other }
