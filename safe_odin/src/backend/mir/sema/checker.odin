package sema

import "std:fmt"
import "std:strings"
import "tree"

Entity_Kind :: enum { None, Import, Bottom, Const, Type, Proc, Global, Builtin, Local }
State       :: enum { Unresolved, Resolving, Resolved }

Entity_Id :: distinct u32 // of `Checker.entities`; zero is none

Entity :: struct {
	kind:       Entity_Kind,
	name:       string,
	cname:      string,
	span:       Span,
	pkg:        Package_Id,
	ctx:        Ctx, // where the declaration's expressions are resolved
	state:      State,
	expr:       Node_Id, // value
	type_expr:  Node_Id,
	type:       Type_Id,
	value:      Expr_Id,    // Const value, Global initializer
	target:     Package_Id, // Import, and Bottom if part of it is written in Safe Odin
	bottom:     string,     // Bottom: "std:fmt"
	local:      Local_Id,
	builtin:    Builtin,
	real:       string,        // Builtin under another name: its own
	lit:        tree.Proc_Lit, // of a Proc
	generic:    bool,
	alias_of:   Entity_Id, // a generic alias shares the instances of the declaration it names
	inst:       Inst_Id,
	is_foreign: bool,
	vendored:   bool, // foreign, from the package's own C sources
	link_name:  string,
	is_test:    bool,
	is_private: bool,
	file_only:  bool, // @(private="file")
	read_only:  bool, // @(rodata) global
	seen:       int,  // `Checker.published` when its resolution last began
}

Scope_Id :: distinct u32 // of `Checker.scopes`; zero is none

Scope :: struct {
	parent:   Scope_Id,
	names:    map[string]Entity_Id,
	boundary: bool, // a procedure body: locals beyond it are not visible
}

Loop :: struct {
	label:   string,
	stmt:    Node_Id, // 0 if `break` passes it by
	kind:    Stmt_Kind,
	is_loop: bool,
}

// What `$T` stands for.
Binding :: struct { name: string, type: Type_Id }

// Where the checker is: plain data. Whoever goes somewhere else saves `Checker.ctx`, and puts it back.
Ctx :: struct {
	pkg:         Package_Id,
	file:        File_Id,
	scope:       Scope_Id,
	env:         List, // of `Checker.bindings`
	inst:        Inst_Id,
	unsafe:      int,
	foreign_sig: bool, // inside a foreign block, whose signatures are C's
	vendored:    bool,
	link_prefix: string, // of a foreign block
	all_private: bool,   // likewise
	loops:       int,    // the loops of this body start here in `Checker.loops`
	in_defer:    bool,
	binding:     bool,   // in a parameter's type, where `$T` may stand
	owner:       string, // cname that literals inside a default argument are named after
	defaulting:  int,    // the innermost default argument being filled in, of `Checker.defaulting`; 0 is none
}

Defaulting :: struct {
	inst:  Inst_Id,
	index: int,
	outer: int, // likewise
}

// Limits on what one program may ask of the compiler's own stack and memory.
MAX_DEPTH     :: 400       // nested expressions, types and blocks; `main` has a stack for many times as many
MAX_GENERIC   :: 100       // generic instantiations leading to one another
MAX_INSTANCES :: 50_000    // generic instantiations made for one package
MAX_GENERATED :: 3_000_000 // what comes with those, in expressions: see `amount`
MAX_DEFAULTS  :: 4096      // default arguments that one call leads to
MAX_MAP_VALUE :: 1 << 24   // the program holds one zero value for lookups that find nothing
MAX_SIZE      :: 1<<32 - 1 // of one value, the C backend's limit

Package_Info :: struct {
	cname:    string,
	entities: map[string]Entity_Id,
	order:    [dynamic]Entity_Id,
	insts:    [dynamic]Inst_Id, // everything this package's object code consists of
	have:     map[Inst_Id]bool,
	declared: bool,
}

// Everything the checker knows. Entry 0 of each table stands for "none". No table owns text: names
// and messages live until the program ends, so holding one does not borrow from here.
Checker :: struct {
	sink:  Sink,
	debug: bool,
	tree:  Tree,
	ctx:   Ctx,
	types: Types,

	exprs:       [dynamic]Expr,
	ratios:      [dynamic]Ratio,
	published:   int, // how many structs, unions and enums can be referred to
	links:       [dynamic]Expr_Id,
	args:        [dynamic]Arg,
	stmts:       [dynamic]Stmt,
	cases:       [dynamic]Case,
	case_values: [dynamic]Case_Value,
	numbers:     [dynamic]int,
	locals:      [dynamic]Local,
	variables:   [dynamic]Local_Id,
	insts:       [dynamic]Proc_Inst,
	entities:    [dynamic]Entity,
	scopes:      [dynamic]Scope,
	bindings:    [dynamic]Binding,

	infos:      [dynamic]Package_Info,         // by Package_Id
	imports:    [dynamic]map[string]Entity_Id, // by File_Id
	builtins:   map[string]Entity_Id,
	instances:  map[string]Inst_Id,
	loops:      [dynamic]Loop,
	defaulting: [dynamic]Defaulting,
	defaults:   int, // default arguments filled in so far, for the outermost call
	depth:      int, // of nested expressions, types and blocks being checked
	made:       Made,
	unsized:    [dynamic]Unsized,
}

// What was instantiated for a package, which has a limit.
@(private)
Made :: struct {
	pkg:       Package_Id,
	structs:   int,  // nested parametric types being resolved
	too_deep:  bool, // that was reported for the outermost of them
	generics:  int,  // instantiations
	generated: int,  // what came with those: see `amount`
	counted:   int,  // the amount when the instantiation being made began, or -1
	endless:   bool, // there were too many, and that was reported
}

// A type that was used before all of its parts were known.
@(private)
Unsized :: struct {
	type: Type_Id,
	span: Span,
}

// The tables.

@(private) add_entity :: proc(inout c: Checker, e: Entity) -> Entity_Id { append(inout c.entities, e); return Entity_Id(len(c.entities) - 1) }
@(private) add_scope  :: proc(inout c: Checker, sink s: Scope) -> Scope_Id { append(inout c.scopes, sink s); return Scope_Id(len(c.scopes) - 1) }
@(private) add_local  :: proc(inout c: Checker, l: Local) -> Local_Id { append(inout c.locals, l); return Local_Id(len(c.locals) - 1) }
@(private) add_inst   :: proc(inout c: Checker, sink i: Proc_Inst) -> Inst_Id { append(inout c.insts, sink i); return Inst_Id(len(c.insts) - 1) }

// Gives an expression a place in the table.
keep :: proc(inout c: Checker, e: Expr) -> Expr_Id { append(inout c.exprs, e); return Expr_Id(len(c.exprs) - 1) }

keep_links :: proc(inout c: Checker, list: []Expr_Id) -> List {
	first := u32(len(c.links))
	for x in list { append(inout c.links, x) }
	return List{first, u32(len(list))}
}
@(private)
keep_stmts :: proc(inout c: Checker, list: []Stmt) -> List {
	first := u32(len(c.stmts))
	for x in list { append(inout c.stmts, x) }
	return List{first, u32(len(list))}
}
// The order in which the parts of a call or literal are evaluated, unless it is the one they are listed in.
@(private)
keep_order :: proc(inout c: Checker, order: []int) -> List {
	sorted := true
	for x, i in order { if i > 0 && x < order[i-1] { sorted = false } }
	if sorted { return List{} }
	first := u32(len(c.numbers))
	for x in order { append(inout c.numbers, x) }
	return List{first, u32(len(order))}
}
@(private)
keep_args :: proc(inout c: Checker, list: []Arg) -> List {
	first := u32(len(c.args))
	for x in list { append(inout c.args, x) }
	return List{first, u32(len(list))}
}
@(private)
keep_bindings :: proc(inout c: Checker, list: []Binding) -> List {
	first := u32(len(c.bindings))
	for x in list { append(inout c.bindings, x) }
	return List{first, u32(len(list))}
}

