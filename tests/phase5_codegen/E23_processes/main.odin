package main

import "std:fmt"
import "std:fs"
import "std:hash"
import "std:os"
import "std:strings"

LINES :: 60_000 // of 10 bytes and more: far beyond what any pipe holds

// Runs itself, so that it needs no other program. Children write what they are told to.
main :: proc() {
	args := os.args()
	if len(args) > 1 { child(args[1:]); return }
	me, known := os.executable_path()
	fmt.println("executable", known, fs.is_file(me))

	digests()
	streams(me)
	arguments(me)
	failures(me)
	files(me)
	environment(me)
}

child :: proc(args: []string) {
	switch args[0] {
	case "digest": fmt.print(digest(args[1:]))
	case "show": for a in args[1:] { fmt.printfln("<%s>", a) }
	case "both":
		for i in 0..<LINES {
			fmt.printfln("out %d", 100_000 + i)
			fmt.eprintfln("error %d", 100_000 + i)
		}
		os.exit(3)
	case "errors": fmt.eprintln("only errors")
	case "terminal": fmt.println(os.is_terminal(1), os.is_terminal(2))
	case "exit":
		code, _ := strings.parse_int(args[1])
		os.exit(code)
	case "panic": panic("on purpose")
	case "env":
		value, found := os.get_env(args[1])
		fmt.println(value == "", found)
	case "nested":
		// The grandchild writes to what this one was given.
		me, _ := os.executable_path()
		code, err := os.run([]string{me, "show", "from below"})
		fmt.println(code, err)
	}
}

// Tells apart where one text ends and the next begins.
digest :: proc(texts: []string) -> String {
	h := hash.sha256_start()
	for s in texts {
		hash.sha256_text(inout h, fmt.aprintf("%d:", len(s)))
		hash.sha256_text(inout h, s)
	}
	return hash.sha256_hex(h)
}

digests :: proc() {
	fmt.println(hash.sha256(""))
	fmt.println(hash.sha256("abc"))
	fmt.println(hash.sha256("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"))
	h := hash.sha256_start()
	thousand := strings.repeat("a", 1000)
	for _ in 0..<1000 { hash.sha256_text(inout h, thousand) }
	fmt.println(hash.sha256_hex(h))
	// Every length around a block, in one piece and byte by byte; asking in between changes nothing.
	same := true
	for n in 0..<130 {
		text := strings.repeat("x", n)
		pieces := hash.sha256_start()
		for i in 0..<n {
			piece := strings.to_bytes(text[i:i+1])
			hash.sha256_bytes(inout pieces, piece[:])
			if i % 13 == 0 { hash.sha256_hex(pieces) }
		}
		same = same && hash.sha256_hex(pieces) == hash.sha256(text)
	}
	fmt.println("in pieces", same)
}

// `<word> 100000`, `<word> 100001` and so on, whatever ends the lines on this system.
complete :: proc(text, word: string) -> bool {
	lines := strings.split_lines(text)
	if len(lines) != LINES+1 || lines[LINES] != "" { return false }
	for i in 0..<LINES { if lines[i] != fmt.aprintf("%s %d", word, 100_000 + i) { return false } }
	return true
}

streams :: proc(me: string) {
	result, err := os.run_split([]string{me, "both"})
	fmt.println("split", complete(result.out, "out"), complete(result.errors, "error"), result.code, err)
	output, code, failed := os.run_captured([]string{me, "both"})
	fmt.println("captured", len(strings.split_lines(string(output[:]))), code, failed)
	quiet, no_error := os.run_split([]string{me, "errors"})
	fmt.println("one", quiet.out == "", strings.trim_space(quiet.errors), quiet.code, no_error)
	below, fine := os.run_split([]string{me, "nested"})
	fmt.println("nested", strings.split_lines(below.out), below.errors == "", below.code, fine)
	terminal, _ := os.run_split([]string{me, "terminal"})
	fmt.println("terminal", strings.trim_space(terminal.out), os.is_terminal(-1), os.is_terminal(3))
}

