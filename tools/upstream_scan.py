#!/usr/bin/env python3
"""Tier 1 of tools/check_upstream.sh: the Safe Odin compiler against every package in base/, core/ and vendor/.

    tools/upstream_scan.py <odin> packages [--report FILE]    `odin check` on each package
    tools/upstream_scan.py <odin> files                       and on each file by itself
    tools/upstream_scan.py <odin> format                      `odin fmt --check` on each package
    tools/upstream_scan.py <odin> damaged [seed]              and `odin check` on each file with a few tokens broken

Upstream is not written in Safe Odin, so nearly all of it is rejected, and that is fine. What is not: to die of a signal,
to panic, to take longer than the limit, or to exit with an error that has no code and no place. Any of these fails.
"""
import collections, os, random, re, shutil, subprocess, sys, tempfile, time
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TREES = ("base", "core", "vendor")
LIMIT = 15  # seconds for one package
ERROR = re.compile(r"^error\[(E\d{4})\]: (.*)\n(?: *--> (.*?)(?::(\d+):(\d+))?\n)?", re.M)
TOTAL = re.compile(r"^error: aborting due to (\d+) previous errors?$", re.M)
TOKEN = re.compile(r'\s+|//[^\n]*|"(?:\\.|[^"\\\n])*"|\w+|.', re.S)
ODD = ["(", ")", "{", "}", "[", "]", "::", ":=", "^", "..", "..=", "proc", "struct", "when", "inout", "sink", "unsafe", "#", "@", "$", "0", '"', "`", "/*"]


def packages():
    return sorted(os.path.relpath(at, ROOT).replace(os.sep, "/") for tree in TREES for at, _, names in os.walk(os.path.join(ROOT, tree))
                  if any(x.endswith(".odin") for x in names))


def sources():
    return [f"{p}/{x}" for p in packages() for x in sorted(os.listdir(os.path.join(ROOT, p))) if x.endswith(".odin")]


def damage(text, dice):
    tokens = TOKEN.findall(text)
    if len(tokens) < 4: return text
    for _ in range(dice.choice([1, 1, 2, 5, 20])):
        i, j, what = dice.randrange(len(tokens)), dice.randrange(len(tokens)), dice.randrange(6)
        if what == 0: tokens[i] = ""
        elif what == 1: tokens[i] *= 2
        elif what == 2: tokens[i], tokens[j] = tokens[j], tokens[i]
        elif what == 3: tokens[i] = tokens[j]
        elif what == 4: tokens[i] = dice.choice(ODD)
        elif dice.random() < 0.2 and i > 0: del tokens[i:]
    return "".join(tokens)


class Result:
    def __init__(self, name, code, seconds, text):
        self.name, self.code, self.seconds, self.text = name, code, seconds, text

    def problem(self, listed):
        if self.code == "timeout": return f"no result after {LIMIT} s"
        if self.code not in (0, 1): return f"exit code {self.code}"
        if re.search(r"^panic: |^\S+:\d+:\d+: runtime error: |^==\d+==ERROR", self.text, re.M): return "panicked"
        # `fmt --check` lists files; everything else that fails has to say why and count it right.
        if self.code == 1 and not listed:
            total = TOTAL.search(self.text)
            found = sum(1 for _ in ERROR.finditer(self.text))
            if not total or int(total.group(1)) != found or found == 0: return "rejected without a structured error for each problem"
        return ""


def run(odin, scratch, name, args):
    env = dict(os.environ, ODIN_CACHE_DIR=os.path.join(scratch, "cache"), NO_COLOR="1")
    start = time.monotonic()
    try:
        p = subprocess.run([odin, *args], cwd=ROOT, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=LIMIT)
        code, out = p.returncode, p.stdout
    except subprocess.TimeoutExpired as e:
        code, out = "timeout", e.stdout or b""
    return Result(name, code, time.monotonic() - start, out.decode("utf-8", "replace"))