link_at :: proc(c: Checker, l: List, i: int) -> Expr_Id { return c.links[int(l.first)+i] }
arg_at  :: proc(c: Checker, l: List, i: int) -> Arg { return c.args[int(l.first)+i] }
stmt_at :: proc(c: Checker, l: List, i: int) -> Stmt { return c.stmts[int(l.first)+i] }

kind_of   :: proc(c: Checker, t: Type_Id) -> Type_Kind { return c.types.all[t].kind }
type_name :: proc(c: Checker, t: Type_Id) -> string { return c.types.all[t].name }

// What the type parameter `name` stands for here, or zero.
@(private)
bound :: proc(c: Checker, name: string) -> Type_Id {
	for i in 0..<int(c.ctx.env.count) { if c.bindings[int(c.ctx.env.first)+i].name == name { return c.bindings[int(c.ctx.env.first)+i].type } }
	return 0
}

// Counts one more level of nesting. Every `enter` that succeeds needs a `leave`.
@(private)
enter :: proc(inout c: Checker, n: Node_Id) -> bool {
	if c.depth >= MAX_DEPTH {
		help(err(inout c, n, "E0658", fmt.aprintf("code nested more than %d levels deep: not supported by Safe Odin", MAX_DEPTH), "too deep"), inout c.sink, "name intermediate results, or move the inner part into a procedure")
		return false
	}
	c.depth += 1
	return true
}

@(private)
leave :: proc(inout c: Checker) { c.depth -= 1 }

make_checker :: proc(sink reports: Sink, sink packages: Tree, debug: bool) -> Checker {
	builtin :: proc(inout c: Checker, name: string, b: Builtin) { c.builtins[name] = add_entity(inout c, Entity{kind = .Builtin, name = name, builtin = b, state = .Resolved}) }
	constant :: proc(inout c: Checker, name: string, e: Expr) {
		value := keep(inout c, e)
		c.builtins[name] = add_entity(inout c, Entity{kind = .Const, name = name, type = e.type, value = value, state = .Resolved})
	}
	c: Checker
	append(inout c.exprs, Expr{})
	append(inout c.locals, Local{})
	append(inout c.insts, Proc_Inst{})
	append(inout c.entities, Entity{})
	append(inout c.scopes, Scope{})
	append(inout c.defaulting, Defaulting{})
	for i in 0..<len(packages.packages) {
		info: Package_Info
		if i > 0 { info.cname = strings.leak(path_cname(packages, Package_Id(i))) }
		append(inout c.infos, sink info)
	}
	for _ in 0..<len(packages.files) { append(inout c.imports, map[string]Entity_Id{}) }
	c.sink, c.tree, c.debug = reports, packages, debug

	builtin(inout c, "len", .Len); builtin(inout c, "cap", .Cap); builtin(inout c, "append", .Append); builtin(inout c, "pop", .Pop)
	builtin(inout c, "clear", .Clear); builtin(inout c, "clone", .Clone); builtin(inout c, "make", .Make); builtin(inout c, "new", .New)
	builtin(inout c, "new_clone", .New); builtin(inout c, "clamp", .Clamp)
	builtin(inout c, "delete_key", .Delete_Key); builtin(inout c, "delete", .Delete); builtin(inout c, "free", .Free); builtin(inout c, "raw_data", .Raw_Data)
	builtin(inout c, "assert", .Assert); builtin(inout c, "panic", .Panic); builtin(inout c, "min", .Min); builtin(inout c, "max", .Max); builtin(inout c, "abs", .Abs)
	types := make_types()
	for name, t in types.universe { c.builtins[name] = add_entity(inout c, Entity{kind = .Type, name = name, type = t, state = .Resolved}) }
	c.types = types
	constant(inout c, "true", Expr{kind = .Const_Bool, type = T_BOOL, flag = true})
	constant(inout c, "false", Expr{kind = .Const_Bool, type = T_BOOL})
	constant(inout c, "nil", Expr{kind = .Zero, type = T_UNTYPED_NIL})
	constant(inout c, "ODIN_DEBUG", Expr{kind = .Const_Bool, type = T_BOOL, flag = debug})
	os_index: int = 1 if ODIN_OS == .Windows else 2 if ODIN_OS == .Darwin else 3 if ODIN_OS == .Linux else 0
	constant(inout c, "ODIN_OS", Expr{kind = .Const_Int, type = T_OS, int_val = wide(os_index)})
	arch_index: int = 1 if ODIN_ARCH == .amd64 else 2 if ODIN_ARCH == .arm64 else 0
	constant(inout c, "ODIN_ARCH", Expr{kind = .Const_Int, type = T_ARCH, int_val = wide(arch_index)})
	return c
}

// Collects a package's declarations without looking into them. Everything else is resolved on
// demand, so a parent can use a child whose bodies were satisfied from the cache.
@(private)
declare :: proc(inout c: Checker, p: Package_Id) {
	if c.infos[p].declared { return }
	c.infos[p].declared = true
	for i in 0..<len(c.tree.packages[p].files) {
		file := c.tree.packages[p].files[i]
		for k in 0..<len(c.tree.imports[file]) {
			imp := c.tree.imports[file][k]
			e := Entity{name = imp.name, span = imp.span, pkg = p, state = .Resolved}
			if imp.pkg != 0 { declare(inout c, imp.pkg) }
			if imp.bottom == "" || imp.pkg != 0 && std_package(imp.bottom) == "" {
				e.kind, e.target = .Import, imp.pkg
			} else {
				e.kind, e.bottom, e.target = .Bottom, imp.bottom, imp.pkg
				if c.tree.packages[p].library && std_package(imp.bottom) == "" {
					help(error(inout c.sink, "E0101", imp.span, fmt.aprintf("sibling reference forbidden: `%s`", imp.bottom), "packages of `std:` cannot see one another"), inout c.sink,
						"available to them: std:fmt, std:thread, std:os, std:c, as far as the compiler provides them")
				} else if std_package(imp.bottom) == "" {
					help(error(inout c.sink, "E0432", imp.span, fmt.aprintf("`%s` is not part of the safe standard library", imp.bottom), "not available in Safe Odin"), inout c.sink,
						"available: std:fmt, std:strings, std:mem, std:fs, std:os, std:hash, std:math, std:thread, std:c")
				}
			}
			id := add_entity(inout c, e)
			c.imports[file][imp.name] = id
		}
	}
	saved := c.ctx
	for i in 0..<len(c.tree.packages[p].files) {
		file := c.tree.packages[p].files[i]
		c.ctx = Ctx{pkg = p, file = file}
		for k in 0..<len(c.tree.files[file].refused) {
			r := c.tree.files[file].refused[k]
			error(inout c.sink, "E0658", r.span, fmt.aprintf("%s: not supported by Safe Odin yet", r.what), "unsupported")
		}
		decls := c.tree.files[file].syntax.decls
		declare_all(inout c, decls)
	}
	c.ctx = saved
}

// `core:` is accepted as today's spelling of `std:`.
@(private)
std_package :: proc(path: string) -> string {
	switch path {
	case "std:fmt", "core:fmt":       return "fmt"
	case "std:thread", "core:thread": return "thread"
	case "std:os", "core:os":         return "os"
	case "std:c", "core:c":           return "c"
	}
	return ""
}

@(private)
declare_all :: proc(inout c: Checker, stmts: List) {
	for i in 0..<int(stmts.count) { declare_stmt(inout c, node(c, stmts, i)) }
}

