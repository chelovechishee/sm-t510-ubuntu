# SPDX-License-Identifier: GPL-2.0-or-later
"""A small reader of flattened device trees (the DT specification's format),
for the shim's build checks on the PC: the memory banks, the reserved
regions and /chosen of a .dtb, without python3-libfdt."""

import struct

FDT_MAGIC = 0xD00DFEED
FDT_BEGIN_NODE, FDT_END_NODE, FDT_PROP, FDT_NOP, FDT_END = 1, 2, 3, 4, 9


class Node:
    def __init__(self, name, parent=None):
        self.name = name
        self.parent = parent
        self.props = {}
        self.children = []

    def path(self):
        if self.parent is None:
            return "/"
        p = self.parent.path()
        return (p if p != "/" else "") + "/" + self.name

    def child(self, name):
        """A child by its full name, or by its name without the unit
        address when that is unique."""
        for c in self.children:
            if c.name == name:
                return c
        m = [c for c in self.children if c.name.split("@")[0] == name]
        return m[0] if len(m) == 1 else None

    def u32(self, prop, default=None):
        v = self.props.get(prop)
        return default if v is None or len(v) != 4 else struct.unpack(">I", v)[0]

    def string(self, prop):
        v = self.props.get(prop)
        if v is None:
            return None
        if not v.endswith(b"\0"):
            raise ValueError("%s %s: not a string" % (self.path(), prop))
        return v[:-1].decode()


class Tree:
    def __init__(self, data):
        if len(data) < 40:
            raise ValueError("too short for an FDT header")
        (magic, total, off_struct, off_strings, off_rsv, version, _last,
         _boot_cpu, size_strings, size_struct) = struct.unpack_from(">10I", data, 0)
        if magic != FDT_MAGIC:
            raise ValueError("no FDT magic")
        if total > len(data) or version < 17:
            raise ValueError("FDT size %d of %d bytes, version %d" % (total, len(data), version))
        self.size = total
        self.memreserve = []
        off = off_rsv
        while True:
            addr, size = struct.unpack_from(">2Q", data, off)
            off += 16
            if addr == 0 and size == 0:
                break
            self.memreserve.append((addr, size))
        strings = data[off_strings:off_strings + size_strings]

        def name_at(o):
            return strings[o:strings.index(b"\0", o)].decode()

        off, end = off_struct, off_struct + size_struct
        node, self.root = None, None
        while off < end:
            tag = struct.unpack_from(">I", data, off)[0]
            off += 4
            if tag == FDT_BEGIN_NODE:
                z = data.index(b"\0", off)
                name = data[off:z].decode()
                off = (z + 1 + 3) & ~3
                n = Node(name, node)
                if node is None:
                    if self.root is not None:
                        raise ValueError("two root nodes")
                    self.root = n
                else:
                    node.children.append(n)
                node = n
            elif tag == FDT_END_NODE:
                if node is None:
                    raise ValueError("unbalanced END_NODE")
                node = node.parent
            elif tag == FDT_PROP:
                length, nameoff = struct.unpack_from(">2I", data, off)
                off += 8
                node.props[name_at(nameoff)] = bytes(data[off:off + length])
                off = (off + length + 3) & ~3
            elif tag == FDT_NOP:
                pass
            elif tag == FDT_END:
                break
            else:
                raise ValueError("unknown FDT tag %d" % tag)
        if self.root is None or node is not None:
            raise ValueError("no complete root node")

    def node(self, path):
        n = self.root
        for part in [p for p in path.split("/") if p]:
            n = n.child(part)
            if n is None:
                return None
        return n


def cells(value, n):
    v = 0
    for i in range(n):
        v = (v << 32) | struct.unpack_from(">I", value, 4 * i)[0]
    return v


def regs(node):
    """(address, size) pairs of node's reg, by its parent's cell counts."""
    p = node.parent
    ac = p.u32("#address-cells", 2)
    sc = p.u32("#size-cells", 1)
    v = node.props.get("reg", b"")
    step = 4 * (ac + sc)
    if step == 0 or len(v) % step:
        raise ValueError("%s: reg of %d bytes, cells %d+%d" % (node.path(), len(v), ac, sc))
    return [(cells(v[i:], ac), cells(v[i + 4 * ac:], sc)) for i in range(0, len(v), step)]


def memory_banks(tree):
    banks = []
    for n in tree.root.children:
        if n.string("device_type") == "memory" or n.name.split("@")[0] == "memory":
            banks += [r for r in regs(n) if r[1]]
    return banks


def reserved_regions(tree):
    """/memreserve/ entries and the /reserved-memory nodes that have a reg."""
    out = [(a, s, "/memreserve/") for a, s in tree.memreserve]
    rm = tree.node("/reserved-memory")
    if rm is not None:
        for n in rm.children:
            if "reg" in n.props and n.string("status") in (None, "okay", "ok"):
                out += [(a, s, n.path()) for a, s in regs(n) if s]
    return out
