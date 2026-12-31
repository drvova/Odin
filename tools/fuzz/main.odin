// Mutation fuzzer for the Safe Odin compiler.
//
// Takes the programs of the test suite, breaks each in a small random way, and holds the compiler to
// its two promises: it never crashes, and whatever it accepts runs without a memory error or
// undefined behaviour. The n-th mutant of a seed is the same on every machine and every run.
package main

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"

COMPILER_LIMIT :: 60 * time.Second
PROGRAM_LIMIT  :: 5 * time.Second

Outcome :: enum { Rejected, Clean, Panicked, Endless, No_Main, Unsafe, Bad }

Fuzzer :: struct {
	odin, cc, work: string,
	seed:           u64,
	safe:           []string, // programs without `unsafe`: every accepted mutant is run
	raw:            []string, // programs with it, or that touch files: may do anything at run time, so they only try the compiler
	trees:          []Tree,   // of several packages: they only try the compiler
	lines:          []string, // of all safe programs, to splice in
	first, count:   int,
	next:           int,
	counts:         [Outcome]int,
	mutex:          sync.Mutex,
}

Source :: struct { path, text: string }
Tree :: struct { files: []Source } // by their paths inside of the root package

main :: proc() {
	f := Fuzzer{odin = "safe_odin/build/odin", cc = "cc", work = "safe_odin/build/fuzz", seed = 1, count = 500}
	jobs := os.get_processor_core_count()
	corpus: [dynamic]string
	for arg in os.args[1:] {
		eq := strings.index_byte(arg, '=')
		if !strings.has_prefix(arg, "--") || eq < 0 { append(&corpus, arg); continue }
		value := arg[eq+1:]
		number, is_number := strconv.parse_int(value)
		switch arg[:eq] {
		case "--odin": f.odin = value
		case "--cc":   f.cc = value
		case "--work": f.work = value
		case "--seed":  f.seed = u64(number)
		case "--count": f.count = number
		case "--only":  f.first, f.count = number, 1
		case "--jobs":  jobs = number
		case:
			fmt.eprintfln("fuzz: unknown option `%s`", arg)
			os.exit(2)
		}
		if !is_number && (arg[:eq] == "--seed" || arg[:eq] == "--count" || arg[:eq] == "--only" || arg[:eq] == "--jobs") {
			fmt.eprintfln("fuzz: `%s` needs a number", arg)
			os.exit(2)
		}
	}
	read_corpus(&f, corpus[:])
	// An allocation that fails is the program's to handle, which it does by panicking.
	_ = os.set_env("ASAN_OPTIONS", "allocator_may_return_null=1:hard_rss_limit_mb=1000")
	if len(f.safe) == 0 || len(f.raw) == 0 || len(f.trees) == 0 {
		fmt.eprintln("fuzz: found no programs to start from")
		os.exit(2)
	}
	if err := os.make_directory_all(f.work); err != nil && err != .Exist {
		fmt.eprintfln("fuzz: cannot create `%s`", f.work)
		os.exit(2)
	}
	threads: [dynamic]^thread.Thread
	for _ in 0..<max(jobs, 1) { append(&threads, thread.create_and_start_with_poly_data(&f, work)) }
	for t in threads { thread.join(t) }
	c := f.counts
	fmt.printfln("%d mutants of %d programs (seed %d): %d rejected; %d accepted (%d ran to the end, %d panicked, %d were stopped, %d had no main); %d accepted with unsafe code, not run; %d bad",
		f.count, len(f.safe)+len(f.raw)+len(f.trees), f.seed, c[.Rejected], c[.Clean]+c[.Panicked]+c[.Endless]+c[.No_Main]+c[.Bad], c[.Clean], c[.Panicked], c[.Endless], c[.No_Main], c[.Unsafe], c[.Bad])
	os.exit(1 if c[.Bad] > 0 else 0)
}

