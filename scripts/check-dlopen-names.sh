#!/bin/bash
# The library names a binary hands dlopen, read from its strings, against the list its package declares
# (scripts/pkg-infer-cuda.sh DLOPEN). x0ne Core links no CUDA library and opens them by name: readelf's NEEDED
# never shows them. A name found and not listed, or listed and not found, stops the build.
# Rust packs string constants with no separator ("libcublas.so.13libcuda.so.1", 2026-11-04): a version is digits
# only, so a name ends where the next one starts. Hyphens belong to names (libnvidia-ml.so.1).
# Usage: check-dlopen-names.sh <binary> <name>...   exit 0 when the two lists are equal, 2 otherwise or on usage.
set -euo pipefail
[ $# -ge 2 ] && [ -f "$1" ] || { echo "usage: check-dlopen-names.sh <binary> <name>..." >&2; exit 2; }
b=$1; shift
found=$(grep -aoE 'lib(cu|nv)[A-Za-z0-9_-]*\.so\.[0-9]+' "$b" | sort -u || true)
want=$(printf '%s\n' "$@" | sort -u)
extra=$(comm -23 <(printf '%s\n' "$found" | sed '/^$/d') <(printf '%s\n' "$want") | tr '\n' ' ')
miss=$(comm -13 <(printf '%s\n' "$found" | sed '/^$/d') <(printf '%s\n' "$want") | tr '\n' ' ')
[ -z "$extra" ] || { echo "check-dlopen-names: $b names ${extra% }, not in the list" >&2; exit 2; }
[ -z "$miss" ] || { echo "check-dlopen-names: $b does not name ${miss}of the list" >&2; exit 2; }
echo "check-dlopen-names: $(printf '%s\n' "$want" | tr '\n' ' ')named, no other"
