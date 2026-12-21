#!/usr/bin/env bash
# Linux Toolbox: start the installer image in a virtual machine and look at what it shows, with UEFI and with a
# BIOS: the boot menu, and then, after Enter on its first entry (Install Tare), the installer's first screen. Each
# is saved as a picture and checked for what the image changes of Debian's: the resolution, Tare's brass (the
# chosen entry of the menu, the mark in the installer's banner and the chosen line of its list) and the dark
# ground. It does not install anything: the machine has no disk and no network.
#
# Usage: installers/boot-test.sh ISO OUT_DIR [uefi|bios]...
#   ISO      the image, from build-debian-iso.sh
#   OUT_DIR  where the pictures go: uefi-menu.ppm, uefi-installer.ppm, bios-menu.ppm, bios-installer.ppm, and
#            each as .png where pnmtopng is installed
# With no firmware named, both are tried. Needs qemu-system-x86_64 and, for UEFI, OVMF's firmware (the ovmf
# package; LINUX_TOOLBOX_OVMF_CODE and LINUX_TOOLBOX_OVMF_VARS name its two files when they are elsewhere). With
# /dev/kvm it takes about a minute for each firmware; without, QEMU emulates the processor and it takes several.
# LINUX_TOOLBOX_BOOT_PATIENCE is how long it waits for each screen, in percent of the usual: 100 with /dev/kvm
# (two minutes for the menu, five for the installer), 600 without.
set -euo pipefail

fail() {
	printf 'boot-test: %s\n' "$1" >&2
	exit 1
}

