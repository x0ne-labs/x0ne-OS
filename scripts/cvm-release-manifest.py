#!/usr/bin/env python3
"""The public rebuild of a released CVM image and its release manifest. A release is the directory
releases/<version>/ of this repository: reference.json, byte for byte the file the x0ne archive key signed and the
transparency log holds, measurements-predicted.json and SHA256SUMS as make cvm wrote them, and the SHA256SUMS of the
x0ne-infer package (x0ne-infer.SHA256SUMS). Nothing here reads a key or signs.

  vars <root> <version>
      One line for the make command line, from image.source of the release's reference:
      CVM_SOURCE_DATE_EPOCH=<n> X0NE_OS_INPUTS=<commit> X0NE_OS_COMMIT=<commit>. Refused unless the release
      directory holds together (the sums of its files, the image archive's sum against the reference) and names what
      this checkout builds: ImageVersion of cvm/mkosi.conf, CVM_ENGINE_COMMIT and CVM_SNAPSHOT of tests/pins-cvm.sh.
  compare <root> <version> <make cvm output dir> <SHA256SUMS of make pkg-infer-cuda>
      A rebuild against the release: each of the five artefacts read in the output directory, against that
      directory's SHA256SUMS and against the release's; reference.json byte for byte; the package read beside its
      SHA256SUMS. A file that is not there is a difference, and so is a line the release does not have. One line per
      artefact; exit 1 when one differs. Exit 2, no verdict, unless the BUILT-FROM beside each SHA256SUMS says, before
      the artefacts are read and after, that the make which wrote these sums ended, from the recipe this checkout holds
      now, and unless the sums are the same both times.
  begin <root> <output directory>
  end <root> <SHA256SUMS>
      What make writes in BUILT-FROM: before anything else the sha256 of the recipe (every file and directory make
      pkg-infer-cuda cvm reads in the checkout, the release directory whole), and as its last step the sha256 of the
      SHA256SUMS just written. end is refused when the recipe moved during the build. A link in the recipe is refused.
  compare-sums <root> <version> <directory> <SHA256SUMS of make pkg-infer-cuda>
      The same for a job that holds a rebuild's SHA256SUMS and reference.json without the artefacts: the sums
      against the release's, the files that are there read too. Its last line says sums, not rebuild.
  write <root> <version> --tag <tag> (--engine-fixes <report> | --engine-fixes-not-checked) [--os-repository <owner/name> --os-commit <40 hex>]
        [--engine-repository <owner/name> --engine-commit <40 hex>] [--out <file>]
      The release manifest (schema x0ne.co/cvm-release/v1): the reference named by its SHA-256, the final RTMR1
      and RTMR2 a quote of the image carries, at the top level and under tdx_measurement, the policies of the other
      registers, and the sources. The tag gives the environment: cvm-v<version> production, cvm-v<version>-rc.<n>
      candidate, anything else rehearsal. With releases/<version>/hardware-run.json, mrtd is the value a host
      quoted at that run; mrtd_policy is always the rule of the reference. source.engine.required_fixes_in_signed_image_tree says whether
      the Engine fixes of REQUIRED_FIXES were checked in the tree the signed image was built from, which is not the
      published tree when their ids differ: "checked" from the report of
      scripts/required-fixes.sh pins (FIXES_REPORT=<report>) on these pins, "not checked" otherwise.
  check <root> <version> <manifest> <the options of write>
      The manifest recomputed from the same inputs must be that file, byte for byte; exit 1 otherwise.

Run with python3 -I. Exit 0, 1 (a difference) or 2 (usage, a file missing, malformed or not readable)."""
import hashlib
import json
import os
import re
import stat
import subprocess
import sys

SCHEMA = "x0ne.co/cvm-release/v1"
HEX40 = re.compile(r"^[0-9a-f]{40}$")
HEX64 = re.compile(r"^[0-9a-f]{64}$")
HEX96 = re.compile(r"^[0-9a-f]{96}$")
VERSION = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+$")
REPOSITORY = re.compile(r"^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9._-]{1,100}$")
SNAPSHOT = re.compile(r"^[0-9]{8}T[0-9]{6}Z$")


