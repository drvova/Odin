package mir

import "std:fmt"
import "std:strings"
import "sema"

// What each local is called: by its name, and its number if that is not enough.
@(private="file")
names_of :: proc(body: Body) -> [dynamic]String {
	count: map[string]int
	for l in body.locals { count[l.name] += 1 }
	out: [dynamic]String
	for l, i in body.locals { append(inout out, fmt.aprintf("_%d", i) if l.name == "" else String(l.name) if count[l.name] == 1 else fmt.aprintf("%s'%d", l.name, i)) }
	return out
}

@(private="file")
place_name :: proc(c: Checker, body: Body, names: []String, p: Place) -> String {
	b: strings.Builder
	if p.local != GLOBAL { strings.write_string(inout b, names[p.local]) } else { strings.write_string(inout b, c.entities[p.global].name) }
	t := body.locals[p.local].type if p.local != GLOBAL else c.entities[p.global].type
	for i in 0..<int(p.proj.count) {
		proj := proj_at(body, p, i)
		switch proj.kind {
		case .Deref:   if kind_of(c, t) != .Ref { strings.write_string(inout b, "^") }
		case .Field:   fmt.sbprintf(inout b, ".%s", sema.field_of(c.types, t, proj.index).name)
		case .Index:   fmt.sbprintf(inout b, "[%s]", names[proj.local])
		case .Key:     fmt.sbprintf(inout b, ".key(%s)", names[proj.local])
		case .Value:   fmt.sbprintf(inout b, ".value(%s)", names[proj.local])
		case .Payload: fmt.sbprintf(inout b, ".(%s)", type_name(c, sema.variant_of(c.types, t, proj.index)))
		}
		t = project_type(c, t, proj)
	}
	return strings.finish(sink b)
}

// Text inside of something else is shown as a literal.
@(private="file")
quoted :: proc(s: string) -> String {
	shown := fmt.aprint([]string{s})
	return String(shown[1:len(shown)-1])
}

@(private="file")
operand_text :: proc(c: Checker, body: Body, names: []String, o: Operand) -> String {
	switch o.kind {
	case .Copy: return place_name(c, body, names, o.place)
	case .Move: return fmt.aprintf("move %s", place_name(c, body, names, o.place))
	case .Proc: return String(c.insts[o.inst].link_name if c.insts[o.inst].is_foreign else c.insts[o.inst].cname)
	case .Const:
		value := c.exprs[o.value]
		#partial switch value.kind {
		case .Const_Int:    return sema.w_text(value.int_val)
		case .Const_Float:  return fmt.aprintf("%v", value.flt_val)
		case .Const_Bool:   return String("true" if value.flag else "false")
		case .Const_String: return quoted(value.str_val)
		}
		return "zero"
	}
	return "?"
}

@(private="file")
operands_text :: proc(c: Checker, body: Body, names: []String, ops: List) -> String {
	b: strings.Builder
	for i in 0..<int(ops.count) {
		if i > 0 { strings.write_string(inout b, ", ") }
		strings.write_string(inout b, operand_text(c, body, names, operand_at(body, ops, i)))
	}
	return strings.finish(sink b)
}

@(private="file")
rvalue_text :: proc(c: Checker, body: Body, names: []String, v: Rvalue) -> String {
	op := op_text(v.op)
	mode := "inout" if v.mut else "in"
	switch v.kind {
	case .Use:       return operand_text(c, body, names, v.a)
	case .Unary:     return fmt.aprintf("%s%s", op, operand_text(c, body, names, v.a))
	case .Binary:    return fmt.aprintf("%s %s %s", operand_text(c, body, names, v.a), op, operand_text(c, body, names, v.b))
	case .Cast:      return fmt.aprintf("%s as %s", operand_text(c, body, names, v.a), type_name(c, v.type))
	case .Transmute: return fmt.aprintf("%s bits_as %s", operand_text(c, body, names, v.a), type_name(c, v.type))
	case .Ref:       return fmt.aprintf("&%s %s", mode, place_name(c, body, names, v.place))
	case .Address:   return fmt.aprintf("&raw %s", place_name(c, body, names, v.place))
	case .Slice:
		b: strings.Builder
		fmt.sbprintf(inout b, "&%s %s[", mode, place_name(c, body, names, v.place))
		if v.has_a { strings.write_string(inout b, operand_text(c, body, names, v.a)) }
		strings.write_string(inout b, ":")
		if v.has_b { strings.write_string(inout b, operand_text(c, body, names, v.b)) }
		strings.write_string(inout b, "]")
		return strings.finish(sink b)
	case .Len:       return fmt.aprintf("len(%s)", place_name(c, body, names, v.place))
	case .Cap:       return fmt.aprintf("cap(%s)", place_name(c, body, names, v.place))
	case .Tag:       return fmt.aprintf("tag(%s)", place_name(c, body, names, v.place))
	case .Aggregate: return fmt.aprintf("%s{{%s}}", type_name(c, v.type), operands_text(c, body, names, v.ops))
	case .Lookup:    return fmt.aprintf("&%s %s[%s]", mode, place_name(c, body, names, v.place), operand_text(c, body, names, v.a))
	case .Next:      return fmt.aprintf("next entry of %s from %s", place_name(c, body, names, v.place), operand_text(c, body, names, v.a))
	case .Wrap:      return fmt.aprintf("%s(%s)", type_name(c, v.type), operand_text(c, body, names, v.a))
	}
	return "?"
}

