#!/bin/sh
# Linux Toolbox: the Debian installer runs this at the end of an install from debian-preseed.cfg
# (preseed/late_command), as root inside the new system.
set -eu

# The apps of Debian's GNOME that the toolbox leaves out: mail, contacts and calendar, the Help app and its
# documents, the Orca screen reader, and small utilities. Connections stays. Tecla, the on-screen keyboard,
# stays too: GNOME Shell depends on it.
leave_out='evolution gnome-contacts gnome-calendar yelp gnome-user-docs orca'
leave_out="$leave_out gnome-weather gnome-maps gnome-clocks gnome-characters gnome-tour"

installed() {
	dpkg-query -W -f='${db:Status-Abbrev}' "$1" 2>/dev/null | grep -q '^ii'
}

# They come with gnome-core, which apt removes along with them. Everything else gnome-core brings is marked as
# installed on purpose first, so that apt's autoremove (the toolbox's system upgrade runs it) keeps GNOME. So are
# two that only those apps ask for: the color emoji font (from Characters), and Geoclue, the location service of
# GNOME's automatic time zone and Night Light (from Weather, Maps and Clocks).
keep=
for package in fonts-noto-color-emoji geoclue-2.0; do
	if installed "$package"; then
		keep="$keep $package"
	fi
done
for package in $(apt-cache depends gnome-core | awk '$1 ~ /^[|]?(Depends|Recommends):$/ && $2 !~ /^</ {print $2}'); do
	case " $leave_out " in
	*" $package "*) continue ;;
	esac
	if installed "$package"; then
		keep="$keep $package"
	fi
done
remove=
for package in $leave_out; do
	if installed "$package"; then
		remove="$remove $package"
	fi
done
if [ -n "$keep" ]; then
	# shellcheck disable=SC2086 # one word per package
	apt-mark manual $keep >/dev/null
fi
if [ -n "$remove" ]; then
	# shellcheck disable=SC2086
	DEBIAN_FRONTEND=noninteractive apt-get purge -y $remove
	DEBIAN_FRONTEND=noninteractive apt-get autoremove --purge -y
fi

# English, with Portuguese dates, numbers, currency, paper size and units.
formats=pt_PT.UTF-8
update-locale LANG=en_US.UTF-8 LANGUAGE=en_US:en LC_NUMERIC=$formats LC_TIME=$formats LC_MONETARY=$formats \
	LC_PAPER=$formats LC_MEASUREMENT=$formats LC_NAME=$formats LC_ADDRESS=$formats LC_TELEPHONE=$formats

rm -f -- "$0"
