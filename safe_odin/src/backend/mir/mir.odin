// The mid-level IR: a control-flow graph over explicit places, moves, borrows and drops.
// Ownership and borrowing are proved here, on the graph, and nowhere else.
package mir

import "sema"

Local_Id :: distinct int
Block_Id :: distinct int

RETURN :: Local_Id(0) // the return slot
GLOBAL :: Local_Id(-1)

Local :: struct {
	name:  string, // "" for temporaries
	type:  Type_Id,
	span:  Span,
	param: bool,
	mode:  Mode,
}

Proj_Kind :: enum { Deref, Field, Index, Payload, Key, Value }

Proj :: struct {
	kind:  Proj_Kind,
	index: int,      // field or variant; Index: one more than the constant it is, or 0
	local: Local_Id, // Index: a temporary holding the checked index; Key, Value: the number of a map's entry
}

// A location: a local (or global) followed by a path into it.
Place :: struct {
	local:  Local_Id,
	global: Entity_Id,
	proj:   List, // of `Body.projs`
}

Operand_Kind :: enum { Copy, Move, Const, Proc }

Operand :: struct {
	kind:  Operand_Kind,
	type:  Type_Id,
	place: Place,
	value: Expr_Id, // Const
	inst:  Inst_Id,
	span:  Span,
}

Rvalue_Kind :: enum {
	Use,    // a
	Unary,  // op a
	Binary, // a op b
	Cast,
	Transmute,
	Ref,     // borrow of `place`
	Address, // raw pointer to `place`
	Slice,   // place[a:b]; either bound may be missing
	Len, Cap,
	Tag,       // of a union
	Aggregate, // of `ops`
	Wrap,      // a as variant `index`
	Lookup,    // borrow of the value that the map `place` has for the key `a`
	Next,      // number of the first entry of the map `place` from the number `a` on, or -1
}

// What a lookup of a missing key gives.
Missing :: enum {
	Zero, // a zero value, only to be read
	Panic,
	Insert, // a new entry holding a zero value; the map takes the key
}

Rvalue :: struct {
	kind:         Rvalue_Kind,
	type:         Type_Id,
	op:           Op,
	a, b:         Operand,
	has_a, has_b: bool, // Slice
	place:        Place,
	mut:          bool, // Ref, Slice: exclusive
	ops:          List, // of `Body.operands`
	index:        int,
	missing:      Missing, // Lookup
}

Stmt_Kind :: enum {
	Assign,       // place = value
	Call,         // place = callee(args)
	Builtin,      // place = builtin(args)
	Bounds_Check, // args[0] < len(place)
	Drop,         // destroys the value in `place`
	Dead,         // the storage of `place` ends
	Leave,        // Drop and Dead for each of `args`, one after another
}

Stmt :: struct {
	kind:       Stmt_Kind,
	span:       Span,
	place:      Place,
	has_place:  bool, // Call, Builtin: whether there is a destination
	value:      Rvalue,
	callee:     Operand,
	args:       List, // of `Body.operands`; Leave: of `Body.cleanups`
	keep:       List, // of `Body.kept`: borrows that must stay alive up to this statement
	builtin:    Builtin,
	expr:       Expr_Id, // Builtin: flags of the source expression
	lending:    bool,    // Bounds_Check: guards a place that is about to be lent as `inout`
	fixed:      bool,    // Bounds_Check: of an array, whose length is part of its type
	overwrites: bool,    // Drop: of the old value in an assignment
	edge:       bool,    // Drop: inserted because another path moved the value
}

// Every way out of a scope cleans up all that lives there, so there are far more of these than of anything else.
Cleanup :: struct {
	local: Local_Id,
	drop:  bool, // whether there is something to destroy before the storage ends
}

Term_Kind :: enum { None, Goto, Branch, Switch, Return, Unreachable, Missing_Return }

Terminator :: struct {
	kind:    Term_Kind,
	span:    Span,
	cond:    Operand, // Branch, Switch
	values:  List,    // Switch; of `Body.values`
	targets: List,    // of `Body.targets`. Goto: 1; Branch: true, false; Switch: one per value, then the default
}

Basic_Block :: struct {
	stmts: [dynamic]Stmt,
	term:  Terminator,
	from:  Block_Id, // of a split edge
	to:    Block_Id,
	split: bool,
}

