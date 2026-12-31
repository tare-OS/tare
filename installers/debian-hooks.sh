#!/bin/sh
# Tare: what debian-preseed.cfg runs inside the Debian installer itself, in its small shell (BusyBox),
# with debian-late.sh and install.sh beside it in /tare: from the installer image, or downloaded there
# by the answers.
#   early     as the installer starts (preseed/early_command): has the installer run "packages", "sources" and
#             "initramfs" below, and "connect" in front of its network step, and gives it the texts that show
#             under its progress bars meanwhile and at the end
#   connect   in front of the installer's network step, from the image, where no cable has a link: asks
#             whether to set up a network, which that install does not need. Where the image has the installed
#             system on it, that system starts being read into memory here, while the questions are answered
#   network   before partitioning, once the network is set up (partman/early_command): with the system on the
#             disc, Debian's mirror is not used. The texts are given again. An installed system on the image is
#             read ahead, if "connect" has not run, and the installer's component that copies it is loaded, with
#             "copy" below put in the place of its own way to copy, where that is the one we know
#   copy      as that component copies the system (from its script, in the folder of the mounted image): the copy to
#             /target, by four tar at once, with the installer's progress bar moved by what is written
#   copied    once that system is copied (a post-base-installer.d part, which "network" writes with that component):
#             clears the way for the installer's own firmware step, which would stop at a link of the new system,
#             the link to the system's locale, which that copy leaves out, and no initramfs built again until
#             "initramfs", as "packages", which the installer then does not run
#   packages  before the installer installs the software (a pre-pkgsel.d hook): GNOME without the apps Tare
#             leaves out, and no initramfs built again until "initramfs"
#   late      at the end (preseed/late_command): debian-late.sh in the new system, with Tare's own packages for
#             it to install, and "Setting up the desktop..." and then each step of the setup under the installer's
#             progress bar. Before it, in a system copied from the image, Debian's tasksel for the language's packages
#   sources   after that, once the installer has changed the new system's sources.list for the last time (a
#             finish-install.d part): that file goes, with Debian's sources in debian.sources, in apt's
#             current format, where debian-late.sh wrote them
#   initramfs after that (a finish-install.d part): the initramfs is built, once, with all that the install put
#             in it
# No set -u: the installer's own libraries, read below, test variables that are not set.
set -e
here=/tare
# The installer shows "Running NAME..." for a hook it has no text for, NAME being the file's name without its
# number: the name is one that reads well there, should the installer not take our text for it (load_texts).
hook=/usr/lib/pre-pkgsel.d/10desktop-packages
templates=/tmp/tare.templates
# The setup's log in the new system, which names each of its steps as it starts.
system_log=/target/var/log/tare/system.log
# The installer's last stage runs each file of this folder, and "late" from the one named here.
finish_parts=/usr/lib/finish-install.d
finish_part=07preseed
# Ours there runs "sources": after 10apt-cdrom-setup, the installer's own and the last to change the new system's
# sources.list (it turns the disc's line off), and before the part that unmounts the new system. The stage lists
# its parts as it starts, so "early" puts ours there. Its name reads well after "Running", as the hook's above.
sources_part=11apt-sources
# The initramfs is what the computer starts the system from, and each run of apt that has something for it builds
# it anew: firmware, Plymouth, the device mapper, Tare's boot screen, the processor's microcode. That is a quarter
# of a minute each time, some five times in an install, and only the last one is used. The new system has a switch
# for it, in this file: "packages" turns it off and notes here that it did, or "copied" where the system comes from
# the image, and "initramfs" turns it on again and builds the one initramfs, with all of it. The one the installer
# built with the kernel, or the image's own, is there meanwhile, and stays should the last one fail.
initramfs_switch=/target/etc/initramfs-tools/update-initramfs.conf
initramfs_held=/tmp/tare.initramfs
# Ours that runs "initramfs" comes after the installer's last parts with something for the initramfs: 08hw-detect,
# which installs the microcode and a virtual machine's tools, and 10update-initramfs, which builds it for an
# encrypted disk's keyboard and a virtual machine's screen, and with the switch off builds nothing.
initramfs_part=12initramfs
disc=/cdrom
mounts=/proc/mounts
# The installer notes here which disc it is, only where apt in the new system mounts that disc itself: a CD or DVD, and
# not a USB stick.
disc_id=/var/lib/install-cd.id
downloads=$disc/tare/downloads
# The installed system on the disc, where the image has one, at the path where live-installer looks for it: that is the
# installer's component that copies such a system to the disk, in place of installing it package by package.
system_image=$disc/live/filesystem.squashfs
# Made once the reading ahead was started or decided against, so that it is done once.
read_mark=/tmp/tare.read-ahead
meminfo=/proc/meminfo
# Once the system is on the disk, the installer runs each file of this folder, in the order of their names. Ours,
# which runs "copied", comes before its own 50install-firmware, which "copied" clears the way for.
base_parts=/usr/lib/post-base-installer.d
base_part=40copied-system
installer_firmware=/usr/lib/firmware
# The script of the installer's component that copies the system, and the SHA-256 of the one version whose lines we
# know, live-installer 58: "network" changes that one, and no other.
live_installer=/var/lib/dpkg/info/live-installer.postinst
live_installer_sum=1026c2bfcc20e6b7cb6558d6a3d1dfcb3f1e590aaa8394024cc9587219a6ce10
# The KiB that the system takes on a disk (build-system-image.sh), for the bar that shows its copy.
system_size=$disc/tare/system.size
system_firmware=/target/usr/lib/firmware
# The link to the system's locale, under the name that the setup reads it by.
locale_link=/target/etc/default/locale
# In the new system only where it was copied from the image, until debian-late.sh takes it away.
install_conf=/target/etc/apt/apt.conf.d/00tare-install
# Tare's own packages, the ones debian-late.sh installs: on the disc of Tare's image (build-debian-iso.sh), each as
# NAME.deb, and under the same names beside the answers, as files of a release.
packages=$disc/tare/packages
tare_packages='tare-archive-keyring tare-release tare-branding tare-desktop-settings gnome-shell-extension-tare-dock gnome-shell-extension-tare-topbar tare-theme tare-icons tare-sources tare-store tare-git-accounts'
# The image's own package pool, and the pin that puts it before Debian's mirror while the installer installs.
pool=$disc/tare/pool
disc_pin=/target/etc/apt/preferences.d/tare-disc.pref
# The installer's network step is the netcfg package, on the disc and not yet in the installer as it starts; its
# script runs "netcfg", which the shell finds in /sbin before /bin, where the package puts it. Ours goes to
# /sbin, runs "connect" below and then the installer's own. Where the shell does not look there first, the
# installer's own runs as ever.
netcfg=/bin/netcfg
netcfg_front=/sbin/netcfg
cards=/sys/class/net
# The two answers of "connect".
network_yes='Set up a network'
network_no='Go on without a network'

