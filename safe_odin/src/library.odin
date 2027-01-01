package main

import "backend"
import "cache"
import "pkgman"
import "std:fmt"
import "std:fs"
import "std:os"
import "std:strings"

// The part of `std:` that is written in Safe Odin, and in small C files behind it. The sources
// travel inside the compiler; whoever imports one gets it unpacked next to the fetched packages.
Library_File :: struct { name, text: string }

// The files of `std:<name>`, sorted by name. There are none if it is not one of these.
library_files :: proc(name: string) -> [dynamic]Library_File {
	files: [dynamic]Library_File
	switch name {
	case "fmt":
		append(inout files, Library_File{"fmt.odin", #load("library/fmt/fmt.odin", string)})
	case "fs":
		append(inout files, Library_File{"fs.c", #load("library/fs/fs.c", string)})
		append(inout files, Library_File{"fs.odin", #load("library/fs/fs.odin", string)})
	case "hash":
		append(inout files, Library_File{"hash.odin", #load("library/hash/hash.odin", string)})
	case "math":
		append(inout files, Library_File{"math.odin", #load("library/math/math.odin", string)})
	case "mem":
		append(inout files, Library_File{"mem.odin", #load("library/mem/mem.odin", string)})
	case "os":
		append(inout files, Library_File{"os.c", #load("library/os/os.c", string)})
		append(inout files, Library_File{"os.odin", #load("library/os/os.odin", string)})
		append(inout files, Library_File{"stack.odin", #load("library/os/stack.odin", string)})
	case "strings":
		append(inout files, Library_File{"strings.odin", #load("library/strings/strings.odin", string)})
	}
	return files
}

adapt_library :: proc(inout p: Packages, name: string) -> backend.Library_Source {
	files := library_files(name)
	if len(files) == 0 { return backend.Library_Source{} }
	dir, err := unpack(name, files[:])
	return backend.Library_Source{dir = strings.leak(sink dir), known = true, err = strings.leak(sink err)}
}

// The directory is named after what belongs in it, so different compilers do not get in each
// other's way. Whatever else is found there did not come from this compiler, and is not compiled.
unpack :: proc(name: string, files: []Library_File) -> (dir: String, err: String) {
	all: strings.Builder
	strings.write_string(inout all, "layout 2\n")
	for f in files { fmt.sbprintf(inout all, "%s %d\n%s\n", f.name, len(f.text), f.text) }
	digest := cache.digest(strings.to_string(all))
	std := fmt.aprintf("%s/std", pkgman.cache_root())
	home := fmt.aprintf("%s/%s-%s", std, name, digest[:16])
	// It appears in one step, so that no other compiler ever sees a part of it.
	if !fs.exists(home) {
		shared := fs.make_directory_all(std)
		if shared != .None && shared != .Exists { return String{}, fmt.aprintf("cannot create `%s`", std) }
		// Processes in different containers can have one number, so a name is taken only by making it.
		staged: String
		for i := 0;; i += 1 {
			staged = fmt.aprintf("%s.tmp%d.%d", home, os.get_pid(), i)
			made := fs.make_directory(staged)
			if made == .None { break }
			if made != .Exists || i == 1000 { return String{}, fmt.aprintf("cannot create `%s`", staged) }
		}
		for f in files {
			failed := put(fmt.aprintf("%s/%s", staged, f.name), staged, f)
			if failed != "" { return String{}, failed }
		}
		if fs.rename(staged, home) != .None { fs.remove_all(staged) } // another one was first
	}
	for f in files {
		path := fmt.aprintf("%s/%s", home, f.name)
		if holds(path, f) { continue }
		failed := put(path, home, f)
		if failed != "" && !holds(path, f) { return String{}, failed }
	}
	found, unread := fs.read_directory(home)
	if unread != .None { return String{}, fmt.aprintf("cannot read `%s`", home) }
	for entry in found {
		ours := false
		for f in files { ours ||= f.name == entry.name }
		if !ours { return String{}, fmt.aprintf("`%s/%s` does not belong there; delete it", home, entry.name) }
	}
	return home, String{}
}

// Returns what went wrong, "" if nothing did.
@(private="file")
put :: proc(path, dir: string, f: Library_File) -> String {
	tmp := fmt.aprintf("%s.%s.tmp%d", dir, f.name, os.get_pid()) // beside it: others may be reading the directory
	if fs.write_text(tmp, f.text) == .None && fs.rename(tmp, path) == .None { return String{} }
	fs.remove(tmp)
	return fmt.aprintf("cannot write `%s`", path)
}

@(private="file")
holds :: proc(path: string, f: Library_File) -> bool {
	have, missing := fs.read_text(path)
	return missing == .None && have == f.text
}
