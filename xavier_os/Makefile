# xavier_os/Makefile - one entry point for the whole reproducible install pipeline (ADR 0012, REPRODUCE.md).
#
# Purpose : from a clean checkout on a Linux builder with docker (build-host: Fedora, x86_64 + qemu-user binfmt) to the artifacts that boot the
#           Jetson AGX Xavier: fetch pinned inputs -> packages -> rootfs tarball -> kernels -> key/NVMe provisioning commands -> validation.
# Why     : every input is pinned in lock/ (hash, version or commit); every target is idempotent (stamps / existing artifacts / the
#           scripts' own stamps); the destructive steps (flash, USB key, NVMe migration) are NEVER run from here, only printed.
# Usage   : make help                    list the targets            make -n <target>   show what it would run (dry run)
#           make check-host              prerequisites of this machine
#           make fetch                   pinned inputs -> $(DL), sha256 verified   (DRY_RUN=1: only list)
#           make alarm-snapshot          exact ALARM package files of lock/packages-base.lock -> $(SNAP)
#           make packages                all PKGBUILDs -> $(REPO)  (PKGS="l4t cuda/gcc12" for a subset; ~1.5 h under qemu for all)
#           make rootfs                  rootfs tree + deterministic tarball -> $(ROOTFS_TAR)
#           make kernel-stock | kernel-stage2 | kernel-mainline KVER=6.18.63 PROFILE=boot|gpu
#           make image-key | nvme | flash-plan     print the exact on-host/on-board commands (nothing is executed)
#           make validate                run xavier_os/validate/xavier-validate on the board ($(BOARD)) if present
#           make verify-lock [ROOTFS=tree]   lock files consistent with PKGBUILDs/recipes/caches/rootfs
#           make repro-check WHAT=packages|rootfs [PKGS=...]   build twice, compare (see report 20)
#           make remote TARGET=<target>  rsync this tree to the builder and run the target there (for the macOS editing host)
#           make clean                   remove stamps, tarballs and the rootfs tree (keeps downloads, snapshot, packages)
# Owner   : ReproPipeline.  Environment overrides: every `?=` variable below.

SHELL := /bin/bash
.SHELLFLAGS := -euo pipefail -c
.DEFAULT_GOAL := help
MAKEFLAGS += --no-builtin-rules --no-print-directory
.NOTPARALLEL:

HERE := $(patsubst %/,%,$(abspath $(dir $(lastword $(MAKEFILE_LIST)))))

# ---- locations (all below BUILD_ROOT on the builder; nothing outside it is written) -----------------------------------------------------
BUILD_ROOT    ?= $(HOME)/xavier-build
XB            ?= $(BUILD_ROOT)/rootfs
DL            ?= $(XB)/dl
REPO          ?= $(XB)/repo
SNAP          ?= $(XB)/alarm-snapshot
ROOTFS_OUT    ?= $(XB)/rootfs-tree
HOSTNAME_     ?= xavier-board
ROOTFS_TAR    ?= $(XB)/rootfs-$(HOSTNAME_).tar.zst
STAMPS        ?= $(XB)/.stamps
KERNEL_WORK   ?= $(BUILD_ROOT)/kernel
MAINLINE_WORK ?= $(BUILD_ROOT)/mainline
USB_STATE     ?= $(BUILD_ROOT)/usb
L4T_DIR       ?= $(HOME)/l4t
BUILDER       ?= xavier-alarm-builder
BOARD         ?= xavier
BUILD-HOST         ?= builder@192.0.2.50
BUILD-HOST_KEY     ?= $(HOME)/.ssh/<ANSIBLE_KEY>
REMOTE_DIR    ?= xavier-build/xavier-os-checkout

