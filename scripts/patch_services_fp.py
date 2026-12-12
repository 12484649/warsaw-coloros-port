"""Patch fingerprint enrollment reporting in the ColorOS 17 services DEX."""

import argparse
import hashlib
import struct
import tempfile
import zlib
from pathlib import Path


def unpack(fmt, data, offset):
    return struct.unpack_from("<" + fmt, data, offset)


def u32(data, offset):
    return unpack("I", data, offset)[0]


def uleb(data, offset, signed=False):
    value = 0
    for shift in range(0, 35, 7):
        byte = data[offset]
        offset += 1
        value |= (byte & 127) << shift
        if byte < 128:
            if signed and byte & 64:
                value -= 1 << (shift + 7)
            return value, offset
    raise ValueError("Invalid LEB128")


def encode_uleb(value):
    result = bytearray()
    while value >= 128:
        result.append((value & 127) | 128)
        value >>= 7
    result.append(value)
    return result


class Dex:
    def __init__(self, data):
        self.data = data
        self.tables = [unpack("II", data, off) for off in range(56, 104, 8)]

    def row(self, table, index, fmt):
        count, offset = self.tables[table - 1]
        if not 0 <= index < count:
            raise ValueError(f"Invalid table {table} index {index}")
        return unpack(fmt, self.data, offset + index * struct.calcsize("<" + fmt))

    def string(self, index):
        offset, = self.row(1, index, "I")
        _, start = uleb(self.data, offset)
        return self.data[start:self.data.index(0, start)].decode("utf-8", "replace")

    def ty(self, index):
        return self.string(self.row(2, index, "I")[0])

    def proto(self, index):
        _, ret, off = self.row(3, index, "III")
        args = tuple(self.ty(x) for x in unpack(f"{u32(self.data, off)}H", self.data, off + 4)) if off else ()
        return args, self.ty(ret)

    def method(self, index):
        owner, proto, name = self.row(5, index, "HHI")
        args, ret = self.proto(proto)
        return f"{self.ty(owner)}->{self.string(name)}({''.join(args)}){ret}"

    def field(self, index):
        owner, ty, name = self.row(4, index, "HHI")
        return f"{self.ty(owner)}->{self.string(name)}:{self.ty(ty)}"

    def classes(self):
        for index in range(self.tables[5][0]):
            yield self.row(6, index, "8I")

    def class_data(self, offset):
        if not offset:
            return
        counts = []
        for _ in range(4):
            count, offset = uleb(self.data, offset)
            counts.append(count)
        for group, count in enumerate(counts):
            index = 0
            for _ in range(count):
                delta, offset = uleb(self.data, offset)
                index += delta
                flags, offset = uleb(self.data, offset)
                start = offset
                code = 0
                if group >= 2:
                    code, offset = uleb(self.data, offset)
                yield group, index, flags, code, start, offset

    def code(self, offset):
        registers, ins, outs, tries, debug, size = unpack("4H2I", self.data, offset)
        words = unpack(f"{size}H", self.data, offset + 16)
        return (registers, ins, outs, tries, debug), words


# Widths in code units for the ordinary DEX 039 opcodes.
WIDTH = {
    **dict.fromkeys([0x00, 0x01, 0x04, 0x07, *range(0x0a, 0x13), 0x1d, 0x1e, 0x21, 0x27, 0x28,
                     *range(0x7b, 0x90), *range(0xb0, 0xd0)], 1),
    **dict.fromkeys([0x02, 0x05, 0x08, 0x13, 0x15, 0x16, 0x19, 0x1a, 0x1c, 0x1f, 0x20, 0x22, 0x23,
                     0x29, *range(0x2d, 0x3e), *range(0x44, 0x6e), *range(0x90, 0xb0),
                     *range(0xd0, 0xe3), 0xfe, 0xff], 2),
    **dict.fromkeys([0x03, 0x06, 0x09, 0x14, 0x17, 0x1b, *range(0x24, 0x27), 0x2a, 0x2b, 0x2c,
                     *range(0x6e, 0x73), *range(0x74, 0x79), 0xfc, 0xfd], 3),
    0x18: 5, 0xfa: 4, 0xfb: 4,
}


