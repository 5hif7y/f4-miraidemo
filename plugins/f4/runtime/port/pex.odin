package f4_port

import "base:runtime"
import "core:encoding/endian"
import "core:fmt"
import "core:math"
import "core:strconv"
import "core:strings"

PEX_MAGIC_LE :: u32(0xFA57C0DE)

Pex_Value_Kind :: enum u8 {
	None       = 0,
	Identifier = 1,
	String     = 2,
	Int        = 3,
	Float      = 4,
	Bool       = 5,
}

Pex_Value :: struct {
	kind: Pex_Value_Kind,
	str:  string, // Identifier or String
	i:    i32,
	f:    f32,
	b:    bool,
}

Pex_Var :: struct {
	name:      string,
	type_name: string,
	default_v: Pex_Value,
	is_const:  bool,
}

Pex_Param :: struct {
	name:      string,
	type_name: string,
}

Pex_Instruction :: struct {
	opcode: u8,
	args:   []Pex_Value,
}

Pex_Function :: struct {
	name:         string,
	return_type:  string,
	is_global:    bool,
	is_native:    bool,
	params:       []Pex_Param,
	locals:       []Pex_Param,
	instructions: []Pex_Instruction,
}

Pex_Property :: struct {
	name:      string,
	type_name: string,
	auto_var:  string,
	flags:     u8,
}

Pex_State :: struct {
	name:      string,
	functions: []Pex_Function,
}

Pex_Object :: struct {
	name:       string,
	parent:     string,
	auto_state: string,
	is_const:   bool,
	variables:  []Pex_Var,
	properties: []Pex_Property,
	states:     []Pex_State,
}

Pex_Debug_Function :: struct {
	object_name:  string,
	state_name:   string,
	func_name:    string,
	func_type:    u8,
	line_numbers: []u16,
}

Pex_Debug_Property_Group :: struct {
	object_name: string,
	group_name:  string,
	doc_string:  string,
	user_flags:  u32,
	properties:  []string,
}

Pex_Debug_Struct_Order :: struct {
	object_name: string,
	order_name:  string,
	variables:   []string,
}

Pex_Debug_Info :: struct {
	present:         bool,
	mod_time:        u64,
	functions:       []Pex_Debug_Function,
	property_groups: []Pex_Debug_Property_Group,
	struct_orders:   []Pex_Debug_Struct_Order,
}

Pex_User_Flag :: struct {
	name:       string,
	flag_index: u8,
}

Pex_Script :: struct {
	major:        u8,
	minor:        u8,
	game_id:      u16,
	source_file:  string,
	strings:      []string,
	debug_info:   Pex_Debug_Info,
	user_flags:   []Pex_User_Flag,
	objects:      []Pex_Object,
	bytes_parsed: int,
}

@(private="file")
Pex_Reader :: struct {
	data: []u8,
	pos:  int,
	le:   bool,
	err:  bool,
}

@(private="file")
pr_u8 :: proc(r: ^Pex_Reader) -> u8 {
	if r.pos + 1 > len(r.data) {r.err = true; return 0}
	v := r.data[r.pos]
	r.pos += 1
	return v
}

@(private="file")
pr_u16 :: proc(r: ^Pex_Reader) -> u16 {
	if r.pos + 2 > len(r.data) {r.err = true; return 0}
	v, _ := endian.get_u16(r.data[r.pos:r.pos+2], r.le ? .Little : .Big)
	r.pos += 2
	return v
}

@(private="file")
pr_u32 :: proc(r: ^Pex_Reader) -> u32 {
	if r.pos + 4 > len(r.data) {r.err = true; return 0}
	v, _ := endian.get_u32(r.data[r.pos:r.pos+4], r.le ? .Little : .Big)
	r.pos += 4
	return v
}

@(private="file")
pr_i32 :: proc(r: ^Pex_Reader) -> i32 {
	return transmute(i32)pr_u32(r)
}

@(private="file")
pr_f32 :: proc(r: ^Pex_Reader) -> f32 {
	return transmute(f32)pr_u32(r)
}

@(private="file")
pr_u64 :: proc(r: ^Pex_Reader) -> u64 {
	if r.pos + 8 > len(r.data) {r.err = true; return 0}
	v, _ := endian.get_u64(r.data[r.pos:r.pos+8], r.le ? .Little : .Big)
	r.pos += 8
	return v
}

