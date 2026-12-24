#!/usr/bin/env python3
"""The rules the workflows of a directory must keep so that one workflow, and one job of it, can sign a CVM
release. Read as text, comments left out; nothing is run. One line per broken rule, exit 1 when there is one.

  - cvm-release.yml is the only workflow with id-token: write, attestations: write or contents: write, each once,
    all three in its sign job;
  - the sign job runs only in the repository of the pinned identity, with the repository variable CVM_SIGNING on, on a pushed tag that
    is not a candidate, in the cvm-release environment, after verify-tag and build;
  - cvm-release.yml starts on a pushed cvm-v tag and on nothing else;
  - the CVM workflows (cvm-*.yml) start with no token permission, read no secret, and name every action by a
    40-hex commit (a workflow of this repository by its path);
  - cvm-build.yml only reads the repository, signs and releases nothing, and uploads two directories of sums and
    JSON, never a build output directory;
  - every permissions block of the CVM workflows is written in one form, and grants what this file lists;
  - no step of the CVM workflows may fail and go on, and the checks a release rests on are whole commands of a step
    that always runs: the signed tag (read again before the signature), the two builds against each other, the
    rebuild against the release;
  - cosign is fetched by URL and checked against a SHA-256 written in the file before it runs;
  - no workflow of the directory starts on pull_request_target.
It reads text, not YAML nor shell: it tells a rule dropped by an edit, not one a commit sets out to get around. The
workflows that build no CVM release (ci.yml) are held to the token and trigger rules alone.
Usage: python3 -I tests/cvm-workflow-check.py <directory of workflows>"""
import glob
import os
import re
import sys

# The repository of the identity a verifier pins, as the URL the sign job compares its own with.
REPOSITORY = "https://github.com/x0ne-labs/x0ne-OS"
# The condition of the sign job: these five, joined by "and", nothing else.
NEEDS = (f"format('{{0}}/{{1}}', github.server_url, github.repository) == '{REPOSITORY}'", "vars.CVM_SIGNING == 'on'",
         "github.event_name == 'push'", "github.ref_type == 'tag'", "!contains(github.ref_name, '-rc.')")
CONDITION = ">- " + " && ".join(NEEDS)


def strip(text):
    """What runs, not what the comments say: comment lines and trailing comments are left out."""
    return "\n".join(re.sub(r"(^|\s)#.*$", "", line) for line in text.splitlines())


def jobs(text):
    """job name -> its lines, for a workflow whose jobs: block is indented by two spaces."""
    out, name, inside = {}, None, False
    for line in text.splitlines():
        if re.match(r"^jobs:\s*$", line):
            inside = True
            continue
        if inside and re.match(r"^\S", line):
            inside = False
        if not inside:
            continue
        m = re.match(r"^  ([A-Za-z0-9_-]+):\s*$", line)
        if m:
            name = m.group(1)
            out[name] = []
        elif name is not None:
            out[name].append(line)
    return {k: "\n".join(v) for k, v in out.items()}


GRANTS = {"cvm-build.yml": {"contents: read"},
          "cvm-release.yml": {"contents: read", "contents: write", "id-token: write", "attestations: write"}}


def grants(name, text):
    """The permission lines of a CVM workflow that are not in the one form read here, or not in GRANTS."""
    got, odd, lines = set(), [], text.splitlines()
    for i, line in enumerate(lines):
        if "permissions" not in line:
            continue
        m = re.fullmatch(r"( *)permissions:( \{\})?\s*", line)
        if not m:
            odd.append(line.strip())
            continue
        for sub in lines[i + 1:] if not m[2] else []:
            if sub.strip() and len(sub) - len(sub.lstrip()) <= len(m[1]):
                break
            if sub.strip() and not re.fullmatch(r" +[a-z-]+: (read|write)\s*", sub):
                odd.append(sub.strip())
            elif sub.strip():
                got.add(sub.strip())
    return odd + sorted(got - GRANTS.get(name, {"contents: read"}))