log() {
	logger -t tare "$1"
}

# The texts under the installer's progress bars, of our own: one for the hook above and one for each of our parts
# of its last stage, each of which the installer looks for under the file's name, and one for the setup, with a
# part to fill in. The installer that is running has to be given them (X_LOADTEMPLATEFILE): debconf-loadtemplate writes
# them to a database it does not read again. Only from inside the installer, with its way to talk to it already
# set up: without one, its library would start an installer of its own, or wait for an answer that never comes.
load_texts() {
	[ -n "${DEBIAN_HAS_FRONTEND:-}" ] && [ -n "${DEBCONF_REDIR:-}" ] || return 1
	name=${hook##*/}
	# shellcheck disable=SC2016 # the installer fills TEXT in
	printf '%s\n' "Template: pkgsel/progress/${name#[0-9][0-9]}" 'Type: text' \
		"Description: Preparing to install the desktop..." '' \
		"Template: finish-install/progress/${sources_part#[0-9][0-9]}" 'Type: text' \
		"Description: Removing the installer's sources.list..." '' \
		"Template: finish-install/progress/${initramfs_part#[0-9][0-9]}" 'Type: text' \
		'Description: Building the files the system starts with...' '' \
		'Template: tare/progress/setup' 'Type: text' 'Description: ${TEXT}...' >"$templates" || return 1
	# shellcheck disable=SC1091 # the installer's own library
	. /usr/share/debconf/confmodule
	db_x_loadtemplatefile "$templates" tare
}

early() {
	mkdir -p "${hook%/*}"
	printf '%s\n' '#!/bin/sh' "exec sh $here/debian-hooks.sh packages" >"$hook"
	chmod 755 "$hook"
	mkdir -p "$finish_parts"
	printf '%s\n' '#!/bin/sh' "exec sh $here/debian-hooks.sh sources" >"$finish_parts/$sources_part"
	chmod 755 "$finish_parts/$sources_part"
	printf '%s\n' '#!/bin/sh' "exec sh $here/debian-hooks.sh initramfs" >"$finish_parts/$initramfs_part"
	chmod 755 "$finish_parts/$initramfs_part"
	# The network step goes on whatever happens to our question. Its other uses ("netcfg write_loopback") have
	# arguments, and "connect" leaves those alone.
	printf '%s\n' '#!/bin/sh' "sh $here/debian-hooks.sh connect \"\$@\" || true" "exec $netcfg \"\$@\"" \
		>"$netcfg_front"
	chmod 755 "$netcfg_front"
	# In a shell of its own: the install goes on whatever happens to the texts.
	(load_texts) || log 'The installer did not take the texts for its progress bars: it shows its own'
}

# Whether the installer's network step would have something to ask: there is a network card, and no cable with
# a link. It then lists the Wi-Fi networks and asks for one's password, or waits for an address that does not
# come. With a link it sets the network up by itself and asks nothing, and with no card it has nothing to set
# up. A card says whether it has a link once it is on, which the network step would do next anyway, and a link
# takes a moment to come up.
no_link() {
	wired=
	found=
	for card in "$cards"/*; do
		[ -e "$card/device" ] || continue
		found=1
		[ ! -e "$card/wireless" ] && [ ! -e "$card/phy80211" ] || continue
		wired="$wired $card"
		ip link set "${card##*/}" up 2>/dev/null || true
	done
	[ -n "$found" ] || return 1
	[ -n "$wired" ] || return 0
	for wait in 1 1 1 0; do
		for card in $wired; do
			if [ "$(cat "$card/carrier" 2>/dev/null)" = 1 ]; then
				return 1
			fi
		done
		sleep "$wait"
	done
	return 0
}