@(private="file")
pr_wstring :: proc(r: ^Pex_Reader, allocator := context.allocator) -> string {
	n := int(pr_u16(r))
	if r.err || r.pos + n > len(r.data) {r.err = true; return ""}
	s := strings.clone(string(r.data[r.pos:r.pos+n]), allocator)
	r.pos += n
	return s
}

@(private="file")
pr_str_ref :: proc(r: ^Pex_Reader, tbl: []string) -> string {
	idx := int(pr_u16(r))
	if r.err || idx < 0 || idx >= len(tbl) {return ""}
	return tbl[idx]
}

@(private="file")
pr_var_data :: proc(r: ^Pex_Reader, tbl: []string) -> Pex_Value {
	t := pr_u8(r)
	if r.err {return {}}
	switch t {
	case 0:
		return {kind = .None}
	case 1:
		return {kind = .Identifier, str = pr_str_ref(r, tbl)}
	case 2:
		return {kind = .String, str = pr_str_ref(r, tbl)}
	case 3:
		return {kind = .Int, i = pr_i32(r)}
	case 4:
		return {kind = .Float, f = pr_f32(r)}
	case 5:
		return {kind = .Bool, b = pr_u8(r) != 0}
	case:
		r.err = true
		return {}
	}
}

// Fixed operand count per Papyrus PEX opcode (v3.2–v3.9).
// Opcodes with trailing varargs list: 0x17 CallMethod, 0x18 CallParent, 0x19 CallStatic, 0x26 CallMethodDirect (none in v3.9).
@(private="file")
pex_opcode_arity :: proc(op: u8) -> (fixed: int, has_varargs: bool, ok: bool) {
	switch op {
	case 0x00: return 0, false, true // NOP
	case 0x01..=0x09: return 3, false, true // IADD, FADD, ISUB, FSUB, IMUL, FMUL, IDIV, FDIV, IMOD
	case 0x0A..=0x0E: return 2, false, true // NOT, INEG, FNEG, ASSIGN, CAST
	case 0x0F..=0x13: return 3, false, true // CMP_EQ, CMP_LT, CMP_LE, CMP_GT, CMP_GE
	case 0x14: return 1, false, true // JMP
	case 0x15, 0x16: return 2, false, true // JMPT, JMPF
	case 0x17: return 3, true, true  // CALLMETHOD (name, self, result, [varargs])
	case 0x18: return 2, true, true  // CALLPARENT (name, result, [varargs])
	case 0x19: return 3, true, true  // CALLSTATIC (type, name, result, [varargs])
	case 0x1A: return 1, false, true // RETURN
	case 0x1B: return 3, false, true // STRCAT
	case 0x1C: return 3, false, true // PROPGET (prop, obj, result)
	case 0x1D: return 3, false, true // PROPSET (prop, obj, value)
	case 0x1E: return 2, false, true // ARRAY_CREATE (dest, len)
	case 0x1F: return 2, false, true // ARRAY_LENGTH (dest, arr)
	case 0x20: return 3, false, true // ARRAY_GETELEMENT (dest, arr, idx)
	case 0x21: return 3, false, true // ARRAY_SETELEMENT (arr, idx, val)
	case 0x22, 0x23: return 4, false, true // ARRAY_FINDELEMENT, ARRAY_RFINDELEMENT
	case 0x24: return 3, false, true // IS (dest, obj, type)
	case 0x25: return 1, false, true // STRUCT_CREATE (dest)
	case 0x26: return 3, false, true // STRUCT_GET (dest, struct, member)
	case 0x27: return 3, false, true // STRUCT_SET (struct, member, val)
	case 0x28: return 5, false, true // ARRAY_FINDSTRUCT (arr, dest, member, val, start)
	case 0x29: return 5, false, true // ARRAY_RFINDSTRUCT
	case 0x2A: return 3, false, true // ARRAY_ADD (arr, elem, count)
	case 0x2B: return 3, false, true // ARRAY_INSERT (arr, elem, idx)
	case 0x2C: return 1, false, true // ARRAY_REMOVELAST (arr)
	case 0x2D: return 3, false, true // ARRAY_REMOVE (arr, idx, count)
	case 0x2E: return 1, false, true // ARRAY_CLEAR (arr)
	}
	return 0, false, false
}

