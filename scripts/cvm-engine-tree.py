#!/usr/bin/env python3
"""The raw bytes of ENGINE_TREE against CVM_ENGINE_TREE (tests/pins-cvm.sh), before make pkg-infer-cuda builds them.

Usage: python3 -I scripts/cvm-engine-tree.py <directory> <tree id>. Exit 2 when the bytes are not the pinned ones.
pkg_tree_id (scripts/pkg-lib.sh, the export step) lets git index the files as the tree's own .gitattributes say: with a
text rule, a file with CRLF has the id of the file with LF, and the compiler reads other bytes than the pin names. Here
the git tree id is computed from the bytes themselves: no git, no conversion, nothing written. A .git at the top is
left out, an empty directory too, as git does."""
import hashlib
import os
import re
import stat
import sys


def oid(kind, body):
    return hashlib.sha1(b"%s %d\0" % (kind, len(body)) + body, usedforsecurity=False).digest()


def tree(directory, top=False):
    """The id of a directory's tree object, None when it holds no file."""
    entries = []
    with os.scandir(directory) as found:
        for e in found:
            if top and e.name == b".git":
                continue
            st = e.stat(follow_symlinks=False)
            if stat.S_ISDIR(st.st_mode):
                sub = tree(e.path)
                if sub:
                    entries.append((e.name + b"/", b"40000", e.name, sub))
            elif stat.S_ISLNK(st.st_mode):
                entries.append((e.name, b"120000", e.name, oid(b"blob", os.readlink(e.path))))
            elif stat.S_ISREG(st.st_mode):
                with open(e.path, "rb") as f:
                    entries.append((e.name, b"100755" if st.st_mode & 0o100 else b"100644", e.name, oid(b"blob", f.read())))
            else:
                raise OSError(f"{os.fsdecode(e.path)}: neither a file, a link nor a directory")
    return oid(b"tree", b"".join(mode + b" " + name + b"\0" + i for _, mode, name, i in sorted(entries))) if entries else None


def main(argv):
    if len(argv) != 2 or not re.fullmatch(r"[0-9a-f]{40}", argv[1]):
        print("cvm-engine-tree: usage: cvm-engine-tree.py <directory> <tree id, 40 hex>", file=sys.stderr)
        return 2
    try:
        got = tree(os.fsencode(argv[0]), top=True)
    except OSError as e:
        print(f"cvm-engine-tree: {e}", file=sys.stderr)
        return 2
    if got is None or got.hex() != argv[1]:
        print(f"cvm-engine-tree: {argv[0]}: the raw bytes have git tree id {got.hex() if got else 'none'}, "
              f"CVM_ENGINE_TREE is {argv[1]}: not the pinned bytes", file=sys.stderr)
        return 2
    print(f"cvm-engine-tree: {argv[0]}: raw bytes of {argv[1]}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
