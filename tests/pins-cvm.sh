# Pins of the CVM image (make pkg-infer-cuda, make cvm), sourced by tests/pins.sh. An input of the image:
# a commit here moves its SOURCE_DATE_EPOCH (scripts/cvm-inputs.sh). The Engine and Harness pins of the
# release, REQUIRED_FIXES and the relay's check stay in tests/pins.sh: changing them leaves the image unchanged.
# The CVM image's x0ne-infer (make pkg-infer-cuda): an Engine commit of 2026-12-23, the head of its main branch on
# 2026-12-23, pinned that day for image x0ne-cvm 0.2.17. It asks NVIDIA's attestation service (NRAS) for claims
# 4.0: x0ne-infer of image 0.2.16, built from the head of that branch on 2026-12-23, asks for 3.0 and refuses its own
# GPU proof with the driver 595.112.13 (NRAS error 4024, one H100, 2026-12-23). It serves gpt-oss:120b (one answer at
# a time, whole, 2048 tokens of context, prefill passes of 128 positions by default) beside the Qwen3 models and
# ministral3:14b, and holds serde_json 1.0.157 (against RUSTSEC-2026-0650 and RUSTSEC-2026-0649). Image 0.2.15 was
# built from the head of that branch on 2026-12-17, image 0.2.14 from an Engine commit of 2026-12-08: the pin of images
# 0.2.12 and 0.2.13 (2026-12-06) plus serde_json 1.0.157 alone. All descend from the pin of image 0.2.11; this one
# exits 107 when the egress socket accepts no connection, holds no queue in the TD (a busy model answers 503 at once)
# and pins the archive key for the relay.
# It serves on x0ne Core (cubins, no PTX: scripts/check-cuda-binary.sh), signs a usage record next
# to a sealed answer and, in a release build, refuses the reference of every image before 0.2.10 (its
# MIN_IMAGE_VERSION). Images 0.2.8 and 0.2.10 were built from an Engine of 2026-10-31, before x0ne Core.
# This pin is not ENGINE_COMMIT (tests/pins.sh), the head of the public repository's main branch, and this commit
# is not in the public repository: a clone of it cannot give the sources by this commit, nor prove that they hold the
# Engine fixes REQUIRED_FIXES names one by one (make required-fixes says so). The image is rebuilt from the published
# sources instead, by their tree id (CVM_ENGINE_TREE, below). scripts/repin-public.sh moves it to the
# public commit with the two other Engine pins. Stripped by its ci/strip-release.sh; cuda and nvml features for
# the H100 (compute capability 90).
# Built in containers/Containerfile.cuda-build (rust:1.98.1-slim-bookworm toolchain on nvidia/cuda:13.2.1-devel-ubuntu24.04,
# digests in that file).
CVM_ENGINE_COMMIT=47de390e03b3f07d6d3725119cd07cfb81872dbc
# The same sources as plain files (make pkg-infer-cuda ENGINE_TREE=<directory>), for whoever has no clone holding
# that commit: the git tree id of what x0ne-Engine's publication export keeps of it (1008 files). The export step
# refuses any other bytes, and the commit id above then only names them, in the binary's --version and in the
# package version. scripts/repin-public.sh does not move this pin: with a new commit, set it to that commit's tree.
# CVM_ENGINE_TREE is the published tree, the only one ENGINE_TREE= takes. CVM_ENGINE_TREE_BUILT is the tree the image is
# built and signed from, a part of CVM_ENGINE_COMMIT as it is (scripts/required-fixes.sh checks that). For images 0.2.16
# and 0.2.17 they are one tree. For 0.2.15 they were two: comments, documentation and the reasons of ignored tests were
# reworded before publication, and only the rebuild of the image tied them (scripts/cvm-release-manifest.py compare).
CVM_ENGINE_TREE=247df0f6bce076875a1593328f86c6c63082d5ff
CVM_ENGINE_TREE_BUILT=247df0f6bce076875a1593328f86c6c63082d5ff
CVM_CUDA_COMPUTE_CAP=90
# x0ne-infer's kernels are x0ne Core's cubins, no PTX (scripts/check-cuda-binary.sh): it needs a cubin for
# CVM_CUDA_COMPUTE_CAP, and the driver JIT-compiles nothing. CVM_PTX_ISA_MAX (candle's PTX, 9.2) is gone, 2026-11-04.
# Debian snapshot of every package of the image and of its builder. 20261223T000000Z, chosen on 2026-12-23: the newest
# midnight snapshot, whose trixie-security (snapshot of 2026-12-22 18:33 UTC) carries linux 6.12.122-1 (DSA-6716-1; with
# it 6.12.121-1, DSA-6688-1). 20261207T000000Z (images 0.2.13 to 0.2.15) gave linux 6.12.118-1 (DSA-6652-1): DSA-6688-1
# came out later that day. openssl is 3.5.10-1~deb13u1 (DSA-6682-1) in both.
# 20261114T000000Z (images 0.2.10 to 0.2.12, trixie-security of 2026-11-13 21:20:35 UTC) gave linux 6.12.117-1 and
# openssl 3.5.7-1~deb13u3; 20261010T000000Z gave 6.12.111-1, older than the fix of CVE-2026-98432 (6.12.113-1,
# DSA-6568-1). tests/cvm-tests.sh holds the image's kernel to KERNEL_MIN_VERSION and its openssl to
# OPENSSL_MIN_VERSION (tests/pins.sh).
CVM_SNAPSHOT=20261223T000000Z
# NVIDIA debian13 CUDA repository, driver 595.112.13-1, against CVE-2026-65152 (595.91.07 has it). Index of
# 2026-12-17, its signature checked with gpgv on 2026-12-22 (Kitmaker key, Debian 13 Trixie). Each .deb is pinned by
# SHA-256 below: the repository has no snapshots.
NVIDIA_REPO=https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64
NVIDIA_REPO_KEY_FPR=02182E60104FCDC26EAE1B8597A5D4CB8793F200  # public key fingerprint, gitleaks:allow
# Build-time only (DKMS, never in the image): dkms, nvidia-kernel-open-dkms.
NVIDIA_BUILD_DEBS="
dkms_3.4.3-1_all.deb c79991a6bd615989ef4c0c58064c38f390c9a941b6be22867d55b41a5e981164
nvidia-kernel-open-dkms_595.112.13-1_amd64.deb 4583d265a878c743f89baff901c6470c1ec060b7c166bfe83739159c530417ae
"
# Shipped in the CVM image.
NVIDIA_RUNTIME_DEBS="
firmware-nvidia-gsp_595.112.13-1_amd64.deb 33d967b6f6200a28bdfec170b89674eb5de44b91101cbf4a70112494495c6106
libcuda1_595.112.13-1_amd64.deb f23a631b5aa61c13f34f1f8c9af1c46538ccd8429c6ce823f030e114e50711c5
libnvidia-cfg1_595.112.13-1_amd64.deb 0077d07325f1a883770476c43b301ab943d4d73194c60d0887774896adbb7204
libnvidia-gpucomp_595.112.13-1_amd64.deb dafaf2263083f61e2758d0390d6fde7bf1da89795936aa7ba7a8f2fc4ee1b55c
libnvidia-ml1_595.112.13-1_amd64.deb 2b6362df6c5d350c549294a3a0953d2eaf36c72f0fb7478deb8c0ab467e39efc
libnvidia-nvvm4_595.112.13-1_amd64.deb 1afbafc0eac988d70a012b34e4a9aaa01ee0c01dd201f16d7d290175204d5bc0
libnvidia-pkcs11-openssl3_595.112.13-1_amd64.deb 35ba0dfd3b86415c4312c8167857df095c5385cf7e7d18804a0f8c7444f12d21
libnvidia-ptxjitcompiler1_595.112.13-1_amd64.deb 67ffaef18e3ed88f55cbdd29b5491d0e4d0e6c1f2afe117d5eb5808b5a49aa65
nvidia-kernel-support_595.112.13-1_amd64.deb 6f3e844380363b111cc995f48861c2b120f08d4d193b93500037cfd949a4570c
nvidia-modprobe_595.112.13-1_amd64.deb ecb178dd79cbbf75a8ab717667425a1c99bf2544bbed9b75cc8bd98bab57f4a5
nvidia-persistenced_595.112.13-1_amd64.deb a4d39199c92e9a27b7a6a8b64f9847cc19f6fef2d59b810f26ef370c6fbc875b
"
# GCE confidential-computing root, https://pki.goog/cloud_integrity/GCE-cc-tcb-root_1.crt (DER, 1570 bytes, 2026-10-12).
GCE_TCB_ROOT_SHA256=e876bc6978bf4f3da445f98a0a82363c8c0bae5a1fc033c6df65846a6cb0f18c
GCE_TCB_ROOT_SPKI_SHA256=910dcbe4b31f3d98d5179dca3b988611bb4b0cf9bc9e0ae8f23e411719544f1c
# RTMR0 on GCE TDX (reference.json, policy gce-endorsed): the SHA-384 the firmware logs for its configuration volume
# (EV_EFI_PLATFORM_FIRMWARE_BLOB2, the second RTMR0 event), the slot firmware:cfv the Engine fills from the endorsed
# firmware (x0ne-infer/src/reference.rs). cvm/reference.py checks it.
# The a3-highgpu-1g hosts changed firmware between 2026-10-30 and 2026-11-26. Two RTMR0 events moved: the first (the
# TD HOB) from 12bbd86d... to 7a69d1e3..., and this one from 4e1221cf... to 1b0f9128.... They changed again between
# 2026-12-19 and 2026-12-23 (MRTD 8feb9ece... to 8fd75eca...): this one to ff46b9e8..., and the three ACPI events
# (9 to 11). The reference lists the events of the two boots of 2026-12-23 (tests/fixtures/cvm); under an older list
# the relay refuses the host (exit 65). The digests of the two firmwares before it, _2026_10 and _2026_11, serve the
# prediction tests, which still replay their boots (tests/cvm-predict-check.py).
GCE_FIRMWARE_CFV_SHA384=ff46b9e8ffb8ef8657e2004db29aba1364edcb33beddf4ac43fd6eb938019473aa887f83b28bae688fa796031bafdeb7
GCE_FIRMWARE_CFV_SHA384_2026_11=1b0f9128a714869da1b6e8082d41f37f37f0f1f98b56eeb9074df94707a5994f0e9e8fe80725580274724ae6c179a1fb
GCE_FIRMWARE_CFV_SHA384_2026_10=4e1221cf6f7815beec39a994bff99142ed305210e2735b1134fc8ef363923cbdcca91fa71e2e25ee8e689fb7d2c075bf
