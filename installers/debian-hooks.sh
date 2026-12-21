#!/bin/sh
# Linux Toolbox: what debian-preseed.cfg runs inside the Debian installer itself, in its small shell (BusyBox),
# with debian-late.sh and install.sh beside it in /linux-toolbox: from the installer image, or downloaded there
# by the answers.
#   early     as the installer starts (preseed/early_command): has the installer run "packages" below
#   network   before partitioning, once the network is set up (partman/early_command): with the system on the
#             disc, Debian's mirror is used only when it can be reached
#   packages  before the installer installs the software (a pre-pkgsel.d hook): GNOME without the apps the
#             toolbox leaves out
#   late      at the end (preseed/late_command): debian-late.sh in the new system, with "Setting up the
#             desktop..." under the installer's progress bar
# No set -u: the installer's own libraries, read below, test variables that are not set.
set -e
here=/linux-toolbox
hook=/usr/lib/pre-pkgsel.d/10linux-toolbox
templates=/tmp/linux-toolbox.templates
disc=/cdrom
downloads=$disc/linux-toolbox/downloads
# The image's own package pool, and the pin that puts it before Debian's mirror while the installer installs.
pool=$disc/linux-toolbox/pool
disc_pin=/target/etc/apt/preferences.d/linux-toolbox-disc.pref

log() {
	logger -t linux-toolbox "$1"
}

early() {
	mkdir -p "${hook%/*}"
	printf '%s\n' '#!/bin/sh' "exec sh $here/debian-hooks.sh packages" >"$hook"
	chmod 755 "$hook"
}

# An installer image with the system on it (build-debian-iso.sh) installs from the disc, and takes from
# Debian's mirror only what the disc does not have. The answers turn the mirror on; when it cannot be reached
# (no network, or no way out), the installer would stop at "Bad archive mirror", so it is turned off here and
# the whole install comes from the disc. Debian's own images, with the stable release on them, are left alone.
network() {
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

# The text under the progress bar of the installer's last stage: a text of our own, which the installer has to
# be given first. Starting a bar of our own would end the installer's, so only its text changes. Without our
# text, the installer's "Running ${SCRIPT}..." is the only one there with a part to fill in. The install goes
# on whatever happens here.
progress() {
	printf '%s\n' 'Template: linux-toolbox/progress/setup' 'Type: text' \
		'Description: Setting up the desktop...' >"$templates" || true
	if debconf-loadtemplate linux-toolbox "$templates" && db_progress INFO linux-toolbox/progress/setup; then
		return 0
	fi
	db_subst finish-install/progress/fallback SCRIPT 'the desktop setup' || true
	db_progress INFO finish-install/progress/fallback || true
}

# What in-target does: the script gets no way to answer the installer (no input, and descriptor 3 closed), so
# this shell alone talks to it. The script's exit code is this one's.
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
	progress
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
	code=0
	log-output -t linux-toolbox chroot /target env DEBIAN_FRONTEND=noninteractive \
		LINUX_TOOLBOX_COUNTRY="$country" sh /tmp/debian-late.sh </dev/null 3>&- || code=$?
	if [ -n "$disc_mounted" ]; then
		umount /target/media/cdrom || true
		rm -f /target/etc/apt/apt.conf.d/00linux-toolbox-disc
	fi
	# As the installer wrote it, for it to turn the disc's line off once it finishes.
	if [ -n "$disc_trusted" ]; then
		sed -i 's/^deb \[trusted=yes\] cdrom:/deb cdrom:/' /target/etc/apt/sources.list || true
	fi
	rm -rf /target/tmp/linux-toolbox-downloads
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
