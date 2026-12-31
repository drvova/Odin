package main

import "std:fmt"
import "std:os"
import "std:strings"

show :: proc(command: []string) {
	code, err := os.run(command)
	fmt.println(code, err)
}

// Runs itself, so that it needs no other program.
main :: proc() {
	args := os.args()
	if len(args) > 1 { child(args[1:]); return }
	me := args[0]
	fmt.println("parent")
	show([]string{me, "say", "two words", "", "$HOME; `x`"})
	output, code, err := os.run_captured([]string{me, "both"})
	fmt.println(strings.split_lines(string(output[:])), code, err)
	output, code, err = os.run_captured([]string{me, "much"})
	fmt.println(len(output), code, err)
	show([]string{me, "exit", "7"})
	output, code, err = os.run_captured([]string{me, "panic"})
	fmt.println(string(output[:]), code, err)
	show([]string{"/nonexistent/program"})
	show(nil)
	show([]string{"a\x00b"})
	_, found := os.get_env("SAFE_ODIN_IS_NOT_SET")
	_, path := os.get_env("PATH")
	cwd, ok := os.get_working_directory()
	fmt.println(found, path, ok, strings.has_prefix(cwd, "/") || strings.has_prefix(cwd[1:], ":/"), os.get_pid() > 0)
	line, more := os.read_line()
	fmt.println(line == "", more, len(os.read_input()))
}

child :: proc(args: []string) {
	switch args[0] {
	case "say": for a in args[1:] { fmt.printfln("child: <%s>", a) }
	case "both":
		fmt.println("to stdout")
		os.run([]string{"/nonexistent"})
		fmt.eprintln("to stderr")
	case "much": for _ in 0..<20_000 { fmt.println("0123456789abcde") }
	case "exit":
		code, _ := strings.parse_int(args[1])
		os.exit(code)
	case "panic": panic("on purpose")
	}
}
