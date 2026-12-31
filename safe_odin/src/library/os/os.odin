// The process: its arguments, its environment, its standard input, and other programs it runs.
// `exit` is built into the compiler. Files are in `std:fs`.
package os

import "std:c"

foreign import impl "os.c"
@(private)
foreign impl {
	os_get_env           :: proc(name: cstring) -> cstring ---
	os_get_pid           :: proc() -> i64 ---
	os_working_directory :: proc() -> cstring ---
	os_release           :: proc(path: cstring) ---
	os_read_input        :: proc(line: c.int, length: ^i64) -> cstring ---
	os_start             :: proc(args: [^]u8, count: c.int, process: ^i64, output: ^c.int) -> c.int ---
	os_read              :: proc(descriptor: c.int, to: [^]u8, size: i64) -> i64 ---
	os_finish            :: proc(process: i64, output: c.int) -> c.int ---
}

foreign import runtime "system:c"
@(private)
foreign runtime {
	// The compiler's own runtime.
	odin_arg_count :: proc() -> int ---
	odin_arg       :: proc(i: int) -> cstring ---
}

// In the order of the codes in os.c.
Error :: enum { None, Not_Found, Permission_Denied, Unsupported, Other, Invalid_Argument }

// The command line, the program's own name first.
args :: proc() -> [dynamic]string {
	out: [dynamic]string
	unsafe { for i in 0..<odin_arg_count() { append(inout out, string(odin_arg(i))) } }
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

get_env :: proc(name: string) -> (value: string, found: bool) {
	text: [dynamic]u8
	if !push_text(inout text, name) { return "", false }
	out, there := "", false
	unsafe {
		v := os_get_env(cstring(raw_data(text)))
		if v != nil { out, there = string(v), true }
	}
	return out, there
}

get_pid :: proc() -> int {
	pid: i64
	unsafe { pid = os_get_pid() }
	return int(pid)
}

get_working_directory :: proc() -> (path: string, ok: bool) {
	out, found := "", false
	unsafe {
		p := os_working_directory()
		if p != nil {
			out, found = string(p), true
			os_release(p)
		}
	}
	return out, found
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
read_line :: proc() -> (line: string, ok: bool) {
	out := next_input(true)
	any := len(out) > 0
	if any && out[len(out)-1] == '\n' {
		pop(inout out)
		if len(out) > 0 && out[len(out)-1] == '\r' { pop(inout out) }
	}
	return string(out[:]), any
}

// All that is left of it.
read_input :: proc() -> [dynamic]u8 { return next_input(false) }

// Runs a program, found through PATH, on this one's input and output, and waits for it. The first
// text is its name. No shell takes part: every argument arrives as it is. If the input is a pipe or
// a terminal, what `read_line` has read ahead of the line it returned is not there for the program.
run :: proc(command: []string) -> (code: int, err: Error) {
	text, ok := command_text(command)
	if !ok { return -1, .Invalid_Argument }
	status, failed: c.int
	unsafe {
		process: i64
		failed = os_start(raw_data(text), c.int(len(command)), &process, nil)
		if failed == 0 { status = os_finish(process, -1) }
	}
	if failed != 0 { return -1, error_of(failed) }
	return int(status), .None if status >= 0 else .Other
}

// The same, but returns what the program writes to standard output and standard error.
run_captured :: proc(command: []string) -> (output: [dynamic]u8, code: int, err: Error) {
	out: [dynamic]u8
	text, ok := command_text(command)
	if !ok { return out, -1, .Invalid_Argument }
	status, failed: c.int
	unsafe {
		process: i64
		descriptor: c.int
		failed = os_start(raw_data(text), c.int(len(command)), &process, &descriptor)
		if failed == 0 {
			chunk: [4096]u8
			for {
				n := os_read(descriptor, raw_data(chunk[:]), i64(len(chunk)))
				if n <= 0 { break }
				for x in chunk[:n] { append(inout out, x) }
			}
			status = os_finish(process, descriptor)
		}
	}
	if failed != 0 { return out, -1, error_of(failed) }
	return out, int(status), .None if status >= 0 else .Other
}

@(private)
command_text :: proc(command: []string) -> (text: [dynamic]u8, ok: bool) {
	out: [dynamic]u8
	for s in command { if !push_text(inout out, s) { return out, false } }
	return out, len(command) > 0 && len(command) < 1<<20
}

@(private)
error_of :: proc(code: c.int) -> Error { return Error(code) if code >= 0 && code < c.int(Error.Invalid_Argument) else .Other }
