# From one confidential VM image to the next

What changes in this repository when a new confidential VM image replaces the one in service, and in which order.
It is two commits: the pins, before the image is built; the release directory, after. `scripts/cvm-inputs.sh
--paths` lists the inputs that date the image. The build also runs or reads the `Makefile`,
`containers/Containerfile.rust-build`, `scripts/check-cuda-binary.sh`, `scripts/check-dlopen-names.sh`,
`scripts/cvm-engine-tree.py`, `scripts/cvm-release-manifest.py`, `scripts/podman-root/podman`, `tests/pins.sh` and
`tests/pins-gpu.sh`, which that list leaves out: what shows that a change of theirs moves no byte is a rebuild and
`compare`, not the list.

## 1. The pins, before the build

| File | Line | Becomes |
|---|---|---|
| `cvm/mkosi.conf` | `ImageVersion=` | the new version |
| `tests/pins-cvm.sh` | `CVM_ENGINE_COMMIT=` | the x0ne-Engine commit the image serves |
| `tests/pins-cvm.sh` | `CVM_ENGINE_TREE=` | the git tree id of the Engine's sources as they are published, the only ones `ENGINE_TREE=` takes; `python3 -I scripts/cvm-engine-tree.py <directory> <id>` checks it on the raw bytes |
| `tests/pins-cvm.sh` | `CVM_ENGINE_TREE_BUILT=` | the git tree id of the sources the image is built from, files of that commit as they are; the same id when they are published unchanged |
| `tests/pins-cvm.sh` | `CVM_SNAPSHOT=` | only when Debian's packages must move; `KERNEL_MIN_VERSION` and `OPENSSL_MIN_VERSION` (`tests/pins.sh`) follow a security fix |
| `tests/pins-cvm.sh`, `docs/third-party.md` | `NVIDIA_*_DEBS` | only when the driver moves |
| `CHANGELOG.md` | | one entry |

The image has no release yet, so `make` dates it by this commit (`make cvm-inputs`). Until step 3 the tests `rel_*`
and `man_*` of `make test-cvm-rebuild` fail: the tree pins an image whose release is not there. The two commits
stay on a branch and reach the main branch together.

## 2. Build, sign, run

1. `make pkg-infer-cuda cvm ENGINE_GIT=<a clone that holds CVM_ENGINE_COMMIT>` on the commit of step 1.
   `out/cvm/` holds the image archive, the UKI, the package manifest, `reference.json`,
   `measurements-predicted.json` and `SHA256SUMS`; `out/cvm-debs/SHA256SUMS` names the `x0ne-infer` package.
2. `reference.json` is signed with the x0ne archive key (`docs/release-key.md`) and entered in x0ne's transparency log
   ([the Engine's page](https://github.com/x0ne-labs/x0ne-Engine/blob/main/docs/cloud.md#the-transparency-log)); the
   proof is not in this repository. The file must not change afterwards, by one byte.
3. The image runs on hardware once; the host's quote gives the MRTD.
4. The Engine's sources of the image go to the branch `build/cvm-source-<version>` of the public Engine repository. Their
   tree id is `CVM_ENGINE_TREE`. In a clone that holds `CVM_ENGINE_COMMIT` and the tree the image was built from,
   `ROOT=. ENGINE_GIT=<clone> bash scripts/required-fixes.sh pins` ties `CVM_ENGINE_TREE_BUILT` to the commit: every
   file of that tree is a file of the commit, as it is. It does not read a published tree that differs: what ties
   that one is the rebuild of step 4 and `compare`, and the README says how the two differ. In a clone that lacks the
   commit or the tree, as a clone of the public Engine does, the summary names `CVM_ENGINE_TREE_BUILT` after
   `not checked:`. A `--depth 1` clone lacks the commits of `REQUIRED_FIXES` (`tests/pins.sh`) and is refused.

## 3. The release directory, after the build

`releases/<version>/`, seven files:

| File | Taken from |
|---|---|
| `reference.json` | `out/cvm/`, the signed file byte for byte |
| `reference.json.sig` | the detached signature of step 2, binary; the README's `gpgv` command must accept it |
| `measurements-predicted.json` | `out/cvm/` |
| `SHA256SUMS` | `out/cvm/`: the image archive, the UKI, the package manifest, the reference, the measurements, in that order |
| `x0ne-cvm-<version>.manifest.json` | `out/cvm/` |
| `x0ne-infer.SHA256SUMS` | `out/cvm-debs/SHA256SUMS` |
| `hardware-run.json` | written by hand: `date`, `machine_type`, `mrtd`, and `reference_sha256`, the SHA-256 of `reference.json` |

From this commit on, `make` takes the image's date and the two x0ne-OS commit ids of the new reference from that
reference, never from git: a later commit of an input no longer moves them.

## 4. Checks, in this order

```sh
make test-cvm-rebuild                                           # the release holds together; this tree pins it
python3 -I scripts/cvm-release-manifest.py vars . <version>     # the date and the x0ne-OS commit ids a rebuild takes
```

Then the rebuild of the README (Rebuild a released image), from a copy of the tree without `.git` and the
Engine's sources as plain files: `compare` must end with `compare: the rebuild is the release (x0ne-cvm <version>)`.
Last, a signed tag `cvm-v<version>-rc.<n>` runs `.github/workflows/cvm-release.yml`: two builds on GitHub-hosted
runners, compared with each other and with the release. That workflow has not run yet.

## The last release

| Image | Debian snapshot | Hardware run |
|---|---|---|
| 0.2.17 | 20261223T000000Z | 2026-12-23, a3-highgpu-1g |

Its Engine commit is `image.source.engine` of its reference.

For 0.2.17 the two tree ids are one: the image was built from the tree that is published.
