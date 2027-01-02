#!/usr/bin/env bash
# Tare: install Tare from the installer image in a virtual machine, with nobody at it, and then start
# the system it installed. The machine starts the image's own kernel and graphical installer, with a few files
# added to the installer for the test alone: answers to what the installer still asks (the language, the
# keyboard, the user, the disk and its last screen), the installer's log on the machine's serial port, and each step of
# debian-hooks.sh named there as it starts and ends. Nothing waits on the clock: the test follows that log, and
# ends when the installer restarts the machine. It then starts the new system from the disk and asks it, through
# QEMU's guest agent, whether it came up to its login screen.
#
# Usage: installers/install-test.sh ISO OUT_DIR [bios|uefi|secureboot]
#   ISO      the image, from build-debian-iso.sh
#   OUT_DIR  where its files go: the disk (disk.qcow2, or disk.raw without qemu-img), the installer's log
#            (FIRMWARE-install.log), the setup's own log from the new system (FIRMWARE-setup.log) and the
#            pictures of the last screens (FIRMWARE-install.ppm when the install fails, FIRMWARE-first-boot.ppm
#            of the new system, each as .png where pnmtopng is installed); with UEFI also FIRMWARE-grub.log;
#            and FIRMWARE-checks.log, which starts with the image's SHA-256 and has each command the test asked
#            of the new system with what that answered, where all is well too, how long the install took ("N
#            seconds from the end of partitioning to the restart") and the test's last lines. Five lists of the
#            new system are there to compare two installs by, sorted: its packages with their versions
#            (FIRMWARE-packages.txt), those marked as installed by hand (FIRMWARE-manual.txt), the files with
#            capabilities (FIRMWARE-caps.txt) and the files that are not as their packages brought them, as
#            dpkg --verify says it (FIRMWARE-verify.txt), and the files of /etc, each with its SHA-256 or, for a
#            link, where it leads (FIRMWARE-etc.txt)
# With no firmware named it is a BIOS, the quickest of the three. The machine has no network card unless
# TARE_TEST_NIC=1 gives it one, with QEMU's own network behind it: the image installs without one. The
# disk is written without waiting for it to reach the real one (cache=unsafe): it is the test's own.
#
# The system it installed has to be Tare's, and the test asks it: its name, its logos, GRUB's menu, the boot screen,
# also in an initramfs, with its font, that the system still builds anew, the wallpaper, Tare's packages all set up, the setup's log
# with its last step done, Debian's sources in apt's current format, VS Code's, Claude's and Firefox's catalogues for
# Tare Store, the desktop's settings as the first account gets them, the country's formats where the language is another
# country's (English in Portugal), and no word of a package's script that a part of it failed, in the installer's log or
# in apt's, nor of the installer's that a part of its /usr/lib/post-base-installer.d did, as the one that finds the
# computer's firmware. Whatever is not so is named together, each with what was found in its place.
# A virtual machine needs no firmware, so the test gives the installer one package to have found, as it finds them for
# a computer that needs one: before the step of debian-hooks.sh that installs firmware (packages, or late with the
# system on the image) it copies one of the disc's own firmware files to /var/cache/firmware, where the installer keeps
# what it found. The new system then has to have that package at the version of the image's pool, which is testing's,
# and not at the version of the installer's file. The package is the one with the fewest files that both the
# installer's list (/firmware/Contents-firmware) and the pool's (/tare/pool) have, one whose two versions differ where
# there is one, and never the microcode, which the installer installs by another way. An image with no such package,
# as one built before the pool had firmware, is not asked.
# An image with the system on it as one file (/live/filesystem.squashfs) has more to answer for: the installer's log
# has to say that it copied that file, with no word of a base system made from packages, and that it built the
# initramfs exactly once, and the new system has to have an ID, a name and a certificate with its key of its own, and no
# longer the setting that kept apt from the network until the install's end. VS Code's and Claude's sources have to be
# as tare-sources makes them: with their names, and with no key file left beside them.
# The time the install took is from the end of debian-hooks.sh's step network, which runs as partitioning starts, with
# nothing left to ask, to the machine's restart, to within some two seconds. A machine that was saved after that step
# has neither that nor the copy in its log: the time is then not written, and the log not asked for the copy or for the
# initramfs. Any other run whose log never had that step's end fails, as there is no time to go by.
# With UEFI, GRUB also has to be under Tare's name, where the package tare-release moved it during the install
# (/usr/libexec/tare/grub-name): in the folder tare of the EFI partition, with Debian's gone, as the firmware's
# first boot entry and the one the system started from. FIRMWARE-grub.log has the firmware's entries and the
# loaders' folders as they were found.
#
# secureboot is UEFI with Secure Boot on: OVMF's firmware that has it, with Microsoft's keys. The new system
# has to say that Secure Boot is on, and then GRUB is tried under Tare's name: the system is restarted, GRUB's
# package is set up again, as an update of it does, and the system is restarted once more. Both times it has to
# reach its login screen with Secure Boot on, started from Tare's entry, with no folder of Debian's. What the
# test ran there and what that said is in secureboot-grub.log, and the screens after the two restarts are
# secureboot-grub-moved.ppm and secureboot-grub-again.ppm.
#
# TARE_TEST_NIC=1       gives the machine a network card, as above. Neither the setup's log in the new system nor the
#   installer's log may then have a download of apt's from the network. The installer's own last step refreshes apt's
#   lists for the new system, whatever the image: its lines, under the tag finish-install, are not counted.
# TARE_TEST_NVIDIA=1    tells the installer that the computer has a graphics card of NVIDIA's, which a virtual machine has
#   not, by the answer that debian-hooks.sh reads for that (tare/nvidia-card). With secureboot, the installer then has to
#   ask the firmware to take the key of NVIDIA's driver: its log has to say so, and the test goes on from what the
#   installer shows, as someone who has read the code would. The new system's first start then stops at shim's blue
#   screen, where the test chooses "Enroll MOK", "Continue" and "Yes", types the code and restarts (secureboot-driver-key.ppm
#   is that screen as it came up); the new system has to say that the firmware knows the key, and its kernel that it
#   loaded it. With another firmware, the installer's log has to say that no key is needed. Without this, its log has
#   to say that there is no such card.
# TARE_TEST_LANGUAGE=pt installs in Portuguese in place of English, and the new system has to have that locale and the
#   language's packages, Firefox's and LibreOffice's among them. Empty is English.
# TARE_TEST_FILES=tree  takes debian-preseed.cfg, debian-hooks.sh, debian-late.sh and install.sh from beside this
#   script, and Tare's packages from this tree, in place of the image's: a change to any of them is tried without
#   building the image again. The packages are those of the folder TARE_PACKAGES, as packages/build.sh,
#   packages/icons.sh, packages/tare-sources.sh, packages/store.sh and packages/git-accounts.sh write them, and without it they are built here,
#   with the version TARE_VERSION, or 0~dev, as build-debian-iso.sh does. An image with the system on it has them
#   installed there already: the packages are then the image's, with none built or taken from the tree, and only the
#   answers and the scripts are the tree's.
# TARE_TEST_SAVE=STEP   stops the install just before that step of debian-hooks.sh (connect, network,
#   packages or late), saves the machine as it is then, under the step's name, and ends.
# TARE_TEST_FROM=STEP   starts from the machine saved before that step, in seconds, and goes on to the
#   end, or to the step TARE_TEST_SAVE names. With TARE_TEST_FILES=tree the scripts are this tree's as they are now,
#   and so are the packages, but on an image with the system on it, where they stay the image's; the answers are the
#   ones the machine was saved with, since the installer has read them.
# Both need qemu-img (the qemu-utils package), for a disk that keeps the machine's state, and the same ISO,
# OUT_DIR, firmware and language as the run that saved.
# TARE_BOOT_PATIENCE is how long it waits, in percent of the usual, as for boot-test.sh: 100 with
# /dev/kvm (40 minutes for the install, 5 with nothing new in the log or on the screen, 5 for the new system),
# 600 without.
# Needs qemu-system-x86_64, xorriso, cpio, gzip and jq, and for UEFI OVMF's firmware, as boot-test.sh does
# (TARE_OVMF_CODE and TARE_OVMF_VARS name its two files when they are elsewhere: for secureboot, the two with
# Secure Boot).
set -euo pipefail

readonly steps='connect network packages late'
# Tare's own packages, as build-debian-iso.sh and debian-hooks.sh name them.
readonly tare_packages=(tare-archive-keyring tare-release tare-branding tare-desktop-settings gnome-shell-extension-tare-dock gnome-shell-extension-tare-topbar gnome-shell-extension-tare-task-switcher gnome-shell-extension-tare-tiling tare-theme tare-icons tare-sources tare-store tare-git-accounts actionlint)
# The test's user, with its name as its password, and the computer's name.
readonly user=tare host=tare-test

fail() {
	printf 'install-test: %s\n' "$1" >&2
	# The file of the checks, once it is begun, ends with what the test said last.
	[[ ! -s ${checks_log:-} ]] || printf 'install-test: %s\n' "$1" >>"$checks_log"
	exit 1
}

