package mir

import "core:fmt"
import "core:strings"
import "sema"

@(private)
local_name :: proc(body: ^Body, id: Local_Id) -> string {
	l := body.locals[id]
	if l.name == "" { return fmt.aprintf("_%d", int(id)) }
	for other, i in body.locals {
		if Local_Id(i) != id && other.name == l.name { return fmt.aprintf("%s'%d", l.name, int(id)) }
	}
	return l.name
}

place_name :: proc(body: ^Body, p: Place) -> string {
	s := local_name(body, p.local) if p.local != GLOBAL else p.global.name
	t := body.locals[p.local].type if p.local != GLOBAL else p.global.type
	for proj in p.proj {
		switch proj.kind {
		case .Deref:   if t.kind != .Ref { s = fmt.aprintf("%s^", s) }
		case .Field:   s = fmt.aprintf("%s.%s", s, t.fields[proj.index].name)
		case .Index:   s = fmt.aprintf("%s[%s]", s, local_name(body, proj.local))
		case .Key:     s = fmt.aprintf("%s.key(%s)", s, local_name(body, proj.local))
		case .Value:   s = fmt.aprintf("%s.value(%s)", s, local_name(body, proj.local))
		case .Payload: s = fmt.aprintf("%s.(%s)", s, t.variants[proj.index].name)
		}
		t = project_type(t, proj)
	}
	return s
}

@(private)
operand_text :: proc(body: ^Body, o: Operand) -> string {
	switch o.kind {
	case .Copy: return place_name(body, o.place)
	case .Move: return fmt.aprintf("move %s", place_name(body, o.place))
	case .Proc: return o.inst.cname if !o.inst.is_foreign else o.inst.link_name
	case .Const:
		#partial switch o.value.kind {
		case .Const_Int:    return fmt.aprintf("%d", o.value.int_val)
		case .Const_Float:  return fmt.aprintf("%v", o.value.flt_val)
		case .Const_Bool:   return "true" if o.value.flag else "false"
		case .Const_String: return fmt.aprintf("%q", o.value.str_val)
		}
		return "zero"
	}
	return "?"
}

@(private)
operands_text :: proc(body: ^Body, ops: []Operand) -> string {
	parts := make([]string, len(ops))
	for o, i in ops { parts[i] = operand_text(body, o) }
	return strings.join(parts, ", ")
}

@(private)
rvalue_text :: proc(body: ^Body, v: Rvalue) -> string {
	op := sema.op_text(v.op)
	switch v.kind {
	case .Use:       return operand_text(body, v.a)
	case .Unary:     return fmt.aprintf("%s%s", op, operand_text(body, v.a))
	case .Binary:    return fmt.aprintf("%s %s %s", operand_text(body, v.a), op, operand_text(body, v.b))
	case .Cast:      return fmt.aprintf("%s as %s", operand_text(body, v.a), v.type.name)
	case .Transmute: return fmt.aprintf("%s bits_as %s", operand_text(body, v.a), v.type.name)
	case .Ref:       return fmt.aprintf("&%s %s", "inout" if v.mut else "in", place_name(body, v.place))
	case .Address:   return fmt.aprintf("&raw %s", place_name(body, v.place))
	case .Slice:     return fmt.aprintf("&%s %s[%s:%s]", "inout" if v.mut else "in", place_name(body, v.place), operand_text(body, v.a) if v.has_a else "", operand_text(body, v.b) if v.has_b else "")
	case .Len:       return fmt.aprintf("len(%s)", place_name(body, v.place))
	case .Cap:       return fmt.aprintf("cap(%s)", place_name(body, v.place))
	case .Tag:       return fmt.aprintf("tag(%s)", place_name(body, v.place))
	case .Aggregate: return fmt.aprintf("%s{{%s}}", v.type.name, operands_text(body, v.ops))
	case .Lookup:    return fmt.aprintf("&%s %s[%s]", "inout" if v.mut else "in", place_name(body, v.place), operand_text(body, v.a))
	case .Next:      return fmt.aprintf("next entry of %s from %s", place_name(body, v.place), operand_text(body, v.a))
	case .Wrap:      return fmt.aprintf("%s(%s)", v.type.name, operand_text(body, v.a))
	}
	return "?"
}

reachable_blocks :: proc(body: ^Body) -> []bool {
	seen := make([]bool, len(body.blocks))
	stack := make([dynamic]Block_Id)
	append(&stack, 0)
	for len(stack) > 0 {
		b := pop(&stack)
		if seen[b] { continue }
		seen[b] = true
		for t in body.blocks[b].term.targets { append(&stack, t) }
	}
	return seen
}

dump :: proc(m: ^Module) -> string {
	b := strings.builder_make()
	for body in m.bodies { dump_body(&b, body) }
	return strings.to_string(b)
}

@(private)
dump_body :: proc(b: ^strings.Builder, body: ^Body) {
	fmt.sbprintf(b, "proc %s(", body.name)
	for i in 1..=body.params {
		l := body.locals[i]
		fmt.sbprintf(b, "%s%s: %s", ", " if i > 1 else "", local_name(body, Local_Id(i)), l.type.name)
	}
	fmt.sbprintf(b, ") -> %s {{\n", body.locals[0].type.name)
	seen := reachable_blocks(body)
	for block, i in body.blocks {
		if !seen[i] { continue }
		fmt.sbprintf(b, "  bb%d:", i)
		if block.split { fmt.sbprintf(b, " // on the edge bb%d -> bb%d", int(block.from), int(block.to)) }
		strings.write_string(b, "\n")
		for s in block.stmts {
			strings.write_string(b, "    ")
			switch s.kind {
			case .Assign:       fmt.sbprintf(b, "%s = %s", place_name(body, s.place), rvalue_text(body, s.value))
			case .Call:
				if s.has_place { fmt.sbprintf(b, "%s = ", place_name(body, s.place)) }
				fmt.sbprintf(b, "call %s(%s)", operand_text(body, s.callee), operands_text(body, s.args))
			case .Builtin:
				if s.has_place { fmt.sbprintf(b, "%s = ", place_name(body, s.place)) }
				name := strings.to_lower(fmt.aprint(s.builtin))
				fmt.sbprintf(b, "%s(%s)", name, operands_text(body, s.args))
			case .Bounds_Check: fmt.sbprintf(b, "check %s < len(%s)", operand_text(body, s.args[0]), place_name(body, s.place))
			case .Drop:         fmt.sbprintf(b, "drop(%s)", place_name(body, s.place))
			case .Dead:         fmt.sbprintf(b, "dead(%s)", place_name(body, s.place))
			}
			strings.write_string(b, "\n")
		}
		t := block.term
		switch t.kind {
		case .Goto:   fmt.sbprintf(b, "    goto bb%d\n", int(t.targets[0]))
		case .Branch: fmt.sbprintf(b, "    if %s goto bb%d else bb%d\n", operand_text(body, t.cond), int(t.targets[0]), int(t.targets[1]))
		case .Switch:
			fmt.sbprintf(b, "    switch %s [", operand_text(body, t.cond))
			for v, j in t.values { fmt.sbprintf(b, "%d: bb%d, ", v, int(t.targets[j])) }
			fmt.sbprintf(b, "else: bb%d]\n", int(t.targets[len(t.targets)-1]))
		case .Return: strings.write_string(b, "    return\n")
		case .Unreachable, .Missing_Return, .None: strings.write_string(b, "    unreachable\n")
		}
	}
	strings.write_string(b, "}\n\n")
}
