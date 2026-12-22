#!/bin/sh
# Tare: the Debian installer runs this at the end of an install from debian-preseed.cfg (debian-hooks.sh
# late), as root inside the new system, with the desktop setup, install.sh, beside it in /tmp. Before it installs the
# software, the installer asks it for GNOME's packages without the apps Tare leaves out (debian-hooks.sh
# packages): debian-late.sh packages.
set -eu
setup=/usr/local/share/tare/install.sh
# While the installer installs the software, this keeps the apps left out from coming with another package.
# build-debian-iso.sh asks for the list too, with apt's settings of its own (APT_CONFIG), and the pin among them.
pin=${TARE_INSTALLER_PIN:-/etc/apt/preferences.d/tare-installer.pref}
# From the installer image, the pin that puts the disc's packages before every other source (debian-hooks.sh).
disc_pin=/etc/apt/preferences.d/tare-disc.pref
# From the installer image, debian-hooks.sh put the image's downloads here: the keys below and the setup take
# what they have of them in place of the network (fetch_url).
if [ -d /tmp/tare-downloads ]; then
	export TARE_DOWNLOADS=/tmp/tare-downloads
fi

# The apps of Debian's GNOME that Tare leaves out: mail, contacts and calendar, the Help app and its
# documents, the Orca screen reader, small utilities, Tweaks, and Firefox ESR and GNOME Web, in whose place the setup
# installs Mozilla's Firefox. Alacritty too, a second terminal beside GNOME's Ptyxis. Connections stays. Tecla,
# the on-screen keyboard, stays too: GNOME Shell depends on it.
leave_out='evolution evolution-plugins gnome-contacts gnome-calendar yelp gnome-user-docs orca'
leave_out="$leave_out gnome-weather gnome-maps gnome-clocks gnome-characters gnome-tour gnome-tweaks firefox-esr"
leave_out="$leave_out epiphany-browser alacritty"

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
# Every other terminal and graphical browser is pinned out with them. Ptyxis comes with the list, after tasksel's
# own run of apt, and Firefox only with the setup: meanwhile a package that recommends any terminal
# (x-terminal-emulator: libfile-desktopentry-perl) or a choice of browsers (the LibreOffice help: firefox-esr |
# epiphany-browser | konqueror | ...) would get the next one apt finds. Text browsers (www-browser) stay.
other_apps() {
	for virtual in x-terminal-emulator x-www-browser gnome-www-browser; do
		LC_ALL=C apt-cache showpkg "$virtual" | sed -n '/^Reverse Provides:/,$p' | awk 'NR > 1 && NF {print $1}'
	done | awk -v skip=" ptyxis $leave_out " '!index(skip, " " $1 " ") && !seen[$1]++'
	echo konqueror
}
if [ "${1:-}" = packages ]; then
	list=$(gnome_packages | tr '\n' ' ')
	[ -n "$list" ]
	list="$list$wanted"
	others=$(other_apps | tr '\n' ' ')
	printf 'Package: gnome gnome-core %s %s\nPin: release *\nPin-Priority: -1\n' "$leave_out" "${others% }" >"$pin"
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
# brings is marked as installed on purpose first, so that apt's autoremove keeps GNOME. So are the two above.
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
country=${TARE_COUNTRY:-}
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

# VS Code is offered and not installed. It gets Microsoft's signing key and apt source, and, as that repository has no
# app catalogue, without which Software shows no app of it, one of its own among the system's catalogues in
# /var/lib. Software names an app's source after its catalogue's origin, so the origin is the repository's address.
# The catalogue says only what the package says of itself (its description and AppStream file, without its
# screenshot, whose address is gone), and its icon is the package's own, at 128x128, where Software looks for that
# origin's icons. Reviews are not the setup's: Software asks GNOME's review server (ODRS) for those of the app's ID,
# as it does for every app. When the key cannot be downloaded, or is not Microsoft's, the app is left out, and the
# install goes on.
apt_helper=/usr/lib/apt/apt-helper
catalogs=/var/lib/swcatalog
microsoft_key=/etc/apt/keyrings/packages.microsoft.asc

# fetch_key URL FILE FINGERPRINT: the key, when it has the fingerprint.
fetch_key() {
	[ ! -s "$2" ] || return 0
	work=$(mktemp -d) || return 1
	# From the installer image, the key is among its downloads, under the SHA-256 of its address (fetch_url).
	saved=${TARE_DOWNLOADS:-/nonexistent}/$(printf '%s' "$1" | sha256sum | cut -d' ' -f1)
	if { cp "$saved" "$work/key" 2>/dev/null || "$apt_helper" download-file "$1" "$work/key" >/dev/null 2>&1; } &&
		gpg --homedir "$work" --with-colons --show-keys "$work/key" 2>/dev/null |
		awk -F: -v want="$3" '$1 == "fpr" && $10 == want {found = 1} END {exit !found}'; then
		install -D -m 644 "$work/key" "$2"
		rm -rf -- "$work"
		return 0
	fi
	rm -rf -- "$work"
	return 1
}

