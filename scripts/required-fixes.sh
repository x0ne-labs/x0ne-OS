#!/bin/bash
# REQUIRED_FIXES (tests/pins.sh): security fixes every Engine build must contain, checked with
# git merge-base --is-ancestor. Host side: bash, git, dpkg-deb, tar. Exit 2 on a missing fix, an unknown
# commit or a native package without its commit record. Run by make repo, make required-fixes, release-resign.
#   pins          ENGINE_COMMIT and CVM_ENGINE_COMMIT of PINS (default ROOT/tests/pins.sh), and CVM_ENGINE_TREE_BUILT
#                 against CVM_ENGINE_COMMIT (tree below)
# A clone of the public Engine holds neither the commits of the history before publication nor the image's Engine
# commit, whose sources are pinned by tree (CVM_ENGINE_TREE_BUILT). A fix is then checked by those of its commits the
# clone holds, one at least, and pins says that CVM_ENGINE_COMMIT and CVM_ENGINE_TREE_BUILT are not checked there, on
# their line and on the last one. Nothing else is let through: ENGINE_COMMIT, and the commit recorded in a .deb,
# must be commits of the clone. The tree read here is the one the signed image was built from, never the published one
# (CVM_ENGINE_TREE), whose files are not all files of that commit: the last line says so when the two differ.
# REQUIRE_CVM_PIN=1 (release-resign: what is signed says the pins hold the fixes)
# refuses a clone without the image's Engine commit, and one without the pinned sources (CVM_ENGINE_TREE_BUILT): fixes
# proved on a commit say nothing of other sources. ALLOW_UNCHECKED_ENGINE_SOURCES=1 goes on without those sources,
# and the output says ENGINE FIXES NOT CHECKED; an absent commit stays refused.
#   debs <dir>... the commits recorded in each native .deb (usr/share/<package>/<package>.version). A file is the
#                 package its Package field names, whatever its file name; a .deb dpkg-deb cannot read, or whose
#                 archive does not read to its end, is a problem, not a file passed over;
#                 x0ne-engine-lab ships its own, the commit of scripts/pkg-engine-lab.sh (LAB_ENGINE_COMMIT:
#                 not checked by pins, a public clone never holds it; checked here, where its .deb is)
# No Harness in the repository (0.2): a harness line is refused; x0ne-harness has no .ctl, so it is no native
# package here, and make release-manifest refuses its .deb (outside the closed list).
# An engine-client line is a fix of the binaries only the x0ne-engine package ships (x0ne-engine, x0ne-engine-cloud,
# x0ne-engine-proxy: packages/*.ctl): required of ENGINE_COMMIT and of each x0ne-engine .deb, not of
# CVM_ENGINE_COMMIT nor of the x0ne-infer and x0ne-engine-lab records, which ship none of them.
# Environment: ROOT (this repository), PINS, ENGINE_GIT (the Engine clone);
# REQUIRE_CVM_PIN=1 (pins: CVM_ENGINE_COMMIT and CVM_ENGINE_TREE_BUILT must be in the clone), ALLOW_UNCHECKED_ENGINE_SOURCES=1;
# FIXES_REPORT=<file> (pins): one line, "engine-fixes checked|not-checked <commit> <tree>", written on success only;
# scripts/cvm-release-manifest.py write puts it in the release manifest;
# REQUIRE_PACKAGES=1 (make required-fixes without DEBS): debs with no native package exits 2, it checked nothing.
set -euo pipefail
export LC_ALL=C
ROOT=${ROOT:?ROOT: the x0ne-OS repository}; PINS=${PINS:-$ROOT/tests/pins.sh}
ENGINE_REC='^x0ne-Engine [^ ,]+, commit ([0-9a-f]{40})$'
BAD=0; CHECKS=0; FIXES=(); ABSENT=0; UNCHECKED=
die() { echo "required-fixes: $*" >&2; exit 2; }
bad() { echo "required-fixes: $*" >&2; BAD=$((BAD+1)); }