# ---- pinned inputs of the build itself ---------------------------------------------------------------------------------------------------
# the epoch every timestamp derives from (packages: makepkg; rootfs: provenance, pacman INSTALLDATE, tar mtimes). Bump it with the versions.
SOURCE_DATE_EPOCH ?= $(shell cat $(HERE)/lock/SOURCE_DATE_EPOCH)
export SOURCE_DATE_EPOCH
KVER    ?= 6.18.63
PROFILE ?= boot
$(if $(filter-out boot gpu,$(PROFILE)),$(error PROFILE must be boot or gpu, got $(PROFILE)))
KREL    := $(KVER)-xavier1$(if $(filter gpu,$(PROFILE)),-gpu)
# PKGBUILD directories below packages/, in build order (l4t first: later ones may pacman -S earlier results as makedepends)
PKGS    ?= l4t cuda/cuda-compat-12-2 cuda/cuda-toolkit-12-2 cuda/gcc12 omarchy/mise-bin omarchy/omarchy-jetson-platform omarchy/omarchy-lite omarchy-desktop
DRY_RUN ?= 0
SNAPSHOT ?= 1
ROOTFS  ?=
WHAT    ?= packages

SCRIPTS := $(HERE)/scripts
LOCK    := $(HERE)/lock
stamp_name = $(STAMPS)/pkg-$(subst /,_,$(1))
dry_flag := $(if $(filter 1 yes true,$(DRY_RUN)),--dry-run)

STOCK_ART  := $(KERNEL_WORK)/out/boot-5.10.216-tegra-stockrebuild.tar
STAGE2_ART := $(KERNEL_WORK)/out/boot-5.10.216-tegra-arch1.tar
MAINLINE_ART := $(MAINLINE_WORK)/out/$(KVER)-$(PROFILE)/xavier-mainline-$(PROFILE)-boot-$(KREL).tar.zst

.PHONY: help check-host fetch fetch-kernel fetch-bsp alarm-snapshot builder-image packages rootfs rootfs-tar \
        kernel-stock kernel-stage2 kernel-mainline stock-modules image-key nvme flash-plan validate verify-lock \
        lock-inputs lock-packages lock-artifacts repro-check ansible-check ansible-test remote clean all

help: ## list the targets
	@awk 'BEGIN{FS=":.*## "} /^[a-zA-Z0-9_.-]+:.*## /{printf "  %-16s %s\n", $$1, $$2}' $(MAKEFILE_LIST)
	@echo; echo "  BUILD_ROOT=$(BUILD_ROOT)  XB=$(XB)  DL=$(DL)  SNAP=$(SNAP)"
	@echo "  SOURCE_DATE_EPOCH=$(SOURCE_DATE_EPOCH) ($$(date -u -d @$(SOURCE_DATE_EPOCH) +%FT%TZ 2>/dev/null || date -u -r $(SOURCE_DATE_EPOCH) +%FT%TZ))"

check-host: ## check docker, qemu-user binfmt, GNU tar, disk and CPUs of this machine
	@BUILD_ROOT=$(BUILD_ROOT) $(LOCK)/check-host.sh

# ---- inputs ------------------------------------------------------------------------------------------------------------------------------
fetch: ## download the pinned package/rootfs inputs into DL, sha256-verified (DRY_RUN=1 lists)
	@XB=$(XB) $(LOCK)/fetch.sh --dest $(DL) --group build $(dry_flag)

fetch-bsp: ## download the L4T R35.6.5 flash BSP + sample rootfs (2.3 GB) into DL
	@XB=$(XB) $(LOCK)/fetch.sh --dest $(DL) --group bsp $(dry_flag)

fetch-kernel: ## fetch kernel sources with the recipes' own pinned fetch.sh (stock 5.10 and mainline KVER)
	cd $(HERE)/kernel && WORK=$(KERNEL_WORK) ./fetch.sh
	cd $(HERE)/kernel-mainline && WORK=$(MAINLINE_WORK) KVER=$(KVER) ./fetch.sh

alarm-snapshot: builder-image ## mirror the exact ALARM packages of lock/packages-base.lock into SNAP (+ pacman dbs)
	@XB=$(XB) BUILDER=$(BUILDER) $(LOCK)/alarm-snapshot.sh --dest $(SNAP) --dbs $(dry_flag)