# Reads the installed system on the disc into the kernel's file cache, in the background, while the questions are
# being answered: copying it to the disk then does not wait for the disc. Only with the memory for all of it and
# 1 GiB for the installer: with less, what was read first would be gone before it is used. The size is from
# ls, as BusyBox's wc reads the whole file to count it. The reading has none of the installer's descriptors, 3 for
# its answers and those its partitioning keeps open, so nothing that reads from this script waits for it.
read_ahead() {
	[ -e "$system_image" ] && [ ! -e "$read_mark" ] || return 0
	# Not ":", with which a file that cannot be written would end this script.
	true >"$read_mark" || return 0
	# shellcheck disable=SC2012 # one file, whose name is known
	size=$(ls -l "$system_image" | awk '{ print $5 }')
	memory=$(awk '$1 == "MemAvailable:" { print $2 }' "$meminfo") || memory=
	size=$((${size:-0} / 1024))
	memory=${memory:-0}
	if [ "$memory" -lt $((size + 1048576)) ]; then
		log "The system image is not read ahead: $((size / 1024)) MiB, and $((memory / 1024)) MiB of memory are free"
		return 0
	fi
	(cat "$system_image" >/dev/null 2>&1 </dev/null 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&- &)
	log 'The system image is being read ahead'
}

# In front of the installer's network step, from the image with the system on it: the install needs no network,
# so where that step would ask for one (no_link), the choice to go on without one comes first. The installer
# then asks only the computer's name (netcfg/enable), and the new system's network is set up in GNOME. The
# question comes back each time the step runs, so that going back to it gives the choice again.
connect() {
	read_ahead || true
	[ $# -eq 0 ] && [ -e "$pool" ] && [ -n "${DEBIAN_HAS_FRONTEND:-}" ] || return 0
	no_link || return 0
	printf '%s\n' 'Template: tare/network' 'Type: select' "Choices: $network_yes, $network_no" \
		"Default: $network_yes" 'Description: Set up a network now?' \
		' No network cable is connected to this computer.' ' .' \
		' The install does not need a network: everything it installs is on the installer image. A Wi-Fi' \
		' network set up now is kept for the new system, which can also be given one later, in its settings.' \
		>"$templates.network" || return 0
	# shellcheck disable=SC1091 # the installer's own library
	. /usr/share/debconf/confmodule
	db_x_loadtemplatefile "$templates.network" tare || return 0
	db_set tare/network "$network_yes" || true
	db_fset tare/network seen false || true
	db_input critical tare/network || return 0
	# shellcheck disable=SC2119 # the installer's own function, with no arguments
	db_go || return 0
	db_get tare/network || return 0
	if [ "$RET" = "$network_no" ]; then
		db_set netcfg/enable false || return 0
		log 'No network is set up: the answer to the question before the network step'
	else
		db_set netcfg/enable true || true
	fi
}

# Puts "copy" in the place of the lines of live-installer's script that copy the system: one tar, and a loop that reads
# a line for each file to move the bar. Every other line stays. Only in the script we know, by its checksum. The new
# one is a file beside it first, and takes its place once it is seen to be whole: as many lines as it should have, with
# ours where they belong. Whatever goes wrong before that leaves the script as it was. Partitioning, and with it
# "network", may start again: a script that has our lines is ours already.
replace_copy() {
	copy_call="		if ! sh $here/debian-hooks.sh copy; then"
	! grep -Fqx "$copy_call" "$live_installer" 2>/dev/null || return 0
	sum=$(sha256sum "$live_installer" 2>/dev/null) || return 1
	[ "${sum%% *}" = "$live_installer_sum" ] || return 1
	first=$(grep -nx '		exec 4>&0' "$live_installer") || return 1
	last=$(grep -nx '		exec 0>&4' "$live_installer") || return 1
	first=${first%%:*}
	last=${last%%:*}
	# shellcheck disable=SC2016 # the script's own variable
	lines=$(printf '%s\n' "$copy_call" '			error "The copy of the live system failed."' '			chdir /' \
		'			eval ${SUPPORT}_teardown' '			exit 1' '		fi')
	count=$(printf '%s\n' "$lines" | wc -l)
	total=$(wc -l <"$live_installer")
	# A copy of the script first, for its mode.
	if cp -p "$live_installer" "$live_installer.new" 2>/dev/null &&
		{ head -n $((first - 1)) "$live_installer" && printf '%s\n' "$lines" &&
			tail -n +$((last + 1)) "$live_installer"; } >"$live_installer.new" &&
		[ "$(sed -n "$first,$((first + count - 1))p" "$live_installer.new")" = "$lines" ] &&
		[ "$(wc -l <"$live_installer.new")" -eq $((total - (last - first + 1) + count)) ] &&
		mv "$live_installer.new" "$live_installer"; then
		return 0
	fi
	rm -f "$live_installer.new"
	return 1
}

# An installer image with the system on it (build-debian-iso.sh) installs from the disc alone, the same system
# with a network and without one: Debian's mirror, which the answers turn on for Debian's own images, is turned
# off here, with the security and release updates that the installer would look for on the network. Nothing
# then comes in a newer version than the disc's own, and an install does not stop at "Bad archive mirror" where
# the mirror cannot be reached. debian-late.sh writes Debian's sources for the new system at the end. Debian's
# own images, with the stable release on them, are left alone. Where the disc has the installed system too,
# live-installer is loaded, which the installer then uses by itself; without it, the packages are installed.
network() {
	# The texts again, for the installer as it runs now: the one that started it may not have kept them.
	(load_texts) || true
	read_ahead || true
	[ -e "$disc/.disk/base_installable" ] && [ -e "$pool" ] || return 0
	debconf-set apt-setup/use_mirror false
	debconf-set apt-setup/services-select ''
	log "Everything comes from the disc: Debian's mirror is not used during the install"
	[ -e "$system_image" ] || return 0
	if anna-install live-installer; then
		log 'The system comes from the image: live-installer is loaded'
		if ! { mkdir -p "$base_parts" &&
			printf '%s\n' '#!/bin/sh' "exec sh $here/debian-hooks.sh copied" >"$base_parts/$base_part" &&
			chmod 755 "$base_parts/$base_part"; }; then
			log "The part that runs once the system is copied could not be written"
		fi
		if replace_copy; then
			log 'The system is copied by several tar at once'
		else
			log 'live-installer is not the one Tare knows: it copies the system its own way'
		fi
	else
		log 'live-installer could not be loaded: the system is installed package by package'
	fi
}

# One part of the copy, the names given, from the current folder to the new system. It fails where either tar does: the
# shell has no pipefail, so the first one's exit code comes out beside the pipe.
copy_names() {
	ended=$({ {
		tar c "$@" 4>&-
		echo "$?" >&4
	} | tar x -C /target >&2 4>&-; } 4>&1) && [ "$ended" = 0 ]
}
# Starts a part in the background, with no way to answer the installer (no input, and descriptor 3 closed): this shell
# alone talks to it. A part with no names is none.
start_copy() {
	[ $# -gt 0 ] || return 0
	copy_names "$@" </dev/null 3>&- &
	copies="$copies $!"
}

# The KiB used on the filesystems of the new system together: /home, /var or the EFI partition may be others than /.
# One that is mounted at two places counts once.
used_space() {
	mounts=$(df -Pk 2>/dev/null) || return 1
	printf '%s\n' "$mounts" | awk -v root=/target '
		($6 == root || index($6, root "/") == 1) && !seen[$1]++ { used += $3; found = 1 }
		END { if (!found) exit 1; printf "%.0f\n", used }'
}
# Moves the installer's bar to that many of the 100 steps it has for the copy, and never back.
move_bar() {
	[ "$1" -gt "$bar_at" ] || return 0
	db_progress STEP $(($1 - bar_at)) || true
	bar_at=$1
}
# Moves it to the share of the system that is written, but not to its end, which is for the end of the copy.
follow_copy() {
	[ -n "$system_kib" ] && used=$(used_space) || return 0
	share=$(((used - used_before) * 100 / system_kib))
	[ "$share" -le 99 ] || share=99
	move_bar "$share"
}

# Gives a folder of the new system the owner, the mode and the time that it has in the image. BusyBox has no stat, and
# its chmod takes no folder to go by: ls says the mode in letters, which become digits here. The owner is first, as a
# change of owner may take a mode's special bits away, and the time last.
match_folder() {
	# shellcheck disable=SC2012 # one folder, whose name is known
	folder_mode=$(ls -ldn "$1" | awk '{
		split("4 2 1", worth, " ")
		for (i = 0; i < 9; i++) {
			letter = substr($1, i + 2, 1)
			part = int(i / 3) + 1
			if (letter !~ /[-ST]/) digit[part] += worth[i % 3 + 1]
			if (letter ~ /[sStT]/) digit[0] += worth[part]
		}
		printf "%s:%s %d%d%d%d\n", $3, $4, digit[0], digit[1], digit[2], digit[3]
	}') && [ -n "$folder_mode" ] || return 1
	chown "${folder_mode% *}" "/target/$1" && chmod "${folder_mode#* }" "/target/$1" && touch -r "$1" "/target/$1"
}

# The copy of the system, in the place of live-installer's own (replace_copy), whose script runs this in the folder of
# the mounted image. One tar reads, unpacks and writes a file at a time, which leaves most of the processor and of the
# disk idle. Four at once share the system by its folders, in parts of some size each: the libraries of usr/lib's
# largest folder, the rest of usr/lib, usr/share, and all else. The folders that hold more than one part, usr and
# usr/lib, are in none of them: they are made first, so that no tar has to, and get their owner, mode and time at the
# end, as does the new system's top folder. The bar is live-installer's, with 100 steps for the copy: once a second it
# is moved to the share of the system that is on the disk. Without the system's size, or a word of what is used, it
# stays where it is. Nothing of the bar can fail the copy.
copy() {
	bar_at=0
	system_kib=$(cat "$system_size" 2>/dev/null) || system_kib=
	case $system_kib in
	# A number that starts with 0 is another one to the shell, or none.
	'' | 0* | *[!0-9]*) system_kib= ;;
	esac
	if [ -n "${DEBIAN_HAS_FRONTEND:-}" ] && [ -n "${DEBCONF_REDIR:-}" ] && used_before=$(used_space); then
		# shellcheck disable=SC1091 # the installer's own library
		. /usr/share/debconf/confmodule
	else
		system_kib=
	fi
	for folder in usr usr/lib; do
		[ ! -d "$folder" ] || mkdir -p "/target/$folder" || return 1
	done
	copies=
	multiarch=usr/lib/x86_64-linux-gnu
	for folder in "$multiarch" usr/share; do
		[ ! -e "$folder" ] || start_copy "$folder"
	done
	# A pattern that nothing matches stays as it is, and is no name then. A link may lead nowhere here.
	set --
	for name in usr/lib/* usr/lib/.[!.]* usr/lib/..?*; do
		[ "$name" != "$multiarch" ] || continue
		if [ -e "$name" ] || [ -L "$name" ]; then
			set -- "$@" "$name"
		fi
	done
	start_copy "$@"
	set --
	for name in ./* ./.[!.]* ./..?* usr/* usr/.[!.]* usr/..?*; do
		case $name in
		./usr | usr/lib | usr/share) continue ;;
		esac
		if [ -e "$name" ] || [ -L "$name" ]; then
			set -- "$@" "$name"
		fi
	done
	start_copy "$@"
	failed=
	for pid in $copies; do
		while kill -0 "$pid" 2>/dev/null; do
			sleep 1
			follow_copy
		done
		wait "$pid" || failed=1
	done
	for folder in usr/lib usr .; do
		[ ! -d "$folder" ] || match_folder "$folder" || failed=1
	done
	if [ -n "$failed" ]; then
		log 'The copy of the system is not whole: one of its parts failed'
		return 1
	fi
	[ -z "$system_kib" ] || move_bar 100
}

# The installer's firmware step first copies the loose files of the installer's own firmware folder to the new system,
# and stops at the first that it cannot copy, before it finds the firmware packages and the microcode that the
# computer needs. A system copied from the image has some of those names already, from its packages, as links
# (wireless-regdb's regulatory.db), and the installer's cp follows a link to where it leads nowhere. The installer's
# file of such a name goes, as the new system has its own. The install goes on whatever happens here.
clear_firmware() {
	[ -d "$installer_firmware" ] || return 0
	if [ ! -d "$system_firmware" ]; then
		log 'The new system has no firmware folder: the files of the installer are left as they are'
		return 0
	fi
	for file in "$installer_firmware"/*; do
		[ -L "$system_firmware/${file##*/}" ] || continue
		if rm -rf "$file"; then
			log "The installer's own firmware file ${file##*/} is not copied: the new system has it from a package"
		else
			log "The installer's own firmware file ${file##*/} could not be removed: its firmware step may stop there"
		fi
	done
	return 0
}

