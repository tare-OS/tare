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
# Only on a system copied from the ready-made system image, which has everything installed already: it hides the
# sources in sources.list.d from apt while the installer works, so that no run of apt reaches for the network.
install_conf=/etc/apt/apt.conf.d/00tare-install
# From the installer image, debian-hooks.sh put the image's downloads here: the keys below and the setup take
# what they have of them in place of the network (fetch_url).
if [ -d /tmp/tare-downloads ]; then
	export TARE_DOWNLOADS=/tmp/tare-downloads
fi

# The apps of Debian's GNOME that Tare leaves out: Evolution, the mail app, Tweaks, and Firefox ESR and GNOME Web, in
# whose place the setup installs Mozilla's Firefox. Alacritty too, a second terminal beside GNOME's Ptyxis. GNOME's
# own small apps stay: Calendar, Contacts, Clocks, Weather, Maps, Characters, Help with its documents, and Tour. So
# does Orca, the screen reader. GNOME's own wallpapers are left out with the apps: they are large, and Tare's
# wallpaper and Debian's are there. So is GNOME Software, with its plugins: Tare Store, the package tare-store below,
# takes its place and provides its names. And so is Parental Controls (malcontent-gui), which Settings recommends.
leave_out='evolution evolution-plugins gnome-tweaks firefox-esr'
leave_out="$leave_out epiphany-browser alacritty gnome-backgrounds malcontent-gui"
leave_out="$leave_out gnome-software gnome-software-common gnome-software-plugin-deb gnome-software-plugin-flatpak"
leave_out="$leave_out gnome-software-plugin-fwupd"

installed() {
	dpkg-query -W -f='${db:Status-Abbrev}' "$1" 2>/dev/null | grep -q '^ii'
}

# Three packages that only apps ask for, and that stay whatever becomes of those apps: the color emoji font (from
# Characters), Geoclue, the location service of GNOME's automatic time zone and Night Light (from Weather, Maps and
# Clocks), and malcontent (from Parental Controls, which is left out), without which the Apps page of Settings has an
# error in place of the apps. Named here, the first two also stay for who removes the apps that bring them.
wanted='fonts-noto-color-emoji geoclue-2.0 malcontent'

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

# The file is also how this script knows such a system. It goes here, so that apt sees every source from now on, and
# not above, for the list: the installer still installs its software after asking for that. The setup is then told
# to use apt's lists as they are.
from_image=
if [ -e "$install_conf" ]; then
	from_image=1
	export TARE_NO_UPDATE=1
	rm -f "$install_conf"
fi

# Installed whole, the apps come with gnome-core, which apt removes along with them. Everything else gnome-core
# brings is marked as installed on purpose first, so that apt's autoremove keeps GNOME. So are the three above.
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
claude_key=/etc/apt/keyrings/downloads.claude.ai.asc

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

# Claude is offered in the same way, from Anthropic's apt source, which has no app catalogue either: its key, its
# source, and a catalogue with what the package's launcher and description say, and the package's own icon at 128x128.
# The package adds no source of its own when it is installed, as it finds this one.
claude_icon() {
	cat <<'ICON'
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
SUVORK5CYII=
ICON
}

