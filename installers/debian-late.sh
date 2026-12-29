#!/bin/sh
# Tare: the Debian installer runs this at the end of an install from debian-preseed.cfg (debian-hooks.sh
# late), as root inside the new system, with the desktop setup, install.sh, beside it in /tmp, and Tare's own
# packages in /tmp/tare-packages. Before it installs the software, the installer asks it for GNOME's packages
# without the apps Tare leaves out (debian-hooks.sh packages): debian-late.sh packages.
set -eu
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
# the on-screen keyboard, stays too: GNOME Shell depends on it. GNOME's own wallpapers are left out with the apps:
# they are large, and Tare's wallpaper and Debian's are there. So is GNOME Software, with its plugins: Tare Store,
# the package tare-store below, takes its place and provides its names.
leave_out='evolution evolution-plugins gnome-contacts gnome-calendar yelp gnome-user-docs orca'
leave_out="$leave_out gnome-weather gnome-maps gnome-clocks gnome-characters gnome-tour gnome-tweaks firefox-esr"
leave_out="$leave_out epiphany-browser alacritty gnome-backgrounds"
leave_out="$leave_out gnome-software gnome-software-common gnome-software-plugin-deb gnome-software-plugin-flatpak"
leave_out="$leave_out gnome-software-plugin-fwupd"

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
# app catalogue, without which Tare Store shows no app of it, one of its own among the system's catalogues in
# /usr/share: not in /var/lib/swcatalog, whose icons AppStream empties whenever apt brings a newer catalogue.
# The store names an app's source after its catalogue's origin, so the origin is the repository's address.
# The catalogue says only what the package says of itself (its description and AppStream file, without its
# screenshot, whose address is gone), and its icon is the package's own, at 128x128, where the store looks for that
# origin's icons. Reviews are not the setup's: the store asks GNOME's review server (ODRS) for those of the app's ID,
# as it does for every app. When the key cannot be downloaded, or is not Microsoft's, the app is left out, and the
# install goes on.
apt_helper=/usr/lib/apt/apt-helper
catalogs=/usr/share/swcatalog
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
	echo 'debian-late: VS Code is not offered in Tare Store: its key, source or catalogue could not be written' >&2

# Tare's own packages (packages/build.sh, packages/icons.sh and packages/store.sh), which debian-hooks.sh put in
# /tmp/tare-packages, each as NAME.deb, from the installer image or from beside the answers: Tare's apt source, the system's name, its
# logos, boot screen and wallpaper, the icon service, Tare Store, and the desktop's settings: GNOME's defaults, NumLock and power among them, also at the login screen, the
# shell's, GRUB's hidden menu, and the script that makes the settings which depend on what is installed. apt installs
# them from the files, before the setup, and takes what they depend on from the sources the installer left: from the
# image that is the disc, with a network and without one. No list is updated for it. Whatever goes wrong, the install
# goes on, with Debian's name and look, and this script ends with an error that says what it was.
packages=/tmp/tare-packages
packages_failed=

# install_packages NAME...: all of them, or none. None where a file is missing or cannot be read to its end, and
# none where the system is another Debian than the one the packages are for. Their codename is the one in
# tare-release's system name file, and the system's is read before that file takes its place: an install from
# Debian's own image takes whatever its testing is that day, and the packages would call a later one by this
# one's name. packages_failed is then what went wrong, in a line, and stays empty otherwise.
install_packages() {
	files=
	for package; do
		file=$packages/$package.deb
		if [ ! -s "$file" ]; then
			packages_failed="Tare's packages are left out: $package.deb is missing"
			return 0
		fi
		if ! dpkg-deb -f "$file" Package >/dev/null 2>&1 || ! dpkg-deb -c "$file" >/dev/null 2>&1; then
			packages_failed="Tare's packages are left out: $package.deb is damaged"
			return 0
		fi
		files="$files $file"
	done
	theirs=$(dpkg-deb --fsys-tarfile "$packages/tare-release.deb" 2>/dev/null | tar -xO ./usr/lib/os-release 2>/dev/null |
		sed -n 's/^VERSION_CODENAME=//p')
	ours=$(sed -n 's/^VERSION_CODENAME=//p' /etc/os-release 2>/dev/null || true)
	if [ -z "$theirs" ] || [ "$theirs" != "$ours" ]; then
		packages_failed="Tare's packages are left out: they are for ${theirs:-no Debian by name}, and this system is Debian ${ours:-with no codename}"
		return 0
	fi
	# shellcheck disable=SC2086 # one word per file
	if ! DEBIAN_FRONTEND=noninteractive apt-get install -y -q $files; then
		missing=
		for package; do
			installed "$package" || missing="$missing $package"
		done
		packages_failed="Tare's packages did not install:${missing:- apt ended with an error}"
	fi
}
install_packages tare-archive-keyring tare-release tare-branding tare-desktop-settings gnome-shell-extension-tare-dock gnome-shell-extension-tare-topbar tare-theme tare-icons tare-store

