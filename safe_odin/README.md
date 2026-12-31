# Safe Odin

An all-in-one compiler and package manager for a memory-safe subset of Odin, written in Odin.
It builds native executables through C23 and [FTLC](https://github.com/rysana-os/ftlc), with no external linker.

```
./build_odin.sh release                                    # host compiler, once
./odin build safe_odin/src -out:safe_odin/build/odin       # Safe Odin
safe_odin/build/odin new hello && safe_odin/build/odin run hello
tools/check.sh                                             # all six phase gates; `tools/check.sh 4` for one
```

`ftlc` must be on `PATH` or named by `$FTLC`. `odin --help` lists the commands.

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

At run time, bounds, nil, division, negative shifts and allocation failure panic with `panic: <what> at <file>:<line>`
and exit code 101. Signed arithmetic wraps; `INT_MIN / -1` panics; shifts by the width or more give 0 (or the sign).

## Pipeline

The compiler's own source obeys the tree rule, so its directories nest the way its stages depend on each other:

```
src/                    commands; wires the three subtrees below
  pkgman/               odin.toml, odin.lock (commit + SHA-256), git and path dependencies
  cache/                content-addressed store
  backend/              Codegen_Backend interface, C23 emitter, FTLC driver, runtime.h
    mir/                control-flow graph, move check, drop elaboration, borrow check
      sema/             types, generics, exhaustiveness, unsafe and thread checks, symbol names
        tree/           strict package tree, E0101
          frontend/     core:odin/parser plus the `in`/`inout`/`sink`/`unsafe` annotations
            diag/       diagnostics
```

- **MIR** (`check --dump-mir`). Drops are explicit on every exit. Where paths disagree on whether a value was moved, the
  drop sits on the edge, so there are no run-time drop flags.
- **C23.** One file per program, assembled from per-package fragments; locals are zeroed, signed arithmetic goes through unsigned, reinterpretation uses `memcpy`.
  Symbols are `odin__<tree path>__<name>`. Vendored C in a package is compiled along; if two packages vendor the same symbol, each keeps its own.
- **Debug builds** use `ftlc -std=c23 -O0 -fsanitize=undefined -g` and panic at exit if an allocation is still live.
  **Release builds** use `ftlc -std=c23`. Generated C stays in `build/`.
- **Cache.** Checked MIR and C23 are stored in `~/.odin/cache` (or `$ODIN_CACHE_DIR`) under a hash of the subtree's sources, its children's keys,
  the flags, the target and the compiler itself. An edit rebuilds a package and its ancestors, never its siblings. Entries do not mention
  where a package is mounted, so a dependency used in two places is compiled once and still gets two sets of symbols.
  Packages with errors are never stored.

## Limits

Unsupported Odin is rejected with E0658, never ignored: `map`, `bit_set`, `distinct`, `matrix`, `using`, `or_return`/`or_break`/`or_continue`,
variadic parameters, procedure groups, `context`, compile-time value parameters, explicit struct layout. The safe `std:` is `fmt`, `thread`, `os` and `c`. Structs cannot
declare lifetimes; a struct that holds a slice is checked as borrowing what the slice borrows.

- Foreign procedures take and return C scalars only.
- Stack overflow ends in the operating system's signal, not a panic message.
- FTLC 0.5.9 is stable on x64 Linux; its arm64 Linux, macOS and Windows compilers are experimental. Only x64 Linux has been tested here.
  Each FTLC binary has one fixed target, so there is no cross-compilation option.
- FTLC reports undefined behaviour on standard error but keeps exit code 0, so the gates search for `runtime error`.
- FTLC does not bind `__asm__` labels to libc symbols, so foreign calls go through a generated `<package>.foreign.c`.

## Towards self-hosting

`safe_odin/build/odin check safe_odin` accepts the compiler's package tree and then reports about 5,000 errors. What is missing, largest first:

1. **The AST is raw pointers** (about 2,600 of the errors). `core:odin/ast` is a pointer graph. It needs an index-based tree, or owned
   nodes, and a parser of our own, since `core:odin/parser` is not in the safe library.
2. **Interned types and shared entities** are pointers for the same reason; they become indices into arenas owned by the checker.
3. **Language:** `map`, `or_return`, variadic and spread arguments, `in` tests, iteration over runes, `distinct`, `using`.
4. **Library:** strings and builders, slices, hashing, hex, number parsing, file-system access and running processes as safe `std:` packages.
5. **`context`** and custom allocators, replaced by explicit arenas.