def instructions(words):
    pc = 0
    while pc < len(words):
        word = words[pc]
        if word == 0x100:
            width = 4 + 2 * words[pc + 1]
        elif word == 0x200:
            width = 2 + 4 * words[pc + 1]
        elif word == 0x300:
            count = words[pc + 2] | words[pc + 3] << 16
            width = 4 + (words[pc + 1] * count + 1) // 2
        else:
            width = WIDTH[word & 255]
        if pc + width > len(words):
            raise ValueError(f"Truncated instruction at {pc:#x}")
        yield pc, words[pc:pc + width]
        pc += width


SENSORS = "Lcom/android/server/biometrics/sensors/"
IDENTIFIER = "Landroid/hardware/biometrics/BiometricAuthenticator$Identifier;"
SIGNATURE = f"->onEnrollResult({IDENTIFIER}I)V"
ENROLL = SENSORS + "EnrollClient;"
FINGERPRINT = SENSORS + "fingerprint/aidl/FingerprintEnrollClient;"
CONVERTER = SENSORS + "ClientMonitorCallbackConverter;"
INPUT_SHA256 = "fe6120c3fe537a0d46113288e4735af07d169e3bd7760a1f5e16df2217278f4b"
FIXED_SECTIONS = {0: 112, 1: 4, 2: 4, 3: 12, 4: 8, 5: 8, 6: 32}
ALIGNED = {*FIXED_SECTIONS, 0x1000, 0x1001, 0x1003, 0x2001, 0x2006}


def need(condition, message):
    if not condition:
        raise ValueError(message)


def align4(offset):
    return (offset + 3) & ~3


def dex_map(data):
    need(data[:8] == b"dex\n039\0", "Expected standalone DEX 039")
    size, header, endian, link_size, link_off, map_off = unpack("6I", data, 32)
    data_size, data_off = unpack("2I", data, 104)
    need((size, header, endian, link_size, link_off) ==
         (len(data), 112, 0x12345678, 0, 0), "Unexpected DEX header")
    need(data_off + data_size == size and data_off <= map_off <= size - 4,
         "Invalid DEX data or map extent")
    need(data[12:32] == hashlib.sha1(data[32:]).digest(), "SHA-1 mismatch")
    need(u32(data, 8) == zlib.adler32(data[12:]), "Adler32 mismatch")
    count = u32(data, map_off)
    need(map_off + 4 + count * 12 <= size, "Truncated map")
    result = {}
    previous = -1
    for position in range(map_off + 4, map_off + 4 + count * 12, 12):
        kind, reserved, count, offset = unpack("HHII", data, position)
        need(kind not in result and not reserved and count > 0 and previous < offset < size,
             f"Invalid map entry {kind:#x}")
        need(kind not in ALIGNED or offset % 4 == 0, f"Unaligned map entry {kind:#x}")
        result[kind] = (count, offset, position)
        previous = offset
    need(result[0][:2] == (1, 0) and result[0x1000][:2] == (1, map_off),
         "Header/map entries do not agree")
    for kind in range(1, 7):
        need(result[kind][:2] == unpack("II", data, 48 + 8 * kind),
             f"Header/map table {kind} mismatch")
    need(min(off for kind, (_, off, _) in result.items() if kind >= 0x1000) == data_off,
         "Incorrect data_off")
    return result


def code_extent(data, off):
    """Return the unpadded end, try records and decoded handler list."""
    registers, ins, _, tries, _, size = unpack("4H2I", data, off)
    need(registers >= ins and size > 0, f"Invalid code header at {off:#x}")
    end = off + 16 + size * 2
    if not tries:
        return end, [], {}
    if size % 2:
        need(unpack("H", data, end)[0] == 0, f"Invalid code padding at {off:#x}")
        end += 2
    records = [unpack("IHH", data, end + 8 * i) for i in range(tries)]
    base = end + 8 * tries
    count, end = uleb(data, base)
    handlers = {}
    for _ in range(count):
        relative = end - base
        pairs, end = uleb(data, end, signed=True)
        catches = []
        for _ in range(abs(pairs)):
            ty, end = uleb(data, end)
            address, end = uleb(data, end)
            catches.append((ty, address))
        if pairs <= 0:
            address, end = uleb(data, end)
            catches.append((None, address))
        need(all(address < size for _, address in catches), "Handler is outside its method")
        handlers[relative] = catches
    previous_end = 0
    for start, length, handler in records:
        need(previous_end <= start < start + length <= size and handler in handlers,
             f"Invalid try at code item {off:#x}")
        previous_end = start + length
    return end, records, handlers