(($# == 2 || $# == 3)) || fail "usage: $0 ISO OUT_DIR [bios|uefi|secureboot]"
iso=$1 out=$2 firmware=${3:-bios}
[[ $firmware == @(bios|uefi|secureboot) ]] || fail "No firmware named $firmware: uefi, secureboot or bios."
[[ -s $iso ]] || fail "$iso is missing or empty."
for command in qemu-system-x86_64 xorriso cpio gzip jq; do
	command -v "$command" >/dev/null || fail "$command is required."
done
language=${TARE_TEST_LANGUAGE:-}
[[ -z $language || $language == pt ]] || fail 'TARE_TEST_LANGUAGE is pt, or empty for English.'
nvidia=${TARE_TEST_NVIDIA:-}
[[ -z $nvidia || $nvidia == 1 ]] || fail 'TARE_TEST_NVIDIA is 1, or empty.'
files=${TARE_TEST_FILES:-image} save=${TARE_TEST_SAVE:-} from=${TARE_TEST_FROM:-}
[[ $files == @(image|tree) ]] || fail 'TARE_TEST_FILES is image or tree.'
for step in $save $from; do
	[[ " $steps " == *" $step "* ]] || fail "No step named $step to save the machine before: ${steps// /, }."
done
if [[ -n $save$from ]]; then
	command -v qemu-img >/dev/null || fail 'Saving the machine needs qemu-img (the qemu-utils package).'
fi
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
mkdir -p "$out"
out=$(cd -- "$out" && pwd)
work=$(mktemp -d)
qemu_pid=
cleanup() {
	[[ -z $qemu_pid ]] || kill "$qemu_pid" 2>/dev/null || true
	rm -rf -- "$work"
}
trap cleanup EXIT
# A machine that has ended takes nothing more on its monitor: that is an error to see, and not the test's end.
trap '' PIPE

# With the processor's own virtualisation where this user may use it, and else emulated, six times as patient.
accel=tcg patience=600
if [[ -w /dev/kvm ]]; then
	accel=kvm patience=100
fi
patience=${TARE_BOOT_PATIENCE:-$patience}
[[ $patience =~ ^[1-9][0-9]*$ ]] || fail 'TARE_BOOT_PATIENCE is a percentage: a whole number from 1.'
patient() {
	echo $((($1 * patience + 99) / 100))
}

# How long the run has taken, as minutes and seconds.
clock() {
	printf '%d:%02d' $((SECONDS / 60)) $((SECONDS % 60))
}
say() {
	printf 'install-test: %s: %s\n' "$firmware" "$1"
}

# The disk keeps the machine's saved states where qemu-img can make it one that does; UEFI's settings too.
format=raw
! command -v qemu-img >/dev/null || format=qcow2
disk=$out/disk.$format
log=$out/$firmware-install.log
state=$out/install-test.state
checks_log=$out/$firmware-checks.log
# Nothing of an earlier run with this firmware is left to be taken for this one's.
rm -f "$log" "$out/$firmware-setup.log" "$out/$firmware-install".{ppm,png} "$out/$firmware-first-boot".{ppm,png} \
	"$out/$firmware-grub.log" "$out/$firmware-grub-moved".{ppm,png} "$out/$firmware-grub-again".{ppm,png} \
	"$out/$firmware-driver-key".{ppm,png} \
	"$checks_log" "$out/$firmware-"{packages,manual,caps,verify,etc}.txt
# The image as it is now, before anything is started from it: the file of the checks names it by this.
image_sum=$(sha256sum "$iso") || fail "Unable to read $iso for its SHA-256."
image_sum=${image_sum%% *}
# Whether it has the system on it, as one file for the installer to copy. xorriso says the path where it is there, and
# ends with an error where it is not.
has_system=
if [[ $(xorriso -indev "$iso" -find /live/filesystem.squashfs 2>/dev/null || true) == *"'/live/filesystem.squashfs'"* ]]; then
	has_system=1
	say 'the image has the system on it, as one file'
fi
# The firmware a computer needs. The installer finds it among the packages of its own disc, which are Debian stable's,
# and keeps each one it found as that file; debian-hooks.sh then installs testing's package of the name from the
# image's pool. QEMU's machine needs none, so the test plays the find, with one package that the installer's disc and
# the pool both have: the one with the fewest files, and in another version in the pool where there is one, so that
# the new system shows which of the two it got. The test's script in the installer puts the installer's file of it
# where the installer keeps what it finds (steps_script), and the new system has to have the pool's version. An image
# with none of the installer's firmware in its pool has none to try. A processor's microcode is not such a package: the
# installer's last stage installs that itself, from the pool, whatever the hooks do.
firmware_file='' firmware_name='' firmware_version=''
xorriso -osirrox on -indev "$iso" -extract /tare/pool "$work/pool" >/dev/null 2>&1 || true
xorriso -osirrox on -indev "$iso" -extract /firmware/Contents-firmware "$work/Contents-firmware" >/dev/null 2>&1 || true
# Whether the image has Boxes, in its pool or, where it has the system as one file, in that: the image is built without
# Boxes while Debian testing does not have it, and the new system is then asked nothing of it.
xorriso -osirrox on -indev "$iso" -extract /tare/system.packages "$work/system.packages" >/dev/null 2>&1 || true
boxes_on_image=0
! grep -qs '^gnome-boxes ' "$work/pool" "$work/system.packages" || boxes_on_image=1
# And whether it has Amberol, the music player, which the image is built without in the same way.
amberol_on_image=0
! grep -qs '^amberol ' "$work/pool" "$work/system.packages" || amberol_on_image=1
# And fingerprint sign-in, which is only ever left out, as Boxes is.
fingerprint_on_image=0
! grep -qs '^libpam-fprintd ' "$work/pool" "$work/system.packages" || fingerprint_on_image=1
if [[ -s $work/pool && -s $work/Contents-firmware ]]; then
	# The pool's list is a name and a version a line; the installer's has a line for each file of its firmware, with
	# the file of the package it is in. A package's file is NAME_VERSION_ARCHITECTURE.deb.
	read -r firmware_file firmware_name firmware_version < <(awk '
		!installer { version[$1] = $2; next }
		{ files[$2]++ }
		END {
			for (file in files) {
				name = own = file
				sub(/_.*/, "", name)
				sub(/^[^_]*_/, "", own)
				sub(/_[^_]*$/, "", own)
				if (name in version && name !~ /-microcode$/) print (own == version[name]), files[file], file, name, version[name]
			}
		}' "$work/pool" installer=1 "$work/Contents-firmware" | LC_ALL=C sort -k1,1n -k2,2n -k3,3 | sed -n '1s/^[^ ]* [^ ]* //p') || true
fi

# OVMF's firmware, as Debian and Ubuntu name its files, and as Fedora does. With Secure Boot it is the code
# that has it, and the settings that start with Microsoft's keys and Secure Boot on. Files that are named and are
# not there are no firmware either.
ovmf_code=${TARE_OVMF_CODE:-} ovmf_vars=${TARE_OVMF_VARS:-}
find_ovmf() {
	local folder pair pairs='OVMF_CODE_4M.fd:OVMF_VARS_4M.fd OVMF_CODE.fd:OVMF_VARS.fd'
	[[ $firmware != secureboot ]] || pairs='OVMF_CODE_4M.ms.fd:OVMF_VARS_4M.ms.fd OVMF_CODE_4M.secboot.fd:OVMF_VARS_4M.ms.fd'
	if [[ -z $ovmf_code ]]; then
		for folder in /usr/share/OVMF /usr/share/edk2/ovmf /usr/share/ovmf; do
			for pair in $pairs; do
				if [[ -s $folder/${pair%:*} && -s $folder/${pair#*:} ]]; then
					ovmf_code=$folder/${pair%:*} ovmf_vars=$folder/${pair#*:}
					return 0
				fi
			done
		done
	fi
	[[ ! -s $ovmf_code || ! -s $ovmf_vars ]] || return 0
	[[ $firmware != secureboot ]] ||
		fail "OVMF's Secure Boot firmware is required, with Microsoft's keys (the ovmf package)."
	fail "OVMF's firmware is required for UEFI (the ovmf package)."
}

# The files the test adds to the installer, as one more archive after the installer's own: the kernel unpacks
# them over it.
prepare() {
	local listing startup added name
	say 'taking the kernel and the installer out of the image...'
	xorriso -osirrox on -indev "$iso" -extract /install.amd/vmlinuz "$out/vmlinuz" \
		-extract /install.amd/gtk/initrd.gz "$work/initrd.gz" 2>"$work/xorriso.log" ||
		fail "Unable to read $iso: $(tail -n 3 "$work/xorriso.log")"
	chmod u+w "$out/vmlinuz" "$work/initrd.gz"
	mkdir -p "$work/image" "$work/add/tare" "$work/add/install-test"
	listing=$(gzip -dc "$work/initrd.gz" | cpio --quiet -t)
	gzip -dc "$work/initrd.gz" |
		(cd "$work/image" && cpio --quiet -id preseed.cfg tare/debian-hooks.sh 2>/dev/null) || true
	[[ -s $work/image/preseed.cfg && -s $work/image/tare/debian-hooks.sh ]] ||
		fail "$iso is not Tare's image: its installer has no answers and no debian-hooks.sh."
	added=(preseed.cfg tare/debian-hooks.sh install-test install-test/debian-hooks.sh install-test/pause)
	if [[ $files == tree ]]; then
		cp "$here/debian-preseed.cfg" "$work/image/preseed.cfg"
		cp "$here/debian-hooks.sh" "$work/image/tare/debian-hooks.sh"
		tree_files "$work/add/tare"
		added+=(tare/debian-late.sh tare/install.sh)
		if [[ -z $has_system ]]; then
			tree_packages "$work/add/install-test/packages"
			added+=(install-test/packages)
			for name in "${tare_packages[@]}"; do
				added+=("install-test/packages/$name.deb")
			done
		fi
	fi
	answers <"$work/image/preseed.cfg" >"$work/add/preseed.cfg"
	cp "$work/image/tare/debian-hooks.sh" "$work/add/install-test/debian-hooks.sh"
	steps_script >"$work/add/tare/debian-hooks.sh"
	echo "$save" >"$work/add/install-test/pause"
	if [[ -n $firmware_file ]]; then
		echo "$firmware_file" >"$work/add/install-test/firmware"
		added+=(install-test/firmware)
	fi
	# The installer reads every file of this folder as it starts: the one that puts its log on the serial port.
	startup=$(grep -Ex '(usr/)?lib/debian-installer-startup\.d' <<<"$listing" | head -n 1)
	[[ -n $startup ]] || fail "The installer of $iso no longer has /lib/debian-installer-startup.d."
	mkdir -p "$work/add/$startup"
	printf '%s\n' "# install-test.sh's: the installer's log, on the serial port as it is written." \
		'(until [ -e /var/log/syslog ]; do sleep 1; done; exec tail -f /var/log/syslog >/dev/ttyS0) </dev/null >/dev/null 2>&1 &' \
		>"$work/add/$startup/S99install-test"
	# With Secure Boot, the kernel's own word on it goes there first: a firmware that has none is known at once.
	[[ $firmware != secureboot ]] ||
		echo "dmesg 2>/dev/null | grep 'secureboot: ' >/dev/ttyS0 2>/dev/null || true" >>"$work/add/$startup/S99install-test"
	added+=("$startup/S99install-test")
	chmod 755 "$work/add/tare/debian-hooks.sh"
	(cd "$work/add" && printf '%s\n' "${added[@]}" | cpio --quiet -o -H newc -R 0:0) | gzip -1 >"$work/add.gz"
	cat "$work/initrd.gz" "$work/add.gz" >"$out/initrd.gz"
}

# This tree's scripts, into the folder given: debian-late.sh and install.sh.
tree_files() {
	cp "$here/debian-late.sh" "$here/install.sh" "$1/"
}
# This tree's packages, into the folder given, each as NAME.deb, which is how the image has them: taken from the
# folder TARE_PACKAGES, or built first, once, as build-debian-iso.sh does either. Not for an image with the system on
# it, which has them installed already.
built_packages=${TARE_PACKAGES:-}
tree_packages() {
	local name built
	if [[ -z $built_packages ]]; then
		say "building Tare's packages from this tree..."
		built_packages=$work/packages
		# Each says itself what is wrong. Their steps are not said here: the line above is this one's.
		"$here/../packages/build.sh" "${TARE_VERSION:-0~dev}" "$built_packages" >/dev/null || exit 1
		"$here/../packages/icons.sh" "${TARE_VERSION:-0~dev}" "$built_packages" >/dev/null || exit 1
		"$here/../packages/tare-sources.sh" "${TARE_VERSION:-0~dev}" "$built_packages" >/dev/null || exit 1
		"$here/../packages/store.sh" "${TARE_VERSION:-0~dev}" "$built_packages" >/dev/null || exit 1
		"$here/../packages/git-accounts.sh" "${TARE_VERSION:-0~dev}" "$built_packages" >/dev/null || exit 1
	fi
	mkdir -p "$1"
	for name in "${tare_packages[@]}"; do
		built=("$built_packages/${name}"_*.deb)
		[[ ${#built[@]} == 1 && -s ${built[0]} ]] ||
			fail "$built_packages does not have one package $name: make packages builds them, in dist/packages."
		cp -- "${built[0]}" "$1/$name.deb"
	done
}

# The answers: the image's or the tree's own, and after them the test's, to all that the installer still asks.
# A machine with no network card gets the answer of "Go on without a network": the installer's network step
# then asks for the computer's name alone, and does not stop to say that it found no card.
# The language is English, or the one TARE_TEST_LANGUAGE names. The last answer is to the installer's last screen,
# which waits for the installation media to come out before the restart. With TARE_TEST_NVIDIA, one more says that
# the computer has a graphics card of NVIDIA's; what the installer then shows, the code, is not answered here.
answers() {
	local locale=en_US.UTF-8
	[[ -z $language ]] || locale=pt_PT.UTF-8
	cat
	[[ -n ${TARE_TEST_NIC:-} ]] || printf '%s\n' '' 'd-i netcfg/enable boolean false'
	[[ -z $nvidia ]] || printf '%s\n' '' 'd-i tare/nvidia-card boolean true'
	printf '%s\n' '' '### install-test.sh: what the installer still asks, answered for a test with nobody at it' \
		"d-i debian-installer/language string ${language:-en}" 'd-i debian-installer/country string PT' \
		"d-i debian-installer/locale string $locale" 'd-i keyboard-configuration/xkb-keymap select pt' \
		'd-i ethdetect/module_select select no ethernet card' \
		"d-i netcfg/get_hostname string $host" "d-i netcfg/hostname string $host" \
		'd-i time/zone string Europe/Lisbon' \
		'd-i passwd/user-fullname string Tare Test' "d-i passwd/username string $user" \
		"d-i passwd/user-password password $user" "d-i passwd/user-password-again password $user" \
		'd-i user-setup/allow-password-weak boolean true' \
		'd-i partman-auto/disk string /dev/vda' 'd-i partman-auto/method string regular' \
		'd-i partman-auto/choose_recipe select atomic' 'd-i partman-lvm/device_remove_lvm boolean true' \
		'd-i partman-md/device_remove_md boolean true' 'd-i partman-efi/non_efi_system boolean true' \
		'd-i partman-partitioning/confirm_write_new_label boolean true' \
		'd-i partman/choose_partition select finish' 'd-i partman/confirm boolean true' \
		'd-i partman/confirm_nooverwrite boolean true' \
		'd-i finish-install/reboot_in_progress note'
}

# What stands in the installer where debian-hooks.sh was, for its own shell (BusyBox): it names each step on
# the serial port as it starts and as it ends, with the step's exit code, and runs the real one, which is
# beside it. Before the step named in /install-test/pause it waits for the test's disc of files, in the
# machine's second drive, which the test puts in once it has saved the machine, or started it from a saved one:
# the disc has the scripts and the packages to go on with, where they are the tree's, and the next step to wait
# before, if any. The tree's packages, which the test brought to /install-test/packages, are in the place of the
# image's while the last step runs: debian-hooks.sh takes them from the disc, which cannot be written. Not where the new
# system came from the image, which its file 00tare-install says until that step has run: it has its packages, so
# nothing reads them from the disc, and with a folder over a part of it debian-hooks.sh could not unmount the disc, as
# it does for apt to install the language's packages from it.
# After the step key, it says the code that the firmware was asked to take the key of NVIDIA's driver with, from
# where debian-hooks.sh keeps it in the installer's memory: the installer shows it on its screen alone.
steps_script() {
	cat <<'EOF'
#!/bin/sh
# install-test.sh's: see its steps_script.
step=${1:-}
say() {
	echo "install-test: $1" >/dev/ttyS0 2>/dev/null || true
}
take_files() {
	mkdir -p /install-test/disc
	for device in /dev/sr[0-9]*; do
		[ -b "$device" ] || continue
		mount -t iso9660 -o ro "$device" /install-test/disc 2>/dev/null || continue
		if [ -e /install-test/disc/install-test ]; then
			cat /install-test/disc/install-test >/install-test/pause
			[ ! -s /install-test/disc/debian-hooks.sh ] || cp /install-test/disc/debian-hooks.sh /install-test/
			for file in debian-late.sh install.sh; do
				[ ! -s "/install-test/disc/$file" ] || cp "/install-test/disc/$file" /tare/
			done
			if [ -d /install-test/disc/packages ]; then
				rm -rf /install-test/packages
				cp -R /install-test/disc/packages /install-test/packages
			fi
			umount /install-test/disc
			return 0
		fi
		umount /install-test/disc
	done
	return 1
}
# The network step also runs for other uses, with arguments: those are not the step.
if [ $# -gt 1 ]; then
	exec sh /install-test/debian-hooks.sh "$@"
fi
if [ -n "$step" ] && [ "$step" = "$(cat /install-test/pause 2>/dev/null)" ]; then
	: >/install-test/pause
	say "waiting before $step"
	until take_files; do sleep 1; done
	say "going on with $step"
fi
# The firmware that the test has the installer find (/install-test/firmware names the file of its disc): where the
# installer keeps what it finds, before the first of the two steps that install from there, and once.
if [ "$step" = packages ] || [ "$step" = late ]; then
	if [ -s /install-test/firmware ] && [ ! -e /install-test/firmware-found ]; then
		: >/install-test/firmware-found
		mkdir -p /var/cache/firmware
		if cp "/cdrom/firmware/$(cat /install-test/firmware)" /var/cache/firmware/ 2>/dev/null; then
			say "firmware found: $(cat /install-test/firmware)"
		else
			say "no firmware to find: $(cat /install-test/firmware)"
		fi
	fi
fi
say "$step"
code=0
placed=
if [ "$step" = late ] && [ -d /install-test/packages ] && [ ! -e /target/etc/apt/apt.conf.d/00tare-install ]; then
	if mount -o bind /install-test/packages /cdrom/tare/packages; then
		placed=1
	else
		say "no place for the tree's packages"
		code=1
	fi
fi
[ "$code" != 0 ] || sh /install-test/debian-hooks.sh "$@" || code=$?
[ -z "$placed" ] || umount /cdrom/tare/packages || true
if [ "$step" = key ] && [ -s /tmp/tare.driver-key ]; then
	say "key code $(cat /tmp/tare.driver-key)"
fi
say "$step ended $code"
exit "$code"
EOF
}

# The disc of files for a machine that waits before a step: the step to wait before next, if any, and the
# tree's scripts and packages where the test uses those.
files_disc() {
	mkdir -p "$work/disc"
	echo "$save" >"$work/disc/install-test"
	if [[ $files == tree ]]; then
		cp "$here/debian-hooks.sh" "$work/disc/"
		tree_files "$work/disc"
		[[ -n $has_system ]] || tree_packages "$work/disc/packages"
	fi
	xorriso -as mkisofs -quiet -R -V INSTALLTEST -o "$out/files.iso" "$work/disc" 2>"$work/xorriso.log" ||
		fail "Unable to write the disc of files: $(tail -n 3 "$work/xorriso.log")"
}

# The machine's screen, as a picture, asked of QEMU's monitor. QEMU writes a PPM: three lines of text, then
# three bytes a pixel.
whole() {
	local header width height
	[[ -s $1 ]] || return 1
	header=$(head -n 3 "$1" | wc -c)
	read -r _ width height _ < <(head -n 3 "$1" | tr '\n' ' ')
	[[ $width =~ ^[0-9]+$ && $height =~ ^[0-9]+$ ]] && (($(stat -c %s "$1") == header + width * height * 3))
}
# tell COMMAND: the command, to QEMU's monitor, which is there as long as the machine is.
tell() {
	[[ -n $monitor ]] || return 1
	{ printf '%s\n' "$1" >&"$monitor"; } 2>/dev/null
}
shoot() {
	rm -f "$1"
	tell "screendump $1" || return 1
	for _ in {1..50}; do
		sleep 0.2
		! whole "$1" || return 0
	done
	return 1
}
# keep NAME: the screen as it is, as OUT_DIR/FIRMWARE-NAME.ppm and .png.
keep() {
	local picture=$out/$firmware-$1.ppm
	rm -f "$picture" "${picture%.ppm}.png"
	shoot "$picture" || return 1
	! command -v pnmtopng >/dev/null || pnmtopng "$picture" >"${picture%.ppm}.png" 2>/dev/null ||
		rm -f "${picture%.ppm}.png"
}
# The test has failed: the screen as it was then is kept, and the machine ends with the test.
stop() {
	local picture=''
	! keep "$1" || picture=" The screen then is $out/$firmware-$1.ppm."
	fail "$firmware: $2$picture"
}
# Secure Boot was asked for, and the installer's kernel, the first thing the firmware started, says that it is
# off: the firmware is not one that has it. Such a firmware does not keep its settings in this machine either, and
# would start the image again.
no_secure_boot() {
	stop install "Secure Boot is off in the installer: $ovmf_code and $ovmf_vars are not OVMF's firmware with Secure Boot and its settings with Microsoft's keys."
}

# The machine: four gigabytes and up to four processors, the disk as a virtio one, two drives for discs (the
# image, and the test's files, empty until they are given) and the port QEMU's guest agent answers on, which is
# a pair of pipes here.
cpus=$(nproc 2>/dev/null || echo 2)
((cpus <= 4)) || cpus=4
mkfifo "$work/agent.in" "$work/agent.out"
machine=(qemu-system-x86_64 -machine "q35,accel=$accel" -cpu max -m 4096 -smp "$cpus" -display none -vga none
	-device 'VGA,edid=on,xres=1920,yres=1080' -no-reboot -monitor stdio
	-drive "if=virtio,format=$format,cache=unsafe,file=$disk"
	-drive "if=none,id=image,media=cdrom,readonly=on,format=raw,file=$iso" -device 'ide-cd,drive=image,bus=ide.0'
	-drive 'if=none,id=files,media=cdrom,readonly=on' -device 'ide-cd,drive=files,bus=ide.1'
	-device virtio-serial-pci -chardev "pipe,id=agent,path=$work/agent"
	-device 'virtserialport,chardev=agent,name=org.qemu.guest_agent.0')
if [[ -n ${TARE_TEST_NIC:-} ]]; then
	machine+=(-nic 'user,model=virtio-net-pci')
else
	machine+=(-nic none)
fi
append='vga=791 --- quiet'
if [[ $firmware != bios ]]; then
	find_ovmf
	vars=$out/vars.$format
	machine+=(-drive "if=pflash,format=raw,readonly=on,file=$ovmf_code" -drive "if=pflash,format=$format,file=$vars")
	append='--- quiet'
fi
# The installer, started by QEMU itself: the image's kernel, and its installer with the test's files.
installer=(-kernel "$out/vmlinuz" -initrd "$out/initrd.gz" -append "$append")
# With Secure Boot, the firmware's settings are written by the firmware alone. The installer's kernel does not
# come through shim, which is what knows Debian's key, so the firmware is told to start it as it is: with the
# loader that OVMF calls its legacy one, and means to take away. What does the same then is QEMU's -shim (QEMU 10
# and later), with the image's own shim given beside the kernel. The new system starts from its disk, where
# nothing of the kind is said: shim, GRUB and the kernel are each checked.
if [[ $firmware == secureboot ]]; then
	machine+=(-machine 'q35,smm=on' -global 'driver=cfi.pflash01,property=secure,value=on')
	installer=(-fw_cfg 'name=opt/org.tianocore/EnableLegacyLoader,string=yes' "${installer[@]}")
fi

# start ARGUMENT...: the machine, with those arguments more. QEMU's monitor is its input. The shell forgets a
# co-process's own names once it ends: these two stay.
start() {
	coproc VM { exec "${machine[@]}" "$@" >"$work/qemu.log" 2>&1; }
	qemu_pid=$VM_PID
	exec {monitor}>&"${VM[1]}"
}
running() {
	kill -0 "$qemu_pid" 2>/dev/null
}
# The machine has ended, by itself or as asked. Its monitor's number is forgotten: the shell takes it for another
# file, such as the terminal, and a command would be written there.
ended() {
	wait "$qemu_pid" 2>/dev/null || true
	exec {monitor}>&-
	qemu_pid='' monitor=''
}

if [[ -n $from ]]; then
	[[ -s $state && $(head -n 1 "$state") == "$firmware $iso" && -s $out/vmlinuz && -s $out/initrd.gz && -s $disk ]] ||
		fail "$out has no machine saved from $iso with $firmware: run with TARE_TEST_SAVE=$from first."
	# The installer has read its answers, the language among them. A state file with no language is of an older run.
	saved_language=$(sed -n 2p "$state")
	[[ -z $saved_language || $saved_language == "${language:-en}" ]] ||
		fail "$out has a machine saved with the language $saved_language, and not ${language:-en}: give TARE_TEST_LANGUAGE as in the run that saved it."
	qemu-img snapshot -l "$disk" | awk -v name="$from" '$2 == name {found = 1} END {exit !found}' ||
		fail "$disk has no machine saved before $from: run with TARE_TEST_SAVE=$from first."
	files_disc
	say "starting the machine saved before $from, with $accel..."
	start "${installer[@]}" -serial "file:$log" -loadvm "$from"
	tell "change files $out/files.iso raw" || true
else
	prepare
	rm -f "$out"/disk.raw "$out"/disk.qcow2 "$out"/vars.raw "$out"/vars.qcow2
	if [[ $format == qcow2 ]]; then
		qemu-img create -q -f qcow2 "$disk" 24G
	else
		truncate -s 24G "$disk"
	fi
	if [[ $firmware != bios && $format == qcow2 ]]; then
		qemu-img convert -f raw -O qcow2 "$ovmf_vars" "$vars"
	elif [[ $firmware != bios ]]; then
		cp "$ovmf_vars" "$vars"
	fi
	printf '%s\n' "$firmware $iso" "${language:-en}" >"$state"
	say "installing with $accel, the $files's answers and scripts and the test's own answers..."
	start "${installer[@]}" -serial "file:$log"
fi

# The install, followed in the installer's log: each stage of the installer and each step of debian-hooks.sh is
# said as it starts. A step that fails ends the test, and so does an installer with nothing new in its log or on
# its screen for too long: it has asked something the answers do not have, or it has stopped.
# The end of the step network is when the install's own time starts, in partitioned.
limit=$(patient 2400) quiet=$(patient 300)
began=$SECONDS changed=$SECONDS lines=0 size=0 picture='' turn=0 done_late='' saved='' partitioned=''
# The step key: the installer's log says that the firmware was asked and that the code is shown, which waits for
# someone to read it. The test goes on from it with the Enter key, as often as it takes, until the step has ended.
key_shown='' key_ended='' key_code=''
follow() {
	local total line step code
	[[ -e $log ]] || return 0
	total=$(wc -l <"$log")
	((total > lines)) || return 0
	while IFS= read -r line; do
		line=${line%$'\r'}
		case $line in
		"install-test: waiting before "*)
			step=${line##* }
			[[ $step == "$save" ]] || continue
			say "before $step, after $(clock): saving the machine..."
			tell stop && tell "savevm $save" && tell quit || true
			saved=1
			;;
		"install-test: going on with "*)
			tell 'eject files' || true
			say "going on with ${line##* }"
			;;
		"install-test: no place for the tree's packages")
			stop install "the installer could not put the tree's packages in the place of the image's, after $(clock): $iso has no /tare/packages, or nothing could be mounted over it. Its log is $log."
			;;
		"install-test: firmware found: "*)
			say "the installer has ${line##* } as firmware that the computer needs, after $(clock)"
			;;
		"install-test: no firmware to find: "*)
			stop install "the installer's disc has no /firmware/${line##* }, which its list of firmware names, after $(clock): the new system could not show where it takes a computer's firmware from. Its log is $log."
			;;
		"install-test: key code "*) key_code=${line##* } ;;
		"install-test: "*" ended "*)
			read -r _ step _ code <<<"$line"
			[[ $step != late || $code != 0 ]] || done_late=1
			[[ $step != key ]] || key_ended=1
			[[ $step != network ]] || partitioned=$(date +%s)
			[[ $code == 0 || $step == connect ]] ||
				stop install "debian-hooks.sh $step failed with $code after $(clock): see $log."
			;;
		"install-test: "*) say "debian-hooks.sh ${line#install-test: }, after $(clock)" ;;
		*"tare: The firmware was asked to take the key of NVIDIA's driver at the next start"*"the code is shown")
			key_shown=1
			say "the installer shows the code for the key of NVIDIA's driver, after $(clock)"
			;;
		*'secureboot: Secure boot disabled'*) [[ $firmware != secureboot ]] || no_secure_boot ;;
		*"main-menu["*"Menu item '"*"' selected")
			line=${line#*Menu item \'}
			say "the installer's ${line%%\'*}, after $(clock)"
			;;
		esac
	done < <(sed -n "$((lines + 1)),${total}p" "$log")
	lines=$total
}
while running; do
	follow
	[[ -z $saved ]] || break
	[[ -z $key_shown || -n $key_ended ]] || tell 'sendkey ret' || true
	if ((turn++ % 5 == 0)); then
		now=$(stat -c %s "$log" 2>/dev/null || echo 0)
		! shoot "$work/frame.ppm" || now+=" $(cksum <"$work/frame.ppm")"
		if [[ $now != "$size $picture" ]]; then
			size=${now%% *} picture=${now#"$size"} picture=${picture# } changed=$SECONDS
		fi
	fi
	((SECONDS - changed < quiet)) ||
		stop install "nothing new in the installer's log or on its screen for $quiet seconds, after $(clock): it asks what the answers do not have, or it has stopped. Its log is $log."
	((SECONDS - began < limit)) || stop install "the install did not end in $limit seconds. Its log is $log."
	sleep 2
done
ended
follow
restarted=$(date +%s)
if [[ -n $saved ]]; then
	qemu-img snapshot -l "$disk" | awk -v name="$save" '$2 == name {found = 1} END {exit !found}' ||
		fail "$firmware: QEMU did not save the machine: $(tail -n 3 "$work/qemu.log")"
	say "the machine as it was before $save is saved in $out: TARE_TEST_FROM=$save goes on from there"
	exit 0
fi
[[ -n $done_late ]] ||
	fail "$firmware: the machine ended after $(clock) before the install did: $(tail -n 3 "$work/qemu.log") Its log is $log."
say "installed, after $(clock)"
# With a card of NVIDIA's and Secure Boot, the installer has asked the firmware to take the driver's key, and shown
# the code: four digits, each 1 to 9, which the test has from the installer's memory.
if [[ -n $nvidia && $firmware == secureboot && -z $from ]]; then
	[[ -n $key_shown && $key_code =~ ^[1-9]{4}$ ]] ||
		fail "$firmware: the installer did not ask the firmware to take the key of NVIDIA's driver, or showed no code of four digits (the code it kept: ${key_code:-none}). What it says of the key: $(grep -a "tare: .*\(NVIDIA\|firmware\)" "$log" | tail -n 1 || true) Its log is $log."
fi

# The new system, started from the disk, which stays as the install left it: what this start writes is thrown
# away. QEMU's guest agent, which the installer puts in a system installed in QEMU, answers on the pipes once
# the system is up, and runs what the test asks.
exec {agent_in}<>"$work/agent.in" {agent_out}<>"$work/agent.out"
reply=''
# ask JSON [SECONDS]: one question to the agent, and its answer in reply.
ask() {
	printf '%s\n' "$1" >&"$agent_in"
	IFS= read -r -t "${2:-10}" reply <&"$agent_out"
}
# The agent is there once it gives back a number of ours: answers to earlier questions are read past.
agent_up() {
	local number=$((RANDOM + 1))
	printf '{"execute":"guest-sync","arguments":{"id":%d}}\n' "$number" >&"$agent_in"
	while IFS= read -r -t 2 reply <&"$agent_out"; do
		[[ $(jq -r '.return // empty' <<<"$reply" 2>/dev/null) != "$number" ]] || return 0
	done
	return 1
}
# guest COMMAND [SECONDS]: the command in the new system's shell, as root: its output in output, its exit code as
# ours. The command has a minute to end, or the seconds given.
output=''
guest() {
	local pid tries
	ask "$(jq -cn --arg command "$1" \
		'{execute: "guest-exec", arguments: {path: "/bin/sh", arg: ["-c", $command], "capture-output": true}}')" || return 125
	pid=$(jq -r '.return.pid // empty' <<<"$reply")
	[[ -n $pid ]] || return 125
	for ((tries = ${2:-60} * 2; tries > 0; tries--)); do
		ask "{\"execute\":\"guest-exec-status\",\"arguments\":{\"pid\":$pid}}" || return 125
		if [[ $(jq -r '.return.exited' <<<"$reply") == true ]]; then
			output=$(jq -r '.return["out-data"] // empty' <<<"$reply" | base64 -d)
			return "$(jq -r '.return.exitcode // 125' <<<"$reply")"
		fi
		sleep 0.5
	done
	return 125
}
# login_screen NAME: the system that started at began has until limit seconds after it to show its login screen:
# the graphical target, with the display manager running. NAME is the picture of a screen that does not.
login_screen() {
	until guest 'systemctl is-active --quiet graphical.target display-manager.service'; do
		running || fail "$firmware: QEMU stopped as the new system started: $(tail -n 3 "$work/qemu.log")"
		((SECONDS - began < limit)) || {
			guest 'systemctl list-jobs --no-legend --plain; systemctl --failed --no-legend --plain' || true
			stop "$1" "the new system did not reach its login screen in $limit seconds. Its jobs and failed units: ${output:-none}"
		}
		sleep 1
	done
}
# The screen once it is drawn: two pictures the same, a moment apart.
drawn() {
	for _ in {1..15}; do
		shoot "$work/frame.ppm" || break
		now=$(cksum <"$work/frame.ppm")
		[[ $now != "$picture" ]] || break
		picture=$now
		sleep 1
	done
}
# restart_guest NAME: the new system, restarted in the machine as it is, until its guest agent answers again.
# The agent of the start before still answers while the system goes down: the one that counts gives another
# boot ID. The agent does not answer the question that restarts it.
restart_guest() {
	local before
	guest 'cat /proc/sys/kernel/random/boot_id' && [[ -n $output ]] ||
		stop "$1" 'the new system did not say which start of it this is, to tell the next one by.'
	before=$output
	printf '%s\n' '{"execute":"guest-shutdown","arguments":{"mode":"reboot"}}' >&"$agent_in"
	began=$SECONDS
	until agent_up && guest 'cat /proc/sys/kernel/random/boot_id' && [[ -n $output && $output != "$before" ]]; do
		running || fail "$firmware: QEMU stopped as the new system restarted: $(tail -n 3 "$work/qemu.log")"
		((SECONDS - began < limit)) ||
			stop "$1" "the new system's guest agent did not answer from another start in $limit seconds of being asked to restart: it did not go down, or did not start again, or not all the way."
		sleep 1
	done
}
# one_line TEXT: the text on one line, as a message has it.
one_line() {
	local text
	text=$(tr -s '[:space:]' ' ' <<<"$1")
	text=${text# }
	printf '%s' "${text% }"
}
# With UEFI, the log of what the test found of GRUB and the firmware, and with Secure Boot of what it did there.
# logged COMMAND [SECONDS]: the command in the new system, with what it said and how it ended in that log.
# The log starts, and goes on after each restart, with which start of the system it is, the firmware's boot
# entries with the one it started from, and the loaders' folders with their menu files.
grub_log=$out/$firmware-grub.log
readonly grub_state='cat /proc/sys/kernel/random/boot_id; efibootmgr; ls -l /boot/efi/EFI/*; cat /boot/efi/EFI/*/grub.cfg'
logged() {
	local code=0
	output=''
	guest "{ $1; } 2>&1" "${2:-}" || code=$?
	printf '$ %s\n%s\n(ended %d, after %s)\n\n' "$1" "$output" "$code" "$(clock)" >>"$grub_log"
	return "$code"
}
# The firmware's own word, in the new system: the last byte of its SecureBoot variable is 1. What the variable has
# is in the log, and in output.
secure_boot_on() {
	logged 'od -An -tu1 /sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c' || return 1
	[[ $output == *' 1' ]]
}
# not_secure NAME WHICH: that start of the new system did not say that Secure Boot is on. What its variable had
# is said, since the cause may be another than the firmware: a system that did not start with UEFI has none.
not_secure() {
	stop "$1" "$2 does not say that Secure Boot is on: the firmware's SecureBoot variable, whose last byte is 1 when it is, has $(one_line "${output:-not been read}") there. See $grub_log."
}
# The folders of the EFI partition, which are the boot loaders it has, in output: sorted, on one line.
efi_folders() {
	guest 'ls /boot/efi/EFI | LC_ALL=C sort | xargs'
}
# GRUB under Tare's name, asked of the new system's shell. Its folder has shim, the loader and the loader's menu
# file, and Debian's folder is gone. The firmware's boot entry that the system started from is the first of the
# firmware's order, and it starts shim in that folder.
readonly tare_folder='[ -s /boot/efi/EFI/tare/shimx64.efi ] && [ -s /boot/efi/EFI/tare/grubx64.efi ] && [ -s /boot/efi/EFI/tare/grub.cfg ] && [ ! -e /boot/efi/EFI/debian ]'
# shellcheck disable=SC2016 # the new system's own variables
readonly from_tare='entries=$(efibootmgr) && current=$(printf "%s\n" "$entries" | sed -n "s/^BootCurrent: //p") && [ -n "$current" ] && printf "%s\n" "$entries" | grep -q "^BootOrder: $current" && printf "%s\n" "$entries" | grep -q "^Boot$current\\* tare[[:space:]].*\\\\EFI\\\\tare\\\\shimx64\\.efi"'

# What was installed has to be Tare's. check WHAT TEST SHOW: TEST is a command for the new system's shell that
# ends with 0 where WHAT is as Tare has it, and SHOW one that says what is there. Where it is not as Tare has it,
# WHAT and what SHOW said go to the list of what is wrong: every check is made, and the list is said whole.
# Both commands, with what each said and how it ended, go to the file of the checks, for a run where all is well
# too: asked COMMAND CODE ANSWER writes one there. The file starts with the image, by its SHA-256.
wrong=()
asked() {
	printf '$ %s\n%s(ended %d)\n' "$1" "${3:+$3$'\n'}" "$2" >>"$checks_log"
}
check() {
	local code=0 shown=0
	printf '\n== %s\n' "$1" >>"$checks_log"
	output=''
	guest "$2" || code=$?
	asked "$2" "$code" "$output"
	output='no answer'
	if ((code != 125)); then
		output=''
		guest "{ $3; } 2>&1" || shown=$?
		asked "$3" "$shown" "$output"
	fi
	((code)) || return 0
	wrong+=("$1 (found: $(one_line "${output:-nothing}"))")
}
# kept: what the test says last, to the reader and to the end of the file of the checks.
kept() {
	tee -a "$checks_log"
}
# in_log WHAT has|lacks|once PATTERN [TAG]: a check like those, of the installer's log, which is this computer's file:
# that it has a line with the pattern, or has none, or has exactly one. With lacks, lines logged under TAG, the word
# after the time, are left out.
in_log() {
	local found count except="^[A-Z][a-z]+ +[0-9]+ [0-9:]+ ${4:-}(\[[0-9]+\])?: "
	printf '\n== %s\n' "$1" >>"$checks_log"
	if [[ -n ${4:-} ]]; then
		found=$(grep -aE "$3" "$log" | grep -avE "$except" | head -n 3 || true)
		asked "grep -aE '$3' $log | grep -avE '$except' | head -n 3" 0 "$found"
	else
		found=$(grep -aE "$3" "$log" | head -n 3 || true)
		asked "grep -aE '$3' $log | head -n 3" 0 "$found"
	fi
	if [[ $2 == has ]]; then
		[[ -n $found ]] || wrong+=("$1 (found: no such line in $log)")
	elif [[ $2 == once ]]; then
		count=$(grep -acE "$3" "$log" || true)
		if ((count == 0)); then
			wrong+=("$1 (found: no such line in $log)")
		elif ((count > 1)); then
			wrong+=("$1 (found: $count such lines in $log: $(one_line "$found"))")
		fi
	else
		[[ -z $found ]] || wrong+=("$1 (found: $(one_line "$found"))")
	fi
}
# keep_list NAME COMMAND [SECONDS]: what the command says in the new system, as OUT_DIR/FIRMWARE-NAME.txt. One that
# fails is no fault of the install: it is said, and there is no file, which is not to be taken for an empty list.
keep_list() {
	local code=0 file=$out/$firmware-$1.txt
	guest "$2" "${3:-}" || code=$?
	if ((code)); then
		say "the new system did not give its list for $file: the command ended with $code"
		return 0
	fi
	printf '%s' "${output:+$output$'\n'}" >"$file"
}
# A line that a script of Tare's packages writes when a part of it failed, or debian-late.sh when the packages were
# left out or, on a system from the image, GRUB kept its name or no certificate was made, or dpkg when one could not
# be set up, or debian-hooks.sh when tasksel could not install the language's packages or the disc did not come back
# after it. The scripts end with 0 all the
# same, so the line is all there is to see. And the installer's own line on a part of its post-base-installer.d that
# failed, which it goes on from: one of them finds the firmware and the microcode. Its like on apt-setup's part for
# Debian's mirror is in every install without a network, and is no fault.
readonly script_errors='(grub-name|boot-theme|tare-boot-fonts|tare-release|tare-branding|tare-desktop-settings|desktop-settings|tare-theme|tare-sources): |debian-late: (Tare.s packages|grub-name failed|the computer.s own certificate could not be made)|The language.s packages are not installed: tasksel|The installation disc could not be mounted again|dpkg: error processing package (gnome-shell-extension-)?tare-|/usr/lib/post-base-installer\.d/[^ ]+ returned error code'
installed_checks() {
	local setup=/var/log/tare/system.log apt=/var/log/apt/term.log as_user="runuser -u $user -- gsettings get" found
	local launcher=/usr/local/share/applications/libreoffice-startcenter.desktop picture
	local boxes='gnome-boxes libvirt-daemon-driver-storage-logical libvirt-daemon-driver-storage-iscsi'
	# shellcheck disable=SC2016 # the new system's own variable
	local music='for type in audio/flac audio/ogg audio/mpeg; do LC_ALL=C XDG_CURRENT_DESKTOP=GNOME gio mime $type | head -n 1; done'
	local dumps_off=/etc/systemd/coredump.conf.d/tare-coredump-off.conf
	local downloads='Get:[0-9]+ https?://'
	local setting='GSETTINGS_BACKEND=memory gsettings get org.gnome.desktop' place=/usr/share/backgrounds/tare/
	# Each file that the three picture settings name, read as the first account by GNOME's image library, which
	# says its size.
	# shellcheck disable=SC2016 # the new system's own variables
	picture='uris=$(for key in "background picture-uri" "background picture-uri-dark" "screensaver picture-uri"; do GSETTINGS_BACKEND=memory gsettings get org.gnome.desktop.$key; done | tr -d "'\''" | sort -u) && [ -n "$uris" ] && for uri in $uris; do runuser -u '"$user"' -- gjs -c "const p = imports.gi.GdkPixbuf.Pixbuf.new_from_file(ARGV[0]); print(ARGV[0], p.get_width(), p.get_height())" "${uri#file://}" || exit 1; done'
	{
		printf '# What install-test.sh asked of the system installed from %s with %s, and what it answered.\n' "$iso" "$firmware"
		printf '# SHA-256 of the image: %s\n' "$image_sum"
		if [[ $files == tree && -n $has_system ]]; then
			echo "# Its answers and scripts were the tree's, and its packages the image's."
		else
			printf "# Its answers, scripts and packages were the %s's.\n" "$files"
		fi
	} >"$checks_log"
	# shellcheck disable=SC2016 # the new system's own variables
	check 'its name' '. /etc/os-release && [ "$PRETTY_NAME" = Tare ] && [ "$ID" = tare ]' \
		'. /etc/os-release; echo "$PRETTY_NAME, with the ID $ID"'
	# shellcheck disable=SC2016
	check 'packages half installed' '[ -z "$(dpkg --audit)" ]' 'dpkg --audit'
	# shellcheck disable=SC2016
	check "the vendor's logos" '[ "$(readlink -f /usr/share/images/vendor-logos)" = /usr/share/tare/logos ]' \
		'readlink -f /usr/share/images/vendor-logos'
	check "GRUB's menu" "grep -q \"^menuentry 'Tare GNU/Linux'\" /boot/grub/grub.cfg" "grep '^menuentry ' /boot/grub/grub.cfg"
	# shellcheck disable=SC2016
	check 'the boot screen' '[ "$(plymouth-set-default-theme)" = tare ]' plymouth-set-default-theme
	# The install builds the initramfs once, at its end (debian-hooks.sh initramfs): that one has Tare's boot screen,
	# which no earlier one could have. And the switch that kept the install from building it each time is on again,
	# in a file that is as its package has it: left off, no change would reach the initramfs of this system again.
	# shellcheck disable=SC2016
	check 'the boot screen in the initramfs' \
		'lsinitramfs "/boot/initrd.img-$(uname -r)" | grep -Fqx usr/share/plymouth/themes/tare/tare.plymouth' \
		'lsinitramfs "/boot/initrd.img-$(uname -r)" | grep plymouth/themes/; ls -l /boot'
	# And the font it writes in, which only Tare's own hook puts there (tare-boot-fonts): without it the screen that
	# shows while updates are installed has a box for each letter.
	# shellcheck disable=SC2016
	check "the boot screen's font in the initramfs" \
		'lsinitramfs "/boot/initrd.img-$(uname -r)" | grep -q "^usr/share/fonts/opentype/cantarell/."' \
		'lsinitramfs "/boot/initrd.img-$(uname -r)" | grep usr/share/fonts/'
	# shellcheck disable=SC2016
	check "the initramfs's switch" \
		'grep -Fqx update_initramfs=yes /etc/initramfs-tools/update-initramfs.conf && [ -z "$(dpkg --verify initramfs-tools)" ]' \
		"grep '^update_initramfs' /etc/initramfs-tools/update-initramfs.conf; dpkg --verify initramfs-tools"
	# The firmware that the installer was given to find (firmware_name, above): the pool's, and not the installer's own
	# older file of it.
	# shellcheck disable=SC2016 # dpkg-query's own field
	[[ -z $firmware_name ]] || check "the computer's firmware, from the image's packages" \
		'[ "$(dpkg-query -W -f='\''${Version}'\'' '"$firmware_name"' 2>/dev/null)" = '\'"$firmware_version"\'' ]' \
		"dpkg-query -W $firmware_name"
	# shellcheck disable=SC2016
	check 'the package tare-desktop-settings' \
		'[ "$(dpkg-query -W -f='\''${Status}'\'' tare-desktop-settings)" = '\''install ok installed'\'' ]' \
		'dpkg-query -W -f='\''${Status}'\'' tare-desktop-settings'
	check 'the wallpaper' \
		'GSETTINGS_BACKEND=memory gsettings get org.gnome.desktop.background picture-uri-dark | grep -Fq /usr/share/backgrounds/tare/' \
		'GSETTINGS_BACKEND=memory gsettings get org.gnome.desktop.background picture-uri-dark'
	# That is the picture of GNOME's dark style. The light style, which is GNOME's own default, has its own
	# setting, and so has the lock screen: the package sets all three.
	check 'the wallpaper of the light style' "$setting.background picture-uri | grep -Fq $place" \
		"$setting.background picture-uri"
	check "the lock screen's picture" "$setting.screensaver picture-uri | grep -Fq $place" \
		"$setting.screensaver picture-uri"
	# And each picture they name is one that GNOME draws: its image library, asked as the first account, knows a
	# file by its first bytes and reads it whole. GNOME shows a plain colour for one it cannot read, and says so
	# only in the journal of a login.
	check "the pictures' files" "$picture" "$picture"
	# All of Tare's packages are set up, not the one alone.
	# shellcheck disable=SC2016
	check "Tare's packages" \
		'[ "$(dpkg-query -W -f='\''${Package} ${Status}\n'\'' '"${tare_packages[*]}"' | grep -c '\'' install ok installed$'\'')" = '"${#tare_packages[@]}"' ]' \
		'dpkg-query -W -f='\''${Package} ${Version} ${Status}\n'\'' '"${tare_packages[*]}"
	# Boxes, where the image has it: installed, and without the two of libvirt's storage drivers that the setup leaves
	# out with it, which would bring lvm2 and open-iscsi (apt_without in install.sh).
	# shellcheck disable=SC2016
	((! boxes_on_image)) || check 'Boxes, without the two storage drivers' \
		'[ "$(dpkg-query -W -f='\''${Package} ${Status}\n'\'' '"$boxes"' 2>/dev/null | grep '\'' install ok installed$'\'')" = '\''gnome-boxes install ok installed'\'' ]' \
		'dpkg-query -W -f='\''${Package} ${Status}\n'\'' '"$boxes"
	# Music, where the image has Amberol: FLAC, Ogg and MP3 open in it. Amberol's own launcher gives it MP3; FLAC and
	# Ogg are Firefox's without the list of defaults in tare-desktop-settings, which GLib reads for GNOME alone.
	# shellcheck disable=SC2016
	((! amberol_on_image)) || check 'music, in Amberol' \
		'[ "$('"$music"' | grep -c '\'': io.bassi.Amberol.desktop$'\'')" = 3 ]' "$music"
	# Fingerprint sign-in, where the image has it: the service and the part that GDM asks are installed, and sudo
	# still asks for the password, since Debian has a finger for it off and the setup leaves that so.
	# shellcheck disable=SC2016
	((! fingerprint_on_image)) || check 'fingerprint sign-in, and not for sudo' \
		'[ "$(dpkg-query -W -f='\''${Package} ${Status}\n'\'' fprintd libpam-fprintd 2>/dev/null | grep -c '\'' install ok installed$'\'')" = 2 ] && ! grep -q pam_fprintd /etc/pam.d/common-auth' \
		'dpkg-query -W -f='\''${Package} ${Status}\n'\'' fprintd libpam-fprintd; grep pam_fprintd /etc/pam.d/common-auth'
	# Crash dumps: systemd-coredump is installed, and so is the file of tare-desktop-settings that keeps them off,
	# with its two settings.
	# shellcheck disable=SC2016
	check 'crash dumps, off' \
		'[ "$(dpkg-query -W -f='\''${Status}'\'' systemd-coredump)" = '\''install ok installed'\'' ] && grep -qx Storage=none '"$dumps_off"' && grep -qx ProcessSizeMax=0 '"$dumps_off" \
		'dpkg-query -W -f='\''${Package} ${Status}\n'\'' systemd-coredump; cat '"$dumps_off"
	# The setup: its last step is the desktop's settings, the fifth of five, it ended well, and the script of
	# tare-desktop-settings, which that step runs, named no part that it could not make.
	check "the setup's log" \
		"[ \"\$(grep '^ \\[ INFO \\] [0-9]*/[0-9]* ' $setup | tail -n 1)\" = ' [ INFO ] 5/5 Desktop settings' ] && [ \"\$(tail -n 1 $setup)\" = ' [  OK  ] Tare is set up' ] && ! grep -q 'desktop-settings: not done:' $setup" \
		"grep '^ \\[ INFO \\] [0-9]*/\\|^ \\[FAILED\\] \\|desktop-settings: ' $setup | tail -n 3; tail -n 1 $setup"
	# The packages' scripts, as the installer's log has them, which is this computer's file, and as apt's own log
	# has them in the new system.
	found=$(grep -aE "$script_errors" "$log" | head -n 3 || true)
	printf "\n== the installer's log, which is this computer's %s\n" "$log" >>"$checks_log"
	asked "grep -aE '$script_errors' $log | head -n 3" 0 "$found"
	[[ -z $found ]] || wrong+=("the installer's log (found: $(one_line "$found"))")
	check "apt's log" "[ -s $apt ] && ! grep -Eq '$script_errors' $apt" "grep -E '$script_errors' $apt | head -n 3; ls -l $apt"
	# Debian's sources in apt's current format, with Debian's key named (debian-late.sh), and no sources.list,
	# which apt would ask to have modernized (debian-hooks.sh sources).
	check "Debian's sources" \
		"[ ! -e /etc/apt/sources.list ] && grep -Fqx 'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg' /etc/apt/sources.list.d/debian.sources" \
		'ls /etc/apt/sources.list /etc/apt/sources.list.d; cat /etc/apt/sources.list.d/debian.sources'
	# They name testing, and not its codename, and apt has the setting with which it goes on once testing has another
	# one (tare-release). Tare's own packages do not follow it: their source names tare. The system's own codename is
	# the one in Debian's name file, which that package moved aside.
	# shellcheck disable=SC2016
	check 'always testing' \
		'[ "$(sed -n "s/^Suites: //p" /etc/apt/sources.list.d/debian.sources | tr "\n" " ")" = "testing testing-updates testing-security " ] && [ "$(sed -n "s/^Suites: //p" /etc/apt/sources.list.d/tare.sources)" = tare ] && apt-config dump | grep -Fqx '\''Acquire::AllowReleaseInfoChange::Codename "true";'\'' && grep -q ^VERSION_CODENAME= /etc/os-release && [ "$(grep ^VERSION_CODENAME= /etc/os-release)" = "$(grep ^VERSION_CODENAME= /usr/lib/os-release.debian)" ]' \
		'grep ^Suites: /etc/apt/sources.list.d/debian.sources /etc/apt/sources.list.d/tare.sources; apt-config dump | grep ReleaseInfoChange; grep ^VERSION_CODENAME= /etc/os-release /usr/lib/os-release.debian'
	# The catalogues that list VS Code, Claude and Firefox in Tare Store (debian-late.sh), and NVIDIA's driver
	# (tare-sources, once the setup has added NVIDIA's source), each with its icon, among the system's own catalogues:
	# AppStream empties the icons of /var/lib/swcatalog. What AppStream itself finds of the four is shown with them.
	check "the apps' catalogues" \
		"[ -s /usr/share/swcatalog/xml/packages.microsoft.com.xml ] && [ -s /usr/share/swcatalog/icons/packages.microsoft.com/128x128/com.microsoft.VSCode.png ] && [ -s /usr/share/swcatalog/xml/downloads.claude.ai.xml ] && [ -s /usr/share/swcatalog/icons/downloads.claude.ai/128x128/com.anthropic.Claude.png ] && [ -s /usr/share/swcatalog/xml/packages.mozilla.org.xml ] && [ -s /usr/share/swcatalog/icons/packages.mozilla.org/128x128/firefox.png ] && [ -s /usr/share/swcatalog/xml/tare-nvidia-driver.xml ] && [ -s /usr/share/swcatalog/icons/tare/128x128/dev.tareos.NvidiaDriver.png ] && [ ! -e /var/lib/swcatalog/xml/packages.microsoft.com.xml ]" \
		'find /usr/share/swcatalog /var/lib/swcatalog/xml -type f; appstreamcli get firefox.desktop; appstreamcli get com.microsoft.VSCode.desktop; appstreamcli get com.anthropic.Claude.desktop; appstreamcli get dev.tareos.NvidiaDriver'
	# The desktop's settings that tare-desktop-settings makes from what is installed, as GNOME gives them to the
	# first account: the dock with its five apps, Tare's icons, the rules that give GTK 3 apps the accent
	# colour, LibreOffice's launcher with Tare's icon, and the service that keeps GTK 3 apps in GNOME's style.
	check 'the dock' "[ \"\$($as_user org.gnome.shell favorite-apps)\" = \"['firefox.desktop', 'org.gnome.Nautilus.desktop', 'libreoffice-startcenter.desktop', 'org.gnome.Ptyxis.desktop', 'org.gnome.Software.desktop']\" ]" \
		"$as_user org.gnome.shell favorite-apps"
	check 'the icons' "[ \"\$($as_user org.gnome.desktop.interface icon-theme)\" = \"'Tare-yellow'\" ]" \
		"$as_user org.gnome.desktop.interface icon-theme"
	# Tare's dock, top bar, task switcher and window tiling, which are packages, and True USB Write Progress: the only five extensions that are on,
	# each that has settings with its schema compiled, and none left where the setup used to download them to. And the folder icons, which
	# Tare Theme's package makes from Adwaita's.
	check 'the extensions that are on' \
		"[ \"\$($as_user org.gnome.shell enabled-extensions)\" = \"['tare-dock@tare-os', 'tare-topbar@tare-os', 'tare-task-switcher@tare-os', 'tare-tiling@tare-os', 'true-usb-progress@ktauchathuranga.github.io']\" ]" \
		"$as_user org.gnome.shell enabled-extensions"
	check "the extensions' settings schemas" \
		'[ -s /usr/share/gnome-shell/extensions/tare-dock@tare-os/schemas/gschemas.compiled ] && [ -s /usr/share/gnome-shell/extensions/tare-topbar@tare-os/schemas/gschemas.compiled ] && [ -s /usr/share/gnome-shell/extensions/tare-task-switcher@tare-os/schemas/gschemas.compiled ] && [ -s /usr/share/gnome-shell/extensions/tare-tiling@tare-os/schemas/gschemas.compiled ] && [ ! -e /usr/local/share/gnome-shell/extensions ]' \
		'ls -l /usr/share/gnome-shell/extensions/*/schemas /usr/local/share/gnome-shell 2>&1'
	# True USB Write Progress is the first account's own, whole: GNOME updates it only there.
	check "the first account's own extension" \
		"cd ~$user/.local/share/gnome-shell/extensions && [ -s true-usb-progress@ktauchathuranga.github.io/extension.js ] && [ -z \"\$(find ~$user/.local ! -user $user)\" ] && diff -r . /etc/skel/.local/share/gnome-shell/extensions" \
		"ls -lR ~$user/.local/share/gnome-shell/extensions 2>&1 | head -n 20"
	check "the first account's picture" \
		"[ ! -L ~$user/.face ] && [ ! -L /etc/skel/.face ] && cmp -s ~$user/.face /usr/share/tare/tare-face.svg && [ \"\$(stat -c %U ~$user/.face)\" = $user ]" \
		"ls -l ~$user/.face /etc/skel/.face /etc/skel-face.debian 2>&1"
	check 'the folder icons' '[ -s /usr/share/icons/Tare-yellow/scalable/places/folder.svg ]' \
		'ls -l /usr/share/icons/Tare-yellow/scalable/places 2>&1 | head -n 5'
	check "GTK 3's accent rules" '[ -s /var/lib/tare/gtk3-accent.css ] && [ -s /var/lib/tare/gtk3-accent-dark.css ]' \
		'ls -l /var/lib/tare'
	check "LibreOffice's launcher" "grep -Fqx Icon=tare-libreoffice $launcher" "grep '^Icon=' $launcher"
	# shellcheck disable=SC2016
	check 'the GTK 3 theme service' '[ "$(systemctl --global is-enabled tare-gtk3-theme.service)" = enabled ]' \
		'systemctl --global is-enabled tare-gtk3-theme.service'
	# shellcheck disable=SC2016
	check 'the icon service' '[ "$(systemctl --global is-enabled tare-icons-sync.path tare-icons-sync.service | grep -cx enabled)" = 2 ]' \
		'systemctl --global is-enabled tare-icons-sync.path tare-icons-sync.service'
	# shellcheck disable=SC2016
	check 'the sources' 'said=$(tare-sources list --json) && echo "$said" | grep -Eq '\''"title" *: *"Debian"'\''' \
		'tare-sources list --json'
	# The test's country is Portugal. In English, another country's language, the setup gives the system Portugal's formats
	# (debian-late.sh): it reads the language from this file, which a system from the image has again only by the link
	# that debian-hooks.sh copied makes. In Portuguese the language's own locale has them, and nothing is set.
	[[ -n $language ]] || check "the country's formats" "grep -Eqx 'LC_TIME=\"?pt_PT\.UTF-8\"?' /etc/default/locale" \
		"grep -E '^(LANG|LC_TIME)=' /etc/default/locale"
	# The key of NVIDIA's driver, which debian-hooks.sh key has the firmware asked for on a computer with a card of
	# NVIDIA's and Secure Boot on: the log says which of the three this install was. Where the key was asked for and
	# the test typed its code on shim's screen, the firmware knows it, and the kernel loaded it as it started, which is
	# what has it take a module signed with that key.
	if [[ -n $from ]]; then
		:
	elif [[ -z $nvidia ]]; then
		in_log "no key asked of the firmware without a card of NVIDIA's" once "tare: No graphics card of NVIDIA's: the firmware is not asked"
	elif [[ $firmware != secureboot ]]; then
		in_log 'no key asked of the firmware without Secure Boot' once "tare: Secure Boot is not on: NVIDIA's driver needs no key"
	else
		check "the key of NVIDIA's driver, which the firmware knows" \
			"LC_ALL=C mokutil --test-key /var/lib/dkms/mok.pub | grep -q ' is already enrolled\$'" \
			'mokutil --test-key /var/lib/dkms/mok.pub; ls -l /var/lib/dkms'
		check "the key of NVIDIA's driver, which the kernel loaded" \
			"grep -q 'DKMS module signing key' /proc/keys" "grep -i 'asymmetri' /proc/keys; dmesg | grep -i 'X.509'"
		check "the key of NVIDIA's driver, which is root's alone" \
			"[ \"\$(stat -c '%a %U' /var/lib/dkms/mok.key)\" = '600 root' ]" 'stat -c "%a %U %n" /var/lib/dkms/mok.key /var/lib/dkms/mok.pub'
		# The installer keeps its answers and its log in the new system: neither has the code.
		check 'the code, which the installer does not keep' \
			"! sed -n '/^Name: tare\\/driver-key\$/,/^\$/p' /var/log/installer/cdebconf/questions.dat | grep -q $key_code && ! grep -q 'tare: .*$key_code' /var/log/installer/syslog" \
			"sed -n '/^Name: tare\\/driver-key\$/,/^\$/p' /var/log/installer/cdebconf/questions.dat; grep -c '' /var/log/installer/syslog"
	fi
	[[ -z $has_system ]] || system_checks
	# With a network card there is a network, and the image still installs from itself alone. What apt takes from the
	# disc has a Get: line too, with another address. The setup's own runs of apt are in its log alone.
	# Not counted is what the installer does after all of Tare's: its finish-install.d/10apt-cdrom-setup turns the disc's
	# line off and runs apt-get update in the new system, which with a network fetches the lists. An install from any
	# image does that. Its lines are the ones under the tag finish-install.
	if [[ -n ${TARE_TEST_NIC:-} ]]; then
		check "nothing from the network, in the setup's log" "[ -s $setup ] && ! grep -Eq '$downloads' $setup" \
			"grep -E '$downloads' $setup | head -n 3; ls -l $setup"
		in_log "nothing from the network, in the installer's log" lacks "$downloads" finish-install
	fi
	[[ -z $language ]] || language_checks
	[[ $firmware != bios ]] || return 0
	# With UEFI, GRUB under Tare's name, where tare-release moved it as the installer set it up, and GRUB's answer
	# that keeps its copy in the path for removable disks, which the move goes by.
	check "GRUB's folder on the EFI partition" "$tare_folder" 'ls /boot/efi/EFI /boot/efi/EFI/*'
	check "the firmware's boot entries" "$from_tare" efibootmgr
	check "GRUB's copy for removable disks" \
		"debconf-show grub-efi-amd64 | grep -q 'grub2/force_efi_extra_removable: true'" \
		'debconf-show grub-efi-amd64 | grep extra_removable'
}

