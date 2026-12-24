#!/bin/bash
# Runs in containers/Containerfile.cvm (root inside the user namespace, --cap-add SYS_ADMIN).
# Builds the CVM disk image with mkosi from /src/cvm, pads it to whole GiB, wraps it the way GCE
# imports it (disk.raw in a tar, oldgnu, gzip), writes the I3 reference (cvm/reference.py) and
# SHA256SUMS. Inputs: /src (ro), /debs (the CUDA x0ne-infer of make pkg-infer-cuda), network to
# snapshot.debian.org and NVIDIA.
set -euo pipefail
umask 0022
. /src/tests/pins.sh
OUTD=/out/cvm; WORK=$OUTD/work; CACHE=$OUTD/cache
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-1760000000}"
need_gb=${X0NE_CVM_MIN_FREE_GB:-150}
free_gb=$(( $(stat -f -c '%a*%S' /out) / 1073741824 ))
[ "$free_gb" -ge "$need_gb" ] || { echo "cvm.sh: $free_gb GB free under /out, need $need_gb" >&2; exit 2; }
ver=$(sed -n 's/^ImageVersion=//p' /src/cvm/mkosi.conf)
infer=$(bash /src/scripts/cvm-packages.sh infer /debs "$CVM_ENGINE_COMMIT")
# The CPU build of make pkg-engine has the same name: the CUDA one ships the cuBLAS that x0ne Core loads.
dpkg-deb -c "$infer" | grep '\./usr/lib/x0ne-infer/libcublas\.so\.13$' >/dev/null \
  || { echo "cvm.sh: $infer is not the CUDA build (no /usr/lib/x0ne-infer/libcublas.so.13): run make pkg-infer-cuda" >&2; exit 2; }
echo "cvm.sh: x0ne-cvm $ver, snapshot $CVM_SNAPSHOT, SOURCE_DATE_EPOCH=$SOURCE_DATE_EPOCH (inputs ${X0NE_OS_INPUTS:-unknown}), x0ne-OS ${X0NE_OS_COMMIT:-unknown}, $(mkosi --version), $infer, Engine $CVM_ENGINE_COMMIT"

# 1. NVIDIA packages: fetched once, every byte checked against tests/pins.sh.
mkdir -p "$CACHE/nvidia" "$CACHE/apt" "$WORK"
fetch() {
  local f=$1 sum=$2 p=$CACHE/nvidia/$1
  if [ -f "$p" ] && echo "$sum  $p" | sha256sum -c --quiet 2>/dev/null; then return; fi
  rm -f "$p"; curl -fsSL --retry 3 -o "$p.part" "$NVIDIA_REPO/$f"
  echo "$sum  $p.part" | sha256sum -c --quiet || { echo "cvm.sh: SHA-256 mismatch for $f" >&2; rm -f "$p.part"; exit 2; }
  mv "$p.part" "$p"; echo "cvm.sh: fetched $f"
}
while read -r f sum; do [ -n "$f" ] || continue; fetch "$f" "$sum"; done <<<"$NVIDIA_BUILD_DEBS$NVIDIA_RUNTIME_DEBS"

# 2. Working copy of the mkosi tree (the source is read-only): snapshot sources, local packages.
rm -rf "$WORK/src" "$WORK/ws"; mkdir -p "$WORK/src" "$WORK/ws"
# cp -dR, not -a: no owner nor xattr from the checkout. Modes are set in step 2b.
cp -dR /src/cvm/. "$WORK/src/"
mkdir -p "$WORK/src/mkosi.sandbox/etc/apt/sources.list.d" "$WORK/src/mkosi.packages"
sed "s|@SNAPSHOT@|$CVM_SNAPSHOT|g" /src/cvm/mkosi.sources.in > "$WORK/src/mkosi.sandbox/etc/apt/sources.list.d/mkosi.sources"
# The pinned files by name: whatever else the cache holds was checked against nothing.
bash /src/scripts/cvm-packages.sh nvidia "$CACHE/nvidia" "$WORK/src/mkosi.packages" "$NVIDIA_BUILD_DEBS$NVIDIA_RUNTIME_DEBS"
cp "$infer" "$WORK/src/mkosi.packages/"
chmod +x "$WORK/src/mkosi.build" "$WORK/src/mkosi.postinst.chroot" "$WORK/src/mkosi.extra/usr/lib/x0ne/"*
# 2b. Fixed modes, not the checkout's: git records 100644 for all 31 files of cvm/ (2026-10-17), the chmod +x above
# makes the executables. The image of 2026-10-17 built under umask 0002 shipped 22 entries 0664/0775, another roothash.
chown -R 0:0 "$WORK/src"
find "$WORK/src" -type d -exec chmod 0755 {} +
find "$WORK/src" -type f -perm /111 -exec chmod 0755 {} +
find "$WORK/src" -type f ! -perm /111 -exec chmod 0644 {} +

# 3. mkosi.
rm -rf "$OUTD/mkosi"; mkdir -p "$OUTD/mkosi"
# The NVIDIA DKMS build writes "(user@host)  `date`" into the modules (utils.mk GENERATE_NVIDSTRING);
# measured 2026-10-12: the only difference between two builds. mkosi passes Environment= to apt;
# a name without "=" takes the value from this environment, spaces intact (config.py parse_environment).
export NV_BUILD_USER=x0ne NV_BUILD_HOST=x0ne-cvm DATE="date -u -d @$SOURCE_DATE_EPOCH"
( cd "$WORK/src" && mkosi --force --output-directory "$OUTD/mkosi" --workspace-directory "$WORK/ws" \
    --package-cache-directory "$CACHE/apt" --source-date-epoch "$SOURCE_DATE_EPOCH" \
    --environment=NV_BUILD_USER --environment=NV_BUILD_HOST --environment=DATE \
    --package=x0ne-infer build )
