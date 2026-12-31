package sema

import "tree"

Op      :: tree.Op
op_text :: tree.op_text

Expr_Kind :: enum {
	Invalid,
	Const_Int, Const_Float, Const_Bool, Const_String,
	Zero,          // the zero value of `type`
	Local, Global, Proc,
	Field,         // a.fields[index]
	Index,         // a[b]
	Slice,         // a[b:c]
	Deref,         // a^
	Address,       // &a, unsafe only
	Unary, Binary, // op, a, b; `&&` and `||` short-circuit
	Cast, Transmute,
	Call,          // direct when a.kind == .Proc
	Builtin,
	Aggregate,     // struct, tuple, array, slice and dynamic array literals; nil list entries are zero
	Wrap,          // value a as variant `index` of a union
	Assert,        // a.(variants[index]) as (T, bool)
	Unwrap,        // a.?, panics on nil
	Ternary,       // b if a else c
	Or_Else,       // a yields (T, bool)
	Lookup,        // a[b] of a map as (V, bool)
}

Builtin :: enum {
	None, Len, Cap, Append, Pop, Clear, Clone, Make, New, Delete, Free, Raw_Data,
	Print, Text, Print_To, To_String, Clamp, Assert, Panic, Exit, Spawn, Join, Min, Max, Abs,
	Contains, Delete_Key, Map_Set,
}

// The part of a format verb between `%` and its letter.
Format :: struct {
	width:     int,
	precision: int, // -1 if not given
	zero:      bool, // pad with zeros
	left:      bool, // pad on the right
}

Arg :: struct {
	expr: ^Expr,
	mode: Mode, // how the callee receives it; .None means `in` was left implicit
	verb: u8,   // Print: the format verb, or 0
	format: Format,
	span: Span,
}

Expr :: struct {
	kind:    Expr_Kind,
	type:    ^Type,
	span:    Span,
	a, b, c: ^Expr,
	list:    []^Expr,
	args:    []Arg,
	op:      Op,
	index:   int,
	keys:    []^Expr, // Aggregate of a map; `list` has the values
	int_val: i128,
	flt_val: f64,
	str_val: string,
	flag:    bool, // Const_Bool: value; Print: stderr; Slice: exclusive
	spaced:  bool, // Print: separate the arguments with spaces
	local:   ^Local,
	global:  ^Entity,
	inst:    ^Proc_Inst,
	builtin: Builtin,
}

Ref_Kind :: enum { None, Shared, Mut }

Local :: struct {
	name:    string,
	type:    ^Type,
	span:    Span,
	ref:     Ref_Kind, // the local is a borrow of a place of this type
	mutable: bool,
	why_not: string,   // why it is immutable
	mode:    Mode,     // of a parameter
}

Stmt_Kind :: enum {
	Expr, Let, Assign, Op_Assign, Block, If, For, For_Range, For_Each, For_Map, Switch, Type_Switch, Return, Break, Continue, Defer,
}

Case :: struct {
	span:       Span,
	values:     []Case_Value,
	variants:   []int, // type switch; -1 is nil
	binding:    ^Local,
	is_default: bool,
	body:       []Stmt,
}

Case_Value :: struct {
	lo, hi:    ^Expr, // hi is nil for a single value
	inclusive: bool,
}

Stmt :: struct {
	kind:     Stmt_Kind,
	node:     Node_Id, // of a statement that can be left
	span:     Span,
	end:      Span,     // closing brace, where the scope's owners are dropped
	local:    ^Local,   // Let, loop element
	index:    ^Local,   // loop index, or the value of a map's entry
	x, y:     ^Expr,
	lhs, rhs: []^Expr,
	op:       Op,
	init:     []Stmt, // Assign: takes the values from a call that returns several, once the targets are known
	post:     []Stmt,
	body:     []Stmt,
	els:      []Stmt,
	cases:    []Case,
	target:   Node_Id,  // Break, Continue: the `node` they leave or go on with
	exhaustive: bool,
	inclusive:  bool,   // For_Range
}

Proc_Inst :: struct {
	entity:     ^Entity,
	pkg:        ^Package,
	name:       string,
	cname:      string,
	type:       ^Type,
	env:        map[string]^Type,
	lit:        tree.Proc_Lit,
	outer:      ^Ctx,
	params:     []^Local,
	results:    []^Local, // named results
	body:       []Stmt,
	span:       Span,
	end:        Span,
	is_foreign: bool,
	link_name:  string,
	vendored:   bool,
	c_source:   int, // of a vendored procedure: index of the file defining it, or -1
	generic:    bool,
	depth:      int, // of nested generic instantiations that led here
	checked:    bool,
	defaults:   enum { Unchecked, Checked, Bad }, // the parameters' default values
	deps:       [dynamic]^Proc_Inst, // generic instances the body uses
}
