package sema

import "core:fmt"
import "core:slice"
import "core:strings"
import "tree"

Node_Id :: tree.Node_Id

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
	expr:       Node_Id, // value
	type_expr:  Node_Id,
	type:       ^Type,
	value:      ^Expr, // Const value, Global initializer
	target:     ^Package, // Import, and Bottom if part of it is written in Safe Odin
	bottom:     string,   // Bottom: "std:fmt"
	local:      ^Local,
	builtin:    Builtin,
	real:       string, // Builtin under another name: its own
	lit:        tree.Proc_Lit, // of a Proc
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
	stmt:    Node_Id, // 0 if `break` passes it by
	kind:    Stmt_Kind,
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
	binding:     bool, // in a parameter's type, where `$T` may stand
	owner:       string, // cname that literals inside a default argument are named after
	defaulting:  ^Defaulting,
}

// The default arguments being filled in, innermost first.
Defaulting :: struct {
	inst:  ^Proc_Inst,
	index: int,
	outer: ^Defaulting,
	count: ^int, // so far, for the outermost call
}

// Limits on what one program may ask of the compiler's own stack and memory.
MAX_DEPTH  :: 400 // nested expressions, types and blocks
MAX_GENERIC :: 100 // generic instantiations leading to one another
MAX_DEFAULTS :: 4096 // default arguments that one call leads to
MAX_MAP_VALUE :: i64(1)<<24 // the program holds one zero value for lookups that find nothing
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
	unsized:   [dynamic]Unsized,
}

// A type that was used before all of its parts were known.
@(private)
Unsized :: struct {
	type: ^Type,
	span: Span,
}

// Counts one more level of nesting. Every `enter` that succeeds needs a `leave`.
@(private)
enter :: proc(ctx: ^Ctx, n: Node_Id) -> bool {
	if ctx.c.depth >= MAX_DEPTH {
		help(err(ctx, n, "E0658", fmt.aprintf("code nested more than %d levels deep: not supported by Safe Odin", MAX_DEPTH), "too deep"), ctx.c.sink, "name intermediate results, or move the inner part into a procedure")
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
	add(c, "new_clone", .New); add(c, "clamp", .Clamp)
	add(c, "delete_key", .Delete_Key); add(c, "delete", .Delete); add(c, "free", .Free); add(c, "raw_data", .Raw_Data)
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
	arch_index := i128(0)
	when ODIN_ARCH == .amd64 { arch_index = 1 } else when ODIN_ARCH == .arm64 { arch_index = 2 }
	constant(c, "ODIN_ARCH", {kind = .Const_Int, type = t_arch, int_val = arch_index})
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
			if imp.pkg != nil { declare(c, imp.pkg) }
			if imp.bottom == "" || imp.pkg != nil && std_package(imp.bottom) == "" {
				e.kind, e.target = .Import, imp.pkg
			} else {
				e.kind, e.bottom, e.target = .Bottom, imp.bottom, imp.pkg
				if p.library && std_package(imp.bottom) == "" {
					help(error(c.sink, "E0101", imp.span, fmt.aprintf("sibling reference forbidden: `%s`", imp.bottom), "packages of `std:` cannot see one another"), c.sink,
						"available to them: std:fmt, std:thread, std:os, std:c, as far as the compiler provides them")
				} else if std_package(imp.bottom) == "" {
					help(error(c.sink, "E0432", imp.span, fmt.aprintf("`%s` is not part of the safe standard library", imp.bottom), "not available in Safe Odin"), c.sink,
						"available: std:fmt, std:strings, std:mem, std:fs, std:os, std:thread, std:c")
				}
			}
			names[imp.name] = e
		}
		info.imports[file] = names
	}
	for file in p.files {
		ctx := new_clone(Ctx{c = c, info = info, file = file})
		for r in file.refused { error(c.sink, "E0658", r.span, fmt.aprintf("%s: not supported by Safe Odin yet", r.what), "unsupported") }
		for d in tree.nodes(file, file.syntax.decls) { declare_stmt(ctx, d) }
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
declare_stmt :: proc(ctx: ^Ctx, s: Node_Id) {
	#partial switch d in data(ctx, s) {
	case tree.Value_Decl: declare_values(ctx, s, d)
	case tree.Import_Decl, tree.Foreign_Import_Decl, tree.Empty_Stmt:
	case tree.Foreign_Block_Decl:
		inner := new_clone(ctx^)
		inner.foreign_sig = true
		inner.vendored = is_vendored(ctx, d.library)
		check_attributes(ctx, d.attributes, {"private", "link_prefix", "default_calling_convention"})
		_, inner.all_private = has_attribute(ctx, d.attributes, "private")
		inner.link_prefix, _ = has_attribute(ctx, d.attributes, "link_prefix")
		if abi, given := has_attribute(ctx, d.attributes, "default_calling_convention"); given && abi != "c" { unsupported(ctx, s, "calling conventions other than `c`") }
		if block, ok := data(ctx, d.body).(tree.Block_Stmt); ok {
			for x in nodes(ctx, block.stmts) { declare_stmt(inner, x) }
		}
	case tree.When_Stmt:
		taken := when_branch(ctx, d)
		if taken == 0 { return }
		if block, ok := data(ctx, taken).(tree.Block_Stmt); ok {
			for x in nodes(ctx, block.stmts) { declare_stmt(ctx, x) }
		} else {
			declare_stmt(ctx, taken)
		}
	case: unsupported(ctx, s, "this declaration")
	}
}

