#!/bin/sh
# Linux Toolbox: what debian-preseed.cfg runs inside the Debian installer itself, in its small shell (BusyBox),
# with debian-late.sh and install.sh beside it in /linux-toolbox: from the installer image, or downloaded there
# by the answers.
#   early     as the installer starts (preseed/early_command): has the installer run "packages" below, and
#             gives it the texts that show under its progress bars meanwhile and at the end
#   network   before partitioning, once the network is set up (partman/early_command): with the system on the
#             disc, Debian's mirror is used only when it can be reached. The texts are given again
#   packages  before the installer installs the software (a pre-pkgsel.d hook): GNOME without the apps the
#             toolbox leaves out
#   late      at the end (preseed/late_command): debian-late.sh in the new system, with "Setting up the
#             desktop..." and then each step of the toolbox under the installer's progress bar
# No set -u: the installer's own libraries, read below, test variables that are not set.
set -e
here=/linux-toolbox
# The installer shows "Running NAME..." for a hook it has no text for, NAME being the file's name without its
# number: the name is one that reads well there, should the installer not take our text for it (load_texts).
hook=/usr/lib/pre-pkgsel.d/10desktop-packages
templates=/tmp/linux-toolbox.templates
# The toolbox's log in the new system, which names each of its steps as it starts.
system_log=/target/var/log/linux-toolbox/system.log
# The installer's last stage runs each file of this folder, and "late" from the one named here.
finish_parts=/usr/lib/finish-install.d
finish_part=07preseed
disc=/cdrom
downloads=$disc/linux-toolbox/downloads
# The image's own package pool, and the pin that puts it before Debian's mirror while the installer installs.
pool=$disc/linux-toolbox/pool
disc_pin=/target/etc/apt/preferences.d/linux-toolbox-disc.pref

log() {
	logger -t linux-toolbox "$1"
}