builder-image: fetch ## the aarch64 ALARM builder image (from the verified generic tarball)
	@if docker image inspect $(BUILDER):latest >/dev/null 2>&1; then echo "builder image $(BUILDER):latest present"; \
	  else XB=$(XB) BUILDER=$(BUILDER) $(SCRIPTS)/build_packages.sh image; fi

# ---- packages -----------------------------------------------------------------------------------------------------------------------------
# one stamp per PKGBUILD directory; stale when a file in that directory is newer. The chain keeps the order of $(PKGS).
_prev :=
define PKG_RULE
$(call stamp_name,$(1)): $(shell find $(HERE)/packages/$(1) -maxdepth 1 \( -type f -o -type l \) 2>/dev/null) $(_prev)
	@mkdir -p $(STAMPS)
	@echo "== packages/$(1)"
	XB=$(XB) SOURCE_DATE_EPOCH=$(SOURCE_DATE_EPOCH) $(if $(filter 1,$(SNAPSHOT)),ALARM_SNAPSHOT=$(SNAP)) $(SCRIPTS)/build_packages.sh build $(1)
	@touch $$@
_prev := $(call stamp_name,$(1))
endef
$(foreach p,$(PKGS),$(eval $(call PKG_RULE,$(p))))
PKG_STAMPS := $(foreach p,$(PKGS),$(call stamp_name,$(p)))

packages: builder-image $(if $(filter 1,$(SNAPSHOT)),alarm-snapshot) $(PKG_STAMPS) ## build all PKGBUILDs (SOURCE_DATE_EPOCH applied, makedepends from the pinned ALARM snapshot) into REPO
	@echo "packages: up to date -> $(REPO) ($$(ls -1 $(REPO)/*.pkg.tar.zst 2>/dev/null | wc -l) package files)"

# ---- rootfs -----------------------------------------------------------------------------------------------------------------------------
rootfs: packages $(if $(filter 1,$(SNAPSHOT)),alarm-snapshot) ## assemble the rootfs tree (pinned ALARM snapshot) + deterministic tarball
	XB=$(XB) OUT=$(ROOTFS_OUT) HOSTNAME_=$(HOSTNAME_) BUILDER=$(BUILDER) $(if $(filter 1,$(SNAPSHOT)),ALARM_SNAPSHOT=$(SNAP)) SOURCE_DATE_EPOCH=$(SOURCE_DATE_EPOCH) \
	  $(SCRIPTS)/build_rootfs.sh --tar
	@echo "rootfs: $(ROOTFS_TAR) sha256 $$(cut -c1-16 $(ROOTFS_TAR).sha256 2>/dev/null)..."

rootfs-tar: ## (re)make only the deterministic tarball from an existing rootfs tree
	@[[ -f $(ROOTFS_OUT)/.xavier-rootfs-stamp ]] || { echo "no finished rootfs tree at $(ROOTFS_OUT): make rootfs" >&2; exit 1; }
	sudo -n tar --numeric-owner --sort=name --clamp-mtime --mtime=@$(SOURCE_DATE_EPOCH) --format=posix \
	  --pax-option=exthdr.name=%d/PaxHeaders/%f,delete=atime,delete=ctime -C $(ROOTFS_OUT) -cf - . | zstd -T2 -3 > $(ROOTFS_TAR)
	@cd $(XB) && sha256sum $(notdir $(ROOTFS_TAR)) | tee $(notdir $(ROOTFS_TAR)).sha256

# ---- kernels (30-60 min each at 4 CPUs; never part of `all`). File targets: an existing artifact means "up to date" ---------------------------
kernel-stock: $(STOCK_ART) ## NVIDIA R35.6.5 stock 5.10.216 rebuild (parity reference, ~45 min)
$(STOCK_ART):
	cd $(HERE)/kernel && export WORK=$(KERNEL_WORK) SOURCE_DATE_EPOCH=$(SOURCE_DATE_EPOCH) && ./fetch.sh && ./build.sh image && ./build.sh stock && ./build.sh package stock

kernel-stage2: $(STAGE2_ART) ## 5.10.216 stage-2 (tegra_defconfig + arch.config), signed with the build key (~45 min)
$(STAGE2_ART):
	cd $(HERE)/kernel && export WORK=$(KERNEL_WORK) SOURCE_DATE_EPOCH=$(SOURCE_DATE_EPOCH) && ./fetch.sh && ./build.sh image && ./build.sh arch && ./build.sh package arch