# Turns the new system's switch for its initramfs off, until "initramfs". Only a switch that is on as initramfs-tools
# has it: "initramfs" then puts the file back as it was. With another setting, or with no such file, the new system
# builds its initramfs as ever. The note comes first: without it, nothing would turn the switch on again.
hold_initramfs() {
	grep -qx 'update_initramfs=yes' "$initramfs_switch" 2>/dev/null || return 0
	if true >"$initramfs_held" && sed -i 's/^update_initramfs=yes$/update_initramfs=no/' "$initramfs_switch"; then
		log 'The initramfs is not built again until the end of the install, once and with all of it'
	else
		rm -f "$initramfs_held"
	fi
}

# live-installer takes /etc/default/locale out of the system it copied. In Debian that is a link, which the locales
# package makes and systemd makes again at each start, to the file where the installer writes the language chosen.
# Without it the setup, which runs before the first start, would find no language and no formats to set.
link_locale() {
	[ ! -e "$locale_link" ] && [ ! -L "$locale_link" ] || return 0
	ln -s ../locale.conf "$locale_link" ||
		log 'The link /etc/default/locale could not be made: the setup does not know the language of the system'
}

# Once the system is copied from the image, before the installer's own parts add to it what the computer needs: the
# installer goes on whatever happens here.
copied() {
	link_locale || true
	hold_initramfs || true
	clear_firmware || true
}

