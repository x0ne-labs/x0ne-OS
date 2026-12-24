# x0ne OS: rebuild the confidential VM image

This repository holds the recipe of one image, the confidential VM that runs
x0ne's inference server (`x0ne-infer`) on Google Cloud, on Intel TDX with an
NVIDIA H100, and what it takes to compare a rebuild with the image x0ne
released, byte for byte. The image this tree builds is 0.2.17. The image
itself is not published: this repository holds its signed reference and its
checksums.

We rebuilt it on 2026-12-24 from this recipe and the published sources of
x0ne-Engine, compiled from an empty target directory: the image and its files
are the released ones, byte for byte. That rebuild ran on the machine that
built the release, and reused the release's four build containers and its
downloads (crates, Debian and NVIDIA packages). We have not rebuilt this image
with containers built from nothing, and no other machine has done it yet.

MRTD and RTMR0 to RTMR3 are the registers in which Intel TDX keeps the
measurements of a VM and of its boot; a quote is their signed copy. The UKI is
the one file that holds the kernel, its command line and the initrd.

## What is here

| Path | Content |
|---|---|
| `cvm/` | the image: packages, services, partitions, firewall, and the programs that write its reference and predict its measurements |
| `containers/` | the four build containers, each on a base pinned by digest |
| `scripts/` | the build, the checks it runs, and `cvm-release-manifest.py`, which compares |
| `tests/pins.sh`, `tests/pins-cvm.sh` | the pins: Debian's snapshot, NVIDIA's packages by SHA-256, the Engine's sources by git tree id |
| `releases/0.2.17/` | the released image: its reference and the signature of it, predicted measurements, checksums, and the MRTD one host quoted |
| `docs/` | NVIDIA's binaries one by one, the archive key's fingerprints, how one image follows another |

## Rebuild a released image

