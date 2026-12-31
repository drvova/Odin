package main

import "backend"
import "core:fmt"
import "core:os"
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
	checker := backend.make_checker(s.sink, !opt.release)
	for p in tree.order {
		status("Checking", backend.tree_path(p))
		errors := backend.error_count(s.sink)
		info := backend.check_package(checker, p)
		if opt.dump_symbols {
			for i in info.insts { fmt.println(i.link_name if i.is_foreign else i.cname) }
		}
		if backend.error_count(s.sink) > errors { continue }
		module := backend.build_module(checker, info)
		if backend.error_count(s.sink) > errors { continue } // its arena holds the diagnostics
		if opt.dump_mir { fmt.print(backend.dump_mir(module)) }
		backend.destroy_module(module)
	}
	return finish(s)
}
