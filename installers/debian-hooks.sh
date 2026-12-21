#!/bin/sh
# Linux Toolbox: what debian-preseed.cfg runs inside the Debian installer itself, in its small shell (BusyBox),
# with debian-late.sh and install.sh beside it in /linux-toolbox: from the installer image, or downloaded there
# by the answers.
#   early     as the installer starts (preseed/early_command): has the installer run "packages" below
#   packages  before the installer installs the software (a pre-pkgsel.d hook): GNOME without the apps the
#             toolbox leaves out
#   late      at the end (preseed/late_command): debian-late.sh in the new system, each step of the toolbox
#             named under the installer's progress bar
# No set -u: the installer's own libraries, read below, test variables that are not set.
set -e
here=/linux-toolbox
hook=/usr/lib/pre-pkgsel.d/10linux-toolbox
system_log=/target/var/log/linux-toolbox/system.log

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

# The text under the progress bar of the installer's last stage. Its "Running ${SCRIPT}..." text is the only
# one there with a part to fill in; starting a bar of our own would end the installer's.
progress() {
	db_subst finish-install/progress/fallback SCRIPT "$1" || true
	db_progress INFO finish-install/progress/fallback || true
}

# The newest step in the toolbox's log, as install.sh prints it after its INFO tag ("6/16 Firefox"), reworded.
current_step() {
	sed -n 's/^.*INFO[^]]*\][^ ]* \([0-9][0-9]*\)\/\([0-9][0-9]*\) \(.*\)$/Linux Toolbox: \3 (\1 of \2)/p' \
		"$system_log" 2>/dev/null | tail -n 1
}

# What in-target does, with the script in the background and this shell alone talking to the installer: the
# script gets no way to answer it (no input, and descriptor 3 closed), so the two cannot mix their lines.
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
	progress 'Linux Toolbox'
	log-output -t linux-toolbox chroot /target env DEBIAN_FRONTEND=noninteractive \
		LINUX_TOOLBOX_COUNTRY="$country" sh /tmp/debian-late.sh </dev/null 3>&- &
	pid=$!
	shown=
	while kill -0 "$pid" 2>/dev/null; do
		step=$(current_step)
		if [ -n "$step" ] && [ "$step" != "$shown" ]; then
			progress "$step"
			shown=$step
		fi
		sleep 2
	done
	code=0
	wait "$pid" || code=$?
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
