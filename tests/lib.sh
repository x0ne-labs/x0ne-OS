# Shared by the test runners: result table and counts; keyleft (release-resign suites).
# record <name> pass|fail [detail]; xfail names come from $XFAIL ("name:reason").
declare -A R; ORDER=()
P=0; F=0; XF=0; XP=0; S=0
xfail_reason() { local e; for e in "${XFAIL_LIST[@]:-}"; do [ "${e%%:*}" = "$1" ] && { echo "${e#*:}"; return 0; }; done; return 1; }
record() {
  local n=$1 r=$2 d=${3:-} why; ORDER+=("$n")
  if why=$(xfail_reason "$n"); then
    if [ "$r" = pass ]; then R[$n]="XPASS (expected to fail: $why)"; XP=$((XP+1))
    else R[$n]="xfail: $why ($d)"; XF=$((XF+1)); fi
  elif [ "$r" = pass ]; then R[$n]="ok"; P=$((P+1))
  else R[$n]="FAIL: $d"; F=$((F+1)); fi
}
skip() { ORDER+=("$1"); R[$1]="skip: $2"; S=$((S+1)); }
summary() { # $1 = suite name; per-category counts from the name prefix (up to the first _)
  local n c
  for n in "${ORDER[@]}"; do printf '%-44s %s\n' "$n" "${R[$n]}"; done
  for c in $(printf '%s\n' "${ORDER[@]}" | cut -d_ -f1 | sort -u); do
    printf '  [%s/%s] pass=%s fail=%s xfail=%s skip=%s\n' "$1" "$c" \
      "$(for n in "${ORDER[@]}"; do [ "${n%%_*}" = "$c" ] && [ "${R[$n]}" = ok ] && echo; done | wc -l)" \
      "$(for n in "${ORDER[@]}"; do [ "${n%%_*}" = "$c" ] && [[ "${R[$n]}" == FAIL* || "${R[$n]}" == XPASS* ]] && echo; done | wc -l)" \
      "$(for n in "${ORDER[@]}"; do [ "${n%%_*}" = "$c" ] && [[ "${R[$n]}" == xfail* ]] && echo; done | wc -l)" \
      "$(for n in "${ORDER[@]}"; do [ "${n%%_*}" = "$c" ] && [[ "${R[$n]}" == skip* ]] && echo; done | wc -l)"
  done
  echo "$1: pass=$P fail=$F xfail=$XF xpass=$XP skip=$S  wall=${SECONDS}s"
  write_json "$1"
  [ $F -eq 0 ] && [ $XP -eq 0 ]
}
# prov_json: what a result was measured on: the commit and the dirty flag of ROOT, the date, and the image of
# every variable of the suite that names one (a local tag: its image id; a reference pinned by digest: the digest).
prov_json() {
  local c d=false v ref id seen=" " im="" sep=""
  c=$(git -C "${ROOT:-.}" rev-parse HEAD 2>/dev/null || echo none)
  [ -n "$(git -C "${ROOT:-.}" status --porcelain 2>/dev/null)" ] && d=true
  for v in $(compgen -v); do
    ref=${!v-}
    [[ $ref =~ ^(localhost|docker\.io|ghcr\.io|quay\.io)/[A-Za-z0-9._/-]+(:[A-Za-z0-9._-]+)?(@sha256:[0-9a-f]{64})?$ ]] || continue
    [[ $seen == *" $ref "* ]] && continue; seen+="$ref "
    case $ref in *@sha256:*) id=${ref##*@} ;;
      *) id=$(podman image inspect --format '{{.Id}}' "$ref" 2>/dev/null) && id=sha256:$id || id=absent ;; esac
    im+="$sep\"$ref\":\"$id\""; sep=,
  done
  printf '"provenance":{"commit":"%s","dirty":%s,"date":"%s","images":{%s}}' "$c" "$d" "$(date +%Y-%m-%dT%H:%M:%S%z)" "$im"
}
write_json() { # out/results/<suite>.json, machine-readable
  local d="$OUT/results" n first=1 st
  mkdir -p "$d"
  { printf '{"suite":"%s","pass":%d,"fail":%d,"xfail":%d,"xpass":%d,"skip":%d,"wall_s":%d,%s,"tests":[' \
      "$1" $P $F $XF $XP $S $SECONDS "$(prov_json)"
    for n in "${ORDER[@]}"; do
      case "${R[$n]}" in ok) st=pass;; FAIL*) st=fail;; xfail*) st=xfail;; XPASS*) st=xpass;; skip*) st=skip;; esac
      [ $first = 1 ] || printf ','; first=0
      printf '{"name":"%s","status":"%s","detail":"%s"}' "$n" "$st" \
        "$(printf '%s' "${R[$n]}" | head -c 400 | tr -d '\000-\037' | sed 's/\\/\\\\/g; s/"/\\"/g')"
    done
    printf ']}\n'; } > "$d/$1.json.tmp" && mv "$d/$1.json.tmp" "$d/$1.json"
}
# keyleft <dir> <subkey file>: key material under dir. A gpg home, a .key file, a copy of the subkey file,
# a private key as text, a secret packet in a keyring-named file (any file: gpg --list-packets took ~8 min on one
# Packages.xz, 2026-10-16).
keyleft() {
  local d=$1 sub=$2 f h
  [ -d "$d" ] || return 0
  find "$d" \( -name private-keys-v1.d -o -name '*.key' -o -name secring.gpg -o -name pubring.kbx -o -name pubring.gpg -o -name 'S.gpg-agent*' \) -printf 'gpg-home %P\n'
  h=$(mktemp -d)
  while IFS= read -r -d '' f; do
    if cmp -s "$f" "$sub"; then echo "subkey-copy ${f#"$d"/}"
    elif grep -qaF -e 'protected-private-key' -e '(private-key' -e 'PGP PRIVATE KEY BLOCK' "$f"; then echo "private-key-text ${f#"$d"/}"
    else case $f in
      *.gpg|*.kbx|*.asc|*.pgp|*.sec)
        timeout 20 gpg --homedir "$h" --batch --list-packets "$f" 2>/dev/null | grep -qE '^:secret (sub )?key packet:' && echo "secret-packet ${f#"$d"/}" ;;
    esac; fi
  done < <(find "$d" -type f -size -1024k -print0)
  gpgconf --homedir "$h" --kill gpg-agent 2>/dev/null; rm -rf "$h"
}
# make_rules <Makefile>: one "target<TAB>prerequisites" line per explicit rule, read as text, make not run.
# GNU make's -n, -t and -q modes still run recipe lines holding $(MAKE) or starting with +, and every mode
# runs $(shell) while parsing (tests/coverage-tests.sh inv_static_read_runs_no_recipe, 2026-10-24).
make_rules() {
  awk '
    buf != "" { $0 = buf $0; buf = "" }
    /\\$/ { buf = substr($0, 1, length($0) - 1) " "; next }
    indef { if ($0 ~ /^[ \t]*endef([ \t]|$)/) indef = 0; next }
    /^[ \t]*((export|override)[ \t]+)?define([ \t]|$)/ { indef = 1; next }
    /^\t/ { next }
    {
      line = $0; sub(/#.*/, "", line)
      i = index(line, ":"); if (!i) next
      left = substr(line, 1, i - 1); right = substr(line, i + 1)
      if (left ~ /=/ || right ~ /^[:=]/) next
      if (right ~ /^[ \t]*((export|override)[ \t]+)*[A-Za-z0-9_.-]+[ \t]*[:+?!]?=/) next
      sub(/;.*/, "", right); gsub(/[ \t]+/, " ", right); sub(/^ /, "", right); sub(/ $/, "", right)
      n = split(left, ts, /[ \t]+/)
      for (k = 1; k <= n; k++) if (ts[k] != "" && ts[k] !~ /^\./ && ts[k] !~ /[%$]/) print ts[k] "\t" right
    }' "$1"
}