raw=$(ls "$OUTD"/mkosi/x0ne-cvm_*.raw | head -1)
uki=$(ls "$OUTD"/mkosi/x0ne-cvm_*.efi | head -1)
manifest=$(ls "$OUTD"/mkosi/x0ne-cvm_*.manifest | head -1)
[ -s "$raw" ] && [ -s "$uki" ] && [ -s "$manifest" ] || { echo "cvm.sh: mkosi outputs missing in $OUTD/mkosi" >&2; ls -l "$OUTD/mkosi" >&2; exit 2; }

# 4. GCE import format: disk.raw, whole GiB, tar oldgnu, gzip. Deterministic metadata.
size=$(stat -c %s "$raw"); gib=$(( (size + 1073741823) / 1073741824 ))
stage=$WORK/tar; rm -rf "$stage"; mkdir -p "$stage"
cp --sparse=always "$raw" "$stage/disk.raw"; truncate -s "${gib}G" "$stage/disk.raw"
tarball=$OUTD/x0ne-cvm-$ver.tar.gz
tar --format=oldgnu --sort=name --owner=0 --group=0 --numeric-owner --mtime="@$SOURCE_DATE_EPOCH" \
    -S -C "$stage" -c disk.raw | gzip -n -6 > "$tarball"
rm -rf "$stage"

# 5. Reference (I3), artefacts, sums. Signatures of an earlier build would no longer match (make cvm-sign).
rm -f "$OUTD/SHA256SUMS.sig" "$OUTD/reference.json.sig" "$OUTD/measurements-predicted.json.sig" "$OUTD/reference-v1.json"
cp "$uki" "$OUTD/x0ne-cvm-$ver.efi"; cp "$manifest" "$OUTD/x0ne-cvm-$ver.manifest.json"
# RTMR0 (policy gce-endorsed): the list of two GCE TDX boots on the hosts of today, each CCEL replayed to its own
# quote's TD report by reference.py, which refuses two lists; the firmware CFV event becomes the slot firmware:cfv.
# The boots of 2026-12-23: the hosts changed their ACPI tables after the boot of 2026-12-02.
python3 -I /src/cvm/reference.py --uki "$uki" --tar "$tarball" --disk "$raw" --version "$ver" \
  --x0ne-os "${X0NE_OS_COMMIT:-unknown}" --x0ne-os-inputs "${X0NE_OS_INPUTS:-unknown}" --source-date-epoch "$SOURCE_DATE_EPOCH" \
  --engine "$CVM_ENGINE_COMMIT" --snapshot "$CVM_SNAPSHOT" \
  --gce-root-spki "$GCE_TCB_ROOT_SPKI_SHA256" --firmware-cfv-sha384 "$GCE_FIRMWARE_CFV_SHA384" \
  --rtmr0-boot a3-highgpu-1g /src/tests/fixtures/cvm/ccel-gce-a3-tdx-2026-12-23-1.bin /src/tests/fixtures/cvm/tdreport-gce-a3-tdx-2026-12-23-1.bin \
  --rtmr0-boot a3-highgpu-1g /src/tests/fixtures/cvm/ccel-gce-a3-tdx-2026-12-23-2.bin /src/tests/fixtures/cvm/tdreport-gce-a3-tdx-2026-12-23-2.bin \
  --out "$OUTD/reference.json" --out-v1 "$OUTD/reference-v1.json"
# The RTMR1/RTMR2 a quote of this image should carry: the CCEL of the GCE TDX boot of 2026-10-14
# (x0ne-cvm 0.1.0 test image, pinned in Engine measurements/0.2.0-beta.2.json) replayed with this
# reference's digests and this disk's GPT (RTMR1). To compare with the real run, not to pin.
# The log must first replay to the RTMR1 and RTMR2 of that boot's TD report (48 bytes each, RTMR0 at byte 328): cut
# after the last event the reference names, it would predict other registers without a word.
td=/src/tests/fixtures/cvm/tdreport-gce-a3-tdx-2026-10-14.bin
rtmr() { od -An -v -tx1 -j $((328 + 48 * $1)) -N 48 "$td" | tr -d ' \n'; }
r1=$(rtmr 1); r2=$(rtmr 2)
[ "${#r1} ${#r2}" = "96 96" ] || { echo "cvm.sh: $td: no RTMR1 and RTMR2 there" >&2; exit 2; }
ev=$(dpkg-deb -f "$infer" Version | sed -E 's/\+.*$//; s/~(alpha|beta|rc)([0-9]+)/-\1.\2/')
python3 -I /src/cvm/predict_measurements.py --ccel /src/tests/fixtures/cvm/ccel-gce-a3-tdx-2026-10-14.bin \
  --old-reference /src/tests/fixtures/cvm/reference-2026-10-14.json --reference "$OUTD/reference.json" \
  --disk "$raw" --engine-version "$ev" --expect-rtmr1 "$r1" --expect-rtmr2 "$r2" \
  --out "$OUTD/measurements-predicted.json" | grep -E '^(PASS|FAIL|events|unchanged|gpt|WARN)'
( cd "$OUTD" && sha256sum "x0ne-cvm-$ver.tar.gz" "x0ne-cvm-$ver.efi" "x0ne-cvm-$ver.manifest.json" reference.json measurements-predicted.json > SHA256SUMS )
echo "cvm.sh: raw $size bytes -> disk.raw ${gib} GiB, $(stat -c %s "$tarball") bytes gzip"
echo "cvm.sh: roothash $(tr ' ' '\n' < <(python3 -I /src/cvm/reference.py --uki "$uki" --print-cmdline) | sed -n 's/^roothash=//p')"
cat "$OUTD/SHA256SUMS"
