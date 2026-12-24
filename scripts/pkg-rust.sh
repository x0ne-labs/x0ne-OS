#!/bin/bash
# Host side of make pkg-engine, pkg-harness and pkg-infer-cuda: three containers per build, so the
# code a build runs (build scripts and proc macros of the crates and of their dependencies, from any ref on
# the edge channel) has no network and writes only the channel's target and bin directories.
#   export  RUSTIMG, no network: git archive of the commits from the .git mounted read-only into the
#           channel's sources directory (scripts/pkg-<engine|harness|infer-cuda>.sh export).
#   fetch   RUSTIMG, network: cargo fetch --locked, run from / so that the tree's .cargo/config.toml is not
#           read; sources read-only, writes the channel's cargo home; sees neither OUT nor a .git.
#   build   RUSTIMG or CUDAIMG, no network, read-only root: cargo build --offline (pkg-*.sh build); sources
#           and cargo home read-only; writes the channel's target directory and OUT/<channel bin> only.
# No step mounts the repository (scripts/, tests/pins.sh and the tests/pins-cvm.sh it sources, and for infer-cuda
# its Containerfile): the default OUT
# and KEYDIR sit in it.
# One cache per channel: CACHE/stable, CACHE/edge, CACHE/cuda. The container paths are those of the
# former single container (/out/src, /out/cache/...): they are written into the binaries.
# Usage: pkg-rust.sh engine|harness|infer-cuda
#   env: OUT CACHE ROOT RUSTIMG SLICE JOBS ENGINE_GIT, HARNESS_GIT (harness), CUDAIMG (infer-cuda), CHANNEL,
#        ENGINE_COMMIT HARNESS_COMMIT SOURCE_DATE_EPOCH (passed to the containers)
#        ENGINE_TREE (infer-cuda only): x0ne-Engine's sources as a directory of plain files, mounted read-only at
#        /engine-tree in place of the clone's .git, for an image whose Engine commit no clone at hand holds; the
#        export step refuses them unless their git tree id is CVM_ENGINE_TREE (scripts/pkg-infer-cuda.sh).
#        SLICE may be empty: no cgroup parent, as on a hosted runner.
set -euo pipefail
what=${1:-}
: "${OUT:?}" "${CACHE:?}" "${ROOT:?}" "${RUSTIMG:?}"
CHANNEL=${CHANNEL:-stable}; JOBS=${JOBS:-8}
if [ "$what" = infer-cuda ] && [ -n "${ENGINE_TREE:-}" ]; then
  [ -s "$ENGINE_TREE/Cargo.toml" ] || { echo "pkg-rust: ENGINE_TREE=$ENGINE_TREE: no Cargo.toml there, not x0ne-Engine's sources" >&2; exit 2; }
  git=(-v "$(cd "$ENGINE_TREE" && pwd):/engine-tree:ro,Z")
else
  : "${ENGINE_GIT:?}"
  git=(-v "$ENGINE_GIT/.git:/engine.git:ro,Z")
fi
env=(-e SOURCE_DATE_EPOCH -e CHANNEL -e ENGINE_COMMIT -e HARNESS_COMMIT)
case $what in
  engine|harness)
    case $CHANNEL in stable) bin=bin ;; edge) bin=edge/bin ;; *) echo "pkg-rust: CHANNEL must be stable or edge, not '$CHANNEL'" >&2; exit 2 ;; esac
    ch=$CHANNEL; img=$RUSTIMG; src=/out/src; target=$what-target; name=x0ne-os-pkg-$what-$ch; script=/src/scripts/pkg-$what.sh
    if [ "$what" = engine ]; then tree=$src/x0ne-Engine; else tree=$src/x0ne-Harness; git+=(-v "${HARNESS_GIT:?}/.git:/harness.git:ro,Z"); fi
    exp=(); hide=()
    # bin/cuda (the CVM x0ne-infer, make pkg-infer-cuda) sits inside the stable bin directory: read-only.
    [ "$bin" != bin ] || { mkdir -p "$OUT/bin/cuda"; hide=(-v "$OUT/bin/cuda:/out/bin/cuda:ro,Z"); } ;;
  infer-cuda)
    ch=cuda; bin=bin/cuda; img=${CUDAIMG:?}; src=/out/cvm-src; tree=$src/x0ne-Engine; target=engine-cuda-target
    name=x0ne-os-infer-cuda; script=/src/scripts/pkg-infer-cuda.sh; env=(-e SOURCE_DATE_EPOCH)
    exp=(-v "$OUT/$bin:/out/$bin:Z"); hide=() ;;  # the export step writes the version files
  *) echo "usage: pkg-rust.sh engine|harness|infer-cuda" >&2; exit 2 ;;
esac
c=$CACHE/$ch
mkdir -p "$c/src" "$c/cargo-home" "$c/$target" "$OUT/$bin"
# One build at a time in this cache: make's lock is under its OUT, and two OUT may share a CACHE. Closed for podman,
# whose monitor could outlive the build and keep it.
exec 9>"$c/lock"; flock -w 1500 9 || { echo "pkg-rust: $c: another build has held it for 25 minutes" >&2; exit 2; }
# An empty SLICE gives podman no argument: an empty one was taken for the image's name.
run() { podman run --rm ${SLICE:+"$SLICE"} "$@" 9>&-; }
own=(-v "$ROOT/scripts:/src/scripts:ro,Z" -v "$ROOT/tests/pins.sh:/src/tests/pins.sh:ro,Z" -v "$ROOT/tests/pins-cvm.sh:/src/tests/pins-cvm.sh:ro,Z")
# Hashed into the stamp of the target directory (scripts/pkg-infer-cuda.sh), read for nothing else.
[ "$what" != infer-cuda ] || own+=(-v "$ROOT/containers/Containerfile.cuda-build:/src/containers/Containerfile.cuda-build:ro,Z")

run --name "$name-export" --network=none "${env[@]}" "${own[@]}" "${git[@]}" -v "$c/src:$src:Z" "${exp[@]}" \
  "$RUSTIMG" bash "$script" export
run --name "$name-fetch" -w / -e CARGO_HOME=/out/cache/cargo-home \
  -v "$c/src:$src:ro,Z" -v "$c/cargo-home:/out/cache/cargo-home:Z" "$RUSTIMG" cargo fetch --locked --manifest-path "$tree/Cargo.toml"
run --name "$name-build" --network=none --read-only "${env[@]}" -e CARGO_BUILD_JOBS="$JOBS" "${own[@]}" \
  -v "$c/src:$src:ro,Z" -v "$c/cargo-home:/out/cache/cargo-home:ro,Z" -v "$c/$target:/out/cache/$target:Z" \
  -v "$OUT/$bin:/out/$bin:Z" "${hide[@]}" "$img" bash "$script" build