# debian-late.sh works the list out in the new system, from what Debian's GNOME packages ask for today, and
# keeps the apps left out from coming with them. The installer's software step then installs the list, after
# its own tasks. With no list, that step installs all of GNOME and debian-late.sh removes the apps at the end.
packages() {
	# From the image, the disc's packages come before any other source's, newer ones included: Mozilla's and
	# GitHub's repositories, which the setup adds with the network, give only what the disc does not have, and
	# nothing is upgraded during the install. debian-late.sh takes the pin away at the end.
	if [ -e "$pool" ]; then
		mkdir -p "${disc_pin%/*}"
		printf '%s\n' 'Package: *' 'Pin: release l=tare-disc' 'Pin-Priority: 990' >"$disc_pin"
	fi
	cp "$here/debian-late.sh" /target/tmp/debian-late.sh
	if list=$(chroot /target sh /tmp/debian-late.sh packages) && [ -n "$list" ]; then
		debconf-set pkgsel/include "$list"
		log "GNOME without the apps left out: $(printf '%s\n' "$list" | wc -w) packages"
	else
		log 'No package list: all of GNOME is installed, and the apps left out are removed at the end'
	fi
	hold_initramfs
}

# The text under the progress bar of the installer's last stage: "Setting up the desktop", and after it the
# step of the setup that runs ($1), once there is one. Starting a bar of our own would end the installer's, so
# only its text changes. Without our text (load_texts), the installer's "Running ${SCRIPT}..." is the only one
# there with a part to fill in. The install goes on whatever happens here.
progress() {
	if db_subst tare/progress/setup TEXT "Setting up the desktop${1:+: $1}" &&
		db_progress INFO tare/progress/setup; then
		return 0
	fi
	db_subst finish-install/progress/fallback SCRIPT "the desktop setup${1:+: $1}" || true
	db_progress INFO finish-install/progress/fallback || true
}

