package sema

import "core:fmt"
import "core:odin/ast"
import "core:slice"
import "core:strings"
import "tree"

Entity_Kind :: enum { Import, Bottom, Const, Type, Proc, Global, Builtin, Local }
State :: enum { Unresolved, Resolving, Resolved }

Entity :: struct {
	kind:       Entity_Kind,
	name:       string,
	cname:      string,
	span:       Span,
	pkg:        ^Package,
	ctx:        ^Ctx, // where the declaration's expressions are resolved
	state:      State,
	expr:       ^ast.Expr, // value
	type_expr:  ^ast.Expr,
	type:       ^Type,
	value:      ^Expr, // Const value, Global initializer
	target:     ^Package, // Import
	bottom:     string,   // Bottom: "std:fmt"
	local:      ^Local,
	builtin:    Builtin,
	lit:        ^ast.Proc_Lit,
	generic:    bool,
	inst:       ^Proc_Inst,
	insts:      map[string]^Type, // parametric struct instances
	is_foreign: bool,
	vendored:   bool, // foreign, from the package's own C sources
	link_name:  string,
	is_test:    bool,
	is_private: bool,
	file_only:  bool, // @(private="file")
	read_only:  bool, // @(rodata) global
}

Scope :: struct {
	parent:   ^Scope,
	names:    map[string]^Entity,
	boundary: bool, // a procedure body: locals beyond it are not visible
}

Loop :: struct {
	label:   string,
	stmt:    ^Stmt,
	is_loop: bool,
}

Ctx :: struct {
	c:           ^Checker,
	info:        ^Package_Info,
	file:        ^File,
	scope:       ^Scope,
	env:         map[string]^Type, // `$T` bindings
	inst:        ^Proc_Inst,
	unsafe:      int,
	foreign_sig: bool, // inside a foreign block, whose signatures are C's
	vendored:    bool,
	link_prefix: string, // of a foreign block
	all_private: bool,   // likewise
	loops:       [dynamic]Loop,
	in_defer:    bool,
	owner:       string, // cname that literals inside a default argument are named after
}

// Limits on what one program may ask of the compiler's own stack and memory.
MAX_DEPTH  :: 400 // nested expressions, types and blocks
MAX_GENERIC :: 100 // generic instantiations leading to one another
MAX_SIZE   :: i64(1)<<32 - 1 // of one value, the C backend's limit

Package_Info :: struct {
	pkg:      ^Package,
	cname:    string,
	entities: map[string]^Entity,
	order:    [dynamic]^Entity,
	imports:  map[^File]map[string]^Entity,
	insts:    [dynamic]^Proc_Inst, // everything this package's object code consists of
	have:     map[^Proc_Inst]bool,
	declared: bool,
}

Checker :: struct {
	sink:      ^Sink,
	debug:     bool,
	infos:     map[^Package]^Package_Info,
	builtins:  map[string]^Entity,
	instances: map[string]^Proc_Inst,
	depth:     int, // of nested expressions, types and blocks being checked
	structs:   int, // of nested parametric types being resolved
}

// Counts one more level of nesting. Every `enter` that succeeds needs a `leave`.
@(private)
enter :: proc(ctx: ^Ctx, n: ^ast.Node) -> bool {
	if ctx.c.depth >= MAX_DEPTH {
		help(err(ctx, n, "E0658", fmt.aprintf("code nested more than %d levels deep: not supported by Safe Odin", MAX_DEPTH), "too deep"), "name intermediate results, or move the inner part into a procedure")
		return false
	}
	ctx.c.depth += 1
	return true
}

@(private)
leave :: proc(ctx: ^Ctx) { ctx.c.depth -= 1 }

make_checker :: proc(sink: ^Sink, debug: bool) -> ^Checker {
	init_universe()
	c := new(Checker)
	c.sink, c.debug = sink, debug
	add :: proc(c: ^Checker, name: string, b: Builtin) { c.builtins[name] = new_clone(Entity{kind = .Builtin, name = name, builtin = b, state = .Resolved}) }
	add(c, "len", .Len);     add(c, "cap", .Cap);     add(c, "append", .Append); add(c, "pop", .Pop)
	add(c, "clear", .Clear); add(c, "clone", .Clone); add(c, "make", .Make);     add(c, "new", .New)
	add(c, "delete", .Delete); add(c, "free", .Free); add(c, "raw_data", .Raw_Data)
	add(c, "assert", .Assert); add(c, "panic", .Panic); add(c, "min", .Min); add(c, "max", .Max); add(c, "abs", .Abs)
	for name, t in builtin_types { c.builtins[name] = new_clone(Entity{kind = .Type, name = name, type = t, state = .Resolved}) }
	constant :: proc(c: ^Checker, name: string, e: Expr) { c.builtins[name] = new_clone(Entity{kind = .Const, name = name, type = e.type, value = new_clone(e), state = .Resolved}) }
	constant(c, "true",  {kind = .Const_Bool, type = t_bool, flag = true})
	constant(c, "false", {kind = .Const_Bool, type = t_bool})
	constant(c, "nil",   {kind = .Zero, type = t_untyped_nil})
	constant(c, "ODIN_DEBUG", {kind = .Const_Bool, type = t_bool, flag = debug})
	os_index := i128(0)
	when ODIN_OS == .Windows { os_index = 1 } else when ODIN_OS == .Darwin { os_index = 2 } else when ODIN_OS == .Linux { os_index = 3 }
	constant(c, "ODIN_OS", {kind = .Const_Int, type = t_os, int_val = os_index})
	return c
}