@(private="file")
pr_function :: proc(r: ^Pex_Reader, tbl: []string, name: string, allocator := context.allocator) -> Pex_Function {
	fn := Pex_Function{name = name}
	fn.return_type = pr_str_ref(r, tbl)
	_ = pr_u16(r) // doc_string
	_ = pr_u32(r) // user_flags
	flags := pr_u8(r)
	fn.is_global = (flags & 0x01) != 0
	fn.is_native = (flags & 0x02) != 0

	param_count := int(pr_u16(r))
	if r.err {return fn}
	if param_count > 0 {
		fn.params = make([]Pex_Param, param_count, allocator)
		for i in 0..<param_count {
			fn.params[i] = {name = pr_str_ref(r, tbl), type_name = pr_str_ref(r, tbl)}
		}
	}

	local_count := int(pr_u16(r))
	if r.err {return fn}
	if local_count > 0 {
		fn.locals = make([]Pex_Param, local_count, allocator)
		for i in 0..<local_count {
			fn.locals[i] = {name = pr_str_ref(r, tbl), type_name = pr_str_ref(r, tbl)}
		}
	}

	inst_count := int(pr_u16(r))
	if r.err {return fn}
	if inst_count > 0 {
		fn.instructions = make([]Pex_Instruction, inst_count, allocator)
		for i in 0..<inst_count {
			op := pr_u8(r)
			fixed, has_va, ok := pex_opcode_arity(op)
			if !ok || r.err {
				r.err = true
				return fn
			}
			args := make([dynamic]Pex_Value, 0, fixed + 2, allocator)
			for _ in 0..<fixed {
				append(&args, pr_var_data(r, tbl))
			}
			if has_va && !r.err {
				va_len_v := pr_var_data(r, tbl)
				va_count := va_len_v.kind == .Int ? int(va_len_v.i) : 0
				if va_count < 0 || va_count > 64 {
					delete(args)
					r.err = true
					return fn
				}
				for _ in 0..<va_count {
					append(&args, pr_var_data(r, tbl))
				}
			}
			fn.instructions[i] = {opcode = op, args = args[:]}
		}
	}
	return fn
}

