#!/usr/bin/env python3
"""docs/third-party.md against the pins: one row per pinned NVIDIA package, with its URL in NVIDIA_REPO, its
version and its SHA-256, in the table of the image that pins it; no row a pin does not name, and none outside the
two tables; the CUDA image by its digest; the sentence that says where the binaries come from.
Usage: python3 -I tests/third-party-check.py <checkout>. Prints "ok <packages>"; exit 1 with one line per
difference."""
import re
import sys

SENTENCE = ("No NVIDIA binary is provided here; each builder downloads them and accepts their licenses. "
            "This project is not affiliated with NVIDIA.")
# The heading of an image's table on the page, the file of its pins, their names.
PINS = (("## Confidential VM image", "tests/pins-cvm.sh", ("NVIDIA_BUILD_DEBS", "NVIDIA_RUNTIME_DEBS")),
        ("## GPU microVM image", "tests/pins-gpu.sh", ("NVIDIA_GPU_SOURCE_DEBS", "NVIDIA_GPU_RUNTIME_DEBS", "NVIDIA_GPU_SMI_DEB")))


def main(root):
    def read(path):
        with open(f"{root}/{path}", encoding="utf-8") as f:
            return f.read()

    doc = read("docs/third-party.md")
    repo = re.search(r"^NVIDIA_REPO=(\S+)$", read("tests/pins-cvm.sh"), re.M).group(1)
    # The rows that name NVIDIA's repository, under the last heading read before them.
    under, heading = {}, ""
    for line in doc.splitlines():
        if line.startswith("#"):
            heading = line.strip()
        elif line.startswith("|") and (repo + "/" in line or re.search(r"\.deb\b|nvidia\.com", line)):
            # A package row under any other URL is a row too: it is no pin's, and the counts below tell it.
            under.setdefault(heading, []).append(line)
    bad, total = [], 0
    for heading, path, names in PINS:
        text, pins = read(path), []
        for name in names:
            body = re.search(r'^%s="\n?(.*?)\n?"$' % name, text, re.M | re.S).group(1)
            pins += [tuple(line.split()) for line in body.splitlines() if line.strip()]
        rows = under.pop(heading, [])
        for name, sha in pins:
            package, version, _ = name[:-len(".deb")].split("_")
            hit = [r for r in rows if r.startswith(f"| `{package}` | {version} |") and f"| {repo}/{name} |" in r and f"`{sha}`" in r]
            if len(hit) != 1:
                bad.append(f"{name}: {len(hit)} row(s) with its version, URL and SHA-256 under \"{heading}\"")
        if len(rows) != len(pins):
            extra = [r.split("|")[1].strip() for r in rows if not any(f"| {repo}/{n} |" in r for n, _ in pins)]
            bad.append(f"{len(rows)} rows under \"{heading}\" for the {len(pins)} packages of {path}; no pin for: {' '.join(extra) or 'none'}")
        total += len(pins)
    for heading, rows in under.items():
        bad.append(f"{len(rows)} row(s) of NVIDIA's repository under \"{heading}\", the table of no image")
    digest = re.search(r"^ARG CUDA_DEVEL_IMAGE=\S+@sha256:([0-9a-f]{64})$", read("containers/Containerfile.cuda-build"), re.M).group(1)
    if digest not in doc:
        bad.append("the digest of the CUDA image is not on the page")
    if SENTENCE not in " ".join(doc.split()):
        bad.append("the sentence on NVIDIA binaries is not on the page")
    print("\n".join(bad) if bad else f"ok {total}")
    return 1 if bad else 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print(__doc__, file=sys.stderr)
        sys.exit(2)
    sys.exit(main(sys.argv[1]))
