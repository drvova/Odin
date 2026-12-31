// The mid-level IR: a control-flow graph over explicit places, moves, borrows and drops.
// Ownership and borrowing are proved here, on the graph, and nowhere else.
package mir

import "core:mem/virtual"
import "sema"

Local_Id :: distinct int
Block_Id :: distinct int

RETURN :: Local_Id(0) // the return slot
GLOBAL :: Local_Id(-1)

Local :: struct {
	name:  string, // "" for temporaries
	type:  ^Type,
	span:  Span,
	param: bool,
	mode:  Mode,
}

Proj_Kind :: enum { Deref, Field, Index, Payload, Key, Value }

Proj :: struct {
	kind:  Proj_Kind,
	index: int,      // field or variant
	local: Local_Id, // Index: a temporary holding the checked index; Key, Value: the number of a map's entry
}

// A location: a local (or global) followed by a path into it.
Place :: struct {
	local:  Local_Id,
	global: ^Entity,
	proj:   []Proj,
}

Operand_Kind :: enum { Copy, Move, Const, Proc }

Operand :: struct {
	kind:  Operand_Kind,
	type:  ^Type,
	place: Place,
	value: ^Expr, // Const
	inst:  ^Proc_Inst,
	span:  Span,
}

Rvalue_Kind :: enum {
	Use,       // a
	Unary,     // op a
	Binary,    // a op b
	Cast,
	Transmute,
	Ref,       // borrow of `place`
	Address,   // raw pointer to `place`
	Slice,     // place[a:b]; either bound may be missing
	Len, Cap,
	Tag,       // of a union
	Aggregate, // of `ops`
	Wrap,      // a as variant `index`
	Lookup,    // borrow of the value that the map `place` has for the key `a`
	Next,      // number of the first entry of the map `place` from the number `a` on, or -1
}

// What a lookup of a missing key gives.
Missing :: enum {
	Zero,   // a zero value, only to be read
	Panic,
	Insert, // a new entry holding a zero value; the map takes the key
}

Rvalue :: struct {
	kind:         Rvalue_Kind,
	type:         ^Type,
	op:           Op,
	a, b:         Operand,
	has_a, has_b: bool, // Slice
	place:        Place,
	mut:          bool, // Ref, Slice: exclusive
	ops:          []Operand,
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
}

Stmt :: struct {
	kind:       Stmt_Kind,
	span:       Span,
	place:      Place,
	has_place:  bool, // Call, Builtin: whether there is a destination
	value:      Rvalue,
	callee:     Operand,
	args:       []Operand,
	keep:       []Local_Id, // borrows that must stay alive up to this statement
	builtin:    Builtin,
	expr:       ^Expr, // Builtin: flags of the source expression
	lending:    bool,  // Bounds_Check: guards a place that is about to be lent as `inout`
	fixed:      bool,  // Bounds_Check: of an array, whose length is part of its type
	overwrites: bool,  // Drop: of the old value in an assignment
	edge:       bool,  // Drop: inserted because another path moved the value
}

Term_Kind :: enum { None, Goto, Branch, Switch, Return, Unreachable, Missing_Return }

Terminator :: struct {
	kind:    Term_Kind,
	span:    Span,
	cond:    Operand,    // Branch, Switch
	values:  []i128,     // Switch
	targets: []Block_Id, // Goto: 1; Branch: true, false; Switch: one per value, then the default
}

Basic_Block :: struct {
	stmts: [dynamic]Stmt,
	term:  Terminator,
	from:  Block_Id, // of a split edge
	to:    Block_Id,
	split: bool,
}

Body :: struct {
	inst:   ^Proc_Inst,
	name:   string,
	locals: [dynamic]Local,
	blocks: [dynamic]Basic_Block,
	params: int, // locals 1..=params
}

// Owns the memory of all MIR of one package.
Module :: struct {
	arena:  virtual.Arena,
	info:   ^Package_Info,
	bodies: [dynamic]^Body,
	init:   ^Body, // initializes the package's globals; nil if there are none
}

// Lowers, checks and drop-elaborates every procedure of a package that type-checked.
build_module :: proc(c: ^Checker, info: ^Package_Info) -> ^Module {
	m := new(Module)
	if virtual.arena_init_growing(&m.arena) != nil { panic("out of memory") }
	context.allocator = virtual.arena_allocator(&m.arena)
	m.bodies = make([dynamic]^Body)
	m.info = info
	for inst in info.insts {
		if inst.is_foreign { continue }
		body := lower_proc(inst)
		analyze(c.sink, body)
		append(&m.bodies, body)
	}
	m.init = lower_globals(info)
	return m
}

destroy_module :: proc(m: ^Module) {
	virtual.arena_destroy(&m.arena)
}

place_of :: proc(l: Local_Id) -> Place { return Place{local = l} }

extend :: proc(p: Place, proj: Proj) -> Place {
	q := make([]Proj, len(p.proj)+1)
	copy(q, p.proj)
	q[len(p.proj)] = proj
	return Place{p.local, p.global, q}
}

place_type :: proc(body: ^Body, p: Place) -> ^Type {
	t := body.locals[p.local].type if p.local != GLOBAL else p.global.type
	for proj in p.proj { t = project_type(t, proj) }
	return t
}

project_type :: proc(t: ^Type, proj: Proj) -> ^Type {
	switch proj.kind {
	case .Deref:   return t.elem
	case .Field:   return t.fields[proj.index].type
	case .Index:   return t.elem if t.kind != .String else sema.t_u8
	case .Payload: return t.variants[proj.index]
	case .Key:     return t.key
	case .Value:   return t.elem
	}
	return t
}