# The setup, install.sh, as root: the programs of the desktop, for every user, and at its end the settings that
# depend on them, so nothing is left for a login or the first start to do. It is the file the installer brought,
# and no copy of it is left here: the package tare-desktop-settings has one, /usr/share/tare/install.sh, to be run
# again by hand.
mkdir -p /var/log/tare
code=0
HOME=/root bash /tmp/tare-install.sh >/var/log/tare/system.log 2>&1 </dev/null || code=$?
rm -f /tmp/tare-install.sh

# Firefox, which the setup installed from Mozilla's repository, gets a catalogue as VS Code has: that repository
# has none either, so the store would show Firefox only while it is installed, and not again once it is removed.
# Only where the setup added the repository. Mozilla's package has a launcher and no AppStream file, so the app's ID
# is the launcher's name, and the catalogue says what the launcher and the package say; the icon is the package's
# own, at 128x128.
firefox_icon() {
	cat <<'ICON'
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
fwAAAABJRU5ErkJggg==
ICON
}

offer_firefox() {
	[ -e /etc/apt/sources.list.d/mozilla.sources ] || return 0
	mkdir -p "$catalogs/xml" "$catalogs/icons/packages.mozilla.org/128x128" || return 1
	firefox_icon | base64 -d >"$catalogs/icons/packages.mozilla.org/128x128/firefox.png" || return 1
	cat >"$catalogs/xml/packages.mozilla.org.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<components version="1.0" origin="packages.mozilla.org">
  <component type="desktop-application">
    <id>firefox.desktop</id>
    <pkgname>firefox</pkgname>
    <name>Firefox</name>
    <summary>Fast and private browser</summary>
    <description>
      <p>Mozilla Firefox is a fast and private web browser.</p>
    </description>
    <developer id="org.mozilla"><name>Mozilla</name></developer>
    <project_license>MPL-2.0</project_license>
    <url type="homepage">https://www.mozilla.org/firefox/</url>
    <launchable type="desktop-id">firefox.desktop</launchable>
    <icon type="cached" width="128" height="128">firefox.png</icon>
    <categories>
      <category>Network</category>
      <category>WebBrowser</category>
    </categories>
    <keywords>
      <keyword>Internet</keyword>
      <keyword>WWW</keyword>
      <keyword>Browser</keyword>
      <keyword>Web</keyword>
    </keywords>
  </component>
</components>
EOF
}
offer_firefox ||
	echo 'debian-late: Firefox has no entry in Tare Store'"'"'s catalogue: it could not be written' >&2

# From the installer image, the system was installed from the disc alone (debian-hooks.sh); from now on,
# updates come from Debian's mirror. Such an install has no mirror in its sources yet: Debian's goes in, with the
# security updates and the release updates, in apt's current format (debian.sources) and with Debian's key
# named, which the package apt always brings. The installer's own sources.list is left to it: it switches the
# disc off as a source there, and debian-hooks.sh sources then takes the file away.
rm -f "$disc_pin"
debian_sources=/etc/apt/sources.list.d/debian.sources
if [ ! -e "$debian_sources" ] && ! grep -Eqs '^deb https?://' /etc/apt/sources.list; then
	codename=$(sed -n 's/^VERSION_CODENAME=//p' /etc/os-release 2>/dev/null || true)
	codename=${codename:-testing}
	mkdir -p "${debian_sources%/*}"
	printf '%s\n' 'Types: deb' 'URIs: http://deb.debian.org/debian' "Suites: $codename $codename-updates" \
		'Components: main non-free-firmware' 'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg' '' \
		'Types: deb' 'URIs: http://security.debian.org/debian-security' "Suites: $codename-security" \
		'Components: main non-free-firmware' 'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg' \
		>"$debian_sources"
	chmod 644 "$debian_sources"
fi

rm -f -- "$0"
# The setup's own exit code is the script's. Tare's packages left out are an error too, and the last thing said.
if [ -n "$packages_failed" ]; then
	echo "debian-late: $packages_failed" >&2
	[ "$code" -ne 0 ] || code=1
fi
(exit "$code")
