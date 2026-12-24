# Pins of the GPU microVM image (make microvm-gpu). NVIDIA debian13 CUDA repository and key: tests/pins-cvm.sh.
# Driver 615.71.09-2, read on 2026-11-05 from the repository's index, InRelease signature checked by apt
# against the pinned key. Each .deb is pinned by SHA-256 below: the repository has no snapshots.
# shellcheck source=tests/pins-cvm.sh
. "$(dirname "${BASH_SOURCE[0]}")/pins-cvm.sh"
NVIDIA_GPU_VERSION=615.71.09-2
# Build-time only: the module source, unpacked in the throwaway build root, never installed (no DKMS).
NVIDIA_GPU_SOURCE_DEBS="
nvidia-kernel-open-dkms_615.71.09-2_amd64.deb 5d49df263cf077dce2cbe97248e4aa32be1eba32ff16c0424fc80ed92b320602
"
# Shipped in the image: the CVM image's list (tests/pins-cvm.sh).
NVIDIA_GPU_RUNTIME_DEBS="
firmware-nvidia-gsp_615.71.09-2_amd64.deb 2f72dd12294aba56fc26ab46f61c6df0bdb403300bb12f80312ad7fd60268506
libcuda1_615.71.09-2_amd64.deb 75643aab978f99c52d6e8e40ac28dd56182ca187d2dc1de581e755ac2ecd10c6
libnvidia-cfg1_615.71.09-2_amd64.deb 93b96b584df7e9660887fe6a89031d66c253b16d79c283adea96e833733c63e4
libnvidia-gpucomp_615.71.09-2_amd64.deb d7d50072a808ad36a38393cc593c4fc5547e2a7fe9ae65a09784c0f8ab0edb46
libnvidia-ml1_615.71.09-2_amd64.deb 737b4ee1b3eb66c695948bad3d7c2bb72c1cfdb7a02e3f5e1e1f7a3576d1913e
libnvidia-nvvm4_615.71.09-2_amd64.deb 04fdd70949818d170ff8dd8d1e0a6a48e44f9e0f18cfe33d563a91d40f9847c0
libnvidia-pkcs11-openssl3_615.71.09-2_amd64.deb 3a1a8edf0c2e41d399b82be2bed87c223d2454b24d0d4d08a7790c1a56124a58
libnvidia-ptxjitcompiler1_615.71.09-2_amd64.deb 75dcc79e5da85687f997eecf8c607b8c7127997dfe13b48d655f4cc2941fae15
nvidia-kernel-support_615.71.09-2_amd64.deb 3d03ebd1318fa1adb9832183612c2d921b6cc0346b47b33583734f7f3675da3d
nvidia-modprobe_615.71.09-2_amd64.deb ef6624abccd8d15e156b3c05fe987e23087c1e2f696104b97a9bb428b21fead0
nvidia-persistenced_615.71.09-2_amd64.deb cf621edeab7b3f4be67c6adc8f01880a2f25dbf4d2fb3557b3a1f096728f667e
"
# One file taken from it, not installed: /usr/bin/nvidia-smi. At this version the package nvidia-smi is a
# transitional dummy (repository index, 2026-11-05); the binary sits in nvidia-driver-cuda, which depends on
# OptiX, NVENC, OpenCL and others this image has no use for.
NVIDIA_GPU_SMI_DEB="nvidia-driver-cuda_615.71.09-2_amd64.deb c718851825f094bd1591503ebe857d01b4445e38d483cf08cbdf0bee77a1fe11"
# The load test's x0ne-gpu-load (scripts/microvm-gpu-load-disk.sh) is built against this x0ne-Engine tree,
# 0.2.0-beta.7, read on 2026-11-05. Its x0ne-infer serves only in a TEE; the load calls its library.
GPU_LOAD_ENGINE_TREE=6e4705aed1fc8ed09834b81a4a143e88f9d593c9
# The CUDA runtime libraries the load disk and the run disk (scripts/microvm-gpu-run.sh) carry, from the CUDA build
# image's /usr/local/cuda/lib64: the CVM image's list (scripts/pkg-infer-cuda.sh LIBS). The image has the driver only.
GPU_CUDA_LIBS="libcudart.so.13 libcublas.so.13 libcublasLt.so.13 libcurand.so.10"
