"""Check the ColorOS fingerprint DEX patch and disassemble its changed method."""

import argparse
import hashlib
from collections import deque
from pathlib import Path

from patch_services_fp import (
    CONVERTER, ENROLL, FINGERPRINT, IDENTIFIER, INPUT_SHA256, SIGNATURE,
    Dex, align4, code_extent, instructions, layout, need, target_method, u32, unpack,
)


STRING = "Ljava/lang/String;"
THROWABLE = "Ljava/lang/Throwable;"
REMOTE = "Landroid/os/RemoteException;"
FIELD = ENROLL + "->mTimeoutSec:I"
PRIMITIVE = {"I", "Z", "0", "1", "J", "J.high"}
NAMES = {
    0x00: "nop", 0x0a: "move-result", 0x0b: "move-result-wide",
    0x0c: "move-result-object", 0x0d: "move-exception", 0x0e: "return-void",
    0x12: "const/4", 0x13: "const/16", 0x1a: "const-string", 0x1b: "const-string/jumbo",
    0x20: "instance-of", 0x22: "new-instance", 0x28: "goto", 0x29: "goto/16",
    0x37: "if-le", 0x38: "if-eqz", 0x39: "if-nez", 0x3a: "if-ltz",
    0x52: "iget", 0x53: "iget-wide", 0x54: "iget-object", 0x55: "iget-boolean",
    0x59: "iput", 0x6e: "invoke-virtual", 0x70: "invoke-direct", 0x71: "invoke-static",
    0x72: "invoke-interface", 0x74: "invoke-virtual/range",
    0x9c: "sub-long", 0xd8: "add-int/lit8",
}
INVOKES = {0x6e, 0x70, 0x71, 0x72, 0x74}
MOVES = {0x0a, 0x0b, 0x0c}
GOTOS = {0x28, 0x29}
IFS = {0x37, 0x38, 0x39, 0x3a}


def signed(value, bits):
    high = 1 << (bits - 1)
    return (value ^ high) - high


def arguments(word, third, op):
    if op == 0x74:
        return tuple(range(third, third + (word >> 8)))
    count = word >> 12
    need(count <= 5, "invoke argument count exceeds format 35c")
    return tuple([*((third >> i) & 15 for i in (0, 4, 8, 12)), (word >> 8) & 15][:count])


def decode(words):
    for pc, row in instructions(words):
        word = row[0]
        op = word & 255
        a, b, aa = (word >> 8) & 15, word >> 12, word >> 8
        regs, extra = (), None
        if op in INVOKES:
            regs, extra = arguments(word, row[2], op), row[1]
        elif op in MOVES or op == 0x0d:
            regs = (aa,)
        elif op in (0x12, 0x13):
            regs, extra = ((a,), signed(b, 4)) if op == 0x12 else ((aa,), signed(row[1], 16))
        elif op in (0x1a, 0x1b, 0x22):
            regs = (aa,)
            extra = row[1] if op != 0x1b else row[1] | row[2] << 16
        elif op in (0x20, 0x52, 0x53, 0x54, 0x55, 0x59):
            regs, extra = (a, b), row[1]
        elif op in GOTOS or op in IFS:
            regs = (a, b) if op == 0x37 else (aa,) if op in IFS else ()
            extra = pc + (signed(aa, 8) if op == 0x28 else signed(row[1], 16))
        elif op in (0x9c, 0xd8):
            regs = (aa, row[1] & 255)
            if op == 0x9c:
                regs += (row[1] >> 8,)
            else:
                extra = signed(row[1] >> 8, 8)
        else:
            need(op in (0, 0x0e) and aa == 0, f"Unsupported instruction at {pc:#x}")
        yield pc, (op, regs, extra, pc + len(row))