(($# >= 2)) || fail "usage: $0 ISO OUT_DIR [uefi|bios]..."
iso=$1 out=$2
shift 2
(($#)) || set -- uefi bios
[[ -s $iso ]] || fail "$iso is missing or empty."
command -v qemu-system-x86_64 >/dev/null || fail 'qemu-system-x86_64 is required.'
mkdir -p "$out"
work=$(mktemp -d)
qemu_pid=
cleanup() {
	[[ -z $qemu_pid ]] || kill "$qemu_pid" 2>/dev/null || true
	rm -rf -- "$work"
}
trap cleanup EXIT

# With the processor's own virtualisation where this user may use it, and else emulated, six times as patient.
accel=tcg patience=600
if [[ -w /dev/kvm ]]; then
	accel=kvm patience=100
fi
patience=${LINUX_TOOLBOX_BOOT_PATIENCE:-$patience}
[[ $patience =~ ^[1-9][0-9]*$ ]] || fail 'LINUX_TOOLBOX_BOOT_PATIENCE is a percentage: a whole number from 1.'

# OVMF's firmware, as Debian and Ubuntu name its files, and as Fedora does.
ovmf_code=${LINUX_TOOLBOX_OVMF_CODE:-} ovmf_vars=${LINUX_TOOLBOX_OVMF_VARS:-}
find_ovmf() {
	local folder pair
	[[ -z $ovmf_code ]] || return 0
	for folder in /usr/share/OVMF /usr/share/edk2/ovmf /usr/share/ovmf; do
		for pair in OVMF_CODE_4M.fd:OVMF_VARS_4M.fd OVMF_CODE.fd:OVMF_VARS.fd; do
			if [[ -s $folder/${pair%:*} && -s $folder/${pair#*:} ]]; then
				ovmf_code=$folder/${pair%:*} ovmf_vars=$folder/${pair#*:}
				return 0
			fi
		done
	done
	fail "OVMF's firmware is required for UEFI (the ovmf package)."
}

# What a picture shows, from one pixel in five or so: its width and height, and how many of 100,000 pixels are Tare's
# brass (#e5a50a, give or take what a screen of 65,536 colours makes of it), dark, and light, and how many are
# brass in the strip at its top, a fortieth and a half of its height, where the installer has the mark of its
# banner and the menu has nothing. QEMU writes a PPM: three lines of text, then three bytes a pixel. A picture
# that is not whole gives nothing. od gives 16 bytes a line, and not the 12 of four pixels: the od of the Rust
# coreutils (Ubuntu's, from 25.10) breaks a line short every 8,192 bytes at a width that does not divide them.
# Three lines are 16 pixels, and each line has one whole pixel to take: its first on the first line, and the one
# that starts at its third byte and at its second on the next two.
header=0 width=0 height=0
whole() {
	[[ -s $1 ]] || return 1
	header=$(head -n 3 "$1" | wc -c)
	read -r _ width height _ < <(head -n 3 "$1" | tr '\n' ' ')
	[[ $width =~ ^[0-9]+$ && $height =~ ^[0-9]+$ ]] && (($(stat -c %s "$1") == header + width * height * 3))
}
look() {
	whole "$1" || return 1
	od -An -v -tu1 -w16 -j "$header" "$1" | LC_ALL=C awk -v width="$width" -v height="$height" '
		NF >= 5 {
			at = (NR % 3 == 1) ? 1 : (NR % 3 == 2) ? 3 : 2
			red = $at; green = $(at + 1); blue = $(at + 2)
			if (red > 205 && green > 140 && green < 190 && blue < 45) {
				brass++
				if ((NR - 1) * 640 < width * height * 9) mark++
			}
			if (red < 64 && green < 64 && blue < 64) dark++
			else if (red > 200 && green > 200 && blue > 200) light++
		}
		END {
			if (NR) printf "%d %d %d %d %d %d\n", width, height, 100000 * brass / NR, 100000 * dark / NR,
				100000 * light / NR, 100000 * mark / NR
		}'
}

# The machine's screen, as a picture, asked of QEMU's monitor.
shoot() {
	rm -f "$1"
	printf 'screendump %s\n' "$1" >&"$monitor"
	for _ in {1..50}; do
		sleep 0.2
		! whole "$1" || break
	done
}

# wait_for NAME SECONDS CHECK: a picture every few seconds until CHECK says yes of what it shows (look, in
# width, height, brass, dark, light and mark), then one more, a moment later, for the screen to be drawn whole, which
# must say yes too. That one is the picture kept.
wait_for() {
	local name=$1 seconds=$((($2 * patience + 99) / 100)) check=$3 start=$SECONDS seen='' width height brass dark light mark
	while ((SECONDS - start < seconds)); do
		kill -0 "$qemu_pid" 2>/dev/null || fail "$firmware: QEMU stopped: $(tail -n 3 "$work/qemu.log")"
		shoot "$work/frame.ppm"
		if seen=$(look "$work/frame.ppm") && read -r width height brass dark light mark <<<"$seen" && "$check"; then
			sleep 3
			shoot "$out/$firmware-$name.ppm"
			if seen=$(look "$out/$firmware-$name.ppm") && read -r width height brass dark light mark <<<"$seen" && "$check"; then
				printf 'boot-test: %s: the %s is %sx%s, with %s.%s%% brass and %s%% dark\n' "$firmware" "$name" "$width" \
					"$height" "$((brass / 1000))" "$(((brass % 1000) / 100))" "$((dark / 1000))"
				return 0
			fi
		fi
		sleep 2
	done
	[[ ! -s $work/frame.ppm ]] || cp "$work/frame.ppm" "$out/$firmware-$name.ppm"
	fail "$firmware: no $name after $seconds seconds; the screen then, if any (${seen:-nothing}: width, height, and brass, dark, light and the banner's brass of 100,000), is $out/$firmware-$name.ppm."
}

# The menu: at least as wide as the image asks for, mostly Tare's dark ground, with the chosen entry in brass
# (Debian's is blue) and the entries' light text.
is_menu() {
	((width >= menu_width && dark > 50000 && brass > 300 && light > 50))
}
# The installer: at least as wide as the image asks for, on the dark ground (Debian's is light), with the brass
# of the banner's mark at its top, which the menu does not have, and light text. That mark is what tells the two
# apart: with a fast machine the installer is there seconds after the menu, with nothing to see in between.
is_installer() {
	((width >= installer_width && dark > 50000 && mark > 5 && light > 300))
}

for firmware; do
	# The screen says it is a full-HD one, so that the firmware has that resolution to give.
	machine=(qemu-system-x86_64 -machine "q35,accel=$accel" -cpu max -m 2048 -smp 2 -display none -vga none
		-device 'VGA,edid=on,xres=1920,yres=1080' -nic none -no-reboot -cdrom "$iso" -boot d -monitor stdio)
	case $firmware in
	# Full HD in the menu, which the installer keeps.
	uefi)
		find_ovmf
		cp "$ovmf_vars" "$work/vars.fd"
		machine+=(-drive "if=pflash,format=raw,readonly=on,file=$ovmf_code" -drive "if=pflash,format=raw,file=$work/vars.fd")
		menu_width=1920 installer_width=1920
		;;
	# The BIOS menu is 640 by 480 by its nature; the installer gets 1024 by 768.
	bios) menu_width=640 installer_width=1024 ;;
	*) fail "No firmware named $firmware: uefi or bios." ;;
	esac
	printf 'boot-test: %s: starting the image with %s...\n' "$firmware" "$accel"
	# QEMU's monitor is its input. The shell forgets a co-process's own names once it ends: these two stay.
	coproc VM { exec "${machine[@]}" >"$work/qemu.log" 2>&1; }
	qemu_pid=$VM_PID
	exec {monitor}>&"${VM[1]}"
	wait_for menu 120 is_menu
	printf 'sendkey ret\n' >&"$monitor"
	wait_for installer 300 is_installer
	printf 'quit\n' >&"$monitor"
	wait "$qemu_pid" 2>/dev/null || true
	exec {monitor}>&-
	qemu_pid=
	if command -v pnmtopng >/dev/null; then
		for name in menu installer; do
			pnmtopng "$out/$firmware-$name.ppm" >"$out/$firmware-$name.png" 2>/dev/null || rm -f "$out/$firmware-$name.png"
		done
	fi
done
printf 'boot-test: %s shows Tare'"'"'s menu and installer with %s\n' "$iso" "$*"
