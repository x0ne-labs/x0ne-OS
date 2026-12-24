#!/bin/bash
# The CVM image's x0ne-infer: x0ne-Engine at CVM_ENGINE_COMMIT (tests/pins.sh) with the cuda and nvml
# features, compiled for CVM_CUDA_COMPUTE_CAP (90: the H100 of a3-highgpu-1g). Steps of make pkg-infer-cuda;
# export and build run from scripts/pkg-rust.sh, which runs cargo fetch between them:
#   export  in RUSTIMG (has git), no network: the tree from /engine.git into /out/cvm-src, the version files,
#           the Engine's LICENSE, NOTICE and THIRD_PARTY_LICENSES.html. With /engine-tree (make pkg-infer-cuda
#           ENGINE_TREE=<directory>) the sources are those plain files, refused unless their git tree id is
#           CVM_ENGINE_TREE: CVM_ENGINE_COMMIT then names them, and no clone has to hold that commit.
#   build   in containers/Containerfile.cuda-build (no git), no network, sources and cargo home read-only:
#           cargo build --offline --release, the Engine's ci/strip-release.sh, its ci/release-refusal.sh on the
#           stripped bytes, then finish.
#   finish  (the end of build, or alone on an x0ne-infer already in /out/bin/cuda with its version files): the
#           cubin check, the CUDA libraries it loads (readelf NEEDED and the names it hands dlopen, DLOPEN;
#           libcublas pulls libcublasLt) into /out/bin/cuda/lib, their package's licence (NVIDIA's EULA),
#           SHA256SUMS.engine-cuda of the binary and libraries the .deb ships;
#           debug/.build-id/<2 hex>/<38 hex>.debug never in it.
#   deb     in the package builder image: x0ne-infer_<ver>_amd64.deb into /out/cvm-debs by dpkg-deb, with
#           its copyright file, changelog and lintian overrides,
#           not equivs: dh_shlibdeps has no libcuda.so.1 to resolve (measured 2026-10-14). The CPU
#           build of make pkg-engine keeps the same package name in /out/debs; this one never
#           enters the repository.
set -euo pipefail
# The container's umask follows podman --umask or containers.conf: under 0002 the .deb had group-writable
# directories and files, other bytes (2026-10-17).
umask 0022
. /src/tests/pins.sh
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-1760000000}"
SRC=/out/cvm-src/x0ne-Engine; BIN=/out/bin/cuda; DEBS=/out/cvm-debs
# x0ne Core opens libcuda.so.1 and libcublas.so.13 by dlopen (Engine x0ne-core/runtime/src/cuda.rs) and links no CUDA
# library; libcublas.so.13 needs libcublasLt.so.13. candle's libcudart and libcurand are gone (2026-11-04). The
# driver's libraries come from its packages (libcuda1, libnvidia-ml1, the .deb's Depends), never from here.
LIBS="libcublas.so.13 libcublasLt.so.13"
DRIVER_LIBS="libcuda.so.1 libnvidia-ml.so.1"
# The names x0ne-infer hands dlopen, all of them (scripts/check-dlopen-names.sh): Core's two, and libnvidia-ml.so.1
# of the nvml feature, read from the binary on 2026-11-04. The package carries the list; the
# image build checks that each one resolves there (cvm/mkosi.postinst.chroot).
DLOPEN="libcuda.so.1 libcublas.so.13 libnvidia-ml.so.1"
needed() { readelf -d "$1" | sed -n 's/.*NEEDED.*\[\(lib[a-zA-Z]*\.so\.[0-9]*\)\].*/\1/p' | grep -E '^lib(cu|nv)' | sort -u || true; }
ours() { printf '%s\n' $LIBS $DRIVER_LIBS | grep -qx "$1"; }
finish() {
  # Core's kernels are cubins for fixed GPUs, no PTX: without one for this GPU no kernel loads (exit 72 in the TD).
  bash /src/scripts/check-cuda-binary.sh "$BIN/x0ne-infer" "$CVM_CUDA_COMPUTE_CAP"
  rm -rf "$BIN/lib"; mkdir -p "$BIN/lib"
  for l in $LIBS; do cp -L "/usr/local/cuda/lib64/$l" "$BIN/lib/$l"; done
  # What it loads: its NEEDED entries and the library names it hands dlopen, exactly DLOPEN.
  # Each must be shipped or the driver's; each shipped library must be loaded by it or by another shipped one.
  local need named reach l d
  need=$(needed "$BIN/x0ne-infer")
  bash /src/scripts/check-dlopen-names.sh "$BIN/x0ne-infer" $DLOPEN
  named=$DLOPEN
  for l in $need $named; do ours "$l" || { echo "pkg-infer-cuda: x0ne-infer loads $l, neither shipped nor the driver's" >&2; exit 2; }; done
  reach="$need $named"
  for l in $LIBS; do
    for d in $(needed "$BIN/lib/$l"); do
      ours "$d" || { echo "pkg-infer-cuda: $l needs $d, neither shipped nor the driver's" >&2; exit 2; }
      reach+=" $d"
    done
  done
  for l in $LIBS; do printf '%s\n' $reach | grep -qx "$l" || { echo "pkg-infer-cuda: ships $l, which nothing loads" >&2; exit 2; }; done
  # Their licence, as the toolkit's own package ships it, for the .deb's copyright file. NVIDIA's EULA allows
  # them: Attachment A lists them (section 2.2), and 2.3 lets Linux files be redistributed unmodified, which
  # cp -L above keeps. The clauses the copyright file quotes are checked here, whitespace aside.
  local pkg eula q
  pkg=$(dpkg-query -S "$(readlink -f "/usr/local/cuda/lib64/${LIBS%% *}")" | cut -d: -f1)
  for l in $LIBS; do
    [ "$(dpkg-query -S "$(readlink -f "/usr/local/cuda/lib64/$l")" | cut -d: -f1)" = "$pkg" ] \
      || { echo "pkg-infer-cuda: $l is not in the package of ${LIBS%% *} ($pkg)" >&2; exit 2; }
  done
  eula=/usr/share/doc/$pkg/copyright
  for q in 'Distribute those portions of the SDK that are identified in this Agreement as distributable, as incorporated in object code format into a software application that meets the distribution requirements indicated in this Agreement.' \
           'The portions of the SDK that are distributable under the Agreement are listed in Attachment A.' \
           'may be copied and redistributed for use in accordance with this Agreement, provided that the object code files are not modified in any way (except for unzipping of compressed files).' \
           'CUDA BLAS Library Windows cublas.dll, cublasLt.dll Mac OSX libcublas.dylib, libcublasLt.dylib, libcublas_static.a, libcublasLt_static.a Linux libcublas.so, libcublasLt.so, libcublas_static.a, libcublasLt_static.a' \
           'including certain variations of these files that have version number or architecture specific information embedded in the file name' \
           'Your application must have material additional functionality, beyond the included portions of the SDK.' \
           'The distributable portions of the SDK shall only be accessed by your application.' \
           'The terms under which you distribute your application must be consistent with the terms of this Agreement' \
           'remove copyright or other proprietary notices from any portion of the SDK' \
           'Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.' \
           'Some of the cuBLAS library routines uses code from OpenAI' \
           'The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.'; do
    tr -s '[:space:]' ' ' < "$eula" | grep -qF "$q" || { echo "pkg-infer-cuda: $eula no longer says: $q" >&2; exit 2; }
  done
  install -m 0644 "$eula" "$BIN/x0ne-infer.cublas-copyright"
  printf '%s %s\n' "$pkg" "$(dpkg-query -W -f='${Version}' "$pkg")" > "$BIN/x0ne-infer.cublas-package"
  printf '%s\n' $DLOPEN > "$BIN/x0ne-infer.dlopen"
  ( cd "$BIN" && sha256sum x0ne-infer lib/* > SHA256SUMS.engine-cuda && cat SHA256SUMS.engine-cuda )
  echo "pkg-infer-cuda: loads $(printf '%s\n' $need $named | sort -u | tr '\n' ' ')ships $LIBS of $(cat "$BIN/x0ne-infer.cublas-package"), version $(cat "$BIN/x0ne-infer.version")"
}
case ${1:-} in
export)
  . /src/scripts/pkg-lib.sh; CH=stable
  rm -f "$SRC.commit" "$SRC.tree"
  if [ -d /engine-tree ]; then
    # The sources as plain files: the commit id is then a name, written into the binary and the package version as
    # before, and the pin of the bytes is the tree id.
    [[ $CVM_ENGINE_COMMIT =~ ^[0-9a-f]{40}$ ]] || { echo "pkg-infer-cuda: CVM_ENGINE_COMMIT must be the full commit id" >&2; exit 2; }
    [ -n "${CVM_ENGINE_TREE:-}" ] || { echo "pkg-infer-cuda: ENGINE_TREE given, but tests/pins-cvm.sh pins no CVM_ENGINE_TREE" >&2; exit 2; }
    mkdir -p "$BIN"
    pkg_export_tree /engine-tree "$SRC" "$CVM_ENGINE_TREE" "$SOURCE_DATE_EPOCH"; tree=$CVM_ENGINE_TREE
  else
    c=$(git --git-dir=/engine.git -c safe.directory='*' rev-parse --verify "$CVM_ENGINE_COMMIT^{commit}" 2>/dev/null) \
      || { echo "pkg-infer-cuda: CVM_ENGINE_COMMIT $CVM_ENGINE_COMMIT not in /engine.git" >&2; exit 2; }
    [ "$c" = "$CVM_ENGINE_COMMIT" ] || { echo "pkg-infer-cuda: CVM_ENGINE_COMMIT must be the full commit id" >&2; exit 2; }
    rm -rf "$SRC"; mkdir -p "$SRC" "$BIN"
    git --git-dir=/engine.git -c safe.directory='*' archive --format=tar "$CVM_ENGINE_COMMIT" | tar -x -C "$SRC"
    tree=$(git --git-dir=/engine.git -c safe.directory='*' rev-parse --verify "$CVM_ENGINE_COMMIT^{tree}")
  fi
  ver=$(sed -n 's/^version *= *"\([^"]*\)".*/\1/p' "$SRC/Cargo.toml" | head -1)
  [ -n "$ver" ] || { echo "pkg-infer-cuda: no workspace version in Cargo.toml" >&2; exit 2; }
  # The repository's CPU x0ne-infer has the same crate version: +cuda.g<commit> names this build apart.
  dv="$(pkg_debversion "$ver" /engine.git "$CVM_ENGINE_COMMIT")+cuda.g${CVM_ENGINE_COMMIT:0:12}"
  pkg_debversion_ok "$dv" "pkg-infer-cuda: version '$ver' of Cargo.toml"
  printf 'x0ne-Engine %s, commit %s, cuda sm_%s\n' "$ver" "$CVM_ENGINE_COMMIT" "$CVM_CUDA_COMPUTE_CAP" > "$BIN/x0ne-infer.version"
  printf '%s\n' "$dv" > "$BIN/x0ne-infer.debversion"
  # For the .deb's copyright file: the Engine's licence (AGPL-3.0-only with an additional permission for NVIDIA's
  # libraries), its third parties' notices, and the licences of the Rust crates of its Cargo.lock.
  for f in LICENSE NOTICE THIRD_PARTY_LICENSES.html; do
    [ -s "$SRC/$f" ] || { echo "pkg-infer-cuda: x0ne-Engine $CVM_ENGINE_COMMIT has no $f" >&2; exit 2; }
    install -m 0644 "$SRC/$f" "$BIN/x0ne-infer.$f"
  done
  echo "$tree" > "$SRC.tree"; echo "$CVM_ENGINE_COMMIT" > "$SRC.commit"
  echo "pkg-infer-cuda: exported x0ne-Engine $CVM_ENGINE_COMMIT$([ ! -d /engine-tree ] || echo " from the plain tree $CVM_ENGINE_TREE"), version $ver (deb $dv)"
  ;;
build)
  [ -d "$SRC" ] && [ "$(cat "$SRC.commit" 2>/dev/null)" = "$CVM_ENGINE_COMMIT" ] && [ -s "$SRC.tree" ] \
    || { echo "pkg-infer-cuda: /out/cvm-src is not $CVM_ENGINE_COMMIT: run the export step" >&2; exit 2; }
  # The Engine's guard: no CARGO_PROFILE_*, RUSTFLAGS or CARGO_*RUSTFLAGS reaches cargo (exit 2).
  bash "$SRC/ci/release-env.sh"
  export CARGO_HOME=/out/cache/cargo-home CARGO_TARGET_DIR=/out/cache/engine-cuda-target CARGO_INCREMENTAL=0
  # --version prints " (git <commit>)" when this is set at compile time, as the Engine's own packages do.
  export X0NE_GIT_SHA=$CVM_ENGINE_COMMIT
  export CUDA_COMPUTE_CAP=$CVM_CUDA_COMPUTE_CAP
  # nvcc named its intermediate file tmpxft_<pid>_..., kept as a FILE symbol: two cold builds differed by
  # those names and the build-id (2026-10-17). -objtemp names it after the object (nvcc manual 4.2.1.2).
  export NVCC_APPEND_FLAGS=--objdir-as-tempdir
  # No clippy nor rustfmt in this image; rustup fetched them for rust-toolchain.toml (measured 2026-10-16).
  # Offline: its toolchain, without its components.
  tc=$(sed -n 's/^channel *= *"\([^"]*\)".*/\1/p' "$SRC/rust-toolchain.toml" 2>/dev/null | head -1)
  [ -z "$tc" ] || export RUSTUP_TOOLCHAIN=$tc
  mkdir -p "$CARGO_HOME" "$CARGO_TARGET_DIR"
  # git archive dates the sources at the commit, older than the last build: on a warm target cargo
  # kept the previous commit's x0ne_infer and x0ne-confidential (2026-10-17). Two trees under one commit id have the
  # same date too: it kept the binary of the first (2026-12-22). One target per commit, tree and recipe: this script,
  # the one that starts the containers, and the image of the compilers, by its Containerfile and by the packages it
  # holds. An image changed by hand under the same packages is not told apart: empty CACHE after such a change.
  recipe=$(cat /src/scripts/pkg-infer-cuda.sh /src/scripts/pkg-rust.sh /src/containers/Containerfile.cuda-build | sha256sum | cut -c1-64)
  held=$(dpkg-query -W | sha256sum | cut -c1-64)
  stamp="$CVM_ENGINE_COMMIT $(cat "$SRC.tree") sm_$CUDA_COMPUTE_CAP $recipe $held $(nvcc --version | tail -1) $(cargo --version)"
  if [ "$(cat "$CARGO_TARGET_DIR/x0ne-build.stamp" 2>/dev/null)" != "$stamp" ]; then
    [ -z "$(ls -A "$CARGO_TARGET_DIR")" ] || echo "pkg-infer-cuda: target of another commit, tree or recipe, emptied"
    find "$CARGO_TARGET_DIR" -mindepth 1 -delete
    printf '%s\n' "$stamp" > "$CARGO_TARGET_DIR/x0ne-build.stamp"
  fi
  echo "pkg-infer-cuda: $(cargo --version), $(nvcc --version | tail -1), sm_$CUDA_COMPUTE_CAP, jobs ${CARGO_BUILD_JOBS:-default}"
  cd "$SRC"
  cargo build --offline --release --locked -p x0ne-infer --features "cuda nvml" --bin x0ne-infer
  install -m 0755 "$CARGO_TARGET_DIR/release/x0ne-infer" "$BIN/x0ne-infer"
  # Unstripped, a comment at the end of server.rs changed 2.7 MB of this binary, so the image, its dm-verity
  # root and its RTMR (measured 2026-10-25). Stripped by the Engine's script, it keeps its bytes.
  rm -rf "$BIN/debug"
  bash "$SRC/ci/strip-release.sh" "$BIN/debug" "$BIN/x0ne-infer"
  # The Engine's release switch on the bytes shipped: run with no argument, x0ne-infer refuses its built-in
  # measurements file (exit 87). No Engine .deb nor archive carries x0ne-infer since 2026-11-04: this one does.
  bash "$SRC/ci/release-refusal.sh" "$BIN/x0ne-infer"
  finish
  ;;
finish)
  [ -s "$BIN/x0ne-infer" ] && [ -s "$BIN/x0ne-infer.version" ] && [ -s "$BIN/x0ne-infer.debversion" ] \
    || { echo "pkg-infer-cuda: no x0ne-infer and version files in $BIN: run the export and build steps" >&2; exit 2; }
  finish
  ;;