// Parses a compiled Fallout 4 Papyrus (.pex) binary script.
pex_parse :: proc(data: []u8, allocator := context.allocator) -> (script: Pex_Script, ok: bool) {
	if len(data) < 20 {return {}, false}
	magic_le, _ := endian.get_u32(data[0:4], .Little)
	magic_be, _ := endian.get_u32(data[0:4], .Big)
	le := false
	if magic_le == PEX_MAGIC_LE {
		le = true
	} else if magic_be == PEX_MAGIC_LE {
		le = false
	} else {
		return {}, false
	}

	r := Pex_Reader{data = data, pos = 4, le = le}
	script.major = pr_u8(&r)
	script.minor = pr_u8(&r)
	script.game_id = pr_u16(&r)
	_ = pr_u64(&r) // compilation_time
	script.source_file = pr_wstring(&r, allocator)
	user_name := pr_wstring(&r, context.temp_allocator)
	machine_name := pr_wstring(&r, context.temp_allocator)
	_ = user_name
	_ = machine_name
	if r.err {
		pex_destroy(&script, allocator)
		return {}, false
	}

	is_fo4 := script.major > 3 || (script.major == 3 && script.minor >= 9)

	// String table
	str_count := int(pr_u16(&r))
	if r.err {pex_destroy(&script, allocator); return {}, false}
	script.strings = make([]string, str_count, allocator)
	for i in 0..<str_count {
		script.strings[i] = pr_wstring(&r, allocator)
	}
	if r.err {pex_destroy(&script, allocator); return {}, false}

	// Debug info (100% parsed and retained: mod_time, function line numbers, property groups, struct orders)
	has_debug := pr_u8(&r)
	if has_debug != 0 && !r.err {
		script.debug_info.present = true
		script.debug_info.mod_time = pr_u64(&r)
		fn_dbg_count := int(pr_u16(&r))
		if !r.err && fn_dbg_count > 0 {
			script.debug_info.functions = make([]Pex_Debug_Function, fn_dbg_count, allocator)
			for i in 0 ..< fn_dbg_count {
				df := &script.debug_info.functions[i]
				df.object_name = pr_str_ref(&r, script.strings)
				df.state_name = pr_str_ref(&r, script.strings)
				df.func_name = pr_str_ref(&r, script.strings)
				df.func_type = pr_u8(&r)
				ic := int(pr_u16(&r))
				if !r.err && ic > 0 && r.pos + ic * 2 <= len(r.data) {
					df.line_numbers = make([]u16, ic, allocator)
					for j in 0 ..< ic {df.line_numbers[j] = pr_u16(&r)}
				} else if ic > 0 {
					r.err = true
				}
			}
		}
		if is_fo4 && !r.err {
			grp_count := int(pr_u16(&r))
			if !r.err && grp_count > 0 {
				script.debug_info.property_groups = make([]Pex_Debug_Property_Group, grp_count, allocator)
				for i in 0 ..< grp_count {
					pg := &script.debug_info.property_groups[i]
					pg.object_name = pr_str_ref(&r, script.strings)
					pg.group_name = pr_str_ref(&r, script.strings)
					pg.doc_string = pr_str_ref(&r, script.strings)
					pg.user_flags = pr_u32(&r)
					pc := int(pr_u16(&r))
					if !r.err && pc > 0 && r.pos + pc * 2 <= len(r.data) {
						pg.properties = make([]string, pc, allocator)
						for j in 0 ..< pc {pg.properties[j] = pr_str_ref(&r, script.strings)}
					} else if pc > 0 {
						r.err = true
					}
				}
			}
			struct_dbg_count := int(pr_u16(&r))
			if !r.err && struct_dbg_count > 0 {
				script.debug_info.struct_orders = make([]Pex_Debug_Struct_Order, struct_dbg_count, allocator)
				for i in 0 ..< struct_dbg_count {
					so := &script.debug_info.struct_orders[i]
					so.object_name = pr_str_ref(&r, script.strings)
					so.order_name = pr_str_ref(&r, script.strings)
					vc := int(pr_u16(&r))
					if !r.err && vc > 0 && r.pos + vc * 2 <= len(r.data) {
						so.variables = make([]string, vc, allocator)
						for j in 0 ..< vc {so.variables[j] = pr_str_ref(&r, script.strings)}
					} else if vc > 0 {
						r.err = true
					}
				}
			}
		}
	}
	if r.err || r.pos > len(r.data) {pex_destroy(&script, allocator); return {}, false}

	// User flags
	uf_count := int(pr_u16(&r))
	if !r.err && uf_count > 0 {
		script.user_flags = make([]Pex_User_Flag, uf_count, allocator)
		for i in 0 ..< uf_count {
			script.user_flags[i] = {
				name       = pr_str_ref(&r, script.strings),
				flag_index = pr_u8(&r),
			}
		}
	}
	if r.err {pex_destroy(&script, allocator); return {}, false}

	// Objects
	obj_count := int(pr_u16(&r))
	if r.err {pex_destroy(&script, allocator); return {}, false}
	script.objects = make([]Pex_Object, obj_count, allocator)

	for oi in 0..<obj_count {
		obj := &script.objects[oi]
		obj.name = pr_str_ref(&r, script.strings)
		obj_size_pos := r.pos
		obj_size := int(pr_u32(&r))
		obj_end := obj_size_pos + obj_size

		obj.parent = pr_str_ref(&r, script.strings)
		_ = pr_u16(&r) // doc
		if is_fo4 {
			obj.is_const = pr_u8(&r) != 0
		}
		_ = pr_u32(&r) // user_flags
		obj.auto_state = pr_str_ref(&r, script.strings)

		// Struct definitions (FO4 v3.9)
		if is_fo4 {
			sc := int(pr_u16(&r))
			for _ in 0..<sc {
				_ = pr_u16(&r) // struct name
				mc := int(pr_u16(&r))
				for _ in 0..<mc {
					_ = pr_u16(&r) // member name
					_ = pr_u16(&r) // member type
					_ = pr_u32(&r) // user flags
					_ = pr_var_data(&r, script.strings)
					_ = pr_u8(&r)  // is_const
					_ = pr_u16(&r) // doc
				}
			}
		}

		// Variables
		vc := int(pr_u16(&r))
		if !r.err && vc > 0 {
			obj.variables = make([]Pex_Var, vc, allocator)
			for vi in 0..<vc {
				v := &obj.variables[vi]
				v.name = pr_str_ref(&r, script.strings)
				v.type_name = pr_str_ref(&r, script.strings)
				_ = pr_u32(&r) // user_flags
				v.default_v = pr_var_data(&r, script.strings)
				if is_fo4 {v.is_const = pr_u8(&r) != 0}
			}
		}

		// Properties
		pc := int(pr_u16(&r))
		if !r.err && pc > 0 {
			obj.properties = make([]Pex_Property, pc, allocator)
			for pi in 0..<pc {
				p := &obj.properties[pi]
				p.name = pr_str_ref(&r, script.strings)
				p.type_name = pr_str_ref(&r, script.strings)
				_ = pr_u16(&r) // doc
				_ = pr_u32(&r) // user_flags
				p.flags = pr_u8(&r)
				if (p.flags & 0x04) != 0 {
					p.auto_var = pr_str_ref(&r, script.strings)
				} else {
					if (p.flags & 0x01) != 0 {
						gf := pr_function(&r, script.strings, p.name, context.temp_allocator)
						_ = gf
					}
					if (p.flags & 0x02) != 0 {
						sf := pr_function(&r, script.strings, p.name, context.temp_allocator)
						_ = sf
					}
				}
			}
		}

		// States
		stc := int(pr_u16(&r))
		if !r.err && stc > 0 {
			obj.states = make([]Pex_State, stc, allocator)
			for si in 0..<stc {
				st := &obj.states[si]
				st.name = pr_str_ref(&r, script.strings)
				fc := int(pr_u16(&r))
				if !r.err && fc > 0 {
					st.functions = make([]Pex_Function, fc, allocator)
					for fi in 0..<fc {
						fname := pr_str_ref(&r, script.strings)
						st.functions[fi] = pr_function(&r, script.strings, fname, allocator)
					}
				}
			}
		}

		if r.err {
			if obj_end > r.pos && obj_end <= len(r.data) {
				r.pos = obj_end
				r.err = false
			} else {
				pex_destroy(&script, allocator)
				return {}, false
			}
		}
	}

	script.bytes_parsed = r.pos
	return script, true
}