// The statements of the blocks are lists of their own, for they grow and shrink. Everything else that
// comes in lists lies in one array for each kind.
Body :: struct {
	inst:     Inst_Id,
	name:     string,
	locals:   [dynamic]Local,
	blocks:   [dynamic]Basic_Block,
	projs:    [dynamic]Proj,
	operands: [dynamic]Operand,
	kept:     [dynamic]Local_Id,
	cleanups: [dynamic]u32, // two times the local, and one more if it is to be dropped
	values:   [dynamic]Wide,
	targets:  [dynamic]Block_Id,
	params:   int,             // locals 1..=params
	regions:  [dynamic]Region, // see `split_ways`
	copies:   int,             // blocks made to run deferred code once more. Beyond `MAX_COPIES` the body is incomplete
}

// All MIR of one package.
Module :: struct {
	pkg:      Package_Id,
	bodies:   [dynamic]Body,
	init:     Body, // initializes the package's globals
	has_init: bool, // whether there are any
}

// Lowers, checks and drop-elaborates every procedure of a package that type-checked.
build_module :: proc(inout c: Checker, pkg: Package_Id) -> Module {
	m := Module{pkg = pkg}
	for i in 0..<len(c.infos[pkg].insts) {
		inst := c.infos[pkg].insts[i]
		if c.insts[inst].is_foreign { continue }
		body := lower_proc(inout c, inst, false)
		found: Sink
		if !analyze(c, inout found, inout body) {
			found = Sink{}
			d := error(inout found, "E0658", c.insts[inst].span, "too many ways out of scopes with a `defer`: not supported by Safe Odin", "deferred code would have to be repeated too often in here")
			help(d, inout found, "move some of it into a procedure of its own")
		} else if len(body.regions) > 0 && len(found.items) > 0 {
			// It is wrong either way, but each way out by itself tells best where. Unless there are too many for that.
			alone := lower_proc(inout c, inst, true)
			better: Sink
			if analyze(c, inout better, inout alone) { body, found = sink alone, sink better }
		}
		sema.absorb(inout c.sink, sink found)
		append(inout m.bodies, sink body)
	}
	init, some := lower_globals(inout c, pkg)
	m.init, m.has_init = init, some
	return m
}

place_of :: proc(l: Local_Id) -> Place { return Place{local = l} }

extend :: proc(inout body: Body, p: Place, proj: Proj) -> Place {
	first := u32(len(body.projs))
	for i in 0..<int(p.proj.count) { append(inout body.projs, body.projs[int(p.proj.first)+i]) }
	append(inout body.projs, proj)
	return Place{p.local, p.global, List{first, p.proj.count+1}}
}

proj_at    :: proc(body: Body, p: Place, i: int) -> Proj { return body.projs[int(p.proj.first)+i] }
operand_at :: proc(body: Body, l: List, i: int) -> Operand { return body.operands[int(l.first)+i] }
cleanup_at :: proc(body: Body, l: List, i: int) -> Cleanup {
	x := body.cleanups[int(l.first)+i]
	return Cleanup{Local_Id(x/2), x%2 == 1}
}
target_at :: proc(body: Body, t: Terminator, i: int) -> Block_Id { return body.targets[int(t.targets.first)+i] }

keep_operands :: proc(inout body: Body, list: []Operand) -> List {
	first := u32(len(body.operands))
	for x in list { append(inout body.operands, x) }
	return List{first, u32(len(list))}
}

keep_targets :: proc(inout body: Body, list: []Block_Id) -> List {
	first := u32(len(body.targets))
	for x in list { append(inout body.targets, x) }
	return List{first, u32(len(list))}
}

place_type :: proc(c: Checker, body: Body, p: Place) -> Type_Id {
	t := body.locals[p.local].type if p.local != GLOBAL else c.entities[p.global].type
	for i in 0..<int(p.proj.count) { t = project_type(c, t, proj_at(body, p, i)) }
	return t
}

project_type :: proc(c: Checker, t: Type_Id, proj: Proj) -> Type_Id {
	switch proj.kind {
	case .Deref:   return c.types.all[t].elem
	case .Field:   return sema.field_of(c.types, t, proj.index).type
	case .Index:   return c.types.all[t].elem if sema.kind_of(c, t) != .String else sema.T_U8
	case .Payload: return sema.variant_of(c.types, t, proj.index)
	case .Key:     return c.types.all[t].key
	case .Value:   return c.types.all[t].elem
	}
	return t
}