// Collects a package's declarations without looking into them. Everything else is resolved on
// demand, so a parent can use a child whose bodies were satisfied from the cache.
declare :: proc(c: ^Checker, p: ^Package) -> ^Package_Info {
	if info, ok := c.infos[p]; ok { return info }
	info := new(Package_Info)
	c.infos[p] = info
	info.pkg = p
	info.cname = path_cname(p)
	for file in p.files {
		names: map[string]^Entity
		for imp in p.imports[file] {
			e := new_clone(Entity{name = imp.name, span = imp.span, pkg = p, state = .Resolved})
			if imp.pkg != nil {
				e.kind, e.target = .Import, imp.pkg
				declare(c, imp.pkg)
			} else {
				e.kind, e.bottom = .Bottom, imp.bottom
				if std_package(imp.bottom) == "" {
					help(error(c.sink, "E0432", imp.span, fmt.aprintf("`%s` is not part of the safe standard library", imp.bottom), "not available in Safe Odin"),
						"available: std:fmt, std:thread, std:os, std:c")
				}
			}
			names[imp.name] = e
		}
		info.imports[file] = names
	}
	for file in p.files {
		ctx := new_clone(Ctx{c = c, info = info, file = file})
		for d in file.ast.decls { declare_stmt(ctx, d) }
	}
	return info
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
declare_stmt :: proc(ctx: ^Ctx, s: ^ast.Stmt) {
	#partial switch d in s.derived_stmt {
	case ^ast.Value_Decl: declare_values(ctx, d)
	case ^ast.Import_Decl, ^ast.Foreign_Import_Decl, ^ast.Package_Decl, ^ast.Empty_Stmt:
	case ^ast.Foreign_Block_Decl:
		inner := new_clone(ctx^)
		inner.foreign_sig = true
		inner.vendored = is_vendored(ctx.file, d.foreign_library)
		check_attributes(ctx, d.attributes[:], {"private", "link_prefix", "default_calling_convention"})
		_, inner.all_private = has_attribute(d.attributes[:], "private")
		inner.link_prefix, _ = has_attribute(d.attributes[:], "link_prefix")
		if abi, given := has_attribute(d.attributes[:], "default_calling_convention"); given && abi != "c" { unsupported(ctx, d, "calling conventions other than `c`") }
		if block, ok := d.body.derived.(^ast.Block_Stmt); ok {
			for x in block.stmts { declare_stmt(inner, x) }
		}
	case ^ast.When_Stmt:
		taken := when_branch(ctx, d)
		if taken == nil { return }
		if block, ok := taken.derived.(^ast.Block_Stmt); ok {
			for x in block.stmts { declare_stmt(ctx, x) }
		} else {
			declare_stmt(ctx, taken)
		}
	case: unsupported(ctx, s, "this declaration")
	}
}

// Whether a foreign block's library was imported from a `.c` file.
@(private)
is_vendored :: proc(file: ^File, library: ^ast.Expr) -> bool {
	id, ok := library.derived.(^ast.Ident)
	if !ok { return false }
	for d in file.ast.decls {
		imp := d.derived.(^ast.Foreign_Import_Decl) or_continue
		if imp.name == nil || imp.name.name != id.name { continue }
		for path in imp.fullpaths {
			if lit, is_lit := path.derived.(^ast.Basic_Lit); is_lit && strings.has_suffix(strings.trim(lit.tok.text, "\"`"), ".c") { return true }
		}
	}
	return false
}

@(private)
when_branch :: proc(ctx: ^Ctx, d: ^ast.When_Stmt) -> ^ast.Stmt {
	cond := check_expr(ctx, d.cond, t_bool)
	if cond.kind != .Const_Bool {
		if cond.kind != .Invalid { err(ctx, d.cond, "E0308", "`when` needs a constant condition", "not a constant boolean") }
		return nil
	}
	return d.body if cond.flag else d.else_stmt
}

@(private)
has_attribute :: proc(attributes: []^ast.Attribute, name: string) -> (value: string, found: bool) {
	for a in attributes {
		for e in a.elems {
			#partial switch x in e.derived {
			case ^ast.Ident: if x.name == name { return "", true }
			case ^ast.Field_Value:
				if id, ok := x.field.derived.(^ast.Ident); ok && id.name == name {
					if lit, is_lit := x.value.derived.(^ast.Basic_Lit); is_lit { return unquote(lit.tok.text), true }
					return "", true
				}
			}
		}
	}
	return
}

// An attribute that is not understood could change what the program means, so it is never skipped.
@(private)
check_attributes :: proc(ctx: ^Ctx, attributes: []^ast.Attribute, known: []string) {
	for a in attributes {
		for e in a.elems {
			name := e
			if fv, valued := e.derived.(^ast.Field_Value); valued { name = fv.field }
			id, ok := name.derived.(^ast.Ident)
			if ok && slice.contains(known, id.name) { continue }
			unsupported(ctx, e, fmt.aprintf("attribute `%s` here", id.name) if ok else "this attribute")
		}
	}
}

