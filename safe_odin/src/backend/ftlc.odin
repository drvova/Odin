package backend

import "std:fmt"
import "std:os"
import "std:strings"

// The default on x86-64 Linux: one small executable that compiles, optimizes and links by itself.
@(private)
build_with_ftlc :: proc(c: Checker, p: Program) -> String {
	files, err := write_sources(c, p)
	if err != "" { return err }
	ftlc, _ := os.get_env("FTLC")
	command: [dynamic]string
	append(inout command, ftlc if ftlc != "" else "ftlc", "-std=c23")
	if !p.release { append(inout command, "-O0", "-fsanitize=undefined", "-g") }
	for file in files { append(inout command, file[:]) }
	append(inout command, "-o", p.output)
	if p.verbose { fmt.eprintln(strings.join(command[:], " ")) }
	result, failed := os.run_split(command[:])
	if failed != .None {
		return "could not run `ftlc`: install it from https://github.com/rysana-os/ftlc, point the FTLC environment variable at it, or use Clang or GCC with `--backend=cc`"
	}
	if result.code != 0 { return fmt.aprintf("ftlc failed:\n%s%s", result.out, result.errors) }
	if p.verbose { fmt.eprint(result.errors) }
	return ""
}