offer_claude() {
	command -v gpg >/dev/null || DEBIAN_FRONTEND=noninteractive apt-get install -y -q gnupg >/dev/null || return 1
	fetch_key https://downloads.claude.ai/claude-desktop/key.asc "$claude_key" \
		31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE || return 1
	printf '%s\n' 'Types: deb' 'URIs: https://downloads.claude.ai/claude-desktop/apt/stable' 'Suites: stable' 'Components: main' \
		"Architectures: $(dpkg --print-architecture)" "Signed-By: $claude_key" \
		>/etc/apt/sources.list.d/claude-desktop.sources || return 1
	mkdir -p "$catalogs/xml" "$catalogs/icons/downloads.claude.ai/128x128" || return 1
	claude_icon | base64 -d >"$catalogs/icons/downloads.claude.ai/128x128/com.anthropic.Claude.png" || return 1
	cat >"$catalogs/xml/downloads.claude.ai.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<components version="1.0" origin="downloads.claude.ai">
  <component type="desktop-application">
    <id>com.anthropic.Claude.desktop</id>
    <pkgname>claude-desktop</pkgname>
    <name>Claude</name>
    <summary>Desktop application for Claude.ai</summary>
    <description>
      <p>Desktop application for Claude.ai, from Anthropic.</p>
    </description>
    <developer id="com.anthropic"><name>Anthropic</name></developer>
    <project_license>LicenseRef-proprietary</project_license>
    <url type="homepage">https://claude.ai</url>
    <launchable type="desktop-id">com.anthropic.Claude.desktop</launchable>
    <icon type="cached" width="128" height="128">com.anthropic.Claude.png</icon>
    <categories>
      <category>Utility</category>
      <category>Development</category>
    </categories>
    <keywords>
      <keyword>AI</keyword>
      <keyword>Chat</keyword>
      <keyword>Assistant</keyword>
      <keyword>Code</keyword>
      <keyword>LLM</keyword>
    </keywords>
  </component>
</components>
EOF
}

offer_claude ||
	echo 'debian-late: Claude is not offered in Tare Store: its key, source or catalogue could not be written' >&2

# Tare's own packages (packages/build.sh, packages/icons.sh, packages/tare-sources.sh, packages/store.sh and
# packages/git-accounts.sh), which debian-hooks.sh put in /tmp/tare-packages, each as NAME.deb, from the installer
# image or from beside the answers: Tare's apt source, the system's name, its logos, boot screen and wallpaper, the
# icon service, Tare Store, Git Accounts, and the desktop's settings: GNOME's defaults, NumLock and power among them,
# also at the login screen, the shell's, GRUB's hidden menu, and the script that makes the settings which depend on
# what is installed. apt installs them from the files, before the setup, and takes what they depend on from the
# sources the installer left: from the image that is the disc, with a network and without one. No list is updated for
# it. Whatever goes wrong, the install goes on, with Debian's name and look, and this script ends with an error that
# says what it was.
packages=/tmp/tare-packages
packages_failed=
# The codename of the Debian that was installed, read while the system's name file is still Debian's: what its installer
# wrote in apt's sources, below.
debian_codename=$(sed -n 's/^VERSION_CODENAME=//p' /etc/os-release 2>/dev/null || true)

# not_installed NAME...: those of them that are not installed, in missing, each after a space.
not_installed() {
	missing=
	for package; do
		installed "$package" || missing="$missing $package"
	done
}