# What only an image with the system on it has to answer for: that the installer copied the system, in the words of its
# own live-installer, and made no base system from packages. A machine saved after the copy has no word of either in
# its log. What the copy brought and must not stay, or must not be the same on every computer, comes after.
system_checks() {
	if [[ $from != @(packages|late) ]]; then
		in_log 'the copy of the system' has 'Using squashfs support for /cdrom/live/filesystem\.squashfs'
		in_log 'no package run for the base system' lacks 'debootstrap:'
		# The hooks keep the installer from building it until the end, when all that goes in it is there. Each build
		# takes some ten seconds. An install the old way has one more, the kernel's own.
		in_log 'the initramfs built once' once 'update-initramfs: Generating'
	fi
	check "the image's apt setting" '[ ! -e /etc/apt/apt.conf.d/00tare-install ]' 'ls -l /etc/apt/apt.conf.d'
	# Where systemd cannot write the file as it starts, it makes an ID for that start alone and mounts it over the file.
	# shellcheck disable=SC2016 # the new system's own variable
	check "the computer's own ID" "grep -Eqx '[0-9a-f]{32}' /etc/machine-id && ! mountpoint -q /etc/machine-id" \
		'id=$(cat /etc/machine-id); ! mountpoint -q /etc/machine-id || id="$id, for this start alone"; echo "$id"'
	check "the computer's own name" "[ \"\$(hostname)\" = $host ]" hostname
	# The image is made without the key and the certificate that the package ssl-cert makes, ssl-cert-snakeoil.key and
	# ssl-cert-snakeoil.pem: a key that many computers have is no secret. Both have to be there, made anew.
	check "the computer's own certificate" \
		'[ ! -x /usr/sbin/make-ssl-cert ] || { [ -s /etc/ssl/private/ssl-cert-snakeoil.key ] && [ -s /etc/ssl/certs/ssl-cert-snakeoil.pem ]; }' \
		'ls -l /etc/ssl/private/ssl-cert-snakeoil.key /etc/ssl/certs/ssl-cert-snakeoil.pem'
	# debian-late.sh writes these two again, each with its key in a file, and tare-sources then gives them their name and
	# puts the key inside them. Where a key could not be had, the source is not written again: the one the image already
	# had stays as it was, brought up to date when the image was made, and one it did not have is not there, which is no
	# fault here.
	# shellcheck disable=SC2016 # the new system's own variables
	check "Tare's sources brought up to date" \
		'for file in /etc/apt/sources.list.d/vscode.sources /etc/apt/sources.list.d/claude-desktop.sources; do [ ! -e "$file" ] || grep -q "^X-Tare-Name:" "$file" || exit 1; done; [ ! -e /etc/apt/keyrings/packages.microsoft.asc ] && [ ! -e /etc/apt/keyrings/downloads.claude.ai.asc ]' \
		'grep -E "^(X-Tare-Name|Signed-By):" /etc/apt/sources.list.d/vscode.sources /etc/apt/sources.list.d/claude-desktop.sources; ls /etc/apt/keyrings/packages.microsoft.asc /etc/apt/keyrings/downloads.claude.ai.asc'
}
# With TARE_TEST_LANGUAGE: the locale, and the packages of the language: Debian's own, and Firefox's and LibreOffice's.
# Firefox's is named after the region or after the language, as Mozilla has it.
language_checks() {
	# shellcheck disable=SC2016 # dpkg-query's own fields
	local query='dpkg-query -W -f='\''${Package} ${Status}\n'\''' installed="grep -q ' install ok installed\$'"
	check 'the language' "grep -Eqx 'LANG=\"?pt_PT\.UTF-8\"?' /etc/default/locale" 'cat /etc/default/locale'
	check "the language's packages" \
		"$query task-portuguese | $installed && $query libreoffice-l10n-pt | $installed && $query firefox-l10n-pt-pt firefox-l10n-pt | $installed" \
		"$query task-portuguese libreoffice-l10n-pt firefox-l10n-pt-pt firefox-l10n-pt"
}