deb)
  . /src/scripts/pkg-lib.sh
  dv=$(cat "$BIN/x0ne-infer.debversion")
  [ -n "$dv" ] && [ -s "$BIN/x0ne-infer" ] && [ -s "$BIN/x0ne-infer.dlopen" ] \
    || { echo "pkg-infer-cuda: no build in $BIN: run the export and build steps" >&2; exit 2; }
  # The file comes back from the build container and goes into DEBIAN/control and the .deb's name.
  pkg_debversion_ok "$dv" "pkg-infer-cuda: $BIN/x0ne-infer.debversion"
  for f in LICENSE NOTICE THIRD_PARTY_LICENSES.html cublas-copyright cublas-package; do
    [ -s "$BIN/x0ne-infer.$f" ] || { echo "pkg-infer-cuda: no $BIN/x0ne-infer.$f: run the export and build steps" >&2; exit 2; }
  done
  # Both go into the copyright file and the changelog.
  read -r cpkg cver < "$BIN/x0ne-infer.cublas-package"
  [[ $cpkg =~ ^libcublas-[0-9]+-[0-9]+$ && $cver =~ ^[0-9][0-9A-Za-z.+~-]*$ ]] \
    || { echo "pkg-infer-cuda: $BIN/x0ne-infer.cublas-package is not '<libcublas package> <version>'" >&2; exit 2; }
  ec=$(sed -n 's/^x0ne-Engine [^,]*, commit \([0-9a-z]*\), cuda sm_[0-9]*$/\1/p' "$BIN/x0ne-infer.version")
  [ -n "$ec" ] || { echo "pkg-infer-cuda: $BIN/x0ne-infer.version does not name an Engine commit" >&2; exit 2; }
  S=/tmp/x0ne-infer-cuda; D=$S/usr/share/doc/x0ne-infer; rm -rf "$S"
  mkdir -p "$S/DEBIAN" "$S/usr/bin" "$S/usr/lib/x0ne-infer" "$S/usr/lib/sysusers.d" "$S/usr/share/x0ne-infer" "$S/etc/ld.so.conf.d" \
    "$D" "$S/usr/share/lintian/overrides"
  install -m 0755 "$BIN/x0ne-infer" "$S/usr/bin/x0ne-infer"
  for l in $LIBS; do install -m 0644 "$BIN/lib/$l" "$S/usr/lib/x0ne-infer/$l"; done
  install -m 0644 "$BIN/x0ne-infer.version" "$S/usr/share/x0ne-infer/x0ne-infer.version"
  install -m 0644 "$BIN/x0ne-infer.dlopen" "$S/usr/share/x0ne-infer/dlopen.list"
  install -m 0644 /src/packages/files/x0ne-infer/x0ne-infer.conf "$S/usr/lib/sysusers.d/x0ne-infer.conf"
  # x0ne-infer hands dlopen the bare name libcublas.so.13 (x0ne-Engine x0ne-core/runtime/src/cuda.rs) and has no
  # RUNPATH; its release build refuses LD_LIBRARY_PATH (harden.rs), and the Engine's build guard (ci/release-env.sh)
  # refuses RUSTFLAGS: the loader's cache is the only way to /usr/lib/x0ne-infer. libcublas.so.13 finds
  # libcublasLt.so.13 by its own RUNPATH, $ORIGIN (readelf, CUDA 13.2.1, 2026-11-20).
  echo /usr/lib/x0ne-infer > "$S/etc/ld.so.conf.d/x0ne-infer.conf"
  echo /etc/ld.so.conf.d/x0ne-infer.conf > "$S/DEBIAN/conffiles"
  # The cache is rebuilt by libc-bin's ldconfig trigger, not by the postinst (Debian Policy 8.1.1).
  echo 'activate-noawait ldconfig' > "$S/DEBIAN/triggers"
  # DEP-5 copyright. The CVM image removes /usr/share/doc (cvm/mkosi.conf RemoveFiles): the same file, and the
  # crates' licences, are installed under /usr/share/x0ne-infer, which it keeps.
  lic() { sed 's/[[:space:]]*$//; s/^$/./; s/^/ /' "$1"; }
  {
    cat <<EOF
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: x0ne-Engine
Upstream-Contact: x0ne <dev@x0ne.co>
Source: x0ne-Engine at commit
 $ec,
 built for the x0ne CVM image by make pkg-infer-cuda of x0ne OS
 (scripts/pkg-infer-cuda.sh).
Comment: Also installed as /usr/share/x0ne-infer/copyright: the x0ne CVM
 image removes /usr/share/doc.

Files: *
Copyright: 2025-2026 x0ne
License: AGPL-3.0-only with NVIDIA exception
Comment: x0ne-infer is the server of x0ne-Engine. The additional permission
 at the end of the license text allows conveying it with NVIDIA's CUDA
 libraries. The licenses of the Rust crates it builds in are in
 /usr/share/x0ne-infer/THIRD_PARTY_LICENSES.html. The third parties named in
 x0ne-Engine's NOTICE:
 .
EOF
    lic "$BIN/x0ne-infer.NOTICE"
    cat <<EOF

Files: usr/lib/x0ne-infer/libcublas.so.13 usr/lib/x0ne-infer/libcublasLt.so.13
Copyright: NVIDIA Corporation
License: NVIDIA-CUDA-Toolkit-EULA
Comment: cuBLAS of the CUDA toolkit, package $cpkg $cver,
 copied unmodified. The license text below is that package's
 /usr/share/doc/$cpkg/copyright as shipped. What allows redistributing
 these two files, in its words:
 - 1.1.1 License Grant, item 3: "Distribute those portions of the SDK that
   are identified in this Agreement as distributable, as incorporated in
   object code format into a software application that meets the
   distribution requirements indicated in this Agreement."
 - 2.2 Distribution: "The portions of the SDK that are distributable under
   the Agreement are listed in Attachment A."
 - 2.6 Attachment A, component "CUDA BLAS Library", Linux: "libcublas.so,
   libcublasLt.so, libcublas_static.a, libcublasLt_static.a", "including
   certain variations of these files that have version number or
   architecture specific information embedded in the file name".
 - 2.3 Operating Systems: files for Linux "may be copied and redistributed
   for use in accordance with this Agreement, provided that the object code
   files are not modified in any way (except for unzipping of compressed
   files)."
 - 1.1.2 Distribution Requirements: the application must have "material
   additional functionality, beyond the included portions of the SDK";
   "The distributable portions of the SDK shall only be accessed by your
   application"; the terms of its distribution "must be consistent with the
   terms of this Agreement".
 Notices. The notice of 1.1.2 item 3 is for sample source code, of which
 there is none here. 1.2 Limitations, item 1: "You may not ... remove
 copyright or other proprietary notices from any portion of the SDK".
 Attachment B, items 6 to 10: cuBLAS routines under the Modified BSD
 License, whose "Redistributions in binary form must reproduce the above
 copyright notice, this list of conditions and the following disclaimer in
 the documentation and/or other materials provided with the distribution";
 item 18: cuBLAS code from OpenAI under the MIT License, "The above
 copyright notice and this permission notice shall be included in all
 copies or substantial portions of the Software". Hence the whole text.
 The package build checks each clause quoted here in the text below
 ($cpkg $cver, "$(grep -m1 -o 'Last updated: .*' "$BIN/x0ne-infer.cublas-copyright" || echo 'no Last updated line')").
 They were read on 2026-11-20 in libcublas-13-2 13.4.0.1-1 (CUDA 13.2.1)
 and at https://docs.nvidia.com/cuda/eula/index.html (v13.5, Last-Modified
 2026-11-04), the same in both.