def end_debug(data, pos):
    _, pos = uleb(data, pos)
    count, pos = uleb(data, pos)
    for _ in range(count):
        _, pos = uleb(data, pos)
    while data[pos]:
        op = data[pos]
        pos += 1
        for _ in range({1: 1, 2: 1, 3: 3, 4: 4, 5: 1, 6: 1, 9: 1}.get(op, 0)):
            _, pos = uleb(data, pos)
    return pos + 1


def end_array(data, pos, annotation=False):
    if annotation:
        _, pos = uleb(data, pos)
    count, pos = uleb(data, pos)
    for _ in range(count):
        if annotation:
            _, pos = uleb(data, pos)
        tag = data[pos]
        pos += 1
        kind = tag & 31
        if kind in (0x1c, 0x1d):
            pos = end_array(data, pos, annotation=kind == 0x1d)
        elif kind not in (0x1e, 0x1f):
            pos += (tag >> 5) + 1
    return pos


def layout(dex):
    """Walk every mapped item and collect all relocatable file offsets."""
    data = dex.data
    mapping = dex_map(data)
    refs = {}
    items = {}

    def ref(pos, kind, end=None):
        if end is None:
            value = u32(data, pos)
            end = pos + 4
            encoded = False
        else:
            value = uleb(data, pos)[0]
            encoded = True
        refs[pos] = (value, end, encoded, kind)

    ref(52, 0x1000)
    ref(108, 0x2001)
    for kind in range(1, 7):
        ref(52 + 8 * kind, kind)
    sections = list(mapping.items())
    for number, (kind, (count, offset, map_pos)) in enumerate(sections):
        limit = sections[number + 1][1][1] if number + 1 < len(sections) else len(data)
        ref(map_pos + 8, kind)
        starts = {}
        pos = offset
        for _ in range(count):
            if kind in ALIGNED:
                aligned = align4(pos)
                need(not any(data[pos:aligned]), f"Nonzero padding before {aligned:#x}")
                pos = aligned
            start = pos
            if kind in FIXED_SECTIONS:
                if kind == 1:
                    ref(pos, 0x2002)
                if kind == 3:
                    ref(pos + 8, 0x1001)
                if kind == 6:
                    for field, target in ((12, 0x1001), (20, 0x2006), (24, 0x2000), (28, 0x2005)):
                        ref(pos + field, target)
                pos += FIXED_SECTIONS[kind]
            elif kind == 0x1000:
                pos += 4 + 12 * u32(data, pos)
            elif kind == 0x1001:
                pos += 4 + 2 * u32(data, pos)
            elif kind == 0x1003:
                count_entries = u32(data, pos)
                pos += 4
                for _ in range(count_entries):
                    ref(pos, 0x2004)
                    pos += 4
            elif kind == 0x2000:
                for group, _, _, _, leb_start, end in dex.class_data(pos):
                    if group >= 2:
                        ref(leb_start, 0x2001, end)
                    pos = end
                need(pos > start, f"Unexpected empty class_data at {start:#x}")
            elif kind == 0x2001:
                ref(pos + 8, 0x2003)
                pos = code_extent(data, pos)[0]
            elif kind == 0x2002:
                _, pos = uleb(data, pos)
                pos = data.index(0, pos) + 1
            elif kind == 0x2003:
                pos = end_debug(data, pos)
            elif kind in (0x2004, 0x2005):
                pos = end_array(data, pos + (kind == 0x2004), annotation=kind == 0x2004)
            elif kind == 0x2006:
                ref(pos, 0x1003)
                counts = unpack("III", data, pos + 4)
                pos += 16
                need(not counts[2], "Input with parameter annotations requires annotation-set-ref support")
                for _ in range(sum(counts)):
                    ref(pos + 4, 0x1003)
                    pos += 8
            else:
                raise ValueError(f"Unsupported map type {kind:#x}")
            need(pos <= limit, f"Map item at {start:#x} overlaps the next section")
            starts[start] = pos
        need(limit - pos < 4 and not any(data[pos:limit]),
             f"Unmapped bytes after section {kind:#x} at {pos:#x}")
        items[kind] = starts
    for value, _, _, kind in refs.values():
        need(not value or value in items[kind], f"Invalid {kind:#x} reference to {value:#x}")
    return items, refs


