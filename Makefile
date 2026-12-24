# x0ne OS. Everything runs in throwaway podman containers.
# Exit codes: 0 = success, 1 = a test failed, 2 = make/build error.
SHELL      := /bin/bash
.SHELLFLAGS := -euo pipefail -c
# In the order given, under make -j too: make cvm takes the package make pkg-infer-cuda leaves, not one it depends on.
.NOTPARALLEL:
OUT        ?= $(CURDIR)/out
KEYDIR     ?= $(CURDIR)/.test-key
# X0NE_OUT_NOT_ROOT=1 (opt-in): nothing runs when OUT is on the filesystem of /, where a build of tens of GB can
# fill the system disk. The filesystem is the SOURCE findmnt gives for the nearest existing parent of OUT, without
# its subvolume: a btrfs /home in a subvolume of the root device is on the root filesystem.
ifeq ($(X0NE_OUT_NOT_ROOT),1)
fs_of = $(shell d='$(abspath $(1))'; until [ -e "$$d" ]; do d=$${d%/*}; d=$${d:-/}; done; findmnt -n -o SOURCE -T "$$d" | sed 's/\[.*//')
OUT_FS := $(call fs_of,$(OUT))
ifeq ($(OUT_FS),)
$(error X0NE_OUT_NOT_ROOT=1: findmnt does not tell the filesystem of OUT=$(OUT), nothing is run)
endif
ifeq ($(OUT_FS),$(call fs_of,/))
$(error X0NE_OUT_NOT_ROOT=1: OUT=$(OUT) is on the root filesystem ($(OUT_FS)), nothing is run. Give an OUT on another filesystem: make OUT=<directory> ...)
endif
ifneq ($(X0NE_PODMAN_ROOT),)
PODMAN_ROOT_FS := $(call fs_of,$(X0NE_PODMAN_ROOT))
ifeq ($(PODMAN_ROOT_FS),)
$(error X0NE_OUT_NOT_ROOT=1: findmnt does not tell the filesystem of X0NE_PODMAN_ROOT=$(X0NE_PODMAN_ROOT), nothing is run)
endif
ifeq ($(PODMAN_ROOT_FS),$(call fs_of,/))
$(error X0NE_OUT_NOT_ROOT=1: X0NE_PODMAN_ROOT=$(X0NE_PODMAN_ROOT) is on the root filesystem ($(PODMAN_ROOT_FS)), nothing is run)
endif
endif
endif
# X0NE_PODMAN_ROOT=<directory> (opt-in): the podman of every recipe, and of every script and suite a recipe starts,
# keeps its images and containers there instead of the user's storage. scripts/podman-root/podman goes first on
# PATH and adds --root and --runroot to each call. Unset: PATH is left alone.
ifneq ($(X0NE_PODMAN_ROOT),)
export X0NE_PODMAN_ROOT
ifeq ($(filter $(CURDIR)/scripts/podman-root,$(subst :, ,$(PATH))),)
export PATH := $(CURDIR)/scripts/podman-root:$(PATH)
endif
endif
IMG        := localhost/x0ne-os-build:local
# Every container of a build or a test suite runs in this slice (SLICE= for none).
SLICE      ?= --cgroup-parent=x0ne-builds.slice
RUN        := podman run --rm $(SLICE) -e SOURCE_DATE_EPOCH -e CHANNEL -v $(CURDIR):/src:ro,Z -v $(OUT):/out:Z -v $(KEYDIR):/key:Z
TENV       := OUT=$(OUT) KEYDIR=$(KEYDIR) SLICE="$(SLICE)"
export SOURCE_DATE_EPOCH ?= $(shell git -C $(CURDIR) log -1 --format=%ct 2>/dev/null || echo 1760000000)

.PHONY: help image

help: ## List targets
	@grep -E '^[a-z0-9-]+:.*## ' $(MAKEFILE_LIST) | sed 's/:.*## /\t/' | sort

# stdin /dev/null: make release-resign builds this first, maybe under timeout in the background of a terminal.
image: ## Build the package builder image
	podman build -q -t $(IMG) -f containers/Containerfile.build containers </dev/null

# ---- Engine packages from pinned commits, the confidential VM image (GCP TDX). The Harness is not
# in the repository (0.2): no Harness package, pin or clone here.
# One Rust build at a time (flock on LOCKDIR); every container in the SLICE cgroup. LOCKDIR is the workspace's
# .x0ne-locks when that directory exists, shared by the clones and worktrees of one machine; else OUT/locks,
# so that a clone writes nothing beside itself.
WORKSPACE    ?= $(abspath $(shell git -C $(CURDIR) rev-parse --git-common-dir)/../..)
ENGINE_GIT   ?= $(WORKSPACE)/x0ne-Engine
# ENGINE_TREE=<directory> (make pkg-infer-cuda only): x0ne-Engine's sources as plain files instead of a commit of
# ENGINE_GIT, for an image whose Engine commit no clone at hand holds. Refused unless their git tree id is
# CVM_ENGINE_TREE (tests/pins-cvm.sh); CVM_ENGINE_COMMIT then only names them.
ENGINE_TREE  ?=
LOCKDIR      ?= $(if $(wildcard $(WORKSPACE)/.x0ne-locks/.),$(WORKSPACE)/.x0ne-locks,$(OUT)/locks)
# What the CVM image is built from or in is never taken from the environment, not even under make -e: the pins give it,
# or the command line of this run ($(eval $(call pinned,NAME,value))). MAKEFLAGS and GNUMAKEFLAGS are the exception:
# make reads the assignments they hold as typed on the command line. A date or a commit given there builds another
# image, which compare tells. The environment may say where files go (OUT, LOCKDIR, KEYDIR), how the build runs (SLICE,
# JOBS, NICE) and where the sources are, held to a pinned id (ENGINE_TREE; ENGINE_GIT, or WORKSPACE that holds it).
define pinned
ifneq ($$(origin $(1)),command line)
override $(1) := $(2)
endif
endef
$(eval $(call pinned,IMG,localhost/x0ne-os-build:local))
$(eval $(call pinned,RUSTIMG,$(shell sed -n 's/^RUSTIMG=//p' $(CURDIR)/tests/pins.sh)))
# Cargo home, sources and target directories, one set per channel under CACHE (stable, edge, cuda;
# gigabytes, rebuilt from scratch when a pin moves): point CACHE at a disk outside your snapshots.
# Rust builds run at nice 10 with JOBS parallel jobs.
# Like the image names, CACHE comes from the command line or from here, never from the environment.
$(eval $(call pinned,CACHE,$(OUT)/cache))
JOBS         ?= 8
NICE         ?= nice -n 10
# Channel: stable builds the pin into out/bin and out/debs; edge builds ENGINE_COMMIT (any ref; default:
# the pin) into out/edge, with a +edge.<date>.g<sha> version.
CHANNEL      ?= stable
ENGINE_COMMIT ?=
export CHANNEL ENGINE_COMMIT
$(eval $(call pinned,CVMIMG,localhost/x0ne-os-cvm:local))
$(eval $(call pinned,CUDAIMG,$(shell sed -n 's/^CUDAIMG=//p' $(CURDIR)/tests/pins.sh)))
# Not from the command line either: scripts/cvm.sh takes the image's packages from the pin.
override CVM_SNAPSHOT := $(shell sed -n 's/^CVM_SNAPSHOT=//p' $(CURDIR)/tests/pins-cvm.sh)
# A released image (releases/<ImageVersion>/ is there) keeps the date and the commits of its signed reference,
# read by scripts/cvm-release-manifest.py vars, never git's: a later commit of an input, were it a comment, would
# move the date and every byte dated by it. A release this checkout does not build gives no date at all.
# An image without a release is dated by the last commit of its inputs, not by HEAD (scripts/cvm-inputs.sh): a
# commit of docs, release scripts or release pins leaves it byte for byte, and X0NE_OS_COMMIT, the commit that
# builds, ends in -dirty when an input differs. Tried by make test-cvm-rebuild.
override BUILT := python3 -I $(CURDIR)/scripts/cvm-release-manifest.py
override CVM_VERSION := $(shell sed -n 's/^ImageVersion=//p' $(CURDIR)/cvm/mkosi.conf)
ifneq ($(wildcard $(CURDIR)/releases/$(CVM_VERSION)/.),)
override CVM_DATER := python3 -I $(CURDIR)/scripts/cvm-release-manifest.py vars $(CURDIR) $(CVM_VERSION)
override CVM_VARS := $(shell $(CVM_DATER) 2>/dev/null)
override CVM_INPUTS := $(foreach v,X0NE_OS_INPUTS CVM_SOURCE_DATE_EPOCH X0NE_OS_COMMIT,$(patsubst $(v)=%,%,$(filter $(v)=%,$(CVM_VARS))))
else
override CVM_DATER := bash $(CURDIR)/scripts/cvm-inputs.sh $(CURDIR)
override CVM_INPUTS := $(shell $(CVM_DATER) 2>/dev/null)
endif
# Only the command line of this run gives a value in place of the dater's. One found in the environment (a shell
# that kept the variables of an earlier build) is not read: it dated the image where the dater refuses.
ifneq ($(origin X0NE_OS_INPUTS),command line)
override X0NE_OS_INPUTS := $(word 1,$(CVM_INPUTS))
endif
ifneq ($(origin CVM_SOURCE_DATE_EPOCH),command line)
override CVM_SOURCE_DATE_EPOCH := $(word 2,$(CVM_INPUTS))
endif
ifneq ($(origin X0NE_OS_COMMIT),command line)
override X0NE_OS_COMMIT := $(word 3,$(CVM_INPUTS))
endif
override CVM_DATED = [[ "$(CVM_SOURCE_DATE_EPOCH)" =~ ^[0-9]+$$ && "$(X0NE_OS_INPUTS)" =~ ^[0-9a-f]{40}$$ ]] || { \
  echo "$@: no date for the CVM image (CVM_SOURCE_DATE_EPOCH='$(CVM_SOURCE_DATE_EPOCH)' X0NE_OS_INPUTS='$(X0NE_OS_INPUTS)') $$($(CVM_DATER) 2>&1 >/dev/null | tail -1). Give both, from image.source of its reference.json" >&2; exit 2; }
.PHONY: rust-image pkg-infer-cuda cuda-build-image cvm-image cvm cvm-inputs
# The Rust builds (scripts/pkg-rust.sh): export without network, cargo fetch that sees neither OUT nor a .git,
# then cargo build --offline without network on a read-only root, writing only CACHE/<channel> and the bin directory.
PKGRUST = env OUT=$(OUT) CACHE=$(CACHE) ROOT=$(CURDIR) RUSTIMG=$(RUSTIMG) CUDAIMG=$(CUDAIMG) SLICE=$(SLICE) JOBS=$(JOBS) \
  ENGINE_GIT=$(ENGINE_GIT) ENGINE_TREE=$(ENGINE_TREE) $(NICE) bash $(CURDIR)/scripts/pkg-rust.sh
rust-image: ## Build the Rust 1.98.1 image of the Engine builds (containers/Containerfile.rust-build, base pinned by digest)
	podman build -q $(SLICE) -t $(RUSTIMG) -f containers/Containerfile.rust-build containers

cuda-build-image: ## Build the CUDA 13.2 + Rust 1.98.1 image that compiles the CVM x0ne-infer (digests in the Containerfile)
	podman build -q -t $(CUDAIMG) -f containers/Containerfile.cuda-build containers

# The CVM image's x0ne-infer: never in out/debs (the repository, the CPU build of pkg-engine), its own
# out/cvm-debs that make cvm mounts. Export in RUSTIMG (git) and build in CUDAIMG from pkg-rust.sh, dpkg-deb in IMG.
# KEYDIR is created, not used: RUN mounts it, and podman refuses to mount a directory that does not exist (a fresh clone has none).
pkg-infer-cuda cvm: override export SOURCE_DATE_EPOCH := $(CVM_SOURCE_DATE_EPOCH)
# Before the first container: the sums an earlier build left go, and the image's go with the package it was made of.
# A make that fails from here on leaves nothing scripts/cvm-release-manifest.py compare takes for its result.
.PHONY: drop-image-sums drop-package-sums
drop-image-sums:
	@mkdir -p $(OUT)/cvm && rm -f $(OUT)/cvm/SHA256SUMS $(OUT)/cvm/BUILT-FROM
	@$(BUILT) begin $(CURDIR) $(OUT)/cvm
drop-package-sums: drop-image-sums
	@mkdir -p $(OUT)/cvm-debs && rm -f $(OUT)/cvm-debs/SHA256SUMS $(OUT)/cvm-debs/BUILT-FROM
	@$(BUILT) begin $(CURDIR) $(OUT)/cvm-debs
pkg-infer-cuda: drop-package-sums image cuda-build-image rust-image ## x0ne-infer with the cuda and nvml features from CVM_ENGINE_COMMIT (tests/pins-cvm.sh), its CUDA libraries, the .deb into out/cvm-debs
	@$(CVM_DATED)
	mkdir -p $(OUT)/cvm-debs $(LOCKDIR) $(KEYDIR)
	$(if $(ENGINE_TREE),python3 -I $(CURDIR)/scripts/cvm-engine-tree.py "$(ENGINE_TREE)" "$$(sed -n 's/^CVM_ENGINE_TREE=//p' $(CURDIR)/tests/pins-cvm.sh)")
	flock -w 1500 $(LOCKDIR)/rust-build.lock $(PKGRUST) infer-cuda
	$(RUN) --name x0ne-os-infer-cuda-deb $(IMG) bash /src/scripts/pkg-infer-cuda.sh deb
	@$(BUILT) end $(CURDIR) $(OUT)/cvm-debs/SHA256SUMS

cvm-image: ## Build the CVM builder / boot tester image (mkosi, ukify, repart, qemu, swtpm)
	podman build -q --build-arg CVM_SNAPSHOT=$(CVM_SNAPSHOT) -t $(CVMIMG) -f containers/Containerfile.cvm containers

# Image builds share os-image.lock (one at a time). SYS_ADMIN stays inside the user namespace (mkosi mounts).
cvm: drop-image-sums cvm-image ## Confidential VM image: out/cvm/x0ne-cvm-<ver>.tar.gz (GCE format), reference.json (I3), SHA256SUMS
	@$(CVM_DATED)
	@ls $(OUT)/cvm-debs/x0ne-infer_*_amd64.deb >/dev/null 2>&1 || { echo "no x0ne-infer .deb in $(OUT)/cvm-debs: run make pkg-infer-cuda"; exit 2; }
	mkdir -p $(OUT)/cvm $(LOCKDIR)
	flock -w 3000 $(LOCKDIR)/os-image.lock podman run --rm $(SLICE) --name x0ne-os-cvm-build --cap-add SYS_ADMIN \
	  -e SOURCE_DATE_EPOCH -e X0NE_CVM_MIN_FREE_GB -e X0NE_OS_COMMIT=$(X0NE_OS_COMMIT) -e X0NE_OS_INPUTS=$(X0NE_OS_INPUTS) \
	  -v $(CURDIR):/src:ro,Z -v $(OUT)/cvm-debs:/debs:ro,Z -v $(OUT):/out:Z $(CVMIMG) bash /src/scripts/cvm.sh
	@$(BUILT) end $(CURDIR) $(OUT)/cvm/SHA256SUMS

cvm-inputs: ## The CVM image's inputs commit, SOURCE_DATE_EPOCH and building commit (scripts/cvm-inputs.sh)
	@$(CVM_DATED)
	@echo "x0ne_os_inputs=$(X0NE_OS_INPUTS) source_date_epoch=$(CVM_SOURCE_DATE_EPOCH) x0ne_os=$(X0NE_OS_COMMIT)"

# Host only: bash, git, tar, python3. In make test and in the public CI.
.PHONY: test-cvm-rebuild
test-cvm-rebuild: ## Public rebuild of a released CVM image: Engine sources as plain files pinned by tree id, releases/<version>/ against the checkout, the release manifest, the rules of the CVM workflows (no container, no image build)
	$(TENV) bash tests/cvm-rebuild-tests.sh