// Whether a foreign block's library was imported from a `.c` file.
@(private)
is_vendored :: proc(ctx: ^Ctx, library: Node_Id) -> bool {
	name := name_of(ctx, library)
	if name == "" { return false }
	for d in nodes(ctx, ctx.file.syntax.decls) {
		imp := data(ctx, d).(tree.Foreign_Import_Decl) or_continue
		if name_of(ctx, imp.name) != name { continue }
		for path in nodes(ctx, imp.paths) {
			if lit, is_lit := data(ctx, path).(tree.Basic_Lit); is_lit && strings.has_suffix(strings.trim(lit.text, "\"`"), ".c") { return true }
		}
	}
	return false
}

@(private)
when_branch :: proc(ctx: ^Ctx, d: tree.When_Stmt) -> Node_Id {
	cond := check_expr(ctx, d.cond, t_bool)
	if cond.kind != .Const_Bool {
		if cond.kind != .Invalid { err(ctx, d.cond, "E0308", "`when` needs a constant condition", "not a constant boolean") }
		return 0
	}
	return d.body if cond.flag else d.else_stmt
}

@(private)
has_attribute :: proc(ctx: ^Ctx, attributes: tree.List, name: string) -> (value: string, found: bool) {
	for e in nodes(ctx, attributes) {
		#partial switch x in data(ctx, e) {
		case tree.Ident: if x.name == name { return "", true }
		case tree.Field_Value:
			if name_of(ctx, x.field) != name { continue }
			if lit, is_lit := data(ctx, x.value).(tree.Basic_Lit); is_lit { return unquote(lit.text), true }
			return "", true
		}
	}
	return
}

// An attribute that is not understood could change what the program means, so it is never skipped.
@(private)
check_attributes :: proc(ctx: ^Ctx, attributes: tree.List, known: []string) {
	for e in nodes(ctx, attributes) {
		at := e
		if fv, valued := data(ctx, e).(tree.Field_Value); valued { at = fv.field }
		name := name_of(ctx, at)
		if name != "" && slice.contains(known, name) { continue }
		unsupported(ctx, e, fmt.aprintf("attribute `%s` here", name) if name != "" else "this attribute")
	}
}

