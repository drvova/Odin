package backend

import "core:fmt"
import "core:os"
import "core:strings"

// Builds the same C23 with Clang or GCC, wherever FTLC does not run.
@(private)
build_with_cc :: proc(p: Program) -> (err: string) {
	files: []string
	if files, err = write_sources(p); err != "" { return }
	cc: string
	if cc, err = find_cc(p.compiler); err != "" { return }
	base := strings.fields(cc)

	std := "-std=c23"
	sanitizers := "" if p.release else "-fsanitize=address,undefined"
	for {
		command: [dynamic]string
		append(&command, ..base)
		append(&command, std)
		append_flags(&command, p.release, sanitizers)
		append(&command, ..files)
		append(&command, "-o", p.output)
		append_libraries(&command, p)
		if p.verbose { fmt.eprintln(strings.join(command[:], " ")) }
		state, stdout, stderr, exec_err := os.process_exec({command = command[:]}, context.allocator)
		if exec_err != nil { return fmt.aprintf("could not run `%s`", base[0]) }
		if state.success {
			if p.verbose { fmt.eprint(string(stderr)) }
			return ""
		}
		// Is it the program, or can this compiler not do what it was asked for?
		if !can_build(p, base, std, "") {
			if std == "-std=c23" && can_build(p, base, "-std=c2x", "") { std = "-std=c2x"; continue } // before GCC 14 and Clang 18
			return fmt.aprintf("`%s` cannot compile C23; use Clang 18, GCC 13 or newer:\n%s%s", cc, string(stdout), string(stderr))
		}
		if sanitizers != "" && !can_build(p, base, std, sanitizers) {
			fallback := "-fsanitize=undefined" if sanitizers != "-fsanitize=undefined" && can_build(p, base, std, "-fsanitize=undefined") else ""
			fmt.eprintfln("warning: `%s` cannot link with `%s`; this debug build is checked by %s", cc, sanitizers,
				"the undefined behaviour sanitizer only" if fallback != "" else "the compiler's own guards only")
			sanitizers = fallback
			continue
		}
		return fmt.aprintf("`%s` failed:\n%s%s", cc, string(stdout), string(stderr))
	}
}

@(private)
append_flags :: proc(command: ^[dynamic]string, release: bool, sanitizers: string) {
	if release { append(command, "-O2") } else { append(command, "-O0", "-g") }
	if sanitizers != "" { append(command, sanitizers, "-fno-omit-frame-pointer") }
	// Raw pointers may view memory as another type in `unsafe` code, and `a*b + c` rounds twice everywhere.
	append(command, "-fno-strict-aliasing", "-ffp-contract=off")
	// Touch every page of a large frame, so that running out of stack is noticed. Elsewhere it is the default.
	when ODIN_OS == .Linux { append(command, "-fstack-clash-protection") }
	when ODIN_OS == .Windows { append(command, "-D__USE_MINGW_ANSI_STDIO=1") }
}

@(private)
append_libraries :: proc(command: ^[dynamic]string, p: Program) {
	when ODIN_OS != .Windows { append(command, "-lm", "-lpthread") }
	seen: map[string]bool
	for u in p.units {
		for library in u.pkg.libraries {
			if seen[library] { continue }
			seen[library] = true
			switch {
			case library == "c", library == "m", library == "pthread":
			case strings.has_suffix(library, ".framework"): append(command, "-framework", strings.trim_suffix(library, ".framework"))
			case: append(command, fmt.aprintf("-l%s", strings.trim_suffix(library, ".lib")))
			}
		}
	}
}

// Whether the compiler can build a program that does nothing with these flags.
@(private)
can_build :: proc(p: Program, base: []string, std, sanitizers: string) -> bool {
	source, output := fmt.aprintf("%s/probe.c", p.dir), fmt.aprintf("%s/probe.out", p.dir)
	if os.write_entire_file(source, "static_assert(true);\nint main(void) { auto p = nullptr; typeof(p) q = p; return q != nullptr; }\n") != nil { return false }
	defer { os.remove(source); os.remove(output) }
	command: [dynamic]string
	append(&command, ..base)
	append(&command, std)
	append_flags(&command, true, sanitizers)
	append(&command, source, "-o", output)
	state, _, _, exec_err := os.process_exec({command = command[:]}, context.allocator)
	return exec_err == nil && state.success
}

// `cc` stands for $CC or whatever C compiler the system has, any other name for itself.
@(private)
find_cc :: proc(want: string) -> (cc: string, err: string) {
	names := []string{want}
	if want == "cc" {
		if cc = strings.trim_space(os.get_env("CC", context.allocator)); cc != "" { return }
		names = {"cc", "clang", "gcc"}
	}
	for name in names {
		state, _, _, exec_err := os.process_exec({command = {name, "--version"}}, context.allocator)
		if exec_err == nil && state.success { return name, "" }
	}
	if want != "cc" { return "", fmt.aprintf("could not run `%s`; is it installed?", want) }
	return "", "found no C compiler: install Clang or GCC, or point the CC environment variable at one"
}
