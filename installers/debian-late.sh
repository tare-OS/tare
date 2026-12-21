#!/bin/sh
# Linux Toolbox: the Debian installer runs this at the end of an install from debian-preseed.cfg (debian-hooks.sh
# late), as root inside the new system, with the release's install.sh beside it in /tmp. Before it installs the
# software, the installer asks it for GNOME's packages without the apps the toolbox leaves out (debian-hooks.sh
# packages): debian-late.sh packages.
set -eu
toolbox=/usr/local/share/linux-toolbox/install.sh
# While the installer installs the software, this keeps the apps left out from coming with another package.
pin=/etc/apt/preferences.d/linux-toolbox-installer.pref
first_login=/usr/local/libexec/linux-toolbox/first-login
first_boot=/usr/local/libexec/linux-toolbox/first-boot

# The apps of Debian's GNOME that the toolbox leaves out: mail, contacts and calendar, the Help app and its
# documents, the Orca screen reader, and small utilities. Connections stays. Tecla, the on-screen keyboard,
# stays too: GNOME Shell depends on it.
leave_out='evolution evolution-plugins gnome-contacts gnome-calendar yelp gnome-user-docs orca'
leave_out="$leave_out gnome-weather gnome-maps gnome-clocks gnome-characters gnome-tour"

installed() {
	dpkg-query -W -f='${db:Status-Abbrev}' "$1" 2>/dev/null | grep -q '^ii'
}

# Two packages that only those apps ask for, and that stay: the color emoji font (from Characters), and Geoclue,
# the location service of GNOME's automatic time zone and Night Light (from Weather, Maps and Clocks).
wanted='fonts-noto-color-emoji geoclue-2.0'

# The apps are parts of gnome-core, and gnome asks for gnome-core and Evolution. So GNOME without them is what
# the two ask for, package by package, and neither of the two. Of a choice (firefox-esr | firefox | ...), the
# first, as apt takes it.
gnome_packages() {
	LC_ALL=C apt-cache depends gnome gnome-core | awk -v skip=" gnome gnome-core $leave_out " '
		$1 !~ /^[|]?(Depends|Recommends):$/ { next }
		{
			first = !choice
			choice = ($1 ~ /^[|]/)
			if (first && $2 !~ /^</ && !index(skip, " " $2 " ") && !seen[$2]++) print $2
		}'
}

# For the installer, before it installs the software: the list, on one line. The apps left out, gnome and
# gnome-core are pinned out meanwhile, so the installer's own GNOME task installs without them (it only
# recommends the two), and no package that recommends one of the apps brings it. A trial run of apt comes first:
# when it fails (a package of the list is gone, or one now needs an app left out), there is no list and no pin,
# the installer installs all of GNOME, and the apps are removed below, at the end.
if [ "${1:-}" = packages ]; then
	list=$(gnome_packages | tr '\n' ' ')
	[ -n "$list" ]
	list="$list$wanted"
	printf 'Package: gnome gnome-core %s\nPin: release *\nPin-Priority: -1\n' "$leave_out" >"$pin"
	# shellcheck disable=SC2086 # one word per package
	if ! apt-get -s -q -y install task-desktop task-gnome-desktop $list >/dev/null; then
		rm -f "$pin"
		exit 1
	fi
	printf '%s\n' "$list"
	exit 0
fi
rm -f "$pin"

# Installed whole, the apps come with gnome-core, which apt removes along with them. Everything else gnome-core
# brings is marked as installed on purpose first, so that apt's autoremove (the toolbox's system upgrade runs it)
# keeps GNOME. So are the two above.
keep=
for package in $wanted; do
	if installed "$package"; then
		keep="$keep $package"
	fi
done
for package in $(LC_ALL=C apt-cache depends gnome-core | awk '$1 ~ /^[|]?(Depends|Recommends):$/ && $2 !~ /^</ {print $2}'); do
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

# The UTF-8 locale of a country, by its code (PT gives pt_PT.UTF-8), from the list of the locales Debian has.
# A country with several gives the one of its main language: named here where that is not the language with the
# country's own code (de for DE, but nl for BE).
formats_locale() {
	case $1 in
	CA | GB | IE | NZ | PH | SG | US | ZA) main=en ;;
	BE) main='nl' ;;
	CH) main=de ;;
	CY) main=el ;;
	DK) main=da ;;
	HK) main=zh ;;
	IN) main=hi ;;
	LU) main=fr ;;
	NO) main=nb ;;
	SE) main=sv ;;
	UA) main=uk ;;
	*) main=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]') ;;
	esac
	[ ! -r /usr/share/i18n/SUPPORTED ] || awk -v country="$1" -v main="$main" '
		$2 != "UTF-8" || $1 ~ /@/ { next }
		{
			name = $1
			sub(/\.UTF-8$/, "", name)
			if (split(name, part, "_") != 2 || part[2] != country) next
			if (part[1] == main) best = $1
			else if (other == "") other = $1
		}
		END { print (best != "" ? best : other) }' /usr/share/i18n/SUPPORTED
}

