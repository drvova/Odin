package main

import "base:runtime"
import "cache"
import "core:fmt"
import "core:os"
import "core:strings"
import "pkgman"

// The part of `std:` that is written in Safe Odin, and in small C files behind it. The sources
// travel inside the compiler; whoever imports one gets it unpacked next to the fetched packages.
Library_Package :: struct {
	name:  string,
	files: []runtime.Load_Directory_File,
}

library_packages := [?]Library_Package{
	{"fmt", #load_directory("library/fmt")},
	{"fs", #load_directory("library/fs")},
	{"hash", #load_directory("library/hash")},
	{"mem", #load_directory("library/mem")},
	{"os", #load_directory("library/os")},
	{"strings", #load_directory("library/strings")},
}

adapt_library :: proc(user: rawptr, name: string) -> (dir: string, known: bool, err: string) {
	for p in library_packages {
		if p.name != name { continue }
		dir, err = unpack(p)
		return dir, true, err
	}
	return
}

// The directory is named after what belongs in it, so different compilers do not get in each
// other's way. Whatever else is found there did not come from this compiler, and is not compiled.
unpack :: proc(p: Library_Package) -> (dir: string, err: string) {
	all := strings.builder_make()
	strings.write_string(&all, "layout 2\n")
	for f in p.files { fmt.sbprintf(&all, "%s %d\n%s\n", f.name, len(f.data), string(f.data)) }
	dir = fmt.aprintf("%s/std/%s-%s", pkgman.cache_root(), p.name, cache.digest(strings.to_string(all))[:16])
	// It appears in one step, so that no other compiler ever sees a part of it.
	if !os.exists(dir) {
		std := fmt.aprintf("%s/std", pkgman.cache_root())
		if made := os.make_directory_all(std); made != nil && made != .Exist { return "", fmt.aprintf("cannot create `%s`", std) }
		// Processes in different containers can have one number, so a name is taken only by making it.
		staged: string
		for i := 0; ; i += 1 {
			staged = fmt.aprintf("%s.tmp%d.%d", dir, os.get_pid(), i)
			made := os.make_directory(staged)
			if made == nil { break }
			if made != .Exist || i == 1000 { return "", fmt.aprintf("cannot create `%s`", staged) }
		}
		for f in p.files { if err = put(fmt.aprintf("%s/%s", staged, f.name), staged, f); err != "" { return "", err } }
		if os.rename(staged, dir) != nil { os.remove_all(staged) } // another one was first
	}
	for f in p.files {
		path := fmt.aprintf("%s/%s", dir, f.name)
		if holds(path, f) { continue }
		if err = put(path, dir, f); err != "" && !holds(path, f) { return "", err }
		err = ""
	}
	found, listed := os.read_all_directory_by_path(dir, context.allocator)
	if listed != nil { return "", fmt.aprintf("cannot read `%s`", dir) }
	for info in found {
		ours := false
		for f in p.files { ours ||= f.name == info.name }
		if !ours { return "", fmt.aprintf("`%s/%s` does not belong there; delete it", dir, info.name) }
	}
	return dir, ""
}

@(private="file")
put :: proc(path, dir: string, f: runtime.Load_Directory_File) -> (err: string) {
	tmp := fmt.aprintf("%s.%s.tmp%d", dir, f.name, os.get_pid()) // beside it: others may be reading the directory
	if os.write_entire_file(tmp, f.data) == nil && os.rename(tmp, path) == nil { return "" }
	os.remove(tmp)
	return fmt.aprintf("cannot write `%s`", path)
}

@(private="file")
holds :: proc(path: string, f: runtime.Load_Directory_File) -> bool {
	have, missing := os.read_entire_file(path, context.allocator)
	return missing == nil && string(have) == string(f.data)
}
