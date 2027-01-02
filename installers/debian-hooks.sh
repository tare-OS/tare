#!/bin/sh
# Tare: what debian-preseed.cfg runs inside the Debian installer itself, in its small shell (BusyBox),
# with debian-late.sh and install.sh beside it in /tare: from the installer image, or downloaded there
# by the answers.
#   early     as the installer starts (preseed/early_command): has the installer run "packages", "sources" and
#             "initramfs" below, and "connect" in front of its network step, and gives it the texts that show
#             under its progress bars meanwhile and at the end. For English, its list of countries becomes the list
#             of all of them, and its keyboard step gets "keyboard" below
#   keyboard  in the installer's keyboard step: the locale to take the suggested keyboard from, which in English is
#             the chosen country's
#   connect   in front of the installer's network step, from the image, where no cable has a link: asks
#             whether to set up a network, which that install does not need. Where the image has the installed
#             system on it, that system starts being read into memory here, while the questions are answered
#   network   before partitioning, once the network is set up (partman/early_command): with the system on the
#             disc, Debian's mirror is not used. The texts are given again. An installed system on the image is
#             read ahead, if "connect" has not run, and the installer's component that copies it is loaded
#   copied    once that system is copied (a post-base-installer.d part, which "network" writes with that component):
#             clears the way for the installer's own firmware step, which would stop at a link of the new system,
#             the link to the system's locale, which that copy leaves out, and no initramfs built again until
#             "initramfs", as "packages", which the installer then does not run
#   packages  before the installer installs the software (a pre-pkgsel.d hook): GNOME without the apps Tare
#             leaves out, no initramfs built again until "initramfs", and the firmware that the installer found the
#             computer to need, from the image's pool where that has it
#   late      at the end (preseed/late_command): debian-late.sh in the new system, with Tare's own packages for
#             it to install, and "Setting up the desktop..." and then each step of the setup under the installer's
#             progress bar. Before it, in a system copied from the image, Debian's tasksel for the language's packages
#             and the computer's firmware, which the installer's software step installs and that system has none of
#   sources   after that, once the installer has changed the new system's sources.list for the last time (a
#             finish-install.d part): that file goes, with Debian's sources in debian.sources, in apt's
#             current format, where debian-late.sh wrote them
#   initramfs after that (a finish-install.d part): the initramfs is built, once, with all that the install put
#             in it
#   key       after that (a finish-install.d part), on a computer with a graphics card of NVIDIA's and Secure Boot
#             on: the key that NVIDIA's driver would be signed with is made and the firmware is asked to take it at
#             the next start, with a code, which the installer shows. The driver is not installed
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
# Ours that runs "key" is the last of ours: what it shows is then the last to read before the installer's own last
# screen. It is before the installer's part that keeps its log in the new system.
key_part=13driver-key
# The computer's PCI devices, each a folder with its maker and its kind.
pci=/sys/bus/pci/devices
# The code that the firmware was asked to take the key with, in the installer's memory alone: for "key" run again
# from the installer's menu, which has the code to show and no way to read it back. The install test reads it here.
key_code=/tmp/tare.driver-key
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
system_firmware=/target/usr/lib/firmware
# The link to the system's locale, under the name that the setup reads it by.
locale_link=/target/etc/default/locale
# In the new system only where it was copied from the image, until debian-late.sh takes it away.
install_conf=/target/etc/apt/apt.conf.d/00tare-install
# A copy of it in the installer's memory, for a second run of "late", which finds it taken away.
kept_conf=/tmp/tare.image-conf
# Tare's own packages, the ones debian-late.sh installs: on the disc of Tare's image (build-debian-iso.sh), each as
# NAME.deb, and under the same names beside the answers, as files of a release.
packages=$disc/tare/packages
tare_packages='tare-archive-keyring tare-release tare-branding tare-desktop-settings gnome-shell-extension-tare-dock gnome-shell-extension-tare-topbar gnome-shell-extension-tare-task-switcher gnome-shell-extension-tare-tiling tare-theme tare-icons tare-sources tare-store tare-git-accounts actionlint'
# The image's own package pool, and the pin that puts it before Debian's mirror while the installer installs.
pool=$disc/tare/pool
disc_pin=/target/etc/apt/preferences.d/tare-disc.pref
# The firmware that the installer found the computer to need (its hw-detect, by the devices' names and by what the
# kernel asked for and did not get): each package as a file, from the installer's own disc, which has Debian stable's.
# And the part of its software step that installs those files in the new system.
firmware_cache=/var/cache/firmware
firmware_part=/usr/lib/pre-pkgsel.d/50install-firmware
# The installer's network step is the netcfg package, on the disc and not yet in the installer as it starts; its
# script runs "netcfg", which the shell finds in /sbin before /bin, where the package puts it. Ours goes to
# /sbin, runs "connect" below and then the installer's own. Where the shell does not look there first, the
# installer's own runs as ever.
netcfg=/bin/netcfg
netcfg_front=/sbin/netcfg
cards=/sys/class/net
# The installer's keyboard step, the locale it last suggested a keyboard from, and the file it writes at its end.
keyboard_config=/usr/share/console-setup/keyboard-configuration.config
keyboard_mark=/tmp/tare.keyboard-locale
keyboard_settings=/etc/default/keyboard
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
		"Template: finish-install/progress/${key_part#[0-9][0-9]}" 'Type: text' \
		'Description: Looking at the graphics card...' '' \
		'Template: tare/progress/setup' 'Type: text' 'Description: ${TEXT}...' >"$templates" || return 1
	# shellcheck disable=SC1091 # the installer's own library
	. /usr/share/debconf/confmodule
	db_x_loadtemplatefile "$templates" tare
}