@(private)
declare_values :: proc(ctx: ^Ctx, d: ^ast.Value_Decl) {
	is_proc := false
	if len(d.values) > 0 { _, is_proc = d.values[0].derived.(^ast.Proc_Lit) }
	switch {
	case ctx.foreign_sig: check_attributes(ctx, d.attributes[:], {"private", "link_name"})
	case d.is_mutable:    check_attributes(ctx, d.attributes[:], {"private", "rodata"})
	case is_proc:         check_attributes(ctx, d.attributes[:], {"private", "test"})
	case:                 check_attributes(ctx, d.attributes[:], {"private"})
	}
	for name, i in d.names {
		id, ok := name.derived.(^ast.Ident)
		if !ok {
			unsupported(ctx, name, "this declaration name")
			continue
		}
		e := new(Entity)
		e.name = id.name
		e.span = tree.node_span(ctx.file, name)
		e.pkg = ctx.info.pkg
		e.ctx = ctx
		e.type_expr = d.type
		e.cname = fmt.aprintf("%s__%s", ctx.info.cname, component(id.name))
		if len(d.values) > 0 {
			if len(d.values) != len(d.names) {
				err(ctx, d, "E0308", "each declared name needs its own value here", "")
				return
			}
			e.expr = d.values[i]
		}
		scope: string
		scope, e.is_private = has_attribute(d.attributes[:], "private")
		e.file_only = scope == "file"
		e.is_private ||= ctx.all_private
		_, e.read_only  = has_attribute(d.attributes[:], "rodata")
		_, e.is_test    = has_attribute(d.attributes[:], "test")
		e.link_name, _  = has_attribute(d.attributes[:], "link_name")
		if d.is_mutable {
			e.kind = .Global
			if ctx.foreign_sig { unsupported(ctx, name, "foreign variables") }
		} else {
			classify(e, ctx)
			if ctx.foreign_sig {
				if e.kind == .Const { unsupported(ctx, name, "constants in a `foreign` block"); continue }
				if e.generic { unsupported(ctx, name, "generic declarations in a `foreign` block"); continue }
				if e.kind == .Proc && e.lit.body != nil {
					help(err(ctx, name, "E0308", fmt.aprintf("foreign procedure `%s` has a body", e.name), "the C library defines it"), "end the declaration with `---`")
				}
			}
		}
		if id.name == "_" { continue }
		key := id.name
		if e.file_only {
			// Known to its file only, so another file may use the same name for something else.
			key = file_key(ctx.file, id.name)
			e.cname = fmt.aprintf("%s__%s", ctx.info.cname, component(fmt.aprintf("%s.%s", id.name, ctx.file.name)))
		}
		if old, dup := ctx.info.entities[key]; dup {
			label(error(ctx.c.sink, "E0428", e.span, fmt.aprintf("the name `%s` is declared twice", id.name), "declared again here"), old.span, "first declared here")
			continue
		}
		ctx.info.entities[key] = e
		append(&ctx.info.order, e)
	}
}

@(private)
file_key :: proc(file: ^File, name: string) -> string {
	return strings.concatenate({name, "\x00", file.name})
}

@(private)
classify :: proc(e: ^Entity, ctx: ^Ctx) {
	e.kind = .Const
	#partial switch v in e.expr.derived {
	case ^ast.Proc_Lit:
		e.kind, e.lit = .Proc, v
		e.is_foreign, e.vendored = ctx.foreign_sig, ctx.vendored
		e.generic = is_generic(v.type)
	case ^ast.Struct_Type:
		e.kind = .Type
		e.generic = v.poly_params != nil
	case ^ast.Union_Type, ^ast.Enum_Type, ^ast.Distinct_Type, ^ast.Array_Type, ^ast.Dynamic_Array_Type, ^ast.Pointer_Type, ^ast.Multi_Pointer_Type,
	     ^ast.Proc_Type, ^ast.Helper_Type: e.kind = .Type
	}
}

@(private)
is_generic :: proc(t: ^ast.Proc_Type) -> bool {
	if t.generic { return true }
	mentions :: proc(e: ^ast.Expr) -> bool {
		if e == nil { return false }
		#partial switch x in e.derived {
		case ^ast.Poly_Type: return true
		case ^ast.Array_Type: return mentions(x.elem)
		case ^ast.Dynamic_Array_Type: return mentions(x.elem)
		case ^ast.Pointer_Type: return mentions(x.elem)
		case ^ast.Multi_Pointer_Type: return mentions(x.elem)
		case ^ast.Call_Expr: for a in x.args { if mentions(a) { return true } }
		case ^ast.Proc_Type: return is_generic(x)
		}
		return false
	}
	if t.params != nil {
		for f in t.params.list {
			if mentions(f.type) { return true }
			for n in f.names { if mentions(n) { return true } }
		}
	}
	return false
}

// Diagnostics.

@(private)
err :: proc(ctx: ^Ctx, n: ^ast.Node, code, message: string, label_text := "") -> ^Diagnostic {
	return error(ctx.c.sink, code, tree.node_span(ctx.file, n), message, label_text)
}

@(private)
unsupported :: proc(ctx: ^Ctx, n: ^ast.Node, what: string) {
	err(ctx, n, "E0658", fmt.aprintf("%s: not supported by Safe Odin yet", what), "unsupported")
}

@(private)
need_unsafe :: proc(ctx: ^Ctx, n: ^ast.Node, what, label_text: string) -> bool {
	if ctx.unsafe > 0 { return true }
	help(err(ctx, n, "E0133", fmt.aprintf("%s requires an `unsafe` block", what), label_text), "wrap the operation in `unsafe { ... }` and uphold its safety requirements by hand")
	return false
}

@(private)
bad :: proc(ctx: ^Ctx, n: ^ast.Node) -> ^Expr {
	return new_clone(Expr{kind = .Invalid, type = t_invalid, span = tree.node_span(ctx.file, n)})
}

// Names.

@(private)
lookup :: proc(ctx: ^Ctx, name: string, at: ^ast.Node) -> ^Entity {
	crossed := false
	for s := ctx.scope; s != nil; s = s.parent {
		if e, ok := s.names[name]; ok {
			if crossed && e.kind == .Local {
				help(err(ctx, at, "E0434", fmt.aprintf("procedure literals cannot capture the local `%s`", name), "belongs to the enclosing procedure"), "pass it as a parameter")
				return new_clone(Entity{kind = .Const, name = name, span = e.span, type = t_invalid, value = bad(ctx, at), state = .Resolved})
			}
			return e
		}
		crossed ||= s.boundary
	}
	if e, ok := ctx.info.imports[ctx.file][name]; ok { return e }
	if e, ok := ctx.info.entities[file_key(ctx.file, name)]; ok { return e }
	if e, ok := ctx.info.entities[name]; ok { return e }
	if e, ok := ctx.c.builtins[name]; ok { return e }
	for e in ctx.info.order {
		if e.file_only && e.name == name {
			label(err(ctx, at, "E0603", fmt.aprintf("`%s` is private to another file of this package", name), "private"), e.span, "declared private here")
			return e
		}
	}
	return nil
}