reachable_blocks :: proc(body: Body) -> [dynamic]bool {
	seen := make([dynamic]bool, len(body.blocks))
	stack: [dynamic]Block_Id
	append(inout stack, 0)
	for len(stack) > 0 {
		b := pop(inout stack)
		if seen[b] { continue }
		seen[b] = true
		for i in 0..<int(body.blocks[b].term.targets.count) { append(inout stack, target_at(body, body.blocks[b].term, i)) }
	}
	return seen
}

dump :: proc(c: Checker, m: Module) -> String {
	b: strings.Builder
	for body in m.bodies { dump_body(c, inout b, body) }
	return strings.finish(sink b)
}

@(private="file")
dump_body :: proc(c: Checker, inout b: strings.Builder, body: Body) {
	all := names_of(body)
	names := all[:]
	fmt.sbprintf(inout b, "proc %s(", body.name)
	for i in 1..=body.params {
		fmt.sbprintf(inout b, "%s%s: %s", ", " if i > 1 else "", names[i], type_name(c, body.locals[i].type))
	}
	fmt.sbprintf(inout b, ") -> %s {{\n", type_name(c, body.locals[0].type))
	seen := reachable_blocks(body)
	for block, i in body.blocks {
		if !seen[i] { continue }
		fmt.sbprintf(inout b, "  bb%d:", i)
		if block.split { fmt.sbprintf(inout b, " // on the edge bb%d -> bb%d", int(block.from), int(block.to)) }
		strings.write_string(inout b, "\n")
		for s in block.stmts {
			if s.kind == .Leave {
				// On one line, for there may be many. What is dropped is dead as well.
				strings.write_string(inout b, "    leave")
				for j in 0..<int(s.args.count) {
					x := cleanup_at(body, s.args, j)
					fmt.sbprintf(inout b, "%s %s(%s)", "," if j > 0 else "", "drop" if x.drop else "dead", names[x.local])
				}
				strings.write_string(inout b, "\n")
				continue
			}
			strings.write_string(inout b, "    ")
			switch s.kind {
			case .Assign: fmt.sbprintf(inout b, "%s = %s", place_name(c, body, names, s.place), rvalue_text(c, body, names, s.value))
			case .Call:
				if s.has_place { fmt.sbprintf(inout b, "%s = ", place_name(c, body, names, s.place)) }
				fmt.sbprintf(inout b, "call %s(%s)", operand_text(c, body, names, s.callee), operands_text(c, body, names, s.args))
			case .Builtin:
				if s.has_place { fmt.sbprintf(inout b, "%s = ", place_name(c, body, names, s.place)) }
				name := fmt.aprint(s.builtin)
				fmt.sbprintf(inout b, "%s(%s)", strings.to_lower(name), operands_text(c, body, names, s.args))
			case .Bounds_Check: fmt.sbprintf(inout b, "check %s < len(%s)", operand_text(c, body, names, operand_at(body, s.args, 0)), place_name(c, body, names, s.place))
			case .Drop:         fmt.sbprintf(inout b, "drop(%s)", place_name(c, body, names, s.place))
			case .Dead:         fmt.sbprintf(inout b, "dead(%s)", place_name(c, body, names, s.place))
			case .Leave:
			}
			strings.write_string(inout b, "\n")
		}
		t := block.term
		switch t.kind {
		case .Goto:   fmt.sbprintf(inout b, "    goto bb%d\n", int(target_at(body, t, 0)))
		case .Branch: fmt.sbprintf(inout b, "    if %s goto bb%d else bb%d\n", operand_text(c, body, names, t.cond), int(target_at(body, t, 0)), int(target_at(body, t, 1)))
		case .Switch:
			fmt.sbprintf(inout b, "    switch %s [", operand_text(c, body, names, t.cond))
			for j in 0..<int(t.values.count) { fmt.sbprintf(inout b, "%s: bb%d, ", sema.w_text(body.values[int(t.values.first)+j]), int(target_at(body, t, j))) }
			fmt.sbprintf(inout b, "else: bb%d]\n", int(target_at(body, t, int(t.targets.count)-1)))
		case .Return: strings.write_string(inout b, "    return\n")
		case .Unreachable, .Missing_Return, .None: strings.write_string(inout b, "    unreachable\n")
		}
	}
	strings.write_string(inout b, "}\n\n")
}