# The installer first lists only the countries with a locale in the chosen language. In English those are the likes of
# Botswana and Hong Kong, and the rest of the world is behind "other" and a continent. This makes that list, for
# English, one of every country, from the installer's own lists for the continents. Its names are in English there, so
# the short lists of the other languages stay. Sorted by name, with the accents that some names have left out of the
# sorting. A comma inside a name is written "\,", and is another character while the lists are taken apart. The lists
# come from the installer's database: the files it had them from are deleted as it starts.
list_countries() {
	[ -n "${DEBIAN_HAS_FRONTEND:-}" ] && [ -n "${DEBCONF_REDIR:-}" ] || return 1
	countries=$templates.countries
	# shellcheck disable=SC1091 # the installer's own library
	. /usr/share/debconf/confmodule
	db_metaget localechooser/continentlist Choices-C || return 1
	# The names of the lists: the continents', with "_" for a space.
	lists=$(printf '%s\n' "$RET" | sed 's/, */,/g; s/ /_/g; s/,/ /g')
	for list in $lists; do
		db_metaget "localechooser/countrylist/$list" Choices-C || return 1
		printf '%s\n' "$RET"
		db_metaget "localechooser/countrylist/$list" Choices || return 1
		printf '%s\n' "$RET"
	done >"$countries.lists" || return 1
	# Two lines for each continent: the codes of its countries, and their names.
	awk '
		NR % 2 { coded = split($0, codes, /, */); next }
		{
			gsub(/\\,/, "\001")
			if (split($0, names, /, */) != coded) exit 1
			for (i = 1; i <= coded; i++) {
				key = names[i]
				gsub(/Å/, "A", key); gsub(/ç/, "c", key); gsub(/é/, "e", key); gsub(/ô/, "o", key); gsub(/ü/, "u", key)
				print key "\t" codes[i] "\t" names[i]
			}
		}' "$countries.lists" >"$countries.list" || return 1
	# shellcheck disable=SC2016 # the installer fills the texts in
	LC_ALL=C sort "$countries.list" | awk -F '\t' '
		{ codes = codes comma $2; names = names comma $3; comma = ", " }
		END {
			if (!NR) exit 1
			print "Template: localechooser/shortlist/en\nType: select\nChoices-C: " codes "\nChoices: " names
			print "Description: ${TXT1}\n ${TXT2}"
		}' >"$countries.marked" || return 1
	sed "s/$(printf '\001')/\\\\,/g" "$countries.marked" >"$countries" || return 1
	db_x_loadtemplatefile "$countries" localechooser
}