@(private)
undeclared :: proc(ctx: ^Ctx, n: ^ast.Node, name: string) {
	d := err(ctx, n, "E0425", fmt.aprintf("undeclared name `%s`", name), "not found in this scope")
	if name == "transmute" || name == "context" { note(d, "not part of Safe Odin") }
}

// Resolves an identifier or `pkg.name` to a declaration, following aliases.
@(private)
entity_of :: proc(ctx: ^Ctx, n: ^ast.Expr, quiet := false) -> ^Entity {
	e: ^Entity
	#partial switch x in n.derived {
	case ^ast.Paren_Expr: return entity_of(ctx, x.expr, quiet)
	case ^ast.Ident:
		if _, is_poly := ctx.env[x.name]; is_poly { return nil }
		e = lookup(ctx, x.name, n)
	case ^ast.Selector_Expr:
		id, is_ident := x.expr.derived.(^ast.Ident)
		if !is_ident { return nil }
		base := lookup(ctx, id.name, id)
		if base == nil { return nil }
		#partial switch base.kind {
		case .Import:
			found, ok := declare(ctx.c, base.target).entities[x.field.name]
			if !ok {
				if !quiet { err(ctx, x.field, "E0425", fmt.aprintf("`%s` is not declared in package `%s`", x.field.name, tree_path(base.target)), "not found in this package") }
				return nil
			}
			if found.is_private {
				if !quiet { label(err(ctx, x.field, "E0603", fmt.aprintf("`%s` is private to package `%s`", x.field.name, tree_path(base.target)), "private"), found.span, "declared private here") }
				return nil
			}
			e = found
		case .Bottom: e = std_member(ctx, base, x, quiet)
		case: return nil
		}
	case: return nil
	}
	if e != nil && e.kind == .Const { resolve(ctx.c, e) }
	return e
}

@(private)
std_member :: proc(ctx: ^Ctx, base: ^Entity, x: ^ast.Selector_Expr, quiet: bool) -> ^Entity {
	builtin :: proc(name: string, b: Builtin) -> ^Entity { return new_clone(Entity{kind = .Builtin, name = name, builtin = b, state = .Resolved}) }
	type :: proc(name: string, t: ^Type) -> ^Entity { return new_clone(Entity{kind = .Type, name = name, type = t, state = .Resolved}) }
	name := x.field.name
	switch std_package(base.bottom) {
	case "fmt":
		switch name {
		case "print", "println", "printf", "printfln", "eprint", "eprintln", "eprintf", "eprintfln": return builtin(name, .Print)
		}
	case "thread":
		switch name {
		case "spawn":  return builtin(name, .Spawn)
		case "join":   return builtin(name, .Join)
		case "Thread": return type(name, t_thread)
		}
	case "os": if name == "exit" { return builtin(name, .Exit) }
	case "c":  if t, ok := c_types[name]; ok { return type(name, t) }
	case: return nil // the import itself was reported
	}
	if !quiet { err(ctx, x.field, "E0425", fmt.aprintf("`%s` is not declared in package `%s`", name, base.bottom), "not found in this package") }
	return nil
}

// Resolves a declaration's type, value or signature.
resolve :: proc(c: ^Checker, e: ^Entity) {
	switch e.state {
	case .Resolved: return
	case .Resolving:
		if e.type == nil {
			error(c.sink, "E0391", e.span, fmt.aprintf("`%s` is defined in terms of itself", e.name), "cycle")
			e.type = t_invalid
			e.value = new_clone(Expr{kind = .Invalid, type = t_invalid, span = e.span})
		}
		return
	case .Unresolved:
	}
	e.state = .Resolving
	defer e.state = .Resolved
	ctx := e.ctx
	switch e.kind {
	case .Import, .Bottom, .Builtin, .Local:
	case .Type:
		if e.generic { return }
		resolve_named_type(ctx, e, e.expr, e.name, e.cname, nil)
	case .Proc:
		if e.generic { return }
		saved := ctx.foreign_sig
		ctx.foreign_sig = e.is_foreign
		e.type = resolve_signature(ctx, e.lit.type)
		ctx.foreign_sig = saved
		e.inst = new_clone(Proc_Inst{entity = e, pkg = e.pkg, name = e.name, cname = e.cname, type = e.type, lit = e.lit, outer = ctx, span = e.span, is_foreign = e.is_foreign})
		if e.is_foreign {
			e.inst.link_name = e.link_name if e.link_name != "" else strings.concatenate({ctx.link_prefix, e.name})
			e.inst.vendored = e.vendored
			e.inst.c_source = c_source_of(e.pkg, e.inst.link_name) if e.vendored else -1
			for p in e.type.params { check_by_value(c, e, p.type, p.span) }
			check_by_value(c, e, e.type.result, e.span)
			e.inst.checked = true
		}
	case .Const:
		target := entity_of(ctx, e.expr, true)
		if target != nil && target != e && target.kind != .Const && target.kind != .Global && target.kind != .Local {
			if target.kind == .Import || target.kind == .Bottom {
				err(ctx, e.expr, "E0423", "a package cannot be used as a value", "re-export its declarations one by one")
				e.type, e.value = t_invalid, bad(ctx, e.expr)
				return
			}
			// An alias takes on the identity of what it names; this is how packages re-export.
			keep := e^
			resolve(c, target)
			e^ = target^
			e.name, e.span, e.is_private, e.state = keep.name, keep.span, keep.is_private, .Resolving
			if target.generic { e.insts = target.insts; alias_of[e] = target }
			return
		}
		if is_type(ctx, e.expr) {
			e.kind = .Type
			e.type = resolve_type(ctx, e.expr)
			return
		}
		hint := resolve_type(ctx, e.type_expr) if e.type_expr != nil else nil
		v := check_expr(ctx, e.expr, hint)
		if hint != nil { v = convert(ctx, v, hint) }
		if v.kind != .Invalid && !is_constant(v) {
			err(ctx, e.expr, "E0435", fmt.aprintf("the value of constant `%s` is not a compile-time constant", e.name), "evaluated at run time")
			v = bad(ctx, e.expr)
		}
		e.value, e.type = v, v.type
	case .Global:
		if e.type_expr != nil { e.type = resolve_type(ctx, e.type_expr) }
		if e.expr != nil {
			v := check_expr(ctx, e.expr, e.type)
			v = convert(ctx, v, e.type if e.type != nil else default_type(v.type))
			if v.kind != .Invalid && !is_static(v) { err(ctx, e.expr, "E0435", "a global's initial value must be a compile-time constant", "evaluated at run time") }
			e.value, e.type = v, v.type
		}
		if is_pending(e.type) {
			error(c.sink, "E0391", e.span, fmt.aprintf("the type `%s` of this global depends on the global itself", e.type.name), "cycle")
			e.type = t_invalid
			e.value = nil
		} else if needs_drop(e.type) || has_borrow(e.type) {
			help(error(c.sink, "E0277", e.span, fmt.aprintf("a global cannot own or borrow memory: `%s`", e.type.name), "never dropped, and visible to every thread"),
				"create the value in `main` and pass it down")
		}
	}
}