# install_packages NAME...: all of them, or none. None where a file is missing or cannot be read to its end, and
# none where the system is another Debian than the one the packages are for. Their codename is the one in
# tare-release's system name file, and the system's is read before that file takes its place: an install from
# Debian's own image takes whatever its testing is that day, and the packages would call a later one by this
# one's name. packages_failed is then what went wrong, in a line, and stays empty otherwise.
# A system from the system image has them already: there they are only checked, and none is installed.
install_packages() {
	if [ -n "$from_image" ]; then
		not_installed "$@"
		[ -z "$missing" ] || packages_failed="Tare's packages are missing from the system image:$missing"
		return 0
	fi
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
	if [ -z "$theirs" ] || [ "$theirs" != "$debian_codename" ]; then
		packages_failed="Tare's packages are left out: they are for ${theirs:-no Debian by name}, and this system is Debian ${debian_codename:-with no codename}"
		return 0
	fi
	# shellcheck disable=SC2086 # one word per file
	if ! DEBIAN_FRONTEND=noninteractive apt-get install -y -q $files; then
		not_installed "$@"
		packages_failed="Tare's packages did not install:${missing:- apt ended with an error}"
	fi
}
# Git Accounts depends on gh, which the installer image brings as GitHub's own package, with GitHub's list, and not
# among Debian's packages in its pool. apt knows a list by its source alone, and the setup writes GitHub's only after
# this: without it no gh is found, and none of Tare's packages is installed. So GitHub's source is here for the one run
# of apt below, with its key, and goes again after it: the setup then makes its own, as it always has. Only where the
# image brought the list and the setup has not been here. Without the image, Debian's own gh is taken. Whatever cannot
# be done here is left: apt then says what it lacks.
github_source=/etc/apt/sources.list.d/github-cli.sources
github_key=/etc/apt/keyrings/github-cli.gpg
github_lent=
lend_github() {
	[ ! -e "$github_source" ] && [ ! -e "$github_key" ] || return 0
	ls /var/lib/apt/lists/cli.github.com_* >/dev/null 2>&1 || return 0
	command -v gpg >/dev/null || return 0
	fetch_key https://cli.github.com/packages/githubcli-archive-keyring.gpg "$github_key" \
		7F38BBB59D064DBCB3D84D725612B36462313325 || return 0
	github_lent=1
	printf '%s\n' 'Types: deb' 'URIs: https://cli.github.com/packages' 'Suites: stable' 'Components: main' \
		"Architectures: $(dpkg --print-architecture)" "Signed-By: $github_key" >"$github_source" || true
}
lend_github
install_packages tare-archive-keyring tare-release tare-branding tare-desktop-settings gnome-shell-extension-tare-dock gnome-shell-extension-tare-topbar tare-theme tare-icons tare-sources tare-store tare-git-accounts actionlint
[ -z "$github_lent" ] || rm -f "$github_source" "$github_key"

# The installer makes the first account before this, so its picture is Debian's, copied from /etc/skel before
# tare-release put Tare's there. It gets Tare's as a later account does: a copy of the file that is in /etc/skel. Only
# where it is still Debian's own file, which tare-release moved aside. In the system image the package was there
# first, and the account has Tare's already.
if [ -f /etc/skel-face.debian ] && [ -f /etc/skel/.face ]; then
	while IFS=: read -r _ _ uid gid _ home _; do
		if [ -L "$home/.face" ] || ! cmp -s /etc/skel-face.debian "$home/.face"; then continue; fi
		{ cp --remove-destination /etc/skel/.face "$home/.face" && chown -h "$uid:$gid" "$home/.face"; } ||
			echo "debian-late: the account's picture could not be made Tare's" >&2
	done </etc/passwd
fi

# The package tare-sources brings Tare's sources that are there up to date as it is set up: each gets its name and has
# its key inside it, with no key file left. In the system image that was before this run wrote VS Code's and Claude's
# sources again, above, so it is done here.
if [ -n "$from_image" ] && command -v tare-sources >/dev/null; then
	tare-sources refresh ||
		echo "tare-sources: not all of Tare's package sources could be brought up to date" >&2
fi

# The setup, install.sh, as root: the programs of the desktop, for every user, and at its end the settings that
# depend on them, so nothing is left for a login or the first start to do. It is the file the installer brought,
# and no copy of it is left here: the package tare-desktop-settings has one, /usr/share/tare/install.sh, to be run
# again by hand.
mkdir -p /var/log/tare
code=0
HOME=/root bash /tmp/tare-install.sh >/var/log/tare/system.log 2>&1 </dev/null || code=$?
rm -f /tmp/tare-install.sh

# The package tare-release gives GRUB's folder on the EFI partition Tare's name when it is first installed. In the
# system image that was on another computer, before the installer put GRUB on this one, so it is done here.
if [ -n "$from_image" ] && [ -d /sys/firmware/efi ] && [ -d /boot/efi/EFI/debian ]; then
	/usr/libexec/tare/grub-name move ||
		echo 'debian-late: grub-name failed, so GRUB keeps the name it had in the firmware' >&2
fi