# Has the installer's keyboard step ask "keyboard" which locale to go by, in front of its own rules for that. Where
# those rules are not found, or without an answer, the step goes by the system's locale as ever.
suggest_keyboard() {
	# shellcheck disable=SC2016 # a line of the installer's script, which expands its own
	rules='case "$locale" in'
	[ "$(grep -cFx "$rules" "$keyboard_config")" = 1 ] || return 1
	! grep -qF "$here/debian-hooks.sh keyboard" "$keyboard_config" || return 0
	sed -i "s#^$rules\$#if tare_locale=\$(sh $here/debian-hooks.sh keyboard \"\$locale\"); then locale=\$tare_locale; fi\\
$rules#" "$keyboard_config"
}

# The locale whose keyboard the installer is to suggest, for the system's locale given. English says nothing of the
# keyboard, and English in Portugal is en_US: there the country says it. The installer's rules know most countries in
# any language (en_PT), and these by their own language alone. A country they do not know gets the American keyboard.
# Once it has suggested a keyboard, the step keeps it, also for who goes back and chooses another country: what it
# keeps is then dropped. Not the first time, when it may be an answer given beforehand.
keyboard() {
	[ -n "${DEBIAN_HAS_FRONTEND:-}" ] || return 1
	locale=$1
	# shellcheck disable=SC1091 # the installer's own library
	. /usr/share/debconf/confmodule
	db_get debian-installer/country || return 1
	case $locale:$RET in
	en_*:AM) locale=hy_AM ;;
	en_*:AT | en_*:DE | en_*:LI) locale=de_$RET ;;
	en_*:BA) locale=bs_BA ;;
	en_*:CY | en_*:GR) locale=el_$RET ;;
	en_*:GE) locale=ka_GE ;;
	en_*:HR) locale=hr_HR ;;
	en_*:LA) locale=lo_LA ;;
	en_*:RS) locale=sr_RS ;;
	en_*:SE) locale=sv_SE ;;
	en_*:?*) locale=en_$RET ;;
	esac
	if [ -e "$keyboard_mark" ] && [ "$(cat "$keyboard_mark")" != "$locale" ]; then
		db_set keyboard-configuration/xkb-keymap '' || true
		db_set keyboard-configuration/layoutcode '' || true
		db_set keyboard-configuration/variantcode '' || true
		rm -f "$keyboard_settings"
	fi
	printf '%s\n' "$locale" >"$keyboard_mark" || true
	printf '%s\n' "$locale"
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
	printf '%s\n' '#!/bin/sh' "exec sh $here/debian-hooks.sh key" >"$finish_parts/$key_part"
	chmod 755 "$finish_parts/$key_part"
	# The network step goes on whatever happens in "connect", which comes before every run of it. "connect" starts
	# reading the system image ahead, where there is one and that was not done yet, and then asks our question. It asks
	# nothing before the step's other uses ("netcfg write_loopback"), which have arguments.
	printf '%s\n' '#!/bin/sh' "sh $here/debian-hooks.sh connect \"\$@\" || true" "exec $netcfg \"\$@\"" \
		>"$netcfg_front"
	chmod 755 "$netcfg_front"
	# In a shell of its own: the install goes on whatever happens to the texts.
	(load_texts) || log 'The installer did not take the texts for its progress bars: it shows its own'
	(list_countries) || log 'The list of every country could not be made: the installer shows its own for English'
	suggest_keyboard || log 'The keyboard is not suggested from the country: the keyboard step of this installer is another'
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

# An installer image with the system on it (build-debian-iso.sh) installs from the disc alone, the same system
# with a network and without one: Debian's mirror, which the answers turn on for Debian's own images, is turned
# off here, with the security and release updates that the installer would look for on the network. Nothing
# then comes in a newer version than the disc's own, and an install does not stop at "Bad archive mirror" where
# the mirror cannot be reached. debian-late.sh writes Debian's sources for the new system at the end. Debian's
# own images, with the stable release on them, are left alone. Where the disc has the installed system too,
# live-installer is loaded, which the installer then uses by itself; without it the base system cannot be installed,
# because the pool has lost what the system image has (build-debian-iso.sh, trim_pool).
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
	else
		# The step fails: the installer shows that its command failed and waits there, before a disk is partitioned
		# for a system that could not be installed on it. It goes on from that message when told to.
		log 'live-installer could not be loaded: the install cannot go on, as the pool of this image does not have the packages of the system image'
		exit 1
	fi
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