// Generic aliases share the instances of the declaration they name.
@(private) alias_of: map[^Entity]^Entity

@(private)
is_constant :: proc(e: ^Expr) -> bool {
	#partial switch e.kind {
	case .Const_Int, .Const_Float, .Const_Bool, .Const_String, .Zero: return true
	}
	return false
}

@(private)
is_static :: proc(e: ^Expr) -> bool {
	if e == nil || is_constant(e) || e.kind == .Proc { return true }
	if e.kind == .Wrap { return is_static(e.a) }
	if e.kind == .Aggregate && (e.type.kind == .Struct || e.type.kind == .Array) {
		for x in e.list { if !is_static(x) { return false } }
		return true
	}
	return false
}

// Checks every body of a package and collects what its object code needs.
check_package :: proc(c: ^Checker, p: ^Package) -> ^Package_Info {
	info := declare(c, p)
	for e in info.order {
		resolve(c, e)
		if e.kind == .Proc && e.pkg == p && !e.generic && e.inst != nil { require_inst(info, e.inst) }
		if e.is_test && (e.kind != .Proc || e.generic || len(e.type.params) > 0 || e.type.result.kind != .Void) {
			help(error(c.sink, "E0308", e.span, fmt.aprintf("test `%s` has the wrong signature", e.name), "takes no parameters and returns nothing"), "declare it as `@(test) name :: proc() { ... }`")
		}
	}
	for i := 0; i < len(info.insts); i += 1 {
		inst := info.insts[i]
		if !inst.checked { check_body(c, inst) }
		for d in inst.deps { require_inst(info, d) }
	}
	return info
}

@(private)
require_inst :: proc(info: ^Package_Info, inst: ^Proc_Inst) {
	if info.have[inst] { return }
	info.have[inst] = true
	append(&info.insts, inst)
}

tests_of :: proc(info: ^Package_Info) -> []^Entity {
	out: [dynamic]^Entity
	for e in info.order { if e.is_test && e.kind == .Proc { append(&out, e) } }
	return out[:]
}

find_main :: proc(info: ^Package_Info) -> ^Entity {
	e, ok := info.entities["main"]
	return e if ok && e.kind == .Proc && !e.generic && len(e.type.params) == 0 && e.type.result.kind == .Void else nil
}

// Types.

@(private)
is_type :: proc(ctx: ^Ctx, n: ^ast.Expr) -> bool {
	#partial switch x in n.derived {
	case ^ast.Array_Type, ^ast.Dynamic_Array_Type, ^ast.Pointer_Type, ^ast.Multi_Pointer_Type, ^ast.Struct_Type, ^ast.Union_Type,
	     ^ast.Enum_Type, ^ast.Proc_Type, ^ast.Distinct_Type, ^ast.Map_Type, ^ast.Bit_Set_Type, ^ast.Matrix_Type, ^ast.Typeid_Type,
	     ^ast.Helper_Type, ^ast.Poly_Type, ^ast.Fixed_Capacity_Dynamic_Array_Type, ^ast.Bit_Field_Type: return true
	case ^ast.Paren_Expr: return is_type(ctx, x.expr)
	case ^ast.Ident:
		if _, ok := ctx.env[x.name]; ok { return true }
		e := entity_of(ctx, n, true)
		return e != nil && e.kind == .Type
	case ^ast.Selector_Expr:
		e := entity_of(ctx, n, true)
		return e != nil && e.kind == .Type
	case ^ast.Call_Expr:
		e := entity_of(ctx, x.expr, true)
		return e != nil && e.kind == .Type && e.generic
	}
	return false
}

resolve_type :: proc(ctx: ^Ctx, n: ^ast.Expr) -> ^Type {
	if !enter(ctx, n) { return t_invalid }
	defer leave(ctx)
	return resolve_type_inner(ctx, n)
}

