# Third-party binaries

Two images of x0ne OS run on NVIDIA cards and hold binaries that come without a source: the
confidential VM image (H100) and the GPU microVM image. No NVIDIA binary is provided here; each builder downloads
them and accepts their licenses. This project is not affiliated with NVIDIA.

The public x0ne-OS repository builds the confidential VM image only; the GPU microVM table is here for its pins
(`tests/pins-gpu.sh`).

The confidential VM build checks each NVIDIA `.deb` against its SHA-256 (`tests/pins-cvm.sh`), and takes cuBLAS from a
CUDA image pinned by digest (`containers/Containerfile.cuda-build`). The GPU microVM table gives its pins
(`tests/pins-gpu.sh`), no more. `make test-cvm-rebuild` holds this page to those pins. The license column gives the
main license in each package's own copyright file, read on 2026-12-22; that file can name others for some parts. It
is not legal advice. Nothing else in this repository comes from NVIDIA, except the clauses of its CUDA Toolkit EULA
that `scripts/pkg-infer-cuda.sh` quotes.

NVIDIA's apt repository for Debian 13 (`NVIDIA_REPO`) keeps no snapshot: a version NVIDIA withdraws can no longer
be downloaded, and an image that pins it can no longer be rebuilt from there.

## Confidential VM image

| Component | Version | In the image | URL | SHA-256 | License |
|---|---|---|---|---|---|
| `dkms` | 3.4.3-1 | no, build only | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/dkms_3.4.3-1_all.deb | `c79991a6bd615989ef4c0c58064c38f390c9a941b6be22867d55b41a5e981164` | GPL-2+ |
| `nvidia-kernel-open-dkms` | 595.112.13-1 | no, build only | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/nvidia-kernel-open-dkms_595.112.13-1_amd64.deb | `4583d265a878c743f89baff901c6470c1ec060b7c166bfe83739159c530417ae` | MIT / GPLv2 (dual) |
| `firmware-nvidia-gsp` | 595.112.13-1 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/firmware-nvidia-gsp_595.112.13-1_amd64.deb | `33d967b6f6200a28bdfec170b89674eb5de44b91101cbf4a70112494495c6106` | NVIDIA Driver License Agreement |
| `libcuda1` | 595.112.13-1 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/libcuda1_595.112.13-1_amd64.deb | `f23a631b5aa61c13f34f1f8c9af1c46538ccd8429c6ce823f030e114e50711c5` | NVIDIA Driver License Agreement |
| `libnvidia-cfg1` | 595.112.13-1 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/libnvidia-cfg1_595.112.13-1_amd64.deb | `0077d07325f1a883770476c43b301ab943d4d73194c60d0887774896adbb7204` | NVIDIA Driver License Agreement |
| `libnvidia-gpucomp` | 595.112.13-1 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/libnvidia-gpucomp_595.112.13-1_amd64.deb | `dafaf2263083f61e2758d0390d6fde7bf1da89795936aa7ba7a8f2fc4ee1b55c` | NVIDIA Driver License Agreement |
| `libnvidia-ml1` | 595.112.13-1 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/libnvidia-ml1_595.112.13-1_amd64.deb | `2b6362df6c5d350c549294a3a0953d2eaf36c72f0fb7478deb8c0ab467e39efc` | NVIDIA Driver License Agreement |
| `libnvidia-nvvm4` | 595.112.13-1 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/libnvidia-nvvm4_595.112.13-1_amd64.deb | `1afbafc0eac988d70a012b34e4a9aaa01ee0c01dd201f16d7d290175204d5bc0` | NVIDIA Driver License Agreement |
| `libnvidia-pkcs11-openssl3` | 595.112.13-1 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/libnvidia-pkcs11-openssl3_595.112.13-1_amd64.deb | `35ba0dfd3b86415c4312c8167857df095c5385cf7e7d18804a0f8c7444f12d21` | NVIDIA Driver License Agreement |
| `libnvidia-ptxjitcompiler1` | 595.112.13-1 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/libnvidia-ptxjitcompiler1_595.112.13-1_amd64.deb | `67ffaef18e3ed88f55cbdd29b5491d0e4d0e6c1f2afe117d5eb5808b5a49aa65` | NVIDIA Driver License Agreement |
| `nvidia-kernel-support` | 595.112.13-1 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/nvidia-kernel-support_595.112.13-1_amd64.deb | `6f3e844380363b111cc995f48861c2b120f08d4d193b93500037cfd949a4570c` | NVIDIA Driver License Agreement |
| `nvidia-modprobe` | 595.112.13-1 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/nvidia-modprobe_595.112.13-1_amd64.deb | `ecb178dd79cbbf75a8ab717667425a1c99bf2544bbed9b75cc8bd98bab57f4a5` | Expat (MIT) |
| `nvidia-persistenced` | 595.112.13-1 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/nvidia-persistenced_595.112.13-1_amd64.deb | `a4d39199c92e9a27b7a6a8b64f9847cc19f6fef2d59b810f26ef370c6fbc875b` | Expat (MIT) |
| CUDA toolkit image `nvidia/cuda` | 13.2.1-devel-ubuntu24.04 | no, build only | docker.io/nvidia/cuda:13.2.1-devel-ubuntu24.04 | `0e1f7b8e96fa9ec5e36d4709a38c62df7b5665977446081811c12b8234d874bf` (image digest) | NVIDIA CUDA Toolkit EULA |
| cuBLAS: `libcublas.so.13`, `libcublasLt.so.13` | package `libcublas-13-2` of that image | yes, in the `x0ne-infer` package | copied from the image above | the image digest above | NVIDIA CUDA Toolkit EULA, quoted in the `x0ne-infer` package's copyright file |