License: AGPL-3.0-only with NVIDIA exception
EOF
    lic "$BIN/x0ne-infer.LICENSE"
    printf '\nLicense: NVIDIA-CUDA-Toolkit-EULA\n'
    lic "$BIN/x0ne-infer.cublas-copyright"
  } > "$D/copyright"
  install -m 0644 "$D/copyright" "$S/usr/share/x0ne-infer/copyright"
  install -m 0644 "$BIN/x0ne-infer.THIRD_PARTY_LICENSES.html" "$S/usr/share/x0ne-infer/THIRD_PARTY_LICENSES.html"
  # A native package: one entry, this build, dated by SOURCE_DATE_EPOCH.
  cat <<EOF | gzip -9n > "$D/changelog.gz"
x0ne-infer ($dv) trixie; urgency=medium

  * x0ne-Engine $ec
    with the cuda and nvml features, $(sed -n 's/.*, cuda \(sm_[0-9]*\)$/\1/p' "$BIN/x0ne-infer.version"), for the x0ne CVM image
    (CVM_ENGINE_COMMIT and CVM_CUDA_COMPUTE_CAP of x0ne OS tests/pins-cvm.sh).
    Its changes: CHANGELOG.md of x0ne-Engine at that commit.
  * libcublas.so.13 and libcublasLt.so.13 of $cpkg $cver.

 -- x0ne <dev@x0ne.co>  $(LC_ALL=C date -u -R -d "@$SOURCE_DATE_EPOCH")
