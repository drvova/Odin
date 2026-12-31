// Stage 0 of the bootstrap: writes Safe Odin source as stock Odin, so that a stock compiler can
// build the first `odin`. Only the notation changes, never what the program does:
//
//   proc(in a: T, inout b: T, sink c: T)    proc(a: T, b: ^T, c: T)      uses of `b` become `b^`
//   f(in x, inout y, sink z)                f(x, &y, z)
//   for inout x in list                     for &x in list
//   unsafe { ... }                          { ... }
//   String, String{}, String(sink bytes)    string, "", string(bytes[:])
//   clone(x)                                boot.clone(x)
//   import "std:fs"                         import "safe:fs", the translation of src/library/fs
//
// Nothing is freed: the program that comes out lives in one arena, for one compile. Source without
// any of these notations comes out as it went in.
//
// Usage: bootstrap <safe_odin/src> <output directory> <directory of this file>
package bootstrap

import "core:fmt"
import "core:odin/ast"
import "core:odin/parser"
import "core:odin/tokenizer"
import "core:os"
import "core:slice"
import "core:strings"

Edit :: struct { at, remove: int, insert: string, order: int }

Mode :: enum { None, In, Inout, Sink }

File :: struct {
	path:  string,
	src:   string, // without the annotations
	modes: map[int]Mode, // by the offset of the token they stand in front of
	edits: [dynamic]Edit,
	lent:  map[string]bool, // the `inout` parameters of the procedure being walked
	boot:  bool,
}

failed := false

complain :: proc(f: ^File, n: ast.Node, message: string) {
	fmt.eprintfln("%s:%d:%d: %s", f.path, n.pos.line, n.pos.column, message)
	failed = true
}

edit :: proc(f: ^File, at, remove: int, insert: string) { append(&f.edits, Edit{at, remove, insert, len(f.edits)}) }

mode_applies :: proc(prev, next: tokenizer.Token_Kind) -> bool {
	#partial switch prev {
	case .Open_Paren, .Comma, .Eq, .Return, .Open_Brace, .Colon, .Switch, .For:
	case: return false
	}
	#partial switch next {
	case .Ident: return true
	case .Open_Bracket, .Pointer, .Dollar, .Map, .Proc, .Struct, .Union, .Enum, .Distinct: return prev == .Colon || prev == .Open_Paren || prev == .Comma
	}
	return false
}

// Blanks the annotations, and notes what they apply to.
lift :: proc(f: ^File, src: string) {
	t: tokenizer.Tokenizer
	t.flags = {.Insert_Semicolon}
	tokenizer.init(&t, src, f.path, proc(pos: tokenizer.Pos, msg: string, args: ..any) {})
	toks: [dynamic]tokenizer.Token
	for {
		tok := tokenizer.scan(&t)
		if tok.kind == .Comment { continue }
		append(&toks, tok)
		if tok.kind == .EOF { break }
	}
	bytes := transmute([]u8)strings.clone(src)
	for tok, i in toks {
		if tok.kind == .EOF { break }
		prev := toks[i-1].kind if i > 0 else tokenizer.Token_Kind.Semicolon
		next := toks[i+1]
		mode := Mode.None
		if tok.kind == .In && (prev == .Open_Paren || prev == .Comma || prev == .Colon) { mode = .In }
		if tok.kind == .Ident {
			switch tok.text {
			case "inout": if mode_applies(prev, next.kind) { mode = .Inout }
			case "sink":  if mode_applies(prev, next.kind) { mode = .Sink }
			case "unsafe":
				#partial switch prev {
				case .Semicolon, .Open_Brace, .Close_Brace, .Colon, .Do, .Defer:
					if next.kind == .Open_Brace { slice.fill(bytes[tok.pos.offset:][:len(tok.text)], ' ') }
				}
			}
		}
		if mode == .None { continue }
		slice.fill(bytes[tok.pos.offset:][:len(tok.text)], ' ')
		f.modes[next.pos.offset] = mode
	}
	f.src = string(bytes)
}

walk_all :: proc(f: ^File, nodes: []$T) { for n in nodes { walk(f, n) } }

walk :: proc(f: ^File, n: ^ast.Node) {
	if n == nil { return }
	v := ast.Visitor{visit, f}
	ast.walk(&v, n)
}

parameters :: proc(f: ^File, type: ^ast.Proc_Type, lent: ^map[string]bool) {
	if type.params != nil {
		for p in type.params.list {
			mode := f.modes[p.names[0].pos.offset] if len(p.names) > 0 else .None
			if mode == .None && p.type != nil { mode = f.modes[p.type.pos.offset] }
			if mode == .Inout {
				edit(f, p.type.pos.offset, 0, "^")
				if lent != nil { for name in p.names { if id, ok := name.derived.(^ast.Ident); ok { lent[id.name] = true } } }
			}
			walk(f, p.type)
			walk(f, p.default_value)
		}
	}
	if type.results != nil { for r in type.results.list { walk(f, r.type) } }
}

