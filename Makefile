.PHONY: help check test toolbox setup iso boot-test install-test
.DEFAULT_GOAL := help

# Read here, before any include, so it names this file even when MAKEFILES loads others.
THIS_MAKEFILE := $(lastword $(MAKEFILE_LIST))
# The linux-toolbox release whose install.sh the image carries.
include versions.env
SHELL_FILES := $(wildcard installers/*.sh tests/*.sh) test

# The status tag, coloured only on a terminal and never with NO_COLOR set.
ifeq ($(NO_COLOR)$(if $(MAKE_TERMOUT),,plain),)
esc := $(shell printf '\033')
ok := $(esc)[90m[$(esc)[38;5;154m  OK  $(esc)[90m]$(esc)[0m
else
ok := [  OK  ]
endif

help: ## List the targets
	@awk 'BEGIN {FS = ":.*## "} /^[a-zA-Z_-]+:.*## / {printf " %-12s %s\n", $$1, $$2}' $(THIS_MAKEFILE)

check: ## Lint the shell scripts and workflows (shellcheck, shfmt, actionlint)
	@shellcheck -- $(SHELL_FILES)
	@echo ' $(ok) shellcheck: $(words $(SHELL_FILES)) files'
	@shfmt -d -- $(SHELL_FILES)
	@echo ' $(ok) shfmt: $(words $(SHELL_FILES)) files'
	@actionlint
	@echo ' $(ok) actionlint: $(words $(wildcard .github/workflows/*.yml)) workflows'

test: ## Run every test
	@bash test

# TOOLBOX=FILE takes that install.sh in place of the pinned release's, here and in make iso and install-test.
toolbox: ## Get the toolbox's install.sh for the image, dist/install.sh, from the release in versions.env
	@TOOLBOX=$(TOOLBOX) installers/fetch-toolbox.sh dist/install.sh
	@echo ' $(ok) dist/install.sh: linux-toolbox $(if $(TOOLBOX),from $(TOOLBOX),$(TOOLBOX_VERSION))'

# What make iso, make boot-test and make install-test need, from apt: xorriso and the tools the image is built
# with, and QEMU with OVMF's firmware (UEFI), netpbm (the pictures as PNG) and qemu-img (a disk that keeps the
# machine's saved states) to start it.
SETUP_PACKAGES := xorriso cpio jq curl gnupg gpgv apt-utils debian-archive-keyring qemu-system-x86 qemu-utils ovmf netpbm

setup: ## Install what make iso, boot-test and install-test need (xorriso, QEMU, OVMF), with apt
	@command -v apt-get >/dev/null || { echo 'make setup needs apt (Debian, Ubuntu and their derivatives).' >&2; exit 1; }
	@sudo apt-get install -y --no-install-recommends $(SETUP_PACKAGES)
	@echo ' $(ok) setup: $(SETUP_PACKAGES)'
	@[ -w /dev/kvm ] || echo ' /dev/kvm is not yours to use: make boot-test will emulate the processor, which is slow. Add yourself to the kvm group and log in again.'

# The folder that keeps the image's two large downloads from one build to the next; make iso CACHE= has none.
CACHE ?= dist/cache

iso: check test toolbox ## Build the installer image for Debian testing, dist/linux-toolbox-debian-testing-amd64.iso
	@LINUX_TOOLBOX_CACHE=$(CACHE) installers/build-debian-iso.sh dist/install.sh dist/linux-toolbox-debian-testing-amd64.iso
	@cd dist && sha256sum linux-toolbox-debian-testing-amd64.iso >linux-toolbox-debian-testing-amd64.iso.sha256
	@echo ' $(ok) dist/linux-toolbox-debian-testing-amd64.iso: with its SHA-256 in .sha256 beside it'

boot-test: ## Start the built image in QEMU, with UEFI and a BIOS, or with FIRMWARE=bios alone; pictures in dist/boot-test
	@installers/boot-test.sh dist/linux-toolbox-debian-testing-amd64.iso dist/boot-test $(FIRMWARE)
	@echo ' $(ok) dist/boot-test: the menu and the installer, as the image shows them'

# FIRMWARE=uefi in place of a BIOS; FILES=tree for this tree's answers and scripts in place of the image's, with
# the install.sh of make toolbox; SAVE=late (or connect, network, packages) to save the machine before that step,
# and FROM=late to go on from it.
install-test: toolbox ## Install the built image in QEMU with nobody at it, and start the new system; files in dist/install-test
	@LINUX_TOOLBOX_TEST_FILES=$(FILES) TARE_TEST_TOOLBOX=$(if $(FILES),dist/install.sh) \
		LINUX_TOOLBOX_TEST_SAVE=$(SAVE) LINUX_TOOLBOX_TEST_FROM=$(FROM) \
		installers/install-test.sh dist/linux-toolbox-debian-testing-amd64.iso dist/install-test $(FIRMWARE)
	@echo ' $(ok) dist/install-test: the install, and the system it makes'
