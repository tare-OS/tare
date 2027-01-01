#!/usr/bin/env bash
# Tare: build the whole system as one file, a squashfs, for the installer to copy to the disk in place of installing
# each package. The system is made the way the installer makes it: the base, the same runs of apt in the same order,
# from the installer image's own package pool and nothing else, and then debian-late.sh, and so install.sh, as at the
# end of an install without a network. What depends on the computer is not in it (computer_packages, below): the
# installer adds that from the pool.
#
# Usage: installers/build-system-image.sh DISC CODENAME OUTPUT
#   DISC      the image's folder, as build-debian-iso.sh puts it together: pool, dists/CODENAME and tare
#   CODENAME  the Debian release the pool has, as its folder in DISC/dists is named
#   OUTPUT    the file to write; beside it goes OUTPUT.packages, with a "name version" line for each package in it
#
# Nothing here runs as root: mmdebstrap makes the root folder in a user namespace, where another range of user IDs
# (/etc/subuid) stands for root and the system's users. The root folder takes several GiB. It goes to TMPDIR, or to
# /var/tmp without one, and not to /tmp, which Debian keeps in memory. A TMPDIR must be open to every user, as /tmp is.
# Needs mmdebstrap (with its mmtarfilter), tar2sqfs (squashfs-tools-ng) and newuidmap (uidmap).
set -euo pipefail
# The caller's settings are not the image's: build-debian-iso.sh has apt read a file of its own.
unset APT_CONFIG "${!TARE_@}"
umask 022

# The packages, in the installer's order. It installs with recommends, all but the report.
readonly base_packages=(locales busybox zstd initramfs-tools linux-image-amd64 pciutils dosfstools keyboard-configuration
	console-setup laptop-detect tasksel)
readonly report_packages=(installation-report)
# The processors' microcode has the priority standard too, and depends on the computer.
readonly desktop_packages=(task-desktop task-gnome-desktop task-english
	'?and(?priority(standard),?not(?name(-microcode$)))')
# Of GRUB, only what both kinds of firmware take. The installer's GRUB step installs the computer's kind from the pool,
# and before that purges the other kind's packages: where they are there it fails, as shim-signed needs one of them and
# grub-efi-amd64-signed is protected, and the install stops.
readonly boot_packages=(grub-common grub2-common os-prober eject)
# What the installer installs for the computer it finds. None of them may come into the image with another package.
readonly computer_packages=(grub-efi-amd64 grub-efi-amd64-bin grub-efi-amd64-signed grub-efi-amd64-unsigned grub-pc grub-pc-bin
	shim-signed efibootmgr mokutil intel-microcode amd64-microcode lvm2 cryptsetup cryptsetup-initramfs
	mdadm btrfs-progs xfsprogs qemu-guest-agent spice-vdagent open-vm-tools open-vm-tools-desktop)

fail() {
	printf 'build-system-image: %s\n' "$1" >&2
	exit 1
}
stage() {
	printf 'build-system-image: %s...\n' "$1" >&2
}