def verify_relocation(original, patched):
    old_items, old_refs = layout(original)
    new_items, new_refs = layout(patched)
    target = target_method(original, ENROLL)[2]
    boundary = align4(old_items[0x2001][target])
    new_boundary = align4(new_items[0x2001][target])
    delta = new_boundary - boundary
    need(delta == len(patched.data) - len(original.data) > 0, "Unexpected extra data")
    need(u32(patched.data, 104) == u32(original.data, 104) + delta, "Incorrect data_size")

    def shifted(pos):
        return pos + delta if pos >= boundary else pos

    need(set(old_items) == set(new_items), "Map section types changed")
    for kind in old_items:
        expected = {shifted(a): shifted(b) if a >= boundary else b for a, b in old_items[kind].items()}
        if kind == 0x2001:
            expected[target] = new_items[kind][target]
        need(expected == new_items[kind], f"Incorrect item relocation for {kind:#x}")

    # Strip the enlarged item and mask only the known changing metadata.
    # A byte-for-byte comparison then covers all other code and all other DEX data.
    before = bytearray(original.data[:target] + original.data[boundary:])
    after = bytearray(patched.data[:target] + patched.data[new_boundary:])
    for start, end in ((8, 36), (104, 108)):
        before[start:end] = after[start:end]

    for pos, (value, end, encoded, kind) in old_refs.items():
        actual = new_refs[shifted(pos)]
        need(actual == (shifted(value), shifted(pos) + end - pos, encoded, kind),
             f"Incorrect reference relocation at {pos:#x}")
        if value < boundary:
            continue
        if pos < target:
            before[pos:end] = after[pos:end]
        elif pos >= boundary:
            start = pos - (boundary - target)
            before[start:start + end - pos] = after[start:start + end - pos]
    need(len(old_refs) == len(new_refs) and before == after, "Unexpected data or code changes")

    _, old = original.code(target)
    _, new = patched.code(target)
    need(old[:0x0d] == new[:0x0d] and old[0x10:0x23] == new[0x10:0x23] and
         old[0x26:] == new[0x26:len(old)], "Unexpected edits to original instructions")
    for owner in (ENROLL, FINGERPRINT, CONVERTER):
        index, flags, address = target_method(original, owner)
        need(target_method(patched, owner) == (index, flags, shifted(address)), "Method identity changed")
        print(f"{owner + SIGNATURE} code_off {address:#x} -> {shifted(address):#x}")
    print(f"Verified {len(old_items)} mapped sections, {len(old_refs):,} file-offset references, "
          f"and byte-for-byte preservation outside the enlarged code item and relocation metadata.")
    return target


def verify_state_slot(dex):
    field_ids = {i for i in range(dex.tables[3][0])
                 if dex.field(i).endswith("->mTimeoutSec:I")}
    need(len(field_ids) == 1, "Unexpected mTimeoutSec alias in services classes.dex")
    refs = []
    fingerprint_constructors = 0
    for cls in dex.classes():
        owner = dex.ty(cls[0])
        if owner == FINGERPRINT:
            need(dex.ty(cls[2]) == ENROLL, "Unexpected fingerprint superclass")
        for group, index, _, code, _, _ in dex.class_data(cls[6]):
            if group < 2 or not code:
                continue
            rows = tuple(instructions(dex.code(code)[1]))
            for _, words in rows:
                opcode = words[0] & 255
                if 0x52 <= opcode <= 0x6d and words[1] in field_ids:
                    refs.append((dex.method(index), opcode))
            if owner == FINGERPRINT and "-><init>(" in dex.method(index):
                fingerprint_constructors += 1
                # The constructor passes v0..v14 to super. The timeout is v9.
                original = dict(rows)
                need(original[0x10] == (0x0912,) and original[0x27] == (0x0f76, 0xe152, 0),
                     "The fingerprint timeout field does not start at zero")
                need(not any(0x10 < pc < 0x27 and (row[0] >> 8) & 15 == 9
                             for pc, row in rows), "Fingerprint timeout argument is overwritten")
    need(fingerprint_constructors == 1 and len(refs) == 1 and
         refs[0][0].startswith(ENROLL + "-><init>(") and refs[0][1] == 0x59,
         "Original mTimeoutSec is used outside its initialization")
    print("Original AIDL timeout slot starts at zero and has no readers in services classes.dex.")