# The newest step in the setup's log, as install.sh prints it after its INFO tag ("2/7 Firefox"): its number,
# how many there are, and its name (2 7 Firefox).
current_step() {
	sed -n 's/^.*INFO[^]]*\][^ ]* \([0-9][0-9]*\)\/\([0-9][0-9]*\) \(.*\)$/\1 \2 \3/p' \
		"$system_log" 2>/dev/null | tail -n 1
}

# The bar itself. The installer's last stage has one bar for all its parts, a step for each, so it would stand
# still for the whole of the setup's run, which is most of that stage's time. While the setup runs, the bar
# is ours, under the installer's own title: it starts again from nothing and goes to 100, five for what
# debian-late.sh does first and the rest shared among the setup's steps. Then the installer gets its bar back
# where it was: as many steps as the stage has parts, with those before ours done. The installer has one bar at
# a time, and starting one ends the one before. Only where the stage is as we know it, with our part in it.
take_bar() {
	bar_parts=0
	bar_done=
	for part in "$finish_parts"/*; do
		[ -e "$part" ] || continue
		[ "${part##*/}" != "$finish_part" ] || bar_done=$bar_parts
		bar_parts=$((bar_parts + 1))
	done
	[ -n "$bar_done" ] && db_progress START 0 100 finish-install/progress/title
}
give_bar_back() {
	db_progress START 0 "$bar_parts" finish-install/progress/title || return 0
	db_progress SET "$bar_done" || true
}