@(private)
declare_stmt :: proc(inout c: Checker, s: Node_Id) {
	#partial switch d in data(c, s) {
	case tree.Value_Decl: declare_values(inout c, s, d)
	case tree.Import_Decl, tree.Foreign_Import_Decl, tree.Empty_Stmt:
	case tree.Foreign_Block_Decl:
		check_attributes(inout c, d.attributes, {"private", "link_prefix", "default_calling_convention"})
		_, all_private := has_attribute(c, d.attributes, "private")
		link_prefix, _ := has_attribute(c, d.attributes, "link_prefix")
		abi, given := has_attribute(c, d.attributes, "default_calling_convention")
		if given && abi != "c" { unsupported(inout c, s, "calling conventions other than `c`") }
		if block, ok := data(c, d.body).(tree.Block_Stmt); ok {
			saved := c.ctx
			c.ctx.foreign_sig = true
			c.ctx.vendored = is_vendored(c, d.library)
			c.ctx.all_private, c.ctx.link_prefix = all_private, link_prefix
			declare_all(inout c, block.stmts)
			c.ctx = saved
		}
	case tree.When_Stmt:
		taken := when_branch(inout c, d)
		if taken == 0 { return }
		if block, ok := data(c, taken).(tree.Block_Stmt); ok {
			declare_all(inout c, block.stmts)
		} else {
			declare_stmt(inout c, taken)
		}
	case: unsupported(inout c, s, "this declaration")
	}
}

// Whether a foreign block's library was imported from a `.c` file.
@(private)
is_vendored :: proc(c: Checker, library: Node_Id) -> bool {
	name := name_of(c, library)
	if name == "" { return false }
	decls := c.tree.files[c.ctx.file].syntax.decls
	for i in 0..<int(decls.count) {
		imp, is_import := data(c, node(c, decls, i)).(tree.Foreign_Import_Decl)
		if !is_import || name_of(c, imp.name) != name { continue }
		for k in 0..<int(imp.paths.count) {
			if lit, is_lit := data(c, node(c, imp.paths, k)).(tree.Basic_Lit); is_lit && strings.has_suffix(strings.trim(lit.text, "\"`"), ".c") { return true }
		}
	}
	return false
}

@(private)
when_branch :: proc(inout c: Checker, d: tree.When_Stmt) -> Node_Id {
	cond := check_expr(inout c, d.cond, T_BOOL)
	if cond.kind != .Const_Bool {
		if cond.kind != .Invalid { err(inout c, d.cond, "E0308", "`when` needs a constant condition", "not a constant boolean") }
		return 0
	}
	return d.body if cond.flag else d.else_stmt
}

@(private)
has_attribute :: proc(c: Checker, attributes: List, name: string) -> (value: string, found: bool) {
	for i in 0..<int(attributes.count) {
		#partial switch x in data(c, node(c, attributes, i)) {
		case tree.Ident: if x.name == name { return "", true }
		case tree.Field_Value:
			if name_of(c, x.field) != name { continue }
			if lit, is_lit := data(c, x.value).(tree.Basic_Lit); is_lit { return unquote(lit.text), true }
			return "", true
		}
	}
	return "", false
}

// An attribute that is not understood could change what the program means, so it is never skipped.
@(private)
check_attributes :: proc(inout c: Checker, attributes: List, known: []string) {
	for i in 0..<int(attributes.count) {
		e := node(c, attributes, i)
		at := e
		if fv, valued := data(c, e).(tree.Field_Value); valued { at = fv.field }
		name := name_of(c, at)
		understood := false
		for k in known { if name != "" && k == name { understood = true } }
		if understood { continue }
		if name != "" { unsupported(inout c, e, fmt.aprintf("attribute `%s` here", name)) } else { unsupported(inout c, e, "this attribute") }
	}
}

@(private)
declare_values :: proc(inout c: Checker, n: Node_Id, d: tree.Value_Decl) {
	is_proc := false
	if d.values.count > 0 { _, is_proc = data(c, node(c, d.values, 0)).(tree.Proc_Lit) }
	switch {
	case c.ctx.foreign_sig: check_attributes(inout c, d.attributes, {"private", "link_name"})
	case d.is_mutable:      check_attributes(inout c, d.attributes, {"private", "rodata"})
	case is_proc:           check_attributes(inout c, d.attributes, {"private", "test"})
	case:                   check_attributes(inout c, d.attributes, {"private"})
	}
	pkg, file := c.ctx.pkg, c.ctx.file
	for i in 0..<int(d.names.count) {
		at := node(c, d.names, i)
		name := name_of(c, at)
		if name == "" {
			unsupported(inout c, at, "this declaration name")
			continue
		}
		if d.values.count > 0 && d.values.count != d.names.count {
			err(inout c, n, "E0308", "each declared name needs its own value here", "")
			return
		}
		scope, is_private := has_attribute(c, d.attributes, "private")
		_, read_only := has_attribute(c, d.attributes, "rodata")
		_, is_test := has_attribute(c, d.attributes, "test")
		link_name, _ := has_attribute(c, d.attributes, "link_name")
		e := add_entity(inout c, Entity{
			kind = .Global, name = name, span = span_of(c, at), pkg = pkg, ctx = c.ctx, type_expr = d.type,
			expr = node(c, d.values, i) if d.values.count > 0 else 0,
			is_private = is_private || c.ctx.all_private, file_only = scope == "file", read_only = read_only, is_test = is_test, link_name = link_name,
		})
		if d.is_mutable {
			if c.ctx.foreign_sig { unsupported(inout c, at, "foreign variables") }
		} else {
			classify(inout c, e)
			if c.ctx.foreign_sig {
				if c.entities[e].kind == .Const { unsupported(inout c, at, "constants in a `foreign` block"); continue }
				if c.entities[e].generic { unsupported(inout c, at, "generic declarations in a `foreign` block"); continue }
				if c.entities[e].kind == .Proc && c.entities[e].lit.body != 0 {
					help(err(inout c, at, "E0308", fmt.aprintf("foreign procedure `%s` has a body", name), "the C library defines it"), inout c.sink, "end the declaration with `---`")
				}
			}
		}
		if name == "_" { continue }
		key := name
		symbol := component(name)
		if scope == "file" {
			// Known to its file only, so another file may use the same name for something else.
			key = strings.leak(file_key(c, file, name))
			symbol = component(fmt.aprintf("%s.%s", name, c.tree.files[file].name))
		}
		c.entities[e].cname = strings.leak(fmt.aprintf("%s__%s", c.infos[pkg].cname, symbol))
		if old, dup := c.infos[pkg].entities[key]; dup {
			span, first := c.entities[e].span, c.entities[old].span
			label(error(inout c.sink, "E0428", span, fmt.aprintf("the name `%s` is declared twice", name), "declared again here"), inout c.sink, first, "first declared here")
			continue
		}
		c.infos[pkg].entities[key] = e
		append(inout c.infos[pkg].order, e)
	}
}

@(private)
file_key :: proc(c: Checker, file: File_Id, name: string) -> String {
	return strings.concatenate({name, "\x00", c.tree.files[file].name})
}

// What kind of declaration a constant's value makes it, as far as its syntax tells.
@(private)
classify :: proc(inout c: Checker, e: Entity_Id) {
	c.entities[e].kind = .Const
	#partial switch v in data(c, c.entities[e].expr) {
	case tree.Proc_Lit:
		generic := is_generic(c, signature(c, v))
		c.entities[e].kind, c.entities[e].lit, c.entities[e].generic = .Proc, v, generic
		c.entities[e].is_foreign, c.entities[e].vendored = c.ctx.foreign_sig, c.ctx.vendored
	case tree.Struct_Type:
		c.entities[e].kind, c.entities[e].generic = .Type, v.generic
	case tree.Union_Type, tree.Enum_Type, tree.Distinct_Type, tree.Array_Type, tree.Dynamic_Array_Type, tree.Map_Type, tree.Pointer_Type, tree.Multi_Pointer_Type,
		tree.Proc_Type, tree.Helper_Type: c.entities[e].kind = .Type
	}
}

@(private)
is_generic :: proc(c: Checker, t: tree.Proc_Type) -> bool {
	if t.generic { return true }
	for i in 0..<int(t.params.count) {
		f, _ := data(c, node(c, t.params, i)).(tree.Field)
		if is_generic_type(c, f.type) { return true }
		for k in 0..<int(f.names.count) { if is_generic_type(c, node(c, f.names, k)) { return true } }
	}
	return false
}

// The signature of a procedure literal of this file.
@(private)
signature :: proc(c: Checker, lit: tree.Proc_Lit) -> tree.Proc_Type {
	t, _ := data(c, lit.type).(tree.Proc_Type)
	return t
}