// Two things of one name would need this program to know about scopes.
declares :: proc(f: ^File, name: ^ast.Expr) {
	if name == nil { return }
	if id, ok := name.derived.(^ast.Ident); ok && f.lent[id.name] { complain(f, name^, "hides an `inout` parameter") }
}

visit :: proc(v: ^ast.Visitor, n: ^ast.Node) -> ^ast.Visitor {
	if n == nil { return nil }
	f := (^File)(v.data)
	#partial switch x in n.derived {
	case ^ast.Import_Decl:
		path := x.relpath.text
		if strings.has_prefix(path, "\"std:") {
			edit(f, x.relpath.pos.offset, len(path), "\"core:c\"" if path == "\"std:c\"" else fmt.aprintf("\"safe:%s", path[len("\"std:"):]))
		}
		return nil
	case ^ast.Foreign_Import_Decl:
		for p in x.fullpaths {
			lit := p.derived.(^ast.Basic_Lit) or_continue
			if strings.has_suffix(lit.tok.text, ".c\"") { edit(f, p.pos.offset, len(lit.tok.text), fmt.aprintf("%s.o\"", lit.tok.text[:len(lit.tok.text)-3])) }
			when ODIN_OS == .Windows { if lit.tok.text == "\"system:c\"" { edit(f, p.pos.offset, len(lit.tok.text), "\"system:libucrt.lib\"") } }
		}
		return nil
	case ^ast.Proc_Lit:
		outer := f.lent
		f.lent = {}
		parameters(f, x.type, &f.lent)
		walk(f, x.body)
		f.lent = outer
		return nil
	case ^ast.Proc_Type:
		parameters(f, x, nil)
		return nil
	case ^ast.Selector_Expr:
		walk(f, x.expr)
		return nil
	case ^ast.Implicit_Selector_Expr: return nil
	case ^ast.Field_Value:
		// A name in front of `=` is a field, unless it is one in an index or a value of an enum.
		if _, name := x.field.derived.(^ast.Ident); !name { walk(f, x.field) }
		walk(f, x.value)
		return nil
	case ^ast.Struct_Type:
		if x.poly_params != nil { for p in x.poly_params.list { walk(f, p.type) } }
		for p in x.fields.list { walk(f, p.type) }
		return nil
	case ^ast.Enum_Type:
		walk(f, x.base_type)
		for e in x.fields { if fv, ok := e.derived.(^ast.Field_Value); ok { walk(f, fv.value) } }
		return nil
	case ^ast.Value_Decl:
		for name in x.names { declares(f, name) }
		walk(f, x.type)
		walk_all(f, x.values)
		return nil
	case ^ast.Range_Stmt:
		for name in x.vals {
			declares(f, name)
			if name != nil && f.modes[name.pos.offset] == .Inout { edit(f, name.pos.offset, 0, "&") }
		}
		walk(f, x.expr)
		walk(f, x.body)
		return nil
	case ^ast.Type_Switch_Stmt:
		tag := x.tag.derived.(^ast.Assign_Stmt)
		for name in tag.lhs {
			declares(f, name)
			if f.modes[name.pos.offset] == .Inout { edit(f, name.pos.offset, 0, "&") }
		}
		walk_all(f, tag.rhs)
		walk(f, x.body)
		return nil
	case ^ast.Comp_Lit:
		if x.type != nil {
			if id, ok := x.type.derived.(^ast.Ident); ok && id.name == "String" {
				edit(f, x.pos.offset, x.end.offset-x.pos.offset, `""`)
				return nil
			}
		}
	case ^ast.Call_Expr:
		callee := x.expr.derived.(^ast.Ident) or_else nil
		if callee != nil && callee.name == "clone" {
			edit(f, callee.pos.offset, 0, "boot.")
			f.boot = true
		} else {
			walk(f, x.expr)
		}
		for a in x.args {
			value := a.derived.(^ast.Field_Value).value if is_named(a) else a
			mode := f.modes[value.pos.offset]
			_, part := value.derived.(^ast.Slice_Expr)
			if mode == .Inout { edit(f, value.pos.offset, 0, "boot.ref(" if part else "&") }
			walk(f, value)
			if mode == .Inout && part { edit(f, value.end.offset, 0, ")"); f.boot = true }
			if mode == .Sink && callee != nil && callee.name == "String" { edit(f, value.end.offset, 0, "[:]") }
			if mode == .Sink { if p, ok := x.expr.derived.(^ast.Paren_Expr); ok { if _, bytes := p.expr.derived.(^ast.Dynamic_Array_Type); bytes { complain(f, a^, "the bytes of a `String` cannot be taken here") } } }
		}
		return nil
	case ^ast.Ident:
		if x.name == "String" { edit(f, x.pos.offset, len(x.name), "string") }
		if f.lent[x.name] { edit(f, x.pos.offset+len(x.name), 0, "^") }
		return nil
	}
	return v
}