# The firmware the computer needs, from the image's pool: that has Debian testing's packages of the names the installer
# found, a year and more of devices ahead of the files on the installer's own disc, and apt installs them, with what
# they depend on and nothing they only recommend, as the installer's own part installs a file. A file whose package is
# installed leaves the installer's folder, and so does one of a package that the new system has already, which that
# older file would go over. The others stay for the installer's part: what the pool does not have, and all of it where
# apt fails or the disc is Debian's own image, with no pool.
firmware_from_pool() {
	[ -e "$pool" ] || return 0
	names=
	for file in "$firmware_cache"/*.deb; do
		[ -f "$file" ] || continue
		name=${file##*/}
		name=${name%%_*}
		if [ -e "/target/var/lib/dpkg/info/$name.list" ]; then
			rm -f "$file"
			log "The new system has $name: the installer's older file of it is not installed over it"
		elif awk -v name="$name" '$1 == name { found = 1 } END { exit !found }' "$pool"; then
			names="$names $name"
		fi
	done
	names=${names# }
	[ -n "$names" ] || return 0
	# shellcheck disable=SC2086 # one word per package
	if apt-install --no-recommends $names; then
		for name in $names; do
			rm -f "$firmware_cache/${name}_"*.deb
		done
		log "Firmware from the image's packages: $names"
	else
		log "Firmware could not be installed from the image's packages: the installer's own files are installed in their place ($names)"
	fi
}

# The installer's own firmware part, for the files that are left. Its software step runs that part, and where the
# system was copied from the image that step does not run: the part is run here, as it is, the way that step runs it.
# With no file left it is not run. The install goes on whatever it ends with.
firmware_from_installer() {
	left=
	for file in "$firmware_cache"/*.deb; do
		[ -f "$file" ] || continue
		name=${file##*/}
		left="$left ${name%%_*}"
	done
	[ -n "$left" ] || return 0
	if [ ! -x "$firmware_part" ]; then
		log "The installer has no firmware step: firmware that the computer needs may be missing (${left# })"
		return 0
	fi
	log-output -t tare "$firmware_part" ||
		log "The installer's firmware step ended with an error: firmware that the computer needs may be missing"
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
	firmware_from_pool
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
		load-install-cd /target ||
			log 'The installation disc could not be mounted again: the setup goes on without what is on it'
	fi
}

# debian-late.sh takes install_conf away as it starts. When it ends with an error, "late" can be chosen again in the
# installer's menu, and would take the copied system for one installed package by package: Tare's packages would be said
# to be missing, and GRUB's name, the computer's own certificate and Tare's sources left as they are. So the file is kept
# here the first time and put back the next, and that run is like the first.
keep_conf() {
	put_back=
	if [ -e "$install_conf" ]; then
		cp "$install_conf" "$kept_conf" || true
	elif [ -e "$kept_conf" ] && cp "$kept_conf" "$install_conf"; then
		put_back=1
		log 'The last step runs again: the system is one copied from the image, as before'
	fi
}

# What in-target does, with the script in the background and this shell alone talking to the installer: the
# script gets no way to answer it (no input, and descriptor 3 closed), so the two cannot mix their lines. This
# shell names each step of the setup as it starts, and moves the bar with it. The script's exit code is this
# one's.
late() {
	keep_conf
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
		firmware_from_pool
		firmware_from_installer
	fi
	if ! chroot_setup; then
		log 'Unable to prepare the new system: debian-late.sh did not run'
		# Put back by keep_conf, the file goes back to where it was kept: with it, apt in a system that may be finished
		# already would see none of its sources.
		[ -z "$put_back" ] || mv "$install_conf" "$kept_conf" || true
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
# happens to the build, so that the new system builds its own from then on. in-target is how the installer's own part
# builds it. One that cannot be built fails this part, which the installer notes in its log and goes on from: the new
# system then starts from the one it had. That is the initramfs that the installer built with the kernel or, from the
# system image, the image's own, which has no microcode and none of the tools that open an encrypted disk, LVM or RAID.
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
		log "The initramfs could not be built: the system starts from the one it had, the installer's own with the kernel or the system image's, without what the install added to it"
		exit 1
	fi
}