// Every program that is a single file on its own, and every package with others inside of it.
read_corpus :: proc(f: ^Fuzzer, dirs: []string) {
	files: [dynamic]string
	trees: [dynamic]Tree
	collect_tree :: proc(sources: ^[dynamic]Source, root, dir: string) {
		infos, err := os.read_all_directory_by_path(dir, context.allocator)
		if err != nil { return }
		for info in infos {
			path := strings.concatenate({dir, "/", info.name})
			#partial switch info.type {
			case .Directory: if info.name != "build" { collect_tree(sources, root, path) }
			case .Regular:
				if !strings.has_suffix(path, ".odin") { continue }
				if data, read_err := os.read_entire_file(path, context.allocator); read_err == nil { append(sources, Source{path[len(root)+1:], string(data)}) }
			}
		}
	}
	collect :: proc(files: ^[dynamic]string, dir: string) {
		infos, err := os.read_all_directory_by_path(dir, context.allocator)
		if err != nil { return }
		for info in infos {
			path := strings.concatenate({dir, "/", info.name})
			if info.type == .Directory { collect(files, path) } else if info.name == "main.odin" { append(files, path) }
		}
	}
	for dir in dirs { collect(&files, dir) }
	slice.sort(files[:])
	safe, raw, lines: [dynamic]string
	for path in files {
		data, err := os.read_entire_file(path, context.allocator)
		if err != nil { continue }
		text := string(data)
		alone := true
		for line in strings.split_lines(text) {
			if strings.has_prefix(line, "import \"") && !strings.contains(line, "\"std:") && !strings.contains(line, "\"core:") { alone = false }
		}
		if !alone {
			root := path[:strings.last_index_byte(path, '/')]
			sources: [dynamic]Source
			collect_tree(&sources, root, root)
			slice.sort_by(sources[:], proc(a, b: Source) -> bool { return a.path < b.path })
			if len(sources) > 1 { append(&trees, Tree{sources[:]}) }
			continue
		}
		// A mutant that removes files or starts programs is as little fit to be run.
		outside := strings.contains(text, "\"std:fs\"") || strings.contains(text, "os.run")
		if strings.contains(text, "unsafe") || strings.contains(text, "foreign") || outside { append(&raw, text); continue }
		append(&safe, text)
		for line in strings.split_lines(text) { if strings.has_prefix(line, "\t") { append(&lines, line) } }
	}
	f.safe, f.raw, f.trees, f.lines = safe[:], raw[:], trees[:], lines[:]
}

work :: proc(f: ^Fuzzer) {
	for {
		n := f.first + sync.atomic_add(&f.next, 1)
		if n >= f.first + f.count { return }
		outcome, why, text := try(f, n)
		sync.lock(&f.mutex)
		f.counts[outcome] += 1
		if outcome == .Bad {
			fmt.printfln("mutant %d of seed %d: %s\n%s\n--- program (%s/%d)\n%s\n---", n, f.seed, headline(why), why, f.work, n, text)
		}
		sync.unlock(&f.mutex)
		free_all(context.temp_allocator)
	}
}

headline :: proc(why: string) -> string {
	if strings.contains(why, "Sanitizer") || strings.contains(why, "runtime error") { return "an accepted program misbehaves" }
	return "the compiler fails"
}

try :: proc(f: ^Fuzzer, n: int) -> (outcome: Outcome, why, text: string) {
	r := Random{f.seed*0x9e3779b97f4a7c15 + u64(n)}
	is_tree := n % 20 == 19 // one in twenty
	is_raw := n % 10 == 9   // two in twenty, with those
	tree: Tree
	name := "main.odin"
	if is_tree {
		tree = pick(&r, f.trees)
		chosen := pick(&r, tree.files)
		text, name = mutate(&r, chosen.text, f.lines), chosen.path
	} else {
		text = mutate(&r, pick(&r, f.raw if is_raw else f.safe), f.lines)
	}
	dir := fmt.aprintf("%s/%d", f.work, n)
	if err := os.make_directory_all(dir); err != nil && err != .Exist { return .Bad, "cannot create a directory", text }
	program, log := fmt.aprintf("%s/program", dir), fmt.aprintf("%s/log", dir)
	for file in tree.files {
		path := fmt.aprintf("%s/%s", dir, file.path)
		_ = os.make_directory_all(path[:strings.last_index_byte(path, '/')])
		if os.write_entire_file(path, file.text) != nil { return .Bad, "cannot write the program", text }
	}
	source := fmt.aprintf("%s/%s", dir, name)
	defer if outcome != .Bad { os.remove_all(dir) }
	if os.write_entire_file(source, text) != nil || os.write_entire_file(fmt.aprintf("%s/odin.toml", dir), "[package]\nname = \"mutant\"\n") != nil {
		return .Bad, "cannot write the program", text
	}

	command := []string{f.odin, "check" if is_raw else "build", "--no-cache", fmt.aprintf("--backend=%s", f.cc), "-o", program, dir}
	code, finished := execute(command, log, COMPILER_LIMIT)
	said := read(log)
	switch {
	case !finished: return .Bad, "the compiler does not come to an end", text
	case code == 0:
	case code == 1 && strings.contains(said, "has no `main"): return .No_Main, "", text
	case code == 1 && strings.contains(said, "error[E") && !strings.contains(said, "internal error"): return .Rejected, "", text
	case: return .Bad, fmt.aprintf("exit code %d\n%s", code, said), text
	}
	if is_raw { return .Unsafe, "", text }

	code, finished = execute({program}, log, PROGRAM_LIMIT)
	said = read(log)
	switch {
	// Endless recursion and endless allocation are not memory errors, only the end of the memory.
	case strings.contains(said, "AddressSanitizer: stack-overflow"), strings.contains(said, "rss limit exhausted"): return .Endless, "", text
	case strings.contains(said, "Sanitizer") && strings.contains(said, "ERROR: "), strings.contains(said, "runtime error"), strings.contains(said, "still live"): return .Bad, said, text
	case !finished: return .Endless, "", text
	case code == 0: return .Clean, "", text
	case code == 101: return .Panicked, "", text
	}
	return .Bad, fmt.aprintf("the program ended with exit code %d\n%s", code, said), text
}