# The GRUB check, with Secure Boot. GRUB's folder in the EFI partition, and so its name in the firmware's boot
# menu, is Tare's, with Debian's gone: tare-release moved it during the install, and the system has started so
# once by now. It has to start so again, and once more after GRUB's package was set up again, as an update of it
# does. The loader is Debian's signed one, which has Debian's folder built in: this is what shows that it reads
# its menu from the folder it was started from.
# grub_start NAME WHEN: the restart, and what has to be true after it. NAME is the picture of its screen.
grub_start() {
	local folders
	restart_guest "$1"
	login_screen "$1"
	logged "$grub_state" || true
	secure_boot_on || not_secure "$1" "the new system restarted $2"
	efi_folders || true
	folders=$output
	[[ " $folders " == *' tare '* && " $folders " != *' debian '* ]] ||
		stop "$1" "the new system restarted $2 has not GRUB under Tare's name alone: the EFI partition's folders are ${folders:-none}."
	guest "$from_tare" ||
		stop "$1" "the new system restarted $2 did not start from GRUB under Tare's name as the firmware's first boot entry. See $grub_log."
	drawn
	keep "$1" || true
	say "restarted $2, after $(clock): at its login screen with Secure Boot on, started from Tare's entry; the EFI partition has ${folders// /, }" | kept
}
grub_check() {
	grub_start grub-moved "with GRUB under Tare's name"
	say "setting up GRUB's package again, as an update of it does..."
	logged 'dpkg-reconfigure -fnoninteractive grub-efi-amd64' 300 ||
		stop grub-again "setting up GRUB's package again failed with $?. See $grub_log."
	grub_start grub-again "after GRUB's package was set up again"
}

