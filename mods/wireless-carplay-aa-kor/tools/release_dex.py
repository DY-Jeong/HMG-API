"""Patch/check the pinned rc.9 hooks.jar; never resize a DEX section."""
import hashlib
import io
import struct
import sys
import zipfile
import zlib
from pathlib import Path


class Dex:
    def __init__(self, data):
        self.data = data
        if (data[:8] != b"dex\n035\0" or self.u32(32) != len(data)
                or data[12:32] != hashlib.sha1(data[32:]).digest()
                or self.u32(8) != zlib.adler32(data[12:])):
            raise ValueError("unexpected DEX header, SHA-1 or Adler32")
        self.strings, self.types, self.protos = (self.u32(i) for i in (60, 68, 76))

    def u32(self, pos):
        return struct.unpack_from("<I", self.data, pos)[0]

    def uleb(self, pos):
        value = 0
        for shift in range(0, 35, 7):
            b = self.data[pos]
            pos += 1
            value |= (b & 127) << shift
            if b < 128:
                return value, pos
        raise ValueError("invalid uleb128")

    def string(self, idx):
        _, pos = self.uleb(self.u32(self.strings + 4 * idx))
        return self.data[pos:self.data.index(0, pos)]

    def typename(self, idx):
        return self.string(self.u32(self.types + 4 * idx))

    def method_id(self, owner, name, args):
        matches = []
        for i in range(self.u32(88)):
            cls, proto, n = struct.unpack_from("<HHI", self.data, self.u32(92) + 8*i)
            if self.string(n) != name or self.typename(cls) != owner:
                continue
            _, ret, p = struct.unpack_from("<III", self.data, self.protos + 12*proto)
            params = struct.unpack_from(f"<{self.u32(p)}H", self.data, p+4) if p else ()
            if self.typename(ret) == b"V" and b"".join(map(self.typename, params)) == args:
                matches.append(i)
        idx, = matches
        return idx

    def code(self, owner, target):
        for i in range(self.u32(96)):
            c = self.u32(100) + 32*i
            if self.typename(self.u32(c)) != owner:
                continue
            p = self.u32(c+24)
            counts = []
            for _ in range(4):
                n, p = self.uleb(p)
                counts.append(n)
            for _ in range(2 * sum(counts[:2])):  # field_idx_diff and flags
                _, p = self.uleb(p)
            for count in counts[2:]:  # direct and virtual lists reset their index
                idx = 0
                for _ in range(count):
                    delta, p = self.uleb(p)
                    _, p = self.uleb(p)
                    off, p = self.uleb(p)
                    idx += delta
                    if idx == target and off:
                        return off
        raise ValueError("release code_item not found")


def transform(data, check):
    dex = Dex(data)
    owner = b"Lhmgapi/mods/wireless/AaTurns;"
    off = dex.code(owner, dex.method_id(owner, b"release", b""))
    call = dex.method_id(b"Lhmgapi/hook/Cluster;", b"tbtInfo", b"IIFFIIIII")
    if struct.unpack_from("<4H", data, off) != (24, 1, 11, 0) or dex.u32(off+12) != 52:
        raise ValueError("unexpected release code_item layout")
    # PC 9: use v4 for both the null destName store and tbtInfo's second argument.
    # PC 16: the two adjacent const/4 slots now fit const/16 v3,+8 exactly.
    # All other argument values, debug line PCs, code size and map offsets stay put.
    old = bytes.fromhex("1201 5b01 4f00 5402 4d00 120a 12fb 1203 1204")
    new = bytes.fromhex("1204 5b04 4f00 5402 4d00 120a 12fb 1303 0800")
    tail = bytes.fromhex("1205 1206 12f7 1208 1209 740a") + struct.pack("<HH", call, 2)
    pos = off + 16 + 2*9
    if not data.startswith((new if check else old) + tail, pos):
        raise ValueError("unexpected release instruction sequence or tbtInfo range")
    if check:
        return
    data[pos:pos+len(old)] = new
    data[12:32] = hashlib.sha1(data[32:]).digest()
    struct.pack_into("<I", data, 8, zlib.adler32(data[12:]))
    return data


def main(mode, filename):
    if mode not in ("patch", "check"):
        raise ValueError("expected patch or check")
    path = Path(filename)
    with zipfile.ZipFile(path) as src:
        if src.namelist().count("classes.dex") != 1:
            raise ValueError("expected one classes.dex")
        data = transform(bytearray(src.read("classes.dex")), mode == "check")
        if mode == "check":
            print("ok    release: tbtInfo(+8, ...); DEX SHA-1 and Adler32 valid")
            return
        out = io.BytesIO()
        with zipfile.ZipFile(out, "w") as dst:
            dst.comment = src.comment
            for entry in src.infolist():
                dst.writestr(entry, data if entry.filename == "classes.dex" else src.read(entry))
    path.write_bytes(out.getvalue())


if __name__ == "__main__":
    main(*sys.argv[1:])
