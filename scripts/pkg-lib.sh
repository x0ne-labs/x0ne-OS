# Sourced by pkg-engine.sh, pkg-engine-lab.sh and pkg-infer-cuda.sh inside the build containers (scripts/pkg-rust.sh,
# and the deb step of pkg-infer-cuda.sh in the package builder image).
# CHANNEL=stable (default) builds the commits pinned in tests/pins.sh into /out/bin; CHANNEL=edge
# builds ENGINE_COMMIT / HARNESS_COMMIT from the environment (any ref of the mounted .git; default:
# the pins) into /out/edge/bin, with an edge version suffix.
pkg_channel() {
  CH=${CHANNEL:-stable}
  case $CH in stable) BIN=/out/bin ;; edge) BIN=/out/edge/bin ;; *) echo "CHANNEL must be stable or edge" >&2; exit 2 ;; esac
}
# pkg_resolve <var> <gitdir>: the pin unless the environment overrides it (edge); resolved to a commit.
pkg_resolve() {
  local want=${!1} env=${2}; eval "local pin=\$PIN_$1"
  if [ $CH = stable ] || [ -z "$want" ]; then want=$pin; fi
  local c; c=$(git --git-dir="$env" -c safe.directory='*' rev-parse --verify "$want^{commit}" 2>/dev/null) \
    || { echo "pkg: cannot resolve $1='$want' in $env" >&2; exit 2; }
  printf -v "$1" '%s' "$c"
}
# pkg_debversion <crate version> <gitdir> <commit>: Debian spelling of the crate version
# (0.2.0-beta.1 -> 0.2.0~beta1); edge adds +edge.<commit date>.g<short sha>, which sorts after
# the stable version and increases with every commit.
pkg_debversion() {
  local v; v=$(echo "$1" | sed -E 's/-(alpha|beta|rc)\.?/~\1/')
  if [ $CH = edge ]; then
    v+="+edge.$(git --git-dir="$2" -c safe.directory='*' show -s --format=%cd --date=format:%Y%m%dT%H%M%S "$3").g${3:0:7}"
  fi
  pkg_debversion_ok "$v" "pkg: version '$1' of Cargo.toml"
  echo "$v"
}
# pkg_debversion_ok <string> <where>: one Debian version and nothing else, or exit 2 (the rule of scripts/build.sh).
# The crate version comes from the Engine tree, and a .debversion file comes back from a build container that ran
# build.rs: a second line was a second field of DEBIAN/control, a "/" a path in the .deb's name
# (tests/pkg-version-tests.sh, 2026-11-19).
pkg_debversion_ok() {
  [[ $1 =~ ^[0-9][A-Za-z0-9.+~]{0,99}$ ]] || { printf '%s: %q is not a Debian version\n' "$2" "${1:0:120}" >&2; exit 2; }
}
# pkg_meta <file> <var>...: what the export step resolved (git), for the build step that has no .git.
pkg_meta() {
  local f=$1 v; shift
  for v in "$@"; do printf '%s=%q\n' "$v" "${!v}"; done > "$f.tmp" && mv -f "$f.tmp" "$f"
}
# pkg_load <file>: the export step's values; refused when they belong to another channel.
pkg_load() {
  local want=$CH
  [ -s "$1" ] || { echo "pkg: no $1: run the export step" >&2; exit 2; }
  # shellcheck source=/dev/null
  . "$1"
  [ "$CH" = "$want" ] || { echo "pkg: $1 is channel $CH, not $want: run the export step" >&2; exit 2; }
}
# pkg_tree_id <directory>: the git tree id of the files of a directory, the one a commit of exactly those files
# carries: every file (ignore rules off), a .git at the top left out. The objects go to a temporary directory.
pkg_tree_id() {
  local d t id
  d=$(cd "$1" 2>/dev/null && pwd) || { echo "pkg: $1: not a directory" >&2; return 2; }
  t=$(mktemp -d) || return 2
  id=$(git init -q --bare "$t/g" \
    && GIT_INDEX_FILE=$t/index git --git-dir="$t/g" --work-tree="$d" -c safe.directory='*' -c core.fileMode=true \
         -c core.autocrlf=false add -A -f -- . ':!.git' \
    && GIT_INDEX_FILE=$t/index git --git-dir="$t/g" write-tree) || { rm -rf "$t"; echo "pkg: $1: git could not index the tree" >&2; return 2; }
  rm -rf "$t"
  echo "$id"
}
# pkg_export_tree <source directory> <destination> <tree id> <date>: the sources given as plain files instead of a
# commit of a clone. The files of the source (a .git at the top left out) are copied to the destination with the
# modes git archive gives (0775 for directories and executables, 0664 for the rest) and dated <date>, seconds since
# the epoch: a checkout dates them at its own hour. Refused (exit 2) unless their git tree id is <tree id>: the
# pin names the bytes, as a commit id does.
pkg_export_tree() {
  local from=$1 to=$2 want=$3 date=$4 got
  [[ $want =~ ^[0-9a-f]{40}$ ]] || { echo "pkg: tree id '${want:0:60}' is not 40 hex" >&2; exit 2; }
  [[ $date =~ ^[0-9]+$ ]] || { echo "pkg: date '${date:0:60}' is not seconds since the epoch" >&2; exit 2; }
  [ -d "$from" ] || { echo "pkg: $from: not a directory" >&2; exit 2; }
  rm -rf "$to"; mkdir -p "$to"
  tar -C "$from" --exclude=./.git -cf - . | tar -x --no-same-owner -C "$to"
  find "$to" -type d -exec chmod 0775 {} +
  find "$to" -type f -perm /111 -exec chmod 0775 {} +
  find "$to" -type f ! -perm /111 -exec chmod 0664 {} +
  find "$to" -exec touch -h -d "@$date" {} +
  got=$(pkg_tree_id "$to") || exit 2
  [ "$got" = "$want" ] || { echo "pkg: the sources given have git tree id $got, the pin is $want: not the pinned tree" >&2; exit 2; }
}
