# Safe Odin against upstream

`tools/check_upstream.sh` runs all three tiers; `tools/check.sh 11` and `tools/check_native.sh` run the last two.

1. **Nothing in the tree breaks the compiler.** `odin check` and `odin fmt` go over every package in `base/`, `core/` and `vendor/`, over every file by itself, and
   over every file with a few tokens dropped, doubled or swapped. 15 seconds each, no signal, no panic, and a code and a place for every error.
   [REPORT.md](REPORT.md) counts what upstream uses that Safe Odin does not have.
2. **The same code gives the same bits.** `tier2/<package>/` is a program made of `main.odin`, the harness, and a port of an upstream package. `stock.sh` builds the
   same harness with stock Odin against the original: `inout x` becomes `&x`, and the port is replaced by `stock/<port>/`, which hands each call on to `core:`.
   Both have to print the same bytes, with FTLC, Clang and GCC, as debug builds under their sanitizers and as release builds. A debug build also fails if an allocation is live at exit.
3. **A package that lives on the heap.** `tier3/json/` is `encoding/json`, which parses into a tree of owned values, and `tier3/main.odin` its harness. It is
   compared like the others, runs its own tests, and has to be fit for `odin publish`.

The ports have no `unsafe` block, and nothing in the compiler was relaxed for them. They keep upstream's names, constants and order. Where Safe Odin lacks something, the
code is written out: a generic body with `when T == X` becomes one procedure for each type, a procedure group its members, a result by pointer an `inout` parameter.

To add a package: make `tier2/<name>/` with an `odin.toml`, the harness and the port, and `stock/<port>/` with a package name of its own. The harness has to print
`vectors that failed: 0`, once or for each group, for the vectors it carries over from `tests/core/`, and nothing that IEEE 754 or the platform leaves open: a NaN is printed as `nan`.
A line `// stock: <flags>` in the harness configures the stock build.
