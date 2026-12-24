#!/bin/bash
# The CUDA x0ne-infer serves on x0ne Core: its kernels are cubins (SASS) that nvcc builds for fixed GPUs, embedded
# raw, with no PTX and no NVRTC (Core crates/kernels/build.rs). The driver compiles nothing at run time: a binary
# without a cubin for the CVM GPU loads no kernel there. Refused: any embedded PTX (candle-kernels' text, a fatbin's),
# no CUDA cubin at all, no cubin for sm_<cap>. PTX kept as text is known by its .version directive: compressed, or with
# a comment or a line break before the number, it is not seen here. Cubins for other GPUs (Core builds sm_90a, sm_100a, sm_120a) are
# listed, not refused: the driver never loads SASS built for another GPU. A cubin is an ELF (ELFOSABI_CUDA, EM_CUDA)
# whose e_flags hold its SM; an uncompressed fatbin's cubins are found the same way. With cuobjdump on PATH (the CUDA
# build image), each one is also read by cuobjdump and must name the same SM.
# Usage: check-cuda-binary.sh <binary> <compute capability, e.g. 90>. Exit 2 on refusal.
set -euo pipefail
[ $# -eq 2 ] || { echo "usage: check-cuda-binary.sh <binary> <compute capability, e.g. 90>" >&2; exit 2; }
bin=$1; cap=$2
no() { echo "check-cuda-binary: $*" >&2; exit 2; }
[[ $cap =~ ^[0-9]+$ ]] || no "compute capability '$cap' is not a number"
[ -s "$bin" ] || no "$bin: no such file"
export LC_ALL=C
size=$(stat -c %s "$bin")

# 1. No PTX. candle-kernels embedded it as text, one ".version x.y" line per module; a fatbin keeps it apart. Any blank
# may stand before the number, and any text around; ".gnu.version" is a section of every ELF file with symbol versions.
ptx=$(grep -acE '(^|[^[:alnum:]_.])\.version[[:space:]]+[0-9]' "$bin" || true)
[ "$ptx" = 0 ] || no "$bin embeds $ptx PTX modules (.version lines): a JIT path, not Core's cubins"
cuo=0
if command -v cuobjdump > /dev/null; then cuo=1; fi
if [ $cuo = 1 ]; then
  # Without a fatbin it exits 255 and says "does not contain device code" (13.2): an answer. Another failure is not.
  rc=0; list=$(cuobjdump --list-ptx "$bin" 2>&1) || rc=$?
  [ $rc = 0 ] || grep -q 'does not contain device code$' <<<"$list" || no "cuobjdump --list-ptx on $bin: exit $rc, $(tail -1 <<<"$list" | cut -c1-200)"
  fp=$(grep -c '^PTX file' <<<"$list" || true)
  [ "$fp" = 0 ] || no "$bin holds $fp PTX files in a fatbin (cuobjdump --list-ptx)"
fi

# 2. The cubins: ELF magic, ELFCLASS64, little endian, EV_CURRENT, ELFOSABI_CUDA (0x41), then e_machine EM_CUDA (190).
u() { od -An -v --endian=little -t "u$2" -j "$1" -N "$2" "$bin" | tr -d ' '; }
tmp=""
if [ $cuo = 1 ]; then tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT; fi
archs=""; n=0; here=0
for o in $(grep -obUaP '\x7fELF\x02\x01\x01\x41' "$bin" | cut -d: -f1 || true); do
  [ $((o + 64)) -le "$size" ] || continue
  [ "$(u $((o + 18)) 2)" = 190 ] || continue
  abi=$(u $((o + 8)) 1); flags=$(u $((o + 48)) 4)
  # e_flags: the SM in bits 8-15 from ABI version 8 (nvcc 12.8 and later), in bits 0-7 before. Read on Core's
  # sm_90a, sm_100a and sm_120a cubins (nvcc 13.2): 0x06005a04, 0x06006402, 0x06007802, as cuobjdump names them.
  if [ "$abi" -ge 8 ]; then sm=$(( (flags >> 8) & 0xff )); else sm=$(( flags & 0xff )); fi
  phoff=$(u $((o + 32)) 8); shoff=$(u $((o + 40)) 8)
  phent=$(u $((o + 54)) 2); phnum=$(u $((o + 56)) 2); shent=$(u $((o + 58)) 2); shnum=$(u $((o + 60)) 2)
  len=$(( phoff + phent * phnum ))
  if [ $(( shoff + shent * shnum )) -gt $len ]; then len=$(( shoff + shent * shnum )); fi
  if [ $len -lt 64 ]; then len=64; fi
  [ $((o + len)) -le "$size" ] || no "the cubin at byte $o runs past the end of $bin ($len bytes)"
  name=sm_$sm
  if [ $cuo = 1 ]; then
    dd if="$bin" of="$tmp/k.cubin" iflag=skip_bytes,count_bytes skip="$o" count="$len" bs=64K status=none
    name=$(cuobjdump -sass "$tmp/k.cubin" 2> /dev/null | sed -n 's/^[[:space:]]*code for \(sm_[0-9]*[a-z]\{0,1\}\)[[:space:]]*$/\1/p' | head -1 || true)
    [ -n "$name" ] || no "cuobjdump cannot read the cubin at byte $o of $bin"
    [[ $name =~ ^sm_${sm}[a-z]?$ ]] || no "the cubin at byte $o says sm_$sm in its ELF header, $name to cuobjdump"
  fi
  archs+="$name "; n=$((n + 1))
  if [ "$sm" = "$cap" ]; then here=1; fi
done
[ $n -gt 0 ] || no "$bin embeds no CUDA cubin (ELF for EM_CUDA): not a Core build"
[ $here = 1 ] || no "$bin has no cubin for sm_$cap, the CVM GPU (it has: $archs)"
echo "check-cuda-binary: cubins ok: $n ($(echo $archs)), sm_$cap present, no PTX$([ $cuo = 1 ] && echo ', archs read by cuobjdump')"