def runs(job, command, before=None, conditional=False):
    """The job runs that whole command, in a step without condition, before the line that holds `before` in the same
    step: alone after run:, or a line of a block that starts with set -euo pipefail and drops no failure before it. A
    line before it that ends on &&, | or a backslash makes it a part of another command."""
    if not conditional and re.search(r"^    if:", job, re.M):
        return False
    for step in re.split(r"(?m)^(?=      - )", job):
        if before is not None and before not in step:
            continue
        if re.search(r"^\s+(- )?['\"]?(if|shell)['\"]?\s*:", step, re.M):
            continue
        if before is None and re.search(r"^\s+(- )?run: %s\s*$" % re.escape(command), step, re.M):
            return True
        m = re.search(r"^\s+(?:- )?run: \|\s*\n(.*)", step, re.M | re.S)
        block = [line.strip() for line in m[1].splitlines()] if m else []
        if command not in block or block[0] != "set -euo pipefail":
            continue
        head = block[:block.index(command)]
        if any(re.search(r"set \+|\|\||^(exit|return|if|while|until|for|case|function)\b|<<|\(\)|(&&|\||\\)$", line) for line in head):
            continue
        if before is None or not any(before in line for line in head):
            return True
    return False


def main(directory):
    bad = []
    files = {os.path.basename(p): strip(open(p, encoding="utf-8").read())
             for p in sorted(glob.glob(os.path.join(directory, "*.yml")) + glob.glob(os.path.join(directory, "*.yaml")))}
    if "cvm-release.yml" not in files or "cvm-build.yml" not in files:
        print("no cvm-release.yml or no cvm-build.yml in " + directory)
        return 1
    release, build = files["cvm-release.yml"], files["cvm-build.yml"]
    # A permission is searched as YAML writes it, not as one spelling of it: any spacing around the colon, quotes.
    write = {w: re.compile(r"""['"]?%s['"]?\s*:\s*['"]?write['"]?(?![\w-])""" % w.split(":")[0])
             for w in ("id-token: write", "attestations: write", "contents: write")}
    for word, rx in write.items():
        where = sorted(n for n, t in files.items() if rx.search(t))
        count = sum(len(rx.findall(t)) for t in files.values())
        if where != ["cvm-release.yml"] or count != 1:
            bad.append(f"'{word}' is in {' '.join(where) or 'no workflow'}, {count} time(s): cvm-release.yml alone, once")
    for name, text in files.items():
        if re.search(r"write-all", text):
            bad.append(f"{name} asks for every permission (write-all)")
    sign = jobs(release).get("sign", "")
    for word, rx in write.items():
        if not rx.search(sign):
            bad.append(f"'{word}' is not in the sign job of cvm-release.yml")
    # The job's condition: the folded lines after "if:" up to the next key of the job.
    m = re.search(r"^    if:(.*?)(?=^    [a-z-]+:)", sign, re.M | re.S)
    cond = " ".join(m.group(1).split()) if m else ""
    for need in NEEDS:
        if need not in cond:
            bad.append(f"the sign job's condition lacks: {need}")
    if "||" in cond:
        bad.append("the sign job's condition holds an 'or': every condition must hold")
    if cond != CONDITION:
        bad.append("the sign job's condition is not, word for word, the one this file holds")
    if not re.search(r"^    environment: cvm-release\s*$", sign, re.M):
        bad.append("the sign job is not in the cvm-release environment")
    if not re.search(r"^    needs: \[verify-tag, build\]\s*$", sign, re.M):
        bad.append("the sign job does not need verify-tag and build")
    on = re.search(r"^on:\n(.*?)(?=^\S)", release, re.M | re.S)
    trigger = " ".join(on.group(1).split()) if on else ""
    if trigger != 'push: tags: ["cvm-v*"]':
        bad.append(f"cvm-release.yml starts on '{trigger}', not on a pushed cvm-v tag alone")
    for name, text in files.items():
        if "pull_request_target" in text:
            bad.append(f"{name} starts on pull_request_target")
        if not name.startswith("cvm-"):
            continue
        if not re.search(r"^permissions: \{\}\s*$", text, re.M):
            bad.append(f"{name} does not start with permissions: {{}}")
        if re.search(r"\bsecrets\b", text):
            bad.append(f"{name} reads a secret")
        for use in re.findall(r"^\s*(?:- )?uses:\s*(\S+)", text, re.M):
            if not re.match(r"^([a-z0-9-]+/[a-z0-9-]+@[0-9a-f]{40}|\./\.github/workflows/[a-z0-9-]+\.yml)$", use):
                bad.append(f"{name}: '{use}' is not an action pinned by commit nor a workflow of this repository")
        for line in grants(name, text):
            bad.append(f"{name}: permission line '{line}' is not one this file lists, in the form it is read in")
        for word in ("continue-on-error", "defaults:", "<<:"):
            if word in text:
                bad.append(f"{name} lets a step fail or changes how it runs ({word})")
    manifest = "python3 -I scripts/cvm-release-manifest.py "
    b, tag = jobs(build), "bash scripts/cvm-verify-tag.sh"
    if not runs(b.get("build", ""), manifest + 'compare . "$VERSION" "$OUT/cvm" "$OUT/cvm-debs/SHA256SUMS"'):
        bad.append("the rebuild is not compared with the release in the job that built it")
    if not runs(b.get("reproducible", ""), "diff -r --exclude=facts.txt cvm-first cvm-second"):
        bad.append("the two builds are not compared with each other")
    sums = manifest + 'compare-sums . "$VERSION" cvm-first cvm-first/x0ne-infer.SHA256SUMS'
    if not runs(b.get("expected", ""), sums) or not runs(sign, sums, conditional=True):
        bad.append("the sums are not compared with the release before the manifest is written")
    if not runs(sign, tag, before="sign-blob", conditional=True):
        bad.append("the tag is not read again before the signature: it may have moved since verify-tag")
    for word in ("cosign", "attest", "gh release", "id-token", "environment:"):
        if word in build:
            bad.append(f"cvm-build.yml names '{word}': it signs and releases nothing")
    uploads = re.findall(r"upload-artifact@[0-9a-f]{40}.*?^\s+path:\s*(\S.*?)\s*$", build, re.M | re.S)
    if sorted(uploads) != ["${{ runner.temp }}/public/", "manifest/"]:
        bad.append(f"cvm-build.yml uploads {uploads}: the directory of sums and the manifest alone")
    sha = re.search(r"^\s+COSIGN_SHA256: ([0-9a-f]{64})\s*$", release, re.M)
    # The check is a whole line, nothing after it, in a block that starts with set -euo pipefail and never
    # lets a failure through before it: a check whose failure is dropped is no check.
    lines = release.splitlines()
    at = [i for i, line in enumerate(lines) if re.fullmatch(r'\s*echo "\$COSIGN_SHA256  \$RUNNER_TEMP/cosign" \| sha256sum -c\s*', line)]
    starts = [i for i, line in enumerate(lines) if re.match(r"^\s+run: \|\s*$", line) and at and i < at[0]]
    block = lines[starts[-1] + 1:at[0]] if len(at) == 1 and starts else []
    held = bool(block) and block[0].strip() == "set -euo pipefail" and not any(re.search(r"set \+|\|\|", line) for line in block)
    check = release.find('echo "$COSIGN_SHA256  $RUNNER_TEMP/cosign" | sha256sum -c') if held else -1
    first_run = release.find('"$RUNNER_TEMP/cosign" sign-blob')
    if not runs(jobs(release).get("verify-tag", ""), tag):
        bad.append("verify-tag does not run scripts/cvm-verify-tag.sh: the signed tag is not held to the name and the commit of the run")
    if not sha or check < 0 or first_run < 0 or first_run < check:
        bad.append("cosign is not checked against a SHA-256 of the file before it runs")
    for line in bad:
        print(line)
    return 1 if bad else 0


if __name__ == "__main__":
    if len(sys.argv) != 2 or not os.path.isdir(sys.argv[1]):
        print(__doc__, file=sys.stderr)
        sys.exit(2)
    sys.exit(main(sys.argv[1]))