// Whether the backend can lay out a value of this type.
@(private)
check_size :: proc(ctx: ^Ctx, span: Span, t: ^Type) -> bool {
	if size, _ := layout(t); size <= MAX_SIZE { return true }
	error(ctx.c.sink, "E0308", span, fmt.aprintf("values of type `%s` are too large", t.name), "limited to 4 GiB")
	return false
}

@(private)
resolve_type_inner :: proc(ctx: ^Ctx, n: ^ast.Expr) -> ^Type {
	raw :: proc(ctx: ^Ctx, n: ^ast.Expr, name: string) { if !ctx.foreign_sig { need_unsafe(ctx, n, fmt.aprintf("raw pointer type `%s`", name), "raw pointers are not tracked by the borrow checker") } }
	#partial switch x in n.derived {
	case ^ast.Paren_Expr: return resolve_type(ctx, x.expr)
	case ^ast.Ident, ^ast.Selector_Expr:
		if id, ok := n.derived.(^ast.Ident); ok {
			if t, bound := ctx.env[id.name]; bound { return t }
			if e := lookup(ctx, id.name, n); e == nil {
				undeclared(ctx, n, id.name)
				return t_invalid
			}
		}
		errors := error_count(ctx.c.sink)
		e := entity_of(ctx, n)
		if e == nil {
			if error_count(ctx.c.sink) == errors { err(ctx, n, "E0412", "expected a type", "not a type") }
			return t_invalid
		}
		if e.kind != .Type {
			label(err(ctx, n, "E0412", fmt.aprintf("`%s` is not a type", e.name), "expected a type"), e.span, "declared here")
			return t_invalid
		}
		if e.generic {
			err(ctx, n, "E0107", fmt.aprintf("parametric type `%s` needs its type arguments", e.name), fmt.aprintf("write `%s(...)`", e.name))
			return t_invalid
		}
		resolve(ctx.c, e)
		if is_raw(e.type) { raw(ctx, n, e.type.name) }
		return e.type
	case ^ast.Pointer_Type:
		raw(ctx, n, "^T")
		return pointer_to(resolve_type(ctx, x.elem))
	case ^ast.Multi_Pointer_Type:
		raw(ctx, n, "[^]T")
		return multi_pointer_to(resolve_type(ctx, x.elem))
	case ^ast.Array_Type:
		if x.tag != nil { unsupported(ctx, n, "tagged array types"); return t_invalid }
		elem := resolve_type(ctx, x.elem)
		if elem.kind == .Invalid { return t_invalid }
		if x.len == nil { return slice_of(elem) }
		if u, ok := x.len.derived.(^ast.Unary_Expr); ok && u.op.kind == .Question {
			err(ctx, x.len, "E0308", "`[?]T` needs an array literal to take its length from", "length unknown")
			return t_invalid
		}
		count := check_expr(ctx, x.len, t_int)
		if count.kind == .Invalid { return t_invalid }
		if count.kind != .Const_Int || count.int_val < 0 || count.int_val > 1<<40 {
			err(ctx, x.len, "E0308", "array length must be a non-negative integer constant", "not a valid length")
			return t_invalid
		}
		t := array_of(elem, i64(count.int_val))
		return t if check_size(ctx, tree.node_span(ctx.file, n), t) else t_invalid
	case ^ast.Dynamic_Array_Type:
		if x.tag != nil { unsupported(ctx, n, "tagged array types"); return t_invalid }
		elem := resolve_type(ctx, x.elem)
		return t_invalid if elem.kind == .Invalid else dynamic_of(elem)
	case ^ast.Proc_Type:
		if is_generic(x) { unsupported(ctx, n, "generic procedure types"); return t_invalid }
		return resolve_signature(ctx, x)
	case ^ast.Helper_Type: return resolve_type(ctx, x.type)
	case ^ast.Struct_Type, ^ast.Union_Type, ^ast.Enum_Type:
		e := new_clone(Entity{kind = .Type, name = "anonymous", pkg = ctx.info.pkg, ctx = ctx, span = tree.node_span(ctx.file, n), state = .Resolving})
		name := "struct{...}"
		if _, ok := n.derived.(^ast.Union_Type); ok { name = "union{...}" }
		if _, ok := n.derived.(^ast.Enum_Type); ok { name = "enum{...}" }
		cname := fmt.aprintf("%s__%s__anon%d", ctx.info.cname, component(ctx.file.name), n.pos.offset)
		if len(ctx.env) > 0 && ctx.inst != nil { cname = fmt.aprintf("%s__in__%s", cname, ctx.inst.cname) }
		resolve_named_type(ctx, e, n, name, cname, nil)
		e.state = .Resolved
		return e.type
	case ^ast.Call_Expr:
		e := entity_of(ctx, x.expr)
		if e != nil && e.kind == .Type && e.generic { return instantiate_struct(ctx, x, e) }
		err(ctx, n, "E0412", "expected a type", "this is not a parametric type")
		return t_invalid
	case ^ast.Map_Type:       unsupported(ctx, n, "`map`")
	case ^ast.Bit_Set_Type:   unsupported(ctx, n, "`bit_set`")
	case ^ast.Matrix_Type:    unsupported(ctx, n, "`matrix`")
	case ^ast.Distinct_Type:  unsupported(ctx, n, "`distinct`")
	case ^ast.Typeid_Type:    unsupported(ctx, n, "run-time `typeid`")
	case ^ast.Bit_Field_Type: unsupported(ctx, n, "`bit_field`")
	case ^ast.Poly_Type:      err(ctx, n, "E0412", "`$T` can only appear in a procedure's or struct's parameters", "not allowed here")
	case ^ast.Ellipsis:       unsupported(ctx, n, "variadic parameters")
	case: err(ctx, n, "E0412", "expected a type", "not a type")
	}
	return t_invalid
}