# profile gpu = in-tree host1x/tegra-drm off + OOT compute modules (nvgpu...): kernel, then oot, then ootpackage
kernel-mainline: $(MAINLINE_ART) ## mainline KVER (PROFILE=boot|gpu): kernel+modules (+OOT for gpu), persistent module-signing key (~1 h)
$(MAINLINE_ART):
	cd $(HERE)/kernel-mainline && export WORK=$(MAINLINE_WORK) KVER=$(KVER) PROFILE=$(PROFILE) && ./build.sh image && ./fetch.sh \
	  && { [[ -e $(MAINLINE_WORK)/keys/modsign/xavier-module-signing.pem ]] || { echo "NOTE: no module-signing key: generating a NEW one; every artifact then differs from MANIFEST.md (REPRODUCE.md, New keys)"; ./build.sh keygen; }; } \
	  && ./build.sh all $(if $(filter gpu,$(PROFILE)),&& ./build.sh oot && ./build.sh ootpackage)

stock-modules: ## stock 5.10.216 module tree tar from the BSP (replaces scripts/usb/pull_board_inputs.sh on a bare board)
	@XB=$(XB) L4T_DIR=$(L4T_DIR) $(LOCK)/stock-modules.sh --out $(USB_STATE)/modules-5.10.216-tegra.tar

# ---- on-board / on-key steps: PRINTED, never run ----------------------------------------------------------------------------------------
define FLASH_PLAN
== Flash a BARE board (host: build-host or any x86_64 Linux with USB passthrough; PHYSICAL: NVMe installed, recovery mode, USB-C) ==
  make fetch-bsp                              # BSP + sample rootfs into $(DL), sha256 as in lock/inputs.lock
  L4T_DIR=$(L4T_DIR) scripts/flash/get_bsp.sh && scripts/flash/extract_bsp.sh && scripts/flash/patch_bsp_openssh10.sh
  scripts/flash/preflight_host.sh --strict    # qemu, bzip2, 30 GB, mke2fs features (ADR 0007: no metadata_csum_seed)
  # PHYSICAL: hold RECOVERY, press RESET, release; `lsusb | grep 0955:7019` must show the APX device
  scripts/flash/flash_xavier.sh --nvme --showlogs     # NVMe: NO --external-only (BootOrderNvme.dtbo must reach UEFI); 20-60 min
  scripts/flash/verify_post_flash.sh          # and on the board: dumpe2fs -h /dev/nvme0n1p1 | grep -i features: no metadata_csum_seed (ADR 0007)
  # only if the board shows the logo and never boots: reset RootfsStatusSlotA, docs/setup/flash-playbook.md 6c (ADR 0003)
This yields a board with the Ubuntu 20.04 sample rootfs on the NVMe. The Arch system replaces it: `make image-key`, then `make nvme`.
endef
export FLASH_PLAN
flash-plan: ## print the bare-board flash steps (physical presence: recovery mode)
	@printf '%s\n' "$$FLASH_PLAN"

define IMAGE_KEY
== Arch USB key (host: build-host; the key is a Kingston DataTraveler 55-60 GiB, prepare_usb.sh refuses any other disk) ==
  make packages rootfs stock-modules          # rootfs tree $(ROOTFS_OUT), tarball $(ROOTFS_TAR), module tar $(USB_STATE)/modules-5.10.216-tegra.tar (prepare_usb.sh default)
  # no running board needed: stock-modules (from the BSP) replaces scripts/usb/pull_board_inputs.sh, the only step that read the board
  mkdir -p $(USB_STATE) && cp <your ssh-ed25519 public key> $(USB_STATE)/id_board_key.pub
  xavier_os/scripts/usb/prepare_usb.sh --device /dev/sdX --rootfs $(ROOTFS_OUT)          # prints the plan only (modules tar and pubkey default to $(USB_STATE))
  xavier_os/scripts/usb/prepare_usb.sh --device /dev/sdX --rootfs $(ROOTFS_OUT) --yes    # DESTRUCTIVE: writes the key
  xavier_os/scripts/usb/prepare_usb.sh --device /dev/sdX --verify-only
  # ON THE BOARD (Ubuntu/stock still DEFAULT), key plugged in, as root (ansible role xavier_boot does the label/overlay part declaratively):
  xavier_os/scripts/usb/apply_extlinux_label.sh add --partuuid <key PARTUUID printed by prepare_usb.sh>
  xavier_os/scripts/usb/stage_mainline_e1.sh stage && xavier_os/scripts/usb/stage_mainline_e1.sh config
  # PHYSICAL: serial capture (build-host ~/xavier-build/e1_serial.sh), COLD power-cycle, digit 1 within 3 s at the extlinux menu -> the key boots
