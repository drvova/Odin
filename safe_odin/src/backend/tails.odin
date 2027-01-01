package backend

import "std:fmt"
import "std:strings"

// Every way out of a scope destroys all that lives there. Where many of them do the same last things in the
// same order, as the `return`s of a long procedure do, that code is written once, and the others go there.

@(private="file")
SHARED :: 4 // so many lines are worth a `goto`

// A line and all that follows it in its block.
@(private="file")
Tail :: struct {
	after:   int,  // the next line, or what the block ends with: see `ending`
	labeled: bool, // others go here
}

@(private)
Tails :: struct {
	all:    [dynamic]Tail,
	known:  map[[2]int]int, // by the line, and what comes after it
	texts:  [dynamic]String,
	number: map[String]int, // of each of these
	blocks: [dynamic]Block_Tail,
}

// How a block ends.
@(private="file")
Block_Tail :: struct {
	from:  int,          // the first statement that is part of it
	lines: [dynamic]int, // 2*l destroys the local l, 2*i+1 is the text i
	tails: [dynamic]int, // for each line, the first tail of its kind begins with it here, or -1
	join:  int,          // the tail to go to after the lines, or -1
}

// What a block does after its statements, as a number below zero; 0 if nobody else can share it.
@(private="file")
ending :: proc(body: Body, t: Terminator) -> int {
	#partial switch t.kind {
	case .Return: return -1
	case .Goto:   return -2 - int(target_at(body, t, 0))
	}
	return 0
}

@(private)
find_tails :: proc(c: Checker, body: Body, inout e: Emitter, reachable: []bool) -> Tails {
	out: Tails
	for block, i in body.blocks {
		mine := Block_Tail{from = len(block.stmts), join = -1}
		end := ending(body, block.term)
		if reachable[i] && end != 0 {
			for mine.from > 0 && is_closing(block.stmts[mine.from-1]) { mine.from -= 1 }
			for s in block.stmts[mine.from:] { closing_lines(c, body, inout e, s, inout out, inout mine.lines) }
			join_tail(inout out, inout mine, end)
		}
		append(inout out.blocks, sink mine)
	}
	return out
}

// Statements that may be among the last things of several blocks.
@(private="file")
is_closing :: proc(s: Stmt) -> bool {
	#partial switch s.kind {
	case .Leave, .Dead, .Drop: return true
	case .Assign: return s.place.local == RETURN
	}
	return false
}

@(private="file")
closing_lines :: proc(c: Checker, body: Body, inout e: Emitter, s: Stmt, inout out: Tails, inout lines: [dynamic]int) {
	if s.kind == .Leave {
		for i in 0..<int(s.args.count) { if x := cleanup_at(body, s.args, i); x.drop { append(inout lines, 2*int(x.local)) } }
		return
	}
	b: strings.Builder
	emit_stmt(c, body, inout e, inout b, s)
	text := strings.finish(sink b)
	if text == "" { return }
	number, known := out.number[text]
	if !known {
		number = len(out.texts)
		append(inout out.texts, clone(text))
		out.number[text] = number
	}
	append(inout lines, 2*number+1)
}

// Looks for the longest tail of an earlier block that is the same. What is left is new, for later ones to find.
@(private="file")
join_tail :: proc(inout t: Tails, inout mine: Block_Tail, end: int) {
	at, shared := end, 0
	for shared < len(mine.lines) {
		next, known := t.known[[2]int{mine.lines[len(mine.lines)-1-shared], at}]
		if !known { break }
		at = next
		shared += 1
	}
	if shared >= SHARED {
		t.all[at].labeled = true
		mine.join = at
		for _ in 0..<shared { pop(inout mine.lines) }
	} else { at = end }
	mine.tails = make([dynamic]int, len(mine.lines))
	for i := len(mine.lines) - 1; i >= 0; i -= 1 {
		key := [2]int{mine.lines[i], at}
		if old, known := t.known[key]; known {
			mine.tails[i] = -1
			at = old
			continue
		}
		mine.tails[i] = len(t.all)
		append(inout t.all, Tail{after = at})
		at = mine.tails[i]
		t.known[key] = at
	}
}

// Writes the block's tail, and what comes after it.
@(private)
emit_tail :: proc(c: Checker, body: Body, inout e: Emitter, inout b: strings.Builder, tails: Tails, i: int) {
	for line, k in tails.blocks[i].lines {
		if tail := tails.blocks[i].tails[k]; tail >= 0 && tails.all[tail].labeled { fmt.sbprintf(inout b, "tail%d:;\n", tail) }
		if line%2 == 1 { strings.write_string(inout b, tails.texts[line/2]); continue }
		emit_drop(c, body, inout e, inout b, Local_Id(line/2))
	}
	if join := tails.blocks[i].join; join >= 0 { fmt.sbprintf(inout b, "\tgoto tail%d;\n", join) } else { emit_terminator(c, body, inout e, inout b, body.blocks[i].term) }
}