pex_destroy :: proc(s: ^Pex_Script, allocator := context.allocator) {
	delete(s.source_file, allocator)
	for df in s.debug_info.functions {delete(df.line_numbers, allocator)}
	delete(s.debug_info.functions, allocator)
	for pg in s.debug_info.property_groups {delete(pg.properties, allocator)}
	delete(s.debug_info.property_groups, allocator)
	for so in s.debug_info.struct_orders {delete(so.variables, allocator)}
	delete(s.debug_info.struct_orders, allocator)
	delete(s.user_flags, allocator)
	for str in s.strings {delete(str, allocator)}
	delete(s.strings, allocator)
	for obj in s.objects {
		delete(obj.variables, allocator)
		delete(obj.properties, allocator)
		for st in obj.states {
			for fn in st.functions {
				delete(fn.params, allocator)
				delete(fn.locals, allocator)
				for inst in fn.instructions {
					delete(inst.args, allocator)
				}
				delete(fn.instructions, allocator)
			}
			delete(st.functions, allocator)
		}
		delete(obj.states, allocator)
	}
	delete(s.objects, allocator)
	s^ = {}
}

// --- Lightweight Papyrus VM ---

PEX_MAX_VM_STEPS :: 4096

Pex_Native_Event :: struct {
	kind:    string, // "Notification", "Trace", "Activate", "Enable", "Disable", "MoveTo", "Wait"
	target:  u32,
	message: string,
}

Pex_VM :: struct {
	scripts:         map[string]Pex_Script, // lowercase script name -> parsed PEX
	events:          [dynamic]Pex_Native_Event,
	player_form_id:  u32,
	allocator:       runtime.Allocator,
}

pex_vm_init :: proc(allocator := context.allocator) -> Pex_VM {
	return Pex_VM{
		scripts        = make(map[string]Pex_Script, 64, allocator),
		events         = make([dynamic]Pex_Native_Event, 0, 32, allocator),
		player_form_id = 0x0000_0014, // Fallout 4 PlayerRef FormID
		allocator      = allocator,
	}
}

