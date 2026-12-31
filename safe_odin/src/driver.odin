package main

import "backend"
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
		load_manifest = adapt_manifest, fetch = adapt_fetch, user = s.packages,
	}, s.dir)
}

// Prints whatever was reported and turns it into an exit code.
finish :: proc(s: ^Session) -> int {
	if backend.error_count(s.sink) == 0 { return 0 }
	fmt.eprint(backend.render_all(s.sink))
	return 1
}

compile :: proc(command, dir: string, opt: Options) -> int {
	s, ok := open_session(dir, opt)
	if !ok { return 1 }
	tree, tree_ok := load_tree(s)
	if !tree_ok { return max(finish(s), 1) }
	if len(s.packages.used) > 0 || len(s.packages.lock) > 0 {
		if !pkgman.save_lock(dir, s.packages.used[:]) { return fail("cannot write odin.lock") }
	}
	if opt.tree_only {
		for p in tree.order { status("Resolved", backend.tree_path(p)) }
		return finish(s)
	}
	generator := backend.c23_backend()
	checker := backend.make_checker(s.sink, !opt.release)
	units: [dynamic]backend.Unit
	for p in tree.order {
		status("Checking" if command == "check" else "Compiling", backend.tree_path(p))
		errors := backend.error_count(s.sink)
		info := backend.check_package(checker, p)
		if opt.dump_symbols {
			for i in info.insts { fmt.println(i.link_name if i.is_foreign else i.cname) }
		}
		if backend.error_count(s.sink) > errors { continue }
		module := backend.build_module(checker, info)
		if backend.error_count(s.sink) > errors { continue } // its arena holds the diagnostics
		if opt.dump_mir { fmt.print(backend.dump_mir(module)) }
		if command != "check" { append(&units, backend.Unit{p, generator.lower(s.sink, module)}) }
		backend.destroy_module(module)
	}
	if code := finish(s); code != 0 || command == "check" { return code }

	mode := "release" if opt.release else "debug"
	name := tree.root.path[0]
	program := backend.Program{units = units[:], test = opt.test, release = opt.release, name = name, verbose = opt.verbose}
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
