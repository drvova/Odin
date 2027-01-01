#!/usr/bin/env python3
"""Writes the programs of gate 12 of tools/check.sh, which are long or deep rather than interesting.

    programs.py <kind> <n>      prints a program with n statements, or n levels of something, for `<kind>`
"""
import sys

ID = "id :: proc(i: int) -> int { return i }\n"
MAYBE = "id :: proc(i: int) -> (int, bool) { return i, true }\n"


def nested(head, before, core, after, n):
    return f"package main\n\n{head}\nmain :: proc() {{\n\tx := 1\n\ty := {before * n}{core}{after * n}\n\t_, _ = x, y\n}}\n"


def blocks(opening, n):
    return "package main\n\nmain :: proc() {\n\tx := 1\n" + (opening + " {\n") * n + "x += 1\n" + "}\n" * n + "}\n"


DEEP = {
    "calls": lambda n: nested(ID, "id(", "x", ")", n),
    "named_calls": lambda n: nested("two :: proc(a, b: int) -> int { return a + b }\n", "two(b = 1, a = ", "x", ")", n),
    "generic_calls": lambda n: nested("id :: proc(x: $T) -> T { return x }\n", "id(", "x", ")", n),
    "owned_calls": lambda n: nested("id :: proc(sink x: String) -> String { return sink x }\n", "id(", 'clone("x")', ")", n),
    "or_else": lambda n: nested(MAYBE, "(id(", "x", ") or_else 1)", n),
    "or_return": lambda n: f"package main\n\n{MAYBE}\np :: proc(x: int) -> (r: int, ok: bool) {{\n\tr = {'id(' * n}x{') or_return' * n}\n\treturn r, true\n}}\nmain :: proc() {{ _, _ = p(1) }}\n",
    "conversions": lambda n: nested("", "int(", "x", ")", n),
    "sums": lambda n: nested("", "(x + ", "x", ")", n),
    "blocks": lambda n: blocks("", n),
    "ifs": lambda n: blocks("if x > 0", n),
    "loops": lambda n: blocks("for _ in 0..<1", n),
    # Two ways out of each loop, and what is deferred in it has the next loop in it.
    "defers": lambda n: "package main\n\nmain :: proc() {\n\tx := 1\n" + "for _ in 0..<1 {\ndefer {\n" * n + "x += 1\n" + "}\nif x > 0 { continue }\n}\n" * n + "}\n",
    "aliases": lambda n: "package main\n\n" + "".join(f"A{i} :: A{i + 1}\n" for i in range(n)) + f"A{n} :: int\n\nmain :: proc() {{\n\tx: A0\n\t_ = x\n}}\n",
}

# `p(at)` has n statements that own memory, and leaves at the one with the number `at`. Everything that is owned by
# then has to be dropped on that way out, and on no other.
LONG = {
    # What is owned ends with the statement.
    "or_return": lambda k: f"\tn += len(text({k}, at) or_return)\n",
    "return": lambda k: f"\t{{\n\t\ts, fine := text({k}, at)\n\t\tif !fine {{ return n, false }}\n\t\tn += len(s)\n\t}}\n",
    # Two at a time: whether the first one is there has to be known when the second one leaves.
    "or_return_pairs": lambda k: f"\tn += same(text({k}, at) or_return, text({k}, at) or_return)\n",
    "return_pairs": lambda k: f"\t{{\n\t\ts, fine := text({k}, at)\n\t\tif !fine {{ return n, false }}\n\t\tt, fine2 := text({k}, at)\n\t\tif !fine2 {{ return n, false }}\n\t\tn += same(s, t)\n\t}}\n",
    # It stays until the procedure ends, so the last way out drops n values.
    "or_return_kept": lambda k: f"\ts{k} := text({k}, at) or_return\n\tn += len(s{k})\n",
    "return_kept": lambda k: f"\ts{k}, fine{k} := text({k}, at)\n\tif !fine{k} {{ return n, false }}\n\tn += len(s{k})\n",
    # It may have moved elsewhere, which is only known at run time.
    "or_return_moved": lambda k: f"\ts{k} := text({k}, at) or_return\n\tn += len(s{k})\n\tif at == {k}+1 {{ append(inout list, sink s{k}) }}\n",
    # Every way out runs all that was deferred by then, and only the named result tells.
    "defer": lambda k: f"\tif at == {k} {{ return 0, false }}\n\tdefer {{ if at != {k} {{ n += {len(str(k))} }} }}\n",
    "defer_or_return": lambda k: f"\ts{k} := text({k}, at) or_return\n\tdefer {{ if at != {k} {{ n += len(s{k}) }} }}\n",
    "defer_moved": lambda k: f"\ts{k} := text({k}, at) or_return\n\tdefer {{ if at != {k} {{ n += {len(str(k))} }} }}\n\tif at == {k}+1 {{ append(inout list, sink s{k}) }}\n",
    # The first way out takes along what the others look at when they leave, so it cannot share with them.
    "defer_lent": lambda k: ("\tx, y := [dynamic]int{5}, [dynamic]int{6}\n\tv: []int\n\tdefer { n += len(v) - 1 }\n\tif at == 0 { v = y[:]; ints = sink x; return 0, false }\n\tv = x[:]\n" if k == 0 else f"\tif at == {k} {{ return 0, false }}\n") + f"\tdefer {{ if at != {k} {{ n += {len(str(k))} }} }}\n",
    # Every way out takes something else along, so none of them can.
    "defer_taken": lambda k: f"\ts{k} := Row{{a = clone(\"{k}\"), n = {len(str(k))}}}\n" + ("\tdefer { n += len(list)*0 }\n" if k == 0 else "") + f"\tif at == {k} {{ append(inout list, sink s{k}.a); return n, false }}\n\tn += s{k}.n\n",
}