(($# == 3)) || fail "usage: $0 DISC CODENAME OUTPUT"
disc=$1 codename=$2 output=$3
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
for command in mmdebstrap mmtarfilter tar2sqfs newuidmap; do
	command -v "$command" >/dev/null || fail "$command is required."
done
# Whatever goes wrong from here on, no file is left that could be taken for the image, also not an earlier build's.
rm -f -- "$output" "$output.packages"
[[ -d $disc/pool ]] || fail "$disc has no package pool."
[[ $codename =~ ^[a-z]+$ && -s $disc/dists/$codename/Release ]] || fail "$disc has no package index for $codename."

export TMPDIR=${TMPDIR:-/var/tmp}
work=$(mktemp -d)
done=
clean_up() {
	rm -rf -- "${work:?}"
	[[ -n $done ]] || rm -f -- "$output" "$output.packages"
}
trap clean_up EXIT
# The namespace's root is another user, to whom a folder of mktemp's is closed: DISC, in the work folder of the image's
# build, and this one. This one is opened, and has the disc's files once more, as hard links where it can.
chmod 755 "$work"
mkdir "$work/disc" "$work/scripts"
if ! cp -al -- "$disc/." "$work/disc" 2>/dev/null; then
	rm -rf -- "$work/disc"
	mkdir "$work/disc"
	cp -a -- "$disc/." "$work/disc" || fail "Unable to copy $disc."
fi
cp -- "$here/debian-late.sh" "$here/install.sh" "$work/scripts/"
# A hard link has the mode of the disc's own file, which goes on the installer image and stays as it is: a file that is
# closed to others is copied, and the copy opened.
find "$work/disc" -type f ! -perm -o=r -exec bash -c 'set -e
	for file; do
		cp -- "$file" "$file.open"
		chmod a+r "$file.open"
		mv -f -- "$file.open" "$file"
	done' bash {} + || fail "Unable to copy the files of $disc that are closed to others."
find "$work/disc" -type d -exec chmod a+rx {} +
chmod -R a+rX "$work/scripts"

# ---------- In the root folder ----------
# mmdebstrap runs these as root of the namespace, with the root folder as their argument. Each hook is a script of its
# own, written below from the functions here.

# As the hooks start: the messages go to where the build's go, since the output is the image, and the programs of the
# new system get settings of their own. A user's PATH has no sbin, where chroot is. mmdebstrap marks every question
# of debconf as seen, which the installer does not.
prepare() {
	root=$1
	exec >&2 </dev/null
	export PATH=$PATH:/usr/local/sbin:/usr/sbin:/sbin:/usr/bin:/bin HOME=/root LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive
	umask 022
	unset LANGUAGE TMPDIR DEBCONF_NONINTERACTIVE_SEEN
}

# show_installing [LOG]: a progress bar from apt's status lines (pmstatus:PACKAGE:PERCENT:TEXT), with what apt does beside it,
# cut to the width of the terminal: a line that wraps could not be drawn over. With the LOG of install.sh, the name of
# its newest step is there instead while apt installs nothing, which the file /tmp/installing tells (set_up).
show_installing() {
	local line bar shown='' columns='' width=40
	read -r _ columns < <(stty size <&2 2>/dev/null) || true
	((columns > 0)) || columns=80
	((columns >= 100)) || width=20
	while true; do
		if IFS= read -r -t 0.5 line; then
			[[ $line =~ ^pmstatus:[^:]*:([0-9]+)[.0-9]*:(.*)$ ]] || continue
			printf -v bar '%*s' "$((BASH_REMATCH[1] * width / 100))" ''
			printf -v line '         Installing: %3d%% [%-*s] %s' "${BASH_REMATCH[1]}" "$width" "${bar// /=}" "${BASH_REMATCH[2]}"
		else
			# More than 128 is half a second without a line, and anything else the end.
			(($? > 128)) || break
			[[ -n ${1-} && ! -e $root/tmp/installing ]] || continue
			line=$(sed -n 's/^ \[ INFO \] \([0-9]*\/[0-9]* .*\)$/         Setting up: \1/p' "$1" 2>/dev/null | tail -n 1) || true
		fi
		[[ $line != "$shown" ]] || continue
		shown=$line
		printf '\r\033[K%s\r' "${line:0:columns-1}" >&2
	done
	printf '\r\033[K' >&2
}

# apt_get ARGUMENT...: apt in the new system. It says a great deal, of which the end is shown when it fails. On a
# terminal it also says how far it is, for the progress bar. A log gets nothing.
apt_get() {
	if [[ -t 2 ]]; then
		chroot "$root" apt-get -q -y -o APT::Status-Fd=3 "$@" 3>&1 >"$root/tmp/apt.log" 2>&1 | show_installing && return 0
	else
		chroot "$root" apt-get -q -y "$@" >"$root/tmp/apt.log" 2>&1 && return 0
	fi
	tail -n 20 "$root/tmp/apt.log" >&2
	return 1
}
install_packages() {
	apt_get install "$@" || fail "apt could not install ${*:1:4}...: its last lines are above."
}

# Everything that is installed, and the setup.
set_up() {
	local gnome found code=0
	local -a list late
	# A package's script may write the computer's name down, as ssl-cert's does. It is not to be this one's: the
	# namespace has a name of its own.
	hostname localhost || fail 'The new system could not be given a neutral host name.'
	echo localhost >"$root/etc/hostname"
	# mmdebstrap has apt leave out what a package recommends, in here too. The installer does not. mmdebstrap takes
	# the file away at its end.
	: >"$root/etc/apt/apt.conf.d/00mmdebstrap"
	mkdir -p "$root/media/cdrom"
	mount --bind "$work/disc" "$root/media/cdrom" || fail 'The disc could not be shown to the new system.'
	# On a failure mmdebstrap empties the root folder, and the disc must not be in it then.
	trap 'umount "$root/media/cdrom"' EXIT
	echo "deb [trusted=yes] file:///media/cdrom $codename main" >"$root/etc/apt/sources.list"
	apt_get update || fail "apt could not read the disc's package index: its last lines are above."

	stage 'Installing the base system and the kernel'
	install_packages "${base_packages[@]}"
	install_packages --no-install-recommends "${report_packages[@]}"

	# As debian-hooks.sh packages does. The installer goes on without the list and removes the apps at its end; an
	# image is not built that way.
	stage "Installing GNOME without the apps Tare leaves out"
	cp "$work/scripts/debian-late.sh" "$root/tmp/debian-late.sh"
	gnome=$(chroot "$root" sh /tmp/debian-late.sh packages) && [[ -n $gnome ]] ||
		fail "GNOME's packages without the apps Tare leaves out could not be worked out."
	read -ra list <<<"$gnome"
	install_packages "${desktop_packages[@]}"
	install_packages "${list[@]}"
	install_packages "${boot_packages[@]}"

	# As debian-hooks.sh late does for an install from the disc.
	stage 'Setting up the desktop'
	cp "$work/scripts/install.sh" "$root/tmp/tare-install.sh"
	cp -R "$work/disc/tare/packages" "$root/tmp/tare-packages"
	cp -R "$work/disc/tare/downloads" "$root/tmp/tare-downloads"
	cp "$work"/disc/tare/apt/lists/* "$root/var/lib/apt/lists/"
	cp "$work"/disc/tare/apt/archives/*.deb "$root/var/cache/apt/archives/"
	printf '%s\n' 'Package: *' 'Pin: release l=tare-disc' 'Pin-Priority: 990' >"$root/etc/apt/preferences.d/tare-disc.pref"
	# Without a network, whatever the building computer has: the setup then takes from the disc what it takes there.
	# It leaves apt's lists as they are (TARE_NO_UPDATE): an update would reach no source, and the lists of the disc, of
	# Mozilla and of GitHub are there.
	late=(unshare --net chroot "$root" env DEBIAN_FRONTEND=noninteractive TARE_NO_UPDATE=1)
	if [[ -t 2 ]]; then
		# For the progress bar, every apt in there says how far it is, and has a file there while it installs.
		printf '%s\n' 'APT::Status-Fd "3";' 'DPkg::Pre-Invoke { "touch /tmp/installing"; };' \
			'DPkg::Post-Invoke { "rm -f /tmp/installing"; };' >"$root/tmp/tare-apt.conf"
		"${late[@]}" APT_CONFIG=/tmp/tare-apt.conf sh /tmp/debian-late.sh 3>&1 >"$root/tmp/late.log" 2>&1 |
			show_installing "$root/var/log/tare/system.log" || code=$?
	else
		"${late[@]}" sh /tmp/debian-late.sh >"$root/tmp/late.log" 2>&1 || code=$?
	fi
	if ((code)); then
		tail -n 5 "$root/tmp/late.log" >&2
		tail -n 20 "$root/var/log/tare/system.log" >&2 || true
		fail 'The setup of the desktop ended with an error: its last lines are above.'
	fi

	# shellcheck disable=SC2016 # dpkg-query fills them in
	chroot "$root" dpkg-query -W -f '${Package} ${Version}\n' | LC_ALL=C sort >"$root/tmp/packages"
	found=$(awk '{print $1}' "$root/tmp/packages" | grep -Fx "$(printf '%s\n' "${computer_packages[@]}")" | xargs) || true
	[[ -z $found ]] || fail "The image has packages that depend on the computer: $found"
	trap - EXIT
	umount "$root/media/cdrom" || fail 'The disc could not be taken away from the new system.'
	rmdir "$root/media/cdrom"
}

# What belongs to this build and to no installed system goes, so that each computer makes its own.
clean() {
	chroot "$root" apt-get clean
	# Mozilla's and GitHub's lists stay: with them apt knows Firefox and gh as theirs.
	find "$root/var/lib/apt/lists" -type f ! -name 'packages.mozilla.org_*' ! -name 'cli.github.com_*' -delete
	rm -f "$root/etc/apt/sources.list" "$root/etc/resolv.conf" "$root/etc/hostname" "$root/var/lib/dbus/machine-id" \
		"$root/var/lib/systemd/random-seed"
	# ssl-cert made a key and its certificate as it was installed: every computer would have the same one.
	rm -f "$root/etc/ssl/private/ssl-cert-snakeoil.key" "$root/etc/ssl/certs/ssl-cert-snakeoil.pem"
	find "$root/etc/ssl/certs" -type l -lname '*ssl-cert-snakeoil.pem' -delete
	# Of /tmp only what is this build's: mmdebstrap has its settings for apt there, needs them once more after this, and
	# then empties the folder itself.
	rm -rf "$root"/tmp/{apt.log,late.log,packages,debian-late.sh,tare-install.sh,tare-packages,tare-downloads,tare-apt.conf,installing}
	find "$root/var/tmp" -mindepth 1 -delete
	: >"$root/etc/machine-id"
	# The mark of a system that comes from the image and is not finished: no run of apt during the install reaches for
	# the network. debian-late.sh takes it away.
	echo 'Dir::Etc::SourceParts "/nonexistent";' >"$root/etc/apt/apt.conf.d/00tare-install"
	# How many files there are to pack, for the progress bar: as mmdebstrap's tar takes them, which stays on the root
	# folder's own file system. So without /proc and /sys, which are the building computer's here and closed in part, and
	# without those of /dev and /tmp, which do not go in. The number is for the bar alone: a folder that cannot be read,
	# or a file that a program still at work takes away meanwhile, is no fault of the image, and does not stop its build.
	{ find "$root" -xdev \( -path "$root/dev/*" -o -path "$root/tmp/*" \) -prune -o -printf . 2>/dev/null || true; } |
		wc -c >"$root/tmp/entries"
}

# write_hook FUNCTION: the hook that runs it, with what it uses of this script.
write_hook() {
	{
		printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail'
		declare -p work codename base_packages report_packages desktop_packages boot_packages computer_packages
		declare -f fail stage prepare show_installing apt_get install_packages "$1"
		# shellcheck disable=SC2016 # the hook's own argument
		printf '%s\n' 'prepare "$1"' "$1"
	} >"$work/$1"
	chmod 755 "$work/$1"
}
write_hook set_up
write_hook clean

# ---------- The image ----------
# show_progress: a progress bar from what tar2sqfs says, which is a line for each file. Only on a terminal: a log gets
# nothing. The number of files is there once the first one is packed. mmdebstrap says "I: done" while the last files are
# still being packed: the cursor stays at the start of the line for it, and the bar leaves it room there.
show_progress() {
	if [[ ! -t 2 ]]; then
		cat >/dev/null
		return
	fi
	entries=$work/entries awk '
		BEGIN { shown = -1 }
		!/^Packing / { next }
		!total { if ((getline total <ENVIRON["entries"]) <= 0 || total < 1) total = -1 }
		total > 0 {
			percent = int(++packed * 100 / total)
			if (percent > 100) percent = 100
			if (percent == shown) next
			shown = percent
			bar = sprintf("%" int(percent * 40 / 100) "s", "")
			gsub(/ /, "=", bar)
			printf "\r\033[K         Packing: %3d%% [%-40s]\r", percent, bar
			fflush()
		}
		END { printf "\r\033[K" }' >&2
}

# The list of packages comes out with mmdebstrap's own "download": the namespace's root cannot write outside. mmdebstrap
# would empty apt's lists at its end, and with them those that "clean" keeps. Its tar has the ACLs that systemd sets on
# /var/log/journal, which a squashfs cannot hold and tar2sqfs stops at: they are left out, and systemd sets them again
# as the computer starts. The capabilities of programs stay.
stage "Making the system from the packages in $disc"
mmdebstrap --mode=unshare --variant=important --format=tar --skip=cleanup/apt/lists \
	--customize-hook="$work/set_up" --customize-hook="download /tmp/packages $work/packages" \
	--customize-hook="$work/clean" --customize-hook="download /tmp/entries $work/entries" \
	"$codename" - "deb [trusted=yes] copy://$work/disc $codename main" |
	mmtarfilter --pax-exclude='SCHILY.xattr.system.*' |
	tar2sqfs --no-skip --force --exportable -c zstd -X level=19 -b 1048576 "$output" |
	show_progress ||
	fail "The system could not be made, or not be packed as $output."
[[ -s $output && -s $work/packages ]] || fail "The system was made without $output or the list of its packages."
cp -- "$work/packages" "$output.packages"
done=1
printf 'build-system-image: %s: %s packages of %s in %s bytes\n' "$output" "$(wc -l <"$output.packages")" "$codename" \
	"$(stat -c %s "$output")" >&2