endef
export IMAGE_KEY
image-key: ## print the commands that build the Arch bootstrap/rescue USB key (build-host; DESTRUCTIVE to the key)
	@printf '%s\n' "$$IMAGE_KEY"

define NVME_PLAN
== NVMe: replace Ubuntu by the Arch rootfs, filesystem kept (ADR 0011, docs/research/omarchy-port/17-ubuntu-exit-runbook.md) ==
  # ON THE BOARD, booted from the key (label arch-usb), as root, ssh agent forwarded to the backup host:
  bash xavier_os/scripts/migrate/backup_ubuntu_rootfs.sh backup           # verified backup first: the next step REFUSES without its record
  bash xavier_os/scripts/migrate/migrate_nvme_to_arch.sh plan; bash xavier_os/scripts/migrate/migrate_nvme_to_arch.sh preflight
  bash xavier_os/scripts/migrate/migrate_nvme_to_arch.sh stage-boot --yes
  bash xavier_os/scripts/migrate/migrate_nvme_to_arch.sh wipe-and-extract --yes --confirm <FS UUID printed by plan>      # DESTRUCTIVE to APP
  bash xavier_os/scripts/migrate/migrate_nvme_to_arch.sh fixup --yes; bash xavier_os/scripts/migrate/migrate_nvme_to_arch.sh verify --deep
  # PHYSICAL: cold power-cycle, menu digit 0 (primary = the NVMe Arch). From a workstation:
  xavier_os/scripts/migrate/reboot_loop.sh --count 10 --digit 0
  # on the board: sudo bash xavier_os/scripts/migrate/verify_nvme_arch.sh --cuda ; last, DEFAULT flips:
  bash xavier_os/scripts/migrate/migrate_nvme_to_arch.sh set-default primary --yes
  # then the configuration, declaratively: cd xavier_os/ansible && ansible-playbook site.yml --check --diff   (then without --check)
endef
export NVME_PLAN
nvme: ## print the Ubuntu-exit/NVMe migration commands (ADR 0011; run ON THE BOARD from the key; DESTRUCTIVE to APP)
	@printf '%s\n' "$$NVME_PLAN"

validate: ## run xavier-validate on the board (read-only; copies validate/ to /tmp on the board). DRY_RUN=1 prints
	@[[ -x $(HERE)/validate/xavier-validate ]] || { echo "validate: $(HERE)/validate/xavier-validate not present" >&2; exit 1; }
	@if [[ "$(DRY_RUN)" = 1 ]]; then echo "would: rsync validate/ -> $(BOARD):/tmp/xavier-validate/ ; ssh $(BOARD) sudo /tmp/xavier-validate/xavier-validate --profile auto"; exit 0; fi
	rsync -a --delete $(HERE)/validate/ $(BOARD):/tmp/xavier-validate/
	ssh $(BOARD) 'sudo /tmp/xavier-validate/xavier-validate --profile auto'

# ---- lock files ----------------------------------------------------------------------------------------------------------------------------
verify-lock: ## lock files vs PKGBUILDs, recipes, caches (and ROOTFS=<tree>)
	@$(LOCK)/verify-lock.sh --cache $(DL) --cache $(KERNEL_WORK)/src --cache $(MAINLINE_WORK)/src $(if $(ROOTFS),--rootfs $(ROOTFS))