@(private)
resolve_named_type :: proc(ctx: ^Ctx, e: ^Entity, n: ^ast.Expr, name, cname: string, args: []^Type) {
	seen_name :: proc(ctx: ^Ctx, seen: ^map[string]Span, name: string, span: Span) {
		if old, dup := seen[name]; dup { label(error(ctx.c.sink, "E0428", span, fmt.aprintf("the name `%s` is declared twice", name), "declared again here"), old, "first declared here") }
		seen[name] = span
	}
	#partial switch x in n.derived {
	case ^ast.Struct_Type:
		if x.is_raw_union || x.is_packed || x.align != nil || x.min_field_align != nil || x.max_field_align != nil { unsupported(ctx, n, "struct layout directives") }
		// Publish the type first, so fields can refer back to it through a dynamic array.
		t := intern({kind = .Struct, name = name, cname = cname, entity = e, args = args})
		e.type = t
		t.pending = true
		fields: [dynamic]Field
		seen: map[string]Span
		if x.fields != nil {
			for f in x.fields.list {
				if .Using in f.flags || .Subtype in f.flags { unsupported(ctx, f, "`using` fields") }
				ft := resolve_type(ctx, f.type)
				for fname in f.names {
					id, ok := fname.derived.(^ast.Ident)
					if !ok { continue }
					span := tree.node_span(ctx.file, fname)
					seen_name(ctx, &seen, id.name, span)
					append(&fields, Field{id.name, ft, span})
				}
			}
		}
		t.fields, t.pending = fields[:], false
		reject_infinite(ctx, e, t)
	case ^ast.Union_Type:
		if x.poly_params != nil || x.align != nil || x.kind == .shared_nil { unsupported(ctx, n, "this kind of union") }
		t := intern({kind = .Union, name = name, cname = cname, entity = e, no_nil = x.kind == .no_nil})
		e.type = t
		t.pending = true
		variants: [dynamic]^Type
		for v in x.variants {
			vt := resolve_type(ctx, v)
			for old in variants { if old == vt && vt.kind != .Invalid { err(ctx, v, "E0428", fmt.aprintf("duplicate union variant `%s`", vt.name), "already a variant") } }
			append(&variants, vt)
		}
		if t.no_nil && len(variants) < 2 { err(ctx, n, "E0308", "a `#no_nil` union needs at least two variants", "") }
		t.variants, t.pending = variants[:], false
		reject_infinite(ctx, e, t)
	case ^ast.Enum_Type:
		t := intern({kind = .Enum, name = name, cname = cname, entity = e, bits = 64, signed = true})
		e.type = t
		if x.base_type != nil {
			base := resolve_type(ctx, x.base_type)
			if base.kind == .Int { t.bits, t.signed = base.bits, base.signed } else if base.kind != .Invalid { err(ctx, x.base_type, "E0308", "an enum's backing type must be an integer", "") }
		}
		members: [dynamic]Enum_Member
		seen: map[string]Span
		next := i128(0)
		// Later members may be defined in terms of earlier ones.
		ectx := new_clone(ctx^)
		ectx.scope = new_clone(Scope{parent = ctx.scope})
		for f in x.fields {
			id: ^ast.Ident
			#partial switch y in f.derived {
			case ^ast.Ident: id = y
			case ^ast.Field_Value:
				id, _ = y.field.derived.(^ast.Ident)
				v := check_expr(ectx, y.value, t_int)
				if v.kind == .Const_Int { next = v.int_val } else if v.kind != .Invalid { err(ctx, y.value, "E0435", "enum values must be integer constants", "") }
			}
			if id == nil { continue }
			seen_name(ctx, &seen, id.name, tree.node_span(ctx.file, f))
			if !fits(next, t) { err(ctx, f, "E0308", fmt.aprintf("enum value %d does not fit its backing type", next), "") }
			append(&members, Enum_Member{id.name, next})
			value := new_clone(Expr{kind = .Const_Int, type = t_untyped_int, int_val = next})
			ectx.scope.names[id.name] = new_clone(Entity{kind = .Const, name = id.name, type = value.type, value = value, state = .Resolved})
			next += 1
		}
		t.members = members[:]
	case ^ast.Distinct_Type:
		unsupported(ctx, n, "`distinct`")
		e.type = t_invalid
	case: e.type = resolve_type(ctx, n)
	}
}

@(private)
reject_infinite :: proc(ctx: ^Ctx, e: ^Entity, t: ^Type) {
	visited: [dynamic]^Type
	if contains_by_value(t, t, &visited) {
		help(error(ctx.c.sink, "E0072", e.span, fmt.aprintf("`%s` contains itself and would have infinite size", t.name), "recursive without indirection"), "store the inner values in a `[dynamic]` array")
		t.fields, t.variants = nil, nil
	} else if !check_size(ctx, e.span, t) {
		t.fields, t.variants = nil, nil
	}
}