@(private)
declare_values :: proc(ctx: ^Ctx, n: Node_Id, d: tree.Value_Decl) {
	names, values := nodes(ctx, d.names), nodes(ctx, d.values)
	is_proc := false
	if len(values) > 0 { _, is_proc = data(ctx, values[0]).(tree.Proc_Lit) }
	switch {
	case ctx.foreign_sig: check_attributes(ctx, d.attributes, {"private", "link_name"})
	case d.is_mutable:    check_attributes(ctx, d.attributes, {"private", "rodata"})
	case is_proc:         check_attributes(ctx, d.attributes, {"private", "test"})
	case:                 check_attributes(ctx, d.attributes, {"private"})
	}
	for at, i in names {
		name := name_of(ctx, at)
		if name == "" {
			unsupported(ctx, at, "this declaration name")
			continue
		}
		e := new(Entity)
		e.name = name
		e.span = span_of(ctx, at)
		e.pkg = ctx.info.pkg
		e.ctx = ctx
		e.type_expr = d.type
		e.cname = fmt.aprintf("%s__%s", ctx.info.cname, component(name))
		if len(values) > 0 {
			if len(values) != len(names) {
				err(ctx, n, "E0308", "each declared name needs its own value here", "")
				return
			}
			e.expr = values[i]
		}
		scope: string
		scope, e.is_private = has_attribute(ctx, d.attributes, "private")
		e.file_only = scope == "file"
		e.is_private ||= ctx.all_private
		_, e.read_only  = has_attribute(ctx, d.attributes, "rodata")
		_, e.is_test    = has_attribute(ctx, d.attributes, "test")
		e.link_name, _  = has_attribute(ctx, d.attributes, "link_name")
		if d.is_mutable {
			e.kind = .Global
			if ctx.foreign_sig { unsupported(ctx, at, "foreign variables") }
		} else {
			classify(e, ctx)
			if ctx.foreign_sig {
				if e.kind == .Const { unsupported(ctx, at, "constants in a `foreign` block"); continue }
				if e.generic { unsupported(ctx, at, "generic declarations in a `foreign` block"); continue }
				if e.kind == .Proc && e.lit.body != 0 {
					help(err(ctx, at, "E0308", fmt.aprintf("foreign procedure `%s` has a body", e.name), "the C library defines it"), ctx.c.sink, "end the declaration with `---`")
				}
			}
		}
		if name == "_" { continue }
		key := name
		if e.file_only {
			// Known to its file only, so another file may use the same name for something else.
			key = file_key(ctx.file, name)
			e.cname = fmt.aprintf("%s__%s", ctx.info.cname, component(fmt.aprintf("%s.%s", name, ctx.file.name)))
		}
		if old, dup := ctx.info.entities[key]; dup {
			label(error(ctx.c.sink, "E0428", e.span, fmt.aprintf("the name `%s` is declared twice", name), "declared again here"), ctx.c.sink, old.span, "first declared here")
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
	#partial switch v in data(ctx, e.expr) {
	case tree.Proc_Lit:
		e.kind, e.lit = .Proc, v
		e.is_foreign, e.vendored = ctx.foreign_sig, ctx.vendored
		e.generic = is_generic(ctx, signature(ctx, v))
	case tree.Struct_Type:
		e.kind = .Type
		e.generic = v.generic
	case tree.Union_Type, tree.Enum_Type, tree.Distinct_Type, tree.Array_Type, tree.Dynamic_Array_Type, tree.Map_Type, tree.Pointer_Type, tree.Multi_Pointer_Type,
	     tree.Proc_Type, tree.Helper_Type: e.kind = .Type
	}
}

@(private)
is_generic :: proc(ctx: ^Ctx, t: tree.Proc_Type) -> bool {
	if t.generic { return true }
	for id in nodes(ctx, t.params) {
		f := data(ctx, id).(tree.Field)
		if is_generic_type(ctx, f.type) { return true }
		for n in nodes(ctx, f.names) { if is_generic_type(ctx, n) { return true } }
	}
	return false
}

// The signature of a procedure literal of this file.
@(private)
signature :: proc(ctx: ^Ctx, lit: tree.Proc_Lit) -> tree.Proc_Type { return data(ctx, lit.type).(tree.Proc_Type) }

// The syntax tree of the file at hand.

@(private) data    :: proc(ctx: ^Ctx, n: Node_Id) -> tree.Data { return tree.data(ctx.file, n) }
@(private) nodes   :: proc(ctx: ^Ctx, l: tree.List) -> []Node_Id { return tree.nodes(ctx.file, l) }
@(private) name_of :: proc(ctx: ^Ctx, n: Node_Id) -> string { return tree.name_of(ctx.file, n) }
@(private) span_of :: proc(ctx: ^Ctx, n: Node_Id) -> Span { return tree.node_span(ctx.file, n) }

@(private)
unparen :: proc(ctx: ^Ctx, n: Node_Id) -> Node_Id {
	n := n
	for {
		p := data(ctx, n).(tree.Paren_Expr) or_break
		n = p.expr
	}
	return n
}

// Diagnostics.

@(private)
err :: proc(ctx: ^Ctx, n: Node_Id, code, message: string, label_text := "") -> Diag_Id {
	return error(ctx.c.sink, code, span_of(ctx, n), message, label_text)
}

@(private)
unsupported :: proc(ctx: ^Ctx, n: Node_Id, what: string) {
	err(ctx, n, "E0658", fmt.aprintf("%s: not supported by Safe Odin yet", what), "unsupported")
}

@(private)
need_unsafe :: proc(ctx: ^Ctx, n: Node_Id, what, label_text: string) -> bool {
	if ctx.unsafe > 0 { return true }
	help(err(ctx, n, "E0133", fmt.aprintf("%s requires an `unsafe` block", what), label_text), ctx.c.sink, "wrap the operation in `unsafe { ... }` and uphold its safety requirements by hand")
	return false
}

@(private)
bad :: proc(ctx: ^Ctx, n: Node_Id) -> ^Expr {
	return new_clone(Expr{kind = .Invalid, type = t_invalid, span = span_of(ctx, n)})
}

// Names.

@(private)
lookup :: proc(ctx: ^Ctx, name: string, at: Node_Id) -> ^Entity {
	crossed := false
	for s := ctx.scope; s != nil; s = s.parent {
		if e, ok := s.names[name]; ok {
			if crossed && e.kind == .Local {
				help(err(ctx, at, "E0434", fmt.aprintf("procedure literals cannot capture the local `%s`", name), "belongs to the enclosing procedure"), ctx.c.sink, "pass it as a parameter")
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
			label(err(ctx, at, "E0603", fmt.aprintf("`%s` is private to another file of this package", name), "private"), ctx.c.sink, e.span, "declared private here")
			return e
		}
	}
	return nil
}

@(private)
undeclared :: proc(ctx: ^Ctx, n: Node_Id, name: string) {
	d := err(ctx, n, "E0425", fmt.aprintf("undeclared name `%s`", name), "not found in this scope")
	if name == "transmute" || name == "context" { note(d, ctx.c.sink, "not part of Safe Odin") }
}

// Resolves an identifier or `pkg.name` to a declaration, following aliases.
@(private)
entity_of :: proc(ctx: ^Ctx, n: Node_Id, quiet := false) -> ^Entity {
	e: ^Entity
	#partial switch x in data(ctx, n) {
	case tree.Paren_Expr: return entity_of(ctx, x.expr, quiet)
	case tree.Ident:
		if _, is_poly := ctx.env[x.name]; is_poly { return nil }
		e = lookup(ctx, x.name, n)
	case tree.Selector_Expr:
		package_name := name_of(ctx, x.expr)
		if package_name == "" { return nil }
		base := lookup(ctx, package_name, x.expr)
		if base == nil { return nil }
		#partial switch base.kind {
		case .Import: e = package_member(ctx, base.target, x.field, quiet)
		case .Bottom: e = std_member(ctx, base, x, quiet)
		case: return nil
		}
	case: return nil
	}
	if e != nil && e.kind == .Const { resolve(ctx.c, e) }
	return e
}