# The language is the one chosen in the installer, which wrote its locale to /etc/default/locale. Where that is
# the locale of another country than the one chosen (English in Portugal is en_US), dates, numbers, currency,
# paper size and units take the chosen country's (pt_PT), as Formats does in GNOME's settings. debian-hooks.sh
# passes the country. Debian's locales-all, which GNOME recommends, has every locale; without it the locale is
# made here.
country=${LINUX_TOOLBOX_COUNTRY:-}
# shellcheck disable=SC1091 # a file of the new system
language=$(. /etc/default/locale 2>/dev/null && printf '%s' "${LANG:-}") || language=
formats=
case $language in
'' | C | C.* | POSIX | *_"$country" | *_"$country"[.@]*) ;;
*) [ -z "$country" ] || formats=$(formats_locale "$country") ;;
esac
if [ -n "$formats" ]; then
	if ! locale -a 2>/dev/null | grep -qxF "$(printf '%s' "$formats" | sed 's/\.UTF-8$/.utf8/')" &&
		command -v locale-gen >/dev/null; then
		printf '%s UTF-8\n' "$formats" >>/etc/locale.gen
		locale-gen >/dev/null
	fi
	update-locale LC_NUMERIC="$formats" LC_TIME="$formats" LC_MONETARY="$formats" LC_PAPER="$formats" \
		LC_MEASUREMENT="$formats" LC_NAME="$formats" LC_ADDRESS="$formats" LC_TELEPHONE="$formats"
fi

# The toolbox: its system part now, as root, and once more at the first start, for what cannot run inside the
# installer; its user part at each user's first login, as that user, with the same install.sh. Git setup asks
# questions, so it waits for a run of install.sh by hand.
install -Dm644 /tmp/linux-toolbox-install.sh "$toolbox"
rm -f /tmp/linux-toolbox-install.sh
mkdir -p "${first_login%/*}"
cat >"$first_login" <<EOF
#!/bin/sh
# Linux Toolbox: the user part of the setup, once, at your first login after the automated Debian install
# (written by debian-late.sh). /etc/xdg/autostart/linux-toolbox-first-login.desktop starts it.
state=\${XDG_STATE_HOME:-\$HOME/.local/state}/linux-toolbox
[ ! -e "\$state/first-login-done" ] || exit 0
mkdir -p "\$state"
notify() {
	gdbus call --session --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications \\
		--method org.freedesktop.Notifications.Notify 'Linux Toolbox' 0 '' "\$1" "\$2" '[]' '{}' 0 >/dev/null 2>&1 || true
}
[ ! -e /var/log/linux-toolbox/first-boot.failed ] ||
	notify 'System setup did not finish' 'See /var/log/linux-toolbox/first-boot.log, then run install.sh again.'
notify 'Finishing the setup' 'Your settings, extensions and tools are being set up. This takes a few minutes.'
if LINUX_TOOLBOX_PART=user LINUX_TOOLBOX_ENVIRONMENT=desktop LINUX_TOOLBOX_SCOPE=full \\
	bash $toolbox >"\$state/first-login.log" 2>&1 </dev/null; then
	touch "\$state/first-login-done"
	notify 'Setup finished' 'Log out and back in to start the GNOME extensions. To sign in to GitHub, run install.sh with Git setup ticked.'
else
	notify 'Setup did not finish' "See \$state/first-login.log. It tries again at your next login."
fi
EOF
chmod 755 "$first_login"
cat >/etc/xdg/autostart/linux-toolbox-first-login.desktop <<EOF
[Desktop Entry]
Type=Application
Name=Linux Toolbox first-login setup
Exec=$first_login
OnlyShowIn=GNOME;
NoDisplay=true
X-GNOME-Autostart-Delay=5
EOF
# The system part once more at the first start, before the login screen: inside the installer, Linux does not let
# Flatpak set up the sandbox that Software Next needs. Steps that are done already pass quickly.
cat >"$first_boot" <<EOF
#!/bin/sh
# Linux Toolbox: the system part of the setup once more, at the first start after the automated Debian install
# (written by debian-late.sh), for what cannot run inside the installer. linux-toolbox-first-boot.service starts
# it, once, before the login screen; a failure is left for the first login to report.
systemctl disable linux-toolbox-first-boot.service 2>/dev/null || true
plymouth display-message --text='Finishing the setup...' 2>/dev/null || true
if LINUX_TOOLBOX_PART=system LINUX_TOOLBOX_ENVIRONMENT=desktop LINUX_TOOLBOX_SCOPE=full \\
	bash $toolbox >/var/log/linux-toolbox/first-boot.log 2>&1 </dev/null; then
	rm -f /var/log/linux-toolbox/first-boot.failed
else
	touch /var/log/linux-toolbox/first-boot.failed
fi
EOF
chmod 755 "$first_boot"
cat >/etc/systemd/system/linux-toolbox-first-boot.service <<EOF
[Unit]
Description=Linux Toolbox: finish the system setup after the automated install
Wants=network-online.target
After=network-online.target
Before=display-manager.service

[Service]
Type=oneshot
# A service has no HOME, which install.sh needs.
Environment=HOME=/root
ExecStart=$first_boot
TimeoutStartSec=30min

[Install]
WantedBy=multi-user.target
EOF
systemctl enable linux-toolbox-first-boot.service
mkdir -p /var/log/linux-toolbox
LINUX_TOOLBOX_PART=system LINUX_TOOLBOX_ENVIRONMENT=desktop LINUX_TOOLBOX_SCOPE=full \
	bash "$toolbox" >/var/log/linux-toolbox/system.log 2>&1 </dev/null

rm -f -- "$0"