@(private)
resolve_signature :: proc(ctx: ^Ctx, n: ^ast.Proc_Type) -> ^Type {
	params: [dynamic]Param
	if n.params != nil {
		for f in n.params.list {
			type_mode: tree.Annotation
			typed := false
			if f.type != nil { type_mode, typed = ctx.file.annotations.modes[f.type.pos.offset] }
			t: ^Type
			if f.type != nil {
				if poly_name_only(f) {
					// `$T: typeid` binds a type and passes nothing at run time.
					continue
				}
				for name in f.names {
					if _, poly := name.derived.(^ast.Poly_Type); poly { unsupported(ctx, name, "compile-time value parameters") }
				}
				t = resolve_type(ctx, strip_poly(f.type))
			} else {
				v := check_expr(ctx, f.default_value)
				t = default_type(v.type)
			}
			if t.kind == .Void { t = t_invalid }
			for i in 0..<max(1, len(f.names)) {
				name: ^ast.Expr = f.names[i] if i < len(f.names) else f.type
				p := Param{type = t, default = f.default_value, span = tree.node_span(ctx.file, name)}
				if i >= len(f.names) {
					if typed { p.mode = type_mode.mode }
					append(&params, p)
					continue
				}
				if id, ok := name.derived.(^ast.Ident); ok { p.name = id.name }
				if typed { p.mode = type_mode.mode }
				if a, ok := tree.mode_at(ctx.file, name); ok && !(typed && name.pos.offset == f.type.pos.offset) {
					if typed { error(ctx.c.sink, "E0308", a.span, "parameter mode given twice", "") }
					p.mode = a.mode
				}
				append(&params, p)
			}
			if .Ellipsis in f.flags || .C_Vararg in f.flags { unsupported(ctx, f, "variadic parameters") }
		}
	}
	result := resolve_results(ctx, n)
	if ctx.foreign_sig {
		for &p in params {
			why := foreign_mismatch(p.type)
			if p.mode != .None { why = "C has no parameter modes; declare a raw pointer" }
			if p.type.kind == .Array { why = "C passes arrays as pointers to their first element; use `[^]T`, or wrap the array in a struct" }
			if why != "" { help(error(ctx.c.sink, "E0308", p.span, fmt.aprintf("`%s` cannot be passed to C", p.type.name), "has no C counterpart"), why) }
			// C passes structs by value, so the callee gets its own copy.
			if !is_scalar(p.type) { p.mode = .Sink }
		}
		why := "C cannot return arrays" if result.kind == .Array else "" if result.kind == .Void else foreign_mismatch(result)
		if why != "" { help(error(ctx.c.sink, "E0308", tree.node_span(ctx.file, n), fmt.aprintf("`%s` cannot be returned from C", result.name), "has no C counterpart"), why) }
	}
	return proc_type(params[:], result)
}

// A struct crosses over by value only if C's own declaration is at hand: the generated call goes
// through it, and the C compiler compares the two layouts.
@(private)
check_by_value :: proc(c: ^Checker, e: ^Entity, t: ^Type, span: Span) {
	if t.kind != .Struct { return }
	name := t.entity.link_name if t.entity.link_name != "" else t.name
	if e.inst.c_source < 0 {
		help(error(c.sink, "E0308", span, fmt.aprintf("`%s` can only be passed by value to C code of this package", t.name), fmt.aprintf("`%s` is not defined in a vendored C file", e.inst.link_name)),
			"pass a pointer, or call a small wrapper in a `.c` file next to this one")
	} else if t.entity.link_name == "" && c_type_of(e.pkg, name) == "" {
		label(help(error(c.sink, "E0308", span, fmt.aprintf("cannot tell which C type `%s` stands for", t.name), "needs the C declaration to check the layout"),
			"name it as C does, or say so at its declaration: `@(link_name=\"struct point\")`"), t.entity.span, "declared here")
	}
}

@(private)
resolve_results :: proc(ctx: ^Ctx, n: ^ast.Proc_Type) -> ^Type {
	if n.results == nil { return t_void }
	types: [dynamic]^Type
	for f in n.results.list {
		if f.type == nil { unsupported(ctx, f, "results without a type"); return t_invalid }
		t := resolve_type(ctx, f.type)
		if t.kind == .Invalid { return t_invalid }
		for _ in 0..<max(1, len(f.names)) { append(&types, t) }
	}
	if len(types) == 0 { return t_void }
	return types[0] if len(types) == 1 else tuple_of(types[:])
}

@(private)
poly_name_only :: proc(f: ^ast.Field) -> bool {
	if f.type == nil { return false }
	if _, ok := f.type.derived.(^ast.Typeid_Type); !ok { return false }
	for n in f.names { if _, ok := n.derived.(^ast.Poly_Type); ok { return true } }
	return false
}

// `$T` in a parameter's type means the bound `T` once the environment is known.
@(private)
strip_poly :: proc(e: ^ast.Expr) -> ^ast.Expr {
	#partial switch x in e.derived {
	case ^ast.Poly_Type: return x.type
	case ^ast.Array_Type:
		y := new_clone(x^); y.elem = strip_poly(x.elem); y.derived = y; y.derived_expr = y; return y
	case ^ast.Dynamic_Array_Type:
		y := new_clone(x^); y.elem = strip_poly(x.elem); y.derived = y; y.derived_expr = y; return y
	case ^ast.Pointer_Type:
		y := new_clone(x^); y.elem = strip_poly(x.elem); y.derived = y; y.derived_expr = y; return y
	case ^ast.Call_Expr:
		y := new_clone(x^)
		y.args = slice.clone(x.args)
		for &a in y.args { a = strip_poly(a) }
		y.derived = y; y.derived_expr = y
		return y
	case ^ast.Proc_Type:
		y := new_clone(x^)
		strip_list :: proc(l: ^ast.Field_List) -> ^ast.Field_List {
			if l == nil { return nil }
			m := new_clone(l^)
			m.list = slice.clone(l.list)
			for &f in m.list { g := new_clone(f^); if f.type != nil { g.type = strip_poly(f.type) }; f = g }
			return m
		}
		y.params, y.results, y.generic = strip_list(x.params), strip_list(x.results), false
		y.derived = y; y.derived_expr = y
		return y
	}
	return e
}

@(private)
unquote :: proc(s: string) -> string {
	return s[1:len(s)-1] if len(s) >= 2 else strings.clone(s)
}
