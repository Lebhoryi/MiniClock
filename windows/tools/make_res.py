#!/usr/bin/env python3
"""Build a COFF .obj containing a PE .rsrc section (icon group + manifest).

Usage: python make_res.py <out.obj> <app.ico|-> <app.manifest>

Zig 0.17.1's `zig rc` needs resinator.exe which is not shipped in the pip wheel,
and lld-link does not accept raw .res files, so we emit a minimal x64 COFF object
with one `.rsrc` section and IMAGE_REL_AMD64_ADDR32NB relocations for the leaf
IMAGE_RESOURCE_DATA_ENTRY RVA fields. Pure Python stdlib, deterministic.
"""
import struct
import sys

RT_ICON = 3
RT_GROUP_ICON = 14
RT_MANIFEST = 24
LANG_EN_US = 0x0409


def parse_ico(blob):
    reserved, typ, count = struct.unpack_from("<HHH", blob, 0)
    if reserved != 0 or typ != 1:
        raise ValueError("not an ICO file")
    frames = []
    for i in range(count):
        w, h, colors, res, planes, bpp, size, offset = struct.unpack_from("<BBBBHHII", blob, 6 + i * 16)
        data = blob[offset:offset + size]
        if len(data) != size:
            raise ValueError("truncated icon frame")
        frames.append((w, h, colors, res, planes, bpp, data))
    return frames


def make_group_icon(frames):
    out = bytearray(struct.pack("<HHH", 0, 1, len(frames)))
    for i, (w, h, colors, res, planes, bpp, data) in enumerate(frames):
        # GRPICONDIRENTRY is 14 bytes: w,h,colors,reserved,planes,bpp,bytesInRes,nID
        out += struct.pack("<BBBBHHIH", w, h, colors, res, planes, bpp, len(data), i + 1)
    return bytes(out)


def build_rsrc(resources):
    """resources: list of (type_id, name_id, data_bytes) -> (section_bytes, reloc_offsets)."""
    # Group by type -> name.
    tree = {}
    for typ, name, data in resources:
        tree.setdefault(typ, {})[name] = data
    types = sorted(tree)

    # First pass: allocate directory structures (sizes known up front).
    # Layout: root dir, type dirs, name dirs, data entries, raw data.
    root_off = 0
    off = 16 + 8 * len(types)
    type_dir_off = {}
    for t in types:
        type_dir_off[t] = off
        off += 16 + 8 * len(tree[t])
    name_dir_off = {}
    for t in types:
        for n in sorted(tree[t]):
            name_dir_off[(t, n)] = off
            off += 16 + 8 * 1  # one language entry
    data_entry_off = {}
    for t in types:
        for n in sorted(tree[t]):
            data_entry_off[(t, n)] = off
            off += 16
    off = (off + 3) & ~3
    data_off = {}
    for t in types:
        for n in sorted(tree[t]):
            data_off[(t, n)] = off
            off += len(tree[t][n])
            off = (off + 3) & ~3

    buf = bytearray(off)
    relocs = []

    def put_dir(offset, entries, leaf=False):
        struct.pack_into("<IIHHHH", buf, offset, 0, 0, 0, 0, 0, len(entries))
        for i, (eid, target) in enumerate(entries):
            value = target if leaf else (0x80000000 | target)
            struct.pack_into("<II", buf, offset + 16 + i * 8, eid, value)

    put_dir(root_off, [(t, type_dir_off[t]) for t in types])
    for t in types:
        put_dir(type_dir_off[t], [(n, name_dir_off[(t, n)]) for n in sorted(tree[t])])
    for t in types:
        for n in sorted(tree[t]):
            put_dir(name_dir_off[(t, n)], [(LANG_EN_US, data_entry_off[(t, n)])], leaf=True)

    for t in types:
        for n in sorted(tree[t]):
            data = tree[t][n]
            de = data_entry_off[(t, n)]
            # OffsetToData is an RVA; link-time relocation adds the .rsrc section RVA.
            struct.pack_into("<IIII", buf, de, data_off[(t, n)], len(data), 0, 0)
            relocs.append(de)
            buf[data_off[(t, n)]:data_off[(t, n)] + len(data)] = data

    return bytes(buf), relocs


def build_coff(section_bytes, reloc_offsets):
    # Section data + relocations + symbol table + empty string table.
    section_name = b".rsrc\x00\x00\x00"
    size_raw = len(section_bytes)
    ptr_raw = 20 + 40  # file header + one section header
    ptr_reloc = (ptr_raw + size_raw + 3) & ~3
    raw_reloc = b"".join(struct.pack("<IIH", off, 0, 0x0003) for off in reloc_offsets)  # ADDR32NB, sym 0
    ptr_sym = ptr_reloc + len(raw_reloc)
    sym = section_name + struct.pack("<IhHBB", 0, 1, 0, 3, 0)  # value, section 1, type 0, static, no aux
    strtab = struct.pack("<I", 4)  # empty COFF string table

    out = bytearray()
    out += struct.pack(
        "<HHIIIHH", 0x8664, 1, 0, ptr_sym, 1, 0, 0
    )  # machine, nsec, time, symptr, nsym, optsize, characteristics
    out += section_name
    out += struct.pack(
        "<IIIIIIHHI",
        0,                      # VirtualSize
        0,                      # VirtualAddress
        size_raw,               # SizeOfRawData
        ptr_raw,                # PointerToRawData
        ptr_reloc,              # PointerToRelocations
        0,                      # PointerToLinenumbers
        len(reloc_offsets),     # NumberOfRelocations
        0,                      # NumberOfLinenumbers
        0x40300040,             # INITIALIZED_DATA | MEM_READ | ALIGN_4BYTES
    )
    out += section_bytes
    out += b"\x00" * (ptr_reloc - len(out))
    out += raw_reloc
    assert len(out) == ptr_sym
    out += sym
    out += strtab
    return bytes(out)


def main():
    if len(sys.argv) != 4:
        print("usage: make_res.py <out.obj> <app.ico|-> <app.manifest>", file=sys.stderr)
        return 2
    out_path, ico_path, manifest_path = sys.argv[1:4]
    resources = []
    frames = []
    if ico_path != "-":
        with open(ico_path, "rb") as f:
            frames = parse_ico(f.read())
        if not frames:
            raise ValueError("icon has no frames")
        for i, frame in enumerate(frames, 1):
            resources.append((RT_ICON, i, frame[6]))
        resources.append((RT_GROUP_ICON, 1, make_group_icon(frames)))
    with open(manifest_path, "rb") as f:
        resources.append((RT_MANIFEST, 1, f.read()))
    section, relocs = build_rsrc(resources)
    obj = build_coff(section, relocs)
    with open(out_path, "wb") as f:
        f.write(obj)
    print(f"{out_path} {len(obj)} bytes ({len(frames)} icon frames + manifest, .rsrc {len(section)} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
