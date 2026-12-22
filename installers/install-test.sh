#!/usr/bin/env bash
# Tare: install Tare from the installer image in a virtual machine, with nobody at it, and then start
# the system it installed. The machine starts the image's own kernel and graphical installer, with a few files
# added to the installer for the test alone: answers to what the installer still asks (the language, the
# keyboard, the user and the disk), the installer's log on the machine's serial port, and each step of
# debian-hooks.sh named there as it starts and ends. Nothing waits on the clock: the test follows that log, and
# ends when the installer restarts the machine. It then starts the new system from the disk and asks it, through
# QEMU's guest agent, whether it came up to its login screen.
#
# Usage: installers/install-test.sh ISO OUT_DIR [bios|uefi|secureboot]
#   ISO      the image, from build-debian-iso.sh
#   OUT_DIR  where its files go: the disk (disk.qcow2, or disk.raw without qemu-img), the installer's log
#            (FIRMWARE-install.log), the setup's own log from the new system (FIRMWARE-setup.log) and the
#            pictures of the last screens (FIRMWARE-install.ppm when the install fails, FIRMWARE-first-boot.ppm
#            of the new system, each as .png where pnmtopng is installed)
# With no firmware named it is a BIOS, the quickest of the three. The machine has no network card unless
# TARE_TEST_NIC=1 gives it one, with QEMU's own network behind it: the image installs without one. The
# disk is written without waiting for it to reach the real one (cache=unsafe): it is the test's own.
#
# secureboot is UEFI with Secure Boot on: OVMF's firmware that has it, with Microsoft's keys. The new system
# has to say that Secure Boot is on, and then GRUB is tried under Tare's name: in the folder tare of the EFI
# partition, with Debian's gone. The system is restarted so, GRUB's package is set up again, as an update of it
# does, and the system is restarted once more. Both times it has to reach its login screen with Secure Boot on.
# Until a package of Tare's moves GRUB (/usr/libexec/tare/grub-name), the test moves it by hand. What it ran
# there and what that said is in secureboot-grub.log, and the screens after the two restarts are
# secureboot-grub-moved.ppm and secureboot-grub-again.ppm.
#
# TARE_TEST_FILES=tree  takes debian-preseed.cfg, debian-hooks.sh, debian-late.sh and install.sh from beside this
#   script, and tare-boot.png from logos, in place of the image's: a change to any of them is tried without building the
#   image again.
# TARE_TEST_SAVE=STEP   stops the install just before that step of debian-hooks.sh (connect, network,
#   packages or late), saves the machine as it is then, under the step's name, and ends.
# TARE_TEST_FROM=STEP   starts from the machine saved before that step, in seconds, and goes on to the
#   end, or to the step TARE_TEST_SAVE names. With TARE_TEST_FILES=tree the scripts are this
#   tree's as they are now; the answers are the ones the machine was saved with, since the installer has read them.
# Both need qemu-img (the qemu-utils package), for a disk that keeps the machine's state, and the same ISO,
# OUT_DIR and firmware as the run that saved.
# TARE_BOOT_PATIENCE is how long it waits, in percent of the usual, as for boot-test.sh: 100 with
# /dev/kvm (40 minutes for the install, 5 with nothing new in the log or on the screen, 5 for the new system),
# 600 without.
# Needs qemu-system-x86_64, xorriso, cpio, gzip and jq, and for UEFI OVMF's firmware, as boot-test.sh does
# (TARE_OVMF_CODE and TARE_OVMF_VARS name its two files when they are elsewhere: for secureboot, the two with
# Secure Boot).
set -euo pipefail

readonly steps='connect network packages late'
# The test's user, with its name as its password, and the computer's name.
readonly user=tare host=tare-test

fail() {
	printf 'install-test: %s\n' "$1" >&2
	exit 1
}