pex_vm_destroy :: proc(vm: ^Pex_VM) {
	for k, &s in vm.scripts {
		delete(k, vm.allocator)
		pex_destroy(&s, vm.allocator)
	}
	delete(vm.scripts)
	for ev in vm.events {delete(ev.message, vm.allocator)}
	delete(vm.events)
	vm^ = {}
}

pex_vm_clear_events :: proc(vm: ^Pex_VM) {
	for ev in vm.events {delete(ev.message, vm.allocator)}
	clear(&vm.events)
}

pex_vm_load_from_vfs :: proc(vm: ^Pex_VM, vfs: ^VFS, script_name: string) -> bool {
	low := strings.to_lower(script_name, context.temp_allocator)
	if low in vm.scripts {return true}

	rel, _ := strings.replace_all(low, ":", "/", context.temp_allocator)
	path := fmt.tprintf("scripts/%s.%s", rel, "pex")
	raw, rok := vfs_read(vfs, path, context.temp_allocator)
	if !rok {return false}

	sc, pok := pex_parse(raw, vm.allocator)
	if !pok {return false}
	vm.scripts[strings.clone(low, vm.allocator)] = sc
	return true
}

@(private="file")
vm_eval :: proc(v: Pex_Value, frame: map[string]Pex_Value) -> Pex_Value {
	if v.kind == .Identifier {
		if val, ok := frame[v.str]; ok {return val}
	}
	return v
}

@(private="file")
vm_as_f32 :: proc(v: Pex_Value) -> f32 {
	#partial switch v.kind {
	case .Float: return v.f
	case .Int:   return f32(v.i)
	case .Bool:  return v.b ? 1 : 0
	}
	return 0
}

@(private="file")
vm_as_i32 :: proc(v: Pex_Value) -> i32 {
	#partial switch v.kind {
	case .Int:   return v.i
	case .Float: return i32(v.f)
	case .Bool:  return v.b ? 1 : 0
	}
	return 0
}

@(private="file")
vm_as_bool :: proc(v: Pex_Value) -> bool {
	#partial switch v.kind {
	case .Bool:   return v.b
	case .Int:    return v.i != 0
	case .Float:  return v.f != 0
	case .String: return len(v.str) > 0
	}
	return false
}

@(private="file")
vm_as_string :: proc(v: Pex_Value, allocator := context.temp_allocator) -> string {
	switch v.kind {
	case .None:       return "None"
	case .Identifier: return v.str
	case .String:     return v.str
	case .Int:        return fmt.aprintf("%d", v.i, allocator = allocator)
	case .Float:      return fmt.aprintf("%.3f", v.f, allocator = allocator)
	case .Bool:       return v.b ? "True" : "False"
	}
	return ""
}

@(private="file")
vm_dispatch_native :: proc(
	vm: ^Pex_VM,
	type_name: string,
	method_name: string,
	self_form_id: u32,
	args: []Pex_Value,
) -> Pex_Value {
	tlow := strings.to_lower(type_name, context.temp_allocator)
	mlow := strings.to_lower(method_name, context.temp_allocator)

	if tlow == "debug" && (mlow == "notification" || mlow == "messagebox" || mlow == "trace") {
		msg := len(args) > 0 ? vm_as_string(args[0]) : ""
		append(&vm.events, Pex_Native_Event{
			kind    = mlow == "trace" ? "Trace" : "Notification",
			target  = self_form_id,
			message = strings.clone(msg, vm.allocator),
		})
		return {kind = .None}
	}
	if tlow == "game" && mlow == "getplayer" {
		return {kind = .Int, i = i32(vm.player_form_id)}
	}
	if mlow == "activate" || mlow == "enable" || mlow == "disable" || mlow == "moveto" {
		append(&vm.events, Pex_Native_Event{
			kind    = method_name,
			target  = self_form_id,
			message = strings.clone(fmt.tprintf("%s(0x%08X)", method_name, self_form_id), vm.allocator),
		})
		return {kind = .Bool, b = true}
	}
	if tlow == "utility" && mlow == "wait" {
		return {kind = .None}
	}
	return {kind = .None}
}

