#!/bin/bash
# The public rebuild of a released CVM image, host side: bash, git, tar, python3. No container, no network, no
# image build, no key but a throwaway one that gpg makes for one test.
#   tree      scripts/pkg-lib.sh pkg_tree_id and pkg_export_tree: x0ne-Engine's sources given as plain files are
#             taken only when their git tree id is the pin; scripts/pkg-rust.sh mounts them in place of a clone's
#             .git and hands podman no empty argument when SLICE is empty (a fake podman logs the calls)
#   rel       scripts/cvm-release-manifest.py vars and compare on releases/<version>/: the date and the commits a
#             rebuild takes are those of the signed reference; a release that does not hold together, or that
#             this checkout does not build, is refused; a rebuild that differs by one digit is told
#   sig       the README's gpgv command, run as printed: the reference is signed by the x0ne archive key; a reference
#             remade with its sums, or signed by another key, even one the keyring holds, is refused
#   man       the release manifest: written twice the same, one digit changed refused, the environment from the tag,
#             RTMR1 and RTMR2 at the top level and under tdx_measurement, the reference named by its SHA-256
#   doc       docs/third-party.md names every NVIDIA file the pins name, by URL and SHA-256, and nothing else; the
#             README names the directory where a package given beforehand is read, and scripts/cvm.sh reads it there
#   img, bin  scripts/cvm.sh hands mkosi the pinned packages alone; scripts/check-cuda-binary.sh takes no failure of
#             cuobjdump for an answer
#   wf        tests/cvm-workflow-check.py on .github/workflows, then on copies with one rule broken each: a second
#             workflow that can ask for an identity token, a sign job that could run elsewhere, an unpinned action
# Usage: tests/cvm-rebuild-tests.sh   (env: OUT)
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT=${OUT:-$ROOT/out}; LOGS=${OUT:?}/test-logs/cvm-rebuild
# shellcheck disable=SC2034
XFAIL_LIST=()
source "$ROOT/tests/lib.sh"
# Several tests read the tree by git ls-files: a copy without .git gave eight failures, none of which said so.
[ "$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null)" = "$(cd "$ROOT" && pwd -P)" ] || {
  echo "cvm-rebuild: $ROOT is not a git clone of this repository, and this suite needs one: nothing was tested" >&2; exit 2; }
mkdir -p "$LOGS"; find "$LOGS" -maxdepth 1 -type f -delete
T=$(mktemp -d "${TMPDIR:-/tmp}/x0ne-cvm-rebuild.XXXXXX") || exit 2; trap 'rm -rf "$T"' EXIT
MAN=$ROOT/scripts/cvm-release-manifest.py
man() { python3 -I "$MAN" "$@"; }
V=$(sed -n 's/^ImageVersion=//p' "$ROOT/cvm/mkosi.conf")
REL=$ROOT/releases/$V

# ---- tree: the Engine sources as plain files
# A throwaway tree as a publication gives it: one commit, an executable, a link, a file its own ignore rules name.
FX=$T/engine; mkdir -p "$FX/ci" "$FX/sub/dir"
printf '[workspace.package]\nversion = "0.2.0-beta.7"\n' > "$FX/Cargo.toml"
echo licence > "$FX/LICENSE"; echo notice > "$FX/NOTICE"; echo '<html></html>' > "$FX/THIRD_PARTY_LICENSES.html"
printf '#!/bin/bash\nexit 0\n' > "$FX/ci/strip-release.sh"; chmod 0755 "$FX/ci/strip-release.sh"
echo data > "$FX/sub/dir/file"; ln -s file "$FX/sub/dir/link"
printf '*.kept\n' > "$FX/.gitignore"; echo kept > "$FX/sub/ignored.kept"
git init -q "$FX" && git -C "$FX" add -A -f . \
  && git -C "$FX" -c user.name=x0ne -c user.email=dev@x0ne.co commit --no-gpg-sign -q -m "First public commit"
WANT=$(git -C "$FX" rev-parse 'HEAD^{tree}')
tid() { ( . "$ROOT/scripts/pkg-lib.sh"; pkg_tree_id "$1" ) 2>&1; }
exp() { ( . "$ROOT/scripts/pkg-lib.sh"; pkg_export_tree "$@" ) 2>&1; }

t=tree_id_of_a_checkout_is_its_commit_tree
got=$(tid "$FX")
if [[ $WANT =~ ^[0-9a-f]{40}$ ]] && [ "$got" = "$WANT" ]; then record $t pass; else record $t fail "got '$(echo "$got" | tail -1 | head -c 120)', the commit's tree is $WANT"; fi

t=tree_id_moves_with_a_byte_a_mode_a_file
e=""
for change in 'printf x >> LICENSE' 'chmod 0755 NOTICE' 'echo new > sub/other.kept' 'rm sub/dir/link'; do
  rm -rf "$T/c"; cp -a "$FX" "$T/c"; rm -rf "$T/c/.git"; ( cd "$T/c" && eval "$change" )
  got=$(tid "$T/c"); [[ $got =~ ^[0-9a-f]{40}$ ]] && [ "$got" != "$WANT" ] || e+="after '$change': '$got'; "
done
rm -rf "$T/c"; cp -a "$FX" "$T/c"; rm -rf "$T/c/.git"
[ "$(tid "$T/c")" = "$WANT" ] || e+="a copy without .git has another id; "
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi

t=tree_export_copies_dates_and_checks
o=$(exp "$FX" "$T/exp" "$WANT" 1700000000); rc=$?; echo "$o" > "$LOGS/$t.log"
e=""; [ $rc -eq 0 ] || e+="rc=$rc $(echo "$o" | tail -1 | head -c 150); "
[ ! -e "$T/exp/.git" ] && [ -s "$T/exp/Cargo.toml" ] && [ -L "$T/exp/sub/dir/link" ] && [ -s "$T/exp/sub/ignored.kept" ] || e+="files missing, or a .git copied; "
[ "$(find "$T/exp" -printf '%T@\n' 2>/dev/null | cut -d. -f1 | sort -u)" = 1700000000 ] || e+="not every entry is dated 1700000000; "
[ "$(find "$T/exp" -type f -printf '%m\n' 2>/dev/null | sort -u | tr '\n' ' ')" = "664 775 " ] && [ "$(find "$T/exp" -type d -printf '%m\n' | sort -u)" = 775 ] || e+="modes are not those of git archive; "
[ "$(tid "$T/exp")" = "$WANT" ] || e+="the copy has another tree id; "
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi

t=tree_export_refuses_other_bytes
rm -rf "$T/c"; cp -a "$FX" "$T/c"; printf x >> "$T/c/Cargo.toml"
o=$(exp "$T/c" "$T/exp2" "$WANT" 1700000000); rc=$?; echo "$o" > "$LOGS/$t.log"
if [ $rc -eq 2 ] && echo "$o" | grep -q "the pin is $WANT: not the pinned tree"; then record $t pass
else record $t fail "rc=$rc $(echo "$o" | tail -1 | head -c 200)"; fi

t=tree_check_reads_the_bytes_not_what_git_normalises
# A .gitattributes of the tree makes git index a file with CRLF as the same file with LF: one tree id, two contents
# for the compiler. scripts/cvm-engine-tree.py, run by make pkg-infer-cuda on ENGINE_TREE before anything is built,
# takes the id of the raw bytes.
e=""; et() { python3 -I "$ROOT/scripts/cvm-engine-tree.py" "$1" "$2" 2>&1; }
rm -rf "$T/lf" "$T/crlf"; cp -a "$FX" "$T/lf"; rm -rf "$T/lf/.git"; printf '* text=auto\n' > "$T/lf/.gitattributes"; printf 'a\nb\n' > "$T/lf/src.rs"
cp -a "$T/lf" "$T/crlf"; printf 'a\r\nb\r\n' > "$T/crlf/src.rs"; I=$(tid "$T/lf" | tail -1)
[ "$(tid "$T/crlf" | tail -1)" = "$I" ] || e+="the case is gone: pkg_tree_id tells the two; "
o=$(et "$T/lf" "$I"); rc=$?; [ $rc -eq 0 ] || e+="the pinned bytes: rc=$rc $(echo "$o" | tail -1 | head -c 120); "
o=$(et "$T/crlf" "$I"); rc=$?; echo "$o" > "$LOGS/$t.log"; [ $rc -eq 2 ] && echo "$o" | grep -q 'not the pinned bytes' || e+="other bytes, same normalised id: rc=$rc $(echo "$o" | tail -1 | head -c 120); "
o=$(et "$T/none" "$I"); rc=$?; [ $rc -eq 2 ] || e+="no directory: rc=$rc; "
[ "$(make -C "$ROOT" -n pkg-infer-cuda ENGINE_TREE="$FX" OUT="$T/n" 2>/dev/null | grep -nE 'cvm-engine-tree.py|pkg-rust.sh' | grep -oE 'cvm-engine-tree|pkg-rust' | tr '\n' ' ')" = "cvm-engine-tree pkg-rust " ] || e+="make pkg-infer-cuda does not run it before the build; "
if [ -z "$e" ]; then record $t pass; else record $t fail "${e:0:500}"; fi

t=tree_export_refuses_a_pin_that_is_not_an_id
o1=$(exp "$FX" "$T/exp3" HEAD 1700000000); r1=$?; o2=$(exp "$FX" "$T/exp3" "" 1700000000); r2=$?; o3=$(exp "$FX" "$T/exp3" "$WANT" now); r3=$?
if [ "$r1 $r2 $r3" = "2 2 2" ] && [ ! -e "$T/exp3" ]; then record $t pass; else record $t fail "rc $r1 $r2 $r3: $(echo "$o1$o2$o3" | tail -1 | head -c 150)"; fi

# scripts/pkg-rust.sh with a podman that only logs: one argument per line between CALL and END.
mkdir -p "$T/fake"; printf '%s\n' '#!/bin/bash' '{ echo CALL; printf "%s\n" "$@"; echo END; } >> "${FAKE_LOG:?}"' > "$T/fake/podman"; chmod +x "$T/fake/podman"
rust() { # rust <log> <slice> <what> [VAR=value...]: the calls of one pkg-rust.sh run
  local log=$1 slice=$2 what=$3; shift 3; : > "$log"
  env PATH="$T/fake:$PATH" FAKE_LOG="$log" OUT="$T/o" CACHE="$T/cache" ROOT="$ROOT" RUSTIMG=fake/rust CUDAIMG=fake/cuda SLICE="$slice" \
    JOBS=2 SOURCE_DATE_EPOCH=1700000000 "$@" bash "$ROOT/scripts/pkg-rust.sh" "$what" 2>&1
}
call() { awk -v n="$2" '/^CALL$/ { c++ } c == n' "$1"; }  # the lines of call <n> of a log

t=tree_pkg_rust_mounts_the_tree_in_place_of_a_clone
o=$(rust "$T/tree.log" "" infer-cuda ENGINE_TREE="$FX" ENGINE_GIT="$T/no-clone"); rc=$?; echo "$o" > "$LOGS/$t.log"
e=""; [ $rc -eq 0 ] || e+="rc=$rc $(echo "$o" | tail -1 | head -c 150); "
[ "$(grep -c '^CALL$' "$T/tree.log")" = 3 ] || e+="$(grep -c '^CALL$' "$T/tree.log") podman calls, 3 expected; "
call "$T/tree.log" 1 | grep -qx -- "$FX:/engine-tree:ro,Z" || e+="the export step does not mount the tree read-only at /engine-tree; "
grep -q 'engine\.git' "$T/tree.log" && e+="a clone is still mounted; "
grep -qx '' "$T/tree.log" && e+="an empty argument reached podman; "
[ "$(call "$T/tree.log" 1 | sed -n 2,3p | tr '\n' ' ')" = "run --rm " ] || e+="first call does not start with run --rm; "
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi

t=tree_pkg_rust_keeps_the_slice_when_given
o=$(rust "$T/slice.log" --cgroup-parent=some.slice infer-cuda ENGINE_TREE="$FX"); rc=$?
n=$(grep -cx -- '--cgroup-parent=some.slice' "$T/slice.log")
if [ $rc -eq 0 ] && [ "$n" = 3 ]; then record $t pass; else record $t fail "rc=$rc, the slice is in $n of 3 calls"; fi

t=tree_pkg_rust_refuses_a_directory_that_is_not_the_engine
mkdir -p "$T/empty"; o=$(rust "$T/empty.log" "" infer-cuda ENGINE_TREE="$T/empty"); rc=$?
if [ $rc -eq 2 ] && echo "$o" | grep -q 'no Cargo.toml there' && [ ! -s "$T/empty.log" ]; then record $t pass; else record $t fail "rc=$rc $(echo "$o" | tail -1 | head -c 150)"; fi

t=tree_pkg_rust_other_builds_keep_the_clone
# ENGINE_TREE is for the CVM image's x0ne-infer alone: the repository's packages are built from a commit.
mkdir -p "$T/clone/.git"; o=$(rust "$T/engine.log" "" engine ENGINE_TREE="$FX" ENGINE_GIT="$T/clone"); rc=$?
if [ $rc -eq 0 ] && call "$T/engine.log" 1 | grep -qx -- "$T/clone/.git:/engine.git:ro,Z" && ! grep -q engine-tree "$T/engine.log"; then record $t pass
else record $t fail "rc=$rc $(echo "$o" | tail -1 | head -c 150)"; fi

t=tree_pkg_rust_one_build_at_a_time_in_a_cache
# Two builds given one CACHE and two OUT: make's lock is under OUT, and both wrote their sources into one directory. The
# second starts its first container after the end of the first one's last. Podman does not inherit the lock: its
# monitor would keep it.
mkdir -p "$T/slow"
printf '%s\n' '#!/bin/bash' 'w=1; [[ "$*" != *two-b* ]] || w=2' 'case "$*" in *"cargo fetch"*) exit 0 ;; esac' 'echo -n "$w" >> "$SLOW_LOG"' \
  '[ ! -e /proc/self/fd/9 ] || echo -n L >> "$SLOW_LOG"' 'sleep 0.4; echo -n "$w" >> "$SLOW_LOG"' > "$T/slow/podman"; chmod +x "$T/slow/podman"