EOF
  cat > "$S/usr/share/lintian/overrides/x0ne-infer" <<'EOF'
# Bare-name dlopen, no RUNPATH, LD_LIBRARY_PATH refused by the release build: the cache must know /usr/lib/x0ne-infer.
x0ne-infer: package-modifies-ld.so-search-path [etc/ld.so.conf.d/x0ne-infer.conf]
# The libraries are in /usr/lib/x0ne-infer, which lintian does not count: the trigger rebuilds the cache with it.
x0ne-infer: package-has-unnecessary-activation-of-ldconfig-trigger
# Started by x0ne-infer.service in the CVM image only; x0ne-infer --help is its reference.
x0ne-infer: no-manual-page [usr/bin/x0ne-infer]
EOF
  size=$(du -sk --apparent-size "$S" --exclude=DEBIAN | cut -f1)
  cat > "$S/DEBIAN/control" <<EOF
Package: x0ne-infer
Version: $dv
Architecture: amd64
Maintainer: x0ne <dev@x0ne.co>
Installed-Size: $size
Depends: libc6 (>= 2.36), libstdc++6, libgcc-s1, libcuda1, libnvidia-ml1, systemd | systemd-standalone-sysusers | systemd-sysusers
Section: misc
Priority: optional
Description: x0ne confidential inference server (CVM image only, CUDA)
 x0ne-infer refuses to serve outside a verified trusted execution
 environment. Built with the cuda and nvml features for the H100
 (make pkg-infer-cuda, CVM_ENGINE_COMMIT and CVM_CUDA_COMPUTE_CAP in
 tests/pins-cvm.sh); the cuBLAS libraries it loads ship under
 /usr/lib/x0ne-infer, the driver's libcuda.so.1 comes from libcuda1.
 Shipped in the CVM image, where x0ne-infer.service starts it as the
 x0ne-infer system user. Not on the live ISO nor in the apt repository.
 Built from the x0ne-Engine commit written in
 /usr/share/x0ne-infer/x0ne-infer.version.