(($# == 2 || $# == 3)) || fail "usage: $0 ISO OUT_DIR [bios|uefi|secureboot]"
iso=$1 out=$2 firmware=${3:-bios}
[[ $firmware == @(bios|uefi|secureboot) ]] || fail "No firmware named $firmware: uefi, secureboot or bios."
[[ -s $iso ]] || fail "$iso is missing or empty."
for command in qemu-system-x86_64 xorriso cpio gzip jq; do
	command -v "$command" >/dev/null || fail "$command is required."
done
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
# Nothing of an earlier run with this firmware is left to be taken for this one's.
rm -f "$log" "$out/$firmware-setup.log" "$out/$firmware-install".{ppm,png} "$out/$firmware-first-boot".{ppm,png} \
	"$out/$firmware-grub.log" "$out/$firmware-grub-moved".{ppm,png} "$out/$firmware-grub-again".{ppm,png}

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
	local listing startup added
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
		added+=(tare/debian-late.sh tare/install.sh tare/tare-boot.png)
	fi
	answers <"$work/image/preseed.cfg" >"$work/add/preseed.cfg"
	cp "$work/image/tare/debian-hooks.sh" "$work/add/install-test/debian-hooks.sh"
	steps_script >"$work/add/tare/debian-hooks.sh"
	echo "$save" >"$work/add/install-test/pause"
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

# This tree's scripts, into the folder given: debian-late.sh, install.sh and the mark.
tree_files() {
	cp "$here/debian-late.sh" "$here/install.sh" "$here/../logos/tare-boot.png" "$1/"
}

# The answers: the image's or the tree's own, and after them the test's, to all that the installer still asks.
# A machine with no network card gets the answer of "Go on without a network": the installer's network step
# then asks for the computer's name alone, and does not stop to say that it found no card.
answers() {
	cat
	[[ -n ${TARE_TEST_NIC:-} ]] || printf '%s\n' '' 'd-i netcfg/enable boolean false'
	printf '%s\n' '' '### install-test.sh: what the installer still asks, answered for a test with nobody at it' \
		'd-i debian-installer/language string en' 'd-i debian-installer/country string PT' \
		'd-i debian-installer/locale string en_US.UTF-8' 'd-i keyboard-configuration/xkb-keymap select pt' \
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
		'd-i partman/confirm_nooverwrite boolean true'
}

# What stands in the installer where debian-hooks.sh was, for its own shell (BusyBox): it names each step on
# the serial port as it starts and as it ends, with the step's exit code, and runs the real one, which is
# beside it. Before the step named in /install-test/pause it waits for the test's disc of files, in the
# machine's second drive, which the test puts in once it has saved the machine, or started it from a saved one:
# the disc has the scripts to go on with, where they are the tree's, and the next step to wait before, if any.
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
			for file in debian-late.sh install.sh tare-boot.png; do
				[ ! -s "/install-test/disc/$file" ] || cp "/install-test/disc/$file" /tare/
			done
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
say "$step"
code=0
sh /install-test/debian-hooks.sh "$@" || code=$?
say "$step ended $code"
exit "$code"
EOF
}

# The disc of files for a machine that waits before a step: the step to wait before next, if any, and the
# tree's scripts where the test uses those.
files_disc() {
	mkdir -p "$work/disc"
	echo "$save" >"$work/disc/install-test"
	if [[ $files == tree ]]; then
		cp "$here/debian-hooks.sh" "$work/disc/"
		tree_files "$work/disc"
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
# tell COMMAND: the command, to QEMU's monitor.
tell() {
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
# Secure Boot was asked for, and what the firmware started says that it is off: the firmware is not one that
# has it. Such a firmware does not keep its settings in this machine either, and would start the image again.
no_secure_boot() {
	stop "$1" "Secure Boot is off in $2: $ovmf_code and $ovmf_vars are not OVMF's firmware with Secure Boot and its settings with Microsoft's keys."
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
# come through shim, which is what knows Debian's key, so the firmware is told to start it as it is. The new
# system starts from its disk, where nothing of the kind is said: shim, GRUB and the kernel are each checked.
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
# The machine has ended, by itself or as asked.
ended() {
	wait "$qemu_pid" 2>/dev/null || true
	exec {monitor}>&-
	qemu_pid=
}

if [[ -n $from ]]; then
	[[ -s $state && $(<"$state") == "$firmware $iso" && -s $out/vmlinuz && -s $out/initrd.gz && -s $disk ]] ||
		fail "$out has no machine saved from $iso with $firmware: run with TARE_TEST_SAVE=$from first."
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
	echo "$firmware $iso" >"$state"
	say "installing with $accel, the $files's answers and scripts and the test's own answers..."
	start "${installer[@]}" -serial "file:$log"
fi

# The install, followed in the installer's log: each stage of the installer and each step of debian-hooks.sh is
# said as it starts. A step that fails ends the test, and so does an installer with nothing new in its log or on
# its screen for too long: it has asked something the answers do not have, or it has stopped.
limit=$(patient 2400) quiet=$(patient 300)
began=$SECONDS changed=$SECONDS lines=0 size=0 picture='' turn=0 done_late='' saved=''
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
		"install-test: "*" ended "*)
			read -r _ step _ code <<<"$line"
			[[ $step != late || $code != 0 ]] || done_late=1
			[[ $code == 0 || $step == connect ]] ||
				stop install "debian-hooks.sh $step failed with $code after $(clock): see $log."
			;;
		"install-test: "*) say "debian-hooks.sh ${line#install-test: }, after $(clock)" ;;
		*'secureboot: Secure boot disabled'*) [[ $firmware != secureboot ]] || no_secure_boot install 'the installer' ;;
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
if [[ -n $saved ]]; then
	qemu-img snapshot -l "$disk" | awk -v name="$save" '$2 == name {found = 1} END {exit !found}' ||
		fail "$firmware: QEMU did not save the machine: $(tail -n 3 "$work/qemu.log")"
	say "the machine as it was before $save is saved in $out: TARE_TEST_FROM=$save goes on from there"
	exit 0
fi
[[ -n $done_late ]] ||
	fail "$firmware: the machine ended after $(clock) before the install did: $(tail -n 3 "$work/qemu.log") Its log is $log."
say "installed, after $(clock)"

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
# The firmware's own word, in the new system: the last byte of its SecureBoot variable is 1.
secure_boot_on() {
	guest "od -An -tu1 /sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c | grep -q ' 1\$'"
}
# The folders of the EFI partition, which are the boot loaders it has, in output: sorted, on one line.
efi_folders() {
	guest 'ls /boot/efi/EFI | LC_ALL=C sort | xargs'
}

# The GRUB check, with Secure Boot. GRUB's folder in the EFI partition, and so its name in the firmware's boot
# menu, has to be Tare's, with Debian's gone, and the system has to start so: once as moved, and once more after
# GRUB's package was set up again, as an update of it does. The loader is Debian's signed one, which has Debian's
# folder built in: this is what shows that it reads its menu from the folder it was started from.
# logged COMMAND [SECONDS]: the command in the new system, with what it said and how it ended in the check's log.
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
# What tare-release does when it is first installed, by hand: GRUB installed again under Tare's name, and only
# once its folder has the loader and its menu file, Debian's entry in the firmware and Debian's folder taken away.
# shellcheck disable=SC2016 # the new system's own variables
readonly move=("echo 'GRUB_DISTRIBUTOR=Tare' >/etc/default/grub.d/tare-release.cfg"
	'dpkg-reconfigure -fnoninteractive grub-efi-amd64 && update-grub'
	'test -s /boot/efi/EFI/tare/shimx64.efi && test -s /boot/efi/EFI/tare/grubx64.efi && test -s /boot/efi/EFI/tare/grub.cfg'
	'for entry in $(efibootmgr | sed -n '\''s/^Boot\([0-9A-F]*\)[* ] debian.*/\1/p'\''); do efibootmgr -q -b "$entry" -B; done'
	'rm -rf /boot/efi/EFI/debian')