is_named :: proc(e: ^ast.Expr) -> bool { _, ok := e.derived.(^ast.Field_Value); return ok }

translate :: proc(path, src: string, library: bool) -> string {
	f := File{path = path}
	lift(&f, src)
	p := parser.default_parser()
	tree := ast.File{fullpath = path, src = f.src}
	if !parser.parse_file(&p, &tree) || tree.syntax_error_count > 0 {
		fmt.eprintfln("%s: does not parse", path)
		failed = true
		return ""
	}
	for d in tree.decls { walk(&f, d) }
	if library { edit(&f, tree.pkg_token.pos.offset+len("package "), 0, "safe_") } // `core:` has packages of the same names
	if f.boot { edit(&f, tree.pkg_decl.end.offset, 0, "; import boot \"safe:boot\"") }
	slice.sort_by(f.edits[:], proc(a, b: Edit) -> bool { return a.at < b.at || a.at == b.at && a.order < b.order })
	b := strings.builder_make()
	at := 0
	for e in f.edits {
		strings.write_string(&b, f.src[at:e.at])
		strings.write_string(&b, e.insert)
		at = e.at + e.remove
	}
	strings.write_string(&b, f.src[at:])
	return strings.to_string(b)
}

run :: proc(command: []string) {
	state, _, errors, err := os.process_exec({command = command}, context.allocator)
	if err == nil && state.success { return }
	fmt.eprintfln("%s failed\n%s", command[0], string(errors) if err == nil else fmt.aprint(err))
	failed = true
}

convert :: proc(from, to: string, library := false) {
	if err := os.make_directory_all(to); err != nil && err != .Exist { fmt.eprintfln("cannot create `%s`", to); os.exit(1) }
	infos, err := os.read_all_directory_by_path(from, context.allocator)
	if err != nil { fmt.eprintfln("cannot read `%s`", from); os.exit(1) }
	for info in infos {
		source, target := fmt.aprintf("%s/%s", from, info.name), fmt.aprintf("%s/%s", to, info.name)
		if info.type == .Directory {
			convert(source, target, library)
			continue
		}
		data, read := os.read_entire_file(source, context.allocator)
		if read != nil { fmt.eprintfln("cannot read `%s`", source); os.exit(1) }
		text := string(data)
		if strings.has_suffix(info.name, ".odin") { text = translate(source, text, library) }
		if os.write_entire_file(target, text) != nil { fmt.eprintfln("cannot write `%s`", target); os.exit(1) }
	}
}

main :: proc() {
	if len(os.args) != 4 { fmt.eprintln("usage: bootstrap <source> <output> <directory with boot/, fmt/ and os/>"); os.exit(2) }
	source, output, own := os.args[1], os.args[2], os.args[3]
	copy_in :: proc(from, to: string) {
		if err := os.make_directory_all(to); err != nil && err != .Exist { fmt.eprintfln("cannot create `%s`", to); os.exit(1) }
		infos, _ := os.read_all_directory_by_path(from, context.allocator)
		for info in infos {
			data, _ := os.read_entire_file(fmt.aprintf("%s/%s", from, info.name), context.allocator)
			_ = os.write_entire_file(fmt.aprintf("%s/%s", to, info.name), data)
		}
	}
	convert(fmt.aprintf("%s/library", source), fmt.aprintf("%s/std", output), true)
	copy_in(fmt.aprintf("%s/boot", own), fmt.aprintf("%s/std/boot", output))
	copy_in(fmt.aprintf("%s/fmt", own), fmt.aprintf("%s/std/fmt", output))
	copy_in(fmt.aprintf("%s/os", own), fmt.aprintf("%s/std/os", output))
	convert(source, fmt.aprintf("%s/src", output))
	cc := strings.fields(os.get_env("CC", context.allocator))
	if len(cc) == 0 { cc = {"cc"} }
	packages, _ := os.read_all_directory_by_path(fmt.aprintf("%s/library", source), context.allocator)
	for p in packages {
		if p.type != .Directory { continue }
		c := fmt.aprintf("%s/library/%s/%s.c", source, p.name, p.name)
		if os.exists(c) { run(slice.concatenate([][]string{cc, {"-O1", "-c", c, "-o", fmt.aprintf("%s/std/%s/%s.o", output, p.name, p.name)}})) }
		// The compiler embeds the sources of `std:` as they are.
		copy_in(fmt.aprintf("%s/library/%s", source, p.name), fmt.aprintf("%s/src/library/%s", output, p.name))
	}
	if failed { os.exit(1) }
}
