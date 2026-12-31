package main

import "backend"
import "cache"
import "core:fmt"
import "core:os"
import "core:strings"
import "pkgman"

Session :: struct {
	sink:     ^backend.Sink,
	packages: ^Packages,
	dir:      string,
	opt:      Options,
}

open_session :: proc(dir: string, opt: Options) -> (s: ^Session, ok: bool) {
	s = new(Session)
	s.sink = new(backend.Sink)
	s.sink.color = os.is_tty(os.stderr) && os.get_env("NO_COLOR", context.allocator) == ""
	s.dir, s.opt = dir, opt
	s.packages, ok = open_packages(s.sink, dir, dir)
	if !ok { finish(s) }
	return
}

load_tree :: proc(s: ^Session) -> (^backend.Tree, bool) {
	return backend.load_tree({
		sink = s.sink, collections = s.opt.collections, root_display = backend.normalize(s.dir),
		load_manifest = adapt_manifest, fetch = adapt_fetch, library = adapt_library, user = s.packages,
	}, s.dir)
}

// Prints whatever was reported and turns it into an exit code.
finish :: proc(s: ^Session) -> int {
	if backend.error_count(s.sink^) == 0 { return 0 }
	fmt.eprint(backend.render_all(s.sink^))
	return 1
}

compile :: proc(command, dir: string, opt: Options) -> int {
	s, ok := open_session(dir, opt)
	if !ok { return 1 }
	tree, tree_ok := load_tree(s)
	if !tree_ok { return max(finish(s), 1) }
	if len(s.packages.used) > 0 || len(s.packages.lock) > 0 {
		if !pkgman.save_lock(dir, locked_after(s.packages, tree)) { return fail("cannot write odin.lock") }
	}
	if opt.tree_only {
		for p in tree.order { status("Resolved", backend.tree_path(p)) }
		return finish(s)
	}
	generator, _ := backend.find_backend(opt.backend)
	checker := backend.make_checker(s.sink, !opt.release)
	units: [dynamic]backend.Unit
	entries := open_cache(generator.language, opt)
	for p in tree.order {
		key := cache_key(&entries, p)
		if command == "check" {
			if text, hit := cached(&entries, key, "mir"); hit {
				status("Fresh", backend.tree_path(p))
				if opt.dump_mir { fmt.print(backend.place_text(p, text)) }
				continue
			}
		} else if text, hit := cached(&entries, key, "c23"); hit {
			if fragment, valid := backend.read_fragment(text); valid {
				status("Fresh", backend.tree_path(p))
				append(&units, backend.Unit{p, fragment})
				continue
			}
		}
		status("Checking" if command == "check" else "Compiling", backend.tree_path(p))
		errors := backend.error_count(s.sink^)
		info := backend.check_package(checker, p)
		if opt.dump_symbols {
			for i in info.insts { fmt.println(i.link_name if i.is_foreign else i.cname) }
		}
		if backend.error_count(s.sink^) > errors { continue }
		module := backend.build_module(checker, info)
		if backend.error_count(s.sink^) > errors { continue } // its arena holds the diagnostics
		mir := backend.dump_mir(module)
		if opt.dump_mir { fmt.print(mir) }
		remember(&entries, key, "mir", backend.unplace_text(p, mir))
		if command != "check" {
			fragment := generator.lower(s.sink, module)
			remember(&entries, key, "c23", backend.write_fragment(fragment))
			append(&units, backend.Unit{p, fragment})
		}
		backend.destroy_module(module)
	}
	if code := finish(s); code != 0 || command == "check" { return code }

	mode := "release" if opt.release else "debug"
	name := tree.root.path[0]
	program := backend.Program{units = units[:], test = opt.test, release = opt.release, name = name, verbose = opt.verbose, compiler = generator.compiler}
	program.dir = fmt.aprintf("%s/build/%s", tree.root.home, mode)
	if opt.test { program.dir = fmt.aprintf("%s/test", program.dir) }
	if err := os.make_directory_all(program.dir); err != nil && err != .Exist { return fail(fmt.tprintf("cannot create `%s`", program.dir)) }
	program.output = opt.out if opt.out != "" else fmt.aprintf("%s/%s%s", program.dir, name, ".exe" if ODIN_OS == .Windows else "")
	if err := generator.build(program); err != "" { return fail(err) }
	status("Finished", program.output)
	switch command {
	case "run":  return execute(program.output, opt.program)
	case "test": return run_tests(program.output)
	}
	return 0
}

