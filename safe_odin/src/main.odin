// The `odin` command: compiler, package manager and test runner in one executable.
package main

import "backend"
import "pkgman"
import "std:fmt"
import "std:fs"
import "std:os"
import "std:strings"

USAGE :: `Safe Odin: compiler and package manager

Usage: odin <command> [options]

Commands:
  new <name>            create a package in a new directory
  init                  create a package in the current directory
  search <words>        list the packages in a registry that are about them [--registry <url>]
  add <pkg[@rev]>       add a dependency: a name in a registry, owner/repo, a git URL,
                        or ./dir                         [--name <name>] [--registry <url>]
  remove <name>         remove a dependency
  update [name]         move dependencies to the newest version or commit that is asked for
  check [dir]           resolve, type-check and borrow-check, without generating code
  build [dir]           compile to a native executable                     [-o <file>]
  run [dir] [-- args]   build and run
  test [dir]            build and run every @(test) procedure in the tree
  publish               check this package and send it to a registry
                                                          [--dry-run] [--registry <url>]
  fmt [path...]         write files the canonical way, in place             [--check]
  cache clean           delete compiler outputs from the cache

Options:
  --release             optimized build without debug instrumentation
  --backend=<name>      compile the generated C23 with ftlc (the default on x86-64 Linux), or
                        with cc ($CC or the system's), clang or gcc (elsewhere)
  --registry <url>      the registry, instead of $ODIN_REGISTRY or [registry] in odin.toml
  --dry-run             publish: do everything but send it
  --check               fmt: only list the files that are not formatted, and fail if there are any
  --dump-mir            check: print the verified, drop-elaborated MIR
  --dump-symbols        check: print the mangled name of every procedure
  --tree-only           check: stop after the strict package tree is verified
  --no-cache            ignore and do not write cached outputs
  --all-errors          print every error; without it, only the first 1000 are
  -collection:name=dir  map a collection for the root package only
  -v, --verbose         show the C compiler's command; the generated C23 is in build/
`

Options :: struct {
	release, dump_mir, dump_symbols, tree_only, no_cache, all_errors, verbose, test, check, dry_run: bool,
	out:         string,
	backend:     string,
	name:        string,
	registry:    string,
	collections: map[string]string,
	args:        [dynamic]string,
	program:     []string, // after `--`
}

main :: proc() {
	start :: proc() {
		args := os.args()
		os.exit(run(args[1:]))
	}
	// Source may be nested up to `MAX_DEPTH` levels deep, and each level takes up to 40 KB of stack. Systems give a program
	// between 1 and 8 MB. This only reserves addresses; what is not used takes no memory.
	for size := 256 << 20; size >= 64<<20; size /= 2 { if os.run_on_stack(size, start) { return } }
	os.exit(fail("there is no room for a stack of 64 MB"))
}

fail :: proc(message: string) -> int {
	fmt.eprintfln("error: %s", strings.printable(message))
	return 1
}