# The texts under the installer's progress bars, of our own: one for the hook above, which the installer looks
# for under the hook's name, and one for the end, with a part to fill in. The installer that is running has to be
# given them (X_LOADTEMPLATEFILE): debconf-loadtemplate writes them to a database it does not read again. Only
# from inside the installer, with its way to talk to it already set up: without one, its library would start an
# installer of its own, or wait for an answer that never comes.
load_texts() {
	[ -n "${DEBIAN_HAS_FRONTEND:-}" ] && [ -n "${DEBCONF_REDIR:-}" ] || return 1
	name=${hook##*/}
	# shellcheck disable=SC2016 # the installer fills TEXT in
	printf '%s\n' "Template: pkgsel/progress/${name#[0-9][0-9]}" 'Type: text' \
		"Description: Choosing the desktop's packages..." '' \
		'Template: linux-toolbox/progress/setup' 'Type: text' 'Description: ${TEXT}...' >"$templates" || return 1
	# shellcheck disable=SC1091 # the installer's own library
	. /usr/share/debconf/confmodule
	db_x_loadtemplatefile "$templates" linux-toolbox
}

early() {
	mkdir -p "${hook%/*}"
	printf '%s\n' '#!/bin/sh' "exec sh $here/debian-hooks.sh packages" >"$hook"
	chmod 755 "$hook"
	# In a shell of its own: the install goes on whatever happens to the texts.
	(load_texts) || log 'The installer did not take the texts for its progress bars: it shows its own'
}

# An installer image with the system on it (build-debian-iso.sh) installs from the disc, and takes from
# Debian's mirror only what the disc does not have. The answers turn the mirror on; when it cannot be reached
# (no network, or no way out), the installer would stop at "Bad archive mirror", so it is turned off here and
# the whole install comes from the disc. Debian's own images, with the stable release on them, are left alone.
network() {
	# The texts again, for the installer as it runs now: the one that started it may not have kept them.
	(load_texts) || true
	[ -e "$disc/.disk/base_installable" ] && [ -e "$pool" ] || return 0
	host=$(debconf-get mirror/http/hostname) || host=
	directory=$(debconf-get mirror/http/directory) || directory=
	suite=$(debconf-get mirror/suite) || suite=
	proxy=$(debconf-get mirror/http/proxy) || proxy=
	if [ -n "$host" ] && http_proxy=$proxy wget -q -T 15 -O /dev/null "http://$host$directory/dists/$suite/InRelease"; then
		log "Debian's mirror answers: it gives what the disc does not have"
	else
		debconf-set apt-setup/use_mirror false
		log "Debian's mirror cannot be reached: everything comes from the disc"
	fi
}

# debian-late.sh works the list out in the new system, from what Debian's GNOME packages ask for today, and
# keeps the apps left out from coming with them. The installer's software step then installs the list, after
# its own tasks. With no list, that step installs all of GNOME and debian-late.sh removes the apps at the end.
packages() {
	# From the image, the disc's packages come before the mirror's, newer ones included: the mirror gives only
	# what the disc does not have, and nothing is upgraded during the install. debian-late.sh takes the pin away
	# at the end.
	if [ -e "$pool" ]; then
		mkdir -p "${disc_pin%/*}"
		printf '%s\n' 'Package: *' 'Pin: release l=linux-toolbox-disc' 'Pin-Priority: 990' >"$disc_pin"
	fi
	cp "$here/debian-late.sh" /target/tmp/debian-late.sh
	if list=$(chroot /target sh /tmp/debian-late.sh packages) && [ -n "$list" ]; then
		debconf-set pkgsel/include "$list"
		log "GNOME without the apps left out: $(printf '%s\n' "$list" | wc -w) packages"
	else
		log 'No package list: all of GNOME is installed, and the apps left out are removed at the end'
	fi
}

# The text under the progress bar of the installer's last stage: "Setting up the desktop", and after it the
# step of the toolbox that runs ($1), once there is one. Starting a bar of our own would end the installer's, so
# only its text changes. Without our text (load_texts), the installer's "Running ${SCRIPT}..." is the only one
# there with a part to fill in. The install goes on whatever happens here.
progress() {
	if db_subst linux-toolbox/progress/setup TEXT "Setting up the desktop${1:+: $1}" &&
		db_progress INFO linux-toolbox/progress/setup; then
		return 0
	fi
	db_subst finish-install/progress/fallback SCRIPT "the desktop setup${1:+: $1}" || true
	db_progress INFO finish-install/progress/fallback || true
}

# The newest step in the toolbox's log, as install.sh prints it after its INFO tag ("6/11 Firefox"): its number,
# how many there are, and its name (6 11 Firefox).
current_step() {
	sed -n 's/^.*INFO[^]]*\][^ ]* \([0-9][0-9]*\)\/\([0-9][0-9]*\) \(.*\)$/\1 \2 \3/p' \
		"$system_log" 2>/dev/null | tail -n 1
}

# The bar itself. The installer's last stage has one bar for all its parts, a step for each, so it would stand
# still for the whole of the toolbox's run, which is most of that stage's time. While the toolbox runs, the bar
# is ours, under the installer's own title: it starts again from nothing and goes to 100, five for what
# debian-late.sh does first and the rest shared among the toolbox's steps. Then the installer gets its bar back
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

# What in-target does, with the script in the background and this shell alone talking to the installer: the
# script gets no way to answer it (no input, and descriptor 3 closed), so the two cannot mix their lines. This
# shell names each step of the toolbox as it starts, and moves the bar with it. The script's exit code is this
# one's.
late() {
	country=$(debconf-get debian-installer/country) || country=
	cp "$here/debian-late.sh" /target/tmp/debian-late.sh
	cp "$here/install.sh" /target/tmp/linux-toolbox-install.sh
	# shellcheck disable=SC1091 # the installer's own libraries
	. /usr/share/debconf/confmodule
	# shellcheck disable=SC1091
	. /usr/lib/chroot-setup.sh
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
	# Tare's mark for the boot screen, from the installer image: debian-late.sh makes the boot screen with it.
	if [ -s "$here/tare-boot.png" ]; then
		cp "$here/tare-boot.png" /target/tmp/linux-toolbox-boot.png || true
	fi
	# The image's downloads (build-debian-iso.sh), for the toolbox to take in place of the network. They are
	# on the installation disc, not in the installer's own memory; without them it downloads as ever.
	if [ -d "$downloads" ]; then
		cp -R "$downloads" /target/tmp/linux-toolbox-downloads || rm -rf /target/tmp/linux-toolbox-downloads
	fi
	# Mozilla's and GitHub's package lists and the packages the toolbox takes from them (Firefox, gh), as apt
	# keeps them once it has downloaded them: apt then installs those from here, with no network, and still
	# knows them as Mozilla's and GitHub's. With the network, apt updates the lists as ever.
	if [ -d "$disc/linux-toolbox/apt" ]; then
		cp "$disc"/linux-toolbox/apt/lists/* /target/var/lib/apt/lists/ || true
		cp "$disc"/linux-toolbox/apt/archives/*.deb /target/var/cache/apt/archives/ || true
	fi
	# apt in the new system has the disc as a source, read at /media/cdrom (the installer's 00CDMountPoint): the
	# installer's own disc goes there while the toolbox runs, and apt is told not to mount it itself.
	disc_mounted=
	disc_trusted=
	if [ -e "$pool" ]; then
		# apt-cdrom keeps the disc's package index but not its Release, which is not signed, and apt-get update
		# then fails on the disc. The Release goes beside the index, under the name apt gives it there, and
		# with it the disc's label for its pin; the disc's line is marked trusted while the toolbox runs.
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
			echo 'APT::CDROM::NoMount "true";' >/target/etc/apt/apt.conf.d/00linux-toolbox-disc
		else
			log 'The installation disc could not be shown to the new system: its packages come from the network'
		fi
	fi
	log-output -t linux-toolbox chroot /target env DEBIAN_FRONTEND=noninteractive \
		LINUX_TOOLBOX_COUNTRY="$country" sh /tmp/debian-late.sh </dev/null 3>&- &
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
		rm -f /target/etc/apt/apt.conf.d/00linux-toolbox-disc
	fi
	# As the installer wrote it, for it to turn the disc's line off once it finishes.
	if [ -n "$disc_trusted" ]; then
		sed -i 's/^deb \[trusted=yes\] cdrom:/deb cdrom:/' /target/etc/apt/sources.list || true
	fi
	rm -rf /target/tmp/linux-toolbox-downloads /target/tmp/linux-toolbox-boot.png
	chroot_cleanup
	exit "$code"
}

case ${1:-} in
early | network | packages | late) "$1" ;;
*)
	echo "usage: $0 early|network|packages|late" >&2
	exit 2
	;;
esac
