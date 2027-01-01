# Safe Odin

An all-in-one compiler and package manager for a memory-safe subset of Odin, written in that subset. It compiles itself.
It builds native executables through C23: with [FTLC](https://github.com/rysana-os/ftlc) on x86-64 Linux, which needs no
external linker, and with the system's Clang or GCC everywhere else.

```
./build_odin.sh release                                    # host compiler, once
tools/bootstrap.sh                                         # Safe Odin, into safe_odin/build/odin
safe_odin/build/odin new hello && safe_odin/build/odin run hello
tools/check.sh                                             # all twelve gates
```

`ftlc` must be on `PATH` or named by `$FTLC`; `--backend=cc|clang|gcc` does without it, also as an argument of `tools/bootstrap.sh`. `odin --help` lists the commands.

## Rules

**Strict downward-only tree (E0101).** A package imports only its direct subpackages, the dependencies in its
own `odin.toml` (mounted under it), and `base:`/safe `std:`. There is no `..`, sibling, cousin or grandchild access,
no collection outside the root package, and no way out through symlinks or manifest paths. A parent wires its children
together with parameters, procedure pointers and generics, or re-exports what they offer.

**Memory safety outside `unsafe { }`.** All of these are errors, not lints:

| | |
|---|---|
| Ownership | `[dynamic]T`, `map[K]V`, `String` and `Thread`, and anything containing them, move. Use after move E0382, uninitialized E0381, no manual `free`/`delete` E0133 |
| Parameters | `in` (default) lends, `inout` lends exclusively, `sink` takes. `inout` and `sink` are repeated at the call |
| Borrows | Checked on the control-flow graph, ending at the last use: E0499, E0502, E0505, E0506, E0597 |
| Raw memory | Pointer types, `transmute`, `new`, foreign calls: E0133 |
| Threads | A spawned procedure takes only sendable values; mutable globals need `unsafe`: E0277 |
| `switch` | Exhaustive on enums and unions, unless `#partial`: E0004 |
| Constants | A declaration that depends on itself: E0391 |

At run time, bounds, nil, division, negative shifts and allocation failure panic with `panic: <what> at <file>:<line>`
and exit code 101. Signed arithmetic wraps; `INT_MIN / -1` panics; shifts by the width or more give 0 (or the sign).

**Maps.** `map[K]V` owns its table, its keys and its values. A key is an integer, rune, boolean, enum, text, or an array or struct of these.

- `v := m[k]` and `v, ok := m[k]` read, and give the zero value for a key that is not there; `k in m` tests. A value that owns memory is borrowed
  where it lies: moving it out of the map is E0507.
- `m[k] = v` and `m[k] += v` insert. `inout m[k]` and `m[k].field = v` need the key to be there, and panic otherwise.
- `delete_key(inout m, k)` returns the entry, `clear(inout m)` drops them all, `make(map[K]V, n)` makes room, and `map[K]V{k = v}` is a literal.
- `for k, v in m` visits the entries in the order they were added, `for k, inout v in m` may change the values. Until the loop ends, inserting and deleting are E0502.
- A `map[String]V` owns its keys and is searched with any `string`. A `map[string]V` borrows the text of its keys, so that text has to outlive it.

**Text.** `String` owns its bytes and is freed with its scope. `string` is a view of text somewhere else, checked like any other borrow, and passing a `String` where
a `string` is expected lends it at no cost. `clone(s)` and `String(s)` copy; a literal is copied where a `String` is expected, and nothing else is copied unasked.
`String(sink bytes)` and `strings.finish(sink b)` turn a buffer into text without copying. `append` adds to a `String`; its bytes cannot be changed in place.

Constants follow stock Odin: they are computed exactly, and rounded once, when they get a type, so `0.1 + 0.2` is `0.3`. `1e3` is an integer, `1.0e3` is not.
The end of `for i in a..<b` is evaluated before every step.

`#load("file", string)` is a constant with the text of a file, which has to lie inside the package's directory (E0101). It has no other form yet.

`x := f() or_return` leaves the procedure when the last value of `f()` is `false`, or an error that is not `nil` (of an enum: not its zero), and returns that value as its
own last result. With several results they need names, and the others are returned as they stand. What the statement had made up to there is dropped, and what
it returns is checked like in any other `return`. A `defer` runs before the results are read, here and in a plain `return`, so it can still change them; stock Odin reads them first.

**Empty and `nil`.** A slice, a dynamic array or a map equals `nil` exactly when it has no elements. Stock Odin looks at the pointer instead, so there these are empty but *not* `nil`:
`xs[1:1]`, `make([dynamic]T, 0, 8)`, and a dynamic array or a map after `clear`. Here `== nil` is true for all of them. It matters where such a value is the last result of a
call with `or_return`: an empty list of problems means success here however it was made, while stock Odin leaves the procedure if the list has a capacity. Code that is to do
the same in both compares `len` with 0, or returns `nil` itself when there is nothing to report. Unions are no different: one is `nil` when it holds no variant, so one that holds an empty slice is not.

**Order.** Arguments, and the values in a literal, are evaluated in the order they are written in, also where names put them in another order than the parameters or fields were declared in,
as in stock Odin. Moves and borrows follow: `f(a = read(x), b = consume(sink x))` is fine, and `f(b = consume(sink x), a = read(x))` is E0382.

Two rules are stricter than Odin's: names are ASCII, and two statements on one line need a `;` between them.

## C inside `unsafe`

A package binds C with `foreign import`, either a library (`"system:m"`) or C sources that lie in the package itself (`"vault.c"`).
Calls, raw pointers (`^T`, `[^]T`, `rawptr`, `cstring`) and `raw_data` need `unsafe`; a safe wrapper around them needs nothing from its callers.

- **Structs by value** go to vendored C only. The call is made through C's own declaration of the type, and the C compiler
  compares size and alignment: a mismatch is a build error. It cannot see two fields of one size trading places. A Safe Odin struct stands for the C type of the same name, or
  for the one given by `@(link_name="struct point")`.
- **Strings.** A literal is a `cstring` where one is expected. `string(p)` copies up to the zero byte.
- **Isolation.** What a package's C files define for one another is renamed, so two packages can vendor different versions of one library.
- C sources may only include files of their own package and system headers (E0101). The scan for this ignores all conditionals except `#if 0`,
  so an `#include` for another platform has to be valid too. `.incbin` and `.include` in inline assembly are errors as well.
  All this finds mistakes, not malice: C can do anything the user can once it runs, so read the C of a package before you depend on it.

## Formatting

`odin fmt [--check] [path...]` writes files, and every `.odin` file in a directory (by default this one), the one canonical way; there is nothing to configure.
With `--check` it changes nothing, lists the files that are not formatted, and exits with 1 if there are any.

- Yours: which tokens share a line, comments, and single blank lines between things. Everything else follows from the tokens and the tree,
  so how a file was spaced before has no influence, and formatting twice is formatting once.
- Its: tabs, one per open bracket or continued statement; spaces, which operators lose where they bind tighter than their surroundings (`a*b + c`, `f(x, i+1)`);
  columns for types of fields, `name = value` lines, one-line `case` bodies, constants, and comments at the end of neighbouring lines, unless their widths differ by more than 12;
  no `;` where a line break does.
- Before anything is written, the result is read again: if one token or comment is not what it was, the file stays as it is. Files are replaced in one step and keep
  their permissions, and their owner as far as the user may set it. A file with a syntax error, or with `matrix`, `bit_field` or `asm` in it, is reported and left alone.
- Links are not followed out of the project, the outermost directory with an `odin.toml`: that is an error. Hidden directories and a package's `build/` are skipped.

## Packages from a registry

A registry is a set of files below one URL, laid out as Cargo's sparse registries are. There is no default one. Which is used says, in this order,
`--registry <url>`, `$ODIN_REGISTRY`, or `[registry]` with a `url` in `odin.toml`.

| | |
|---|---|
| `odin search <words>` | names, newest versions that were not yanked, descriptions |
| `odin add <name>[@<requirement>]` | adds the newest version that will do, or `^` of the newest there is; `--name` mounts it under another name |
| `odin publish [--dry-run]` | checks the package, packs it, checks what it packed, and sends it; `build/package/` gets the archive and a list of SHA-256 sums |

```toml
[registry]
url = "https://packages.example.com/index"

[dependencies]
mathx = "1.2"                                            # Cargo's requirements: 1.2.3, ~1.2, =1.2.3, >=1.2, <3, 1.*
old   = { version = "=1.0.0", package = "mathx" }        # also `registry = "url"`
```

- **Private mounts.** A package is mounted below the one that declares it, and only that one sees it. There is no unification of versions: siblings with
  different ones each have their own, and `odin.lock` has a pin for every mount.
- **`odin.lock`** has the version, the checksum of the archive and that of the files in it. A pin stays, also when its version is yanked, until `odin update`;
  everything else skips yanked versions. With the lockfile and a warm cache, no registry is asked.
- **Checksums** are compared before an archive is opened. The index is believed because it came over TLS, so `http` is accepted for this machine only.
- **Archives** are plain `ustar` with nothing in them but files below `<name>-<version>/`. All names are looked at before the first file is written: `..`, absolute paths,
  links, devices, hidden files, names that are not ASCII, that Windows cannot have, or that differ only in upper and lower case refuse the whole archive. Its `odin.toml` has to
  have the name and the version that the index gave.
- **Which registry.** A dependency without a `registry` in a downloaded package is looked up in the one its own manifest names, else where that package came from, never in yours.
  It cannot be a git repository.
- **Publishing** needs `name` (lowercase), `version`, `description` and `license`, and no dependency on git, also in the packages inside. Hidden files, `build/` and `odin.lock` stay at home;
  links are an error. The tree rule is checked for every package in there, imported or not. The same sources make the same bytes everywhere.
- **`$ODIN_REGISTRY_TOKEN`** is sent as `Authorization`, only by `publish`, and only to a registry named by the option or the variable, since anybody can write a manifest.

The protocol: `config.json` has `dl`, a template with `{name}`, `{version}`, `{prefix}`, `{lowerprefix}` and `{sha256-checksum}` (or a URL to which `/<name>/<version>/download` is added),
and `api`. `1/<name>`, `2/<name>`, `3/<n>/<name>` and `<na>/<me>/<name>` have a line of JSON for each version: `name`, `vers`, `deps`, `cksum`, `yanked`.
`GET <api>/api/v1/packages?q=&per_page=` answers `{"packages": [{"name", "max_version", "description"}], "meta": {"total"}}`; `PUT <api>/api/v1/packages/new` takes the metadata and the
archive, each after its length in four bytes. Requests are made by `curl` (7.68 or newer), without its `.curlrc`. `tools/registry.py` is a small registry for tests.

## Standard library

`std:thread` and `std:c`, and the printing procedures of `std:fmt`, are built into the compiler. The rest is Safe Odin source in `src/library/`:

| Package | |
|---|---|
| `std:fmt` | `print`, `aprint` (returns a `String`), `sbprint` (appends to a `[dynamic]u8` or `strings.Builder`), each with `ln`, `f` and `fln`; `append_uint`, `append_int`, `hex`, `parse_float` |
| `std:strings` | `Builder`, `split`, `join`, `replace_all`, `index`, `trim`, `parse_int`, `decode_rune`, ... |
| `std:mem` | `copy`, `fill`, `compare`, `equal`, `hash` over slices |
| `std:fs` | whole files, directories, `rename`, `remove_all`, `read_link`, `absolute`, path arithmetic |
| `std:os` | `args`, `get_env`, `unset_env`, `executable_path`, `is_terminal`, `run`, `run_captured`, `run_split`, `run_on_stack`, `read_line`, `exit` |
| `std:hash` | SHA-256 |
| `std:math` | the bits of a float and back, `sqrt`, fused multiply-add: what `math` proper can be written on; `tests/upstream_compat/tier2/math` is a port of it |

The sources travel inside the compiler. They are unpacked into the cache and compared with the embedded copy before each use. The packages are the bottom of
the tree: any package may import them, and they cannot import one another. `core:x` is accepted as a spelling of `std:x`.

Printing follows Odin, with four differences: `%c` and `%v` of a rune respect a width, enum names inside other values have no quotes, invisible
characters above U+009F are not escaped, and what has no counterpart here is an E0658. Arguments are evaluated from left to right, the
place an `inout` argument names among them.

What `os.read_line` has read ahead from a pipe or a terminal is not there for a program started afterwards; a file is wound back.

What makes text returns a `String`. `strings.leak` gives up its owner, for text that is to stay until the program ends.

## Pipeline

The compiler's own source obeys the tree rule, so its directories nest the way its stages depend on each other:

```
src/                    commands; wires the three subtrees below
  pkgman/               odin.toml, odin.lock (commit or version, SHA-256), path, git and registry dependencies, publishing
    json/ semver/ tar/  what registries speak
  cache/                content-addressed store
  library/              the sources of std:, embedded
  backend/              Codegen_Backend interface, C23 emitter, FTLC and Clang/GCC drivers, runtime.h
    mir/                control-flow graph, move check, drop elaboration, borrow check
      sema/             types, generics, exhaustiveness, unsafe and thread checks, symbol names
        tree/           strict package tree, E0101
          frontend/     lexer, parser, the `in`/`inout`/`sink`/`unsafe` annotations
            syntax/     the compiler's own syntax tree: flat arrays and indices
            diag/       diagnostics
```

- **Syntax tree.** Nodes are entries of one array per file and refer to each other by `Node_Id :: distinct u32`, never by pointer. What the language does not have
  becomes an `Unsupported` node and an E0658. After a syntax error the parser goes on with the next statement.
- **Maps** keep their entries in one array in the order of insertion, next to an index of open addressing. All maps share the code that grows and probes; hashing
  and comparing keys is generated for each type.
- **Types, entities, procedures and MIR** live in flat tables as well, and are named by ids (`Type_Id`, `Inst_Id`, ..., all `distinct u32`) whose zero means none.
  What a run of the compiler knows is in structs that are handed down as `in` or `inout`. The compiler has no raw pointer, no global variable and no `unsafe` block;
  those are left to `std:fs`, `std:os`, `std:strings`, `std:fmt`, `std:math` and `std:mem`.
- **MIR** (`check --dump-mir`). Drops are explicit on every exit. Where paths disagree on whether a value was moved, the
  drop sits on the edge, so there are no run-time drop flags.
- Deferred code is lowered once for all ways out of a scope that go to the same place. Ways that do not own the same when they get there are kept apart (`mir/share.odin`),
  so nothing is ever destroyed before the deferred code that would have run first, and the checks find the same as with a copy for each way.
- **C23.** One file per program, assembled from per-package fragments; locals are zeroed, signed arithmetic goes through unsigned, reinterpretation uses `memcpy`.
  Symbols are `odin__<tree path>__<name>`, and `odin__<tree path>__<procedure>__in__<name>` for what is declared in a procedure. One of more than 500 characters, such as that of a generic type made of others, is a digest instead: `odin__<tree path>__long_h<digest>`.
  Likewise, the name of such a type in an error message, or in what `fmt.println` shows of it, has the middle left out. Vendored C in a package is compiled along; if two packages vendor the same symbol, each keeps its own.
- **Debug builds** use `ftlc -std=c23 -O0 -fsanitize=undefined -g` and panic at exit if an allocation is still live.
  **Release builds** use `ftlc -std=c23`. Generated C stays in `build/`.
- **Backends.** All of them compile the same C23 and share its cache entries. Clang and GCC build debug programs with
  AddressSanitizer and UndefinedBehaviorSanitizer (`-std=c23` or `-std=c2x`), release programs with `-O2`.
- **Lockfile.** `odin.lock` version 2 names mounts relative to the root package; version 1 is still read.
- **Cache.** Checked MIR and C23 are stored in `~/.odin/cache` (or `$ODIN_CACHE_DIR`) under a hash of the subtree's sources, its children's keys,
  the flags, the target and the compiler itself. An edit rebuilds a package and its ancestors, never its siblings. Entries do not mention
  where a package is mounted, so a dependency used in two places is compiled once and still gets two sets of symbols.
  Packages with errors are never stored.

## Gates

`tools/check.sh` lets the compiler build itself, takes the result, `odin2`, as the compiler under test, and runs:

| | |
|---|---|
| 1-4 | Fixtures: the tree rule, diagnostics, types, memory safety. Each has to fail with exactly its code, or pass; M01-M08 are compared to the letter |
| 5 | Programs built with FTLC, debug and release, with UBSan and a leak count at exit |
| 6 | The cache, the packages of `std:`, and self-hosting: no error in the compiler's source, the same C23 from every stage |
| 7 | The programs of 5 with Clang and GCC under ASan and UBSan, compared with FTLC; the compiler built by both, checking itself |
| 8 | 500 seeded mutants of all fixtures: no compiler crash, and every accepted mutant runs clean under ASan and UBSan. `--extended-fuzz` makes it 15,000 |
| 9 | `odin fmt`: idempotent on every fixture, same MIR and C23 afterwards, links, and the compiler's own source is formatted |
| 10 | The registry, against `tools/registry.py` on this machine: publish, search, add, run; yanked versions; forged archives, index files, lockfiles and caches |
| 11 | Upstream's `math`, `math/bits`, `hash`, `crypto/sha2`, `encoding/base64` and `encoding/json` as Safe Odin: the same output, to the byte, as the originals built with stock Odin; see `tests/upstream_compat` |
| 12 | Limits: code nested 130, 400 and 1,000 levels deep, on a stack of 1 MB; 1,000 statements that own memory with a `return`, `or_return` or `defer` in each, checked with less than 192 MB and run without a leak; written order against stock Odin |

1369 checks in all, one of them for root only. `tools/check_native.sh` is for machines without FTLC: it bootstraps with `--backend=cc` and runs the fixtures of 3 and 4, the programs of 5, and 9 to 12.
`tools/check_upstream.sh` runs the compiler over all of `base/`, `core/` and `vendor/`, where nothing may make it crash or hang, and counts what they use that Safe Odin
does not have: `tests/upstream_compat/REPORT.md`.
`tools/check_windows.sh` cross-compiles for Windows with MinGW and runs the results under Wine, the compiler included. `.github/workflows/safe-odin.yml` runs the first
on x86-64 Linux, and the second on arm64 Linux, macOS and Windows.

## Limits

Unsupported Odin is rejected with E0658, never ignored: `bit_set`, `matrix`, `using`, `or_break`/`or_continue`, `in` tests on anything but a map,
variadic parameters, spreading, procedure groups, `context`, default values of results, compile-time value parameters, `where` clauses, explicit struct layout, iterating over runes, `distinct` types that are
not numbers. Structs cannot declare lifetimes; a struct that holds a slice is checked as borrowing what the slice borrows.

- What a struct borrows is tracked for each of its fields, to a depth of 16 parts; a larger struct, an array and a union borrow as a whole. Two borrows
  of one array or slice are apart if their indices are different constants, their constant ranges do not meet, or they are `a[:k]` and `a[k:]` with a
  `k` that gets one value and is not set in a loop around them. Any other two indices count as the same: `f(inout a[i], inout a[j])` is E0499 even where `i != j`.
  A procedure that a struct is lent to may move what one field borrows to any other whose type fits, so after the call each of them borrows it.
- `s: string = clone(x) if c else y` is E0597: the copy is gone at the end of the statement. Give the copy a name first.
- Checking time grows faster than linearly with the number of simultaneous borrows: about 1 second and 170 MB for one procedure with 1,400 of them in a loop that is left in as many places.
  The C compiler takes longer: GCC up to 15 seconds and 2 GB for a debug build of a procedure with 1,000 calls that own memory, and more if each makes several such values.
- Deferred code that has to be copied for different ways out may take up to 524,288 basic blocks in a procedure, beyond that it is an E0658. With `defer` inside of
  `defer` every level can double it, if `break` and `continue` both pass there, say: 15 levels of that are accepted. Without, it takes hundreds of ways out that each
  give something else away, times hundreds of branches in deferred code.
- Generic procedures and types may lead to one another 100 times. One package may have 50,000 instantiations of them, and what comes with them may amount to 3,000,000 expressions, where a type or a declaration counts as three. Beyond that it is an E0275.
- Code nests at most 400 levels deep, where a call in an argument, an operator, a block and one name for another are a level each, and 1,000 before types are looked at. The compiler reserves a stack
  of its own for that, 256 MB of addresses, so what the system gives to a program does not matter.
- One value takes at most 4 GiB, one in a map at most 16 MiB. Packages nest at most 256 deep, and one tree has at most 2,000, where one that is mounted twice counts twice.
- Of more than 1,000 errors only the first 1,000 are shown unless there is `--all-errors`, and of a line longer than 1,000 bytes only the part around the error.
- Several builds of one program at the same time are safe on Linux. On macOS and Windows they may meet in the executable. `build/` must not be a link.
- Stack overflow ends in the operating system's signal, not a panic message.
- **Platforms.** All gates run on x86-64 Linux. On arm64 Linux, macOS and Windows it is those of `tools/check_native.sh`, without the sanitizers' parity runs and the fuzzer.
  On Windows it takes MinGW's GCC or Clang for the generated C, not MSVC, and `std:os` refuses to run batch files.
- FTLC 0.5.9 has one fixed target per binary, so there is no cross-compilation option.
- FTLC reports undefined behaviour on standard error but keeps exit code 0, so the gates search for `runtime error`.
- FTLC does not bind `__asm__` labels to libc symbols, so foreign calls go through generated files, `<package>.foreign.c` and one for each vendored source.

## Self-hosting

`tools/bootstrap.sh` does these steps and compares the C23 of the stages. By hand:

```
# Stage 0: the source, written as stock Odin, compiled by a stock `odin`
./odin build tools/bootstrap -out:translate
./translate safe_odin/src stage0 tools/bootstrap
./odin build stage0/src -collection:safe=stage0/std -out:odin0
./odin0 check --no-cache safe_odin                                      # 0 errors

# Stage 1: built by odin0            Stage 2: built by odin1
./odin0 build --no-cache --release -o odin1 safe_odin && cp -R safe_odin/build/release c1
./odin1 build --no-cache --release -o odin2 safe_odin && cp -R safe_odin/build/release c2
./odin2 build --no-cache --release -o odin3 safe_odin && cp -R safe_odin/build/release c3
diff -r c1 c2 && diff -r c2 c3 && cmp odin2 odin3                       # the fixed point
```

`c1`, `c2` and `c3` are what `odin0`, `odin1` and `odin2` emit for the compiler. The gates allow no difference between them and no error in the source.

`tools/bootstrap` turns `inout x: T` into `x: ^T` and `inout e` into `&e`, leaves `in`, `sink` and `unsafe` out, and replaces `std:fmt`. It checks nothing, and what it builds
frees nothing, so `odin0` takes 1.2 GB and 4.9 seconds to check the compiler. `odin2` takes 150 MB and 1.4 seconds. The source has to stay within what `tools/bootstrap` can translate.

Errors that the compiler found in its own source, on the way here:

| | Errors |
|---|---|
| First version | 5,068 |
| Before the flat syntax tree, with the C interface and the other backends added | 5,697 |
| After it | 5,154 |
| With `std:` | 5,319 |
| With statements as values that name each other by syntax node | 5,239 |
| With `map` and `String`, which uncover what an E0658 for every map had hidden | 5,672 |
| With the parser, diagnostics, package manager and cache in Safe Odin | 5,203 |
| With types, HIR, MIR and the backends in flat tables, and no globals | 0 |