// The syntax tree of the file at hand.

@(private) data    :: proc(c: Checker, n: Node_Id) -> tree.Data { return tree.data(c.tree.files[c.ctx.file], n) }
@(private) node    :: proc(c: Checker, l: List, i: int) -> Node_Id { return c.tree.files[c.ctx.file].syntax.links[int(l.first)+i] }
@(private) name_of :: proc(c: Checker, n: Node_Id) -> string { return tree.name_of(c.tree.files[c.ctx.file], n) }
@(private) span_of :: proc(c: Checker, n: Node_Id) -> Span { return tree.node_span(c.tree.files[c.ctx.file], n) }
@(private) mode_at :: proc(c: Checker, n: Node_Id) -> (tree.Annotation, bool) { return tree.mode_at(c.tree.files[c.ctx.file], n) }

@(private)
unparen :: proc(c: Checker, n: Node_Id) -> Node_Id {
	at := n
	for {
		p, ok := data(c, at).(tree.Paren_Expr)
		if !ok { return at }
		at = p.expr
	}
}

// Diagnostics.

@(private)
err :: proc(inout c: Checker, n: Node_Id, code: string, sink message: String, sink label_text: String = "") -> Diag_Id {
	span := span_of(c, n)
	return error(inout c.sink, code, span, sink message, sink label_text)
}

@(private)
unsupported :: proc(inout c: Checker, n: Node_Id, sink what: String) {
	err(inout c, n, "E0658", fmt.aprintf("%s: not supported by Safe Odin yet", what), "unsupported")
}

@(private)
need_unsafe :: proc(inout c: Checker, n: Node_Id, sink what: String, sink label_text: String) -> bool {
	if c.ctx.unsafe > 0 { return true }
	help(err(inout c, n, "E0133", fmt.aprintf("%s requires an `unsafe` block", what), sink label_text), inout c.sink, "wrap the operation in `unsafe { ... }` and uphold its safety requirements by hand")
	return false
}

@(private)
bad :: proc(c: Checker, n: Node_Id) -> Expr { return Expr{kind = .Invalid, type = T_INVALID, span = span_of(c, n)} }

// Names.

@(private)
lookup :: proc(inout c: Checker, name: string, at: Node_Id) -> Entity_Id {
	crossed := false
	for s := c.ctx.scope; s != 0; s = c.scopes[s].parent {
		if e, ok := c.scopes[s].names[name]; ok {
			if crossed && c.entities[e].kind == .Local {
				help(err(inout c, at, "E0434", fmt.aprintf("procedure literals cannot capture the local `%s`", name), "belongs to the enclosing procedure"), inout c.sink, "pass it as a parameter")
				value := keep(inout c, bad(c, at))
				return add_entity(inout c, Entity{kind = .Const, name = name, span = c.entities[e].span, type = T_INVALID, value = value, state = .Resolved})
			}
			return e
		}
		crossed = crossed || c.scopes[s].boundary
	}
	if e, ok := c.imports[c.ctx.file][name]; ok { return e }
	pkg := c.ctx.pkg
	key := file_key(c, c.ctx.file, name)
	if e, ok := c.infos[pkg].entities[key]; ok { return e }
	if e, ok := c.infos[pkg].entities[name]; ok { return e }
	if e, ok := c.builtins[name]; ok { return e }
	for i in 0..<len(c.infos[pkg].order) {
		e := c.infos[pkg].order[i]
		if c.entities[e].file_only && c.entities[e].name == name {
			span := c.entities[e].span
			label(err(inout c, at, "E0603", fmt.aprintf("`%s` is private to another file of this package", name), "private"), inout c.sink, span, "declared private here")
			return e
		}
	}
	return 0
}

@(private)
undeclared :: proc(inout c: Checker, n: Node_Id, name: string) {
	d := err(inout c, n, "E0425", fmt.aprintf("undeclared name `%s`", name), "not found in this scope")
	if name == "transmute" || name == "context" { note(d, inout c.sink, "not part of Safe Odin") }
}

// Resolves an identifier or `pkg.name` to a declaration, following aliases.
@(private)
entity_of :: proc(inout c: Checker, n: Node_Id, quiet := false) -> Entity_Id {
	e: Entity_Id
	#partial switch x in data(c, n) {
	case tree.Paren_Expr: return entity_of(inout c, x.expr, quiet)
	case tree.Ident:
		if bound(c, x.name) != 0 { return 0 }
		e = lookup(inout c, x.name, n)
	case tree.Selector_Expr:
		package_name := name_of(c, x.expr)
		if package_name == "" { return 0 }
		base := lookup(inout c, package_name, x.expr)
		#partial switch c.entities[base].kind {
		case .Import: e = package_member(inout c, c.entities[base].target, x.field, quiet)
		case .Bottom: e = std_member(inout c, base, x, quiet)
		case:         return 0
		}
	case: return 0
	}
	if c.entities[e].kind == .Const { resolve(inout c, e) }
	return e
}

@(private)
package_member :: proc(inout c: Checker, p: Package_Id, field: Node_Id, quiet: bool) -> Entity_Id {
	name := name_of(c, field)
	declare(inout c, p)
	found, ok := c.infos[p].entities[name]
	if !ok {
		if !quiet {
			text := fmt.aprintf("`%s` is not declared in package `%s`", name, tree_path(c.tree, p))
			err(inout c, field, "E0425", sink text, "not found in this package")
		}
		return 0
	}
	if c.entities[found].is_private {
		if !quiet {
			text := fmt.aprintf("`%s` is private to package `%s`", name, tree_path(c.tree, p))
			span := c.entities[found].span
			label(err(inout c, field, "E0603", sink text, "private"), inout c.sink, span, "declared private here")
		}
		return 0
	}
	return found
}

// What the compiler provides itself comes first, then what the package declares.
@(private)
std_member :: proc(inout c: Checker, base: Entity_Id, x: tree.Selector_Expr, quiet: bool) -> Entity_Id {
	builtin :: proc(inout c: Checker, name: string, b: Builtin) -> Entity_Id { return add_entity(inout c, Entity{kind = .Builtin, name = name, builtin = b, state = .Resolved}) }
	type    :: proc(inout c: Checker, name: string, t: Type_Id) -> Entity_Id { return add_entity(inout c, Entity{kind = .Type, name = name, type = t, state = .Resolved}) }
	name := name_of(c, x.field)
	bottom, target := c.entities[base].bottom, c.entities[base].target
	switch std_package(bottom) {
	case "fmt":
		switch name {
		case "print", "println", "printf", "printfln", "eprint", "eprintln", "eprintf", "eprintfln":     return builtin(inout c, name, .Print)
		case "aprint", "aprintln", "aprintf", "aprintfln", "tprint", "tprintln", "tprintf", "tprintfln": return builtin(inout c, name, .Text)
		case "sbprint", "sbprintln", "sbprintf", "sbprintfln": return builtin(inout c, name, .Print_To)
		}
	case "thread":
		switch name {
		case "spawn":  return builtin(inout c, name, .Spawn)
		case "join":   return builtin(inout c, name, .Join)
		case "Thread": return type(inout c, name, T_THREAD)
		}
	case "os": if name == "exit" { return builtin(inout c, name, .Exit) }
	case "c":  if t, ok := c.types.c_types[name]; ok { return type(inout c, name, t) }
	case:      return 0 // the import itself was reported
	}
	if target != 0 { return package_member(inout c, target, x.field, quiet) }
	if !quiet { err(inout c, x.field, "E0425", fmt.aprintf("`%s` is not declared in package `%s`", name, bottom), "not found in this package") }
	return 0
}