# Read by make pkg-infer-cuda cvm beside the inputs scripts/cvm-inputs.sh lists: what drives the build or checks it.
DRIVES = ("Makefile", "containers/Containerfile.rust-build", "scripts/check-cuda-binary.sh", "scripts/check-dlopen-names.sh",
          "scripts/cvm-engine-tree.py", "scripts/cvm-release-manifest.py", "scripts/podman-root/podman", "tests/pins.sh",
          "tests/pins-gpu.sh")


class Refused(Exception):
    pass


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()


def load_json(path):
    """A JSON object, a key written twice refused: two readers could keep different values."""
    def pairs(kv):
        d = {}
        for k, v in kv:
            if k in d:
                raise Refused(f"{path}: key {json.dumps(k)} written twice")
            d[k] = v
        return d
    try:
        with open(path, encoding="utf-8") as f:
            d = json.load(f, object_pairs_hook=pairs)
    except (OSError, ValueError) as e:
        raise Refused(f"{path}: {e}")
    if not isinstance(d, dict):
        raise Refused(f"{path}: not a JSON object")
    return d


def read(path):
    """The text of a file. Absent, it is refused as a malformed one is; one that cannot be read stays an OSError, which
    no comparison takes for a difference."""
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except (FileNotFoundError, NotADirectoryError, IsADirectoryError) as e:
        raise Refused(f"{path}: {e}")


def there(path):
    """A regular file is at that path. Only "not found" is absent: a directory closed to this user hides the answer."""
    try:
        return stat.S_ISREG(os.stat(path).st_mode)
    except (FileNotFoundError, NotADirectoryError):
        return False


def beside(path, name):
    """name in the directory of path as the system resolves it: tidied as text, <link>/../x is another directory."""
    return os.path.join(os.path.dirname(path), name)


def sums(path):
    """A SHA256SUMS file as an ordered list of (sum, name)."""
    out = []
    for line in read(path).splitlines():
        m = re.match(r"^([0-9a-f]{64})  ([A-Za-z0-9._+~-]+)$", line)
        if not m:
            raise Refused(f"{path}: not a '<sha256>  <name>' line: {line[:80]!r}")
        out.append((m.group(1), m.group(2)))
    return out


def sums_once(path):
    """sums(), refused when a name is listed twice: a list that says two things proves neither."""
    out = sums(path)
    names = [n for _, n in out]
    for n in names:
        if names.count(n) > 1:
            raise Refused(f"{path}: {n} is listed more than once")
    return out


def pin(text, name, pattern):
    m = re.findall(rf"^{name}=(\S*)\s*(?:#.*)?$", text, re.M)
    if len(m) != 1 or not pattern.match(m[0]):
        raise Refused(f"tests/pins-cvm.sh: {len(m)} line(s) {name}=, one well-formed value expected")
    # Bash, which sources the file to build, sets a variable in more ways than that line: an indented or exported
    # assignment, +=, declare, read, printf -v. Outside comments, the name appears once, on its line, or in an
    # expansion ($NAME, ${NAME...}): anything else could give the build another value than the one read here.
    code = "\n".join(line for line in text.splitlines() if not line.lstrip().startswith("#"))
    other = len(re.findall(rf"(?<![A-Za-z0-9_${{]){name}(?![A-Za-z0-9_])", code)) - 1
    if other:
        raise Refused(f"tests/pins-cvm.sh: {name} is named {other} more time(s) outside its line: bash could give it another value than the one read here")
    return m[0]