# The icon, from the package: its /usr/share/pixmaps/vscode.png made 128x128.
vscode_icon() {
	cat <<'ICON'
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
ICON
}

offer_vscode() {
	command -v gpg >/dev/null || DEBIAN_FRONTEND=noninteractive apt-get install -y -q gnupg >/dev/null || return 1
	fetch_key https://packages.microsoft.com/keys/microsoft.asc "$microsoft_key" \
		BC528686B50D79E339D3721CEB3E94ADBE1229CF || return 1
	printf '%s\n' 'Types: deb' 'URIs: https://packages.microsoft.com/repos/code' 'Suites: stable' 'Components: main' \
		"Architectures: $(dpkg --print-architecture)" "Signed-By: $microsoft_key" \
		>/etc/apt/sources.list.d/vscode.sources || return 1
	# Otherwise the package adds a vscode.list of its own when it is installed, the same source twice.
	echo 'code code/add-microsoft-repo boolean false' | debconf-set-selections || return 1
	mkdir -p "$catalogs/xml" "$catalogs/icons/packages.microsoft.com/128x128" || return 1
	vscode_icon | base64 -d >"$catalogs/icons/packages.microsoft.com/128x128/com.microsoft.VSCode.png" || return 1
	cat >"$catalogs/xml/packages.microsoft.com.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<components version="1.0" origin="packages.microsoft.com">
  <component type="desktop-application">
    <id>com.microsoft.VSCode.desktop</id>
    <pkgname>code</pkgname>
    <name>Visual Studio Code</name>
    <summary>Code editing. Redefined.</summary>
    <description>
      <p>Visual Studio Code is a new choice of tool that combines the simplicity of a code editor with what developers need for the core edit-build-debug cycle.</p>
    </description>
    <developer id="com.microsoft"><name>Microsoft</name></developer>
    <project_license>LicenseRef-proprietary</project_license>
    <url type="homepage">https://code.visualstudio.com</url>
    <launchable type="desktop-id">com.microsoft.VSCode.desktop</launchable>
    <icon type="cached" width="128" height="128">com.microsoft.VSCode.png</icon>
    <categories>
      <category>TextEditor</category>
      <category>Development</category>
      <category>IDE</category>
    </categories>
    <keywords>
      <keyword>vscode</keyword>
    </keywords>
  </component>
</components>
EOF
}

offer_vscode ||
	echo 'debian-late: VS Code is not offered in Software: its key, source or catalogue could not be written' >&2

# NumLock is on at the login screen and at a first login, where GNOME starts with it off. For every user it is a
# default in a system database of Tare's own, where the setup below puts the rest of the desktop's settings, and
# GNOME goes on remembering the state each user leaves it in. The login screen reads a database of its own, which
# GDM makes anew from this folder each time it starts. Text consoles and the prompt for a disk's password keep
# the state the computer starts with.
numlock='[org/gnome/desktop/peripherals/keyboard]
numlock-state=true'
mkdir -p /etc/dconf/db/tare.d /etc/dconf/profile
printf '%s\n' '# Written by Tare (debian-late.sh): NumLock on. Your own setting wins.' "$numlock" \
	>/etc/dconf/db/tare.d/10-numlock
# Power, beside it: the screen blanks after 15 minutes idle, not GNOME's 5, and the computer does not suspend by
# itself while plugged in. On battery it still suspends after 15 minutes, GNOME's own default. The login screen
# does not suspend on mains power either, so a computer left there stays reachable.
no_ac_suspend='[org/gnome/settings-daemon/plugins/power]
sleep-inactive-ac-type='"'nothing'"
printf '%s\n' '# Written by Tare (debian-late.sh): screen blank after 15 minutes, no suspend when plugged in.' \
	'# Your own setting wins.' '[org/gnome/desktop/session]' 'idle-delay=uint32 900' '' "$no_ac_suspend" \
	>/etc/dconf/db/tare.d/20-power
[ -e /etc/dconf/profile/user ] || echo user-db:user >/etc/dconf/profile/user
grep -Fqx system-db:tare /etc/dconf/profile/user || echo system-db:tare >>/etc/dconf/profile/user
! command -v dconf >/dev/null || dconf update /etc/dconf/db
if [ -d /usr/share/gdm/dconf ]; then
	printf '%s\n' '# Written by Tare (debian-late.sh): NumLock on and no suspend when plugged in at the login screen.' \
		"$numlock" '' "$no_ac_suspend" >/usr/share/gdm/dconf/95-tare