// Resolves a declaration's type, value or signature.
@(private)
resolve :: proc(inout c: Checker, e: Entity_Id) {
	switch c.entities[e].state {
	case .Resolved: return
	case .Resolving:
		alias := c.entities[e]
		names := false // it only has another name: `List :: Items`
		if alias.kind == .Const && alias.type_expr == 0 {
			at := alias.expr
			for {
				p, in_parens := tree.data(c.tree.files[alias.ctx.file], at).(tree.Paren_Expr)
				if !in_parens { break }
				at = p.expr
			}
			#partial switch _ in tree.data(c.tree.files[alias.ctx.file], at) {
			case tree.Ident, tree.Selector_Expr: names = true
			}
		}
		if alias.type == 0 && (alias.kind == .Type || names) && c.published > alias.seen {
			// `Array :: [dynamic]Value` while the declaration of `Value` that mentions `Array` is resolved for it: by
			// now `Value` is known. Coming here once more without another such type is a cycle.
			c.entities[e].seen = c.published
			saved := c.ctx
			c.ctx = alias.ctx
			if names && !is_type(inout c, alias.expr) {
				c.ctx = saved
				resolve(inout c, e)
				return
			}
			t := resolve_type(inout c, alias.expr)
			c.ctx = saved
			c.entities[e].type = t
			if names { c.entities[e].kind = .Type }
		} else if c.entities[e].type == 0 {
			name, span := c.entities[e].name, c.entities[e].span
			error(inout c.sink, "E0391", span, fmt.aprintf("`%s` is defined in terms of itself", name), "cycle")
			value := keep(inout c, Expr{kind = .Invalid, type = T_INVALID, span = span})
			c.entities[e].type, c.entities[e].value = T_INVALID, value
		}
		return
	case .Unresolved:
	}
	c.entities[e].state, c.entities[e].seen = .Resolving, c.published
	saved := c.ctx
	c.ctx = c.entities[e].ctx
	// What a package from the cache declares is resolved only now. It had a limit of its own when it was checked, and
	// whether it is in the cache makes no difference to this one.
	made, before := c.made, amount(c)
	apart := c.ctx.pkg != made.pkg && c.ctx.inst == 0
	if apart { c.made = Made{pkg = c.ctx.pkg, counted = -1} }
	switch c.entities[e].kind {
	case .None, .Import, .Bottom, .Builtin, .Local:
	case .Type:   if !c.entities[e].generic { resolve_named_type(inout c, e, c.entities[e].expr, c.entities[e].name, c.entities[e].cname, List{}) }
	case .Proc:   if !c.entities[e].generic { resolve_proc(inout c, e) }
	case .Const:  resolve_const(inout c, e)
	case .Global: resolve_global(inout c, e)
	}
	if apart {
		if made.counted >= 0 { made.counted += amount(c) - before }
		c.made = made
	}
	c.ctx = saved
	c.entities[e].state = .Resolved
}

@(private)
resolve_proc :: proc(inout c: Checker, id: Entity_Id) {
	e := c.entities[id]
	c.ctx.foreign_sig = e.is_foreign
	t := resolve_signature(inout c, e.lit.type, signature(c, e.lit))
	c.ctx.foreign_sig = e.ctx.foreign_sig
	c.entities[id].type = t
	// What is declared in an instance is as much a part of it as the rest.
	around := e.ctx.inst
	generic, depth := c.insts[around].generic, c.insts[around].depth
	inst := add_inst(inout c, Proc_Inst{entity = id, pkg = e.pkg, name = e.name, cname = e.cname, type = t, lit = e.lit, outer = e.ctx, span = e.span, is_foreign = e.is_foreign, generic = generic, depth = depth})
	c.entities[id].inst = inst
	if !e.is_foreign { return }
	link_name := e.link_name if e.link_name != "" else strings.leak(strings.concatenate({e.ctx.link_prefix, e.name}))
	source := c_source_of(c.tree, e.pkg, link_name) if e.vendored else -1
	c.insts[inst].link_name, c.insts[inst].vendored, c.insts[inst].c_source = link_name, e.vendored, source
	for i in 0..<int(c.types.all[t].params.count) {
		p := param_of(c.types, t, i)
		check_by_value(inout c, id, p.type, p.span)
	}
	check_by_value(inout c, id, c.types.all[t].result, e.span)
	c.insts[inst].checked = true
}

@(private)
resolve_const :: proc(inout c: Checker, id: Entity_Id) {
	e := c.entities[id]
	if !enter(inout c, e.expr) { // one name for another, and so on
		value := keep(inout c, bad(c, e.expr))
		c.entities[id].type, c.entities[id].value = T_INVALID, value
		return
	}
	target := entity_of(inout c, e.expr, true)
	leave(inout c)
	#partial switch c.entities[target].kind {
	case .None, .Const, .Global, .Local:
	case .Import, .Bottom:
		err(inout c, e.expr, "E0423", "a package cannot be used as a value", "re-export its declarations one by one")
		value := keep(inout c, bad(c, e.expr))
		c.entities[id].type, c.entities[id].value = T_INVALID, value
		return
	case:
		// An alias takes on the identity of what it names; this is how packages re-export.
		resolve(inout c, target)
		alias := c.entities[target]
		if alias.kind == .Builtin && alias.real == "" { alias.real = alias.name }
		alias.name, alias.span, alias.is_private, alias.state = e.name, e.span, e.is_private, .Resolving
		alias.alias_of = target if alias.generic else 0
		c.entities[id] = alias
		return
	}
	if is_type(inout c, e.expr) {
		c.entities[id].kind = .Type
		t := resolve_type(inout c, e.expr)
		c.entities[id].type = t
		return
	}
	hint: Type_Id
	if e.type_expr != 0 { hint = resolve_type(inout c, e.type_expr) }
	v := check_expr(inout c, e.expr, hint)
	if hint != 0 { v = convert(inout c, v, hint) }
	if v.kind != .Invalid && !is_constant(v) {
		err(inout c, e.expr, "E0435", fmt.aprintf("the value of constant `%s` is not a compile-time constant", e.name), "evaluated at run time")
		v = bad(c, e.expr)
	}
	value := keep(inout c, v)
	c.entities[id].value, c.entities[id].type = value, v.type
}

@(private)
resolve_global :: proc(inout c: Checker, id: Entity_Id) {
	e := c.entities[id]
	if e.type_expr != 0 {
		t := resolve_type(inout c, e.type_expr)
		c.entities[id].type = t
	}
	if e.expr != 0 {
		v := check_expr(inout c, e.expr, c.entities[id].type)
		want := c.entities[id].type
		if want == 0 { want = default_type(c, v.type) }
		v = convert(inout c, v, want)
		if v.kind != .Invalid && !is_static(c, v) { err(inout c, e.expr, "E0435", "a global's initial value must be a compile-time constant", "evaluated at run time") }
		value := keep(inout c, v)
		c.entities[id].value, c.entities[id].type = value, v.type
	}
	t := c.entities[id].type
	name := type_name(c, t)
	if is_pending(c, t) {
		error(inout c.sink, "E0391", e.span, fmt.aprintf("the type `%s` of this global depends on the global itself", name), "cycle")
		c.entities[id].type, c.entities[id].value = T_INVALID, 0
	} else if is_unfit_for_global(c, t) {
		help(error(inout c.sink, "E0277", e.span, fmt.aprintf("a global cannot own or borrow memory: `%s`", name), "never dropped, and visible to every thread"), inout c.sink,
			"create the value in `main` and pass it down")
	}
}

@(private)
is_constant :: proc(e: Expr) -> bool {
	#partial switch e.kind {
	case .Const_Int, .Const_Float, .Const_Bool, .Const_String, .Zero: return true
	}
	return false
}

@(private)
is_static :: proc(c: Checker, e: Expr) -> bool {
	if is_constant(e) || e.kind == .Proc { return true }
	if e.kind == .Wrap { return e.a == 0 || is_static(c, c.exprs[e.a]) }
	if e.kind == .Aggregate && (kind_of(c, e.type) == .Struct || kind_of(c, e.type) == .Array) {
		for i in 0..<int(e.list.count) {
			x := link_at(c, e.list, i)
			if x != 0 && !is_static(c, c.exprs[x]) { return false }
		}
		return true
	}
	return false
}