def target_method(dex, owner):
    for cls in dex.classes():
        if dex.ty(cls[0]) == owner:
            for group, index, flags, code, _, _ in dex.class_data(cls[6]):
                if group >= 2 and dex.method(index) == owner + SIGNATURE:
                    return index, flags, code
            break
    raise ValueError(f"Missing {owner + SIGNATURE}")


class CodeBuilder:
    def __init__(self, words):
        self.words = list(words)
        self.labels = {}
        self.fixups = []

    def label(self, name):
        self.labels[name] = len(self.words)

    def emit(self, *words):
        self.words.extend(words)

    def branch(self, opcode, target):
        self.fixups.append((len(self.words), target))
        self.emit(opcode, 0)

    def finish(self):
        for pc, target in self.fixups:
            address = self.labels[target] if isinstance(target, str) else target
            delta = address - pc
            need(delta != 0 and -32768 <= delta <= 32767, "Invalid generated branch")
            self.words[pc + 1] = delta & 0xffff
        return self.words


def replacement(dex, code):
    (regs, ins, outs, tries, debug), original = dex.code(code)
    _, records, handlers = code_extent(dex.data, code)
    need((regs, ins, outs, tries, len(original)) == (15, 3, 7, 1, 126),
         "Unexpected enrollment code shape")
    need(dex.ty(0x20af) == FINGERPRINT and dex.field(0x904d) == ENROLL + "->mTimeoutSec:I",
         "Unexpected AIDL type or progress field")
    need(records == [(0x0d, 3, 1)] and
         [(dex.ty(ty), addr) for ty, addr in handlers[1]] == [("Landroid/os/RemoteException;", 0x11)],
         "Unexpected listener exception handler")
    edits = CodeBuilder(original)
    listener = original[0x0d:0x10]
    store = original[0x23:0x26]
    need(dex.method(listener[1]) == CONVERTER + SIGNATURE and
         "->addBiometricForUser(" in dex.method(store[1]), "Unexpected listener or storage call")

    # v12=this, v13=identifier, v14=raw remaining. v2 holds the converter.
    # The AIDL constructor passes 0 for mTimeoutSec, which this DEX only writes
    # in the superclass constructor. For AIDL only, use it as last UI count.
    for pc, label in ((0x0d, "progress"), (0x23, "registered")):
        edits.words[pc:pc + 3] = [0x0029, 0, 0]
        edits.fixups.append((pc, label))
    edits.label("progress")
    edits.emit(0xc020, 0x20af)               # instance-of v0, v12, AIDL client
    edits.branch(0x0038, "raw_listener")     # if-eqz v0
    edits.branch(0x0e38, 0x17)               # genuine 0 goes to normal storage first
    edits.branch(0x0e3a, "raw_listener")     # preserve negative input behavior
    edits.emit(0xc052, 0x904d)               # iget v0, v12, mTimeoutSec
    edits.branch(0x0039, "decrement")        # if-nez v0
    edits.emit(0x0013, 19)                   # const/16 v0, 19
    edits.branch(0x0029, "send_progress")
    edits.label("decrement")
    edits.emit(0x0313, 11)                   # const/16 v3, 11
    edits.branch(0x3037, 0x17)               # if-le v0, v3; suppress repeats
    edits.emit(0x00d8, 0xff00)               # add-int/lit8 v0, v0, -1
    edits.label("send_progress")
    edits.emit(0xc059, 0x904d)               # iput v0, v12, mTimeoutSec
    edits.label("try_progress")
    edits.emit(*listener[:2], 0x00d2)        # converter(v13, v0)
    edits.branch(0x0029, 0x17)
    edits.label("raw_listener")
    edits.emit(*listener)                    # converter(v13, v14)
    edits.label("end_progress")
    edits.branch(0x0029, 0x17)

    edits.label("registered")
    edits.emit(*store)                       # original addBiometricForUser call
    edits.emit(0xc020, 0x20af)
    edits.branch(0x0038, 0x26)               # Face resumes original code
    edits.emit(0xc052, 0x904d)
    edits.label("try_completion")
    edits.branch(0x0039, "finish_sequence")
    edits.emit(0x0013, 19, *listener[:2], 0x00d2)
    edits.label("finish_sequence")
    for remaining in (10, 5, 0):
        edits.emit(0x0013, remaining, *listener[:2], 0x00d2)
    edits.label("end_completion")
    edits.branch(0x0029, 0x26)
    edits.label("catch_completion")
    edits.emit(*original[0x11:0x17])         # original move-exception and Slog.e
    edits.branch(0x0029, 0x26)               # bookkeeping still finishes on RemoteException

    words = edits.finish()
    remote_type = handlers[1][0][0]
    first_handler = bytes([1]) + encode_uleb(remote_type) + encode_uleb(0x11)
    second_handler = bytes([1]) + encode_uleb(remote_type) + encode_uleb(edits.labels["catch_completion"])
    out_tries = [
        ("try_progress", "end_progress", 1),
        ("try_completion", "end_completion", 1 + len(first_handler)),
    ]
    result = bytearray(struct.pack("<4H2I", regs, ins, outs, len(out_tries), debug, len(words)))
    result.extend(struct.pack(f"<{len(words)}H", *words))
    if len(words) % 2:
        result.extend(b"\0\0")
    for start, end, handler in out_tries:
        result.extend(struct.pack("<IHH", edits.labels[start], edits.labels[end] - edits.labels[start], handler))
    result.extend(bytes([2]) + first_handler + second_handler)
    return result