// Runs a command with its errors going to `log` and its output nowhere.
execute :: proc(command: []string, log: string, limit: time.Duration) -> (code: int, finished: bool) {
	out, err := os.open(log, {.Write, .Create, .Trunc})
	if err != nil { return -1, true }
	defer os.close(out)
	process, start_err := os.process_start({command = command, stderr = out})
	if start_err != nil { return -1, true }
	state, wait_err := os.process_wait(process, limit)
	if wait_err != nil || !state.exited {
		_ = os.process_kill(process)
		_, _ = os.process_wait(process)
		return -1, false
	}
	return state.exit_code, true
}

read :: proc(path: string) -> string {
	file, err := os.open(path)
	if err != nil { return "" }
	defer os.close(file)
	buffer := make([]byte, 16 << 10) // the start says it all
	n, _ := os.read(file, buffer)
	return string(buffer[:max(n, 0)])
}

// SplitMix64: small, and the same forever.
Random :: struct { state: u64 }

next :: proc(r: ^Random) -> u64 {
	r.state += 0x9e3779b97f4a7c15
	z := r.state
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

below :: proc(r: ^Random, n: int) -> int { return int(next(r) % u64(n)) }
pick  :: proc(r: ^Random, list: []$T) -> T { return list[below(r, len(list))] }

NUMBERS := []string{"0", "1", "2", "-1", "3", "7", "8", "63", "64", "127", "128", "255", "256", "2147483647", "2147483648", "9223372036854775807", "-9223372036854775808", "0.5"}

mutate :: proc(r: ^Random, program: string, donors: []string) -> string {
	text := program
	for _ in 0..<pick(r, []int{1, 1, 1, 2, 3}) {
		switch below(r, 5) {
		case 0, 1: text = mutate_lines(r, text, donors)
		case 2, 3: text = mutate_tokens(r, text)
		case 4:    text = mutate_owners(r, text)
		}
	}
	return text
}

// Statements that make, move, lend, change and destroy maps and strings. `@` is any word of the program.
OWNERS := []string{
	"delete_key(inout @, @)", "@[@] = @", "@[clone(@)] = @", "@[@] += 1", "clear(inout @)", "@ = clone(@)", "_ = clone(@)",
	"for k, v in @ { @[k] = v }", "for k, inout v in @ { v = @[k] }", "for k in @ { delete_key(inout @, k) }", "for k, v in @ { fmt.println(k, v, @) }",
	"if v, ok := @[@]; ok { @ = v }", "assert(@ in @)", "lent := @[@]; @ = lent", "lent := @[:]; append(inout @, @); fmt.println(lent)",
	"lent: string = @; @ = clone(lent); fmt.println(lent)", "{ inner := fmt.aprint(@); @ = inner }", "{ inner := clone(@); @ = inner[:] }",
	"append(inout @, '!')", "bytes := ([dynamic]u8)(sink @); @ = String(sink bytes)", "@[@] = @[@]", "@ = {}", "@ = nil",
	"owned: map[String]String; owned[clone(\"k\")] = fmt.aprint(@); fmt.println(owned)", "lent: map[string]int; lent[@] = @; fmt.println(lent)",
	"owned := map[int][dynamic]int{1 = nil}; append(inout owned[1], @); @ = owned[1][0]", "return @",
}
// Types that stand for one another now and then.
TYPES := [][2]string{{"string", "String"}, {"String", "string"}, {"[dynamic]", "map[int]"}, {"[dynamic]", "map[String]"}, {"[]", "map[string]"}, {"map[string]", "map[String]"}, {"map[int]", "[dynamic]"}, {"map[String]", "map[string]"}}

mutate_owners :: proc(r: ^Random, text: string) -> string {
	if below(r, 3) == 0 {
		swap := pick(r, TYPES)
		n := strings.count(text, swap[0])
		if n == 0 { return text }
		at, from := below(r, n), 0
		for _ in 0..<at { from += strings.index(text[from:], swap[0]) + len(swap[0]) }
		from += strings.index(text[from:], swap[0])
		return strings.concatenate({text[:from], swap[1], text[from+len(swap[0]):]})
	}
	words: [dynamic]string
	for t in split_tokens(text) { if is_word(t[0]) && (t[0] < '0' || t[0] > '9') { append(&words, t) } }
	lines := strings.split_lines(text)
	inside: [dynamic]int
	for line, i in lines { if strings.has_prefix(line, "\t") { append(&inside, i) } }
	if len(words) == 0 || len(inside) == 0 { return text }
	b := strings.builder_make()
	i := pick(r, inside[:])
	strings.write_string(&b, lines[i])
	strings.write_string(&b, "\n\t")
	// Words close by are more likely to be in scope.
	near: [dynamic]string
	for line in lines[max(i-6, 0):min(i+7, len(lines))] {
		for t in split_tokens(line) { if len(t) > 0 && is_word(t[0]) && (t[0] < '0' || t[0] > '9') { append(&near, t) } }
	}
	for c in pick(r, OWNERS) {
		if c != '@' { strings.write_rune(&b, c); continue }
		strings.write_string(&b, pick(r, near[:] if len(near) > 0 && below(r, 4) > 0 else words[:]))
	}
	lines[i] = strings.to_string(b)
	return strings.join(lines, "\n")
}

// Statements mostly stand on lines of their own, so moving those around keeps many programs valid.
mutate_lines :: proc(r: ^Random, text: string, donors: []string) -> string {
	lines := strings.split_lines(text)
	inside: [dynamic]int
	for line, i in lines { if strings.has_prefix(line, "\t") { append(&inside, i) } }
	if len(inside) == 0 { return text }
	i, j := pick(r, inside[:]), pick(r, inside[:])
	switch below(r, 5) {
	case 0: lines[i] = ""
	case 1: lines[i] = strings.concatenate({lines[i], "\n", lines[i]})
	case 2: lines[i], lines[j] = lines[j], lines[i]
	case 3: lines[i] = strings.concatenate({lines[i], "\n", lines[j]})
	case 4: lines[i] = strings.concatenate({lines[i], "\n", pick(r, donors)})
	}
	return strings.join(lines, "\n")
}

mutate_tokens :: proc(r: ^Random, text: string) -> string {
	tokens := split_tokens(text)
	solid, words, numbers: [dynamic]int
	for t, i in tokens {
		c := t[0]
		if c == ' ' || c == '\t' || c == '\n' || c == '\r' || strings.has_prefix(t, "//") { continue }
		append(&solid, i)
		if c >= '0' && c <= '9' { append(&numbers, i) } else if is_word(c) { append(&words, i) }
	}
	if len(solid) == 0 { return text }
	i, j := pick(r, solid[:]), pick(r, solid[:])
	switch roll := below(r, 10); {
	case roll < 2: tokens[i] = ""
	case roll < 3: tokens[i] = strings.concatenate({tokens[i], " ", tokens[i]})
	case roll < 4: tokens[i] = tokens[j]
	case roll < 5: tokens[i], tokens[j] = tokens[j], tokens[i]
	case roll < 8: if len(words) > 0 { tokens[pick(r, words[:])] = tokens[pick(r, words[:])] }
	case: if len(numbers) > 0 { tokens[pick(r, numbers[:])] = pick(r, NUMBERS) }
	}
	return strings.concatenate(tokens)
}

is_word :: proc(c: byte) -> bool {
	return c == '_' || c >= '0' && c <= '9' || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= 0x80
}

// Words, strings, comments, runs of blanks, and single characters.
split_tokens :: proc(text: string) -> []string {
	out: [dynamic]string
	for i := 0; i < len(text); {
		start := i
		c := text[i]
		i += 1
		switch {
		case is_word(c): for i < len(text) && is_word(text[i]) { i += 1 }
		case c == '"':
			for i < len(text) && text[i] != '"' && text[i] != '\n' { i += 2 if text[i] == '\\' else 1 }
			i = min(i+1, len(text))
		case c == '/' && i < len(text) && text[i] == '/': for i < len(text) && text[i] != '\n' { i += 1 }
		case c == ' ' || c == '\t' || c == '\n' || c == '\r': for i < len(text) && (text[i] == ' ' || text[i] == '\t' || text[i] == '\n' || text[i] == '\r') { i += 1 }
		}
		append(&out, text[start:i])
	}
	return out[:]
}