def verify_types(dex, target, decoded, records, handlers):
    (registers, inputs, outs, _, _), words = dex.code(target)
    need((registers, inputs, outs) == (15, 3, 7), "Wrong method frame")
    catch_edges = {}
    catch_addresses = {}
    parents = {}
    for cls in dex.classes():
        superclass = () if cls[2] == 0xffffffff else (dex.ty(cls[2]),)
        interfaces = cls[3]
        interface_ids = unpack(f"{u32(dex.data, interfaces)}H", dex.data, interfaces + 4) if interfaces else ()
        parents[dex.ty(cls[0])] = superclass + tuple(dex.ty(i) for i in interface_ids)
    parents[REMOTE] = (THROWABLE,)

    for start, size, index in records:
        need(start in decoded and (start + size in decoded or start + size == len(words)),
             "Try range does not end on an instruction boundary")
        for type_id, address in handlers[index]:
            need(type_id is not None and dex.ty(type_id) == REMOTE, "Wrong catch type")
            need(address in decoded and decoded[address][0] == 0x0d, "Invalid catch target")
            catch_addresses[address] = REMOTE
            for pc in decoded:
                if start <= pc < start + size and decoded[pc][0] in INVOKES:
                    catch_edges[pc] = address

    def is_ref(value):
        return isinstance(value, str) and value.startswith(("L", "["))

    def accepts(actual, expected):
        if actual == expected:
            return True
        if expected in ("I", "Z"):
            return actual in ({"I", "Z", "0", "1"} if expected == "I" else {"0", "1"})
        if is_ref(expected):
            if actual == "0" or (expected == "Ljava/lang/Object;" and is_ref(actual)):
                return True
            return any(accepts(parent, expected) for parent in parents.get(actual, ()))
        return False

    prev = {}
    for pc, (op, regs, extra, next_pc) in decoded.items():
        prev[next_pc] = pc
        need(all(0 <= r < registers for r in regs), f"Register out of bounds at {pc:#x}")
        if op in IFS or op in GOTOS:
            need(extra != pc and extra in decoded and decoded[extra][0] not in MOVES | {0x0d},
                 f"Invalid branch at {pc:#x}")
        if op in MOVES:
            need(pc in prev and decoded[prev[pc]][0] in INVOKES, f"Orphan move-result at {pc:#x}")
        if op == 0x0d:
            need(pc in catch_addresses, f"Orphan move-exception at {pc:#x}")
        if op in INVOKES:
            need(len(regs) <= outs, f"Invoke exceeds outs_size at {pc:#x}")

    states = {0: (None,) * (registers - inputs) + (ENROLL, IDENTIFIER, "I")}
    pending = deque([0])
    operand_types = {}

    def merge_type(left, right):
        if left == right:
            return left
        if left in ("I", "Z", "0", "1") and right in ("I", "Z", "0", "1"):
            return "I"
        if left == "0" and is_ref(right):
            return right
        if right == "0" and is_ref(left):
            return left
        if is_ref(left) and is_ref(right):
            common = left
            while common:
                if accepts(right, common):
                    return common
                common = next(iter(parents.get(common, ())), None)
            return "Ljava/lang/Object;"
        return None

    def offer(address, state, exceptional=False):
        need(address in decoded, "Execution can fall off the method")
        need(exceptional == (address in catch_addresses), f"Invalid entry to {address:#x}")
        state = tuple(state)
        previous = states.get(address)
        joined = tuple(map(merge_type, previous, state)) if previous is not None else state
        if previous != joined:
            states[address] = joined
            pending.append(address)

    while pending:
        pc = pending.popleft()
        op, regs, extra, next_pc = decoded[pc]
        state = list(states[pc])
        reads = {}
        writes = {}

        def check(reg, expected):
            value = state[reg]
            need(accepts(value, expected),
                 f"{pc:#x}: v{reg} has {value!r}, requires {expected}")
            reads[reg] = value

        def wide(reg):
            need(reg + 1 < registers, f"Wide register out of bounds at {pc:#x}")
            check(reg, "J")
            check(reg + 1, "J.high")

        def write(reg, value):
            if state[reg] == "J":
                state[reg + 1] = None
            elif state[reg] == "J.high":
                state[reg - 1] = None
            state[reg] = value
            writes[reg] = value

        if pc in catch_edges:
            offer(catch_edges[pc], state, exceptional=True)
        if op in (0x12, 0x13, 0x1a, 0x1b, 0x22, 0x0d):
            if op in (0x1a, 0x1b):
                dex.string(extra)
                ty = STRING
            elif op == 0x22:
                ty = ("uninitialized", dex.ty(extra), pc)
            elif op == 0x0d:
                ty = catch_addresses[pc]
            else:
                ty = str(extra) if extra in (0, 1) else "I"
            write(regs[0], ty)
        elif op == 0x20:
            check(regs[1], "Ljava/lang/Object;")
            dex.ty(extra)
            write(regs[0], "Z")
        elif op in (0x52, 0x53, 0x54, 0x55, 0x59):
            owner, field_type, _ = dex.row(4, extra, "HHI")
            ty = dex.ty(field_type)
            check(regs[1], dex.ty(owner))
            need((op == 0x54 and is_ref(ty)) or
                 (op != 0x54 and ty == {0x52: "I", 0x53: "J", 0x55: "Z", 0x59: "I"}[op]),
                 f"Field opcode/type mismatch at {pc:#x}")
            if op == 0x59:
                check(regs[0], ty)
            else:
                if ty == "J":
                    need(regs[0] + 1 < registers, "Invalid wide iget")
                    write(regs[0] + 1, "J.high")
                write(regs[0], ty)
        elif op in INVOKES:
            owner, proto, name = dex.row(5, extra, "HHI")
            owner, name = dex.ty(owner), dex.string(name)
            args, _ = dex.proto(proto)
            index = 0
            if op != 0x71:
                receiver = regs[0]
                if name == "<init>":
                    value = state[receiver]
                    need(op == 0x70 and isinstance(value, tuple) and value[:2] == ("uninitialized", owner),
                         "Invalid constructor receiver")
                    reads[receiver] = value
                    state = [owner if r == value else r for r in state]
                    writes[receiver] = owner
                else:
                    check(receiver, owner)
                index = 1
            for ty in args:
                reg = regs[index]
                if ty == "J":
                    need(regs[index + 1] == reg + 1, "Nonconsecutive wide invoke registers")
                    wide(reg)
                    index += 2
                else:
                    check(reg, ty)
                    index += 1
            need(index == len(regs), f"Invoke/prototype mismatch at {pc:#x}")
        elif op in MOVES:
            from_pc = prev[pc]
            result = dex.proto(dex.row(5, decoded[from_pc][2], "HHI")[1])[1]
            if op == 0x0b:
                need(result == "J" and regs[0] + 1 < registers, "Invalid move-result-wide")
                write(regs[0] + 1, "J.high")
            else:
                need((op == 0x0c and is_ref(result)) or (op == 0x0a and result in ("I", "Z")),
                     "Invalid move-result kind")
            write(regs[0], result)
        elif op in (0x9c, 0xd8):
            if op == 0x9c:
                wide(regs[1])
                wide(regs[2])
                need(regs[0] + 1 < registers, "Invalid wide arithmetic destination")
                write(regs[0] + 1, "J.high")
                write(regs[0], "J")
            else:
                check(regs[1], "I")
                write(regs[0], "I")
        elif op in IFS:
            for reg in regs:
                check(reg, "Ljava/lang/Object;" if op in (0x38, 0x39) and is_ref(state[reg]) else "I")
        elif op not in GOTOS | {0, 0x0e}:
            raise ValueError(f"No type rule for {op:#x}")
        need(state[-3:] == [ENROLL, IDENTIFIER, "I"], f"Input register modified at {pc:#x}")
        operand_types[pc] = reads, writes
        if op in GOTOS or op in IFS:
            offer(extra, state)
        if op not in GOTOS | {0x0e}:
            offer(next_pc, state)
    return operand_types