arguments :: proc(me: string) {
	awkward := []string{
		"", " ", "a b", "tab\there", "line\nbreak", `"`, `""`, `a"b`, `"quoted"`, `say "hi there"`,
		`\`, `\\`, `a\`, `a b\`, `a b\\`, `\"`, `\\"`, `a\"b c`, `a\\"b c\`, `C:\Program Files\x\`,
		"*", "*.odin", "?", "%PATH%", "$HOME", "`x`", "^&|<>()!", "'", "a'b c'", ";", "-x=\"1 2\"",
		"grüße", "日本語", "🙂 \\\"", "/", "//", "--",
	}
	wrong := 0
	for a in awkward {
		// Alone, and between others that would show if it spilled over.
		for form in 0..<3 {
			command: [dynamic]string
			append(inout command, me, "digest")
			if form == 1 { append(inout command, "x", a, "y z") } else { append(inout command, a) }
			if form == 2 { append(inout command, a, `\`) }
			result, err := os.run_split(command[:])
			if result.out != digest(command[2:]) || result.errors != "" || result.code != 0 || err != .None {
				fmt.println("arrived changed:", command[2:])
				wrong += 1
			}
		}
	}
	all: [dynamic]string
	append(inout all, me, "digest")
	for a in awkward { append(inout all, a) }
	together, _ := os.run_split(all[:])
	fmt.println("arguments", wrong, together.out == digest(awkward))
	long := strings.repeat(`\" `, 5000)
	result, err := os.run_split([]string{me, "digest", long})
	fmt.println("a long one", result.out == digest([]string{long}), result.code, err)
	code, shown := os.run([]string{me, "show", "", "two words", "\"q\\"})
	fmt.println(code, shown)
}

failures :: proc(me: string) {
	for text in ([]string{"0", "1", "7", "255"}) {
		code, err := os.run([]string{me, "exit", text})
		result, split_err := os.run_split([]string{me, "exit", text})
		fmt.println(code, err, result.code, split_err)
	}
	result, _ := os.run_split([]string{me, "panic"})
	fmt.println(result.code, strings.has_prefix(result.errors, "panic: on purpose at "))
	for name in ([]string{"/nonexistent/program", "safe-odin-has-no-such-program", ""}) {
		none, err := os.run_split([]string{name, "x"})
		fmt.println(none.code, none.out == "", err != .None)
	}
	_, nothing := os.run_split(nil)
	_, zero := os.run_split([]string{me, "a\x00b"})
	fmt.println(nothing, zero)
}

// Everything happens in two directories next to the program, which are this process's own.
files :: proc(me: string) {
	root := fs.join(fs.dir(me), fmt.aprintf("tree %d", os.get_pid()))
	outside := fs.join(fs.dir(me), fmt.aprintf("outside %d", os.get_pid()))
	fmt.println("missing", fs.remove_all(root))
	deep := clone(root)
	for _ in 0..<20 {
		deep = fs.join(deep, "ü")
		assert(fs.make_directory_all(deep) == .None)
		assert(fs.write_text(fs.join(deep, "file"), "x") == .None)
	}
	for i in 0..<300 { assert(fs.write_text(fs.join(root, fmt.aprintf("%d", i)), "x") == .None) }
	kept := fs.join(outside, "kept")
	assert(fs.make_directory_all(outside) == .None && fs.write_text(kept, "kept") == .None)

	link := fs.join(root, "link")
	_, not_a_link := fs.read_link(outside)
	_, not_there := fs.read_link(link)
	fmt.println("no link", not_a_link, not_there)
	fmt.println("links", links(outside, link))
	fmt.println("a link", fs.remove_all(fmt.aprintf("%s/", link)), fs.link_kind(link), fs.is_file(kept))
	fmt.println("links", links(outside, link))
	fmt.println("tree", fs.remove_all(root), fs.exists(root), fs.remove_all(root))
	text, err := fs.read_text(kept)
	fmt.println(text, err)
	fmt.println("refused", fs.remove_all(""), fs.remove_all(fs.join(outside, ".")), fs.remove_all(fs.join(outside, "x/../")), fs.is_file(kept))
	fmt.println("a file", fs.remove_all(kept), fs.exists(kept), fs.remove_all(outside), fs.exists(outside))
}

// Makes a link to a directory with `ln` and reads it back. Where there is no `ln`, there is nothing to see.
links :: proc(to, link: string) -> bool {
	code, err := os.run([]string{"ln", "-s", to, link})
	if err == .Not_Found { return true }
	target, failed := fs.read_link(link)
	return code == 0 && failed == .None && target == to && fs.link_kind(link) == .Symlink && fs.is_dir(link)
}

// Last: this program does not get PATH back.
environment :: proc(me: string) {
	os.unset_env("SAFE_ODIN_IS_NOT_SET")
	os.unset_env("")
	os.unset_env("PATH=x")
	os.unset_env("PATH\x00b")
	before, _ := os.run_split([]string{me, "env", "PATH"})
	_, here := os.get_env("PATH")
	os.unset_env("PATH")
	_, still := os.get_env("PATH")
	after, _ := os.run_split([]string{me, "env", "PATH"})
	fmt.println("PATH", here, strings.trim_space(before.out), still, strings.trim_space(after.out))
}