declare -A GD=([engine]=${ENGINE_GIT:-})
[ -n "${GD[engine]}" ] && git -C "${GD[engine]}" -c safe.directory='*' rev-parse --git-dir >/dev/null 2>&1 \
  || die "ENGINE_GIT='${GD[engine]}': not a git clone of the engine (make passes ENGINE_GIT)"
G() { local r=$1; shift; git -C "${GD[$r]}" -c safe.directory='*' "$@"; }
known() { G "$1" cat-file -e "$2^{commit}" 2>/dev/null; }
# absent <repo> <commit>: git answers that the clone holds no such object (code 1). Any other failure (an object it
# cannot read, a broken clone: 128) is not that answer.
absent() { local rc=0; G "$1" cat-file -e "$2" 2>/dev/null || rc=$?; [ "$rc" -eq 1 ]; }

# REQUIRED_FIXES lines: "<engine|engine-client> <commit>[,<commit>...] <description>", 40-hex commits;
# several commits = the same fix on several branches (a cherry-pick), any one of them counts. An empty list is refused.
load() {
  local l n=0 r c k kind desc REQUIRED_FIXES=
  [ -f "$PINS" ] || die "PINS $PINS: not a file"
  # shellcheck disable=SC1090
  REQUIRED_FIXES=$(source "$PINS" >/dev/null 2>&1; printf '%s' "${REQUIRED_FIXES:-}")
  while IFS= read -r l; do
    n=$((n+1)); [ -n "${l//[[:space:]]/}" ] || continue
    [[ $l =~ ^(engine|engine-client)\ ([0-9a-f]{40}(,[0-9a-f]{40})*)\ +(.+)$ ]] || die "REQUIRED_FIXES line $n: not '<engine|engine-client> <40-hex commit>[,<commit>...] <description>': $l"
    kind=${BASH_REMATCH[1]}; r=${kind%-client}; desc=${BASH_REMATCH[4]}; k=
    for c in ${BASH_REMATCH[2]//,/ }; do if known "$r" "$c"; then k+=",$c"; else ABSENT=$((ABSENT+1)); fi; done
    [ -n "$k" ] || die "REQUIRED_FIXES line $n: none of its commits is a commit of the $r clone: $l"
    FIXES+=("$kind ${k#,} $desc")
  done <<< "$REQUIRED_FIXES"
  [ ${#FIXES[@]} -gt 0 ] || die "no REQUIRED_FIXES in $PINS"
  [ "$ABSENT" -eq 0 ] || echo "required-fixes: $ABSENT commit(s) of REQUIRED_FIXES are not in this clone: each fix is checked by those that are"
}

# check <label> engine <commit> [client]: every fix of the Engine is an ancestor of the commit;
# engine-client fixes too with "client" (ENGINE_COMMIT, an x0ne-engine .deb).
check() {
  local label=$1 repo=$2 c=$3 client=${4:-} f n=0 k=0 sha desc a ok
  known "$repo" "$c" || { bad "$label: $repo commit $c is unknown to the $repo clone: cannot prove its fixes"; return 0; }
  for f in "${FIXES[@]}"; do
    case ${f%% *} in "$repo") ;; engine-client) [ "$repo:$client" = engine:client ] || continue ;; *) continue ;; esac
    n=$((n+1)); sha=${f#* }; desc=${sha#* }; sha=${sha%% *}
    ok=0; for a in ${sha//,/ }; do G "$repo" merge-base --is-ancestor "$a" "$c" && { ok=1; break; }; done
    if [ $ok = 1 ]; then k=$((k+1)); else bad "$label: $repo ${c:0:12} lacks ${sha:0:12} (${desc# })"; fi
  done
  CHECKS=$((CHECKS+1))
  [ "$k" -ne "$n" ] || echo "required-fixes: $label: $repo ${c:0:12}: $k/$n required fixes"
}

# kept <tree> <commit> <files of the tree> <files of the commit>, both lists sorted lines of ls-tree -r: 1 when the
# tree leaves out a file of the commit that a required fix changed, under any commit of its line the clone holds.
kept() {
  local t=$1 c=$2 f a sha files p rc=0
  local -A in=() of=()
  while IFS= read -r p; do in[${p#*$'\t'}]=1; done <<< "$3"
  while IFS= read -r p; do of[${p#*$'\t'}]=1; done <<< "$4"
  for f in "${FIXES[@]}"; do
    [ "${f%% *}" = engine ] || continue
    sha=${f#* }; sha=${sha%% *}
    for a in ${sha//,/ }; do
      files=$(G engine diff-tree --root -r --no-commit-id --name-only "$a" 2>/dev/null) || { bad "pins CVM_ENGINE_TREE_BUILT: git does not list what the required fix ${a:0:12} changed"; rc=1; continue; }
      while IFS= read -r p; do
        [ -n "$p" ] && [ -n "${of[$p]:-}" ] && [ -z "${in[$p]:-}" ] || continue
        bad "pins CVM_ENGINE_TREE_BUILT: ${t:0:12} leaves out $p, which the required fix ${a:0:12} changed and engine ${c:0:12} holds"; rc=1
      done <<< "$files"
    done
  done
  return $rc
}

# tree <commit>: CVM_ENGINE_TREE_BUILT against the image's Engine commit, which the clone holds. The pin is that commit's
# own tree, or a part of it, what the Engine's publication keeps (image 0.2.17: 1008 files of 1194): each file of the
# pinned tree is then a file of the commit, same path, mode and bytes. A file left out may not be one that a required
# fix changed (kept below).
# A pinned tree the clone does not hold cannot be told from it: said, not checked. It comes with the branch of the
# public Engine that holds the image's sources.
tree() {
  local c=$1 t ct k a b miss
  # shellcheck disable=SC1090
  t=$(source "$PINS" >/dev/null 2>&1; printf '%s' "${CVM_ENGINE_TREE_BUILT:-}")
  [[ $t =~ ^[0-9a-f]{40}$ ]] || { bad "$PINS: CVM_ENGINE_TREE_BUILT='$t' is not a 40-hex tree id"; return 0; }
  ct=$(G engine rev-parse -q --verify "$c^{tree}" 2>/dev/null) && [[ $ct =~ ^[0-9a-f]{40}$ ]] \
    || { bad "pins CVM_ENGINE_TREE_BUILT: git does not give the tree of engine ${c:0:12}"; return 0; }
  if [ "$t" = "$ct" ]; then echo "required-fixes: pins CVM_ENGINE_TREE_BUILT: ${t:0:12} is the tree of engine ${c:0:12}"
  elif k=$(G engine cat-file -t "$t" 2>/dev/null); then
    [ "$k" = tree ] || { bad "pins CVM_ENGINE_TREE_BUILT: ${t:0:12} is not a tree of this clone but a $k"; return 0; }
    a=$(G engine ls-tree -r "$t" 2>/dev/null) && b=$(G engine ls-tree -r "$c" 2>/dev/null) \
      || { bad "pins CVM_ENGINE_TREE_BUILT: git does not list ${t:0:12} and engine ${c:0:12}"; return 0; }
    [ -n "$a" ] || { bad "pins CVM_ENGINE_TREE_BUILT: ${t:0:12} holds no file"; return 0; }
    # Each status is read: a list sort did not write would be an empty one, and an empty one differs from nothing.
    { a=$(sort <<< "$a") && b=$(sort <<< "$b") && [ -n "$a" ] && [ -n "$b" ] && miss=$(comm -23 <(printf '%s\n' "$a") <(printf '%s\n' "$b")); } \
      || { bad "pins CVM_ENGINE_TREE_BUILT: the files of ${t:0:12} and engine ${c:0:12} could not be compared"; return 0; }
    if [ -z "$miss" ]; then kept "$t" "$c" "$a" "$b" || return 0; echo "required-fixes: pins CVM_ENGINE_TREE_BUILT: ${t:0:12}: its $(wc -l <<< "$a") files are files of engine ${c:0:12}, which has $(wc -l <<< "$b")"
    else bad "pins CVM_ENGINE_TREE_BUILT: ${t:0:12} holds $(wc -l <<< "$miss") file(s) that engine ${c:0:12} does not hold as they are ($(head -n 1 <<< "$miss" | cut -f2-)): not the sources of CVM_ENGINE_COMMIT"; fi
  elif absent engine "$t"; then
    if [ "${REQUIRE_CVM_PIN:-}" = 1 ] && [ "${ALLOW_UNCHECKED_ENGINE_SOURCES:-}" != 1 ]; then
      bad "pins CVM_ENGINE_TREE_BUILT: ${t:0:12} is not an object of this clone: the sources of the image are not checked (REQUIRE_CVM_PIN=1: fetch the branch build/cvm-source-<version> of the public Engine, or ALLOW_UNCHECKED_ENGINE_SOURCES=1 to go on and have it written)"; return 0; fi
    UNCHECKED+=" CVM_ENGINE_TREE_BUILT"
    echo "required-fixes: pins CVM_ENGINE_TREE_BUILT: ${t:0:12} is not an object of this clone, and not the tree of engine ${c:0:12}: not checked here (it comes with the branch of the public Engine that holds the image's sources)"
  else bad "pins CVM_ENGINE_TREE_BUILT: git could not say what ${t:0:12} is in this clone: not tied to CVM_ENGINE_COMMIT"; fi
}

pins() {
  local v c
  for v in ENGINE_COMMIT CVM_ENGINE_COMMIT; do
    # shellcheck disable=SC1090
    c=$(source "$PINS" >/dev/null 2>&1; printf '%s' "${!v:-}")
    [[ $c =~ ^[0-9a-f]{40}$ ]] || { bad "$PINS: $v='$c' is not a 40-hex commit"; continue; }
    case $v in
      ENGINE_COMMIT) check "pins $v" engine "$c" client ;;
      *) if known engine "$c"; then check "pins $v" engine "$c"; tree "$c"
         elif absent engine "$c" && [ "${REQUIRE_CVM_PIN:-}" = 1 ]; then bad "pins $v: engine ${c:0:12} is not a commit of this clone: its fixes are not proved (REQUIRE_CVM_PIN=1: give ENGINE_GIT a clone that holds it)"
         elif absent engine "$c"; then UNCHECKED+=" $v CVM_ENGINE_TREE_BUILT"; echo "required-fixes: pins $v: engine ${c:0:12} is not a commit of this clone: not checked here (the image takes the Engine's sources by tree, CVM_ENGINE_TREE_BUILT, which this clone cannot tie to that commit)"
         else bad "pins $v: git could not say whether engine ${c:0:12} is a commit of this clone: its fixes are not proved"; fi ;;
    esac
  done
}

# record <package> <deb> -> "engine <sha>"; empty when the package ships none; "broken" when dpkg-deb or tar fails
# before the end of the data archive: a first line read before the failure is no proof (pipefail holds here).
record() {
  local p=$1 l m n
  m=$(dpkg-deb --fsys-tarfile "$2" 2>/dev/null | tar -t 2>/dev/null) || { echo broken; return 0; }
  # One member under that path, however it is written: tar reads all of them, dpkg unpacks the last.
  n=$(sed -E 's#^(\./|/)*##; s#/(\./|/)*#/#g' <<< "$m" | awk -v p="usr/share/$p/$p.version" '$0 == p { n++ } END { print n + 0 }') || { echo broken; return 0; }
  [ "$n" -le 1 ] || { echo several; return 0; }
  grep -qxF "./usr/share/$p/$p.version" <<< "$m" || return 0
  l=$(dpkg-deb --fsys-tarfile "$2" 2>/dev/null | tar -xO "./usr/share/$p/$p.version" 2>/dev/null) || { echo broken; return 0; }
  [[ $l != *$'\n'* ]] || { echo several; return 0; }
  if [[ $l =~ $ENGINE_REC ]]; then echo "engine ${BASH_REMATCH[1]}"
  elif [ -n "$l" ]; then echo "unreadable $l"; fi
}

debs() {
  local dir f p rec native=" " seen=0 rc
  # grep answers 1 for "no such line"; any other failure is a file not read, and its package would pass unchecked.
  for f in "$ROOT"/packages/*.ctl; do
    rc=0; grep -qE '^(Files: *| +)/out/bin/' "$f" 2>/dev/null || rc=$?
    case $rc in 0) native+="$(basename "$f" .ctl) " ;; 1) ;; *) die "$f: not read: whether its package is a native one is unknown" ;; esac
  done
  [ "$native" != " " ] || die "$ROOT/packages: no native package named there: nothing would be checked"
  for dir in "$@"; do
    [ -d "$dir" ] || continue
    for f in "$dir"/*.deb; do
      [ -f "$f" ] || continue
      p=$(dpkg-deb -f "$f" Package 2>/dev/null) && [ -n "$p" ] || { bad "$f: dpkg-deb does not read its Package field: what it ships is unknown"; continue; }
      [[ $native == *" $p "* ]] || continue
      seen=$((seen+1)); rec=$(record "$p" "$f")
      case $rec in
        engine\ *)  if [ "$p" = x0ne-engine ]; then check "$f" engine "${rec#engine }" client
                    else check "$f" engine "${rec#engine }"; fi ;;
        several) bad "$f: more than one commit record: what it was built from is contradictory" ;;
        broken) bad "$f: its archive does not read to its end: the commit it records proves nothing" ;;
        unreadable\ *) bad "$f: usr/share/$p/$p.version does not name a commit: ${rec#unreadable }" ;;
        *) bad "$f: no usr/share/$p/$p.version: which commit it was built from is unknown" ;;
      esac
    done
  done
  [ "${REQUIRE_PACKAGES:-}" != 1 ] || [ "$seen" -gt 0 ] || die "no native package in $*: nothing checked (${native# }are native). OUT=<the directory of make pkg-engine>, or DEBS=<directories> to name them"
}

[ -z "${FIXES_REPORT:-}" ] || rm -f "$FIXES_REPORT"
case ${1:-} in
  pins) [ $# = 1 ] || die "usage: required-fixes.sh pins"; load; pins ;;
  debs) shift; load; debs "$@" ;;
  *) die "usage: required-fixes.sh pins | debs <dir>..." ;;
esac
[ "$BAD" -eq 0 ] || die "$BAD problem(s) with REQUIRED_FIXES ($PINS): nothing goes further"
echo "required-fixes: ok, $CHECKS commits checked against ${#FIXES[@]} required fixes${UNCHECKED:+; not checked:$UNCHECKED}"
if [ "$1" = pins ]; then
  s=checked; [ -z "$UNCHECKED" ] || s=not-checked
  [ "$s" = checked ] || [ "${ALLOW_UNCHECKED_ENGINE_SOURCES:-}" != 1 ] || echo "required-fixes: ENGINE FIXES NOT CHECKED in the sources of the image (ALLOW_UNCHECKED_ENGINE_SOURCES=1):$UNCHECKED"
  # shellcheck disable=SC1090
  (source "$PINS" >/dev/null 2>&1; [ "${CVM_ENGINE_TREE:-}" = "$CVM_ENGINE_TREE_BUILT" ] || echo "required-fixes: the published tree CVM_ENGINE_TREE ${CVM_ENGINE_TREE:0:12} is another tree, not checked here: only a rebuild to the same bytes ties it to this one")
  # shellcheck disable=SC1090
  [ -z "${FIXES_REPORT:-}" ] || (source "$PINS" >/dev/null 2>&1; echo "engine-fixes $s $CVM_ENGINE_COMMIT $CVM_ENGINE_TREE_BUILT $(printf %s "$REQUIRED_FIXES" | sha256sum | cut -c1-64)" > "$FIXES_REPORT")
fi