The two build-only packages compile the open kernel modules (DKMS) and never reach the image; the modules they compile
do. The image keeps the copyright file of each package above but `dkms` (build only), that of the modules
included, under `/usr/share/x0ne-nvidia-copyright`, and the license of cuBLAS in `/usr/share/x0ne-infer/copyright`.
The image archive holds NVIDIA's binaries, and the `x0ne-infer` package the two cuBLAS libraries: neither is
published from this repository.

## GPU microVM image

| Component | Version | In the image | URL | SHA-256 | License |
|---|---|---|---|---|---|
| `nvidia-kernel-open-dkms` | 615.71.09-2 | no, build only (module source) | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/nvidia-kernel-open-dkms_615.71.09-2_amd64.deb | `5d49df263cf077dce2cbe97248e4aa32be1eba32ff16c0424fc80ed92b320602` | MIT / GPLv2 (dual) |
| `firmware-nvidia-gsp` | 615.71.09-2 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/firmware-nvidia-gsp_615.71.09-2_amd64.deb | `2f72dd12294aba56fc26ab46f61c6df0bdb403300bb12f80312ad7fd60268506` | NVIDIA Driver License Agreement |
| `libcuda1` | 615.71.09-2 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/libcuda1_615.71.09-2_amd64.deb | `75643aab978f99c52d6e8e40ac28dd56182ca187d2dc1de581e755ac2ecd10c6` | NVIDIA Driver License Agreement |
| `libnvidia-cfg1` | 615.71.09-2 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/libnvidia-cfg1_615.71.09-2_amd64.deb | `93b96b584df7e9660887fe6a89031d66c253b16d79c283adea96e833733c63e4` | NVIDIA Driver License Agreement |
| `libnvidia-gpucomp` | 615.71.09-2 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/libnvidia-gpucomp_615.71.09-2_amd64.deb | `d7d50072a808ad36a38393cc593c4fc5547e2a7fe9ae65a09784c0f8ab0edb46` | NVIDIA Driver License Agreement |
| `libnvidia-ml1` | 615.71.09-2 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/libnvidia-ml1_615.71.09-2_amd64.deb | `737b4ee1b3eb66c695948bad3d7c2bb72c1cfdb7a02e3f5e1e1f7a3576d1913e` | NVIDIA Driver License Agreement |
| `libnvidia-nvvm4` | 615.71.09-2 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/libnvidia-nvvm4_615.71.09-2_amd64.deb | `04fdd70949818d170ff8dd8d1e0a6a48e44f9e0f18cfe33d563a91d40f9847c0` | NVIDIA Driver License Agreement |
| `libnvidia-pkcs11-openssl3` | 615.71.09-2 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/libnvidia-pkcs11-openssl3_615.71.09-2_amd64.deb | `3a1a8edf0c2e41d399b82be2bed87c223d2454b24d0d4d08a7790c1a56124a58` | NVIDIA Driver License Agreement |
| `libnvidia-ptxjitcompiler1` | 615.71.09-2 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/libnvidia-ptxjitcompiler1_615.71.09-2_amd64.deb | `75dcc79e5da85687f997eecf8c607b8c7127997dfe13b48d655f4cc2941fae15` | NVIDIA Driver License Agreement |
| `nvidia-kernel-support` | 615.71.09-2 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/nvidia-kernel-support_615.71.09-2_amd64.deb | `3d03ebd1318fa1adb9832183612c2d921b6cc0346b47b33583734f7f3675da3d` | NVIDIA Driver License Agreement |
| `nvidia-modprobe` | 615.71.09-2 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/nvidia-modprobe_615.71.09-2_amd64.deb | `ef6624abccd8d15e156b3c05fe987e23087c1e2f696104b97a9bb428b21fead0` | Expat (MIT) |
| `nvidia-persistenced` | 615.71.09-2 | yes | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/nvidia-persistenced_615.71.09-2_amd64.deb | `cf621edeab7b3f4be67c6adc8f01880a2f25dbf4d2fb3557b3a1f096728f667e` | Expat (MIT) |
| `nvidia-driver-cuda` | 615.71.09-2 | one file, `/usr/bin/nvidia-smi` | https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/nvidia-driver-cuda_615.71.09-2_amd64.deb | `c718851825f094bd1591503ebe857d01b4445e38d483cf08cbdf0bee77a1fe11` | NVIDIA Driver License Agreement |
| CUDA runtime: `libcudart.so.13`, `libcublas.so.13`, `libcublasLt.so.13`, `libcurand.so.10` | CUDA toolkit image 13.2.1-devel-ubuntu24.04 | no: on the load disk and the run disk | copied from the image above | the image digest above | NVIDIA CUDA Toolkit EULA |