# Whether the computer has a graphics card of NVIDIA's: a PCI device of that maker (10de) and of the kind that
# drives a screen (03). Or the installer's answers say that it has, tare/nvidia-card, which is how the install
# test tries "key": a virtual machine has no such card.
nvidia_card() {
	for device in "$pci"/*; do
		[ "$(cat "$device/vendor" 2>/dev/null)" = 0x10de ] || continue
		case $(cat "$device/class" 2>/dev/null) in
		0x03*) return 0 ;;
		esac
	done
	[ "$(debconf-get tare/nvidia-card 2>/dev/null)" = true ]
}

# A command in the new system, with none of the installer's answers to read and no way to answer it, and in English:
# what mokutil says is read.
in_system() {
	chroot /target env LC_ALL=C "$@" </dev/null 3>&-
}

# Whether there is a key for the firmware to be asked to take, and the code to ask with, in $code. Where the
# firmware was asked already, by a run before this one, $again is set and the code is that run's. Each other end
# is a line in the installer's log. The key is DKMS's, which builds NVIDIA's driver on the computer and signs it: made
# here the way DKMS makes it, and where DKMS and Tare Store look for it, so that DKMS makes no other.
find_key() {
	code=
	again=
	case $(in_system mokutil --sb-state 2>&1) in
	*'SecureBoot enabled'*) ;;
	*)
		log "Secure Boot is not on: NVIDIA's driver needs no key enrolled on this computer"
		return 1
		;;
	esac
	if [ ! -s /target/var/lib/dkms/mok.key ] || [ ! -s /target/var/lib/dkms/mok.pub ]; then
		mkdir -p /target/var/lib/dkms || true
		in_system openssl req -new -x509 -nodes -days 36500 -subj '/CN=DKMS module signing key' -newkey rsa:2048 \
			-keyout /var/lib/dkms/mok.key -addext 'extendedKeyUsage=codeSigning' -outform DER \
			-out /var/lib/dkms/mok.pub >/dev/null 2>&1 || true
		if [ ! -s /target/var/lib/dkms/mok.key ] || [ ! -s /target/var/lib/dkms/mok.pub ]; then
			log "The key of NVIDIA's driver could not be made, with openssl in the new system: the firmware is not asked to take it"
			return 1
		fi
	fi
	# mokutil ends well for each of these, so its words are what tells them apart.
	state=$(in_system mokutil --test-key /var/lib/dkms/mok.pub 2>&1) || true
	case $state in
	*' is not enrolled') ;;
	*' is already in the enrollment request')
		code=$(cat "$key_code" 2>/dev/null) || code=
		if [ -n "$code" ]; then
			again=1
			return 0
		fi
		log "The firmware was asked to take the key of NVIDIA's driver before, with a code that is not known here: nothing is shown"
		return 1
		;;
	*' is already enrolled' | *' is already in db')
		log "The firmware knows the key of NVIDIA's driver already: nothing to ask"
		return 1
		;;
	*)
		log "mokutil does not say whether the firmware knows the key of NVIDIA's driver, so it is not asked: $state"
		return 1
		;;
	esac
	# Four digits, each 1 to 9, as Fedora's Software makes them: the screen that asks for the code reads every
	# keyboard as an American one, and those keys are where they are on all of them. The installer's own shell
	# may have no head that counts characters; the new system's has.
	code=$(chroot /target sh -c 'tr -dc 1-9 </dev/urandom | head -c 4' 3>&-) || code=
	case $code in
	[1-9][1-9][1-9][1-9]) ;;
	*)
		code=
		log "No code could be made: the firmware is not asked to take the key of NVIDIA's driver"
		return 1
		;;
	esac
}

# NVIDIA's driver is built on the computer by DKMS, and signed with a key made there. With Secure Boot on, the kernel
# loads it only once the firmware knows that key, and the firmware takes a key only from someone at the computer:
# mokutil hands it over with a code, and at the next start shim, the first boot loader, shows a blue screen that
# takes the key once the same code is typed there. Whoever installs the driver later has to restart for that
# screen. Here the restart comes anyway, so on a computer with a card of NVIDIA's the key is made and handed over
# now, and the driver, once installed, starts at its first restart. The driver itself is not installed.
# The code is shown by the installer, with what to choose on that screen, and is lined up to be shown before the
# firmware is asked: where it would not be, as with answers given beforehand that mark it as seen, nobody would
# have it, so the firmware is not asked. shim's screen goes after ten seconds, and the request with it: it is told
# to wait for someone. Whatever happens, the install goes on, and the installer's log has one line that says what.
driver_key() {
	if ! nvidia_card; then
		log "No graphics card of NVIDIA's: the firmware is not asked to take a driver's key"
		return 0
	fi
	if [ -z "${DEBIAN_HAS_FRONTEND:-}" ]; then
		log "No installer to show a code: the firmware is not asked to take the key of NVIDIA's driver"
		return 0
	fi
	# shellcheck disable=SC1091 # the installer's own libraries
	. /usr/share/debconf/confmodule
	# shellcheck disable=SC1091
	. /usr/lib/chroot-setup.sh
	if ! chroot_setup; then
		log "Unable to prepare the new system: the firmware is not asked to take the key of NVIDIA's driver"
		return 0
	fi
	if ! find_key; then
		chroot_cleanup
		return 0
	fi
	# shellcheck disable=SC2016 # the installer fills CODE in
	if ! printf '%s\n' 'Template: tare/driver-key' 'Type: note' 'Description: Write down this code: ${CODE}' \
		" This computer has a graphics card of NVIDIA's, and Secure Boot is on. NVIDIA's driver, should you install it, starts here only once the computer's firmware knows the key that the driver is signed with. The firmware asks at the next start, and takes the key with this code." \
		' .' \
		' Before Tare starts for the first time, a blue screen comes up, "Perform MOK management", in English, and waits. Choose "Enroll MOK", "Continue" and "Yes" there, type the code and press Enter, and choose "Reboot".' \
		' .' \
		' "Continue boot", the first line of that screen, leaves the key out: Tare starts as ever, and the driver asks again once it is installed.' \
		>"$templates.key" || ! db_x_loadtemplatefile "$templates.key" tare || ! db_subst tare/driver-key CODE "$code"; then
		chroot_cleanup
		log "The installer did not take the text that shows the code: the firmware is not asked to take the key of NVIDIA's driver"
		return 0
	fi
	# Shown once, it is shown again only when marked as not seen.
	[ -z "$again" ] || db_fset tare/driver-key seen false || true
	if ! db_input critical tare/driver-key; then
		db_subst tare/driver-key CODE '' || true
		chroot_cleanup
		log "The installer does not show the code, as where the answers given beforehand say it was seen: the firmware is not asked to take the key of NVIDIA's driver"
		return 0
	fi
	if [ -n "$again" ]; then
		log "The firmware has the key of NVIDIA's driver to take at the next start already: the code is shown again"
	elif reason=$(printf '%s\n%s\n' "$code" "$code" |
		chroot /target env LC_ALL=C mokutil --import /var/lib/dkms/mok.pub 2>&1 3>&-); then
		(umask 077 && printf '%s\n' "$code" >"$key_code") || true
		gone=
		in_system mokutil --timeout -1 >/dev/null 2>&1 ||
			gone=', on a screen that goes after ten seconds, as mokutil did not take the wait'
		log "The firmware was asked to take the key of NVIDIA's driver at the next start$gone: the code is shown"
	else
		# shellcheck disable=SC2119 # the installer's own function, with no arguments
		db_clear || true
		db_subst tare/driver-key CODE '' || true
		chroot_cleanup
		log "mokutil did not take the key of NVIDIA's driver: $(printf '%s\n' "$reason" | tail -n 1)"
		return 0
	fi
	chroot_cleanup
	# shellcheck disable=SC2119 # the installer's own function, with no arguments
	db_go || true
	# The installer keeps what it is given, and its answers go to the new system's log.
	db_subst tare/driver-key CODE '' || true
}

# In a shell of its own: the install goes on whatever happens there.
key() {
	(driver_key) || log "The step for the key of NVIDIA's driver ended with an error: the install goes on"
}

case ${1:-} in
early | network | copied | packages | late | sources | initramfs | key) "$1" ;;
connect | keyboard)
	"$@"
	;;
*)
	echo "usage: $0 early|keyboard|connect|network|copied|packages|late|sources|initramfs|key" >&2
	exit 2
	;;
esac
