package backend

import "core:fmt"
import "core:os"
import "core:strings"

// The default on x86-64 Linux: one small executable that compiles, optimizes and links by itself.
@(private)
build_with_ftlc :: proc(p: Program) -> (err: string) {
	files: []string
	if files, err = write_sources(p); err != "" { return }
	ftlc := os.get_env("FTLC", context.allocator)
	command: [dynamic]string
	append(&command, ftlc if ftlc != "" else "ftlc", "-std=c23")
	if !p.release { append(&command, "-O0", "-fsanitize=undefined", "-g") }
	append(&command, ..files)
	append(&command, "-o", p.output)
	if p.verbose { fmt.eprintln(strings.join(command[:], " ")) }
	state, stdout, stderr, exec_err := os.process_exec({command = command[:]}, context.allocator)
	if exec_err != nil {
		return "could not run `ftlc`: install it from https://github.com/rysana-os/ftlc, point the FTLC environment variable at it, or use Clang or GCC with `--backend=cc`"
	}
	if !state.success { return fmt.aprintf("ftlc failed:\n%s%s", string(stdout), string(stderr)) }
	if p.verbose { fmt.eprint(string(stderr)) }
	return ""
}