// Checks every body of a package and collects what its object code needs.
// `broken` says whether a package that `p` uses has errors.
check_package :: proc(inout c: Checker, p: Package_Id, broken: bool) {
	c.made = Made{pkg = p, counted = -1}
	declare(inout c, p)
	for i in 0..<len(c.infos[p].order) {
		id := c.infos[p].order[i]
		resolve(inout c, id)
		if c.entities[id].kind == .Proc && c.entities[id].pkg == p && !c.entities[id].generic && c.entities[id].inst != 0 {
			require_inst(inout c, p, c.entities[id].inst)
			check_defaults(inout c, id)
		}
		if !c.entities[id].is_test { continue }
		t := c.types.all[c.entities[id].type]
		if c.entities[id].kind != .Proc || c.entities[id].generic || t.params.count > 0 || t.result != T_VOID {
			name, span := c.entities[id].name, c.entities[id].span
			help(error(inout c.sink, "E0308", span, fmt.aprintf("test `%s` has the wrong signature", name), "takes no parameters and returns nothing"), inout c.sink, "declare it as `@(test) name :: proc() { ... }`")
		}
	}
	for i in 0..<len(c.unsized) { settle_parts(inout c, c.unsized[i].type) }
	for i := 0; i < len(c.infos[p].insts); i += 1 {
		inst := c.infos[p].insts[i]
		if c.made.endless && c.insts[inst].generic && !c.insts[inst].checked { c.insts[inst].left_out = true }
		// A package that uses the one with too many would only report the same. Any other may well need this one.
		if !c.insts[inst].checked && !(c.insts[inst].left_out && (c.made.endless || broken)) {
			first := c.insts[inst].generic && start_counting(inout c)
			check_body(inout c, inst)
			if first { stop_counting(inout c) }
		}
		for k in 0..<len(c.insts[inst].deps) { require_inst(inout c, p, c.insts[inst].deps[k]) }
	}
	for i in 0..<len(c.unsized) {
		u := c.unsized[i]
		check_size(inout c, u.span, u.type)
	}
	clear(inout c.unsized)
}

// How much there is of everything that instantiations can make much of.
@(private)
amount :: proc(c: Checker) -> int {
	large := len(c.types.all) + len(c.entities) + len(c.insts) // these take about as much memory as three of the others
	parts := len(c.types.fields) + len(c.types.params) + len(c.types.lists)
	return 3*large + parts + len(c.exprs) + len(c.stmts) + len(c.scopes) + len(c.locals)
}

// Counts what is made from here on, unless this is a part of something for which that is done already.
@(private)
start_counting :: proc(inout c: Checker) -> bool {
	if c.made.counted >= 0 { return false }
	c.made.counted = amount(c)
	return true
}

@(private)
stop_counting :: proc(inout c: Checker) {
	c.made.generated += amount(c) - c.made.counted
	c.made.counted = -1
}

@(private)
require_inst :: proc(inout c: Checker, p: Package_Id, inst: Inst_Id) {
	if inst in c.infos[p].have { return }
	c.infos[p].have[inst] = true
	append(inout c.infos[p].insts, inst)
}

tests_of :: proc(c: Checker, p: Package_Id) -> [dynamic]Entity_Id {
	out: [dynamic]Entity_Id
	for e in c.infos[p].order { if c.entities[e].is_test && c.entities[e].kind == .Proc { append(inout out, e) } }
	return out
}

find_main :: proc(c: Checker, p: Package_Id) -> Entity_Id {
	id, ok := c.infos[p].entities["main"]
	if !ok { return 0 }
	e := c.entities[id]
	t := c.types.all[e.type]
	return id if e.kind == .Proc && !e.generic && t.params.count == 0 && t.result == T_VOID else 0
}

// Types.

@(private)
is_type :: proc(inout c: Checker, n: Node_Id) -> bool {
	#partial switch x in data(c, n) {
	case tree.Array_Type, tree.Dynamic_Array_Type, tree.Map_Type, tree.Pointer_Type, tree.Multi_Pointer_Type, tree.Struct_Type, tree.Union_Type,
		tree.Enum_Type, tree.Proc_Type, tree.Distinct_Type, tree.Typeid_Type,
		tree.Helper_Type, tree.Poly_Type, tree.Unsupported_Type: return true
	case tree.Paren_Expr: return is_type(inout c, x.expr)
	case tree.Ident:
		if bound(c, x.name) != 0 { return true }
		e := entity_of(inout c, n, true)
		return c.entities[e].kind == .Type
	case tree.Selector_Expr:
		e := entity_of(inout c, n, true)
		return c.entities[e].kind == .Type
	case tree.Call_Expr:
		e := entity_of(inout c, x.expr, true)
		return c.entities[e].kind == .Type && c.entities[e].generic
	}
	return false
}

@(private)
resolve_type :: proc(inout c: Checker, n: Node_Id) -> Type_Id {
	if !enter(inout c, n) { return T_INVALID }
	t := resolve_type_inner(inout c, n)
	leave(inout c)
	return t
}

// Whether the backend can lay out a value of this type.
@(private)
check_size :: proc(inout c: Checker, span: Span, t: Type_Id) -> bool {
	is_map, name := kind_of(c, t) == .Map, type_name(c, t)
	size := layout(c, c.types.all[t].elem if is_map else t).size
	if is_pending(c, t) { append(inout c.unsized, Unsized{t, span}) }
	if is_map {
		if size <= MAX_MAP_VALUE { return true }
		help(error(inout c.sink, "E0308", span, fmt.aprintf("the values of `%s` are too large", name), "limited to 16 MiB in a map"), inout c.sink, "store them in a `[dynamic]` array")
		return false
	}
	if size <= MAX_SIZE { return true }
	error(inout c.sink, "E0308", span, fmt.aprintf("values of type `%s` are too large", name), "limited to 4 GiB")
	return false
}

@(private)
need_raw :: proc(inout c: Checker, n: Node_Id, name: string) {
	if !c.ctx.foreign_sig { need_unsafe(inout c, n, fmt.aprintf("raw pointer type `%s`", name), "raw pointers are not tracked by the borrow checker") }
}

@(private)
resolve_type_inner :: proc(inout c: Checker, n: Node_Id) -> Type_Id {
	#partial switch x in data(c, n) {
	case tree.Paren_Expr: return resolve_type(inout c, x.expr)
	case tree.Ident:
		if t := bound(c, x.name); t != 0 { return t }
		if lookup(inout c, x.name, n) == 0 {
			undeclared(inout c, n, x.name)
			return T_INVALID
		}
		return resolve_type_name(inout c, n)
	case tree.Selector_Expr: return resolve_type_name(inout c, n)
	case tree.Pointer_Type:
		need_raw(inout c, n, "^T")
		elem := resolve_type(inout c, x.elem)
		return pointer_to(inout c, elem)
	case tree.Multi_Pointer_Type:
		need_raw(inout c, n, "[^]T")
		elem := resolve_type(inout c, x.elem)
		return multi_pointer_to(inout c, elem)
	case tree.Array_Type:
		elem := resolve_type(inout c, x.elem)
		if elem == T_INVALID { return T_INVALID }
		if x.len == 0 { return slice_of(inout c, elem) }
		if u, ok := data(c, x.len).(tree.Unary_Expr); ok && u.op == .Question {
			err(inout c, x.len, "E0308", "`[?]T` needs an array literal to take its length from", "length unknown")
			return T_INVALID
		}
		count := check_expr(inout c, x.len, T_INT)
		if count.kind == .Invalid { return T_INVALID }
		if count.kind != .Const_Int || w_negative(count.int_val) || w_cmp(count.int_val, wide(1<<40)) > 0 {
			err(inout c, x.len, "E0308", "array length must be a non-negative integer constant", "not a valid length")
			return T_INVALID
		}
		t := array_of(inout c, elem, int(count.int_val.lo))
		return t if check_size(inout c, span_of(c, n), t) else T_INVALID
	case tree.Dynamic_Array_Type:
		elem := resolve_type(inout c, x.elem)
		return T_INVALID if elem == T_INVALID else dynamic_of(inout c, elem)
	case tree.Map_Type:
		key := resolve_type(inout c, x.key)
		value := resolve_type(inout c, x.value)
		if key == T_INVALID || value == T_INVALID { return T_INVALID }
		key_name := type_name(c, key)
		if is_pending(c, key) { err(inout c, x.key, "E0391", fmt.aprintf("`%s` is a map's key while it is still being defined", key_name), "cycle"); return T_INVALID }
		if !is_key(c, key) {
			help(err(inout c, x.key, "E0277", fmt.aprintf("`%s` cannot be the key of a map", key_name), "its values cannot be compared for being the same"), inout c.sink,
				"use integers, runes, booleans, enums, text, or arrays and structs of these")
			return T_INVALID
		}
		t := map_of(inout c, key, value)
		return t if check_size(inout c, span_of(c, n), t) else T_INVALID
	case tree.Proc_Type:
		if !c.ctx.binding && is_generic(c, x) { unsupported(inout c, n, "generic procedure types"); return T_INVALID }
		return resolve_signature(inout c, n, x)
	case tree.Helper_Type: return resolve_type(inout c, x.type)
	case tree.Struct_Type: return resolve_anonymous(inout c, n, "struct{...}")
	case tree.Union_Type:  return resolve_anonymous(inout c, n, "union{...}")
	case tree.Enum_Type:   return resolve_anonymous(inout c, n, "enum{...}")
	case tree.Call_Expr:
		e := entity_of(inout c, x.expr)
		if c.entities[e].kind == .Type && c.entities[e].generic { return instantiate_struct(inout c, n, x.args, e) }
		err(inout c, n, "E0412", "expected a type", "this is not a parametric type")
		return T_INVALID
	case tree.Unsupported_Type: unsupported(inout c, n, String(x.what))
	case tree.Distinct_Type:    unsupported(inout c, n, "`distinct` outside of a type's declaration")
	case tree.Typeid_Type:      unsupported(inout c, n, "run-time `typeid`")
	case tree.Poly_Type:
		if t := bound(c, x.name); t != 0 && c.ctx.binding { return t }
		err(inout c, n, "E0412", "`$T` can only appear in a procedure's or struct's parameters", "not allowed here")
	case: err(inout c, n, "E0412", "expected a type", "not a type")
	}
	return T_INVALID
}

