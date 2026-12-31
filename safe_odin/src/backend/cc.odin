package backend

import "std:fmt"
import "std:fs"
import "std:os"
import "std:strings"

// Builds the same C23 with Clang or GCC, wherever FTLC does not run.
@(private)
build_with_cc :: proc(c: Checker, p: Program) -> String {
	files, unwritten := write_sources(c, p)
	if unwritten != "" { return unwritten }
	cc, none := find_cc(p.compiler)
	if none != "" { return none }
	base := words(cc)
	libraries := library_flags(c, p)

	std := "-std=c23"
	sanitizers := "" if p.release else "-fsanitize=address,undefined"
	for {
		command: [dynamic]string
		for word in base { append(inout command, word) }
		append(inout command, std)
		append_flags(inout command, p.release, sanitizers)
		for file in files { append(inout command, file[:]) }
		append(inout command, "-o", p.output)
		for library in libraries { append(inout command, library[:]) }
		if p.verbose { fmt.eprintln(strings.join(command[:], " ")) }
		result, failed := os.run_split(command[:])
		if failed != .None { return fmt.aprintf("could not run `%s`", base[0]) }
		if result.code == 0 {
			if p.verbose { fmt.eprint(result.errors) }
			return ""
		}
		// Is it the program, or can this compiler not do what it was asked for?
		if !can_build(p.dir, base[:], std, "") {
			if std == "-std=c23" && can_build(p.dir, base[:], "-std=c2x", "") { std = "-std=c2x"; continue } // before GCC 14 and Clang 18
			return fmt.aprintf("`%s` cannot compile C23; use Clang 18, GCC 13 or newer:\n%s%s", cc, result.out, result.errors)
		}
		if sanitizers != "" && !can_build(p.dir, base[:], std, sanitizers) {
			fallback := "-fsanitize=undefined" if sanitizers != "-fsanitize=undefined" && can_build(p.dir, base[:], std, "-fsanitize=undefined") else ""
			fmt.eprintfln("warning: `%s` cannot link with `%s`; this debug build is checked by %s", cc, sanitizers,
				"the undefined behaviour sanitizer only" if fallback != "" else "the compiler's own guards only")
			sanitizers = fallback
			continue
		}
		return fmt.aprintf("`%s` failed:\n%s%s", cc, result.out, result.errors)
	}
}

// The parts of a command that somebody wrote in one piece, without any spaces.
@(private)
words :: proc(s: string) -> [dynamic]string {
	out: [dynamic]string
	SPACE :: " \t\r\n\v\f"
	rest := strings.trim_left(s, SPACE)
	for rest != "" {
		end := strings.index_any(rest, SPACE)
		if end < 0 { end = len(rest) }
		append(inout out, rest[:end])
		rest = strings.trim_left(rest[end:], SPACE)
	}
	return out
}

@(private)
append_flags :: proc(inout command: [dynamic]string, release: bool, sanitizers: string) {
	if release { append(inout command, "-O2") } else { append(inout command, "-O0", "-g") }
	if sanitizers != "" { append(inout command, sanitizers, "-fno-omit-frame-pointer") }
	// Raw pointers may view memory as another type in `unsafe` code, and `a*b + c` rounds twice everywhere.
	append(inout command, "-fno-strict-aliasing", "-ffp-contract=off")
	// Touch every page of a large frame, so that running out of stack is noticed. Elsewhere it is the default.
	when ODIN_OS == .Linux { append(inout command, "-fstack-clash-protection") }
	when ODIN_OS == .Windows { append(inout command, "-D__USE_MINGW_ANSI_STDIO=1") }
}

@(private)
library_flags :: proc(c: Checker, p: Program) -> [dynamic]String {
	out: [dynamic]String
	when ODIN_OS != .Windows { append(inout out, "-lm", "-lpthread") }
	seen: map[string]bool
	for u in p.units {
		for library in c.tree.packages[u.pkg].libraries {
			if library in seen { continue }
			seen[library] = true
			switch {
			case library == "c", library == "m", library == "pthread":
			case strings.has_suffix(library, ".framework"): append(inout out, "-framework", String(strings.trim_suffix(library, ".framework")))
			case: append(inout out, fmt.aprintf("-l%s", strings.trim_suffix(library, ".lib")))
			}
		}
	}
	return out
}

// Whether the compiler can build a program that does nothing with these flags.
@(private)
can_build :: proc(dir: string, base: []string, std, sanitizers: string) -> bool {
	source, output := fmt.aprintf("%s/probe%d.c", dir, os.get_pid()), fmt.aprintf("%s/probe%d.out", dir, os.get_pid())
	if fs.write_text(source, "static_assert(true);\nint main(void) { auto p = nullptr; typeof(p) q = p; return q != nullptr; }\n") != .None { return false }
	command: [dynamic]string
	for word in base { append(inout command, word) }
	append(inout command, std)
	append_flags(inout command, true, sanitizers)
	append(inout command, source[:], "-o", output[:])
	result, failed := os.run_split(command[:])
	fs.remove(source)
	fs.remove(output)
	return failed == .None && result.code == 0
}

// `cc` stands for $CC or whatever C compiler the system has, any other name for itself.
@(private)
find_cc :: proc(want: string) -> (cc: String, err: String) {
	if want != "cc" {
		if answers(want) { return String(want), "" }
		return "", fmt.aprintf("could not run `%s`; is it installed?", want)
	}
	given, _ := os.get_env("CC")
	chosen := strings.trim_space(given)
	if chosen != "" { return String(chosen), "" }
	for name in ([]string{"cc", "clang", "gcc"}) { if answers(name) { return String(name), "" } }
	return "", "found no C compiler: install Clang or GCC, or point the CC environment variable at one"
}

@(private)
answers :: proc(compiler: string) -> bool {
	result, failed := os.run_split({compiler, "--version"})
	return failed == .None && result.code == 0
}