# shim's screen is blue all over, as nothing else on the way to the login screen is: the screen's point a quarter
# of the way in from its top left corner, which no text of that screen covers, is.
blue() {
	local header width height row red green rest
	shoot "$work/frame.ppm" || return 1
	header=$(head -n 3 "$work/frame.ppm" | wc -c)
	read -r _ width height _ < <(head -n 3 "$work/frame.ppm" | tr '\n' ' ')
	row=$((height / 4))
	read -r red green rest < <(od -An -tu1 -j $((header + (row * width + width / 4) * 3)) -N 3 "$work/frame.ppm")
	((red < 60 && green < 60 && rest > 100))
}
# press KEY...: each key, through QEMU's monitor, and then the screen as that key left it: another picture than
# before the key, and the same twice.
press() {
	local key before now last tries
	for key; do
		shoot "$work/frame.ppm" || return 1
		before=$(cksum <"$work/frame.ppm")
		tell "sendkey $key" || return 1
		last=''
		for ((tries = 0; tries < 50; tries++)); do
			sleep 0.2
			shoot "$work/frame.ppm" || return 1
			now=$(cksum <"$work/frame.ppm")
			[[ $now == "$before" || $now != "$last" ]] || break
			last=$now
		done
		((tries < 50)) || return 1
	done
}
# The new system's first start, where the installer asked the firmware to take the key of NVIDIA's driver: shim's
# screen comes before GRUB, and waits. On it, as the installer's text says: "Enroll MOK", the second line of its
# menu; "Continue", the second of the next; "Yes", the second of the next; the code, which the screen does not show
# as it is typed, and Enter; and "Reboot", the first line of the menu that is left. The machine then starts again.
enrol_key() {
	local digit
	until blue; do
		running || fail "$firmware: QEMU stopped as the new system started: $(tail -n 3 "$work/qemu.log")"
		((SECONDS - began < limit)) ||
			stop driver-key "shim's screen, which takes the key of NVIDIA's driver, did not come up in $limit seconds of the new system's first start."
		sleep 1
	done
	drawn
	keep driver-key || true
	press down ret down ret down ret ||
		stop driver-key "shim's screen did not go on after a key, on the way to where it asks for the code."
	for digit in "${key_code:0:1}" "${key_code:1:1}" "${key_code:2:1}" "${key_code:3:1}"; do
		tell "sendkey $digit" || true
		sleep 0.3
	done
	press ret || stop driver-key "shim's screen did not go on after the code was typed."
	tell 'sendkey ret' || true
	say "shim's screen took the code for the key of NVIDIA's driver, after $(clock): the machine starts again"
}