@(private)
resolve_type_name :: proc(inout c: Checker, n: Node_Id) -> Type_Id {
	errors := error_count(c.sink)
	e := entity_of(inout c, n)
	if e == 0 {
		if error_count(c.sink) == errors { err(inout c, n, "E0412", "expected a type", "not a type") }
		return T_INVALID
	}
	name, span := c.entities[e].name, c.entities[e].span
	if c.entities[e].kind != .Type {
		if c.entities[e].kind == .Const && c.entities[e].type == T_INVALID { return T_INVALID } // the declaration was reported
		label(err(inout c, n, "E0412", fmt.aprintf("`%s` is not a type", name), "expected a type"), inout c.sink, span, "declared here")
		return T_INVALID
	}
	if c.entities[e].generic {
		err(inout c, n, "E0107", fmt.aprintf("parametric type `%s` needs its type arguments", name), fmt.aprintf("write `%s(...)`", name))
		return T_INVALID
	}
	resolve(inout c, e)
	t := c.entities[e].type
	if is_raw(c, t) { need_raw(inout c, n, type_name(c, t)) }
	return t
}

@(private)
resolve_anonymous :: proc(inout c: Checker, n: Node_Id, name: string) -> Type_Id {
	span := span_of(c, n)
	// Another one for every instance of the procedure that it is written in, and for every `T` of a generic struct there.
	cname := strings.leak(local_cname(c, fmt.aprintf("anon%d_%s", span.start, c.tree.files[c.ctx.file].name)))
	if c.ctx.env.count > 0 {
		given: [dynamic]Type_Id
		for i in 0..<int(c.ctx.env.count) { append(inout given, c.bindings[int(c.ctx.env.first)+i].type) }
		cname = bracket(c, cname, given[:])
	}
	if old, known := c.types.by_cname[cname]; known { return old }
	e := add_entity(inout c, Entity{kind = .Type, name = "anonymous", pkg = c.ctx.pkg, ctx = c.ctx, span = span, state = .Resolving})
	resolve_named_type(inout c, e, n, name, cname, List{})
	c.entities[e].state = .Resolved
	return c.entities[e].type
}

@(private)
resolve_named_type :: proc(inout c: Checker, e: Entity_Id, n: Node_Id, name, cname: string, args: List) {
	seen_name :: proc(inout c: Checker, inout seen: map[string]Span, name: string, span: Span) {
		if old, dup := seen[name]; dup { label(error(inout c.sink, "E0428", span, fmt.aprintf("the name `%s` is declared twice", name), "declared again here"), inout c.sink, old, "first declared here") }
		seen[name] = span
	}
	#partial switch x in data(c, n) {
	case tree.Struct_Type:
		// Publish the type first, so fields can refer back to it through a dynamic array.
		t := intern(inout c, Type{kind = .Struct, name = name, cname = cname, entity = e, args = args})
		c.entities[e].type = t
		c.published += 1
		c.types.all[t].pending = true
		fields: [dynamic]Field
		seen: map[string]Span
		for i in 0..<int(x.fields.count) {
			f, _ := data(c, node(c, x.fields, i)).(tree.Field)
			ft := resolve_type(inout c, f.type)
			for k in 0..<int(f.names.count) {
				at := node(c, f.names, k)
				fname, span := name_of(c, at), span_of(c, at)
				if fname == "" { continue }
				seen_name(inout c, inout seen, fname, span)
				append(inout fields, Field{fname, ft, span})
			}
		}
		c.types.all[t].fields = List{u32(len(c.types.fields)), u32(len(fields))}
		for f in fields { append(inout c.types.fields, f) }
		complete(inout c, e, t)
	case tree.Union_Type:
		t := intern(inout c, Type{kind = .Union, name = name, cname = cname, entity = e, no_nil = x.no_nil})
		c.entities[e].type = t
		c.published += 1
		c.types.all[t].pending = true
		variants: [dynamic]Type_Id
		for i in 0..<int(x.variants.count) {
			v := node(c, x.variants, i)
			vt := resolve_type(inout c, v)
			for old in variants {
				if old != vt || vt == T_INVALID { continue }
				text := fmt.aprintf("duplicate union variant `%s`", type_name(c, vt))
				err(inout c, v, "E0428", sink text, "already a variant")
			}
			append(inout variants, vt)
		}
		if c.types.all[t].no_nil && len(variants) < 2 { err(inout c, n, "E0308", "a `#no_nil` union needs at least two variants", "") }
		c.types.all[t].variants = List{u32(len(c.types.lists)), u32(len(variants))}
		for v in variants { append(inout c.types.lists, v) }
		complete(inout c, e, t)
	case tree.Enum_Type:
		t := compose(inout c, Type{kind = .Enum, name = name, cname = cname, entity = e, bits = 64, signed = true})
		c.entities[e].type = t
		if x.base_type != 0 {
			base := resolve_type(inout c, x.base_type)
			if kind_of(c, base) == .Int {
				c.types.all[t].bits, c.types.all[t].signed = c.types.all[base].bits, c.types.all[base].signed
			} else if base != T_INVALID { err(inout c, x.base_type, "E0308", "an enum's backing type must be an integer", "") }
		}
		members: [dynamic]Enum_Member
		seen: map[string]Span
		next: Wide
		// Later members may be defined in terms of earlier ones.
		outer := c.ctx.scope
		scope := add_scope(inout c, Scope{parent = outer})
		c.ctx.scope = scope
		for i in 0..<int(x.fields.count) {
			f := node(c, x.fields, i)
			member := name_of(c, f)
			if y, valued := data(c, f).(tree.Field_Value); valued {
				member = name_of(c, y.field)
				v := check_expr(inout c, y.value, T_INT)
				if v.kind == .Const_Int { next = v.int_val } else if v.kind != .Invalid { err(inout c, y.value, "E0435", "enum values must be integer constants", "") }
			}
			if member == "" { continue }
			seen_name(inout c, inout seen, member, span_of(c, f))
			if !fits(c, next, t) { err(inout c, f, "E0308", fmt.aprintf("enum value %s does not fit its backing type", w_text(next)), "") }
			append(inout members, Enum_Member{member, next})
			value := keep(inout c, Expr{kind = .Const_Int, type = T_UNTYPED_INT, int_val = next})
			constant := add_entity(inout c, Entity{kind = .Const, name = member, type = T_UNTYPED_INT, value = value, state = .Resolved})
			c.scopes[scope].names[member] = constant
			next = w_add(next, wide(1))
		}
		c.ctx.scope = outer
		c.types.all[t].members = List{u32(len(c.types.members)), u32(len(members))}
		for m in members { append(inout c.types.members, m) }
	case tree.Distinct_Type:
		base := resolve_type(inout c, x.type)
		c.entities[e].type = T_INVALID
		b := c.types.all[base]
		if b.kind == .Int || b.kind == .Float {
			t := compose(inout c, Type{kind = b.kind, name = name, cname = cname, entity = e, bits = b.bits, signed = b.signed})
			c.entities[e].type = t
		} else if b.kind != .Invalid { unsupported(inout c, n, "`distinct` types that are not numbers") }
	case:
		t := resolve_type(inout c, n)
		c.entities[e].type = t
	}
}