def as_bash_reads(root, values):
    """The build sources tests/pins.sh, which sources pins-cvm.sh: each value read as text must be the one bash is
    left with. An end mark after the values: a file that exits or returns on the way gives no answer."""
    names = list(values)
    run = subprocess.run(["bash", "--noprofile", "--norc", "-c",
                          'set -eu; . "$1"; shift; for n; do printf "%s\\0" "${!n}"; done; printf end', "pins",
                          os.path.join(os.path.abspath(root), "tests", "pins.sh"), *names],
                         env={"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "LC_ALL": "C"}, stdin=subprocess.DEVNULL,
                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=False)
    got = run.stdout.decode("utf-8", "replace").split("\0")
    if run.returncode or got[len(names):] != ["end"]:
        raise Refused("tests/pins.sh: bash does not read it to its end: the values the build would use are unknown")
    for n, g in zip(names, got):
        if g != values[n]:
            raise Refused(f"tests/pins.sh: bash reads {n}={g[:60]!r}, the text of the pins says {values[n][:60]!r}")


def nvidia_packages(text):
    """The .deb files of NVIDIA_BUILD_DEBS and NVIDIA_RUNTIME_DEBS with their SHA-256, in the order of the pins."""
    out = {}
    for var in ("NVIDIA_BUILD_DEBS", "NVIDIA_RUNTIME_DEBS"):
        m = re.findall(rf'^{var}="\n(.*?)\n"$', text, re.M | re.S)
        if len(m) != 1:
            raise Refused(f"tests/pins-cvm.sh: {var} is not one quoted block")
        for line in m[0].splitlines():
            lm = re.match(r"^([A-Za-z0-9._+~-]+\.deb) ([0-9a-f]{64})$", line)
            if not lm or lm.group(1) in out:
                raise Refused(f"tests/pins-cvm.sh: {var}: not a new '<file>.deb <sha256>' line: {line[:80]!r}")
            out[lm.group(1)] = lm.group(2)
    return out


def build_images(root):
    """The base images of the three builder images, each by the digest its Containerfile pins."""
    out = {}
    for name in ("Containerfile.build", "Containerfile.cuda-build", "Containerfile.cvm"):
        found = re.findall(r"(docker\.io/[a-z0-9./-]+:[A-Za-z0-9._-]+)@(sha256:[0-9a-f]{64})",
                           read(os.path.join(root, "containers", name)))
        if not found:
            raise Refused(f"containers/{name}: no base image pinned by digest")
        for image, digest in found:
            if out.setdefault(image, digest) != digest:
                raise Refused(f"containers/{name}: {image} pinned to two digests")
    return dict(sorted(out.items()))


class Release:
    """releases/<version>/ of a checkout, read and cross-checked against what the checkout builds."""

    def __init__(self, root, version):
        if not VERSION.match(version):
            raise Refused(f"version {version[:40]!r}: not <n>.<n>.<n>")
        self.root, self.version = root, version
        self.dir = os.path.join(root, "releases", version)
        if not os.path.isdir(self.dir):
            raise Refused(f"releases/{version}: no such release in this checkout")
        self.names = [f"x0ne-cvm-{version}.tar.gz", f"x0ne-cvm-{version}.efi", f"x0ne-cvm-{version}.manifest.json",
                      "reference.json", "measurements-predicted.json"]
        self.sums = sums(os.path.join(self.dir, "SHA256SUMS"))
        if [n for _, n in self.sums] != self.names:
            raise Refused(f"releases/{version}/SHA256SUMS: must list {' '.join(self.names)}, in that order")
        self.sum = {n: s for s, n in self.sums}
        # The reference and the measurements are in the release; the image archive and the UKI are not (their sums
        # are). A file of the list that is there must be the one SHA256SUMS names.
        for n in self.names:
            here = there(os.path.join(self.dir, n))
            if not here and n not in ("reference.json", "measurements-predicted.json"):
                continue
            got = sha256(os.path.join(self.dir, n)) if here else "absent"
            if got != self.sum[n]:
                raise Refused(f"releases/{version}/{n}: sha256 {got}, SHA256SUMS says {self.sum[n]}")
        self.reference = load_json(os.path.join(self.dir, "reference.json"))
        image = self.reference.get("image") if isinstance(self.reference.get("image"), dict) else {}
        self.source = image.get("source") if isinstance(image.get("source"), dict) else {}
        if image.get("version") != version:
            raise Refused(f"releases/{version}/reference.json: image.version is {image.get('version')!r}")
        if image.get("disk_tar_sha256") != self.sum[self.names[0]]:
            raise Refused(f"releases/{version}: reference.json and SHA256SUMS name two image archives")
        s = self.source
        if not (isinstance(s.get("x0ne_os"), str) and HEX40.match(s["x0ne_os"])
                and isinstance(s.get("x0ne_os_inputs"), str) and HEX40.match(s["x0ne_os_inputs"])
                and isinstance(s.get("engine"), str) and HEX40.match(s["engine"])
                and isinstance(s.get("debian_snapshot"), str) and SNAPSHOT.match(s["debian_snapshot"])
                and isinstance(s.get("source_date_epoch"), int) and not isinstance(s.get("source_date_epoch"), bool)
                and 0 < s["source_date_epoch"] < 1 << 40):
            raise Refused(f"releases/{version}/reference.json: image.source is not two commits, an Engine commit, "
                          "a snapshot and a date")
        self.measurements = load_json(os.path.join(self.dir, "measurements-predicted.json"))
        reg = self.measurements.get("registers") if isinstance(self.measurements.get("registers"), dict) else {}
        self.rtmr1, self.rtmr2 = reg.get("rtmr1"), reg.get("rtmr2")
        if not (isinstance(self.rtmr1, str) and HEX96.match(self.rtmr1)
                and isinstance(self.rtmr2, str) and HEX96.match(self.rtmr2)) or self.measurements.get("algorithm") != "sha384":
            raise Refused(f"releases/{version}/measurements-predicted.json: no SHA-384 rtmr1 and rtmr2")
        self.pins = read(os.path.join(root, "tests", "pins-cvm.sh"))

    def checkout_builds_it(self):
        """This checkout builds that image: its version, its Engine commit, its snapshot."""
        conf = re.findall(r"^ImageVersion=(\S+)$", read(os.path.join(self.root, "cvm", "mkosi.conf")), re.M)
        if conf != [self.version]:
            raise Refused(f"cvm/mkosi.conf builds image {' '.join(conf) or 'none'}, not {self.version}")
        if pin(self.pins, "CVM_ENGINE_COMMIT", HEX40) != self.source["engine"]:
            raise Refused(f"tests/pins-cvm.sh: CVM_ENGINE_COMMIT is not the Engine commit of the reference, {self.source['engine']}")
        if pin(self.pins, "CVM_SNAPSHOT", SNAPSHOT) != self.source["debian_snapshot"]:
            raise Refused(f"tests/pins-cvm.sh: CVM_SNAPSHOT is not the snapshot of the reference, {self.source['debian_snapshot']}")
        as_bash_reads(self.root, {"CVM_ENGINE_COMMIT": self.source["engine"], "CVM_SNAPSHOT": self.source["debian_snapshot"],
                                  "CVM_ENGINE_TREE": pin(self.pins, "CVM_ENGINE_TREE", HEX40),
                                  "CVM_ENGINE_TREE_BUILT": pin(self.pins, "CVM_ENGINE_TREE_BUILT", HEX40)})


def cmd_vars(root, version):
    r = Release(root, version)
    r.checkout_builds_it()
    s = r.source
    print(f"CVM_SOURCE_DATE_EPOCH={s['source_date_epoch']} X0NE_OS_INPUTS={s['x0ne_os_inputs']} X0NE_OS_COMMIT={s['x0ne_os']}")
    return 0


def recipe(root):
    """The sha256 of what the build reads in this checkout: path, kind and bytes of each file, and each directory, an
    empty one included. Without git: a copy of the tree has the same one. Files and directories only: what a link leads
    to can change while the link does not."""
    p = subprocess.run(["bash", os.path.join(root, "scripts/cvm-inputs.sh"), "--paths"], capture_output=True, text=True)
    if p.returncode or not p.stdout.strip():
        raise Refused(f"scripts/cvm-inputs.sh --paths: exit {p.returncode} {p.stderr.strip()[:200]}")
    paths = p.stdout.split() + list(DRIVES)
    release = os.path.join("releases", pin(read(os.path.join(root, "cvm/mkosi.conf")), "ImageVersion", VERSION))
    if os.path.isdir(os.path.join(root, release)):
        paths.append(release)

    def refuse(e):
        raise e
    entries = set(paths)
    for path in paths:
        top = os.path.join(root, path)
        if os.path.isdir(top) and not os.path.islink(top):
            for d, dirs, names in os.walk(top, onerror=refuse):
                entries.update(os.path.relpath(os.path.join(d, n), root) for n in names + dirs)
    h = hashlib.sha256()
    for path in sorted(entries):
        f = os.path.join(root, path)
        try:
            mode = os.lstat(f).st_mode
            if stat.S_ISDIR(mode):
                kind, s = "dir", "-"
            elif not stat.S_ISREG(mode):
                raise Refused(f"{path}: a link, or another thing than a file or a directory, in what the build reads")
            else:  # one x of the three makes the file executable in the image (scripts/cvm.sh, step 2b)
                kind, s = "exec" if mode & 0o111 else "file", sha256(f)
        except OSError as e:
            raise Refused(f"{path}: {e}")
        h.update(f"{kind} {s} {path}\n".encode())
    return h.hexdigest()


def cmd_begin(root, out):
    s = recipe(root)
    with open(os.path.join(out, "BUILT-FROM"), "w", encoding="utf-8") as f:
        f.write(f"{s}  recipe\n")
    return 0


def cmd_end(root, sums_path):
    path = beside(sums_path, "BUILT-FROM")
    if (recipe(root), "recipe") not in sums_once(path):
        raise Refused(f"{path}: a file the build reads changed during the build: build again")
    if not there(sums_path):
        raise Refused(f"{sums_path}: not there")
    with open(path, "a", encoding="utf-8") as f:
        f.write(f"{sha256(sums_path)}  {os.path.basename(sums_path)}\n")
    return 0


def built_here(root, sums_path, before=None):
    """Refused unless the make that wrote these sums ended, and ran from the recipe of this checkout. An output left by
    an earlier build has the release's bytes too, and says nothing of this checkout. Returns the sha256 of the sums;
    given the one of an earlier call, refused when another build has ended since."""
    path = beside(sums_path, "BUILT-FROM")
    again = "no verdict, run make pkg-infer-cuda cvm again and compare when it has ended without an error"
    if not there(sums_path) or not there(path):
        raise Refused(f"{sums_path}: no build that ended wrote these sums (BUILT-FROM beside them says it): {again}")
    said = sums_once(path)
    if (recipe(root), "recipe") not in said:
        raise Refused(f"{sums_path}: built from other files than this checkout holds now: {again}")
    s = sha256(sums_path)
    if (s, os.path.basename(sums_path)) not in said:
        raise Refused(f"{sums_path}: not the sums the last build ended on: {again}")
    if before not in (None, s):
        raise Refused(f"{sums_path}: another build ended while its files were read: no verdict, compare again")
    return s


def cmd_compare(root, version, out, deb_sums, files=True):
    """files: every artefact must be read here (compare); without it the sums alone may speak (compare-sums)."""
    r = Release(root, version)
    ended = (os.path.join(out, "SHA256SUMS"), deb_sums) if files else ()
    held = [built_here(root, path) for path in ended]
    bad = 0
    absent = "DIFFERENT (the file is not here, only its line of SHA256SUMS)"
    try:
        built = {n: s for s, n in sums_once(os.path.join(out, "SHA256SUMS"))}
    except Refused as e:
        print(f"DIFFERENT SHA256SUMS of the rebuild: {e}")
        return 1
    for name in r.names:
        path = os.path.join(out, name)
        real = sha256(path) if there(path) else None
        if name not in built:
            state = "DIFFERENT (not in the rebuild's SHA256SUMS)"
        elif real is not None and real != built[name]:
            state = f"DIFFERENT (the file is {real}, the rebuild's SHA256SUMS says {built[name]})"
        elif built[name] != r.sum[name]:
            state = f"DIFFERENT (rebuilt {built[name]})"
        elif real is None and files:
            state = absent
        else:
            state = "same" if real is not None else "same (by the rebuild's SHA256SUMS, the file is not here)"
        bad += state.startswith("DIFFERENT")
        print(f"{r.sum[name]}  {name}: {state}")
    for name in sorted(set(built) - set(r.names)):
        bad += 1
        print(f"{built[name]}  {name}: DIFFERENT (not an artefact of the release, listed in the rebuild's SHA256SUMS)")
    ref = os.path.join(out, "reference.json")
    if not there(ref) or open(ref, "rb").read() != open(os.path.join(r.dir, "reference.json"), "rb").read():
        bad += 1
        print("reference.json: DIFFERENT bytes from the signed reference of the release")
    else:
        print("reference.json: byte for byte the signed reference of the release")
    want = sums(os.path.join(r.dir, "x0ne-infer.SHA256SUMS"))
    try:
        got = sums_once(deb_sums)
    except Refused as e:
        got = [("unreadable", str(e))]
    if got == want and len(want) == 1:
        deb = beside(deb_sums, want[0][1])
        real = sha256(deb) if there(deb) else None
        if real is not None and real != want[0][0]:
            state = f"DIFFERENT (the file is {real})"
        elif real is None and files:
            state = absent
        else:
            state = "same" if real is not None else "same (by its SHA256SUMS, the file is not here)"
        bad += state.startswith("DIFFERENT")
        print(f"{want[0][0]}  {want[0][1]}: {state}")
    else:
        bad += 1
        print(f"x0ne-infer package: DIFFERENT (release {want}, rebuilt {got})")
    # Again before the verdict: a make started since took BUILT-FROM away, and one that ended since wrote other sums:
    # what was read here is no build's output.
    for path, before in zip(ended, held):
        built_here(root, path, before)
    said = "the rebuild is the release" if files else "the sums of the rebuild are those of the release"
    print(f"{'compare' if files else 'compare-sums'}: {said if not bad else str(bad) + ' difference(s)'} (x0ne-cvm {version})")
    return 1 if bad else 0


def options(argv):
    o = {"tag": None, "os-repository": None, "os-commit": None, "engine-repository": None, "engine-commit": None, "out": None,
         "engine-fixes": None, "engine-fixes-not-checked": None}
    i = 0
    while i < len(argv):
        k = argv[i][2:] if argv[i].startswith("--") else None
        if k == "engine-fixes-not-checked":
            o[k] = True
            i += 1
            continue
        if k not in o or i + 1 >= len(argv):
            raise Refused(f"option {argv[i][:40]!r}: see the usage at the top of this script")
        o[k] = argv[i + 1]
        i += 2
    if not o["tag"] or not re.match(r"^[A-Za-z0-9._-]{1,100}$", o["tag"]):
        raise Refused("--tag <tag> is required (letters, digits, dot, dash, underscore)")
    if (o["engine-fixes"] is None) == (o["engine-fixes-not-checked"] is None):
        raise Refused("one of --engine-fixes <report of scripts/required-fixes.sh pins> and --engine-fixes-not-checked")
    for side in ("os", "engine"):
        repo, commit = o[f"{side}-repository"], o[f"{side}-commit"]
        if (repo is None) != (commit is None):
            raise Refused(f"--{side}-repository and --{side}-commit go together")
        if repo is not None and not (REPOSITORY.match(repo) and HEX40.match(commit)):
            raise Refused(f"--{side}-repository <owner/name> --{side}-commit <40 hex>")
    return o


def engine_fixes(r, report):
    """What the manifest says of REQUIRED_FIXES in the pinned Engine sources. Never "checked" without the report."""
    if report is None:
        return "not checked"
    m = re.match(r"^engine-fixes (checked|not-checked) ([0-9a-f]{40}) ([0-9a-f]{40}) ([0-9a-f]{64})\n\Z", read(report))
    fixes = re.findall(r'^REQUIRED_FIXES="(.*?)"$', read(os.path.join(r.root, "tests", "pins.sh")), re.M | re.S)
    if len(fixes) != 1 or not m or (m[2], m[3], m[4]) != (r.source["engine"], pin(r.pins, "CVM_ENGINE_TREE_BUILT", HEX40),
                                                          hashlib.sha256(fixes[0].encode()).hexdigest()):
        raise Refused(f"{report}: not a report of scripts/required-fixes.sh pins on the pins and the REQUIRED_FIXES of this checkout")
    as_bash_reads(r.root, {"REQUIRED_FIXES": fixes[0]})
    return m[1].replace("-", " ")


def manifest(root, version, o):
    r = Release(root, version)
    r.checkout_builds_it()
    fixes = engine_fixes(r, o["engine-fixes"])
    if fixes != "checked":
        print("cvm-release-manifest: ENGINE FIXES NOT CHECKED in the sources of the image, and the manifest says so", file=sys.stderr)
    tag = o["tag"]
    if tag == f"cvm-v{version}":
        environment = "production"
    elif re.match(rf"^cvm-v{re.escape(version)}-rc\.[0-9]+$", tag):
        environment = "candidate"
    elif tag.startswith("cvm-v"):
        raise Refused(f"tag {tag}: neither cvm-v{version} nor cvm-v{version}-rc.<n>")
    else:
        environment = "rehearsal"
    ref, s = r.reference, r.source
    for k in ("mrtd", "rtmr0", "rtmr3", "td_attributes"):
        if not isinstance(ref.get(k), dict):
            raise Refused(f"releases/{version}/reference.json: no {k}")
    m = {
        "schema": SCHEMA,
        "release": {"name": tag, "environment": environment},
        "image": {"name": ref["image"].get("name"), "version": version, "gcp_image": ref["image"].get("gcp_image"),
                  "disk_tar_sha256": r.sum[r.names[0]], "uki_sha256": r.sum[r.names[1]],
                  "packages_manifest_sha256": r.sum[r.names[2]]},
        "reference": {"schema": ref.get("schema"), "sha256": r.sum["reference.json"],
                      "signed_by": "the x0ne archive key (reference.json.sig), logged in the x0ne transparency log "
                                   "(reference.json.tlog-proof); this manifest replaces neither"},
        "rtmr1": r.rtmr1,
        "rtmr2": r.rtmr2,
        "tdx_measurement": {"rtmr1": r.rtmr1, "rtmr2": r.rtmr2},
    }
    run = os.path.join(r.dir, "hardware-run.json")
    if os.path.isfile(run):
        h = load_json(run)
        if not (isinstance(h.get("mrtd"), str) and HEX96.match(h["mrtd"])) or h.get("reference_sha256") != r.sum["reference.json"]:
            raise Refused(f"releases/{version}/hardware-run.json: no 96-hex mrtd quoted under this release's reference")
        m["mrtd"] = h["mrtd"]
        m["mrtd_quoted"] = {k: h[k] for k in ("date", "machine_type") if isinstance(h.get(k), str)}
    m["mrtd_policy"] = ref["mrtd"]
    m["rtmr0"] = {"policy": ref["rtmr0"].get("policy"), "see": "reference.json rtmr0: the host firmware's events, one list per machine type"}
    m["rtmr3"] = ref["rtmr3"]
    m["td_attributes"] = ref["td_attributes"]
    m["measurements"] = {"sha256": r.sum["measurements-predicted.json"],
                         "note": "rtmr1 and rtmr2 are the final values predicted at build time from the event log "
                                 "of an earlier boot (cvm/predict_measurements.py); reference.json pins the events"}
    src = {
        "x0ne_os": {"built_as": s["x0ne_os"], "inputs_as": s["x0ne_os_inputs"]},
        "engine": {"built_as": s["engine"], "signed_image_built_from_tree": pin(r.pins, "CVM_ENGINE_TREE_BUILT", HEX40),
                   "published_tree": pin(r.pins, "CVM_ENGINE_TREE", HEX40),
                   "required_fixes_in_signed_image_tree": fixes},
        "debian_snapshot": s["debian_snapshot"],
        "source_date_epoch": s["source_date_epoch"],
        "nvidia": {"repository": pin(r.pins, "NVIDIA_REPO", re.compile(r"^https://[A-Za-z0-9./_-]+$")),
                   "packages_sha256": nvidia_packages(r.pins)},
        "build_images": build_images(root),
    }
    if o["os-repository"]:
        src["x0ne_os"] = {"repository": o["os-repository"], "commit": o["os-commit"], **src["x0ne_os"]}
    if o["engine-repository"]:
        src["engine"] = {"repository": o["engine-repository"], "commit": o["engine-commit"], **src["engine"]}
    m["source"] = src
    m["rebuild"] = (f"make pkg-infer-cuda cvm $(python3 -I scripts/cvm-release-manifest.py vars . {version}) "
                    "ENGINE_TREE=<x0ne-Engine sources>, then scripts/cvm-release-manifest.py compare")
    return json.dumps(m, indent=1, sort_keys=False) + "\n"


def cmd_write(root, version, argv):
    o = options(argv)
    text = manifest(root, version, o)
    if o["out"]:
        with open(o["out"], "w", encoding="utf-8") as f:
            f.write(text)
        print(f"{hashlib.sha256(text.encode()).hexdigest()}  {os.path.basename(o['out'])}")
    else:
        sys.stdout.write(text)
    return 0


def cmd_check(root, version, path, argv):
    o = options(argv)
    want = manifest(root, version, o)
    try:
        with open(path, "rb") as f:
            got = f.read()
    except OSError as e:
        raise Refused(f"{path}: {e}")
    if got == want.encode():
        print(f"check: {path} is the manifest of x0ne-cvm {version} for {o['tag']}")
        return 0
    lines = [(i, a, b) for i, (a, b) in enumerate(zip(got.decode("utf-8", "replace").splitlines(), want.splitlines()), 1) if a != b]
    where = f"line {lines[0][0]}: {lines[0][1].strip()[:120]!r}, recomputed {lines[0][2].strip()[:120]!r}" if lines else "another length"
    print(f"check: {path} is NOT the manifest recomputed from this checkout: {where}")
    return 1


def main(argv):
    try:
        if len(argv) >= 3 and argv[0] == "vars" and len(argv) == 3:
            return cmd_vars(argv[1], argv[2])
        if len(argv) == 5 and argv[0] in ("compare", "compare-sums"):
            return cmd_compare(*argv[1:], files=argv[0] == "compare")
        if len(argv) == 3 and argv[0] == "begin":
            return cmd_begin(argv[1], argv[2])
        if len(argv) == 3 and argv[0] == "end":
            return cmd_end(argv[1], argv[2])
        if len(argv) >= 3 and argv[0] == "write":
            return cmd_write(argv[1], argv[2], argv[3:])
        if len(argv) >= 4 and argv[0] == "check":
            return cmd_check(argv[1], argv[2], argv[3], argv[4:])
    except (Refused, OSError, UnicodeDecodeError) as e:
        # A file that cannot be read is no verdict: exit 1, Python's own on an exception, says two files differ.
        print(f"cvm-release-manifest: {e}", file=sys.stderr)
        return 2
    print(__doc__.split("Run with")[0].rstrip(), file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