EOF
  cat > "$S/DEBIAN/postinst" <<'EOF'
#!/bin/sh
# The x0ne-infer system user from the sysusers.d fragment at configure time, as
# dh_installsysusers does; the CVM image build runs systemd-sysusers again (harmless).
# The loader's cache (ld.so.conf.d/x0ne-infer.conf) is rebuilt by libc-bin's ldconfig trigger (DEBIAN/triggers).
set -e
if [ "$1" = configure ]; then
    systemd-sysusers x0ne-infer.conf
fi
EOF
  chmod 0755 "$S/DEBIAN/postinst"
  ( cd "$S" && find . -type f -not -path './DEBIAN/*' | LC_ALL=C sort | xargs md5sum | sed 's#  \./#  #' > DEBIAN/md5sums )
  find "$S" -exec touch -h -d "@$SOURCE_DATE_EPOCH" {} +
  mkdir -p "$DEBS"; rm -f "$DEBS"/x0ne-infer_*.deb
  dpkg-deb --root-owner-group -Zxz -b "$S" "$DEBS/x0ne-infer_${dv}_amd64.deb" >/dev/null
  rm -rf "$S"
  ( cd "$DEBS" && sha256sum x0ne-infer_*.deb | tee SHA256SUMS )
  dpkg-deb -I "$DEBS/x0ne-infer_${dv}_amd64.deb" | sed -n '1,4p;/^ Version/p;/^ Depends/p'
  ;;
*) echo "usage: pkg-infer-cuda.sh export|build|finish|deb" >&2; exit 2 ;;
esac