// The parts of a struct or union are known now. It must be possible to lay them out.
@(private)
complete :: proc(inout c: Checker, e: Entity_Id, t: Type_Id) {
	c.types.all[t].pending = false
	name, span := type_name(c, t), c.entities[e].span
	visited: [dynamic]Type_Id
	infinite := contains_by_value(c, t, t, inout visited)
	if infinite {
		help(error(inout c.sink, "E0072", span, fmt.aprintf("`%s` contains itself and would have infinite size", name), "recursive without indirection"), inout c.sink, "store the inner values in a `[dynamic]` array")
	}
	if infinite || !check_size(inout c, span, t) { c.types.all[t].fields, c.types.all[t].variants = List{}, List{} }
	settle_parts(inout c, t)
}

// Notes what is certain about a type by now, and about its parts, which may have been made while it was pending.
@(private)
settle_parts :: proc(inout c: Checker, t: Type_Id) {
	settle(inout c.types, t)
	for i in 0..<int(c.types.all[t].fields.count) { settle(inout c.types, field_of(c.types, t, i).type) }
	for i in 0..<int(c.types.all[t].variants.count) { settle(inout c.types, variant_of(c.types, t, i)) }
}

@(private)
resolve_signature :: proc(inout c: Checker, n: Node_Id, x: tree.Proc_Type) -> Type_Id {
	params: [dynamic]Param
	for i in 0..<int(x.params.count) {
		f, _ := data(c, node(c, x.params, i)).(tree.Field)
		if poly_name_only(c, f) { continue } // `$T: typeid` binds a type and passes nothing at run time
		type_mode, typed := mode_at(c, f.type)
		t: Type_Id
		if f.type != 0 {
			for k in 0..<int(f.names.count) {
				name := node(c, f.names, k)
				if _, poly := data(c, name).(tree.Poly_Type); poly { unsupported(inout c, name, "compile-time value parameters") }
			}
			// `$T` in a parameter's type means the bound `T` once the environment is known.
			binding := c.ctx.binding
			c.ctx.binding = true
			t = resolve_type(inout c, f.type)
			c.ctx.binding = binding
		} else {
			v := check_expr(inout c, f.default_value)
			t = default_type(c, v.type)
			#partial switch kind_of(c, t) {
			case .Void, .Untyped_Nil, .Untyped_Zero, .Tuple:
				err(inout c, f.default_value, "E0282", "cannot infer a type from this default value", "give the parameter a type")
				t = T_INVALID
			}
		}
		if t == T_VOID { t = T_INVALID }
		if f.names.count == 0 { append(inout params, Param{type = t, default = f.default_value, span = span_of(c, f.type), mode = type_mode.mode}) }
		for k in 0..<int(f.names.count) {
			at := node(c, f.names, k)
			p := Param{name = name_of(c, at), type = t, default = f.default_value, span = span_of(c, at), mode = type_mode.mode}
			if a, ok := mode_at(c, at); ok && !(typed && p.span.start == span_of(c, f.type).start) {
				if typed { error(inout c.sink, "E0308", a.span, "parameter mode given twice", "") }
				p.mode = a.mode
			}
			append(inout params, p)
		}
	}
	result := resolve_results(inout c, x)
	if c.ctx.foreign_sig {
		for i in 0..<len(params) {
			p := params[i]
			name := type_name(c, p.type)
			why := foreign_mismatch(c, p.type)
			if p.mode != .None { why = "C has no parameter modes; declare a raw pointer" }
			if kind_of(c, p.type) == .Array { why = "C passes arrays as pointers to their first element; use `[^]T`, or wrap the array in a struct" }
			if len(why) > 0 { help(error(inout c.sink, "E0308", p.span, fmt.aprintf("`%s` cannot be passed to C", name), "has no C counterpart"), inout c.sink, sink why) }
			// C passes structs by value, so the callee gets its own copy.
			if !is_scalar(c, p.type) { params[i].mode = .Sink }
		}
		why: String
		if kind_of(c, result) == .Array { why = "C cannot return arrays" } else if result != T_VOID { why = foreign_mismatch(c, result) }
		if len(why) > 0 {
			name, span := type_name(c, result), span_of(c, n)
			help(error(inout c.sink, "E0308", span, fmt.aprintf("`%s` cannot be returned from C", name), "has no C counterpart"), inout c.sink, sink why)
		}
	}
	return proc_type(inout c, params[:], result)
}

// A struct crosses over by value only if C's own declaration is at hand: the generated call goes
// through it, and the C compiler compares the two layouts.
@(private)
check_by_value :: proc(inout c: Checker, e: Entity_Id, t: Type_Id, span: Span) {
	if kind_of(c, t) != .Struct { return }
	declared := c.entities[c.types.all[t].entity]
	shown := type_name(c, t)
	name := declared.link_name if declared.link_name != "" else shown
	inst := c.entities[e].inst
	if c.insts[inst].c_source < 0 {
		link_name := c.insts[inst].link_name
		help(error(inout c.sink, "E0308", span, fmt.aprintf("`%s` can only be passed by value to C code of this package", shown), fmt.aprintf("`%s` is not defined in a vendored C file", link_name)), inout c.sink,
			"pass a pointer, or call a small wrapper in a `.c` file next to this one")
	} else if declared.link_name == "" && c_type_of(c.tree, c.entities[e].pkg, name) == "" {
		label(help(error(inout c.sink, "E0308", span, fmt.aprintf("cannot tell which C type `%s` stands for", shown), "needs the C declaration to check the layout"), inout c.sink,
			"name it as C does, or say so at its declaration: `@(link_name=\"struct point\")`"), inout c.sink, declared.span, "declared here")
	}
}

@(private)
resolve_results :: proc(inout c: Checker, x: tree.Proc_Type) -> Type_Id {
	types: [dynamic]Type_Id
	for i in 0..<int(x.results.count) {
		id := node(c, x.results, i)
		f, _ := data(c, id).(tree.Field)
		if f.type == 0 { unsupported(inout c, id, "results without a type"); return T_INVALID }
		if f.default_value != 0 { unsupported(inout c, f.default_value, "default values of results"); return T_INVALID }
		t := resolve_type(inout c, f.type)
		if t == T_INVALID { return T_INVALID }
		for _ in 0..<max(1, int(f.names.count)) { append(inout types, t) }
	}
	if len(types) == 0 { return T_VOID }
	return types[0] if len(types) == 1 else tuple_of(inout c, types[:])
}

@(private)
poly_name_only :: proc(c: Checker, f: tree.Field) -> bool {
	if _, ok := data(c, f.type).(tree.Typeid_Type); !ok { return false }
	for i in 0..<int(f.names.count) { if _, ok := data(c, node(c, f.names, i)).(tree.Poly_Type); ok { return true } }
	return false
}

@(private)
unquote :: proc(s: string) -> string { return s[1:len(s)-1] if len(s) >= 2 else s }