# With Secure Boot the system is restarted in the machine, which ends on a restart while it installs.
restarts=()
[[ $firmware != secureboot ]] || restarts=(-action reboot=reset)
say 'starting the new system from the disk...'
start -boot c -snapshot "${restarts[@]}"
began=$SECONDS limit=$(patient 300)
[[ -z $nvidia || $firmware != secureboot || -n $from ]] || enrol_key
until agent_up; do
	running || fail "$firmware: QEMU stopped as the new system started: $(tail -n 3 "$work/qemu.log")"
	((SECONDS - began < limit)) ||
		stop first-boot "the new system's guest agent did not answer in $limit seconds: it did not start, or not all the way."
done
login_screen first-boot
guest "id -u $user >/dev/null && hostname" && [[ $output == "$host" ]] ||
	stop first-boot "the new system is not the one the answers ask for: no user $user on $host (${output:-nothing})."
if [[ $firmware != bios ]]; then
	: >"$grub_log"
	logged "$grub_state" || true
fi
[[ $firmware != secureboot ]] || secure_boot_on || not_secure first-boot 'the new system'
guest ". /etc/os-release && echo \"\$PRETTY_NAME\"" || true
name=${output:-the new system}
# The setup's own log of the install, for the reader.
if guest 'cat /var/log/tare/system.log'; then
	printf '%s\n' "$output" >"$out/$firmware-setup.log"