// Runs a program on this process's own terminal and returns its exit code.
execute :: proc(path: string, args: []string) -> int {
	command: [dynamic]string
	full, _ := os.get_absolute_path(path, context.allocator)
	append(&command, full)
	append(&command, ..args)
	process, err := os.process_start({command = command[:], stdin = os.stdin, stdout = os.stdout, stderr = os.stderr})
	if err != nil { return fail(fmt.tprintf("cannot run `%s`", path)) }
	state, wait_err := os.process_wait(process)
	if wait_err != nil { return fail(fmt.tprintf("lost track of `%s`", path)) }
	return state.exit_code
}

run_tests :: proc(path: string) -> int {
	full, _ := os.get_absolute_path(path, context.allocator)
	_, list, _, err := os.process_exec({command = {full}}, context.allocator)
	if err != nil { return fail(fmt.tprintf("cannot run `%s`", path)) }
	names := strings.split_lines(strings.trim_space(string(list)))
	if names[0] == "" { names = nil }
	failed := 0
	for name, i in names {
		state, out, errs, run_err := os.process_exec({command = {full, fmt.aprintf("%d", i)}}, context.allocator)
		if run_err == nil && state.exit_code == 0 && !strings.contains(string(errs), "runtime error:") {
			fmt.printfln("test %s ... ok", name)
			continue
		}
		failed += 1
		fmt.printfln("test %s ... FAILED\n%s%s", name, string(out), string(errs))
	}
	fmt.printfln("\ntest result: %s. %d passed; %d failed", "ok" if failed == 0 else "FAILED", len(names)-failed, failed)
	return 0 if failed == 0 else 1
}

// Checked MIR and generated code of whole subtrees, shared by every project of this user.
Entries :: struct {
	enabled:  bool,
	root:     string,
	compiler: string,
	flags:    string,
	keys:     map[^backend.Package]string,
}

open_cache :: proc(language: string, opt: Options) -> (e: Entries) {
	// The symbol dump lists what was checked, so it has to be checked.
	e.enabled = !opt.no_cache && !opt.dump_symbols
	if !e.enabled { return }
	e.root = pkgman.cache_root()
	path, err := os.get_executable_path(context.allocator)
	e.compiler = cache.file_digest(path) if err == nil else "unknown"
	if e.compiler == "unknown" { e.enabled = false } // cannot tell outputs of different compilers apart
	e.flags = fmt.aprintf("%s %s", language, "release" if opt.release else "debug")
	return
}

// Children come first in the bottom-up order, so their keys are known.
cache_key :: proc(e: ^Entries, p: ^backend.Package) -> string {
	if !e.enabled { return "" }
	children := make([]cache.Child, len(p.children))
	for c, i in p.children {
		// Panic locations inside a child's generic procedures name its directory.
		children[i] = {fmt.aprintf("%s %s", c.name, strings.trim_prefix(c.pkg.rel, p.rel)), e.keys[c.pkg]}
	}
	// The packages of `std:` are no children, but what they say matters just as much.
	all: [dynamic]cache.Child
	append(&all, ..children)
	for f in p.files {
		for imp in p.imports[f] { if imp.pkg != nil && imp.pkg.library { append(&all, cache.Child{imp.pkg.rel, e.keys[imp.pkg]}) } }
	}
	layout := "src" if p.dir != p.home else "flat"
	e.keys[p] = cache.key(e.compiler, fmt.aprintf("%v-%v", ODIN_OS, ODIN_ARCH), fmt.aprintf("%s %s", e.flags, layout), p.source_hash, all[:])
	return e.keys[p]
}

cached :: proc(e: ^Entries, key, kind: string) -> (text: string, hit: bool) {
	if !e.enabled { return }
	return cache.load(e.root, key, kind)
}

remember :: proc(e: ^Entries, key, kind, text: string) {
	if e.enabled { cache.store(e.root, key, kind, text) }
}
