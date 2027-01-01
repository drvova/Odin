package main

import "backend"
import "cache"
import "pkgman"
import "std:fmt"
import "std:fs"
import "std:os"
import "std:strings"

make_sink :: proc(all_errors := false) -> backend.Sink {
	plain, _ := os.get_env("NO_COLOR")
	return backend.Sink{color = os.is_terminal(2) && plain == "", all = all_errors}
}

load_tree :: proc(inout sink: backend.Sink, inout packages: Packages, dir: string, opt: Options) -> (tree: backend.Tree, ok: bool) {
	hooks := backend.Hooks(Packages){load_manifest = adapt_manifest, fetch = adapt_fetch, library = adapt_library}
	return backend.load_tree(inout sink, inout packages, hooks, opt.collections, dir, strings.leak(backend.normalize(dir)))
}

// Prints whatever was reported and turns it into an exit code.
finish :: proc(sink: backend.Sink) -> int {
	if backend.error_count(sink) == 0 { return 0 }
	fmt.eprint(backend.render_all(sink))
	return 1
}

compile :: proc(command, dir: string, opt: Options) -> int {
	sink := make_sink(opt.all_errors)
	packages, opened := open_packages(inout sink, dir, dir, opt.registry)
	if !opened { return max(finish(sink), 1) }
	tree, loaded := load_tree(inout sink, inout packages, dir, opt)
	if !loaded { return max(finish(sink), 1) }
	if len(packages.used) > 0 || len(packages.lock) > 0 {
		if !pkgman.save_lock(dir, locked_after(packages, tree)[:]) { return fail("cannot write odin.lock") }
	}
	if opt.tree_only {
		for p in tree.order { status("Resolved", backend.tree_path(tree, p)) }
		return finish(sink)
	}
	generator, _ := backend.find_backend(opt.backend)
	c := backend.make_checker(sink sink, sink tree, !opt.release)
	units: [dynamic]backend.Unit
	entries := open_cache(generator.language, opt, len(c.tree.packages))
	broken := make([dynamic]bool, len(c.tree.packages)) // has type errors, or uses a package that has
	for i in 0..<len(c.tree.order) {
		p := c.tree.order[i]
		broken[p] = uses_broken(c.tree, p, broken[:])
		path := backend.tree_path(c.tree, p)
		key := cache_key(inout entries, c.tree, p)
		if command == "check" {
			text, hit := cached(entries, key, "mir")
			if hit {
				status("Fresh", path)
				if opt.dump_mir { fmt.print(backend.place_text(c.tree, p, text)) }
				continue
			}
		} else {
			text, hit := cached(entries, key, "c23")
			if hit {
				fragment, valid := backend.read_fragment(text)
				if valid {
					status("Fresh", path)
					append(inout units, backend.Unit{p, fragment})
					continue
				}
			}
		}
		status("Checking" if command == "check" else "Compiling", path)
		errors := backend.error_count(c.sink)
		backend.check_package(inout c, p, broken[p])
		if opt.dump_symbols {
			for inst in c.infos[p].insts { fmt.println(c.insts[inst].link_name if c.insts[inst].is_foreign else c.insts[inst].cname) }
		}
		if backend.error_count(c.sink) > errors { broken[p] = true }
		if broken[p] { continue } // expressions may lack a type
		module := backend.build_module(inout c, p)
		if backend.error_count(c.sink) > errors { continue }
		mir := backend.dump_mir(c, module)
		if opt.dump_mir { fmt.print(mir) }
		remember(entries, key, "mir", backend.unplace_text(c.tree, p, mir))
		if command != "check" {
			fragment := generator.lower(c, module)
			remember(entries, key, "c23", backend.write_fragment(fragment))
			append(inout units, backend.Unit{p, fragment})
		}
	}
	code := finish(c.sink)
	if code != 0 || command == "check" { return code }

	root := c.tree.root
	name := c.tree.packages[root].path[0]
	build := fmt.aprintf("%s/build/%s%s", c.tree.packages[root].home, "release" if opt.release else "debug", "/test" if opt.test else "")
	// A project that somebody else wrote may bring such links along.
	for part in ([]string{"build", "build/release", "build/debug", "build/release/test", "build/debug/test"}) {
		path := fmt.aprintf("%s/%s", c.tree.packages[root].home, part)
		if fs.link_kind(path) == .Symlink { return fail(fmt.aprintf("`%s` is a link; the compiler writes only inside the package", path)) }
	}
	made := fs.make_directory_all(build)
	if made != .None && made != .Exists { return fail(fmt.aprintf("cannot create `%s`", build)) }
	output := String(opt.out) if opt.out != "" else fmt.aprintf("%s/%s%s", build, name, ".exe" if ODIN_OS == .Windows else "")
	if opt.out == "" && fs.link_kind(output) == .Symlink { fs.remove(output) }
	// Another process may be building or running the same program, so it gets its name when it is complete.
	target := output[:]
	staged := fmt.aprintf("%s.tmp%d", output, os.get_pid())
	in_place := ODIN_OS != .Linux || fs.kind(output) != .None && fs.kind(output) != .File
	if !in_place { target = staged }
	program := backend.Program{units = units, test = opt.test, release = opt.release, dir = build, output = target, name = name, verbose = opt.verbose, compiler = generator.compiler}
	err := generator.build(c, program)
	if err != "" {
		if !in_place { fs.remove(staged) }
		return fail(err)
	}
	if !in_place && fs.rename(staged, output) != .None {
		fs.remove(staged)
		return fail(fmt.aprintf("cannot write `%s`", output))
	}
	status("Finished", output)
	switch command {
	case "run":  return execute(output, opt.program)
	case "test": return run_tests(output)
	}
	return 0
}

