// The `odin` command: compiler, package manager and test runner in one executable.
package main

import "backend"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "pkgman"

USAGE :: `Safe Odin: compiler and package manager

Usage: odin <command> [options]

Commands:
  new <name>            create a package in a new directory
  init                  create a package in the current directory
  add <pkg[@rev]>       add a dependency: owner/repo, a git URL, or ./dir   [--name <name>]
  remove <name>         remove a dependency
  update [name]         move dependencies to the newest commit of their revision
  check [dir]           resolve, type-check and borrow-check, without generating code
  build [dir]           compile to a native executable                     [-o <file>]
  run [dir] [-- args]   build and run
  test [dir]            build and run every @(test) procedure in the tree
  cache clean           delete compiler outputs from the cache

Options:
  --release             optimized build without debug instrumentation
  --backend=<name>      compile the generated C23 with ftlc (the default on x86-64 Linux), or
                        with cc ($CC or the system's), clang or gcc (elsewhere)
  --dump-mir            check: print the verified, drop-elaborated MIR
  --dump-symbols        check: print the mangled name of every procedure
  --tree-only           check: stop after the strict package tree is verified
  --no-cache            ignore and do not write cached outputs
  -collection:name=dir  map a collection for the root package only
  -v, --verbose         show the C compiler's command; the generated C23 is in build/
`

Options :: struct {
	release, dump_mir, dump_symbols, tree_only, no_cache, verbose, test: bool,
	out:         string,
	backend:     string,
	name:        string,
	collections: map[string]string,
	args:        [dynamic]string,
	program:     []string, // after `--`
}

main :: proc() {
	// A compile is one short-lived job: everything lives in one arena released at exit.
	arena: virtual.Arena
	if virtual.arena_init_growing(&arena) != nil { os.exit(1) }
	context.allocator = virtual.arena_allocator(&arena)
	os.exit(run(os.args[1:]))
}

fail :: proc(message: string) -> int {
	fmt.eprintfln("error: %s", message)
	return 1
}

status :: proc(verb, what: string) {
	fmt.eprintfln("%12s %s", verb, what)
}

run :: proc(argv: []string) -> int {
	if len(argv) == 0 {
		fmt.print(USAGE)
		return 2
	}
	opt: Options
	command := argv[0]
	for i := 1; i < len(argv); i += 1 {
		a := argv[i]
		value :: proc(argv: []string, i: ^int) -> string {
			i^ += 1
			return argv[i^] if i^ < len(argv) else ""
		}
		switch {
		case a == "--":
			opt.program = argv[i+1:]
			i = len(argv)
		case a == "--release":   opt.release = true
		case a == "--dump-mir":  opt.dump_mir = true
		case a == "--dump-symbols": opt.dump_symbols = true
		case a == "--tree-only": opt.tree_only = true
		case a == "--no-cache":  opt.no_cache = true
		case a == "-v", a == "--verbose": opt.verbose = true
		case a == "-o":     if opt.out  = value(argv, &i); opt.out  == "" { return fail("`-o` needs a file name") }
		case a == "--name": if opt.name = value(argv, &i); opt.name == "" { return fail("`--name` needs a name") }
		case strings.has_prefix(a, "--backend="):
			opt.backend = a[len("--backend="):]
			if _, ok := backend.find_backend(opt.backend); !ok || opt.backend == "" { return fail(fmt.tprintf("unknown backend `%s`; expected %s", opt.backend, backend.BACKENDS)) }
		case strings.has_prefix(a, "-collection:"):
			spec := a[len("-collection:"):]
			eq := strings.index_byte(spec, '=')
			if eq <= 0 || eq == len(spec)-1 { return fail("expected `-collection:name=dir`") }
			opt.collections[spec[:eq]] = spec[eq+1:]
		case strings.has_prefix(a, "-"):
			return fail(fmt.tprintf("unknown option `%s`; run `odin help`", a))
		case:
			append(&opt.args, a)
		}
	}

	want :: proc(opt: ^Options, lo, hi: int) -> bool { return len(opt.args) >= lo && len(opt.args) <= hi }
	dir := opt.args[0] if len(opt.args) > 0 else "."

	switch command {
	case "help", "-h", "--help":
		fmt.print(USAGE)
		return 0
	case "version", "--version":
		fmt.println("odin (safe) 0.1.0")
		return 0
	case "new":
		if !want(&opt, 1, 1) { return fail("usage: odin new <name>") }
		if os.exists(dir) { return fail(fmt.tprintf("`%s` already exists", dir)) }
		return scaffold(dir, dir[strings.last_index_byte(dir, '/')+1:])
	case "init":
		if !want(&opt, 0, 0) { return fail("usage: odin init [--name <name>]") }
		cwd, _ := os.get_working_directory(context.allocator)
		cwd, _ = strings.replace_all(cwd, "\\", "/")
		return scaffold(".", opt.name if opt.name != "" else cwd[strings.last_index_byte(cwd, '/')+1:])
	case "add":
		if !want(&opt, 1, 1) { return fail("usage: odin add <pkg[@rev]> [--name <name>]") }
		return run_add(".", opt.args[0], opt.name)
	case "remove":
		if !want(&opt, 1, 1) { return fail("usage: odin remove <name>") }
		return run_remove(".", opt.args[0])
	case "update":
		if !want(&opt, 0, 1) { return fail("usage: odin update [name]") }
		return resolve_and_lock(".", true, opt.args[0] if len(opt.args) > 0 else "")
	case "check", "build", "run", "test":
		if !want(&opt, 0, 1) { return fail(fmt.tprintf("usage: odin %s [dir]", command)) }
		opt.test = command == "test"
		return compile(command, dir, opt)
	case "cache":
		if !want(&opt, 1, 1) || opt.args[0] != "clean" { return fail("usage: odin cache clean") }
		if err := os.remove_all(fmt.tprintf("%s/build", pkgman.cache_root())); err != nil && err != .Not_Exist { return fail("cannot clean the cache") }
		return 0
	}
	return fail(fmt.tprintf("unknown command `%s`; run `odin help`", command))
}

scaffold :: proc(dir, name: string) -> int {
	if err := pkgman.scaffold(dir, name); err != "" { return fail(err) }
	status("Created", fmt.tprintf("package `%s`", name))
	return 0
}