@(private)
package_member :: proc(ctx: ^Ctx, p: ^Package, field: Node_Id, quiet: bool) -> ^Entity {
	name := name_of(ctx, field)
	found, ok := declare(ctx.c, p).entities[name]
	if !ok {
		if !quiet { err(ctx, field, "E0425", fmt.aprintf("`%s` is not declared in package `%s`", name, tree_path(p)), "not found in this package") }
		return nil
	}
	if found.is_private {
		if !quiet { label(err(ctx, field, "E0603", fmt.aprintf("`%s` is private to package `%s`", name, tree_path(p)), "private"), ctx.c.sink, found.span, "declared private here") }
		return nil
	}
	return found
}

// What the compiler provides itself comes first, then what the package declares.
@(private)
std_member :: proc(ctx: ^Ctx, base: ^Entity, x: tree.Selector_Expr, quiet: bool) -> ^Entity {
	builtin :: proc(name: string, b: Builtin) -> ^Entity { return new_clone(Entity{kind = .Builtin, name = name, builtin = b, state = .Resolved}) }
	type :: proc(name: string, t: ^Type) -> ^Entity { return new_clone(Entity{kind = .Type, name = name, type = t, state = .Resolved}) }
	name := name_of(ctx, x.field)
	switch std_package(base.bottom) {
	case "fmt":
		switch name {
		case "print", "println", "printf", "printfln", "eprint", "eprintln", "eprintf", "eprintfln": return builtin(name, .Print)
		case "aprint", "aprintln", "aprintf", "aprintfln", "tprint", "tprintln", "tprintf", "tprintfln": return builtin(name, .Text)
		case "sbprint", "sbprintln", "sbprintf", "sbprintfln": return builtin(name, .Print_To)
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
	if base.target != nil { return package_member(ctx, base.target, x.field, quiet) }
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
		e.type = resolve_signature(ctx, e.lit.type, signature(ctx, e.lit))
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
			if e.kind == .Builtin && e.real == "" { e.real = target.name }
			e.name, e.span, e.is_private, e.state = keep.name, keep.span, keep.is_private, .Resolving
			if target.generic { e.insts = target.insts; alias_of[e] = target }
			return
		}
		if is_type(ctx, e.expr) {
			e.kind = .Type
			e.type = resolve_type(ctx, e.expr)
			return
		}
		hint := resolve_type(ctx, e.type_expr) if e.type_expr != 0 else nil
		v := check_expr(ctx, e.expr, hint)
		if hint != nil { v = convert(ctx, v, hint) }
		if v.kind != .Invalid && !is_constant(v) {
			err(ctx, e.expr, "E0435", fmt.aprintf("the value of constant `%s` is not a compile-time constant", e.name), "evaluated at run time")
			v = bad(ctx, e.expr)
		}
		e.value, e.type = v, v.type
	case .Global:
		if e.type_expr != 0 { e.type = resolve_type(ctx, e.type_expr) }
		if e.expr != 0 {
			v := check_expr(ctx, e.expr, e.type)
			v = convert(ctx, v, e.type if e.type != nil else default_type(v.type))
			if v.kind != .Invalid && !is_static(v) { err(ctx, e.expr, "E0435", "a global's initial value must be a compile-time constant", "evaluated at run time") }
			e.value, e.type = v, v.type
		}
		if is_pending(e.type) {
			error(c.sink, "E0391", e.span, fmt.aprintf("the type `%s` of this global depends on the global itself", e.type.name), "cycle")
			e.type = t_invalid
			e.value = nil
		} else if is_unfit_for_global(e.type) {
			help(error(c.sink, "E0277", e.span, fmt.aprintf("a global cannot own or borrow memory: `%s`", e.type.name), "never dropped, and visible to every thread"), ctx.c.sink,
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
		if e.kind == .Proc && e.pkg == p && !e.generic && e.inst != nil {
			require_inst(info, e.inst)
			check_defaults(e)
		}
		if e.is_test && (e.kind != .Proc || e.generic || len(e.type.params) > 0 || e.type.result.kind != .Void) {
			help(error(c.sink, "E0308", e.span, fmt.aprintf("test `%s` has the wrong signature", e.name), "takes no parameters and returns nothing"), c.sink, "declare it as `@(test) name :: proc() { ... }`")
		}
	}
	for i := 0; i < len(info.insts); i += 1 {
		inst := info.insts[i]
		if !inst.checked { check_body(c, inst) }
		for d in inst.deps { require_inst(info, d) }
	}
	for u in c.unsized { check_size(&Ctx{c = c}, u.span, u.type) }
	clear(&c.unsized)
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
is_type :: proc(ctx: ^Ctx, n: Node_Id) -> bool {
	#partial switch x in data(ctx, n) {
	case tree.Array_Type, tree.Dynamic_Array_Type, tree.Map_Type, tree.Pointer_Type, tree.Multi_Pointer_Type, tree.Struct_Type, tree.Union_Type,
	     tree.Enum_Type, tree.Proc_Type, tree.Distinct_Type, tree.Typeid_Type,
	     tree.Helper_Type, tree.Poly_Type, tree.Unsupported_Type: return true
	case tree.Paren_Expr: return is_type(ctx, x.expr)
	case tree.Ident:
		if _, ok := ctx.env[x.name]; ok { return true }
		e := entity_of(ctx, n, true)
		return e != nil && e.kind == .Type
	case tree.Selector_Expr:
		e := entity_of(ctx, n, true)
		return e != nil && e.kind == .Type
	case tree.Call_Expr:
		e := entity_of(ctx, x.expr, true)
		return e != nil && e.kind == .Type && e.generic
	}
	return false
}

resolve_type :: proc(ctx: ^Ctx, n: Node_Id) -> ^Type {
	if !enter(ctx, n) { return t_invalid }
	defer leave(ctx)
	return resolve_type_inner(ctx, n)
}

// Whether the backend can lay out a value of this type.
@(private)
check_size :: proc(ctx: ^Ctx, span: Span, t: ^Type) -> bool {
	size, _ := layout(t.elem if t.kind == .Map else t)
	if is_pending(t) { append(&ctx.c.unsized, Unsized{t, span}) }
	if t.kind == .Map {
		if size <= MAX_MAP_VALUE { return true }
		help(error(ctx.c.sink, "E0308", span, fmt.aprintf("the values of `%s` are too large", t.name), "limited to 16 MiB in a map"), ctx.c.sink, "store them in a `[dynamic]` array")
		return false
	}
	if size <= MAX_SIZE { return true }
	error(ctx.c.sink, "E0308", span, fmt.aprintf("values of type `%s` are too large", t.name), "limited to 4 GiB")
	return false
}

@(private)
resolve_type_inner :: proc(ctx: ^Ctx, n: Node_Id) -> ^Type {
	raw :: proc(ctx: ^Ctx, n: Node_Id, name: string) { if !ctx.foreign_sig { need_unsafe(ctx, n, fmt.aprintf("raw pointer type `%s`", name), "raw pointers are not tracked by the borrow checker") } }
	#partial switch x in data(ctx, n) {
	case tree.Paren_Expr: return resolve_type(ctx, x.expr)
	case tree.Ident, tree.Selector_Expr:
		if id, ok := data(ctx, n).(tree.Ident); ok {
			if t, bound := ctx.env[id.name]; bound { return t }
			if e := lookup(ctx, id.name, n); e == nil {
				undeclared(ctx, n, id.name)
				return t_invalid
			}
		}
		errors := error_count(ctx.c.sink^)
		e := entity_of(ctx, n)
		if e == nil {
			if error_count(ctx.c.sink^) == errors { err(ctx, n, "E0412", "expected a type", "not a type") }
			return t_invalid
		}
		if e.kind != .Type {
			label(err(ctx, n, "E0412", fmt.aprintf("`%s` is not a type", e.name), "expected a type"), ctx.c.sink, e.span, "declared here")
			return t_invalid
		}
		if e.generic {
			err(ctx, n, "E0107", fmt.aprintf("parametric type `%s` needs its type arguments", e.name), fmt.aprintf("write `%s(...)`", e.name))
			return t_invalid
		}
		resolve(ctx.c, e)
		if is_raw(e.type) { raw(ctx, n, e.type.name) }
		return e.type
	case tree.Pointer_Type:
		raw(ctx, n, "^T")
		return pointer_to(resolve_type(ctx, x.elem))
	case tree.Multi_Pointer_Type:
		raw(ctx, n, "[^]T")
		return multi_pointer_to(resolve_type(ctx, x.elem))
	case tree.Array_Type:
		elem := resolve_type(ctx, x.elem)
		if elem.kind == .Invalid { return t_invalid }
		if x.len == 0 { return slice_of(elem) }
		if u, ok := data(ctx, x.len).(tree.Unary_Expr); ok && u.op == .Question {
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
		return t if check_size(ctx, span_of(ctx, n), t) else t_invalid
	case tree.Dynamic_Array_Type:
		elem := resolve_type(ctx, x.elem)
		return t_invalid if elem.kind == .Invalid else dynamic_of(elem)
	case tree.Map_Type:
		key, value := resolve_type(ctx, x.key), resolve_type(ctx, x.value)
		if key.kind == .Invalid || value.kind == .Invalid { return t_invalid }
		if !is_pending(key) && !is_key(key) {
			help(err(ctx, x.key, "E0277", fmt.aprintf("`%s` cannot be the key of a map", key.name), "its values cannot be compared for being the same"), ctx.c.sink,
				"use integers, runes, booleans, enums, text, or arrays and structs of these")
			return t_invalid
		}
		if is_pending(key) { err(ctx, x.key, "E0391", fmt.aprintf("`%s` is a map's key while it is still being defined", key.name), "cycle"); return t_invalid }
		t := map_of(key, value)
		return t if check_size(ctx, span_of(ctx, n), t) else t_invalid
	case tree.Proc_Type:
		if !ctx.binding && is_generic(ctx, x) { unsupported(ctx, n, "generic procedure types"); return t_invalid }
		return resolve_signature(ctx, n, x)
	case tree.Helper_Type: return resolve_type(ctx, x.type)
	case tree.Struct_Type, tree.Union_Type, tree.Enum_Type:
		e := new_clone(Entity{kind = .Type, name = "anonymous", pkg = ctx.info.pkg, ctx = ctx, span = span_of(ctx, n), state = .Resolving})
		name := "struct{...}"
		if _, ok := data(ctx, n).(tree.Union_Type); ok { name = "union{...}" }
		if _, ok := data(ctx, n).(tree.Enum_Type); ok { name = "enum{...}" }
		cname := fmt.aprintf("%s__%s__anon%d", ctx.info.cname, component(ctx.file.name), span_of(ctx, n).start)
		if len(ctx.env) > 0 && ctx.inst != nil { cname = fmt.aprintf("%s__in__%s", cname, ctx.inst.cname) }
		resolve_named_type(ctx, e, n, name, cname, nil)
		e.state = .Resolved
		return e.type
	case tree.Call_Expr:
		e := entity_of(ctx, x.expr)
		if e != nil && e.kind == .Type && e.generic { return instantiate_struct(ctx, n, nodes(ctx, x.args), e) }
		err(ctx, n, "E0412", "expected a type", "this is not a parametric type")
		return t_invalid
	case tree.Unsupported_Type: unsupported(ctx, n, x.what)
	case tree.Distinct_Type:    unsupported(ctx, n, "`distinct` outside of a type's declaration")
	case tree.Typeid_Type:      unsupported(ctx, n, "run-time `typeid`")
	case tree.Poly_Type:
		if t, bound := ctx.env[x.name]; bound && ctx.binding { return t }
		err(ctx, n, "E0412", "`$T` can only appear in a procedure's or struct's parameters", "not allowed here")
	case: err(ctx, n, "E0412", "expected a type", "not a type")
	}
	return t_invalid
}

@(private)
resolve_named_type :: proc(ctx: ^Ctx, e: ^Entity, n: Node_Id, name, cname: string, args: []^Type) {
	seen_name :: proc(ctx: ^Ctx, seen: ^map[string]Span, name: string, span: Span) {
		if old, dup := seen[name]; dup { label(error(ctx.c.sink, "E0428", span, fmt.aprintf("the name `%s` is declared twice", name), "declared again here"), ctx.c.sink, old, "first declared here") }
		seen[name] = span
	}
	#partial switch x in data(ctx, n) {
	case tree.Struct_Type:
		// Publish the type first, so fields can refer back to it through a dynamic array.
		t := intern({kind = .Struct, name = name, cname = cname, entity = e, args = args})
		e.type = t
		t.pending = true
		fields: [dynamic]Field
		seen: map[string]Span
		for id in nodes(ctx, x.fields) {
			f := data(ctx, id).(tree.Field)
			ft := resolve_type(ctx, f.type)
			for at in nodes(ctx, f.names) {
				fname, span := name_of(ctx, at), span_of(ctx, at)
				if fname == "" { continue }
				seen_name(ctx, &seen, fname, span)
				append(&fields, Field{fname, ft, span})
			}
		}
		t.fields, t.pending = fields[:], false
		reject_infinite(ctx, e, t)
	case tree.Union_Type:
		t := intern({kind = .Union, name = name, cname = cname, entity = e, no_nil = x.no_nil})
		e.type = t
		t.pending = true
		variants: [dynamic]^Type
		for v in nodes(ctx, x.variants) {
			vt := resolve_type(ctx, v)
			for old in variants { if old == vt && vt.kind != .Invalid { err(ctx, v, "E0428", fmt.aprintf("duplicate union variant `%s`", vt.name), "already a variant") } }
			append(&variants, vt)
		}
		if t.no_nil && len(variants) < 2 { err(ctx, n, "E0308", "a `#no_nil` union needs at least two variants", "") }
		t.variants, t.pending = variants[:], false
		reject_infinite(ctx, e, t)
	case tree.Enum_Type:
		t := intern({kind = .Enum, name = name, cname = cname, entity = e, bits = 64, signed = true})
		e.type = t
		if x.base_type != 0 {
			base := resolve_type(ctx, x.base_type)
			if base.kind == .Int { t.bits, t.signed = base.bits, base.signed } else if base.kind != .Invalid { err(ctx, x.base_type, "E0308", "an enum's backing type must be an integer", "") }
		}
		members: [dynamic]Enum_Member
		seen: map[string]Span
		next := i128(0)
		// Later members may be defined in terms of earlier ones.
		ectx := new_clone(ctx^)
		ectx.scope = new_clone(Scope{parent = ctx.scope})
		for f in nodes(ctx, x.fields) {
			member := name_of(ctx, f)
			if y, valued := data(ctx, f).(tree.Field_Value); valued {
				member = name_of(ctx, y.field)
				v := check_expr(ectx, y.value, t_int)
				if v.kind == .Const_Int { next = v.int_val } else if v.kind != .Invalid { err(ctx, y.value, "E0435", "enum values must be integer constants", "") }
			}
			if member == "" { continue }
			seen_name(ctx, &seen, member, span_of(ctx, f))
			if !fits(next, t) { err(ctx, f, "E0308", fmt.aprintf("enum value %d does not fit its backing type", next), "") }
			append(&members, Enum_Member{member, next})
			value := new_clone(Expr{kind = .Const_Int, type = t_untyped_int, int_val = next})
			ectx.scope.names[member] = new_clone(Entity{kind = .Const, name = member, type = value.type, value = value, state = .Resolved})
			next += 1
		}
		t.members = members[:]
	case tree.Distinct_Type:
		base := resolve_type(ctx, x.type)
		e.type = t_invalid
		if base.kind == .Int || base.kind == .Float {
			e.type = intern({kind = base.kind, name = name, cname = cname, entity = e, bits = base.bits, signed = base.signed})
		} else if base.kind != .Invalid { unsupported(ctx, n, "`distinct` types that are not numbers") }
	case: e.type = resolve_type(ctx, n)
	}
}

@(private)
reject_infinite :: proc(ctx: ^Ctx, e: ^Entity, t: ^Type) {
	visited: [dynamic]^Type
	if contains_by_value(t, t, &visited) {
		help(error(ctx.c.sink, "E0072", e.span, fmt.aprintf("`%s` contains itself and would have infinite size", t.name), "recursive without indirection"), ctx.c.sink, "store the inner values in a `[dynamic]` array")
		t.fields, t.variants = nil, nil
	} else if !check_size(ctx, e.span, t) {
		t.fields, t.variants = nil, nil
	}
}

@(private)
resolve_signature :: proc(ctx: ^Ctx, n: Node_Id, x: tree.Proc_Type) -> ^Type {
	params: [dynamic]Param
	for field in nodes(ctx, x.params) {
		f := data(ctx, field).(tree.Field)
		if poly_name_only(ctx, f) { continue } // `$T: typeid` binds a type and passes nothing at run time
		names := nodes(ctx, f.names)
		type_mode, typed := tree.mode_at(ctx.file, f.type)
		t: ^Type
		if f.type != 0 {
			for name in names {
				if _, poly := data(ctx, name).(tree.Poly_Type); poly { unsupported(ctx, name, "compile-time value parameters") }
			}
			// `$T` in a parameter's type means the bound `T` once the environment is known.
			binding := ctx.binding
			ctx.binding = true
			t = resolve_type(ctx, f.type)
			ctx.binding = binding
		} else {
			t = default_type(check_expr(ctx, f.default_value).type)
			#partial switch t.kind {
			case .Void, .Untyped_Nil, .Untyped_Zero, .Tuple:
				err(ctx, f.default_value, "E0282", "cannot infer a type from this default value", "give the parameter a type")
				t = t_invalid
			}
		}
		if t.kind == .Void { t = t_invalid }
		if len(names) == 0 { append(&params, Param{type = t, default = f.default_value, span = span_of(ctx, f.type), mode = type_mode.mode}) }
		for at in names {
			p := Param{name = name_of(ctx, at), type = t, default = f.default_value, span = span_of(ctx, at), mode = type_mode.mode}
			if a, ok := tree.mode_at(ctx.file, at); ok && !(typed && p.span.start == span_of(ctx, f.type).start) {
				if typed { error(ctx.c.sink, "E0308", a.span, "parameter mode given twice", "") }
				p.mode = a.mode
			}
			append(&params, p)
		}
	}
	result := resolve_results(ctx, x)
	if ctx.foreign_sig {
		for &p in params {
			why := foreign_mismatch(p.type)
			if p.mode != .None { why = "C has no parameter modes; declare a raw pointer" }
			if p.type.kind == .Array { why = "C passes arrays as pointers to their first element; use `[^]T`, or wrap the array in a struct" }
			if why != "" { help(error(ctx.c.sink, "E0308", p.span, fmt.aprintf("`%s` cannot be passed to C", p.type.name), "has no C counterpart"), ctx.c.sink, why) }
			// C passes structs by value, so the callee gets its own copy.
			if !is_scalar(p.type) { p.mode = .Sink }
		}
		why := "C cannot return arrays" if result.kind == .Array else "" if result.kind == .Void else foreign_mismatch(result)
		if why != "" { help(error(ctx.c.sink, "E0308", span_of(ctx, n), fmt.aprintf("`%s` cannot be returned from C", result.name), "has no C counterpart"), ctx.c.sink, why) }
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
		help(error(c.sink, "E0308", span, fmt.aprintf("`%s` can only be passed by value to C code of this package", t.name), fmt.aprintf("`%s` is not defined in a vendored C file", e.inst.link_name)), c.sink,
			"pass a pointer, or call a small wrapper in a `.c` file next to this one")
	} else if t.entity.link_name == "" && c_type_of(e.pkg, name) == "" {
		label(help(error(c.sink, "E0308", span, fmt.aprintf("cannot tell which C type `%s` stands for", t.name), "needs the C declaration to check the layout"), c.sink,
			"name it as C does, or say so at its declaration: `@(link_name=\"struct point\")`"), c.sink, t.entity.span, "declared here")
	}
}

@(private)
resolve_results :: proc(ctx: ^Ctx, x: tree.Proc_Type) -> ^Type {
	types: [dynamic]^Type
	for id in nodes(ctx, x.results) {
		f := data(ctx, id).(tree.Field)
		if f.type == 0 { unsupported(ctx, id, "results without a type"); return t_invalid }
		if f.default_value != 0 { unsupported(ctx, f.default_value, "default values of results"); return t_invalid }
		t := resolve_type(ctx, f.type)
		if t.kind == .Invalid { return t_invalid }
		for _ in 0..<max(1, int(f.names.count)) { append(&types, t) }
	}
	if len(types) == 0 { return t_void }
	return types[0] if len(types) == 1 else tuple_of(types[:])
}

@(private)
poly_name_only :: proc(ctx: ^Ctx, f: tree.Field) -> bool {
	if _, ok := data(ctx, f.type).(tree.Typeid_Type); !ok { return false }
	for n in nodes(ctx, f.names) { if _, ok := data(ctx, n).(tree.Poly_Type); ok { return true } }
	return false
}

@(private)
unquote :: proc(s: string) -> string {
	return s[1:len(s)-1] if len(s) >= 2 else strings.clone(s)
}