// Every package comes after those it uses.
uses_broken :: proc(t: backend.Tree, p: backend.Package_Id, broken: []bool) -> bool {
	for c in t.packages[p].children { if broken[c.pkg] { return true } }
	for f in t.packages[p].files { for imp in t.imports[f] { if imp.pkg != 0 && broken[imp.pkg] { return true } } }
	return false
}

// Runs a program on this process's own terminal and returns its exit code.
execute :: proc(path: string, args: []string) -> int {
	full, _ := fs.absolute(path)
	command: [dynamic]string
	append(inout command, string(full))
	for a in args { append(inout command, a) }
	code, err := os.run(command[:])
	return code if err == .None else fail(fmt.aprintf("cannot run `%s`", path))
}

run_tests :: proc(path: string) -> int {
	full, _ := fs.absolute(path)
	list, err := os.run_split({full})
	if err != .None { return fail(fmt.aprintf("cannot run `%s`", path)) }
	names := strings.split_lines(strings.trim_space(list.out))
	if names[0] == "" { pop(inout names) }
	failed := 0
	for name, i in names {
		result, run_err := os.run_split({full, fmt.aprintf("%d", i)})
		if run_err == .None && result.code == 0 && !strings.contains(result.errors, "runtime error:") {
			fmt.printfln("test %s ... ok", name)
			continue
		}
		failed += 1
		fmt.printfln("test %s ... FAILED\n%s%s", name, result.out, result.errors)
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
	keys:     [dynamic]string, // by Package_Id
}

open_cache :: proc(language: string, opt: Options, packages: int) -> Entries {
	// The symbol dump lists what was checked, so it has to be checked.
	if opt.no_cache || opt.dump_symbols { return Entries{} }
	path, found := os.executable_path()
	compiler := cache.file_digest(path) if found else String("unknown")
	return Entries{
		enabled  = compiler != "unknown", // cannot tell outputs of different compilers apart
		root     = strings.leak(pkgman.cache_root()),
		compiler = strings.leak(sink compiler),
		flags    = strings.leak(fmt.aprintf("%s %s", language, "release" if opt.release else "debug")),
		keys     = make([dynamic]string, packages),
	}
}

// Children come first in the bottom-up order, so their keys are known.
cache_key :: proc(inout e: Entries, t: backend.Tree, p: backend.Package_Id) -> string {
	if !e.enabled { return "" }
	home := backend.home_prefix(t, p)
	names: [dynamic]String
	// Panic locations inside a child's generic procedures name its directory, as seen from this package's own.
	for c in t.packages[p].children { append(inout names, fmt.aprintf("%s %s", c.name, strings.trim_prefix(t.packages[c.pkg].rel, home))) }
	all: [dynamic]cache.Child
	for c, i in t.packages[p].children { append(inout all, cache.Child{names[i], e.keys[c.pkg]}) }
	// The packages of `std:` are no children, but what they say matters just as much.
	for f in t.packages[p].files {
		for imp in t.imports[f] { if imp.pkg != 0 && t.packages[imp.pkg].library { append(inout all, cache.Child{t.packages[imp.pkg].rel, e.keys[imp.pkg]}) } }
	}
	layout := "src" if t.packages[p].dir != t.packages[p].home else "flat"
	key := cache.key(e.compiler, fmt.aprintf("%v-%v", ODIN_OS, ODIN_ARCH), fmt.aprintf("%s %s", e.flags, layout), t.packages[p].source_hash, all[:])
	e.keys[p] = strings.leak(sink key)
	return e.keys[p]
}

cached :: proc(e: Entries, key, kind: string) -> (text: String, hit: bool) {
	if !e.enabled { return String{}, false }
	return cache.load(e.root, key, kind)
}

remember :: proc(e: Entries, key, kind, text: string) {
	if e.enabled { cache.store(e.root, key, kind, text) }
}