# grub_start NAME WHEN: the restart, and what has to be true after it. NAME is the picture of its screen.
grub_start() {
	local folders
	restart_guest "$1"
	login_screen "$1"
	logged "$grub_state" || true
	secure_boot_on || stop "$1" "Secure Boot is off in the new system restarted $2."
	efi_folders || true
	folders=$output
	[[ " $folders " == *' tare '* && " $folders " != *' debian '* ]] ||
		stop "$1" "the new system restarted $2 has not GRUB under Tare's name alone: the EFI partition's folders are ${folders:-none}."
	drawn
	keep "$1" || true
	say "restarted $2, after $(clock): at its login screen with Secure Boot on; the EFI partition has ${folders// /, }"
}
grub_check() {
	local line code=0
	: >"$grub_log"
	logged "$grub_state" || true
	guest 'test -e /usr/libexec/tare/grub-name' || code=$?
	((code < 2)) || stop grub-moved "the new system did not say whether a package of Tare's moves GRUB."
	if ((code == 1)); then
		say "moving GRUB to Tare's name by hand, as no package of Tare's has..."
		for line in "${move[@]}"; do
			logged "$line" 300 ||
				stop grub-moved "moving GRUB to Tare's name failed with $? at: $line. See $grub_log."
		done
	fi
	grub_start grub-moved "with GRUB under Tare's name"
	say "setting up GRUB's package again, as an update of it does..."
	logged 'dpkg-reconfigure -fnoninteractive grub-efi-amd64' 300 ||
		stop grub-again "setting up GRUB's package again failed with $?. See $grub_log."
	grub_start grub-again "after GRUB's package was set up again"
}

# With Secure Boot the system is restarted in the machine, which ends on a restart while it installs.
restarts=()
[[ $firmware != secureboot ]] || restarts=(-action reboot=reset)
say 'starting the new system from the disk...'
start -boot c -snapshot "${restarts[@]}"
began=$SECONDS limit=$(patient 300)
until agent_up; do
	running || fail "$firmware: QEMU stopped as the new system started: $(tail -n 3 "$work/qemu.log")"
	((SECONDS - began < limit)) ||
		stop first-boot "the new system's guest agent did not answer in $limit seconds: it did not start, or not all the way."
done
login_screen first-boot
guest "id -u $user >/dev/null && hostname" && [[ $output == "$host" ]] ||
	stop first-boot "the new system is not the one the answers ask for: no user $user on $host (${output:-nothing})."
[[ $firmware != secureboot ]] || secure_boot_on || no_secure_boot first-boot 'the new system'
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
[[ $firmware != secureboot ]] || grub_check
tell quit || true
ended
[[ -z $failed_units ]] || fail "$firmware: $name starts to its login screen, with units that failed: $failed_units."
say "$name starts to its login screen after $took seconds, with no unit that failed"
printf 'install-test: %s installs Tare with %s in %s; the disk is %s\n' "$iso" "$firmware" "$(clock)" "$disk"