def trace(dex, decoded, records, handlers, raw_inputs, aidl=True, failed_counts=()):
    """Run the decoded method with stubbed platform calls and real branch operands."""
    events = []
    state = 0
    for raw in raw_inputs:
        registers = [None] * 12 + ["client", "identifier", raw]
        pc, result = 0, None
        for _ in range(len(decoded)):
            op, regs, extra, next_pc = decoded[pc]
            if op in (0x12, 0x13):
                registers[regs[0]] = extra
            elif op == 0x20:
                registers[regs[0]] = int(aidl and dex.ty(extra) == FINGERPRINT)
            elif op in (0x52, 0x53, 0x54, 0x55):
                name = dex.field(extra)
                registers[regs[0]] = state if name == FIELD else int("mRedLoggerExt" not in name)
                if op == 0x53:
                    registers[regs[0] + 1] = 0
            elif op == 0x59:
                need(aidl and dex.field(extra) == FIELD, "Unexpected state mutation")
                state = registers[regs[0]]
            elif op == 0xd8:
                registers[regs[0]] = registers[regs[1]] + extra
            elif op in INVOKES:
                method = dex.method(extra)
                values = tuple(registers[r] for r in regs)
                result = 1
                if method == CONVERTER + SIGNATURE:
                    need(values[1] == "identifier", "Mismatched listener identifier")
                    events.append(("listener", values[2]))
                    if values[2] in failed_counts:
                        index = next(i for start, size, i in records if start <= pc < start + size)
                        next_pc = handlers[index][0][1]
                else:
                    for name, event in (("addBiometricForUser", "store"),
                                        ("logOnEnrolled", "log"),
                                        ("onClientFinished", "finish")):
                        if "->" + name + "(" in method:
                            events.append((event, raw))
            elif op in MOVES:
                registers[regs[0]] = result
            elif op in GOTOS:
                next_pc = extra
            elif op in IFS:
                v = registers[regs[0]]
                taken = {0x37: lambda: v <= registers[regs[1]], 0x38: lambda: v == 0,
                         0x39: lambda: v != 0, 0x3a: lambda: v < 0}[op]()
                if taken:
                    next_pc = extra
            elif op == 0x0e:
                break
            pc = next_pc
        else:
            raise ValueError("Unexpected loop in patched method")
    return events