It takes an amd64 Linux with rootless podman, git, GNU make, bash, flock
(util-linux) and Python 3.9 or later, and the network to github.com (the
Engine's sources), snapshot.debian.org, deb.debian.org, NVIDIA's repository,
crates.io (`cargo fetch --locked`, each crate held by `Cargo.lock`) and Docker
Hub (base images, by digest).
`scripts/cvm.sh` asks for 150 GiB free under `OUT` (`X0NE_CVM_MIN_FREE_GB=<n>`
for less), and only after the Rust build.

With four CPUs, our rebuild took 7 minutes, containers and downloads already
there. `OUT` ended at 5.5 GiB, and the four containers take about 10 GB. A
first run also pulls NVIDIA's CUDA image (3.7 GB compressed) and prints
nothing while it does. We have only tried podman 5.4.2 on Debian 13.

From a clone of this repository, with `/abs` a directory of yours, given as an
absolute path, and `/abs/out` not there yet, or holding only the NVIDIA
packages described below:

```sh
V=$(sed -n 's/^ImageVersion=//p' cvm/mkosi.conf)
git clone --depth 1 -b "build/cvm-source-$V" https://github.com/x0ne-labs/x0ne-Engine /abs/engine
make pkg-infer-cuda cvm ENGINE_TREE=/abs/engine OUT=/abs/out LOCKDIR=/abs/out/locks SLICE= &&
  python3 -I scripts/cvm-release-manifest.py compare . "$V" /abs/out/cvm /abs/out/cvm-debs/SHA256SUMS
```

The last command compares the rebuild with the release (Compare, below).

`SLICE=` leaves the containers in podman's default cgroup; without it they go
to `x0ne-builds.slice`, a limit of our own machines.

Two of the four build containers also install packages from Debian's current
repositories, which are not pinned: the one that fetches the crates, and the
one that packs `x0ne-infer` into its package. The compilers and the image
builder are pinned whole. `compare` names the files that differ, not the
cause.

With `ENGINE_TREE=`, the build refuses Engine sources whose git tree id is not
`CVM_ENGINE_TREE` (`tests/pins-cvm.sh`). The date of the image and the two
x0ne-OS commit ids come from the release's reference, never from git. The two
ids go into the new reference, not into the image. The Engine commit id that
the server carries is `CVM_ENGINE_COMMIT` (`tests/pins-cvm.sh`), which must be
the one the reference names.

NVIDIA's packages are kept in `OUT/cvm/cache/nvidia`. To build without
NVIDIA's repository, put the 13 packages of the first table of
`docs/third-party.md` there before `make cvm`, and nothing else: each is held
to its pinned SHA-256, and a copy elsewhere under `OUT` is not read.

For x0ne-Engine, the signed reference names a commit that is not public
(`image.source.engine`). What the image takes from it is public: the branch
`build/cvm-source-0.2.17` of the public repository holds 1008 of the commit's
1194 files, each as the commit has it. Their git tree id is `CVM_ENGINE_TREE`
(`247df0f6bce0`, `tests/pins-cvm.sh`), and the released image was built from
that same tree (`CVM_ENGINE_TREE_BUILT`). Without `ENGINE_TREE=`, `make`
builds the commit itself, from a clone that holds it: ours, not yours. The
commit id is then the only check of the sources.

The reference also names a commit of this repository's own history
(`image.source.x0ne_os`), which is not public either. We checked that the
inputs of the image (`scripts/cvm-inputs.sh --paths`) are here as that commit
has them, byte for byte, and that the `Makefile` is that commit's, cut to the
rules this tree keeps. In our rebuild, this tree wrote the signed reference,
byte for byte.

## Compare

`compare` counts the signature file in the hash of the recipe, but does not
verify the signature: a copy of this repository whose recipe and reference
were changed together would pass it. So hold the reference to the x0ne archive
key first, with `$V` as set above (`gpgv` is in Debian's package of that
name):

```sh
gpgv --status-fd 1 --keyring /abs/engine/x0ne-infer/archive-key/x0ne-archive-keyring.gpg \
  "releases/$V/reference.json.sig" "releases/$V/reference.json" |
  grep '^\[GNUPG:\] VALIDSIG .* 4ABAB3DA15976EB6054D030B2467A45BD3127429$' &&
  echo "the x0ne archive key signed this reference"
```

It ends with `the x0ne archive key signed this reference`, and exit status 0;
anything else is a refusal. `gpgv` does not check for an expired or a revoked
key (its manual page says so): that line says which key signed, not that the
key is still good. `gpg --show-keys` on the same keyring, taken from
x0ne-Engine's `main` branch, prints the expiry dates, and a revocation if there
is one.

The keyring comes with the Engine's sources, and a key taken from a repository
proves nothing alone: whoever can change the files can change the key with
them. What counts is the fingerprint in the command. Compare it with the one in
[the attested channel page](https://github.com/x0ne-labs/x0ne-Engine/blob/main/docs/attested-channel.md)
of the public x0ne-Engine. The two repositories belong to the same GitHub
account: that comparison finds a change made here alone, not one made in both.

An equal rebuild then ends with this line, and exit status 0:

```
compare: the rebuild is the release (x0ne-cvm 0.2.17)
```

Before it comes one line per artefact with its SHA-256 and `same`: the image
archive, the UKI, the package manifest, the reference, the predicted
measurements, the `x0ne-infer` package. When one differs, the exit status is 1
and the line names it. Exit status 2 is no verdict: no build that ended wrote
these files, this tree changed since, another build ended during the reading,
or a file cannot be read.

## What an equal rebuild shows, and what it does not

It shows that this recipe gave the bytes of the release, in the environment
where it ran. It does not show that every input was pinned: two of the four
build containers install packages that are not.

`measurements-predicted.json` predicts the image's RTMR1 and RTMR2
(`cvm/predict_measurements.py`). On 2026-12-23 we ran the image on H100 VMs,
and their quotes carried both values; those quotes are not published here. The
two values are then the measurements of an image whose recipe can be read here
and whose server can be read in the Engine's sources.
Debian's and NVIDIA's packages are taken as binaries, except NVIDIA's kernel
modules, which the build compiles.

It does not show:

- That the pinned inputs are sound. The driver's user-space libraries, the GSP
  firmware and cuBLAS are NVIDIA's binaries, without a source here. The
  driver's packages are held to their pinned SHA-256; cuBLAS comes from a CUDA
  image pinned by digest. Debian's packages are those of one snapshot.
- That Debian has nothing newer. The snapshot is of 2026-12-23 and the image
  carries its kernel, linux 6.12.122-1. What Debian published after that
  snapshot is not in the image.
- That a given VM runs this image. That is the attestation's work, each time:
  a verifier holds the RTMR1 and RTMR2 of the VM's quote to the reference.
  MRTD and RTMR0 measure Google's firmware and its configuration, which this
  repository does not build.
- That x0ne signed this reference. That is `releases/0.2.17/reference.json.sig`
  and the `gpgv` command of [Compare](#compare). The signature covers
  `reference.json` alone, which names the image archive by its SHA-256;
  no signature of another file is here. The image archive is not in this
  repository.
  Nothing signs what a build writes: a confidential VM image leaves its build
  unsigned, and x0ne signs its reference afterwards.
- Anything about the confidentiality of the service as a whole: x0ne Engine is
  not end-to-end confidential yet, and its README says what is protected and
  what is not.

## What is not here yet

- The installable system: packages, ISOs, installer, microVM, and their tests.
- The tools that sign a release, and the ceremony of the key.
- The suites that boot the image and try its services. An equal rebuild has
  the same bytes; it does not replay those tests.
- The images before 0.2.17: this tree holds one release, and builds that one.

Some comments here name files of these parts.

## Tests

`make test-cvm-rebuild` builds nothing and needs no container: a git clone of
this repository, bash, git, make, tar, Python 3.9 or later, gpgv, flock
(util-linux) and dpkg-query (dpkg), and gpg for one test, which it skips
without. It checks the release against this tree, the signature of its
reference, the release manifest, the rules of the workflows, and the program
that checks the Engine's sources, on sources made for the test.

`.github/workflows/cvm-release.yml` is written to do the rebuild twice on
GitHub-hosted runners, on a signed tag, and to compare. Its last job, which
would sign the release manifest with Sigstore, is off. The workflow has not
run yet.

Apache-2.0 (`LICENSE`, `NOTICE`). Vulnerabilities: `SECURITY.md`.