def patch(data):
    need(hashlib.sha256(data).hexdigest() == INPUT_SHA256,
         "Input differs from the inspected ColorOS 17 services DEX")
    dex = Dex(data)
    _, _, target = target_method(dex, ENROLL)
    items, refs = layout(dex)
    boundary = align4(items[0x2001][target])
    code = replacement(dex, target)
    code.extend(b"\0" * (-len(code) % 4))
    delta = len(code) - (boundary - target)
    need(delta > 0 and delta % 4 == 0, "Unexpected code expansion")
    output = bytearray(data[:target]) + code + data[boundary:]
    for pos, (value, end, encoded, _) in refs.items():
        if value < boundary:
            continue
        new_pos = pos + (delta if pos >= boundary else 0)
        new_value = value + delta
        if encoded:
            raw = encode_uleb(new_value)
            need(len(raw) == end - pos, f"code_off ULEB128 width changes at {pos:#x}")
            output[new_pos:new_pos + len(raw)] = raw
        else:
            struct.pack_into("<I", output, new_pos, new_value)
    struct.pack_into("<I", output, 32, len(output))
    struct.pack_into("<I", output, 104, u32(data, 104) + delta)
    output[12:32] = hashlib.sha1(output[32:]).digest()
    struct.pack_into("<I", output, 8, zlib.adler32(output[12:]))
    layout(Dex(output))
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input_dex", type=Path)
    parser.add_argument("output_dex", type=Path)
    args = parser.parse_args()
    temp_path = None
    try:
        need(args.input_dex.resolve() != args.output_dex.resolve(), "Use a different output path")
        if args.output_dex.exists():
            need(not args.output_dex.samefile(args.input_dex), "Use a different output file")
        result = patch(args.input_dex.read_bytes())
        with tempfile.NamedTemporaryFile(dir=args.output_dex.parent, delete=False) as temp:
            temp_path = Path(temp.name)
            temp.write(result)
        temp_path.replace(args.output_dex)
    except (ValueError, OSError, IndexError, KeyError, struct.error) as error:
        parser.exit(1, f"{error}\n")
    finally:
        if temp_path is not None:
            temp_path.unlink(missing_ok=True)
    print(f"Wrote {args.output_dex} ({len(result):,} bytes)")


if __name__ == "__main__":
    main()
