#!/usr/bin/env python3
"""Writes into the directory of tools/registry.py what no honest registry would have.

  forge.py <directory> <name> <version> <kind>    adds a version whose archive or index line is wrong in one way
  forge.py <directory> tamper <name> <version>    changes one byte of an archive
  forge.py <directory> yank <name> <version>
"""
import hashlib, io, json, os, sys, tarfile

root, what = sys.argv[1], sys.argv[2]


def index(name):
    parts = {1: ["1"], 2: ["2"], 3: ["3", name[:1]]}.get(len(name), [name[:2], name[2:4]])
    return os.path.join(root, "index", *parts, name)


def archive(name, version):
    return os.path.join(root, "archives", "%s-%s.tar" % (name, version))


if what == "tamper":
    path = archive(*sys.argv[3:5])
    data = bytearray(open(path, "rb").read())
    at = data.index(b"return") + 7
    data[at] ^= 1
    open(path, "wb").write(data)
    sys.exit()
if what == "yank":
    lines = [json.loads(x) for x in open(index(sys.argv[3]))]
    for x in lines:
        x["yanked"] = x["yanked"] or x["vers"] == sys.argv[4]
    open(index(sys.argv[3]), "w", newline="\n").write("".join(json.dumps(x) + "\n" for x in lines))
    sys.exit()

name, version, kind = sys.argv[2:5]
top = "%s-%s/" % (name, version)
manifest = '[package]\nname = "%s"\nversion = "%s"\n' % (name, version)
source = "package %s\n\nvalue :: proc() -> int { return 1 }\n" % name
line = {"name": name, "vers": version, "deps": [], "yanked": False}
entries = []


def add(path, text="", type=tarfile.REGTYPE, link=""):
    entries.append((path, text, type, link))


if kind == "other_name": manifest = manifest.replace(name, "someone_else")
if kind == "other_version": manifest = manifest.replace(version, "9.9.9")
if kind == "case_directory": add(top + "sub/a.txt"), add(top + "Sub/b.txt")
if kind == "git": manifest += '[dependencies]\nx = { git = "%s" }\n' % os.path.abspath(root); source = 'package %s\nimport "x"\nvalue :: proc() -> int { return 1 }\n' % name
if kind == "escapes": manifest += '[dependencies]\nx = { path = "\x1b]0;PWNED\x07" }\n'
if kind == "upward": source = 'package %s\nimport "../secrets"\nvalue :: proc() -> int { return secrets.x }\n' % name
if kind == "manifest_path": manifest += '[dependencies]\nsecrets = { path = "../../secrets" }\n'
if kind != "no_manifest": add(top + "odin.toml", manifest)
add(top + name + ".odin", source)
evil = {
    "dotdot": top + "../../../escaped.odin", "dotdot_end": top + "sub/..", "absolute": "/tmp/safe_odin_escaped.odin",
    "backslash": top + "..\\..\\escaped.odin", "drive": "C:/escaped.odin", "stream": top + "a.odin:x", "outside": "escaped.odin",
    "sibling": "%s-%s0/a.odin" % (name, version), "hidden": top + ".git/config", "device": top + "sub/NUL.odin", "empty_part": top + "a//b.odin",
    "dot": top + "./b.odin", "control": top + "a\nb.odin", "trailing": top + "a./b.odin", "non_ascii": top + "\u00e9.odin", "again": top + "odin.toml", "case": top + "ODIN.toml",
    "file_below_file": top + "odin.toml/x",
}
if kind in evil: add(evil[kind], "escaped")
if kind == "symlink": add(top + "link", type=tarfile.SYMTYPE, link="../../../..")
if kind == "through_symlink":
    add(top + "link", type=tarfile.SYMTYPE, link="../../..")
    add(top + "link/escaped.odin", "escaped")
if kind == "hardlink": add(top + "link", type=tarfile.LNKTYPE, link="/etc/passwd")
if kind == "fifo": add(top + "pipe", type=tarfile.FIFOTYPE)
if kind == "device_node": add(top + "zero", type=tarfile.CHRTYPE)

form = {"pax": tarfile.PAX_FORMAT, "gnu": tarfile.GNU_FORMAT}.get(kind, tarfile.USTAR_FORMAT)
if kind in ("pax", "gnu"): add(top + "/".join(["long"] * 60) + ".odin", "x")
out = io.BytesIO()
with tarfile.open(fileobj=out, mode="w", format=form) as t:
    for path, text, type, link in entries:
        i = tarfile.TarInfo(path)
        i.type, i.linkname, i.size = type, link, len(text)
        t.addfile(i, io.BytesIO(text.encode()))
data = out.getvalue()
if kind == "truncated": data = data[:1100]
if kind == "trailing_data": data = data[:-512] + b"x" * 512
if kind == "huge_size":
    header = bytearray(data[:512])
    header[124:136] = b"77777777777\0"
    header[148:156] = b"        "
    header[148:156] = b"%06o\0 " % sum(header)
    data = bytes(header) + data[512:]
if kind == "gzip":
    import gzip
    data = gzip.compress(data)
line["cksum"] = hashlib.sha256(data).hexdigest()
if kind == "index_name": line["name"] = "someone_else"
if kind == "index_cksum": line["cksum"] = "../../../../escaped"
if kind == "index_version": line["vers"] = "../../../escaped"
if kind == "index_no_yanked": del line["yanked"]
text = json.dumps(line)
if kind == "index_twice": text = text[:-1] + ', "cksum": "%s"}' % ("0" * 64)
if kind == "index_same_version": text += "\n" + text
os.makedirs(os.path.dirname(index(name)), exist_ok=True)
with open(index(name), "a", newline="\n") as f:
    f.write(text + "\n")
with open(archive(name, version), "wb") as f:
    f.write(data)
