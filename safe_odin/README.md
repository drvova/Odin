# Safe Odin

An all-in-one compiler and package manager for a memory-safe subset of Odin, written in Odin.
It builds native executables through C23: with [FTLC](https://github.com/rysana-os/ftlc) on x86-64 Linux, which needs no
external linker, and with the system's Clang or GCC everywhere else.

```
./build_odin.sh release                                    # host compiler, once
./odin build safe_odin/src -out:safe_odin/build/odin       # Safe Odin
safe_odin/build/odin new hello && safe_odin/build/odin run hello
tools/check.sh                                             # all eight gates; `tools/check.sh 4` for one
```

`ftlc` must be on `PATH` or named by `$FTLC`; `--backend=cc|clang|gcc` does without it. `odin --help` lists the commands.

## Rules

**Strict downward-only tree (E0101).** A package imports only its direct subpackages, the dependencies in its
own `odin.toml` (mounted under it), and `base:`/safe `std:`. There is no `..`, sibling, cousin or grandchild access,
no collection outside the root package, and no way out through symlinks or manifest paths. A parent wires its children
together with parameters, procedure pointers and generics, or re-exports what they offer.

**Memory safety outside `unsafe { }`.** All of these are errors, not lints:

| | |
|---|---|
| Ownership | `[dynamic]T` and `Thread`, and anything containing them, move. Use after move E0382, uninitialized E0381, no manual `free`/`delete` E0133 |
| Parameters | `in` (default) lends, `inout` lends exclusively, `sink` takes. `inout` and `sink` are repeated at the call |
| Borrows | Checked on the control-flow graph, ending at the last use: E0499, E0502, E0505, E0506, E0597 |
| Raw memory | Pointer types, `transmute`, `new`, foreign calls: E0133 |
| Threads | A spawned procedure takes only sendable values; mutable globals need `unsafe`: E0277 |
| `switch` | Exhaustive on enums and unions, unless `#partial`: E0004 |
| Constants | A declaration that depends on itself: E0391 |

At run time, bounds, nil, division, negative shifts and allocation failure panic with `panic: <what> at <file>:<line>`
and exit code 101. Signed arithmetic wraps; `INT_MIN / -1` panics; shifts by the width or more give 0 (or the sign).

## C inside `unsafe`

A package binds C with `foreign import`, either a library (`"system:m"`) or C sources that lie in the package itself (`"vault.c"`).
Calls, raw pointers (`^T`, `[^]T`, `rawptr`, `cstring`) and `raw_data` need `unsafe`; a safe wrapper around them needs nothing from its callers.

- **Structs by value** go to vendored C only. The call is made through C's own declaration of the type, and the C compiler
  compares size and alignment: a mismatch is a build error. It cannot see two fields of one size trading places. A Safe Odin struct stands for the C type of the same name, or
  for the one given by `@(link_name="struct point")`.
- **Strings.** A literal is a `cstring` where one is expected. `string(p)` copies up to the zero byte.
- **Isolation.** What a package's C files define for one another is renamed, so two packages can vendor different versions of one library.
- C sources may only include files of their own package and system headers (E0101). The scan for this ignores all conditionals except `#if 0`,
  so an `#include` for another platform has to be valid too.

## Standard library

`std:thread` and `std:c`, and the printing procedures of `std:fmt`, are built into the compiler. The rest is Safe Odin source in `src/library/`:

| Package | |
|---|---|
| `std:fmt` | `print`, `aprint` (returns a string), `sbprint` (appends to a `[dynamic]u8` or `strings.Builder`), each with `ln`, `f` and `fln`; `append_uint`, `append_int`, `hex`, `parse_float` |
| `std:strings` | `Builder`, `split`, `join`, `replace_all`, `index`, `trim`, `parse_int`, `decode_rune`, ... |
| `std:mem` | `copy`, `fill`, `compare`, `equal`, `hash` over slices |
| `std:fs` | whole files, directories, `rename`, `absolute`, path arithmetic |
| `std:os` | `args`, `get_env`, `run`, `run_captured`, `read_line`, `exit` |

The sources travel inside the compiler. They are unpacked into the cache and compared with the embedded copy before each use. The packages are the bottom of
the tree: any package may import them, and they cannot import one another. `core:x` is accepted as a spelling of `std:x`.

Printing follows Odin, with four differences: `%c` and `%v` of a rune respect a width, enum names inside other values have no quotes, invisible
characters above U+009F are not escaped, and what has no counterpart here is an E0658. Arguments are evaluated from left to right, the
place an `inout` argument names among them.

What `os.read_line` has read ahead from a pipe or a terminal is not there for a program started afterwards; a file is wound back.

A `string` is a plain value without an owner, so text made at run time stays until the program ends. Use a `Builder` for what is temporary.

## Pipeline

The compiler's own source obeys the tree rule, so its directories nest the way its stages depend on each other:

```
src/                    commands; wires the three subtrees below
  pkgman/               odin.toml, odin.lock (commit + SHA-256), git and path dependencies
  cache/                content-addressed store
  library/              the sources of std:, embedded
  backend/              Codegen_Backend interface, C23 emitter, FTLC and Clang/GCC drivers, runtime.h
    mir/                control-flow graph, move check, drop elaboration, borrow check
      sema/             types, generics, exhaustiveness, unsafe and thread checks, symbol names
        tree/           strict package tree, E0101
          frontend/     core:odin/parser plus the `in`/`inout`/`sink`/`unsafe` annotations
            syntax/     the compiler's own syntax tree: flat arrays and indices
            diag/       diagnostics
```

- **Syntax tree.** Nodes are entries of one array per file and refer to each other by `Node_Id :: distinct u32`, never by pointer. `frontend/ingest.odin`
  is the only file that knows `core:odin/ast`; what it cannot translate becomes an `Unsupported` node and an E0658.
- **MIR** (`check --dump-mir`). Drops are explicit on every exit. Where paths disagree on whether a value was moved, the
  drop sits on the edge, so there are no run-time drop flags.
- **C23.** One file per program, assembled from per-package fragments; locals are zeroed, signed arithmetic goes through unsigned, reinterpretation uses `memcpy`.
  Symbols are `odin__<tree path>__<name>`. Vendored C in a package is compiled along; if two packages vendor the same symbol, each keeps its own.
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

`tools/check.sh` builds the compiler and runs, side by side:

| | |
|---|---|
| 1-4 | Fixtures: the tree rule, diagnostics, types, memory safety. Each has to fail with exactly its code, or pass; M01-M08 are compared to the letter |
| 5 | Programs built with FTLC, debug and release, with UBSan and a leak count at exit |
| 6 | The cache, the packages of `std:`, and the self-host ratchet |
| 7 | The programs of 5 with Clang and GCC under ASan and UBSan, compared with FTLC |
| 8 | 500 seeded mutants of all fixtures: no compiler crash, and every accepted mutant runs clean under ASan and UBSan. `--extended-fuzz` makes it 15,000 |

## Limits

Unsupported Odin is rejected with E0658, never ignored: `map`, `bit_set`, `matrix`, `using`, `or_return`/`or_break`/`or_continue`, `in` tests,
variadic parameters, spreading, procedure groups, `context`, default values of results, compile-time value parameters, `where` clauses, explicit struct layout, iterating over runes, `distinct` types that are
not numbers. Structs cannot declare lifetimes; a struct that holds a slice is checked as borrowing what the slice borrows.

- The borrow checker rejects some correct programs. The result of a procedure given a `[][]T` counts as borrowing the outer slice too, as does what
  `append` stores of a slice; a slice literal with owned elements cannot be one arm of a conditional that is given a name.
- Checking time grows faster than linearly with the number of simultaneous borrows: about 15 seconds for one procedure with 1,400 of them.
- Stack overflow ends in the operating system's signal, not a panic message.
- **Platforms.** Everything is tested on x86-64 Linux. Generated programs were also run as arm64 Linux binaries under QEMU. For Windows they were only
  compiled and linked with MinGW, and the compiler was only type-checked for macOS, Windows and arm64. `std:os` cannot run programs on Windows yet, and `std:fs`
  takes paths there in the system's code page.
- FTLC 0.5.9 has one fixed target per binary, so there is no cross-compilation option.
- FTLC reports undefined behaviour on standard error but keeps exit code 0, so the gates search for `runtime error`.
- FTLC does not bind `__asm__` labels to libc symbols, so foreign calls go through generated files, `<package>.foreign.c` and one for each vendored source.

## Towards self-hosting

The compiler is not self-hosting: a stock `odin` builds it. `safe_odin/build/odin check safe_odin` accepts its package tree and then reports
5,239 errors. `tools/selfhost.txt` records that number by category, and gate 6 fails if it rises or if a package was left out;
`UPDATE_SELFHOST=1 tools/check.sh 6` records a lower number, never a higher one.

| | Errors |
|---|---|
| First version | 5,068 |
| Before the flat syntax tree, with the C interface and the other backends added | 5,697 |
| After it | 5,154 |
| With `std:` | 5,319 |
| With statements as values that name each other by syntax node | 5,239 |

`std:` made it go up because more of the compiler is now checked, not less: names in `std:fmt` and `std:strings` that did not exist hid the errors in
the arguments of about 670 calls. Undeclared names fell from 813 to 128 in that step.

What is left, largest first:

1. **Raw pointers** (E0133, about 3,300, and most of the 1,000 E0282, which follow from them). The syntax tree and statements are free of them; types, entities, HIR, MIR and the checker's
   context are still pointers. *Next wave:* the same treatment, first for `Type` and `Expr`, then `Entity`, `Local` and `Ctx`, in tables that one `Checker` owns.
2. **Modes.** Procedures that change what they are given take `^T`, because the stock compiler has no `inout`. The sources need a form that both compilers
   accept, or one bootstrap build from a tagged version; from then on the compiler can be written in the language it compiles.
3. **Globals** (E0277, about 200): built-in types and caches are filled in at start. They move into the `Checker` too.
4. **Language** (E0658, about 140): `map` first, then `context`, spreading, `or_return`, `in` tests and variadic parameters; `i128`, which holds constants.
5. **Library:** a parser of our own in place of `core:odin/parser`, SHA-256, sorting. The compiler's calls to `core:os` move to `std:fs`.