def describe(dex, instruction):
    op, regs, extra, _ = instruction
    operands = [f"v{x}" for x in regs]
    if op in INVOKES:
        operands.append(dex.method(extra))
    elif op in (0x1a, 0x1b):
        operands.append(repr(dex.string(extra)))
    elif op in (0x22, 0x20):
        operands.append(dex.ty(extra))
    elif op in (0x52, 0x53, 0x54, 0x55, 0x59):
        operands.append(dex.field(extra))
    elif op in GOTOS | IFS:
        operands.append(f"@{extra:04x}")
    elif extra is not None:
        operands.append(str(extra))
    return NAMES[op] + (" " + ", ".join(operands) if operands else "")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("original", type=Path)
    parser.add_argument("patched", type=Path)
    args = parser.parse_args()
    original = Dex(args.original.read_bytes())
    need(hashlib.sha256(original.data).hexdigest() == INPUT_SHA256, "Wrong baseline DEX")
    patched = Dex(args.patched.read_bytes())
    target = verify_relocation(original, patched)
    verify_state_slot(original)
    header, words = patched.code(target)
    _, records, handlers = code_extent(patched.data, target)
    decoded = dict(decode(words))
    operand_types = verify_types(patched, target, decoded, records, handlers)
    print(f"registers_size={header[0]} ins_size={header[1]} outs_size={header[2]} "
          f"tries_size={header[3]} insns_size={len(words)}")
    for pc, instruction in decoded.items():
        types = "unreachable"
        if pc in operand_types:
            reads, writes = operand_types[pc]
            types = ", ".join([*(f"v{r}={ty}" for r, ty in reads.items()),
                               *(f"v{r} <- {ty}" for r, ty in writes.items())])
        print(f"{pc:04x}  {describe(patched, instruction)}" + (f"  [{types}]" if types else ""))
    for start, size, index in records:
        print(f"try [{start:04x}, {start + size:04x}) -> " +
              ", ".join(f"{patched.ty(t)} @{a:04x}" for t, a in handlers[index]))

    def listener(*counts):
        return [("listener", n) for n in counts]

    finish = [("log", 0), ("finish", 0)]
    completion = [("store", 0)] + listener(10, 5, 0) + finish
    cases = [
        ([9, 8, 7, 3, 1, 0], True, (), listener(19, 18, 17, 16, 15) + completion),
        ([3, 3, 1, 9, 1, 1, 4, 1, 1, 1, 1, 0], True, (),
         listener(*range(19, 10, -1)) + completion),
        ([0], True, (), [("store", 0)] + listener(19, 10, 5, 0) + finish),
        ([1], True, (), listener(19)),
        ([3, 1, 0], False, (), listener(3, 1, 0) + [("store", 0)] + finish),
        ([1, 0], True, (5,), listener(19) + [("store", 0)] + listener(10, 5) + finish),
        ([2, 1, 0], True, (19,), listener(19, 18) + completion),
        ([0], False, (0,), listener(0) + [("store", 0)] + finish),
        ([-1, 1, 0], True, (), listener(-1, 19) + completion),
    ]
    for raw, aidl, failures, expected in cases:
        observed = trace(patched, decoded, records, handlers, raw, aidl, failures)
        need(observed == expected, f"Incorrect enrollment event order for {raw}: {observed}")
    print(f"Passed {len(cases)} decoded-bytecode behavior cases and static type checks.")
    print(f"DEX 039, file_size={len(patched.data)}, map_off={u32(patched.data, 52):#x}, "
          f"data_size={u32(patched.data, 104):#x}, Adler32={u32(patched.data, 8):08x}, "
          f"signature={patched.data[12:32].hex()}")
    print(f"SHA-256 {hashlib.sha256(patched.data).hexdigest()}")
    print("Verification scope: Python static checks and simulated callbacks; no ART execution.")


if __name__ == "__main__":
    main()