def long(kind, n):
    ways = [0, 1, n // 2, n - 1, n]
    return (
        'package main\n\nimport "std:fmt"\n\n'
        'text :: proc(k, at: int) -> (String, bool) { return fmt.aprintf("%d", k), k != at }\n'
        "Row :: struct { a, b, c, d, e, f, g, h, i, j: String, n: int }\n"
        "same :: proc(a, b: string) -> int { return len(a) if a == b else -1 }\n\n"
        "p :: proc(at: int) -> (n: int, ok: bool) {\n\tlist: [dynamic]String\n\tints: [dynamic]int\n"
        + "".join(LONG[kind](k) for k in range(n))
        + "\treturn n + (len(list)+len(ints))*0, true\n}\n\nmain :: proc() {\n\tfor at in ([]int{"
        + ", ".join(map(str, ways))
        + "}) {\n\t\tn, ok := p(at)\n\t\tfmt.println(at, n, ok)\n\t}\n}\n"
    )


def wrong_way(n):
    """One of n+1 ways out has moved the result, and there are too many to look at each of them alone: the error is in line n+6."""
    lines = "".join(f"\tdefer {{ fmt.print({k}) }}; if at == {k} {{ return }}\n" for k in range(n))
    return f'package main\n\nimport "std:fmt"\n\np :: proc(at: int) -> (s: String, ok: bool) {{\n{lines}\tif at < 0 {{ _ = sink s; return }}\n\treturn\n}}\n\nmain :: proc() {{ _, _ = p(0) }}\n'


DOUBLED = {
    "structs": ("P :: struct($A, $B: typeid) { a: [dynamic]A, b: [dynamic]B }\n", "P(A{0}, A{0})", "len(x.a)"),
    "maps": ("P :: struct($A, $B: typeid) { a: map[int]A, b: map[int]B }\n", "P(A{0}, A{0})", "len(x.a)"),
    "unions": ("P :: struct($A, $B: typeid) { u: union { [dynamic]A, [dynamic][dynamic]B } }\n", "P(A{0}, A{0})", "0 if x.u == nil else 1"),
    "procs": ("", "proc(a: A{0}, b: A{0}) -> A{0}", "0 if x == nil else 1"),
    "instances": ("P :: struct($A, $B: typeid) { a: [dynamic]A, b: [dynamic]B }\nsize :: proc(x: $T) -> int { y: T; return len(y.a) }\n", "P(A{0}, A{0})", "size(x)"),
}


def doubled(kind, n):
    """Each of n types is made of two of the one before, so that written out in full the last one has 2^n parts."""
    head, made_of, value = DOUBLED[kind]
    types = "".join(f"A{i} :: {made_of.format(i - 1)}\n" for i in range(1, n + 1))
    return f'package main\n\nimport "std:fmt"\n\n{head}A0 :: int\n{types}\nmain :: proc() {{\n\tx: A{n}\n\tfmt.println({value})\n}}\n'


PAIR = "P :: struct($A, $B: typeid) { a: [dynamic]A, b: [dynamic]B }\n"
ENDLESS = {
    "types": ("Q :: struct($A: typeid) { a: [dynamic]Q([dynamic]A), b: [dynamic]Q([]A) }\n", "x: Q(int); _ = x"),
    "chosen types": ("".join(f"S{i} :: struct($A: typeid) {{ a: [dynamic]S{i + 1}([dynamic]A), b: [dynamic]S{i + 1}([]A) }}\n" for i in range(40)) + "S40 :: struct($A: typeid) { a: int }\n", "x: S0(int); _ = x"),
    "procedures": (PAIR + "f :: proc(x: $T) -> int { y: P(T, int); z: P(int, T); return f(y) + f(z) }\n", "_ = f(1)"),
    "long procedures": (PAIR + "f :: proc(x: $T) -> int {\n\tn := 0\n" + "".join(f"\tif n > {i} {{ s := [dynamic]int{{n, {i}}}; n += len(s) * n + {i} }}\n" for i in range(200)) + "\ty: P(T, int); z: P(int, T)\n\treturn n + f(y) + f(z)\n}\n", "_ = f(1)"),
    "wide procedures": (PAIR + "f :: proc(x: $T) -> int {\n\tn := 0\n" + "".join(f"\t{{ y: P(T, [{i + 1}]int); n += f(y) }}\n" for i in range(50)) + "\treturn n\n}\n", "_ = f(1)"),
    "nested procedures": (PAIR + "f :: proc(x: $T) -> int {\n\tg :: proc(k: int) -> int {\n\t\tn := k\n" + "".join(f"\t\tif n > {i} {{ s := [dynamic]int{{n, {i}}}; n += len(s) * n + {i} }}\n" for i in range(200)) + "\t\treturn n\n\t}\n\ty: P(T, int); z: P(int, T)\n\treturn g(1) + f(y) + f(z)\n}\n", "_ = f(1)"),
    "wide types": ("".join(f"S{i} :: struct($A: typeid) {{ a: [dynamic]S{i + 1}([dynamic]A), b: [dynamic]S{i + 1}([]A){''.join(f', f{k}: [{k + 1}]A' for k in range(100))} }}\n" for i in range(40)) + "S40 :: struct($A: typeid) { a: int }\n", "x: S0(int); _ = x"),
    "aliases": (PAIR + "f :: proc(x: $T) -> int {\n\tA0 :: T\n" + "".join(f"\tA{i + 1} :: A{i}\n" for i in range(300)) + "\tq: A300; _ = q\n\ty: P(T, int); z: P(int, T)\n\treturn f(y) + f(z)\n}\n", "_ = f(1)"),
    "blocks": (PAIR + "f :: proc(x: $T) -> int {\n" + "\t{}\n" * 1000 + "\ty: P(T, int); z: P(int, T)\n\treturn f(y) + f(z)\n}\n", "_ = f(1)"),
    "chains": ("f :: proc(x: $T) -> int {\n\tg :: proc(k: T) -> int { y: [1]T; return f(y) }\n\treturn g(x)\n}\n", "_ = f(1)"),
}


def endless(kind):
    """Generics that need two or more others each, so there are far too many before any of them is deep."""
    head, use = ENDLESS[kind]
    return f"package main\n\n{head}\nmain :: proc() {{ {use} }}\n"


def expected(n):
    """What the program of `long` prints: the digits up to `at`, and whether it came to the end."""
    return "".join(f"{at} {sum(len(str(k)) for k in range(at))} {str(at == n).lower()}\n" for at in [0, 1, n // 2, n - 1, n])


if __name__ == "__main__":
    what, n = sys.argv[1], int(sys.argv[2])
    sys.stdout.reconfigure(newline="\n")
    sys.stdout.write(expected(n) if what == "expected" else DEEP[what[5:]](n) if what.startswith("deep:") else endless(what[8:]) if what.startswith("endless:") else doubled(what[8:], n) if what.startswith("doubled:") else wrong_way(n) if what == "wrong_way" else long(what, n))