// Executes a Papyrus function on a loaded script with a bounded step budget.
pex_vm_call :: proc(
	vm: ^Pex_VM,
	script_name: string,
	func_name: string,
	self_form_id: u32 = 0,
	call_args: []Pex_Value = nil,
) -> (result: Pex_Value, ok: bool) {
	low := strings.to_lower(script_name, context.temp_allocator)
	sc, found := &vm.scripts[low]
	if !found || len(sc.objects) == 0 {return {}, false}

	obj := &sc.objects[0]
	fn: ^Pex_Function
	for &st in obj.states {
		for &f in st.functions {
			if strings.equal_fold(f.name, func_name) {
				fn = &f
				break
			}
		}
		if fn != nil {break}
	}
	if fn == nil {return {}, false}

	frame := make(map[string]Pex_Value, 32, context.temp_allocator)
	frame["self"] = {kind = .Int, i = i32(self_form_id)}
	for v in obj.variables {
		frame[v.name] = v.default_v
	}
	for p, pi in fn.params {
		if pi < len(call_args) {
			frame[p.name] = call_args[pi]
		} else {
			frame[p.name] = {kind = .None}
		}
	}
	for l in fn.locals {
		frame[l.name] = {kind = .None}
	}

	ip := 0
	steps := 0
	for ip >= 0 && ip < len(fn.instructions) && steps < PEX_MAX_VM_STEPS {
		steps += 1
		inst := fn.instructions[ip]
		ip += 1

		switch inst.opcode {
		case 0x00: // NOP
		case 0x01: // IADD
			frame[inst.args[0].str] = {kind = .Int, i = vm_as_i32(vm_eval(inst.args[1], frame)) + vm_as_i32(vm_eval(inst.args[2], frame))}
		case 0x02: // FADD
			frame[inst.args[0].str] = {kind = .Float, f = vm_as_f32(vm_eval(inst.args[1], frame)) + vm_as_f32(vm_eval(inst.args[2], frame))}
		case 0x03: // ISUB
			frame[inst.args[0].str] = {kind = .Int, i = vm_as_i32(vm_eval(inst.args[1], frame)) - vm_as_i32(vm_eval(inst.args[2], frame))}
		case 0x04: // FSUB
			frame[inst.args[0].str] = {kind = .Float, f = vm_as_f32(vm_eval(inst.args[1], frame)) - vm_as_f32(vm_eval(inst.args[2], frame))}
		case 0x05: // IMUL
			frame[inst.args[0].str] = {kind = .Int, i = vm_as_i32(vm_eval(inst.args[1], frame)) * vm_as_i32(vm_eval(inst.args[2], frame))}
		case 0x06: // FMUL
			frame[inst.args[0].str] = {kind = .Float, f = vm_as_f32(vm_eval(inst.args[1], frame)) * vm_as_f32(vm_eval(inst.args[2], frame))}
		case 0x07: // IDIV
			b := vm_as_i32(vm_eval(inst.args[2], frame))
			frame[inst.args[0].str] = {kind = .Int, i = b != 0 ? vm_as_i32(vm_eval(inst.args[1], frame)) / b : 0}
		case 0x08: // FDIV
			b := vm_as_f32(vm_eval(inst.args[2], frame))
			frame[inst.args[0].str] = {kind = .Float, f = math.abs(b) > 1e-6 ? vm_as_f32(vm_eval(inst.args[1], frame)) / b : 0}
		case 0x09: // IMOD
			b := vm_as_i32(vm_eval(inst.args[2], frame))
			frame[inst.args[0].str] = {kind = .Int, i = b != 0 ? vm_as_i32(vm_eval(inst.args[1], frame)) % b : 0}
		case 0x0A: // NOT
			frame[inst.args[0].str] = {kind = .Bool, b = !vm_as_bool(vm_eval(inst.args[1], frame))}
		case 0x0B: // INEG
			frame[inst.args[0].str] = {kind = .Int, i = -vm_as_i32(vm_eval(inst.args[1], frame))}
		case 0x0C: // FNEG
			frame[inst.args[0].str] = {kind = .Float, f = -vm_as_f32(vm_eval(inst.args[1], frame))}
		case 0x0D: // ASSIGN
			frame[inst.args[0].str] = vm_eval(inst.args[1], frame)
		case 0x0E: // CAST
			src := vm_eval(inst.args[1], frame)
			// Infer target type from destination variable if present
			if cur, exists := frame[inst.args[0].str]; exists && cur.kind != .None {
				#partial switch cur.kind {
				case .Int:
					if src.kind == .String {
						v, _ := strconv.parse_int(src.str)
						frame[inst.args[0].str] = {kind = .Int, i = i32(v)}
					} else {
						frame[inst.args[0].str] = {kind = .Int, i = vm_as_i32(src)}
					}
				case .Float:  frame[inst.args[0].str] = {kind = .Float, f = vm_as_f32(src)}
				case .Bool:   frame[inst.args[0].str] = {kind = .Bool, b = vm_as_bool(src)}
				case .String: frame[inst.args[0].str] = {kind = .String, str = vm_as_string(src)}
				case:         frame[inst.args[0].str] = src
				}
			} else {
				frame[inst.args[0].str] = src
			}
		case 0x0F: // CMP_EQ
			a, b := vm_eval(inst.args[1], frame), vm_eval(inst.args[2], frame)
			eq := false
			if a.kind == .String || b.kind == .String {
				eq = strings.equal_fold(vm_as_string(a), vm_as_string(b))
			} else if a.kind == .Float || b.kind == .Float {
				eq = math.abs(vm_as_f32(a) - vm_as_f32(b)) < 1e-5
			} else {
				eq = vm_as_i32(a) == vm_as_i32(b)
			}
			frame[inst.args[0].str] = {kind = .Bool, b = eq}
		case 0x10: // CMP_LT
			frame[inst.args[0].str] = {kind = .Bool, b = vm_as_f32(vm_eval(inst.args[1], frame)) < vm_as_f32(vm_eval(inst.args[2], frame))}
		case 0x11: // CMP_LE
			frame[inst.args[0].str] = {kind = .Bool, b = vm_as_f32(vm_eval(inst.args[1], frame)) <= vm_as_f32(vm_eval(inst.args[2], frame))}
		case 0x12: // CMP_GT
			frame[inst.args[0].str] = {kind = .Bool, b = vm_as_f32(vm_eval(inst.args[1], frame)) > vm_as_f32(vm_eval(inst.args[2], frame))}
		case 0x13: // CMP_GE
			frame[inst.args[0].str] = {kind = .Bool, b = vm_as_f32(vm_eval(inst.args[1], frame)) >= vm_as_f32(vm_eval(inst.args[2], frame))}
		case 0x14: // JMP
			ip = ip - 1 + int(inst.args[0].i)
		case 0x15: // JMPT
			if vm_as_bool(vm_eval(inst.args[0], frame)) {ip = ip - 1 + int(inst.args[1].i)}
		case 0x16: // JMPF
			if !vm_as_bool(vm_eval(inst.args[0], frame)) {ip = ip - 1 + int(inst.args[1].i)}
		case 0x17: // CALLMETHOD (name, self, result, args...)
			mname := inst.args[0].str
			self_v := vm_eval(inst.args[1], frame)
			dst := inst.args[2].str
			eval_args := make([]Pex_Value, max(len(inst.args) - 3, 0), context.temp_allocator)
			for i in 3..<len(inst.args) {eval_args[i-3] = vm_eval(inst.args[i], frame)}
			tid := self_v.kind == .Int ? u32(self_v.i) : self_form_id
			frame[dst] = vm_dispatch_native(vm, "ObjectReference", mname, tid, eval_args)
		case 0x19: // CALLSTATIC (type, name, result, args...)
			tname := inst.args[0].str
			mname := inst.args[1].str
			dst := inst.args[2].str
			eval_args := make([]Pex_Value, max(len(inst.args) - 3, 0), context.temp_allocator)
			for i in 3..<len(inst.args) {eval_args[i-3] = vm_eval(inst.args[i], frame)}
			frame[dst] = vm_dispatch_native(vm, tname, mname, self_form_id, eval_args)
		case 0x1A: // RETURN
			return vm_eval(inst.args[0], frame), true
		case 0x1B: // STRCAT
			a := vm_as_string(vm_eval(inst.args[1], frame))
			b := vm_as_string(vm_eval(inst.args[2], frame))
			frame[inst.args[0].str] = {kind = .String, str = strings.concatenate({a, b}, context.temp_allocator)}
		case 0x1C: // PROPGET
			pname := inst.args[0].str
			dst := inst.args[2].str
			if val, exists := frame[pname]; exists {frame[dst] = val}
		case 0x1D: // PROPSET
			pname := inst.args[0].str
			frame[pname] = vm_eval(inst.args[2], frame)
		}
	}

	return {kind = .None}, true
}
