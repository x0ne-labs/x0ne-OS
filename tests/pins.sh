# Image pins (digests recorded 2026-10-09; debian trixie-slim of 2026-10-05). Sourced by the test runners.
SLIM=docker.io/library/debian:trixie-slim@sha256:918311b7b6c4c6f68b232ba516584925f6c78ad82b6fd534b98979df6438e483
PYIMG=docker.io/library/python:3.12@sha256:2b832804ed5b6542d3b23b4f8587aa4f99685bc917e6bdef4ea74e3ce4b91b6c
SYFT=docker.io/anchore/syft@sha256:3eb5379ba7b409c3f4069b686110527af0c47df993fa5c10d13e7cf34f49b1aa
GRYPE=docker.io/anchore/grype@sha256:7bb1480f73d9a23b8e6137669c9b780389492778dc2da5c818d0add7e828ed45
GITLEAKS=docker.io/zricethezav/gitleaks@sha256:b109bc5f8f76a38196a3e413704fc5b9e3c32360bce4e4b603bd6f45b3721dbb

# Pins (Engine 0.2.0-beta.7, the head of the public repository's main branch, recorded 2026-11-18;
# the binaries stripped by its ci/strip-release.sh). x0ne-engine, x0ne-engine-cloud, x0ne-engine-proxy and the CPU
# x0ne-infer are built from this commit only. It has no lab server: x0ne-infer-lab (x0ne-engine-lab, edge only,
# NOT CONFIDENTIAL) is built from LAB_ENGINE_COMMIT below (scripts/pkg-engine-lab.sh).
# No Harness pin: the Harness is not in the x0ne
# apt repository (0.2), and nothing here builds it. The Engine pin serves sharded models on the served digest
# v2, boots the image of the relay's reference (up and run; the default image is only the fallback), guards the run-fixtures
# overwrite and verifies NRAS tokens under the pinned intermediates 004 (RSA) and 005 (P-384), on the client and in
# the TD; its relay and SDK admit an image reference only with RTMR0 pinned (rtmr0.policy gce-endorsed, 104 otherwise).
# It pins no archive key (archive_key::RELEASE is None): its release relay refuses every reference with 99.
ENGINE_COMMIT=2aea341c48958ddf2f215a4d02d1b7c69ea92bd3
# Security fixes every Engine build must contain: "<engine|engine-client> <commit> <subject>".
# scripts/required-fixes.sh checks the pins and the commit recorded in each native .deb (merge-base
# --is-ancestor) before make repo and release-resign; one missing fix stops both (exit 2). engine-client: a fix of
# x0ne-engine, x0ne-engine-cloud or x0ne-engine-proxy, required of ENGINE_COMMIT and the x0ne-engine .deb only:
# the x0ne-infer of CVM_ENGINE_COMMIT ships none of those binaries (since 2026-10-18 that commit holds them all).
# The eight engine lines name each fix by a public commit that carries them all (5e27b6bc, an ancestor of
# ENGINE_COMMIT), then by its own commit of the history before publication: ENGINE_COMMIT holds each by the first,
# CVM_ENGINE_COMMIT (tests/pins-cvm.sh, not in the public repository: the x0ne-infer of the CVM image) must hold
# each by the second, and so must the record of an x0ne-engine-lab .deb (LAB_ENGINE_COMMIT). scripts/repin-public.sh folds them into
# one line again when it moves that pin to a public commit.
# After the ceremony (docs/release-key.md), the Engine commit of scripts/pin-archive-key.sh joins the list, so that an
# x0ne-engine built before it (its relay refuses every reference, 99) stops make repo and release-resign:
#   engine-client <pin commit, 40 hex> archive_key: pin the x0ne archive key
REQUIRED_FIXES="
engine 5e27b6bcd1972ced63c73ceeeb9c48d55610b446,e2a91afd864b9ae8a65be623d3be32f73da76b0b,978b11656a58ef992e1db41d239887715aef87fb Cargo.lock: rustls 0.23.45 -> 0.23.46
engine 5e27b6bcd1972ced63c73ceeeb9c48d55610b446,823d6b4514864b81ae8a89019f6802c55358d889 Bound TD TLS handshakes; check Host on the plain-HTTP servers
engine 5e27b6bcd1972ced63c73ceeeb9c48d55610b446,c9ca46024a2b50bc082b76dbc2c8911be784c837 TD handshakes: leave the table before counting a timeout
engine 5e27b6bcd1972ced63c73ceeeb9c48d55610b446,38690459f72e04d143262b3573f856311dc1d600,c1bc5ebfc0f9ba606d5aeeee9fe27d838f2409cb x0ne-infer: take the environment key through an unsafe fn
engine 5e27b6bcd1972ced63c73ceeeb9c48d55610b446,76c92efbf04feedef37ec86a724173463c9aecff Serve sharded models as published: digest v2, mapped shards
engine 5e27b6bcd1972ced63c73ceeeb9c48d55610b446,278553cdac0237c796281006531deccfa4f80b40 The client sees the TD's context bound; up --model qwen3:32b
engine 5e27b6bcd1972ced63c73ceeeb9c48d55610b446,77c417e88849d86e054d6d7b5acc481394be6356 nras: pin GPU Intermediate 005 (P-384) next to 004 (RSA)
engine 5e27b6bcd1972ced63c73ceeeb9c48d55610b446,25a58ebf05900149102ff2ef370686ad07aa3e3c nras: pin each intermediate's whole certificate, not only its key
engine-client 5e27b6bcd1972ced63c73ceeeb9c48d55610b446 Public x0ne Engine commit: carries the 7 client fixes required before publication
"
# Oldest kernel the CVM image may carry, in dpkg's order: the image takes the kernel of CVM_SNAPSHOT
# (tests/pins-cvm.sh), so a snapshot older than a kernel security fix builds without a word. 6.12.122-1 (DSA-6716-1,
# with DSA-6688-1 in 6.12.121-1) follows 6.12.118-1 (DSA-6652-1, 2026-11-22): privilege escalation, denial of service or
# information leaks. One of them, CVE-2026-139100, is an out-of-bounds write in the merging of received TCP segments,
# which the host feeds in a confidential VM. Before them, 6.12.113-1
# (DSA-6568-1, 2026-10-16) fixed CVE-2026-98432, a use-after-free of the IPv4 options of a TCP connection request
# that whoever sends packets to a listening port can reach: for a confidential VM, the host. Checked on the image's
# manifest by tests/cvm-kernel-floor.py (make test-cvm). Not an image pin: raising it leaves the image unchanged.
# The same floor holds the live ISO (its SBOM and the kernel it runs) and the system the installer writes (every
# kernel package left, and the kernel of the first boot), which take the kernel of ISO_SNAPSHOT (Makefile):
# tests/iso-kernel-floor.py, run by make test-iso and make test-installer-auto.
KERNEL_MIN_VERSION=6.12.122-1
# ISO_SNAPSHOT (Makefile) and the kernel its trixie-security index gives, written here by whoever moves the snapshot.
# make test-repin refuses a floor above that kernel, or a snapshot moved without this line, before any ISO is built
# (2026-12-07: the floor rose to 6.12.118-1 and the snapshot stayed at 6.12.117-1 until 2026-12-22). The kernel of a
# built ISO is read by the two suites above, not here.
ISO_SNAPSHOT_KERNEL="20261222T000000Z 6.12.122-1"
# Oldest openssl the CVM image may carry, in dpkg's order, for libssl3t64, openssl and openssl-provider-legacy (one
# source package): the image takes them from CVM_SNAPSHOT without a version, as it takes the kernel. 3.5.10-1~deb13u1
# (DSA-6682-1, 2026-12-04) fixes 13 CVEs: denial of service or information disclosure. Checked on the image's
# manifest by tests/cvm-package-floor.py (make test-cvm). Not an image pin: raising it leaves the image unchanged.
OPENSSL_MIN_VERSION=3.5.10-1~deb13u1
# The relay's check of a signed image reference (x0ne-Engine openpgp.rs and archive_key.rs), built alone by
# make reference-verify for scripts/dist-verify.sh: ENGINE_COMMIT, which carries the check into the release.
REFERENCE_VERIFY_ENGINE_COMMIT=2aea341c48958ddf2f215a4d02d1b7c69ea92bd3
# x0ne-infer-lab, the binary of x0ne-engine-lab (edge only, NOT CONFIDENTIAL; scripts/pkg-engine-lab.sh): the Engine
# commit of 2026-10-31, the last pin that holds the lab server. A pin of its own since 2026-11-19: neither
# ENGINE_COMMIT nor CVM_ENGINE_COMMIT (image 0.2.11) has the not-confidential feature or the x0ne-infer-lab binary.
# Not in the public repository, and scripts/repin-public.sh leaves it: the package says it comes from a commit
# that is not published (tests/lab-signal-tests.sh). Not an input of the CVM image.
LAB_ENGINE_COMMIT=f6c5a630a239cedce4941306e3df5fdddfffff37
# Rust build image (make rust-image): containers/Containerfile.rust-build, rust 1.98.1 on bookworm pinned by digest,
# with git, g++, pkg-config and libssl-dev. The Makefile and the test suites read this name.
RUSTIMG=localhost/x0ne-os-rust-build:1.98.1
# CUDA build image of the CVM image's x0ne-infer (make cuda-build-image), named by the CUDA and Rust versions of
# containers/Containerfile.cuda-build, which pins both by digest: the Makefile and the test suites read this name.
CUDAIMG=localhost/x0ne-os-cuda-build:13.2.1-rust1.98.1
# Google Cloud apt signing key ("Artifact Registry Repository Signer"), read from a Debian host's
# /usr/share/keyrings/cloud.google.gpg on 2026-10-12. Vendored as packages/files/x0ne-gcloud-repo/cloud.google.pubkey.
GOOGLE_APT_KEY_FPR=35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3
# The CVM image's pins, in a file of their own: its commits date the image (scripts/cvm-inputs.sh), a
# commit of the pins above leaves the image unchanged.
. "$(dirname "${BASH_SOURCE[0]}")/pins-cvm.sh"