fi

# Tare's boot screen, from the installer image, whose mark debian-hooks.sh put in /tmp: a Plymouth theme of its
# own, tare, set here: the setup's boot step then finds it and leaves it. It is Plymouth's spinner, with its pictures,
# and Tare's mark in brass as its watermark: at the foot of the screen under the maker's logo, where the firmware
# has one, and in the middle of the screen where it has none (a virtual machine, a BIOS). With bgrt, Debian's
# initramfs hook puts Debian's own logo at the foot, as it does for any such theme with no watermark.png.
boot_mark=/tmp/tare-boot.png
themes=/usr/share/plymouth/themes
if [ -s "$boot_mark" ]; then
	[ -e "$themes/spinner/throbber-0001.png" ] ||
		DEBIAN_FRONTEND=noninteractive apt-get install -y -q plymouth plymouth-themes >/dev/null || true
	if [ -e "$themes/spinner/throbber-0001.png" ]; then
		firmware_logo=false
		mark_height=.45
		if [ -e /sys/firmware/acpi/bgrt/image ]; then
			firmware_logo=true
			mark_height=.96
		fi
		mkdir -p "$themes/tare"
		cp "$themes"/spinner/*.png "$themes/tare/"
		install -m 644 "$boot_mark" "$themes/tare/watermark.png"
		cat >"$themes/tare/tare.plymouth" <<EOF
# Written by Tare (debian-late.sh): Plymouth's spinner with Tare's mark.
[Plymouth Theme]
Name=Tare
Description=Plymouth's spinner with Tare's mark
ModuleName=two-step

[two-step]
Font=Cantarell 12
TitleFont=Cantarell Light 30
ImageDir=$themes/tare
DialogHorizontalAlignment=.5
DialogVerticalAlignment=.382
TitleHorizontalAlignment=.5
TitleVerticalAlignment=.382
HorizontalAlignment=.5
VerticalAlignment=.7
WatermarkHorizontalAlignment=.5
WatermarkVerticalAlignment=$mark_height
Transition=none
TransitionDuration=0.0
BackgroundStartColor=0x000000
BackgroundEndColor=0x000000
ProgressBarBackgroundColor=0x606060
ProgressBarForegroundColor=0xe5a50a
DialogClearsFirmwareBackground=true
MessageBelowAnimation=true

[boot-up]
UseEndAnimation=false
UseFirmwareBackground=$firmware_logo

[shutdown]
UseEndAnimation=false
UseFirmwareBackground=$firmware_logo

[reboot]
UseEndAnimation=false
UseFirmwareBackground=$firmware_logo

[updates]
SuppressMessages=true
ProgressBarShowPercentComplete=true
UseProgressBar=true
Title=Installing Updates...
SubTitle=Do not turn off your computer

[system-upgrade]
SuppressMessages=true
ProgressBarShowPercentComplete=true
UseProgressBar=true
Title=Upgrading System...
SubTitle=Do not turn off your computer

[firmware-upgrade]
SuppressMessages=true
ProgressBarShowPercentComplete=true
UseProgressBar=true
Title=Upgrading Firmware...
SubTitle=Do not turn off your computer
EOF
		# -R also puts it in the initramfs, which shows it.
		plymouth-set-default-theme -R tare >/dev/null ||
			echo "debian-late: Tare's boot screen could not be set" >&2
	fi
	rm -f "$boot_mark"
fi

# The setup, install.sh, as root: the programs and the settings of the desktop, as the defaults of every user, so
# nothing is left for a login or the first start to do. It stays in the new system, to be run again by hand.
install -Dm644 /tmp/tare-install.sh "$setup"
rm -f /tmp/tare-install.sh
mkdir -p /var/log/tare
code=0
HOME=/root bash "$setup" >/var/log/tare/system.log 2>&1 </dev/null || code=$?

# From the installer image, the system was installed from the disc alone (debian-hooks.sh); from now on,
# updates come from Debian's mirror. Such an install has no mirror in its sources yet: Debian's, as the
# installer writes them, with the security updates and the release updates. The installer then switches the
# disc off as a source.
rm -f "$disc_pin"
if ! grep -Eqs '^deb https?://' /etc/apt/sources.list; then
	codename=$(sed -n 's/^VERSION_CODENAME=//p' /etc/os-release 2>/dev/null || true)
	codename=${codename:-testing}
	printf '%s\n' '' "deb http://deb.debian.org/debian $codename main non-free-firmware" \
		"deb http://security.debian.org/debian-security $codename-security main non-free-firmware" \
		"deb http://deb.debian.org/debian $codename-updates main non-free-firmware" >>/etc/apt/sources.list
fi

rm -f -- "$0"
# The setup's own exit code is the script's.
(exit "$code")
