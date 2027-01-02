.PHONY: help check test setup packages pins iso iso-system iso-untested iso-system-untested boot-test install-test clean
.DEFAULT_GOAL := help

# Read here, before any include, so it names this file even when MAKEFILES loads others.
THIS_MAKEFILE := $(lastword $(MAKEFILE_LIST))
# The packages' own scripts, which dpkg runs, are named PACKAGE.postinst and the like; grub-name and boot-theme are
# ones they run, as desktop-settings of settings/ is; of the others there, two are run on the desktop, Bash reads the
# third and GRUB's scripts the fourth.
SHELL_FILES := $(wildcard installers/*.sh tests/*.sh packages/*.sh $(addprefix packages/debian/*.,preinst postinst prerm postrm)) \
	$(addprefix packages/tare-sources/,make-definitions.sh debian/postinst debian/postrm) \
	packages/release/grub-name packages/nvidia/dkms-key packages/branding/boot-theme \
	packages/settings/desktop-settings packages/settings/png-catalog-icons packages/settings/gtk3-theme-auto \
	packages/settings/bashrc packages/settings/grub/grub-mkconfig_lib test

# The status tag, coloured only on a terminal and never with NO_COLOR set.
ifeq ($(NO_COLOR)$(if $(MAKE_TERMOUT),,plain),)
esc := $(shell printf '\033')
ok := $(esc)[90m[$(esc)[38;5;154m  OK  $(esc)[90m]$(esc)[0m
else
ok := [  OK  ]
endif

help: ## List the targets
	@awk 'BEGIN {FS = ":.*## "} /^[a-zA-Z_-]+:.*## / {printf " %-19s %s\n", $$1, $$2}' $(THIS_MAKEFILE)

# The three tools make check runs, at the versions tests/install-lint-tools.sh names, here and in the Check workflow alike:
# an installed one of another version says other things. They are downloaded once, and again when that script changes.
LINT_TOOLS := dist/cache/lint-tools
lint_files := $(addprefix $(LINT_TOOLS)/,shellcheck shfmt actionlint)

$(lint_files) &: tests/install-lint-tools.sh
	@tests/install-lint-tools.sh $(LINT_TOOLS)

check: $(lint_files) ## Lint the shell scripts and workflows (shellcheck, shfmt, actionlint)
	@$(LINT_TOOLS)/shellcheck -- $(SHELL_FILES)
	@echo ' $(ok) shellcheck: $(words $(SHELL_FILES)) files'
	@$(LINT_TOOLS)/shfmt -d -- $(SHELL_FILES)
	@echo ' $(ok) shfmt: $(words $(SHELL_FILES)) files'
	@$(LINT_TOOLS)/actionlint -shellcheck $(abspath $(LINT_TOOLS)/shellcheck)
	@echo ' $(ok) actionlint: $(words $(wildcard .github/workflows/*.yml)) workflows'

test: ## Run every test
	@bash test

# What make test, make packages, make iso, make boot-test and make install-test need, from apt: xorriso and the tools
# the image is built with, those that build and check Tare's packages, and QEMU with OVMF's firmware (UEFI), netpbm (the pictures as PNG) and qemu-img (a disk that keeps the
# machine's saved states) to start it. What the builds of Tare Store, Git Accounts, the icon service and tare-sources need is no list
# here: the packaging of each names it, and apt reads it there. Debian testing alone has all of it. mmdebstrap,
# squashfs-tools-ng (tar2sqfs) and uidmap (newuidmap) make the system as one file (installers/build-system-image.sh).
SETUP_PACKAGES := xorriso cpio jq curl gnupg gpgv apt-utils debian-archive-keyring qemu-system-x86 qemu-utils ovmf netpbm \
	build-essential debhelper dpkg-dev fakeroot lintian librsvg2-bin libglib2.0-bin dconf-cli unzip python3 \
	mmdebstrap squashfs-tools-ng uidmap

setup: ## Install what make test, packages, iso, boot-test and install-test need (debhelper, xorriso, QEMU, OVMF), with apt
	@command -v apt-get >/dev/null || { echo 'make setup needs apt (Debian, Ubuntu and their derivatives).' >&2; exit 1; }
	@sudo apt-get install -y --no-install-recommends $(SETUP_PACKAGES)
	@echo ' $(ok) setup: $(SETUP_PACKAGES)'
	@dir=$$(mktemp -d); \
	if $(if $(CACHE),TARE_SOURCES=$(CACHE)/sources )packages/store.sh unpack "$$dir/store" && \
		sudo apt-get build-dep -y --no-install-recommends "$$dir/store"; then \
		echo ' $(ok) setup: what the build of Tare Store needs'; \
	else \
		echo ' What the build of Tare Store needs is not installed: make packages builds the store on Debian testing alone.' >&2; \
	fi; \
	if $(if $(CACHE),TARE_SOURCES=$(CACHE)/sources )packages/icons.sh unpack "$$dir/icons" && \
		sudo apt-get build-dep -y --no-install-recommends "$$dir/icons"; then \
		echo ' $(ok) setup: what the build of the icon service needs'; \
	else \
		echo ' What the build of the icon service needs is not installed: make packages builds it on Debian testing alone.' >&2; \
	fi; \
	if $(if $(CACHE),TARE_SOURCES=$(CACHE)/sources )packages/git-accounts.sh unpack "$$dir/git-accounts" && \
		sudo apt-get build-dep -y --no-install-recommends "$$dir/git-accounts"; then \
		echo ' $(ok) setup: what the build of Git Accounts needs'; \
	else \
		echo ' What the build of Git Accounts needs is not installed: make packages builds it on Debian testing alone.' >&2; \
	fi; \
	if packages/tare-sources.sh unpack "$$dir/sources" && \
		sudo apt-get build-dep -y --no-install-recommends "$$dir/sources"; then \
		echo ' $(ok) setup: what the build of tare-sources needs'; \
	else \
		echo ' What the build of tare-sources needs is not installed: make packages builds it on Debian testing alone.' >&2; \
	fi; \
	rm -rf -- "$$dir"
	@[ -w /dev/kvm ] || echo ' /dev/kvm is not yours to use: make boot-test will emulate the processor, which is slow. Add yourself to the kvm group and log in again.'

# The version the packages get: make packages TARE_VERSION=0.1.0. By itself it is 0.4.0~dev on the branch dev/v0.4.0, and
# 0~dev on a branch that is not a release's. apt sorts 0.4.0~dev after the last release and before 0.4.0, and 0~dev before
# every release: a system installed from such a build gets the last release's packages with its first update. TARE_BRANCH
# in the environment stands for the branch, which the tests give.
TARE_VERSION ?= $(or $(shell printf '%s\n' "$${TARE_BRANCH-$$(git symbolic-ref --short -q HEAD 2>/dev/null)}" | \
	sed -En '/^dev\/v[0-9]+\.[0-9]+\.[0-9]+(-[0-9a-z.]+)?$$/{s/^dev.v//;s/-/~/;s/$$/~dev/p}'),0~dev)

# The folder that keeps the image's two large downloads from one build to the next, and the releases of the dock, the
# top bar, the task switcher, the window tiling, True USB Write Progress, the theme, the store, Git Accounts and actionlint that the packages are made from; make iso CACHE= has none.
CACHE ?= dist/cache

# On a computer that is not Debian testing the packages are built in a folder of Debian testing, which mmdebstrap makes
# without root (packages/debian-testing.sh): only Debian testing has the libraries that Tare Store and Git Accounts are
# compiled against, and another system's debhelper writes other install scripts. Debian testing is the Debian with no
# release number in /etc/os-release, as unstable is too. Debian stable has one, and so has testing in the months before
# it becomes stable: both get the folder. make packages DEBIAN_FOLDER=1 has it so on Debian testing too, and
# DEBIAN_FOLDER= never. OS_RELEASE is the file that says what the computer is, which the tests give another of.
OS_RELEASE ?= /etc/os-release
DEBIAN_FOLDER ?= $(if $(filter debian:,$(shell . '$(OS_RELEASE)' 2>/dev/null && echo "$$ID:$${VERSION_ID-}")),,1)

packages: ## Build Tare's own packages, dist/packages/*.deb
	@rm -rf dist/packages
ifeq ($(DEBIAN_FOLDER),)
	@$(if $(CACHE),TARE_SOURCES=$(CACHE)/sources )packages/build.sh '$(TARE_VERSION)' dist/packages
	@$(if $(CACHE),TARE_SOURCES=$(CACHE)/sources )packages/store.sh '$(TARE_VERSION)' dist/packages
	@$(if $(CACHE),TARE_SOURCES=$(CACHE)/sources )packages/git-accounts.sh '$(TARE_VERSION)' dist/packages
	@$(if $(CACHE),TARE_SOURCES=$(CACHE)/sources )packages/icons.sh '$(TARE_VERSION)' dist/packages
	@packages/tare-sources.sh '$(TARE_VERSION)' dist/packages
else
	@packages/debian-testing.sh '$(TARE_VERSION)' dist/packages
endif
	@echo ' $(ok) dist/packages: version $(TARE_VERSION)'

# A release takes the latest of the nine: the Check workflow stops its pull request at an older pin. Needs a network.
pins: ## Pin the latest dock, top bar, task switcher, window tiling, True USB Write Progress, theme, store, Git Accounts and actionlint in packages/sources.conf
	@packages/pins.sh
	@echo ' $(ok) packages/sources.conf: the latest dock, top bar, task switcher, window tiling, True USB Write Progress, theme, store, Git Accounts and actionlint'

# SYSTEM_IMAGE=1 also puts the system on the image as one file, which an install copies to the disk.
SYSTEM_IMAGE ?=

# The image gets the packages that make packages has just built, with the version TARE_VERSION.
define build_image
	@TARE_CACHE=$(CACHE) $(if $(SYSTEM_IMAGE),TARE_SYSTEM_IMAGE=$(SYSTEM_IMAGE) )TARE_PACKAGES=dist/packages installers/build-debian-iso.sh dist/tare-amd64.iso
	@cd dist && sha256sum tare-amd64.iso >tare-amd64.iso.sha256
	@echo ' $(ok) dist/tare-amd64.iso: with its SHA-256 in .sha256 beside it'
endef

iso: check test packages ## Build the installer image for Debian testing, dist/tare-amd64.iso
	$(build_image)

iso-system iso-system-untested: SYSTEM_IMAGE := 1
iso-system: iso ## The same, with the system on it as one file, for faster installs

# The same two images without make test before them, for a computer where the tests do not pass: they ask for the
# debhelper of Debian testing, which Debian stable does not have. The Check workflow runs them on Debian testing. The
# lint still runs, and the packages are built in a folder of Debian testing there (DEBIAN_FOLDER, above).
iso-untested: check packages ## make iso without make test first, for a computer where the tests do not pass, such as Debian stable
	$(build_image)

iso-system-untested: iso-untested ## make iso-system without make test first

boot-test: ## Start the built image in QEMU, with UEFI and a BIOS, or with FIRMWARE=bios alone; pictures in dist/boot-test
	@installers/boot-test.sh dist/tare-amd64.iso dist/boot-test $(FIRMWARE)
	@echo ' $(ok) dist/boot-test: the menu and the installer, as the image shows them'

# FIRMWARE=uefi in place of a BIOS, or FIRMWARE=secureboot for UEFI with Secure Boot on, which also restarts the
# new system with GRUB under Tare's name; FILES=tree for this tree's answers, scripts and packages in place of the image's;
# SAVE=late (or connect, network, packages) to save the machine before that step,
# and FROM=late to go on from it. TEST_LANGUAGE=pt installs in Portuguese: not LANGUAGE, which most desktops have in
# the environment, where make would read it as its own. NVIDIA=1 tells the installer that the computer has a graphics
# card of NVIDIA's: with FIRMWARE=secureboot it then asks the firmware to take the driver's key, and the test types
# the code at the new system's first start.
install-test: ## Install the built image in QEMU with nobody at it, and start the new system; files in dist/install-test
	@TARE_TEST_FILES=$(FILES) TARE_TEST_SAVE=$(SAVE) TARE_TEST_FROM=$(FROM) \
		TARE_TEST_LANGUAGE=$(TEST_LANGUAGE) TARE_TEST_NVIDIA=$(NVIDIA) \
		installers/install-test.sh dist/tare-amd64.iso dist/install-test $(FIRMWARE)
	@echo ' $(ok) dist/install-test: the install, and the system it makes'

# The cache stays, so the next build does not download it all again, and so does anything else in dist that no target makes.
clean: ## Remove what the targets above build in dist; the downloads in dist/cache stay
	@rm -rf dist/packages dist/boot-test dist/install-test dist/tare-amd64.iso dist/tare-amd64.iso.sha256 dist/tare-amd64.sizes.txt
	@echo ' $(ok) clean: dist, but for the downloads in dist/cache'
