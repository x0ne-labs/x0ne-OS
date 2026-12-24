#!/bin/bash
# The packages scripts/cvm.sh hands to mkosi, each one named: a file left in /debs or in the cache is never taken.
#   infer  <dir> <engine commit>   prints the only x0ne-infer .deb of <dir>, built from that commit, of the sum its build wrote
#   nvidia <cache> <dest> <pins>   copies the pinned files, and checks the SHA-256 of each copy
set -euo pipefail
die() { echo "cvm-packages.sh: $*" >&2; exit 2; }
case ${1:-} in
infer)
  shopt -s nullglob; d=("$2"/x0ne-infer_*_amd64.deb)
  [ ${#d[@]} -gt 0 ] || die "no x0ne-infer .deb in $2: run make pkg-infer-cuda"
  [ ${#d[@]} -eq 1 ] || die "${#d[@]} x0ne-infer packages in $2, one expected: ${d[*]##*/}"
  [[ $3 =~ ^[0-9a-f]{40}$ ]] || die "'$3' is not a full commit id"
  v=$(dpkg-deb -f "${d[0]}" Version) || die "${d[0]} is not a package"
  # scripts/pkg-infer-cuda.sh ends the version with the Engine commit it exported.
  [[ $v == *"+cuda.g${3:0:12}" ]] || die "${d[0]} is version $v, not built from CVM_ENGINE_COMMIT $3: run make pkg-infer-cuda"
  # The one make pkg-infer-cuda ended on: an earlier package has the same crate version.
  [ "$(cat "$2/SHA256SUMS" 2>/dev/null)" = "$(sha256sum < "${d[0]}" | cut -c1-64)  ${d[0]##*/}" ] \
    || die "${d[0]} is not the package its SHA256SUMS names: run make pkg-infer-cuda"
  echo "${d[0]}" ;;
nvidia)
  n=0
  while read -r f sum; do
    [ -n "$f" ] || continue
    [[ $f != */* && $sum =~ ^[0-9a-f]{64}$ ]] || die "not a pin: $f $sum"
    cp "$2/$f" "$3/$f" || die "$f is not in $2"
    echo "$sum  $3/$f" | sha256sum -c --quiet >/dev/null 2>&1 || die "SHA-256 mismatch for the copy of $f"
    n=$((n+1))
  done <<<"$4"
  [ "$n" -gt 0 ] || die "no pinned package" ;;
*) die "usage: infer <dir> <commit> | nvidia <cache> <dest> <pins>" ;;
esac
