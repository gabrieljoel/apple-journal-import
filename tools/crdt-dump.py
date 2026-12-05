"""Dump a Journal CRDT blob (mergeableAttributes): a 'crdt' header, a 4-byte little-endian
version, then protobuf. Prints the protobuf tree without a schema. Read only.
Usage: python3 tools/crdt-dump.py blob.bin
Get a blob with: sqlite3 moments.sqlite "select writefile('blob.bin', ZMERGEABLEATTRIBUTES)
  from ZJOURNALENTRYMO where ZMERGEABLEATTRIBUTES is not null limit 1"
"""
import sys

def varint(b, i):
    r = s = 0
    while True:
        c = b[i]; i += 1; r |= (c & 0x7F) << s; s += 7
        if c < 0x80:
            return r, i

def parse(b):
    i, out = 0, []
    while i < len(b):
        try:
            k, i = varint(b, i)
        except IndexError:
            return None
        field, wire = k >> 3, k & 7
        if field == 0:
            return None
        if wire == 0:
            v, i = varint(b, i); out.append((field, "v", v))
        elif wire == 2:
            n, i = varint(b, i)
            if i + n > len(b):
                return None
            out.append((field, "b", b[i:i + n])); i += n
        elif wire == 1:
            out.append((field, "64", b[i:i + 8].hex())); i += 8
        elif wire == 5:
            out.append((field, "32", b[i:i + 4].hex())); i += 4
        else:
            return None
    return out

def show(b, ind=0):
    for field, kind, v in parse(b) or []:
        pad = " " * ind
        if kind != "b":
            print(f"{pad}{field}: {v}"); continue
        sub = parse(v) if v else None
        try:
            txt = v.decode("utf-8")
            txt = txt if all(c.isprintable() or c == "\n" for c in txt) else None
        except UnicodeDecodeError:
            txt = None
        if txt is not None and (sub is None or len(v) < 3 or txt.isalpha() or " " in txt):
            print(f'{pad}{field}: "{txt}"')
        elif sub:
            print(f"{pad}{field} {{"); show(v, ind + 2); print(f"{pad}}}")
        else:
            print(f"{pad}{field}: 0x{v.hex()}")

b = open(sys.argv[1], "rb").read()
assert b[:4] == b"crdt", "not a Journal CRDT blob"
print("version", int.from_bytes(b[4:8], "little"))
show(b[8:])