# The package ssl-cert, which the printing service brings, makes a private key and its certificate when it is
# installed. From the system image they would be the same on every computer, so the image has neither, and this
# computer's own are made here. The command asks debconf, and the installer's shell, which runs this script, passes
# down variables that say its own debconf is there to answer. Without them, the command starts the new system's.
if [ -n "$from_image" ] && [ -x /usr/sbin/make-ssl-cert ] && [ ! -e /etc/ssl/private/ssl-cert-snakeoil.key ]; then
	env -u DEBIAN_HAS_FRONTEND -u DEBCONF_REDIR -u DEBCONF_USE_CDEBCONF \
		/usr/sbin/make-ssl-cert generate-default-snakeoil </dev/null ||
		echo "debian-late: the computer's own certificate could not be made (make-ssl-cert)" >&2
fi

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
# Tare is always testing: the sources name it so, and not by its codename, which stays with that Debian when it is
# released. tare-release has the setting with which apt goes on when testing gets another one.
rm -f "$disc_pin"
debian_sources=/etc/apt/sources.list.d/debian.sources
if [ ! -e "$debian_sources" ] && ! grep -Eqs '^deb https?://' /etc/apt/sources.list; then
	mkdir -p "${debian_sources%/*}"
	printf '%s\n' 'Types: deb' 'URIs: http://deb.debian.org/debian' 'Suites: testing testing-updates' \
		'Components: main non-free-firmware' 'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg' '' \
		'Types: deb' 'URIs: http://security.debian.org/debian-security' 'Suites: testing-security' \
		'Components: main non-free-firmware' 'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg' \
		>"$debian_sources"
	chmod 644 "$debian_sources"
fi

# From Debian's own image, its installer wrote the mirror to sources.list, by the codename that testing has that day,
# also where it was asked for testing. Each such name becomes testing's there, and nothing else in the file changes.
# All of them, or none: the packages and their security updates have to come from one Debian. So where an entry for
# one of Debian's two addresses names anything else, or one for another address names that codename, which is then a
# mirror of Debian's, the file stays as it is, and sources_failed says which entry it was.
debian_list=/etc/apt/sources.list
sources_failed=
if [ -e "$debian_list" ]; then
	if LC_ALL=C awk -v codename="$debian_codename" '
		{ line = $0 }
		match(line, /^[ \t]*deb(-src)?[ \t]+(\[[^]]*\][ \t]+)?https?:\/\/[^ \t]+[ \t]+/) {
			head = substr(line, 1, RLENGTH)
			rest = substr(line, RLENGTH + 1)
			address = head
			sub(/[ \t]+$/, "", address)
			sub(/^.*[ \t]/, "", address)
			sub(/\/$/, "", address)
			debian = address ~ /^https?:\/\/(deb\.debian\.org\/debian|security\.debian\.org\/debian-security)$/
			suite = rest
			sub(/[ \t].*$/, "", suite)
			part = suite
			sub(/^[^-]*/, "", part)
			known = part == "" || part == "-updates" || part == "-security"
			named = codename != "" && known && suite == codename part
			if (debian && named)
				line = head "testing" part substr(rest, length(suite) + 1)
			else if (named || debian && !(known && suite == "testing" part)) {
				sub(/^[ \t]+/, "", line)
				other = line
				exit
			}
		}
		{ text = text line "\n" }
		END {
			if (other != "") {
				print other
				exit 1
			}
			printf "%s", text
		}' "$debian_list" >"$debian_list.tare"; then
		cat "$debian_list.tare" >"$debian_list"
	else
		sources_failed="Debian's sources do not all name testing: $debian_list is left as it was, for this entry: $(cat "$debian_list.tare")"
	fi
	rm -f "$debian_list.tare"
fi

rm -f -- "$0"
# The setup's own exit code is the script's. Sources that do not follow testing are an error too, and so are Tare's
# packages left out, the last thing said.
if [ -n "$sources_failed" ]; then
	echo "debian-late: $sources_failed" >&2
	[ "$code" -ne 0 ] || code=1
fi
if [ -n "$packages_failed" ]; then
	echo "debian-late: $packages_failed" >&2
	[ "$code" -ne 0 ] || code=1
fi
(exit "$code")
