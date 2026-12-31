package main

import "backend"
import "pkgman"
import "std:fmt"
import "std:fs"
import "std:os"
import "std:strings"

run_search :: proc(root, words, registry: string) -> int {
	// A project is not needed for this, but it may name the registry.
	m, problems := pkgman.load_manifest(root, pkgman.MANIFEST)
	if len(problems) > 0 { return fail(fmt.aprintf("%s: %s", pkgman.MANIFEST, problems[0].message)) }
	url, failed := registry_or_fail(m, registry)
	if failed { return 1 }
	list, total, err := pkgman.search(url, words)
	if err != "" { return fail(err) }
	if len(list) == 0 { return fail(fmt.aprintf("nothing in `%s` is about `%s`", url, words)) }
	width := 0
	for f in list { width = max(width, len(f.name)+len(f.version)+3) }
	for f in list {
		fmt.printf("%s@%s", f.name, f.version)
		if f.description != "" {
			for _ in len(f.name)+len(f.version)+1..<width { fmt.print(" ") }
			fmt.print(f.description)
		}
		fmt.println()
	}
	if total > len(list) { fmt.eprintfln("... and %d more", total-len(list)) }
	return 0
}

run_publish :: proc(root: string, opt: Options) -> int {
	m, ok := open_manifest(root)
	if !ok { return 1 }
	url := ""
	if !opt.dry_run || opt.registry != "" {
		chosen, failed := registry_or_fail(m, opt.registry)
		if failed { return 1 }
		url = chosen
	}
	status("Packaging", fmt.aprintf("%s %s", m.name, m.version))
	archive, err := pkgman.make_archive(root, m)
	if err != "" { return fail(err) }
	if code := verify(root, archive, opt); code != 0 { return code }

	for part in ([]string{"build", "build/package"}) {
		path := fmt.aprintf("%s/%s", root, part)
		if fs.link_kind(path) == .Symlink { return fail(fmt.aprintf("`%s` is a link; the compiler writes only inside the package", path)) }
	}
	dir := fmt.aprintf("%s/build/package", root)
	if fs.make_directory_all(dir) != .None { return fail(fmt.aprintf("cannot create `%s`", dir)) }
	path := fmt.aprintf("%s/%s-%s.tar", dir, archive.name, archive.version)
	listing := fmt.aprintf("%s.sha256", path)
	for old in ([]string{path, listing}) { if fs.link_kind(old) == .Symlink { fs.remove(old) } }
	if fs.write_entire_file(path, archive.bytes[:]) != .None || fs.write_text(listing, archive.listing) != .None { return fail(fmt.aprintf("cannot write to `%s`", dir)) }
	status("Packaged", fmt.aprintf("%d files, %d bytes, sha256 %s", len(archive.paths), len(archive.bytes), archive.checksum))
	if opt.dry_run {
		fmt.print(archive.listing)
		status("Finished", fmt.aprintf("%s; not published, because of --dry-run", path))
		return 0
	}
	token, _ := os.get_env(pkgman.TOKEN_VARIABLE)
	named, _ := registry_choice(opt.registry)
	if token != "" && named == "" {
		// Anybody can write a manifest that names a registry, to collect tokens.
		return fail(fmt.aprintf("$%s is only sent to a registry that you name yourself: use `--registry %s`, or $%s", pkgman.TOKEN_VARIABLE, url, pkgman.REGISTRY_VARIABLE))
	}
	status("Uploading", fmt.aprintf("%s %s to %s", archive.name, archive.version, url))
	if refused := pkgman.upload(url, m, archive, token); refused != "" { return fail(refused) }
	status("Published", fmt.aprintf("%s %s", archive.name, archive.version))
	return 0
}

// First the package as it is, for messages about files that its author knows; then what is in the archive, which may lack some.
@(private)
verify :: proc(root: string, archive: pkgman.Archive, opt: Options) -> int {
	loaded: map[String]bool
	here, there, rest: map[String]String
	if code := verify_tree(root, opt, inout loaded, inout here); code != 0 { return code }
	// Nobody imports the rest, but the tree rule is for every package.
	seen: map[String]bool
	for path in archive.paths {
		if !strings.has_suffix(path, ".odin") { continue }
		below := fs.dir(path)
		dir := strings.concatenate({root, "/", below}) if below != "." && below != "" else String(root)
		if (below == "src" || strings.has_suffix(below, "/src")) && fs.exists(strings.concatenate({fs.dir(dir), "/", pkgman.MANIFEST})) { dir = String(fs.dir(dir)) }
		if seen[dir] { continue }
		seen[clone(dir)] = true
		full, unknown := fs.absolute(dir)
		if unknown != .None { return fail(fmt.aprintf("cannot read `%s`", dir)) }
		if loaded[full] || loaded[fmt.aprintf("%s/src", full)] { continue }
		if code := verify_tree(dir, opt, inout loaded, inout rest); code != 0 { return code }
	}
	staging, err := pkgman.unpack_for_check(archive)
	if err != "" { return fail(err) }
	checked := Options{registry = opt.registry}
	code := compile("check", staging, checked)
	if code == 0 { code = verify_tree(staging, checked, inout loaded, inout there) }
	if code == 0 {
		// C sources that lack a file are the C compiler's to complain about, but it is not asked here.
		for path in sorted_keys(here) {
			if there[path] != here[path] { code = fail(fmt.aprintf("`%s` uses a file that is not in the archive, because it is hidden or in a `build` directory", path)) }
		}
	}
	fs.remove_all(fs.dir(staging))
	return code
}

@(private)
sorted_keys :: proc(m: map[String]String) -> [dynamic]String {
	out: [dynamic]String
	for key in m { append(inout out, clone(key)) }
	return out
}

// Checks that the tree below `dir` is one, and adds the directories of its packages to `loaded`, and to `sources` what identifies those of its own.
@(private)
verify_tree :: proc(dir: string, opt: Options, inout loaded: map[String]bool, inout sources: map[String]String) -> int {
	full, err := fs.absolute(dir)
	if err != .None { return fail(fmt.aprintf("cannot read `%s`", dir)) }
	sink := make_sink()
	packages, opened := open_packages(inout sink, dir, dir, opt.registry)
	if !opened { return max(finish(sink), 1) }
	tree, ok := load_tree(inout sink, inout packages, dir, opt)
	if !ok || backend.error_count(sink) > 0 { return max(finish(sink), 1) }
	for id in tree.order {
		loaded[String(tree.packages[id].dir)] = true
		// A pin in the project's lockfile is not in the archive, so what was fetched can differ.
		if is_within(tree.packages[id].dir, full) { sources[backend.tree_path(tree, id)] = String(tree.packages[id].source_hash) }
	}
	return 0
}