two() { env PATH="$T/slow:$PATH" SLOW_LOG="$T/slow.log" OUT="$1" CACHE="$T/two-cache" ROOT="$ROOT" RUSTIMG=fake/rust CUDAIMG=fake/cuda SLICE= JOBS=2 \
  SOURCE_DATE_EPOCH=1700000000 ENGINE_TREE="$FX" bash "$ROOT/scripts/pkg-rust.sh" infer-cuda; }
: > "$T/slow.log"; { two "$T/two-a" & a=$!; sleep 0.2; two "$T/two-b" & b=$!; wait $a; ra=$?; wait $b; rb=$?; } 9>&- > "$LOGS/$t.log" 2>&1
o=$(cat "$T/slow.log"); echo "starts and ends: $o" >> "$LOGS/$t.log"
if [ "$ra$rb" = 00 ] && [ "$o" = 11112222 ]; then record $t pass; else record $t fail "rc $ra $rb, starts and ends in the order $o"; fi

t=tree_target_of_other_sources_is_emptied
# Two trees under one commit id, as 01015ced5c88 and a04fa98b83d1: every source is dated the same and cargo judges by
# the date, so a target kept from the first tree gives the first tree's binary under the second tree's name.
# scripts/pkg-infer-cuda.sh as it is, but for its absolute paths, with a cargo that says whether its target directory
# was empty and stops there.
e=""; B=$T/stamp; mkdir -p "$B/src/scripts" "$B/src/tests" "$B/bin" "$B/out"
mkdir -p "$B/src/containers"; cp "$ROOT/containers/Containerfile.cuda-build" "$B/src/containers/"; cp "$ROOT/scripts/pkg-rust.sh" "$B/src/scripts/"
for f in pkg-infer-cuda.sh pkg-lib.sh; do sed "s#/src/#$B/src/#g; s#/out/#$B/out/#g; s#/engine-tree#$B/engine-tree#g" "$ROOT/scripts/$f" > "$B/src/scripts/$f"; done
printf '%s\n' '#!/bin/bash' '[ "$1" != --version ] || { echo "cargo 0"; exit 0; }' \
  '[ -e "$CARGO_TARGET_DIR/kept" ] && echo "cargo: target kept" || echo "cargo: target empty"' ': > "$CARGO_TARGET_DIR/kept"; exit 9' > "$B/bin/cargo"
printf '#!/bin/sh\necho nvcc 0\n' > "$B/bin/nvcc"; chmod +x "$B/bin/cargo" "$B/bin/nvcc"
st() { # st <sources>: export then build of these sources, always under the same commit id
  rm -rf "$B/engine-tree"; cp -a "$1" "$B/engine-tree"; rm -rf "$B/engine-tree/.git"
  printf 'CVM_ENGINE_COMMIT=%s\nCVM_ENGINE_TREE=%s\nCVM_CUDA_COMPUTE_CAP=90\n' "$(printf '5%.0s' $(seq 40))" "$(tid "$B/engine-tree")" > "$B/src/tests/pins.sh"
  for s in export build; do PATH="$B/bin:$PATH" SOURCE_DATE_EPOCH=1700000000 bash "$B/src/scripts/pkg-infer-cuda.sh" $s 2>&1 || break; done; }
rm -rf "$T/ta" "$T/tb"; cp -a "$FX" "$T/ta"; printf '#!/bin/bash\n' > "$T/ta/ci/release-env.sh"; printf '[toolchain]\nchannel = "1"\n' > "$T/ta/rust-toolchain.toml"; echo 'fn a() {}' > "$T/ta/sub/a.rs"; cp -a "$T/ta" "$T/tb"; echo 'fn b() {}' > "$T/tb/sub/a.rs"
: > "$LOGS/$t.log"
for c in "ta empty first" "ta kept same-sources" "tb empty other-sources" "ta empty first-sources-again"; do
  read -r d w n <<<"$c"; o=$(st "$T/$d"); { echo "== $n"; echo "$o"; } >> "$LOGS/$t.log"
  grep -qx "cargo: target $w" <<<"$o" || e+="$n: '$(tail -1 <<<"$o" | head -c 120)', expected target $w; "
done
# The compiler's image and the options pkg-rust.sh gives the containers are part of what made the objects.
for f in containers/Containerfile.cuda-build scripts/pkg-rust.sh; do echo '# another' >> "$B/src/$f"; o=$(st "$T/ta"); { echo "== $f"; echo "$o"; } >> "$LOGS/$t.log"
  grep -qx 'cargo: target empty' <<<"$o" || e+="another $f: '$(tail -1 <<<"$o" | head -c 120)', expected target empty; "; done
# So is what that container holds: the same nvcc and cargo beside another gcc.
printf '#!/bin/sh\necho "gcc 14"\n' > "$B/bin/dpkg-query"; chmod +x "$B/bin/dpkg-query"; o=$(st "$T/ta"); { echo "== other packages"; echo "$o"; } >> "$LOGS/$t.log"
grep -qx 'cargo: target empty' <<<"$o" || e+="other packages in the container: '$(tail -1 <<<"$o" | head -c 120)', expected target empty; "
o=$(rust "$T/stamp.log" "" infer-cuda ENGINE_TREE="$FX"); call "$T/stamp.log" 3 | grep -qx -- "$ROOT/containers/Containerfile.cuda-build:/src/containers/Containerfile.cuda-build:ro,Z" \
  || e+="the build step does not see the compiler's Containerfile; "
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi

t=tree_pin_is_a_tree_id_beside_the_commit
if bash -c '. "$1/tests/pins.sh"; [[ $CVM_ENGINE_TREE =~ ^[0-9a-f]{40}$ && $CVM_ENGINE_COMMIT =~ ^[0-9a-f]{40}$ && $CVM_ENGINE_TREE != "$CVM_ENGINE_COMMIT" ]]' _ "$ROOT"; then record $t pass
else record $t fail "tests/pins-cvm.sh: no CVM_ENGINE_TREE of 40 hex beside CVM_ENGINE_COMMIT"; fi

# ---- rel: the release directory and a rebuild
# A copy of what vars and write read, to break one thing at a time.
mini() { rm -rf "$T/$1"; mkdir -p "$T/$1/cvm" "$T/$1/tests" "$T/$1/containers" "$T/$1/releases"
  cp "$ROOT/cvm/mkosi.conf" "$T/$1/cvm/"; cp "$ROOT/tests/pins-cvm.sh" "$ROOT/tests/pins.sh" "$T/$1/tests/"; cp "$ROOT"/containers/Containerfile.* "$T/$1/containers/"
  cp -r "$REL" "$T/$1/releases/"; }