def report(results):
    """What stands between upstream and Safe Odin, by error code and by missing feature."""
    seen = {}
    for r in results:
        for m in ERROR.finditer(r.text):
            code, message, file, line, column = m.groups()
            # A package can be checked again as a part of its parent; each place in the source counts once.
            seen.setdefault((code, message, file, line, column), r.name)
    codes, by_tree, messages = collections.Counter(), collections.Counter(), {}
    for (code, message, file, _, _), package in seen.items():
        codes[code] += 1
        by_tree[code, package.split("/")[0]] += 1
        if code == "E0658":
            messages.setdefault(re.sub(r'^(#\w+)', r'`\1`', message.split(": not supported")[0]), collections.Counter())[file] += 1
    title = {}
    for code in codes: title[code] = collections.Counter(m for c, m, *_ in seen if c == code).most_common(1)[0][0]
    count = lambda tree, code: sum(1 for r in results if r.name.split("/")[0] == tree and r.code == code)
    early = [r for r in results if r.code == 1 and not set(re.findall(r"^error\[(E\d+)\]", r.text, re.M)) - {"E0001", "E0101", "E0432", "E0658"}]
    out = ["# Upstream compatibility report", "",
           "Written by `tools/check_upstream.sh --update`; do not edit. It shows what `odin check --all-errors` says about every package directory in",
           "`base/`, `core/` and `vendor/` on x86-64 Linux: files for other systems and branches of `when` that are not taken are not looked at.",
           "Safe Odin is a subset, so rejecting nearly all of upstream is the expected result; the gate is that it never crashes, panics or hangs.", "",
           "| | Packages | Accepted | Rejected | Crashed, panicked or timed out |", "|---|---:|---:|---:|---:|"]
    for tree in TREES:
        n = sum(1 for r in results if r.name.split("/")[0] == tree)
        out.append(f"| `{tree}/` | {n} | {count(tree, 0)} | {count(tree, 1)} | {n - count(tree, 0) - count(tree, 1)} |")
    good, bad = sum(r.code == 0 for r in results), sum(r.code == 1 for r in results)
    out += [f"| all | {len(results)} | {good} | {bad} | {len(results) - good - bad} |", "",
            f"## Top 15 unsupported features (`E0658`), {codes['E0658']} in all, {len(messages)} kinds", "",
            "| | Feature | Occurrences | Files | Most of them in |", "|---:|---|---:|---:|---|"]
    ranked = sorted(messages.items(), key=lambda x: (-sum(x[1].values()), x[0]))
    for i, (message, files) in enumerate(ranked[:15], 1):
        top = sorted(files.items(), key=lambda x: (-x[1], x[0]))[:2]
        out.append(f"| {i} | {message.replace('|', chr(92) + '|')} | {sum(files.values())} | {len(files)} | {', '.join(f'`{f}` ({n})' for f, n in top)} |")
    out += ["", f"A place that several packages reach counts once. {len(early)} packages ({sum(r.name.startswith('vendor/') for r in early)} of them in `vendor/`) stop before their types are checked,",
            "because of syntax or of the package tree, so what else they use is not in these numbers.", "",
            f"## All errors by code, {sum(codes.values())} in all", "",
            "| Code | Occurrences | `base/` | `core/` | `vendor/` | The most frequent one |", "|---|---:|---:|---:|---:|---|"]
    for code, n in sorted(codes.items(), key=lambda x: (-x[1], x[0])):
        out.append(f"| {code} | {n} | " + " | ".join(str(by_tree[code, t]) for t in TREES) + f" | {title[code].replace('|', chr(92) + '|')} |")
    out += ["", "## Packages that are accepted as they are", "",
            "Most of them hold nothing for x86-64 Linux, or generic procedures only, whose bodies are checked where they are used.", "",
            ", ".join(f"`{r.name}`" for r in results if r.code == 0) + ".", ""]
    return "\n".join(out)


def main():
    odin, mode = os.path.abspath(sys.argv[1]), sys.argv[2]
    scratch = tempfile.mkdtemp(prefix="upstream")
    try:
        if mode == "packages": jobs = [(p, ["check", "--no-cache", "--all-errors", p]) for p in packages()]
        elif mode == "format": jobs = [(p, ["fmt", "--check", p]) for p in packages()]
        else:
            seed, jobs = int(sys.argv[3]) if len(sys.argv) > 3 else 1, []
            for i, f in enumerate(sources()):
                at = os.path.join(scratch, str(i)); os.mkdir(at)
                with open(os.path.join(ROOT, f), encoding="utf-8", errors="surrogateescape", newline="") as x: text = x.read()
                if mode == "damaged": text = damage(text, random.Random(seed * 100003 + i))
                with open(os.path.join(at, os.path.basename(f)), "w", encoding="utf-8", errors="surrogateescape", newline="") as x: x.write(text)
                jobs.append((f, ["check", "--no-cache", "--all-errors", at]))
        with ThreadPoolExecutor(os.cpu_count() or 2) as pool: results = list(pool.map(lambda j: run(odin, scratch, *j), jobs))
        bad = [(r, r.problem(mode == "format")) for r in results]
        bad = [(r, why) for r, why in bad if why]
        slow = max(results, key=lambda r: r.seconds)
        print(f"{mode}: {len(results)} checked, {sum(r.code == 0 for r in results)} accepted, {len(bad)} bad; the slowest took {slow.seconds:.1f} s ({slow.name})")
        for r, why in bad: print(f"  {r.name}: {why}\n    " + "\n    ".join(r.text.strip().split("\n")[-5:]))
        if "--report" in sys.argv:
            with open(sys.argv[sys.argv.index("--report") + 1], "w", encoding="utf-8", newline="\n") as x: x.write(report(results))
        return 1 if bad or len(results) < 100 else 0
    finally:
        shutil.rmtree(scratch, ignore_errors=True)


sys.exit(main())
