#!/bin/bash
# The inputs of the CVM image (make pkg-infer-cuda cvm) and the SOURCE_DATE_EPOCH they give: the committer
# date of the last commit that changed one of them. A commit of anything else (docs, release scripts, the release
# pins of tests/pins.sh) leaves the image byte for byte. Needs the full history: a shallow clone is refused.
# Usage: cvm-inputs.sh [<checkout>]  "<inputs commit> <SOURCE_DATE_EPOCH> <HEAD>", HEAD with -dirty when an input
#                                    differs from it (a build no commit describes)
#        cvm-inputs.sh --paths       the inputs, one per line (git pathspecs)
set -euo pipefail
# What the image scripts read from /src (tests/cvm-tests.sh checks the list against them), the containers they run
# in, the host script of the Rust build. Not inputs: tests/pins.sh (it sources tests/pins-cvm.sh), the Makefile
# (it reads CVM_SNAPSHOT from tests/pins-cvm.sh), scripts/check-cuda-binary.sh and scripts/check-dlopen-names.sh (checks, they write nothing).
INPUTS="cvm
containers/Containerfile.build
containers/Containerfile.cuda-build
containers/Containerfile.cvm
packages/files/x0ne-infer/x0ne-infer.conf
scripts/cvm-inputs.sh
scripts/cvm-packages.sh
scripts/cvm.sh
scripts/pkg-infer-cuda.sh
scripts/pkg-lib.sh
scripts/pkg-rust.sh
tests/fixtures/cvm/ccel-gce-a3-tdx-2026-10-14.bin
tests/fixtures/cvm/ccel-gce-a3-tdx-2026-10-17.bin
tests/fixtures/cvm/ccel-gce-a3-tdx-2026-10-30.bin
tests/fixtures/cvm/ccel-gce-a3-tdx-2026-12-02.bin
tests/fixtures/cvm/ccel-gce-a3-tdx-2026-12-23-1.bin
tests/fixtures/cvm/ccel-gce-a3-tdx-2026-12-23-2.bin
tests/fixtures/cvm/reference-2026-10-14.json
tests/fixtures/cvm/tdreport-gce-a3-tdx-2026-10-14.bin
tests/fixtures/cvm/tdreport-gce-a3-tdx-2026-10-17.bin
tests/fixtures/cvm/tdreport-gce-a3-tdx-2026-10-30.bin
tests/fixtures/cvm/tdreport-gce-a3-tdx-2026-12-02.bin
tests/fixtures/cvm/tdreport-gce-a3-tdx-2026-12-23-1.bin
tests/fixtures/cvm/tdreport-gce-a3-tdx-2026-12-23-2.bin
tests/pins-cvm.sh"
[ "${1:-}" != --paths ] || { printf '%s\n' "$INPUTS"; exit 0; }
R=${1:-$(cd "$(dirname "$0")/.." && pwd)}
die() { echo "cvm-inputs: $*" >&2; exit 2; }
g() { git -C "$R" "$@"; }
head=$(g rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null) || die "$R: not a git checkout"
[ "$(g rev-parse --is-shallow-repository)" = false ] || die "$R: a shallow clone, the last commit of the inputs is unknown: clone the full history"
# shellcheck disable=SC2086
c=$(g log -1 --format=%H "$head" -- $INPUTS)
[[ $c =~ ^[0-9a-f]{40}$ ]] || die "$R: no commit touches the CVM inputs"
sde=$(g show -s --format=%ct "$c")
# shellcheck disable=SC2086
st=$(g status --porcelain --untracked-files=all -- $INPUTS) || die "$R: git cannot say whether an input differs from its commit"
[ -z "$st" ] || head+=-dirty
echo "$c $sde $head"
