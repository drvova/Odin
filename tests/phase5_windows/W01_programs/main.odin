package main

import "std:fmt"
import "std:fs"
import "std:os"
import "std:strings"

// What only Windows has. tools/check_windows.sh puts the directory `tools ü` next to this program in PATH.
main :: proc() {
	args := os.args()
	if len(args) > 1 {
		for a in args[1:] { fmt.printfln("<%s>", a) }
		return
	}
	me, _ := os.executable_path()
	here := fs.dir(me)
	cwd, ok := os.get_working_directory()
	fmt.println("paths", strings.index_byte(me, '\\'), strings.index_byte(cwd, '\\'), ok, os.is_terminal(0))
	variable, set := os.get_env("SAFE_ODIN_TEXT")
	fmt.println(variable, set)

	tools := fs.join(here, "tools ü")
	assert(fs.remove_all(tools) == .None && fs.make_directory(tools) == .None)
	itself, _ := fs.read_entire_file(me)
	assert(fs.write_entire_file(fs.join(tools, "safe odin ü.exe"), itself[:]) == .None)
	assert(fs.write_text(fs.join(tools, "batch.bat"), "@echo ran %1\r\n") == .None)
	assert(fs.write_text(fs.join(tools, "batch.cmd"), "@echo ran %1\r\n") == .None)
	assert(fs.write_text(fs.join(tools, "text"), "no program") == .None)

	show([]string{"safe odin ü", "found through PATH"})
	show([]string{"SAFE ODIN Ü.EXE", "by its whole name"})
	show([]string{fs.join(tools, "safe odin ü"), "by its path", "\" & echo hello"})
	for name in ([]string{"batch.bat", "BATCH.CMD", "batch.bat.", "batch.cmd . ", "missing.bat", "a\"b", "bad\xff"}) {
		show([]string{name, "\"&calc.exe"})
		show([]string{fs.join(tools, name), "x"})
	}
	show([]string{"batch", "x"})
	show([]string{tools, "x"})
	show([]string{me, "bad\xff"})
	show([]string{me, strings.repeat("x", 40_000)})
	_, err := os.run_split([]string{fs.join(tools, "text")})
	fmt.println("no program", err != .None)

	entries, _ := fs.read_directory(tools)
	for e in entries { fmt.println(e.name, e.kind) }
	full, no_error := fs.absolute(fs.join(tools, "../tools ü/text"))
	fmt.println(strings.has_suffix(full, "/tools ü/text"), full[1:3], no_error)
	_, directory := fs.read_text(tools)
	_, no_link := fs.read_link(tools)
	_, listed := fs.read_directory(fs.join(tools, "text"))
	fmt.println(directory, no_link, listed, fs.make_directory(tools), fs.remove(tools), fs.is_dir("bad\xff"))
	attrib, failed := os.run([]string{"attrib", "+r", fs.join(tools, "text")})
	fmt.println("read-only", attrib, failed, fs.remove_all(tools), fs.exists(tools))
}

show :: proc(command: []string) {
	result, err := os.run_split(command)
	fmt.println(strings.split_lines(strings.trim_space(result.out)), result.code, err)
}
