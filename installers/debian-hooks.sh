#!/bin/sh
# Linux Toolbox: what debian-preseed.cfg runs inside the Debian installer itself, in its small shell (BusyBox),
# with debian-late.sh and install.sh beside it in /linux-toolbox: from the installer image, or downloaded there
# by the answers.
#   early     as the installer starts (preseed/early_command): has the installer run "packages" below
#   packages  before the installer installs the software (a pre-pkgsel.d hook): GNOME without the apps the
#             toolbox leaves out
#   late      at the end (preseed/late_command): debian-late.sh in the new system, with "Setting up the
#             desktop..." under the installer's progress bar
# No set -u: the installer's own libraries, read below, test variables that are not set.
set -e
here=/linux-toolbox
hook=/usr/lib/pre-pkgsel.d/10linux-toolbox
templates=/tmp/linux-toolbox.templates
downloads=/cdrom/linux-toolbox/downloads

log() {
	logger -t linux-toolbox "$1"
}

early() {
	mkdir -p "${hook%/*}"
	printf '%s\n' '#!/bin/sh' "exec sh $here/debian-hooks.sh packages" >"$hook"
	chmod 755 "$hook"
}

# debian-late.sh works the list out in the new system, from what Debian's GNOME packages ask for today, and
# keeps the apps left out from coming with them. The installer's software step then installs the list, after
# its own tasks. With no list, that step installs all of GNOME and debian-late.sh removes the apps at the end.
packages() {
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
	code=0
	log-output -t linux-toolbox chroot /target env DEBIAN_FRONTEND=noninteractive \
		LINUX_TOOLBOX_COUNTRY="$country" sh /tmp/debian-late.sh </dev/null 3>&- || code=$?
	rm -rf /target/tmp/linux-toolbox-downloads
	chroot_cleanup
	exit "$code"
}

case ${1:-} in
early | packages | late) "$1" ;;
*)
	echo "usage: $0 early|packages|late" >&2
	exit 2
	;;
esac