resum() { ( cd "$T/$1/releases/$V" && s=$(sha256sum < "$2" | cut -c1-64) && sed -i "s/^[0-9a-f]\{64\}  $2\$/$s  $2/" SHA256SUMS ); }
# flip <SHA256SUMS> <name>: the first digit of that name's sum becomes another one.
flip() { python3 -I -c 'import sys; p,name=sys.argv[1:3]; t=open(p).read().splitlines(True)
for i,l in enumerate(t):
    if l.rstrip("\n").endswith("  " + name): t[i] = ("0" if l[0] != "0" else "1") + l[1:]
open(p,"w").write("".join(t))' "$1" "$2"; }

t=rel_vars_are_the_source_of_the_signed_reference
o=$(man vars "$ROOT" "$V" 2>&1); rc=$?; echo "$o" > "$LOGS/$t.log"
want=$(python3 -I -c 'import json,sys; s=json.load(open(sys.argv[1]))["image"]["source"]
print("CVM_SOURCE_DATE_EPOCH=%d X0NE_OS_INPUTS=%s X0NE_OS_COMMIT=%s" % (s["source_date_epoch"], s["x0ne_os_inputs"], s["x0ne_os"]))' "$REL/reference.json" 2>&1)
if [ $rc -eq 0 ] && [ "$o" = "$want" ] && [[ $o =~ ^CVM_SOURCE_DATE_EPOCH=[0-9]+\ X0NE_OS_INPUTS=[0-9a-f]{40}\ X0NE_OS_COMMIT=[0-9a-f]{40}$ ]]; then record $t pass
else record $t fail "rc=$rc '$(echo "$o" | tail -1 | head -c 200)'"; fi

t=rel_vars_refused_when_the_release_does_not_hold
e=""
chk() { # chk <case> <words expected in the refusal>: vars on the broken copy must exit 2, print no variable, say why
  local o rc; o=$(man vars "$T/$1" "$V" 2>"$T/err"); rc=$?
  [ $rc -eq 2 ] && [ -z "$o" ] && grep -q "$2" "$T/err" || e+="$1: rc=$rc out='${o:0:60}' err='$(head -c 120 "$T/err")'; "; }
mini r1; printf ' ' >> "$T/r1/releases/$V/reference.json"; chk r1 'SHA256SUMS says'
mini r2; flip "$T/r2/releases/$V/SHA256SUMS" "x0ne-cvm-$V.tar.gz"; chk r2 'two image archives'
mini r3; python3 -I -c 'import sys; p=sys.argv[1]; t=open(p).read(); i=t.index("\"schema\""); open(p,"w").write(t[:i] + "\"schema\": \"other\",\n " + t[i:])' "$T/r3/releases/$V/reference.json"
resum r3 reference.json; chk r3 'written twice'
mini r4; sed -i '$d' "$T/r4/releases/$V/SHA256SUMS"; chk r4 'must list'
mini r5; rm "$T/r5/releases/$V/measurements-predicted.json"; chk r5 'absent'
o=$(man vars "$ROOT" "$V; id" 2>/dev/null); rc=$?; [ $rc -eq 2 ] && [ -z "$o" ] || e+="a version with a command in it: rc=$rc out='${o:0:60}'; "
o=$(man vars "$ROOT" 9.9.9 2>/dev/null); rc=$?; [ $rc -eq 2 ] && [ -z "$o" ] || e+="a release that is not there: rc=$rc; "
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi

t=rel_vars_refused_when_the_checkout_builds_another_image
e=""
mini b1; sed -i 's/^ImageVersion=.*/ImageVersion=9.9.9/' "$T/b1/cvm/mkosi.conf"; chk b1 'cvm/mkosi.conf builds image'
mini b2; sed -i 's/^CVM_ENGINE_COMMIT=.*/CVM_ENGINE_COMMIT=0000000000000000000000000000000000000000/' "$T/b2/tests/pins-cvm.sh"; chk b2 'not the Engine commit of the reference'
mini b3; sed -i 's/^CVM_SNAPSHOT=.*/CVM_SNAPSHOT=20260101T000000Z/' "$T/b3/tests/pins-cvm.sh"; chk b3 'not the snapshot of the reference'
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi

# ---- sig: the reference is x0ne's
# compare reads no signature: a repository and an image remade together pass it. The README's gpgv command is what holds
# the reference to the x0ne archive key; it is run here as printed, /abs/engine being a directory with a keyring.
sigcmd() { python3 -I - "$1" <<'EOF'
import re, sys
blocks = [b for b in re.findall(r"^```sh\n(.*?)^```$", open(sys.argv[1], encoding="utf-8").read(), re.M | re.S) if "gpgv" in b]
print(blocks[0] if len(blocks) == 1 else "echo no command, or more than one; false")
EOF
}
# sigrun <page> <case>: the page's command in $T/<case>, whose keyring is $T/<case>/keyring.gpg
sigrun() { local c; mkdir -p "$T/$2/engine/x0ne-infer/archive-key"; cp "$T/$2/keyring.gpg" "$T/$2/engine/x0ne-infer/archive-key/x0ne-archive-keyring.gpg"
  c=$(sigcmd "$1"); ( cd "$T/$2" && V=$V bash -c "${c//\/abs\/engine/$T/$2/engine}" ) 2>&1; }
SIGKEY=$ROOT/tests/fixtures/archive-key/x0ne-archive-keyring.gpg
SIGPAGES=("$ROOT/README.md"); [ ! -f "$ROOT/public/README.md" ] || SIGPAGES+=("$ROOT/public/README.md")
sigcase() { mini "$1"; cp "$SIGKEY" "$T/$1/keyring.gpg"; }

t=sig_the_reference_is_signed_by_the_archive_key
e=""; sigcase sg; : > "$LOGS/$t.log"
for p in "${SIGPAGES[@]}"; do
  o=$(sigrun "$p" sg); rc=$?; echo "${p#"$ROOT/"}: rc=$rc $o" >> "$LOGS/$t.log"
  [ $rc -eq 0 ] && echo "$o" | grep -q '^the x0ne archive key signed this reference$' || e+="${p#"$ROOT/"}: rc=$rc $(echo "$o" | tail -1 | head -c 120); "
done
if [ -z "$e" ]; then record $t pass "${#SIGPAGES[@]} page(s)"; else record $t fail "$e"; fi

t=sig_another_reference_or_another_key_is_refused
if ! command -v gpg > /dev/null; then skip $t "no gpg to make a throwaway key"; else
  e=""; : > "$LOGS/$t.log"; GH=$T/gnupg; mkdir -m 700 "$GH"
  # Another key under the same name, made here and gone with $T.
  gpg --homedir "$GH" --batch --quiet --passphrase '' --quick-gen-key 'x0ne OS archive signing key <dev@x0ne.co>' ed25519 sign never >> "$LOGS/$t.log" 2>&1 || e+="no throwaway key; "
  gpg --homedir "$GH" --batch --quiet --export > "$T/other.gpg" 2>> "$LOGS/$t.log"; [ -s "$T/other.gpg" ] || e+="no throwaway keyring; "
  resign() { rm -f "$T/$1/releases/$V/reference.json.sig"
    gpg --homedir "$GH" --batch --quiet --passphrase '' --pinentry-mode loopback --output "$T/$1/releases/$V/reference.json.sig" --detach-sign "$T/$1/releases/$V/reference.json" >> "$LOGS/$t.log" 2>&1 || e+="$1: not signed; "; }
  # remade <case>: another image archive in the reference, and SHA256SUMS that agrees with it.
  remade() { flip "$T/$1/releases/$V/SHA256SUMS" "x0ne-cvm-$V.tar.gz"
    python3 -I - "$T/$1/releases/$V" "$V" <<'EOF'
import json, sys
d, v = sys.argv[1:]
new = [l[:64] for l in open(f"{d}/SHA256SUMS") if l.endswith(f"  x0ne-cvm-{v}.tar.gz\n")][0]
t = open(f"{d}/reference.json").read()
old = json.loads(t)["image"]["disk_tar_sha256"]
assert old != new and t.count(old) == 1
open(f"{d}/reference.json", "w").write(t.replace(old, new))
EOF
    resum "$1" reference.json; }
  sigcase sa; remade sa
  sigcase sb; rm -f "$T/sb/releases/$V/reference.json.sig"
  sigcase sc; resign sc
  sigcase sd; resign sd; cp "$T/other.gpg" "$T/sd/keyring.gpg"
  sigcase se; remade se; resign se; cat "$SIGKEY" "$T/other.gpg" > "$T/se/keyring.gpg"
  gpgconf --homedir "$GH" --kill all > /dev/null 2>&1
  # Each case is what it says: a remade release still holds together, the other key's signature is a good one.
  for c in sa se; do man vars "$T/$c" "$V" > /dev/null 2>> "$LOGS/$t.log" || e+="$c: the remade release does not hold together; "; done
  for c in sc sd se; do gpgv --keyring "$T/other.gpg" "$T/$c/releases/$V/reference.json.sig" "$T/$c/releases/$V/reference.json" 2>> "$LOGS/$t.log" || e+="$c: not a good signature of the other key; "; done
  for p in "${SIGPAGES[@]}"; do for c in sa:BADSIG sb:'' sc:NO_PUBKEY sd:VALIDSIG se:VALIDSIG; do
    o=$(sigrun "$p" "${c%%:*}"); rc=$?; echo "${p#"$ROOT/"} $c: rc=$rc $o" >> "$LOGS/$t.log"
    [ $rc -ne 0 ] && ! echo "$o" | grep -q 'signed this reference' && ! echo "$o" | grep -q 'no command' || e+="${p#"$ROOT/"} $c: rc=$rc $(echo "$o" | tail -1 | head -c 100); "
  done; done
  if [ -z "$e" ]; then record $t pass "5 cases, ${#SIGPAGES[@]} page(s)"; else record $t fail "$e"; fi
fi

# ---- make dates a released image from its reference, never from git
# A git checkout of this tree whose one commit is of another day, as a publication's orphan commit or any commit after
# the image was built: git dates its inputs at that commit, the signed reference at the day the image was built.
MK=$T/mk; mkdir -p "$MK"; git -C "$ROOT" ls-files -z | tar c -C "$ROOT" --null -T - | tar x -C "$MK"
mkci() { GIT_COMMITTER_DATE="@$2" git -C "$MK" -c user.name=x0ne-test -c user.email=test@x0ne.invalid commit --no-gpg-sign -q --date="@$2" -m "$1" >/dev/null 2>&1; }
git init -q "$MK" && git -C "$MK" add -A -f . && mkci "a later commit" 1900000000 || echo "cvm-rebuild: the test checkout failed" >&2
mki() { make -C "$MK" -s --no-print-directory cvm-inputs "$@" 2>&1; }
SRC=$(python3 -I -c 'import json,sys; s=json.load(open(sys.argv[1]))["image"]["source"]
print("x0ne_os_inputs=%s source_date_epoch=%d x0ne_os=%s" % (s["x0ne_os_inputs"], s["source_date_epoch"], s["x0ne_os"]))' "$REL/reference.json" 2>&1)
t=rel_make_dates_a_released_image_from_its_reference
# Fails when make takes the date from git: 1900000000 and the test commit, which no reference names.
o=$(mki); rc=$?; echo "$o" > "$LOGS/$t.log"; g=$(bash "$MK/scripts/cvm-inputs.sh" "$MK" 2>&1)
if [ $rc -eq 0 ] && [ "$o" = "$SRC" ] && [[ $g == *" 1900000000 "* ]] && [[ $o != *1900000000* ]]; then record $t pass "${SRC#* }"
else record $t fail "rc=$rc make cvm-inputs '$(echo "$o" | tail -1 | head -c 200)', the reference '$SRC', git '$g'"; fi
t=rel_make_refuses_a_release_the_checkout_does_not_build
# The release of this version is there and the checkout builds something else: no date, never git's.
e=""
for c in "s/^CVM_SNAPSHOT=.*/CVM_SNAPSHOT=20260101T000000Z/ tests/pins-cvm.sh snapshot" "s/^CVM_ENGINE_COMMIT=.*/CVM_ENGINE_COMMIT=$(printf '5%.0s' $(seq 40))/ tests/pins-cvm.sh Engine"; do
  read -r ex f w <<<"$c"; cp -p "$MK/$f" "$T/mk.keep"; sed -i "$ex" "$MK/$f"
  o=$(mki); rc=$?; cp -p "$T/mk.keep" "$MK/$f"
  [ $rc -eq 2 ] && grep -q "$w" <<<"$o" && ! grep -q '^x0ne_os_inputs=' <<<"$o" || e+="$w: rc=$rc '$(echo "$o" | tail -1 | head -c 160)'; "
done
printf ' ' >> "$MK/releases/$V/reference.json"; o=$(mki); rc=$?; git -C "$MK" checkout -q -- "releases/$V/reference.json"
[ $rc -eq 2 ] && grep -q 'SHA256SUMS says' <<<"$o" && ! grep -q '^x0ne_os_inputs=' <<<"$o" || e+="a reference with one more byte: rc=$rc '$(echo "$o" | tail -1 | head -c 160)'; "
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi
t=rel_vars_refuses_a_pin_bash_would_read_otherwise
# vars reads one assignment in the first column; bash, which sources the same file to build, takes the last one in
# any form. A second way to set the variable is refused: vars would check a value the build does not use.
e=""; : > "$LOGS/$t.log"
for l in '  CVM_SNAPSHOT=20260101T000000Z' 'export CVM_SNAPSHOT=20260101T000000Z' 'declare -r CVM_SNAPSHOT=20260101T000000Z' 'CVM_SNAPSHOT+=0' 'read -r CVM_SNAPSHOT <<< 20260101T000000Z'; do
  cp -p "$MK/tests/pins-cvm.sh" "$T/mk.keep"; printf '%s\n' "$l" >> "$MK/tests/pins-cvm.sh"
  o=$(mki); rc=$?; cp -p "$T/mk.keep" "$MK/tests/pins-cvm.sh"; echo "$l: rc=$rc $o" >> "$LOGS/$t.log"
  [ $rc -eq 2 ] && grep -q 'CVM_SNAPSHOT is named' <<<"$o" && ! grep -q '^x0ne_os_inputs=' <<<"$o" || e+="'$l': rc=$rc '$(echo "$o" | tail -1 | head -c 100)'; "
done
if [ -z "$e" ]; then record $t pass "5 forms"; else record $t fail "$e"; fi
t=rel_vars_reads_the_pins_as_bash_does
# The name cut by a line continuation, and a second value set by tests/pins.sh, the file the build sources, after
# tests/pins-cvm.sh: no text of pins-cvm.sh names the variable twice, and bash gives the build another value.
e=""; : > "$LOGS/$t.log"
for c in 'pins-cvm.sh CVM_SNAP\\\nSHOT=20260101T000000Z' 'pins.sh CVM_SNAPSHOT=20260101T000000Z' 'pins.sh export CVM_ENGINE_COMMIT=5555555555555555555555555555555555555555' 'pins.sh exit 0'; do
  f=${c%% *}; cp -p "$MK/tests/$f" "$T/mk.keep"; printf "${c#* }\\n" >> "$MK/tests/$f"
  o=$(mki); rc=$?; cp -p "$T/mk.keep" "$MK/tests/$f"; echo "$c: rc=$rc $o" >> "$LOGS/$t.log"
  [ $rc -eq 2 ] && grep -q 'bash' <<<"$o" && ! grep -q '^x0ne_os_inputs=' <<<"$o" || e+="'$c': rc=$rc '$(echo "$o" | tail -1 | head -c 100)'; "
done
if [ -z "$e" ]; then record $t pass "4 forms"; else record $t fail "$e"; fi
t=rel_make_reads_no_date_left_in_the_environment
# A shell that kept the three variables of an earlier build: a reference that is refused still gives no date, and
# a good one gives its own values. Only the command line of this run gives a value by hand (the control).
e=""; z=$(printf '0%.0s' $(seq 40))
envmki() { X0NE_OS_INPUTS=$z CVM_SOURCE_DATE_EPOCH=1700000000 X0NE_OS_COMMIT=$z mki "$@"; }
o=$(envmki); rc=$?; echo "$o" > "$LOGS/$t.log"
[ $rc -eq 0 ] && [ "$o" = "$SRC" ] || e+="a good reference: rc=$rc '$(echo "$o" | tail -1 | head -c 160)'; "
cp -p "$MK/tests/pins-cvm.sh" "$T/mk.keep"; sed -i 's/^CVM_SNAPSHOT=.*/CVM_SNAPSHOT=20260101T000000Z/' "$MK/tests/pins-cvm.sh"
o=$(envmki); rc=$?; cp -p "$T/mk.keep" "$MK/tests/pins-cvm.sh"; echo "$o" >> "$LOGS/$t.log"
[ $rc -eq 2 ] && grep -q snapshot <<<"$o" && ! grep -q '^x0ne_os_inputs=' <<<"$o" || e+="a refused reference: rc=$rc '$(echo "$o" | tail -1 | head -c 160)'; "
o=$(mki "X0NE_OS_INPUTS=$z" CVM_SOURCE_DATE_EPOCH=1700000000 "X0NE_OS_COMMIT=$z"); rc=$?; echo "$o" >> "$LOGS/$t.log"
[ $rc -eq 0 ] && [ "$o" = "x0ne_os_inputs=$z source_date_epoch=1700000000 x0ne_os=$z" ] || e+="the command line: rc=$rc '$(echo "$o" | tail -1 | head -c 160)'; "
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi
t=rel_make_gives_the_builders_what_the_guard_checked
# make cvm and make pkg-infer-cuda with a podman that only logs, in an environment that kept every variable of another
# build and MAKEFLAGS=-e, under which the environment beats the Makefile: the containers get the date of the
# reference, the snapshot of the pins and the image names of the pins.
e=""; mkdir -p "$T/mo/cvm-debs" "$T/mb" "$T/mclone/.git"; : > "$T/mo/cvm-debs/x0ne-infer_1_amd64.deb"
printf '%s\n' '#!/bin/bash' 'echo "SDE=${SOURCE_DATE_EPOCH-none} $*" >> "${FAKE_LOG:?}"' \
  'case "$*" in *cvm.sh) echo > "$FAKE_OUT/cvm/SHA256SUMS" ;; *"infer-cuda.sh deb") echo > "$FAKE_OUT/cvm-debs/SHA256SUMS" ;; esac' > "$T/mb/podman"; chmod +x "$T/mb/podman"
env MAKEFLAGS=-e SOURCE_DATE_EPOCH=1700000000 CVM_SOURCE_DATE_EPOCH=1700000000 CVM_SNAPSHOT=20200101T000000Z CVM_VERSION=9.9.9 CVM_DATER=true \
  CVM_VARS="CVM_SOURCE_DATE_EPOCH=1700000000 X0NE_OS_INPUTS=$z X0NE_OS_COMMIT=$z" CVM_INPUTS="$z 1700000000 $z" CVM_DATED=true CVMIMG=evil/a CUDAIMG=evil/b RUSTIMG=evil/c IMG=evil/d \
  PATH="$T/mb:$PATH" FAKE_LOG="$T/mk.log" FAKE_OUT="$T/mo" make -C "$MK" -s --no-print-directory pkg-infer-cuda cvm OUT="$T/mo" KEYDIR="$T/mo/k" LOCKDIR="$T/mo/l" \
  CACHE="$T/mo/c" ENGINE_GIT="$T/mclone" ENGINE_TREE= SLICE= NICE= > "$LOGS/$t.log" 2>&1; rc=$?; cat "$T/mk.log" >> "$LOGS/$t.log"
D=${SRC#*source_date_epoch=}; D=${D%% *}; sn=$(sed -n 's/^CVM_SNAPSHOT=//p' "$MK/tests/pins-cvm.sh")
[ $rc -eq 0 ] || e+="rc=$rc $(tail -1 "$LOGS/$t.log" | head -c 120); "
[ "$(grep -c "^SDE=$D run" "$T/mk.log")" = 5 ] || e+="$(grep -c "^SDE=$D run" "$T/mk.log") of $(grep -c '^SDE=[^ ]* run' "$T/mk.log") containers dated $D, 5 expected; "
grep -q -- "--build-arg CVM_SNAPSHOT=$sn " "$T/mk.log" || e+="the builder image takes another snapshot: $(grep -o 'CVM_SNAPSHOT=[^ ]*' "$T/mk.log" | head -1); "
grep -q evil "$T/mk.log" && e+="an image name of the environment: $(grep -o 'evil/.' "$T/mk.log" | sort -u | tr '\n' ' '); "
if [ -z "$e" ]; then record $t pass "5 containers"; else record $t fail "${e:0:500}"; fi
# make with a podman that only logs its calls, and leaves an empty package where the package step leaves one.
RB=$T/rb; RO=$T/rbo; mkdir -p "$RB" "$T/rbb" "$T/rbclone/.git" "$RO/cvm-debs"
git -C "$ROOT" ls-files -z | tar c -C "$ROOT" --null -T - | tar x -C "$RB"
printf '%s\n' '#!/bin/bash' 'echo "$*" >> "$RB_LOG"; sleep 0.1' 'case "$*" in' \
  '  *"cvm.sh") echo sums > "$RO/cvm/SHA256SUMS" ;;' \
  '  *"pkg-infer-cuda.sh deb") : > "$RO/cvm-debs/x0ne-infer_1_amd64.deb"; echo sums > "$RO/cvm-debs/SHA256SUMS" ;;' 'esac' > "$T/rbb/podman"; chmod +x "$T/rbb/podman"
rbm() { # rbm [VAR=value...] -- <make arguments>
  local v=(); while [ "$1" != -- ]; do v+=("$1"); shift; done; shift; : > "$T/rb.log"
  env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL PATH="$T/rbb:$PATH" RO="$RO" RB_LOG="$T/rb.log" "${v[@]}" \
    make -C "$RB" --no-print-directory OUT="$RO" KEYDIR="$RO/k" LOCKDIR="$RO/l" ENGINE_GIT="$T/rbclone" ENGINE_TREE= SLICE= NICE= "$@" 2>&1; }
t=rel_make_j_builds_the_package_before_the_image
# make -j, or a MAKEFLAGS that holds it, started both at once: the image took the package an earlier build had left.
e=""; for j in "-j8" "MAKEFLAGS=-j8"; do : > "$RO/cvm-debs/x0ne-infer_0_amd64.deb"
  if [ "$j" = -j8 ]; then rbm -- -j8 pkg-infer-cuda cvm; else rbm "$j" -- pkg-infer-cuda cvm; fi > "$LOGS/$t.log" 2>&1; rc=$?; cat "$T/rb.log" >> "$LOGS/$t.log"
  o=$(grep -oE 'pkg-infer-cuda.sh deb$|Containerfile.cvm |scripts/cvm.sh$' "$T/rb.log" | tr -d '\n')
  [ $rc -eq 0 ] && [ "$o" = "pkg-infer-cuda.sh debContainerfile.cvm scripts/cvm.sh" ] || e+="$j: rc=$rc '$o'; "; done
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi
t=rel_make_takes_no_cache_from_the_environment
# The crates and the compiler's target of another build are read by this one: only the command line may name them.
e=""; o=$(rbm CACHE=/elsewhere -- -n pkg-infer-cuda); grep -q " CACHE=$RO/cache " <<<"$o" && ! grep -q /elsewhere <<<"$o" || e+="environment: '$(grep -o 'CACHE=[^ ]*' <<<"$o" | head -1)'; "
o=$(rbm CACHE=/elsewhere MAKEFLAGS=-e -- -n pkg-infer-cuda); ! grep -q /elsewhere <<<"$o" || e+="environment under make -e; "
o=$(rbm -- -n pkg-infer-cuda CACHE=/given); grep -q ' CACHE=/given ' <<<"$o" || e+="the command line: '$(grep -o 'CACHE=[^ ]*' <<<"$o" | head -1)'; "
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi
t=rel_suite_says_that_it_needs_a_clone
o=$(OUT="$T/noclone" GIT_CEILING_DIRECTORIES="$T" bash "$RB/tests/cvm-rebuild-tests.sh" 2>&1); rc=$?
if [ $rc -eq 2 ] && grep -q 'is not a git clone of this repository' <<<"$o" && ! grep -q FAIL <<<"$o"; then record $t pass; else record $t fail "rc=$rc $(tail -1 <<<"$o" | head -c 200)"; fi
t=rel_make_dates_an_image_without_release_from_git
# The control: the next version has no release yet, its date is the last commit of its inputs.
sed -i 's/^ImageVersion=.*/ImageVersion=9.9.9/' "$MK/cvm/mkosi.conf"; git -C "$MK" add cvm/mkosi.conf; mkci "the next image" 1900086400
h=$(git -C "$MK" rev-parse HEAD 2>/dev/null); o=$(mki); rc=$?; echo "$o" > "$LOGS/$t.log"
if [ $rc -eq 0 ] && [ "$o" = "x0ne_os_inputs=$h source_date_epoch=1900086400 x0ne_os=$h" ]; then record $t pass
else record $t fail "rc=$rc '$(echo "$o" | tail -1 | head -c 200)', want commit $h and 1900086400"; fi

t=rel_reference_rtmr0_is_the_boot_the_recipe_replays
# The signed reference of the release lists the RTMR0 events of each boot scripts/cvm.sh hands the generator.
# python3 -B: the module is imported from cvm/, an input of the image, where no bytecode file may be left.
o=$(python3 -I -B - "$ROOT" "$REL/reference.json" <<'EOF' 2>&1
import importlib.util, json, re, sys
root, ref = sys.argv[1:3]
spec = importlib.util.spec_from_file_location("p", root + "/cvm/predict_measurements.py")
p = importlib.util.module_from_spec(spec); spec.loader.exec_module(p)
boots = re.findall(r"--rtmr0-boot (\S+) /src/(\S+) /src/(\S+)", open(root + "/scripts/cvm.sh").read())
assert boots, "scripts/cvm.sh gives no boot"
cfv = re.search(r"^GCE_FIRMWARE_CFV_SHA384=([0-9a-f]{96})$", open(root + "/tests/pins-cvm.sh").read(), re.M).group(1)
pinned = json.load(open(ref))["rtmr0"]
assert pinned["policy"] == "gce-endorsed" and set(pinned["events_sha384"]) == {b[0] for b in boots}, list(pinned["events_sha384"])
for machine, ccel, _ in boots:
    mine = ["firmware:cfv" if d == cfv and t == 0x8000000A else d
            for mr, t, d, _ in p.parse_ccel(open(root + "/" + ccel, "rb").read()) if mr == 1 and d and t != 3]
    assert pinned["events_sha384"][machine] == mine, (ccel, len(mine))
print("ok", len(boots), "boots,", len(mine), "events")
EOF
)
if echo "$o" | grep -q '^ok '; then record $t pass "$(echo "$o" | tail -1)"; else record $t fail "$(echo "$o" | tail -1 | head -c 250)"; fi

# A rebuild's output directory as make cvm leaves it, the two large files absent as in an uploaded artifact.
build() { rm -rf "$T/$1"; mkdir -p "$T/$1"; cp "$REL/SHA256SUMS" "$REL/reference.json" "$REL/measurements-predicted.json" "$REL/x0ne-cvm-$V.manifest.json" "$T/$1/"
  cp "$REL/x0ne-infer.SHA256SUMS" "$T/$1/x0ne-infer.SHA256SUMS"; }
# seal <directory>: what make writes beside the sums when both builds end, which compare asks for.
seal() { man begin "$ROOT" "$T/$1" && man end "$ROOT" "$T/$1/SHA256SUMS" && man end "$ROOT" "$T/$1/x0ne-infer.SHA256SUMS"; }
t=rel_compare_sums_takes_the_release_sums
# compare-sums, for a job that holds the sums and no artefact: it says which files it did not read, and never
# "the rebuild is the release".
build same; o=$(man compare-sums "$ROOT" "$V" "$T/same" "$T/same/x0ne-infer.SHA256SUMS" 2>&1); rc=$?; echo "$o" > "$LOGS/$t.log"
if [ $rc -eq 0 ] && echo "$o" | grep -q 'byte for byte the signed reference' && [ "$(echo "$o" | grep -c ': same')" = 6 ] && ! echo "$o" | grep -q DIFFERENT \
  && [ "$(echo "$o" | grep -c 'the file is not here')" = 3 ] && echo "$o" | tail -1 | grep -q '^compare-sums: the sums of the rebuild are those of the release' \
  && ! echo "$o" | grep -q 'the rebuild is the release'; then record $t pass
else record $t fail "rc=$rc $(echo "$o" | tail -2 | tr '\n' ' ' | head -c 250)"; fi

t=rel_compare_refuses_an_output_without_its_files
# compare reads every artefact (2026-12-22: a directory holding the release's SHA256SUMS and reference.json alone
# ended on "the rebuild is the release"). The three small files are here and are read; the image archive, the UKI
# and the package are not: three differences, exit 1.
build nofiles; seal nofiles; o=$(man compare "$ROOT" "$V" "$T/nofiles" "$T/nofiles/x0ne-infer.SHA256SUMS" 2>&1); rc=$?; echo "$o" > "$LOGS/$t.log"
if [ $rc -eq 1 ] && [ "$(echo "$o" | grep -c ': same$')" = 3 ] && [ "$(echo "$o" | grep -c ': DIFFERENT (the file is not here')" = 3 ] \
  && echo "$o" | grep -q "x0ne-cvm-$V.tar.gz: DIFFERENT (the file is not here" && echo "$o" | tail -1 | grep -q '^compare: 3 difference(s)'; then record $t pass
else record $t fail "rc=$rc $(echo "$o" | tail -2 | tr '\n' ' ' | head -c 250)"; fi

t=rel_compare_reads_the_package_and_refuses_a_sum_listed_twice
# The package beside its SHA256SUMS is read, not only its line; a rebuild's list that names a file twice is refused.
e=""
build deb; echo "not the package" > "$T/deb/$(cut -d' ' -f3 "$REL/x0ne-infer.SHA256SUMS")"
seal deb; o=$(man compare "$ROOT" "$V" "$T/deb" "$T/deb/x0ne-infer.SHA256SUMS" 2>&1); rc=$?; echo "$o" > "$LOGS/$t-deb.log"
[ $rc -eq 1 ] && echo "$o" | grep -q "$(cut -d' ' -f3 "$REL/x0ne-infer.SHA256SUMS"): DIFFERENT (the file is " || e+="package: rc=$rc $(echo "$o" | tail -1 | head -c 120); "
for m in compare compare-sums; do
  build twice; cp "$T/twice/SHA256SUMS" "$T/twice/s"; flip "$T/twice/s" "x0ne-cvm-$V.efi"
  { grep "  x0ne-cvm-$V.efi\$" "$T/twice/s"; cat "$T/twice/SHA256SUMS"; } > "$T/twice/s2" && mv "$T/twice/s2" "$T/twice/SHA256SUMS" && rm "$T/twice/s"
  seal twice; o=$(man $m "$ROOT" "$V" "$T/twice" "$T/twice/x0ne-infer.SHA256SUMS" 2>&1); rc=$?; echo "$o" > "$LOGS/$t-twice-$m.log"
  [ $rc -eq 1 ] && echo "$o" | grep -q 'DIFFERENT SHA256SUMS of the rebuild: .*listed more than once' || e+="$m twice: rc=$rc $(echo "$o" | tail -1 | head -c 120); "
done
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi

t=rel_compare_needs_the_sums_of_the_package
# Without the package's SHA256SUMS the package was not looked at, and the verdict was the same.
e=""; build nopkg
for m in compare compare-sums; do o=$(man $m "$ROOT" "$V" "$T/nopkg" 2>&1); rc=$?; echo "$o" > "$LOGS/$t-$m.log"
  [ $rc -eq 2 ] && ! echo "$o" | grep -q '^compare.*: the ' || e+="$m: rc=$rc $(echo "$o" | tail -1 | head -c 120); "; done
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi

t=rel_compare_gives_no_verdict_on_what_it_cannot_read
# Exit 1 is a difference between two files that were read. A file closed to this user, or bytes that are not text where
# the sums are, ended on a Python traceback and exit 1 (2026-12-22). Root reads a closed file: that case is then left out.
e=""
build closed; seal closed; chmod 000 "$T/closed/measurements-predicted.json"
[ -r "$T/closed/measurements-predicted.json" ] || { o=$(man compare "$ROOT" "$V" "$T/closed" "$T/closed/x0ne-infer.SHA256SUMS" 2>&1); rc=$?; echo "$o" > "$LOGS/$t-closed.log"
  [ $rc -eq 2 ] && ! grep -q Traceback <<<"$o" || e+="closed file: rc=$rc $(echo "$o" | tail -1 | head -c 120); "; }
build bytes; seal bytes; printf '\377\376\n' > "$T/bytes/BUILT-FROM"
o=$(man compare "$ROOT" "$V" "$T/bytes" "$T/bytes/x0ne-infer.SHA256SUMS" 2>&1); rc=$?; echo "$o" > "$LOGS/$t-bytes.log"
[ $rc -eq 2 ] && ! grep -q Traceback <<<"$o" || e+="not text: rc=$rc $(echo "$o" | tail -1 | head -c 120); "
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi

t=rel_an_artefact_out_of_sight_is_no_verdict
# A link that leads where this user cannot look is not an absent file: no verdict, compare-sums included.
e=""; build veiled; seal veiled; build shut; mkdir "$T/veil"; mv "$T/veiled/measurements-predicted.json" "$T/veil/"
ln -s "$T/veil/measurements-predicted.json" "$T/veiled/measurements-predicted.json"; chmod 000 "$T/veil" "$T/shut/SHA256SUMS"; : > "$LOGS/$t.log"
if [ -r "$T/shut/SHA256SUMS" ]; then skip $t "root reads a closed file"; else
for c in "compare veiled" "compare-sums veiled" "compare-sums shut"; do read -r m d <<<"$c"
  o=$(man "$m" "$ROOT" "$V" "$T/$d" "$T/$d/x0ne-infer.SHA256SUMS" 2>&1); rc=$?; echo "$c: rc=$rc $o" >> "$LOGS/$t.log"
  [ $rc -eq 2 ] && grep -q 'Permission denied' <<<"$o" || e+="$c: rc=$rc $(tail -1 <<<"$o" | head -c 120); "; done
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi; fi
chmod 755 "$T/veil"

t=rel_compare_reads_the_package_where_the_path_leads
# <link>/../deb is beside the link's target for the system, and beside the link once the path is tidied as text: compare
# read the sums of one directory, BUILT-FROM and the package of another.
mkdir -p "$T/la/deb" "$T/lb/deb"; build lb/cvm; ln -s "$T/lb/cvm" "$T/la/cvm"
for d in la lb; do cp "$REL/x0ne-infer.SHA256SUMS" "$T/$d/deb/"; done
man begin "$ROOT" "$T/lb/cvm" && man end "$ROOT" "$T/lb/cvm/SHA256SUMS" && man begin "$ROOT" "$T/la/deb" && man end "$ROOT" "$T/la/deb/x0ne-infer.SHA256SUMS"
o=$(man compare "$ROOT" "$V" "$T/la/cvm" "$T/la/cvm/../deb/x0ne-infer.SHA256SUMS" 2>&1); rc=$?; echo "$o" > "$LOGS/$t.log"
if [ $rc -eq 2 ] && grep -q 'no build that ended wrote these sums' <<<"$o"; then record $t pass; else record $t fail "rc=$rc $(tail -1 <<<"$o" | head -c 150)"; fi

t=rel_compare_gives_no_verdict_when_a_make_starts_meanwhile
# A make takes BUILT-FROM away before anything else. Started while compare reads the artefacts, it must leave it without
# a verdict: here the file goes as soon as the predicted measurements are read.
build race; seal race
cat > "$T/race.py" <<'PY'
import importlib.util, os, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("m", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
root, version, out = sys.argv[2:5]
real = m.sha256


def sha256(path):
    s = real(path)
    if path == os.path.join(out, "measurements-predicted.json"):
        os.unlink(os.path.join(out, "BUILT-FROM"))
    return s


m.sha256 = sha256
sys.exit(m.main(["compare", root, version, out, os.path.join(out, "x0ne-infer.SHA256SUMS")]))
PY
o=$(python3 -I "$T/race.py" "$MAN" "$ROOT" "$V" "$T/race" 2>&1); rc=$?; echo "$o" > "$LOGS/$t.log"
if [ $rc -eq 2 ] && [ ! -e "$T/race/BUILT-FROM" ] && ! grep -q '^compare: ' <<<"$o"; then record $t pass; else record $t fail "rc=$rc $(tail -1 <<<"$o" | head -c 150)"; fi

# A release of small files and a whole output of it, in a copy of the tree: the one case here where every artefact is
# read and compare has nothing to say against any.
WH=$T/wh; cp -r "$RB" "$WH"; WD=$(cut -d' ' -f3 "$REL/x0ne-infer.SHA256SUMS"); mkdir -p "$T/whole/cvm" "$T/whole/deb"
( cd "$T/whole/cvm" && echo "an image archive" > "x0ne-cvm-$V.tar.gz" && echo "a kernel image" > "x0ne-cvm-$V.efi" && cp "$REL/x0ne-cvm-$V.manifest.json" "$REL/measurements-predicted.json" . \
  && sed "s/$(sed -n "s/  x0ne-cvm-$V.tar.gz\$//p" "$REL/SHA256SUMS")/$(sha256sum < "x0ne-cvm-$V.tar.gz" | cut -c1-64)/" "$REL/reference.json" > reference.json \
  && sha256sum "x0ne-cvm-$V.tar.gz" "x0ne-cvm-$V.efi" "x0ne-cvm-$V.manifest.json" reference.json measurements-predicted.json > SHA256SUMS && cp SHA256SUMS reference.json "$WH/releases/$V/" )
( cd "$T/whole/deb" && echo "a package" > "$WD" && sha256sum "$WD" > SHA256SUMS && cp SHA256SUMS "$WH/releases/$V/x0ne-infer.SHA256SUMS" )
for d in cvm deb; do man begin "$WH" "$T/whole/$d" && man end "$WH" "$T/whole/$d/SHA256SUMS"; done
# whole <case>: a fresh copy of that output in $T/w-<case>.  whc <case> <code> <words of the answer>: compare on it.
whole() { rm -rf "$T/w-$1"; cp -r "$T/whole" "$T/w-$1"; }
whc() { local o rc; o=$(man compare "$WH" "$V" "$T/w-$1/cvm" "$T/w-$1/deb/SHA256SUMS" 2>&1); rc=$?; { echo "== $1: rc=$rc"; echo "$o"; } >> "$LOGS/$t.log"
  [ $rc -eq "$2" ] && grep -qF -- "$3" <<<"$o" && { [ "$2" = 0 ] || ! grep -q '^compare: the rebuild is the release' <<<"$o"; } || e+="$1: rc=$rc $(tail -1 <<<"$o" | head -c 130); "; }
OK="compare: the rebuild is the release (x0ne-cvm $V)"
t=rel_compare_passes_a_whole_rebuild_and_no_altered_one
# Each case is seen by one line of compare and by no other: without that line it ends on "the rebuild is the release".
e=""; : > "$LOGS/$t.log"; whole asis; whc asis 0 "$OK"
whole archive; printf x >> "$T/w-archive/cvm/x0ne-cvm-$V.tar.gz"; whc archive 1 "x0ne-cvm-$V.tar.gz: DIFFERENT (the file is "
for f in cvm/mkosi.conf Makefile; do n=${f##*/}; cp -p "$WH/$f" "$T/wh.keep"; echo '# changed since' >> "$WH/$f"; whole "$n"; whc "$n" 2 "built from other files than this checkout holds now"; cp -p "$T/wh.keep" "$WH/$f"; done
whole again; whc again 0 "$OK"
if [ -z "$e" ]; then record $t pass "3 altered, 2 whole"; else record $t fail "${e:0:600}"; fi

t=rel_compare_gives_no_verdict_after_a_make_that_failed
# An earlier make ended and left the release's files; the next one stops at its first container (a podman that fails).
# compare read the files of the earlier one and ended on "the rebuild is the release", a changed source or pin included.
e=""; : > "$LOGS/$t.log"; mkdir -p "$T/nob"; printf '#!/bin/sh\nexit 125\n' > "$T/nob/podman"; chmod +x "$T/nob/podman"
stopped() { # stopped <case> <target>...: make them over a fresh copy of the whole output, then compare what is left
  local c=$1 rc; shift; whole "$c"; ln -s deb "$T/w-$c/cvm-debs"
  env -u MAKEFLAGS -u MFLAGS -u MAKELEVEL PATH="$T/nob:$PATH" make -C "$WH" --no-print-directory "$@" OUT="$T/w-$c" KEYDIR="$T/w-$c/k" \
    LOCKDIR="$T/w-$c/l" ENGINE_GIT="$T/rbclone" ENGINE_TREE= SLICE= NICE= >> "$LOGS/$t.log" 2>&1; rc=$?
  [ $rc -ne 0 ] || e+="$c: make did not fail; "; whc "$c" 2 "no build that ended wrote these sums"; }
stopped both pkg-infer-cuda cvm; stopped image cvm
for c in "source|cvm/mkosi.extra/etc/nftables.conf|\$a # changed since" "pin|tests/pins-cvm.sh|s/^CVM_ENGINE_TREE=.*/CVM_ENGINE_TREE=$z/"; do IFS='|' read -r n f s <<<"$c"
  cp -p "$WH/$f" "$T/wh.keep"; sed -i "$s" "$WH/$f"; ! cmp -s "$WH/$f" "$T/wh.keep" || e+="$n: not changed; "; stopped "$n" pkg-infer-cuda cvm; cp -p "$T/wh.keep" "$WH/$f"; done
if [ -z "$e" ]; then record $t pass "4 cases"; else record $t fail "${e:0:600}"; fi

t=rel_compare_gives_no_verdict_when_another_build_ends_meanwhile
# Another build of the same recipe ends on another archive while compare reads, the first archive already read:
# BUILT-FROM holds again, for sums that are not the ones compare read.
e=""; : > "$LOGS/$t.log"; whole other
cat > "$T/race2.py" <<'PY'
import importlib.util, os, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("m", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
root, version, out, deb = sys.argv[2:6]
real, archive, made = m.sha256, os.path.join(out, f"x0ne-cvm-{version}.tar.gz"), []


def sha256(path):
    s = real(path)
    if path == archive and not made:
        made.append(s)
        with open(path, "w", encoding="utf-8") as f:
            f.write("another image archive\n")
        with open(os.path.join(out, "SHA256SUMS"), encoding="utf-8") as f:
            text = f.read()
        with open(os.path.join(out, "SHA256SUMS"), "w", encoding="utf-8") as f:
            f.write(text.replace(s, real(path)))
        m.cmd_begin(root, out)
        m.cmd_end(root, os.path.join(out, "SHA256SUMS"))
    return s


m.sha256 = sha256
code = m.main(["compare", root, version, out, deb])
sys.exit(code if made else 9)
PY
o=$(python3 -I "$T/race2.py" "$MAN" "$WH" "$V" "$T/w-other/cvm" "$T/w-other/deb/SHA256SUMS" 2>&1); rc=$?; echo "$o" > "$LOGS/$t.log"
[ $rc -eq 2 ] && ! grep -q '^compare: ' <<<"$o" || e+="while it reads: rc=$rc $(tail -1 <<<"$o" | head -c 150); "
whc other 1 "x0ne-cvm-$V.tar.gz: DIFFERENT (rebuilt "
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi

t=rel_compare_gives_no_verdict_on_sums_changed_after_the_build
# The build ended on another archive, or another package; the release's file and SHA256SUMS are then put in their place.
# Every byte compare reads is the release's: the sum of the sums the build ended on, in BUILT-FROM, alone tells it.
e=""; : > "$LOGS/$t.log"
for d in cvm deb; do whole "$d"; n=$WD; [ $d = deb ] || n=x0ne-cvm-$V.tar.gz
  ( cd "$T/w-$d/$d" && echo "another file" > "$n" && sed -i "s/^[0-9a-f]\{64\}  $n\$/$(sha256sum < "$n" | cut -c1-64)  $n/" SHA256SUMS )
  { man begin "$WH" "$T/w-$d/$d" && man end "$WH" "$T/w-$d/$d/SHA256SUMS"; } >> "$LOGS/$t.log" 2>&1; whc "$d" 1 DIFFERENT
  cp "$T/whole/$d/$n" "$T/whole/$d/SHA256SUMS" "$T/w-$d/$d/"; whc "$d" 2 "not the sums the last build ended on"; done
if [ -z "$e" ]; then record $t pass "archive, package"; else record $t fail "${e:0:600}"; fi

t=rel_the_recipe_is_every_file_mode_and_directory
# BUILT-FROM holds one sum for what the build reads. The image build makes a file executable for one x of any of the
# three, copies empty directories, and is dated by the release directory: each of these changes the sum.
e=""; rs() { mkdir -p "$T/rs"; if man begin "$RB" "$T/rs" > "$T/rs/err" 2>&1; then cut -d' ' -f1 "$T/rs/BUILT-FROM"; else echo refused; fi; }
was=$(rs); f=$RB/cvm/mkosi.extra/etc/nftables.conf; r=$RB/releases/$V/x0ne-cvm-$V.manifest.json; n=$RB/cvm/mkosi.extra/etc/empty
[[ $was =~ ^[0-9a-f]{64}$ ]] || e+="no sum: $(head -c 150 "$T/rs/err"); "
for c in "chmod g+x $f|chmod g-x $f|x for the group" "chmod o+x $f|chmod o-x $f|x for the others" "mkdir $n|rmdir $n|an empty directory" "mv $r $T/rs/kept|mv $T/rs/kept $r|a file of the release gone"; do
  IFS='|' read -r do undo what <<<"$c"; $do; now=$(rs); $undo; [ "$now" != "$was" ] || e+="$what: the same sum; "; done
[ "$(rs)" = "$was" ] || e+="the tree put back has another sum; "
# A link is no part of a recipe: what it leads to can change under the same link, and be out of the checkout.
cp -p "$f" "$T/rs/kept"; ln -sf "$T/rs/kept" "$f"; [ "$(rs)" = refused ] || e+="a file given as a link has a sum; "; rm "$f"; cp -p "$T/rs/kept" "$f"
ln -s "$T/rs" "$n"; [ "$(rs)" = refused ] || e+="a link to a directory has a sum; "; rm "$n"
[ "$(rs)" = "$was" ] || e+="the tree put back after the links has another sum; "
mkdir "$n"; chmod 000 "$n"; [ -r "$n" ] || [ "$(rs)" = refused ] || e+="a directory that cannot be listed gives a sum; "; chmod 755 "$n"; rmdir "$n"
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi

t=rel_compare_refuses_a_line_the_release_does_not_have
e=""
for m in compare compare-sums; do
  build more; echo "$(printf '0%.0s' $(seq 64))  another-file" >> "$T/more/SHA256SUMS"
  seal more; o=$(man $m "$ROOT" "$V" "$T/more" "$T/more/x0ne-infer.SHA256SUMS" 2>&1); rc=$?; echo "$o" > "$LOGS/$t-$m.log"
  [ $rc -eq 1 ] && echo "$o" | grep -q 'another-file: DIFFERENT (not an artefact of the release' || e+="$m: rc=$rc $(echo "$o" | tail -1 | head -c 120); "
done
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi

t=rel_compare_tells_one_digit
e=""
cmpbad() { # cmpbad <case> <words expected>: compare-sums must exit 1 and say it (compare reads the same lines first)
  local o rc; o=$(man compare-sums "$ROOT" "$V" "$T/$1" "$T/$1/x0ne-infer.SHA256SUMS" 2>&1); rc=$?; echo "$o" > "$LOGS/$t-$1.log"
  [ $rc -eq 1 ] && echo "$o" | grep -q "$2" || e+="$1: rc=$rc $(echo "$o" | tail -1 | head -c 120); "; }
build d1; flip "$T/d1/SHA256SUMS" "x0ne-cvm-$V.tar.gz"; cmpbad d1 "x0ne-cvm-$V.tar.gz: DIFFERENT (rebuilt"
build d2; flip "$T/d2/SHA256SUMS" "x0ne-cvm-$V.efi"; cmpbad d2 "x0ne-cvm-$V.efi: DIFFERENT (rebuilt"
build d3; sed -i 's/"debug": false/"debug": true/' "$T/d3/reference.json"; cmpbad d3 'reference.json: DIFFERENT (the file is'
build d4; sed -i 's/"debug": false/"debug": true/' "$T/d4/reference.json"; ( cd "$T/d4" && s=$(sha256sum < reference.json | cut -c1-64) && sed -i "s/^[0-9a-f]\{64\}  reference.json\$/$s  reference.json/" SHA256SUMS )
cmpbad d4 'DIFFERENT bytes from the signed reference'
build d5; flip "$T/d5/x0ne-infer.SHA256SUMS" "$(cut -d' ' -f3 "$REL/x0ne-infer.SHA256SUMS")"; cmpbad d5 'x0ne-infer package: DIFFERENT'
build d6; rm "$T/d6/SHA256SUMS"; cmpbad d6 'DIFFERENT SHA256SUMS of the rebuild'
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi

# ---- man: the release manifest
ARGS=(--os-repository example-org/x0ne-OS --os-commit 1111111111111111111111111111111111111111
      --engine-repository example-org/x0ne-Engine --engine-commit 2222222222222222222222222222222222222222 --engine-fixes-not-checked)
t=man_written_twice_the_same_and_checked
man write "$ROOT" "$V" --tag "cvm-v$V" "${ARGS[@]}" --out "$T/m1.json" > "$LOGS/$t.log" 2>&1; r1=$?
man write "$ROOT" "$V" --tag "cvm-v$V" "${ARGS[@]}" > "$T/m2.json" 2>> "$LOGS/$t.log"; r2=$?
o=$(man check "$ROOT" "$V" "$T/m1.json" --tag "cvm-v$V" "${ARGS[@]}" 2>&1); r3=$?
if [ "$r1 $r2 $r3" = "0 0 0" ] && [ -s "$T/m1.json" ] && cmp -s "$T/m1.json" "$T/m2.json"; then record $t pass
else record $t fail "rc $r1 $r2 $r3 $(echo "$o" | tail -1 | head -c 200)"; fi

t=man_one_digit_changed_is_refused
e=""
for key in rtmr1 rtmr2 sha256 disk_tar_sha256 mrtd; do
  python3 -I -c 'import re,sys; p,q,key=sys.argv[1:4]; t=open(p).read()
m=re.search(r"\"%s\": \"([0-9a-f]+)\"" % key, t); i=m.start(1); open(q,"w").write(t[:i] + ("0" if t[i] != "0" else "1") + t[i+1:])' "$T/m1.json" "$T/m3.json" "$key"
  o=$(man check "$ROOT" "$V" "$T/m3.json" --tag "cvm-v$V" "${ARGS[@]}" 2>&1); rc=$?
  [ $rc -eq 1 ] && echo "$o" | grep -q 'is NOT the manifest recomputed' || e+="$key: rc=$rc $(echo "$o" | tail -1 | head -c 100); "
done
o=$(man check "$ROOT" "$V" "$T/m1.json" --tag "cvm-v$V-rc.1" "${ARGS[@]}" 2>&1); rc=$?; [ $rc -eq 1 ] || e+="a production manifest checked as a candidate: rc=$rc; "
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi

t=man_environment_comes_from_the_tag
envof() { man write "$ROOT" "$V" --tag "$1" --engine-fixes-not-checked 2>/dev/null | python3 -I -c 'import json,sys; d=json.load(sys.stdin); print(d["release"]["name"], d["release"]["environment"])' 2>/dev/null; }
e=""
[ "$(envof "cvm-v$V")" = "cvm-v$V production" ] || e+="final tag: '$(envof "cvm-v$V")'; "
[ "$(envof "cvm-v$V-rc.3")" = "cvm-v$V-rc.3 candidate" ] || e+="candidate tag: '$(envof "cvm-v$V-rc.3")'; "
[ "$(envof rehearsal)" = "rehearsal rehearsal" ] || e+="no tag: '$(envof rehearsal)'; "
for bad in cvm-v9.9.9 "cvm-v$V-rc" "cvm-v$V.1" "cvm-v$V-rc.1x"; do
  man write "$ROOT" "$V" --tag "$bad" --engine-fixes-not-checked > /dev/null 2>&1; rc=$?; [ $rc -eq 2 ] || e+="tag $bad: rc=$rc; "
done
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi

t=man_names_the_reference_and_carries_the_registers
o=$(python3 -I - "$T/m1.json" "$REL" "$ROOT" "$V" <<'EOF' 2>&1
import hashlib, json, re, sys
m = json.load(open(sys.argv[1])); rel, root, v = sys.argv[2:5]
meas = json.load(open(rel + "/measurements-predicted.json"))["registers"]
ref = json.load(open(rel + "/reference.json"))
pins = open(root + "/tests/pins-cvm.sh").read()
assert m["schema"] == "x0ne.co/cvm-release/v1" and m["release"] == {"name": "cvm-v" + v, "environment": "production"}
assert m["reference"]["sha256"] == hashlib.sha256(open(rel + "/reference.json", "rb").read()).hexdigest()
assert m["rtmr1"] == meas["rtmr1"] == m["tdx_measurement"]["rtmr1"] and re.fullmatch("[0-9a-f]{96}", m["rtmr1"])
assert m["rtmr2"] == meas["rtmr2"] == m["tdx_measurement"]["rtmr2"] and re.fullmatch("[0-9a-f]{96}", m["rtmr2"])
assert m["mrtd_policy"] == ref["mrtd"] and m["rtmr3"] == ref["rtmr3"] and m["td_attributes"] == ref["td_attributes"]
assert m["mrtd"] == json.load(open(rel + "/hardware-run.json"))["mrtd"] and re.fullmatch("[0-9a-f]{96}", m["mrtd"])
assert m["image"]["disk_tar_sha256"] == ref["image"]["disk_tar_sha256"] and m["image"]["version"] == v
s = m["source"]
assert s["x0ne_os"]["built_as"] == ref["image"]["source"]["x0ne_os"] and s["engine"]["built_as"] == ref["image"]["source"]["engine"]
assert s["x0ne_os"]["commit"] == "1" * 40 and s["engine"]["commit"] == "2" * 40
assert s["engine"]["published_tree"] == re.search(r"^CVM_ENGINE_TREE=([0-9a-f]{40})$", pins, re.M).group(1)
assert s["engine"]["signed_image_built_from_tree"] == re.search(r"^CVM_ENGINE_TREE_BUILT=([0-9a-f]{40})$", pins, re.M).group(1)
assert "tree" not in s["engine"]
pk = s["nvidia"]["packages_sha256"]
assert len(pk) == 13 and all(re.fullmatch("[0-9a-f]{64}", x) and (f + " " + x) in pins for f, x in pk.items()), len(pk)
assert len(s["build_images"]) == 3 and all(re.fullmatch("sha256:[0-9a-f]{64}", x) for x in s["build_images"].values())
assert list(m)[:2] == ["schema", "release"] and "rtmr1" in m and "rtmr2" in m
print("ok", len(pk), "NVIDIA packages,", len(s["build_images"]), "base images")
EOF
)
if echo "$o" | grep -q '^ok '; then record $t pass "$(echo "$o" | tail -1)"; else record $t fail "$(echo "$o" | tail -1 | head -c 250)"; fi

t=man_says_whether_the_engine_fixes_were_checked
# One of the two is asked for, and the manifest carries the answer. The report is the line scripts/required-fixes.sh
# pins writes (FIXES_REPORT): of other pins, of another list of fixes, or malformed, it is refused.
e=""; pinof() { sed -n "s/^$1=//p" "$ROOT/tests/pins-cvm.sh"; }; EC=$(pinof CVM_ENGINE_COMMIT); ET=$(pinof CVM_ENGINE_TREE_BUILT)
said() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["source"]["engine"]["required_fixes_in_signed_image_tree"])' "$1" 2>&1 | tail -1; }
wr() { man write "$ROOT" "$V" --tag rehearsal --out "$T/fx.json" "$@" > "$T/fx.log" 2>&1; }
wr; rc=$?; [ $rc -eq 2 ] || e+="neither option: rc=$rc; "
wr --engine-fixes-not-checked; rc=$?; [ $rc -eq 0 ] && [ "$(said "$T/fx.json")" = "not checked" ] && grep -q 'ENGINE FIXES NOT CHECKED' "$T/fx.log" || e+="not checked: rc=$rc '$(said "$T/fx.json")'; "
LS=$(bash -c '. "$1/tests/pins.sh"; printf %s "$REQUIRED_FIXES"' _ "$ROOT" | sha256sum | cut -c1-64)
echo "engine-fixes checked $EC $ET $LS" > "$T/rep"; wr --engine-fixes "$T/rep"; rc=$?; [ $rc -eq 0 ] && [ "$(said "$T/fx.json")" = checked ] || e+="checked: rc=$rc '$(said "$T/fx.json")'; "
echo "engine-fixes not-checked $EC $ET $LS" > "$T/rep"; wr --engine-fixes "$T/rep"; rc=$?; [ $rc -eq 0 ] && [ "$(said "$T/fx.json")" = "not checked" ] || e+="a report that says not checked: rc=$rc '$(said "$T/fx.json")'; "
for l in "engine-fixes checked $EC $(printf '5%.0s' $(seq 40)) $LS" "engine-fixes checked $ET $ET $LS" "engine-fixes $EC $ET $LS" \
  "engine-fixes checked $EC $ET" "engine-fixes checked $EC $ET $(printf '5%.0s' $(seq 64))" ""; do
  echo "$l" > "$T/rep"; wr --engine-fixes "$T/rep"; rc=$?; [ $rc -eq 2 ] || e+="'${l:0:40}': rc=$rc; "; done
# A fix added to the list further down the file, as bash allows: the report of the shorter list says nothing of it.
mini fx; echo "engine-fixes checked $EC $ET $LS" > "$T/rep"; fxw() { man write "$T/fx" "$V" --tag rehearsal --engine-fixes "$T/rep" > "$T/fx.log" 2>&1; }
fxw; rc=$?; [ $rc -eq 0 ] || e+="the copy as it is: rc=$rc $(tail -1 "$T/fx.log" | head -c 100); "
printf 'REQUIRED_FIXES+="\nengine %s one more fix\n"\n' "$(printf '7%.0s' $(seq 40))" >> "$T/fx/tests/pins.sh"; fxw; rc=$?; [ $rc -eq 2 ] || e+="a fix added by +=: rc=$rc; "
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi

t=man_reads_no_key_and_writes_only_its_output
# The scripts of the public rebuild name no key directory and no signing tool.
o=$(grep -nE 'KEYDIR|/key\b|gpg|sqv|\.test-key|private' "$MAN" "$ROOT/tests/cvm-workflow-check.py" | head -3)
if [ -z "$o" ]; then record $t pass; else record $t fail "$(echo "$o" | head -c 200)"; fi

# ---- wf: the workflows
WF=$ROOT/.github/workflows
wfc() { python3 -I "$ROOT/tests/cvm-workflow-check.py" "$1" 2>&1; }
# ---- doc: the page of third-party binaries is the pins
t=doc_third_party_rows_are_the_pins
o=$(python3 -I "$ROOT/tests/third-party-check.py" "$ROOT" 2>&1); rc=$?; echo "$o" > "$LOGS/$t.log"
if [ $rc -eq 0 ] && [[ $o =~ ^ok\ [0-9]+$ ]] && [ "${o#ok }" -ge 20 ]; then record $t pass "${o#ok } packages"; else record $t fail "rc=$rc $(echo "$o" | tail -1 | head -c 300)"; fi
t=doc_nvidia_packages_put_in_the_cache_are_the_ones_used
# A rebuild without NVIDIA's repository: the README names the one directory scripts/cvm.sh reads (2026-12-22: the
# packages copied to OUT/cache/nvidia were not read, and all were downloaded again). fetch(), taken from
# scripts/cvm.sh as it is, with a curl that only writes down its call: a file of the pinned sum in that directory
# is used without a download; the same file one directory up is not read; other bytes under a pinned name are
# removed and a download is asked for.
e=""
f=$(sed -n '/^fetch() {$/,/^}$/p' "$ROOT/scripts/cvm.sh")
grep -qxF 'OUTD=/out/cvm; WORK=$OUTD/work; CACHE=$OUTD/cache' "$ROOT/scripts/cvm.sh" || e+="scripts/cvm.sh: CACHE is no longer /out/cvm/cache; "
grep -qF -- '-v $(OUT):/out:Z $(CVMIMG) bash /src/scripts/cvm.sh' "$ROOT/Makefile" || e+="make cvm does not mount OUT at /out; "
n=$(bash -c '. "$1/tests/pins.sh"; printf "%s" "$NVIDIA_BUILD_DEBS$NVIDIA_RUNTIME_DEBS" | grep -c .' _ "$ROOT")
grep -qF '`OUT/cvm/cache/nvidia`' "$ROOT/README.md" && grep -qE "(^| )the $n packages( |$)" "$ROOT/README.md" \
  || e+="the README does not name OUT/cvm/cache/nvidia and its $n packages; "
if [ -z "$f" ]; then e+="no fetch() in scripts/cvm.sh; "
else
  mkdir -p "$T/nv/cvm/cache/nvidia" "$T/nv/cache/nvidia" "$T/nv/bin"
  printf '#!/bin/sh\necho called >> "$CURL_LOG"\nexit 22\n' > "$T/nv/bin/curl"; chmod 755 "$T/nv/bin/curl"
  nv() { # <file name> <sum>: fetch of scripts/cvm.sh on the cache of $T/nv; prints "rc=<code> curl=<calls>"
    : > "$T/nv/curl.log"
    ( set -euo pipefail; export CURL_LOG=$T/nv/curl.log PATH=$T/nv/bin:$PATH; CACHE=$T/nv/cvm/cache; NVIDIA_REPO=http://nvidia.invalid
      eval "$f"; fetch "$1" "$2" ) > "$LOGS/$t.$1.log" 2>&1
    echo "rc=$? curl=$(wc -l < "$T/nv/curl.log")"; }
  echo "a package" > "$T/nv/cvm/cache/nvidia/a.deb"; sum=$(sha256sum < "$T/nv/cvm/cache/nvidia/a.deb" | cut -d' ' -f1)
  r=$(nv a.deb "$sum"); [ "$r" = "rc=0 curl=0" ] && [ "$(cat "$T/nv/cvm/cache/nvidia/a.deb")" = "a package" ] || e+="a file of the pinned sum in the cache: $r; "
  echo "a package" > "$T/nv/cache/nvidia/b.deb"
  r=$(nv b.deb "$sum"); [ "$r" = "rc=22 curl=1" ] || e+="a file one directory up, a download was expected: $r; "
  echo "other bytes" > "$T/nv/cvm/cache/nvidia/c.deb"
  r=$(nv c.deb "$sum"); [ "$r" = "rc=22 curl=1" ] && [ ! -e "$T/nv/cvm/cache/nvidia/c.deb" ] || e+="other bytes under a pinned name, their removal and a download were expected: $r; "
fi
if [ -z "$e" ]; then record $t pass "$n packages, OUT/cvm/cache/nvidia"; else record $t fail "${e:0:500}"; fi
t=img_takes_the_pinned_packages_and_this_commits_x0ne_infer
# scripts/cvm.sh as it is, but for its absolute paths, with a mkosi that lists the packages it is given and stops there.
# An NVIDIA file of the cache that no pin names stays out; x0ne-infer is one package, of CVM_ENGINE_COMMIT, with the
# sum its build wrote.
e=""; B=$T/img; mkdir -p "$B/src/tests" "$B/src/scripts" "$B/bin" "$B/out/cvm/cache/nvidia"; cp -r "$ROOT/cvm" "$B/src/"
sed "s# /src/# $B/src/#g; s#/out#$B/out#g; s#/debs#$B/debs#g" "$ROOT/scripts/cvm.sh" > "$B/src/scripts/cvm.sh"; cp "$ROOT/scripts/cvm-packages.sh" "$B/src/scripts/"
for f in a b c; do echo "$f" > "$B/out/cvm/cache/nvidia/$f.deb"; done; c5=$(printf '5%.0s' $(seq 40)); nvs() { sha256sum < "$B/out/cvm/cache/nvidia/$1.deb" | cut -c1-64; }
printf 'CVM_ENGINE_COMMIT=%s\nCVM_SNAPSHOT=20260101T000000Z\nNVIDIA_REPO=http://nvidia.invalid\nNVIDIA_BUILD_DEBS="\na.deb %s\n"\nNVIDIA_RUNTIME_DEBS="\nb.deb %s\n"\n' \
  "$c5" "$(nvs a)" "$(nvs b)" > "$B/src/tests/pins.sh"
printf '%s\n' '#!/bin/bash' '[ "$1" != --version ] || { echo "mkosi 0"; exit 0; }' 'echo "given: $(ls mkosi.packages | tr "\n" " ")"; exit 9' > "$B/bin/mkosi"
printf '%s\n' '#!/bin/bash' 'case $1 in -c) echo "x ./usr/lib/x0ne-infer/libcublas.so.13" ;; -f) f=${2##*/}; f=${f#*_}; echo "${f%_*}" ;; esac' > "$B/bin/dpkg-deb"
printf '#!/bin/sh\nexit 0\n' > "$B/bin/chown"; chmod +x "$B/bin/mkosi" "$B/bin/dpkg-deb" "$B/bin/chown"; : > "$LOGS/$t.log"
im() { # im <case> <code> <words expected> <package>...: these packages and their SHA256SUMS in /debs, then scripts/cvm.sh
  local n=$1 want=$2 w=$3 o rc p; shift 3; rm -rf "$B/debs"; mkdir "$B/debs"; for p; do echo "$p" > "$B/debs/$p"; done
  ( cd "$B/debs" && sha256sum -- "$@" > SHA256SUMS ); [ "$n" != other-sum ] || echo more >> "$B/debs/$1"; [ "$n" != no-sums ] || rm "$B/debs/SHA256SUMS"
  o=$(PATH="$B/bin:$PATH" X0NE_CVM_MIN_FREE_GB=0 bash "$B/src/scripts/cvm.sh" 2>&1); rc=$?; { echo "== $n rc=$rc"; echo "$o"; } >> "$LOGS/$t.log"
  [ $rc -eq "$want" ] && grep -q -- "$w" <<<"$o" || e+="$n: rc=$rc '$(tail -1 <<<"$o" | head -c 130)'; "; }
g=x0ne-infer_1+cuda.g${c5:0:12}_amd64.deb; h=x0ne-infer_1+cuda.g$(printf '6%.0s' $(seq 12))_amd64.deb
im pinned 9 "^given: a.deb b.deb $g \$" "$g"; im other-commit 2 "not built from CVM_ENGINE_COMMIT" "$h"; im two-packages 2 "2 x0ne-infer packages" "$g" "$h"
im other-sum 2 "not the package its SHA256SUMS names" "$g"; im no-sums 2 "not the package its SHA256SUMS names" "$g"
if [ -z "$e" ]; then record $t pass "5 cases"; else record $t fail "${e:0:500}"; fi
t=img_a_boot_log_cut_near_its_end_predicts_nothing
# The prediction step of scripts/cvm.sh as it is, but for its paths, on a disk of one partition. The log's last two
# events are in no reference: cut before them it gave registers, and wrong ones. The whole log is the control: RTMR2 does
# not hang on the disk, and is the release's.
e=""; B=$T/cutlog; mkdir -p "$B/bin" "$B/src/tests" "$B/out"; cp -r "$ROOT/cvm" "$B/src/"; cp -r "$ROOT/tests/fixtures" "$B/src/tests/"; : > "$LOGS/$t.log"
f=$(sed -n '/^# The RTMR1\/RTMR2 a quote of this image/,/^( cd "\$OUTD" && sha256sum/p' "$ROOT/scripts/cvm.sh" | sed "\$d; s#/src/#$B/src/#g"); L=$B/src/tests/fixtures/cvm/ccel-gce-a3-tdx-2026-10-14.bin
printf '#!/bin/sh\necho "0.2.0~beta8+cuda.g0"\n' > "$B/bin/dpkg-deb"; chmod +x "$B/bin/dpkg-deb"; cp "$REL/reference.json" "$B/out/"
python3 -I - "$L" "$B" <<'EOF' || e+="no cut log; "
import struct, sys, zlib
log, b = open(sys.argv[1], "rb").read(), sys.argv[2]
ends, off = [], 32 + struct.unpack_from("<I", log, 28)[0]
while off + 32 <= len(log) and log[off:off + 4] != b"\xff" * 4:
    count, off = struct.unpack_from("<I", log, off + 8)[0], off + 12
    for _ in range(count):
        off += 2 + {4: 20, 11: 32, 12: 48, 13: 64}[struct.unpack_from("<H", log, off)[0]]
    off += 4 + struct.unpack_from("<I", log, off)[0]
    ends.append(off)
assert len(ends) > 30
for name, data in (("full", log), ("cut1", log[:ends[-2]]), ("cut2", log[:ends[-3]])):
    open(f"{b}/{name}", "wb").write(data)
table = bytes(range(16)) * 2 + struct.pack("<QQ", 34, 40) + bytes(80) + bytes(127 * 128)
h = bytearray(512)
h[:16] = b"EFI PART" + struct.pack("<II", 0x10000, 92)
struct.pack_into("<QIII", h, 72, 2, 128, 128, zlib.crc32(table))
struct.pack_into("<I", h, 16, zlib.crc32(bytes(h[:92])))
open(f"{b}/disk", "wb").write(bytes(512) + bytes(h) + table)
EOF
reg() { python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["registers"]["rtmr2"])' "$1" 2>&1 | tail -1; }
for c in full cut1 cut2; do cp "$B/$c" "$L"; rm -f "$B/out/measurements-predicted.json"
  o=$( (set -euo pipefail; PATH=$B/bin:$PATH OUTD=$B/out raw=$B/disk infer=x; eval "$f") 2>&1 ); rc=$?; { echo "== $c rc=$rc"; echo "$o"; } >> "$LOGS/$t.log"
  if [ $c = full ]; then [ $rc -eq 0 ] && [ "$(reg "$B/out/measurements-predicted.json")" = "$(reg "$REL/measurements-predicted.json")" ] || e+="$c: rc=$rc $(tail -1 <<<"$o" | head -c 130); "
  else [ $rc -ne 0 ] || e+="$c: rc=0, RTMR2 $(reg "$B/out/measurements-predicted.json" | head -c 16); "; fi; done
if [ -n "$f" ] && [ -z "$e" ]; then record $t pass; else record $t fail "${e:-no such step in scripts/cvm.sh}"; fi
t=bin_ptx_text_is_refused_whatever_its_spaces
# PTX takes any blank between .version and the number, and a line of its own is not asked for. A symbol version
# section (.gnu.version) is not PTX: the real x0ne-infer has two such names.
e=""; mkdir -p "$T/ptx"; : > "$LOGS/$t.log"
python3 -I - "$T/ptx" <<'EOF'
import struct, sys
cubin = b"junk\n\x7fELF\x02\x01\x01\x41\x08" + bytes(7) + struct.pack("<HHIQQQIHHHHHH", 2, 190, 1, 0, 0, 0, 0x06005a04, 64, 56, 0, 64, 0, 0)
for name, text in {"none": b"\0.gnu.version\0.gnu.version 2\n", "space": b"\n.version 8.5\n", "tab": b"\n.version\t8.5\n", "two": b"\n.version  8.5\n", "before": b"\n\t.version 8.5\n",
                   "crlf": b"\n.version 8.5\r\n", "comment": b"\n.version 8.5 // x\n", "string": b"\0.version 8.5\n.target sm_90\0"}.items():
    open(f"{sys.argv[1]}/{name}", "wb").write(cubin + text)
EOF
for c in none space tab two before crlf comment string; do o=$(PATH=/usr/bin:/bin bash "$ROOT/scripts/check-cuda-binary.sh" "$T/ptx/$c" 90 2>&1); rc=$?; echo "$c: rc=$rc $o" >> "$LOGS/$t.log"
  if [ $c = none ]; then [ $rc -eq 0 ]; else [ $rc -eq 2 ] && grep -q 'embeds 1 PTX' <<<"$o"; fi || e+="$c: rc=$rc '$(tail -1 <<<"$o" | head -c 90)'; "; done
if [ -z "$e" ]; then record $t pass "8 cases"; else record $t fail "${e:0:600}"; fi
t=bin_a_failure_of_cuobjdump_is_not_an_answer
# scripts/check-cuda-binary.sh counts the PTX files cuobjdump lists. On a binary without a fatbin the real one exits
# 255 and says so (CUDA 13.2): an answer. Any other failure is none, and was counted as no PTX.
e=""; mkdir -p "$T/cuo"; : > "$LOGS/$t.log"
cat > "$T/cuo/cuobjdump" <<'SH'
#!/bin/bash
[ "$1" != -sass ] || { printf '\tcode for sm_90a\n'; exit 0; }
case $CUO in
  none) echo "cuobjdump info    : File '$2' does not contain device code" >&2; exit 255 ;;
  broken) echo "cuobjdump fatal   : Could not open input file '$2'" >&2; exit 1 ;;
  ptx) echo "PTX file 1: x.sm_90a.ptx" ;;
esac
SH
chmod +x "$T/cuo/cuobjdump"
python3 -I -c 'import struct,sys; open(sys.argv[1],"wb").write(b"junk" + b"\x7fELF\x02\x01\x01\x41\x08" + bytes(7) + struct.pack("<HHIQQQIHHHHHH", 2, 190, 1, 0, 0, 0, 0x06005a04, 64, 56, 0, 64, 0, 0))' "$T/cuo/one"
for c in "none 0 no PTX" "broken 2 cuobjdump --list-ptx" "ptx 2 holds 1 PTX files"; do read -r k want w <<<"$c"
  o=$(PATH="$T/cuo:$PATH" CUO=$k bash "$ROOT/scripts/check-cuda-binary.sh" "$T/cuo/one" 90 2>&1); rc=$?; echo "$k: rc=$rc $o" >> "$LOGS/$t.log"
  [ $rc -eq "$want" ] && grep -q -- "$w" <<<"$o" || e+="$k: rc=$rc '$(tail -1 <<<"$o" | head -c 130)'; "; done
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi
t=doc_tells_the_two_engine_trees_apart
# The published Engine tree is not the one the signed image was built from: the README says so and names both, and
# no page calls the published one a part of the commit.
e=""; pt=$(pinof CVM_ENGINE_TREE); bt=$(pinof CVM_ENGINE_TREE_BUILT); o=$(tr -s '\n ' ' ' < "$ROOT/README.md")
if [ "$pt" != "$bt" ]; then
  for w in "${pt:0:12}" "${bt:0:12}" "names commit ${EC:0:12}, which is not public" "The image rebuilt from the published tree has the same bytes"; do
    grep -qF "$w" <<< "$o" || e+="README.md does not say: $w; "; done
fi
# The commit itself can be built from a clone that holds it: no page says that the published tree is all the build takes.
for f in README.md docs/image-release.md tests/pins-cvm.sh; do ! tr -s '\n ' ' ' < "$ROOT/$f" | grep -qE 'the only ones? the build takes' || e+="$f says that the build takes the published tree alone; "; done
grep -qF '`CVM_ENGINE_TREE_BUILT=`' "$ROOT/docs/image-release.md" || e+="docs/image-release.md does not name CVM_ENGINE_TREE_BUILT; "
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi
t=doc_says_what_the_build_leaves_unsigned
# scripts/cvm.sh takes away the signatures of an earlier build and makes none: no page may say that everything is signed.
e=""
grep -qE 'SHA256SUMS\.sig' "$ROOT/scripts/cvm.sh" && ! grep -qE 'gpg|sqv' "$ROOT/scripts/cvm.sh" || e+="scripts/cvm.sh no longer leaves the image unsigned; "
for f in README.md SECURITY.md; do
  o=$(tr -s '\n ' ' ' < "$ROOT/$f")
  ! grep -qiE 'everything is signed|every artefact a build of this tree produces is signed' <<< "$o" || e+="$f says that everything is signed; "
  grep -qF 'confidential VM image leaves its build unsigned' <<< "$o" || e+="$f does not say that the image leaves its build unsigned; "
done
# The signature of the release is in the tree: no page may say that it is not (SECURITY.md did, 2026-12-22).
for f in README.md SECURITY.md public/README.md public/SECURITY.md; do
  [ -s "$REL/reference.json.sig" ] && [ -e "$ROOT/$f" ] || continue
  ! tr -s '\n ' ' ' < "$ROOT/$f" | grep -qiE 'neither the signature nor the image is in this repository' || e+="$f says that the signature is not here; "
done
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi
t=doc_inputs_are_not_said_to_be_all_the_build_reads
# Files the build runs that cvm-inputs does not list: the page names them, and says what shows that they change nothing.
e=""; o=$(tr -s '\n ' ' ' < "$ROOT/docs/image-release.md"); in=$("$ROOT/scripts/cvm-inputs.sh" --paths)
! grep -qF 'nothing else in the tree changes a byte' <<< "$o" || e+="docs/image-release.md says that nothing else changes a byte; "
for f in Makefile containers/Containerfile.rust-build scripts/check-cuda-binary.sh scripts/check-dlopen-names.sh; do
  ! grep -qxF "$f" <<< "$in" || e+="$f is an input now; "; grep -qF "\`$f\`" <<< "$o" || e+="$f is not named; "; done
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi
t=cvm_tests_count_an_empty_signature
# tests/cvm-tests.sh skips its signature test when no .sig is there: an empty one is there, and is a bad signature.
if [ ! -e "$ROOT/tests/cvm-tests.sh" ]; then skip $t "no tests/cvm-tests.sh in this tree"; else
mkdir -p "$T/sig"; f=$(sed -n '/^SIGNED=/,/^n=0; for f in/p' "$ROOT/tests/cvm-tests.sh")
c() { CVMD=$T/sig bash -c "$f"$'\necho $n'; }
e=""; [ "$(c)" = 0 ] || e+="no signature counts as $(c); "
for i in SHA256SUMS reference.json measurements-predicted.json; do : > "$T/sig/$i.sig"; done
[ "$(c)" = 3 ] || e+="three empty signatures count as $(c); "
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi; fi
t=doc_third_party_tells_a_pin_that_moved
# The control: one digit of a pin changed in a copy, then one row taken out of the page.
mkdir -p "$T/tp/tests" "$T/tp/docs" "$T/tp/containers"; e=""
tpc() { cp "$ROOT/tests/pins-cvm.sh" "$ROOT/tests/pins-gpu.sh" "$T/tp/tests/"; cp "$ROOT/docs/third-party.md" "$T/tp/docs/"; cp "$ROOT/containers/Containerfile.cuda-build" "$T/tp/containers/"; }
tpc; sed -i -E 's/^(libcuda1_595[^ ]+ )[0-9a-f]{4}/\10000/' "$T/tp/tests/pins-cvm.sh"
o=$(python3 -I "$ROOT/tests/third-party-check.py" "$T/tp" 2>&1); rc=$?; echo "$o" > "$LOGS/$t.log"
[ $rc -eq 1 ] && grep -q 'libcuda1_595.*: 0 row(s)' <<<"$o" || e+="a pin moved: rc=$rc '$(echo "$o" | tail -1 | head -c 120)'; "
tpc; sed -i '/nvidia-driver-cuda_/d' "$T/tp/docs/third-party.md"
o=$(python3 -I "$ROOT/tests/third-party-check.py" "$T/tp" 2>&1); rc=$?; echo "$o" >> "$LOGS/$t.log"
[ $rc -eq 1 ] && grep -q 'nvidia-driver-cuda_.*: 0 row(s)' <<<"$o" || e+="a row gone: rc=$rc '$(echo "$o" | tail -1 | head -c 120)'; "
tpc; sed -i 's|This project is not affiliated with NVIDIA\.||' "$T/tp/docs/third-party.md"
o=$(python3 -I "$ROOT/tests/third-party-check.py" "$T/tp" 2>&1); rc=$?; echo "$o" >> "$LOGS/$t.log"
[ $rc -eq 1 ] && grep -q 'the sentence on NVIDIA binaries' <<<"$o" || e+="the sentence gone: rc=$rc '$(echo "$o" | tail -1 | head -c 120)'; "
tpc; sed -i '0,/^| `libcuda1` .*/s||&\n\| `libextra` \| 1.0 \| https://developer.download.nvidia.com/other/libextra_1.0_amd64.deb \| `0000` \||' "$T/tp/docs/third-party.md"
o=$(python3 -I "$ROOT/tests/third-party-check.py" "$T/tp" 2>&1); rc=$?; echo "$o" >> "$LOGS/$t.log"
[ $rc -eq 1 ] && grep -q 'libextra' <<<"$o" || e+="a row under another URL: rc=$rc '$(echo "$o" | tail -1 | head -c 120)'; "
if [ -z "$e" ]; then record $t pass; else record $t fail "$e"; fi

t=wf_rules_hold_on_the_workflows
o=$(wfc "$WF"); rc=$?; echo "$o" > "$LOGS/$t.log"
if [ $rc -eq 0 ] && [ -z "$o" ]; then record $t pass; else record $t fail "rc=$rc $(echo "$o" | head -3 | tr '\n' ' ' | head -c 300)"; fi

t=wf_each_broken_rule_is_told
e=""
brk() { # brk <case> <words expected> <shell commands run in a copy of the workflows>
  rm -rf "$T/wf"; cp -r "$WF" "$T/wf"; ( cd "$T/wf" && eval "$3" )
  local o rc; o=$(wfc "$T/wf"); rc=$?; echo "$o" > "$LOGS/$t-$1.log"
  [ $rc -eq 1 ] && echo "$o" | grep -q -- "$2" || e+="$1: rc=$rc '$(echo "$o" | head -1 | head -c 100)'; "; }
brk second-token "'id-token: write' is in cvm-release.yml other.yml" 'printf "name: other\non: push\npermissions:\n  id-token: write\njobs: {}\n" > other.yml'
brk build-token "'id-token: write' is in cvm-build.yml cvm-release.yml" 'sed -i "0,/      contents: read/s//      contents: read\n      id-token: write/" cvm-build.yml'
brk any-repository "condition lacks: format(" "sed -i \"s|format('{0}/{1}', github.server_url, github.repository) == '[^']*' && ||\" cvm-release.yml"
brk other-repository "condition lacks: format(" "sed -i \"s|\\(github.server_url, github.repository) == 'https://github.com/[a-z0-9-]*/\\)x0ne-OS'|\\1other'|\" cvm-release.yml"
brk no-variable "condition lacks: vars.CVM_SIGNING" "sed -i \"s/ && vars.CVM_SIGNING == 'on'//\" cvm-release.yml"
brk candidates-sign "condition lacks: !contains" "sed -i \"s/ && !contains(github.ref_name, '-rc.')//\" cvm-release.yml"
brk an-or "holds an 'or'" "sed -i \"s/vars.CVM_SIGNING == 'on'/(vars.CVM_SIGNING == 'on' || true)/\" cvm-release.yml"
brk no-environment "not in the cvm-release environment" 'sed -i "/^    environment: cvm-release$/d" cvm-release.yml'
brk by-hand "starts on" 'sed -i "s/^on:$/on:\n  workflow_dispatch:/" cvm-release.yml'
brk unpinned "is not an action pinned by commit" 'sed -i "0,/actions\/checkout@[0-9a-f]\{40\}/s//actions\/checkout@v7/" cvm-build.yml'
brk a-secret "cvm-build.yml reads a secret" 'sed -i "s/^      VERSION: \${{ inputs.version }}$/      VERSION: \${{ secrets.X }}/" cvm-build.yml'
brk uploads-the-image "uploads" 'sed -i "s|path: \${{ runner.temp }}/public/|path: \${{ runner.temp }}/out/|" cvm-build.yml'
brk build-signs "cvm-build.yml names 'cosign'" 'printf "      - run: cosign sign-blob x\n" >> cvm-build.yml'
brk cosign-unchecked "cosign is not checked" 'sed -i "/sha256sum -c$/d" cvm-release.yml'
brk target "starts on pull_request_target" 'printf "name: t\non: pull_request_target\njobs: {}\n" > t.yml'
brk write-elsewhere "'contents: write' is in cvm-release.yml w.yml" 'printf "name: w\non: push\npermissions:\n  contents: write\njobs: {}\n" > w.yml'
brk spaced-token "'id-token: write' is in cvm-release.yml other.yml" 'printf "name: other\non: push\npermissions:\n  id-token:  write\njobs: {}\n" > other.yml'
brk quoted-token "'attestations: write' is in cvm-release.yml other.yml" 'printf "name: other\non: push\npermissions:\n  \"attestations\" : \"write\"\njobs: {}\n" > other.yml'
brk write-all "asks for every permission" 'printf "name: a\non: push\npermissions: write-all\njobs: {}\n" > a.yml'
brk cosign-check-ignored "cosign is not checked" 'sed -i "s/sha256sum -c$/sha256sum -c || true/" cvm-release.yml'
brk cosign-check-unset "cosign is not checked" 'sed -i "s/^\( *\)\(echo \"\$COSIGN_SHA256 .*sha256sum -c\)$/\1set +e\n\1\2/" cvm-release.yml'
brk tag-not-held "verify-tag does not run scripts/cvm-verify-tag.sh" 'sed -i "/cvm-verify-tag.sh/d" cvm-release.yml'
brk packages-write "cvm-build.yml: permission line" 'sed -i "0,/      contents: read/s//      contents: read\n      packages:  write/" cvm-build.yml'
brk inline-permissions "cvm-build.yml: permission line" 'sed -i "0,/^    permissions: {}/s//    permissions: { packages: write }/" cvm-build.yml'
brk quoted-permissions "cvm-build.yml: permission line" "sed -i '0,/^    permissions: {}/s//    \"permissions\": { packages: write }/' cvm-build.yml"
brk release-permission "cvm-release.yml: permission line" 'sed -i "0,/      contents: read/s//      contents: read\n      packages : write/" cvm-release.yml'
brk build-continues "cvm-build.yml lets a step fail" 'sed -i "s/^      - name: The rebuild against the release$/&\n        continue-on-error: true/" cvm-build.yml'
brk compare-skipped "the rebuild is not compared" 'sed -i "s/^      - name: The rebuild against the release$/&\n        if: false/" cvm-build.yml'
brk compare-swallowed "the rebuild is not compared" 'sed -i "s/^\(        run: python3 .* compare \. .*\)$/\1 || true/" cvm-build.yml'
brk sums-gone "the sums are not compared" 'sed -i "s/compare-sums \. /vars . /" cvm-build.yml'
brk tag-check-skipped "verify-tag does not run" 'sed -i "0,/^      - name: Tag is annotated.*/s//&\n        if: false/" cvm-release.yml'
brk tag-not-read-again "the tag is not read again" 'sed -i "/^          bash scripts\/cvm-verify-tag.sh$/d" cvm-release.yml'
brk condition-turned "the sign job's condition is not" "sed -i \"s|format('{0}/{1}', github.server_url|!format('{0}/{1}', github.server_url|\" cvm-release.yml"
brk condition-more "the sign job's condition is not" "sed -i \"s/vars.CVM_SIGNING == 'on'/vars.CVM_SIGNING == 'on' == false/\" cvm-release.yml"
brk compare-after-false "the two builds are not compared" 'sed -i "s/^\( *\)diff -r --exclude.*$/\1false \&\&\n&/" cvm-build.yml'
brk compare-is-an-argument "the two builds are not compared" 'sed -i "s/^\( *\)diff -r --exclude.*$/\1echo \\\\\n&/" cvm-build.yml'
if [ -z "$e" ]; then record $t pass "36 broken copies"; else record $t fail "$e"; fi

t=wf_tag_is_held_to_the_name_and_the_commit_of_the_run
# scripts/cvm-verify-tag.sh with a stub gh: the tag object GitHub verified is read through the ref, after the event.
# One that carries another name, or points at another commit than the checkout, is another signed tag: refused.
e=""; mkdir -p "$T/gh"; TH=$(git -C "$MK" rev-parse HEAD); TS=$(printf '7%.0s' $(seq 40))
printf '#!/bin/sh\n[ -z "$GH_FAIL" ] || exit 1\ncase "$2" in */git/ref/tags/*) echo "$GH_REF" ;; */git/tags/*) echo "$GH_TAG" ;; *) exit 9 ;; esac\n' > "$T/gh/gh"; chmod 755 "$T/gh/gh"
vt() { # vt <case> <code> <words expected> <ref answer> <tag object answer> [gh fails]
  local o rc; o=$(cd "$MK" && PATH=$T/gh:$PATH GH_REF=$4 GH_TAG=$5 GH_FAIL=${6:-} TAG=cvm-v1.2.3 GITHUB_REPOSITORY=o/r bash "$ROOT/scripts/cvm-verify-tag.sh" 2>&1); rc=$?
  echo "$1: rc=$rc $o" >> "$LOGS/$t.log"; [ $rc -eq "$2" ] && grep -q -- "$3" <<<"$o" || e+="$1: rc=$rc '$(echo "$o" | tail -1 | head -c 120)'; "; }
: > "$LOGS/$t.log"
vt good 0 'signature: true valid' "tag $TS" "cvm-v1.2.3 commit $TH true valid"
vt other-name 1 'names cvm-v9.9.9, this run is for cvm-v1.2.3' "tag $TS" "cvm-v9.9.9 commit $TH true valid"
vt other-commit 1 "this run builds $TH" "tag $TS" "cvm-v1.2.3 commit $S true valid"
vt tag-of-a-tag 1 "this run builds $TH" "tag $TS" "cvm-v1.2.3 tag $TH true valid"
vt unsigned 1 'not signed by a verified key' "tag $TS" "cvm-v1.2.3 commit $TH false unsigned"
vt lightweight 1 'is a lightweight tag' "commit $TH" "unused"
vt gh-fails 1 '' "tag $TS" "cvm-v1.2.3 commit $TH true valid" 1
if [ -z "$e" ]; then record $t pass "7 answers"; else record $t fail "$e"; fi

t=wf_ci_runs_this_suite
# The public CI runs this suite on every push: host only, no container.
if sed -E 's/(^|[[:space:]])#.*$//' "$WF/ci.yml" | grep -qE '^\s*- run: make test-cvm-rebuild( |$)'; then record $t pass
else record $t fail ".github/workflows/ci.yml does not run make test-cvm-rebuild"; fi

summary cvm-rebuild