status :: proc(verb, what: string) {
	fmt.eprintfln("%12s %s", verb, strings.printable(what))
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
		value :: proc(argv: []string, inout at: int) -> string {
			at += 1
			return argv[at] if at < len(argv) else ""
		}
		switch {
		case a == "--":
			opt.program = argv[i+1:]
			i = len(argv)
		case a == "--release":            opt.release = true
		case a == "--dump-mir":           opt.dump_mir = true
		case a == "--dump-symbols":       opt.dump_symbols = true
		case a == "--tree-only":          opt.tree_only = true
		case a == "--check":              opt.check = true
		case a == "--no-cache":           opt.no_cache = true
		case a == "--all-errors":         opt.all_errors = true
		case a == "-v", a == "--verbose": opt.verbose = true
		case a == "-o":         if opt.out = value(argv, inout i); opt.out == "" { return fail("`-o` needs a file name") }
		case a == "--name":     if opt.name = value(argv, inout i); opt.name == "" { return fail("`--name` needs a name") }
		case a == "--dry-run":  opt.dry_run = true
		case a == "--registry": if opt.registry = value(argv, inout i); opt.registry == "" { return fail("`--registry` needs a URL") }
		case strings.has_prefix(a, "--registry="): opt.registry = a[len("--registry="):]
		case strings.has_prefix(a, "--backend="):
			opt.backend = a[len("--backend="):]
			if _, ok := backend.find_backend(opt.backend); !ok || opt.backend == "" { return fail(fmt.aprintf("unknown backend `%s`; expected %s", opt.backend, backend.BACKENDS)) }
		case strings.has_prefix(a, "-collection:"):
			spec := a[len("-collection:"):]
			eq := strings.index_byte(spec, '=')
			if eq <= 0 || eq == len(spec)-1 { return fail("expected `-collection:name=dir`") }
			opt.collections[spec[:eq]] = spec[eq+1:]
		case strings.has_prefix(a, "-"):
			return fail(fmt.aprintf("unknown option `%s`; run `odin help`", a))
		case:
			append(inout opt.args, a)
		}
	}

	want :: proc(opt: Options, lo, hi: int) -> bool { return len(opt.args) >= lo && len(opt.args) <= hi }
	dir := opt.args[0] if len(opt.args) > 0 else "."

	switch command {
	case "help", "-h", "--help":
		fmt.print(USAGE)
		return 0
	case "version", "--version":
		fmt.println("odin (safe) 0.1.0")
		return 0
	case "new":
		if !want(opt, 1, 1) { return fail("usage: odin new <name>") }
		if fs.exists(dir) { return fail(fmt.aprintf("`%s` already exists", dir)) }
		return scaffold(dir, dir[strings.last_index_byte(dir, '/')+1:])
	case "init":
		if !want(opt, 0, 0) { return fail("usage: odin init [--name <name>]") }
		here, _ := os.get_working_directory()
		cwd, _ := strings.replace_all(here, "\\", "/")
		return scaffold(".", opt.name if opt.name != "" else cwd[strings.last_index_byte(cwd, '/')+1:])
	case "add":
		if !want(opt, 1, 1) { return fail("usage: odin add <pkg[@rev]> [--name <name>] [--registry <url>]") }
		return run_add(".", opt.args[0], opt.name, opt.registry)
	case "search":
		if len(opt.args) == 0 { return fail("usage: odin search <words> [--registry <url>]") }
		return run_search(".", strings.join(opt.args[:], " "), opt.registry)
	case "publish":
		if !want(opt, 0, 0) { return fail("usage: odin publish [--dry-run] [--registry <url>]") }
		return run_publish(".", opt)
	case "remove":
		if !want(opt, 1, 1) { return fail("usage: odin remove <name>") }
		return run_remove(".", opt.args[0])
	case "update":
		if !want(opt, 0, 1) { return fail("usage: odin update [name]") }
		return resolve_and_lock(".", true, opt.args[0] if len(opt.args) > 0 else "")
	case "check", "build", "run", "test":
		if !want(opt, 0, 1) { return fail(fmt.aprintf("usage: odin %s [dir]", command)) }
		opt.test = command == "test"
		return compile(command, dir, opt)
	case "fmt":
		if len(opt.args) == 0 { append(inout opt.args, ".") }
		return format(opt.args[:], opt.check)
	case "cache":
		if !want(opt, 1, 1) || opt.args[0] != "clean" { return fail("usage: odin cache clean") }
		if fs.remove_all(fmt.aprintf("%s/build", pkgman.cache_root())) != .None { return fail("cannot clean the cache") }
		return 0
	}
	return fail(fmt.aprintf("unknown command `%s`; run `odin help`", command))
}

scaffold :: proc(dir, name: string) -> int {
	if err := pkgman.scaffold(dir, name); err != "" { return fail(err) }
	status("Created", fmt.aprintf("package `%s`", name))
	return 0
}