fi
guest 'systemctl --failed --no-legend --plain | cut -d" " -f1' || true
failed_units=$(xargs <<<"$output")
drawn
keep first-boot || true
took=$((SECONDS - began))
# The lists that two installs are compared by, from an image with the system on it and from one without. No system is
# without packages: an empty list of them, or one whose command failed on the way, is refused before it is sorted.
# shellcheck disable=SC2016 # dpkg-query's own fields
keep_list packages 'listed=$(dpkg-query -W -f='\''${Package} ${Version}\n'\'') && [ -n "$listed" ] && printf "%s\n" "$listed" | sort'
# shellcheck disable=SC2016 # the new system's own variables
keep_list manual 'listed=$(apt-mark showmanual) && [ -n "$listed" ] && printf "%s\n" "$listed" | sort'
keep_list caps 'command -v getcap >/dev/null && getcap -r /usr 2>/dev/null | sort'
# It reads every file of every package. That it finds some changed is no failure of the command, nor is that it finds
# none.
# shellcheck disable=SC2016
keep_list verify 'listed=$(dpkg --verify) || [ $? -eq 1 ] || exit 2; [ -z "$listed" ] || printf "%s\n" "$listed" | sort' 300
# What no package brought, which the lists above do not have. Much of it is each computer's own: its name, its disk, its
# keys and its accounts. By the files' names, so that two lists can be laid side by side.
# shellcheck disable=SC2016
keep_list etc 'listed=$(find /etc \( -type l -printf "%l  %p\n" \) -o \( -type f -exec sha256sum {} + \)) && [ -n "$listed" ] && printf "%s\n" "$listed" | sort -k 2'
installed_checks
if [[ -z $partitioned && $from != @(packages|late) ]]; then
	wrong+=("the time the install took (found: the end of debian-hooks.sh's step network was not seen in $log)")
fi
[[ -z $partitioned ]] ||
	printf '\ninstall-test: %d seconds from the end of partitioning to the restart\n' $((restarted - partitioned)) >>"$checks_log"
if ((${#wrong[@]})); then
	list=$(printf '%s; ' "${wrong[@]}")
	echo >>"$checks_log"
	fail "$firmware: the system it installed is not Tare's all through. Not as it should be: ${list%; }. Its screen is $out/$firmware-first-boot.ppm."
fi
all="its name, its look, its packages, the setup's last step and the desktop's settings"
[[ $firmware == bios ]] || all+=", and GRUB under Tare's name"
echo >>"$checks_log"
say "the system it installed is Tare's all through: $all" | kept
[[ $firmware != secureboot ]] || grub_check
tell quit || true
ended
[[ -z $failed_units ]] || fail "$firmware: $name starts to its login screen, with units that failed: $failed_units."
say "$name starts to its login screen after $took seconds, with no unit that failed" | kept
printf 'install-test: %s installs Tare with %s in %s; the disk is %s\n' "$iso" "$firmware" "$(clock)" "$disk" | kept