lock-inputs: ## regenerate the generated:pkgbuild block of lock/inputs.lock from the PKGBUILDs
	@$(LOCK)/gen-inputs.sh $(if $(wildcard $(DL)),--cache $(DL)) --write

lock-packages: ## regenerate lock/packages-base.lock from a rootfs tree: make lock-packages ROOTFS=<tree>
	@[[ -n "$(ROOTFS)" ]] || { echo "usage: make lock-packages ROOTFS=<tree with var/lib/pacman>" >&2; exit 2; }
	@{ awk '/^name\t/{exit} {print}' $(LOCK)/packages-base.lock; python3 $(LOCK)/mkpkglock.py --root $(ROOTFS) --sync $(ROOTFS)/var/lib/pacman/sync --sync $(SNAP)/aarch64/core --sync $(SNAP)/aarch64/extra --sync $(REPO); } > $(LOCK)/packages-base.lock.new
	@mv $(LOCK)/packages-base.lock.new $(LOCK)/packages-base.lock; echo "lock-packages: rewrote $(LOCK)/packages-base.lock (review the Gaps header, commit)"

lock-artifacts: ## regenerate the package/rootfs rows of lock/artifacts.lock from $(REPO) and the rootfs tarball (CLASS=pinned|bit)
	@XB=$(XB) $(LOCK)/gen-artifacts.sh --repo $(REPO) --rootfs-tar $(ROOTFS_TAR) --class $(or $(CLASS),pinned) --write

repro-check: ## build twice from the same inputs and compare (WHAT=packages|rootfs, PKGS=... to bound it)
	@XB=$(XB) SNAP=$(SNAP) BUILDER=$(BUILDER) SOURCE_DATE_EPOCH=$(SOURCE_DATE_EPOCH) PKGS="$(PKGS)" $(LOCK)/repro-check.sh $(WHAT)

ansible-check: ## ansible-playbook --syntax-check of every playbook, then ansible-lint if installed (run on the editing host or the builder)
	@cd $(HERE)/ansible && for p in site base network boot cuda omarchy validate; do ansible-playbook --syntax-check $$p.yml >/dev/null && echo "syntax ok: $$p.yml"; done
	@cd $(HERE)/ansible && if command -v ansible-lint >/dev/null; then ansible-lint; else echo "ansible-lint not installed: pip install ansible-lint (REPRODUCE.md)"; fi

ansible-test: ## run the roles in a throw-away aarch64 Arch container (check, apply, idempotence, overlay==script, kernel staging)
	@$(HERE)/ansible/test/container-test.sh

# ---- convenience ---------------------------------------------------------------------------------------------------------------------------
remote: ## rsync this tree to the builder (BUILD-HOST) and run TARGET there: make remote TARGET=packages
	@[[ -n "$(TARGET)" ]] || { echo "usage: make remote TARGET=<target> [VAR=...]" >&2; exit 2; }
	rsync -a --delete -e "ssh -i $(BUILD-HOST_KEY)" --exclude results --exclude gpu-open $(HERE)/ $(BUILD-HOST):$(REMOTE_DIR)/xavier_os/
	ssh -i $(BUILD-HOST_KEY) $(BUILD-HOST) 'make -C $(REMOTE_DIR)/xavier_os $(TARGET) KVER=$(KVER) PROFILE=$(PROFILE) DRY_RUN=$(DRY_RUN)'

all: fetch alarm-snapshot packages rootfs verify-lock ## everything except kernels and the on-board steps

clean: ## remove stamps, the rootfs tree and tarball (keeps downloads, ALARM snapshot, packages, kernels)
	rm -rf $(STAMPS) $(ROOTFS_TAR) $(ROOTFS_TAR).sha256
	@if [[ -d $(ROOTFS_OUT) ]]; then docker run --rm --platform linux/arm64 --security-opt label=disable -v $(dir $(ROOTFS_OUT)):/x $(BUILDER):latest rm -rf /x/$(notdir $(ROOTFS_OUT)); fi
	@echo "clean: done"