# The packages of the language chosen, which Debian's tasksel knows. The installer runs it as it installs the software,
# a step that it leaves out where the system was copied from the image: here it is run the same way. apt in the new
# system then has only the disc as a source, as debian-late.sh has not yet turned the others on, and mounts it itself:
# with the installer's own mount of it still there, it cannot, and stops the install to ask for the disc. So that one
# goes meanwhile and comes back after, whatever tasksel ends with, as in the installer's own apt-install.
language_packages() {
	remount=
	if [ -e "$disc_id" ] && grep -q " $disc " "$mounts"; then
		remount=1
		log-output -t tare umount "$disc" || true
	fi
	DEBIAN_TASKS_ONLY=1 in-target sh -c "tasksel --new-install" ||
		log "The language's packages are not installed: tasksel ended with an error"
	if [ -n "$remount" ]; then
		load-install-cd /target || true
	fi
}

# What in-target does, with the script in the background and this shell alone talking to the installer: the
# script gets no way to answer it (no input, and descriptor 3 closed), so the two cannot mix their lines. This
# shell names each step of the setup as it starts, and moves the bar with it. The script's exit code is this
# one's.
late() {
	country=$(debconf-get debian-installer/country) || country=
	cp "$here/debian-late.sh" /target/tmp/debian-late.sh
	cp "$here/install.sh" /target/tmp/tare-install.sh
	# Tare's own packages, for debian-late.sh to install: from the installation disc, and where the disc has none,
	# as Debian's own image, each fetched from beside the answers. The installer's fetch talks to the installer,
	# which this shell can do only until chroot_setup, below. One that cannot be fetched is left out and the
	# install goes on: debian-late.sh says at its end what is missing. A system copied from the image has them
	# installed.
	rm -rf /target/tmp/tare-packages
	if [ -e "$install_conf" ]; then
		:
	elif [ -d "$packages" ]; then
		cp -R "$packages" /target/tmp/tare-packages || rm -rf /target/tmp/tare-packages
	elif mkdir -p /target/tmp/tare-packages; then
		for package in $tare_packages; do
			preseed_fetch "$package.deb" "/target/tmp/tare-packages/$package.deb" ||
				log "Tare's package $package.deb could not be fetched from beside the answers"
		done
	fi
	# shellcheck disable=SC1091 # the installer's own libraries
	. /usr/share/debconf/confmodule
	# shellcheck disable=SC1091
	. /usr/lib/chroot-setup.sh
	# in-target prepares the new system itself and refuses to where that is done already, so this comes before
	# chroot_setup, and after the library above, through which tasksel asks the installer for its answers. It comes
	# before all that reads the disc, below.
	if [ -e "$install_conf" ]; then
		language_packages
	fi
	if ! chroot_setup; then
		log 'Unable to prepare the new system: debian-late.sh did not run'
		exit 1
	fi
	(load_texts) || true
	bar=
	if take_bar; then
		bar=1
	fi
	progress ''
	# The image's downloads (build-debian-iso.sh), for the setup to take in place of the network. They are
	# on the installation disc, not in the installer's own memory; without them it downloads as ever.
	if [ -d "$downloads" ]; then
		cp -R "$downloads" /target/tmp/tare-downloads || rm -rf /target/tmp/tare-downloads
	fi
	# Mozilla's and GitHub's package lists and the packages the setup takes from them (Firefox, gh), as apt
	# keeps them once it has downloaded them: apt then installs those from here, with no network, and still
	# knows them as Mozilla's and GitHub's. With the network, apt updates the lists as ever.
	if [ -d "$disc/tare/apt" ]; then
		cp "$disc"/tare/apt/lists/* /target/var/lib/apt/lists/ || true
		cp "$disc"/tare/apt/archives/*.deb /target/var/cache/apt/archives/ || true
	fi
	# apt in the new system has the disc as a source, read at /media/cdrom (the installer's 00CDMountPoint): the
	# installer's own disc goes there while the setup runs, and apt is told not to mount it itself.
	disc_mounted=
	disc_trusted=
	if [ -e "$pool" ]; then
		# apt-cdrom keeps the disc's package index but not its Release, which is not signed, and apt-get update
		# then fails on the disc. The Release goes beside the index, under the name apt gives it there, and
		# with it the disc's label for its pin; the disc's line is marked trusted while the setup runs.
		for index in /target/var/lib/apt/lists/*_dists_*_main_binary-amd64_Packages; do
			[ -e "$index" ] || continue
			prefix=${index%_main_binary-amd64_Packages}
			cp "$disc/dists/${prefix##*_dists_}/Release" "${prefix}_Release" || true
		done
		if sed -i 's/^deb cdrom:/deb [trusted=yes] cdrom:/' /target/etc/apt/sources.list; then
			disc_trusted=1
		fi
		if mkdir -p /target/media/cdrom && mount -o bind "$disc" /target/media/cdrom; then
			disc_mounted=1
			echo 'APT::CDROM::NoMount "true";' >/target/etc/apt/apt.conf.d/00tare-disc
		else
			log 'The installation disc could not be shown to the new system: the setup cannot install its packages'
		fi
	fi
	log-output -t tare chroot /target env DEBIAN_FRONTEND=noninteractive \
		TARE_COUNTRY="$country" sh /tmp/debian-late.sh </dev/null 3>&- &
	pid=$!
	shown=
	while kill -0 "$pid" 2>/dev/null; do
		step=$(current_step)
		if [ -n "$step" ] && [ "$step" != "$shown" ]; then
			number=${step%% *}
			name=${step#* }
			count=${name%% *}
			name=${name#* }
			if [ -n "$bar" ] && [ "$count" -gt 0 ]; then
				db_progress SET $((5 + 95 * (number - 1) / count)) || true
			fi
			progress "$name ($number of $count)"
			shown=$step
		fi
		sleep 2
	done
	code=0
	wait "$pid" || code=$?
	if [ -n "$bar" ]; then
		give_bar_back
	fi
	if [ -n "$disc_mounted" ]; then
		umount /target/media/cdrom || true
		rm -f /target/etc/apt/apt.conf.d/00tare-disc
	fi
	# As the installer wrote it, for it to turn the disc's line off once it finishes.
	if [ -n "$disc_trusted" ]; then
		sed -i 's/^deb \[trusted=yes\] cdrom:/deb cdrom:/' /target/etc/apt/sources.list || true
	fi
	rm -rf /target/tmp/tare-downloads /target/tmp/tare-packages
	chroot_cleanup
	exit "$code"
}

# The installer's sources.list in the new system, taken away once it names no source any more: the installer
# always writes that file, in apt's older format, and apt asks for it to be modernized whatever is in it, the
# comments the installer leaves there too. Debian's sources are in debian.sources by then, in apt's current
# format, where debian-late.sh wrote them. A sources.list that still names a source is left as it is: from
# Debian's own image, the installer writes the mirror there itself.
sources() {
	list=/target/etc/apt/sources.list
	[ -f "$list" ] || return 0
	if grep -Evq '^[[:space:]]*(#|$)' "$list"; then
		log "The installer's sources.list still names a source: left as it is"
		return 0
	fi
	rm -f "$list"
	log "The installer's sources.list names no source any more: removed"
}

# The one initramfs, at the end: the switch that "packages" or "copied" turned off is on again first, whatever
# happens to the build, so that the new system builds its own from then on. in-target is how the installer's own part builds it.
# One that cannot be built fails this part, which the installer notes in its log and goes on from: the new system
# then starts from the initramfs that the installer built with the kernel.
initramfs() {
	[ -e "$initramfs_held" ] || return 0
	sed -i 's/^update_initramfs=no$/update_initramfs=yes/' "$initramfs_switch" || true
	rm -f "$initramfs_held"
	# Still off, the build below would build nothing and say that all went well.
	if ! grep -qx 'update_initramfs=yes' "$initramfs_switch"; then
		log 'The initramfs is not built: its switch could not be turned on again, update_initramfs in /etc/initramfs-tools/update-initramfs.conf of the new system'
		exit 1
	fi
	if in-target update-initramfs -u -k all; then
		log 'The initramfs is built, once for the whole install'
	else
		log 'The initramfs could not be built: the system starts from the one the installer built with the kernel'
		exit 1
	fi
}

case ${1:-} in
early | network | copy | copied | packages | late | sources | initramfs) "$1" ;;
connect)
	shift
	connect "$@"
	;;
*)
	echo "usage: $0 early|connect|network|copy|copied|packages|late|sources|initramfs" >&2
	exit 2
	;;
esac
