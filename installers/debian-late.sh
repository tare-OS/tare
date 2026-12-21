#!/bin/sh
# Linux Toolbox: the Debian installer runs this at the end of an install from debian-preseed.cfg (debian-hooks.sh
# late), as root inside the new system, with the release's install.sh beside it in /tmp. Before it installs the
# software, the installer asks it for GNOME's packages without the apps the toolbox leaves out (debian-hooks.sh
# packages): debian-late.sh packages.
set -eu
toolbox=/usr/local/share/linux-toolbox/install.sh
# While the installer installs the software, this keeps the apps left out from coming with another package.
# build-debian-iso.sh asks for the list too, with apt's settings of its own (APT_CONFIG), and the pin among them.
pin=${LINUX_TOOLBOX_INSTALLER_PIN:-/etc/apt/preferences.d/linux-toolbox-installer.pref}
first_boot=/usr/local/libexec/linux-toolbox/first-boot
# From the installer image, the pin that puts the disc's packages before Debian's mirror (debian-hooks.sh).
disc_pin=/etc/apt/preferences.d/linux-toolbox-disc.pref
# From the installer image, debian-hooks.sh put the image's downloads here: the keys below and the toolbox take
# what they have of them in place of the network (fetch_url). The first start has none, and by then no step is
# left that downloads.
if [ -d /tmp/linux-toolbox-downloads ]; then
	export LINUX_TOOLBOX_DOWNLOADS=/tmp/linux-toolbox-downloads
fi

# The apps of Debian's GNOME that the toolbox leaves out: mail, contacts and calendar, the Help app and its
# documents, the Orca screen reader, small utilities, Tweaks, and Firefox ESR and GNOME Web, in whose place the toolbox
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
# own run of apt, and Firefox only with the toolbox: meanwhile a package that recommends any terminal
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

# Two apps are offered and not installed: VS Code and Claude Desktop. Each gets its maker's signing key and apt
# source, in the files the toolbox's own items write, so a run of install.sh by hand finds them and adds no second
# one. Neither repository has an app catalogue, without which Software shows no app of theirs, so each gets one of
# its own among the system's catalogues in /var/lib, which Software Next reads too. Software names an app's source
# after its catalogue's origin, so each origin is its repository's address. A catalogue says only what the package
# says of itself (VS Code's description and AppStream file, without its screenshot, whose address is gone; Claude
# Desktop's description and launcher), and its icon is the package's own, at 128x128, where Software looks for
# that origin's icons. Reviews are not the toolbox's: Software asks GNOME's review server (ODRS) for those of the
# app's ID, as it does for every app. An app whose key cannot be downloaded, or is not its maker's, is left out,
# and the install goes on.
apt_helper=/usr/lib/apt/apt-helper
catalogs=/var/lib/swcatalog
microsoft_key=/etc/apt/keyrings/packages.microsoft.asc
claude_key=/usr/share/keyrings/claude-desktop-archive-keyring.asc

# fetch_key URL FILE [FINGERPRINT]: the key, checked against the fingerprint when one is given.
fetch_key() {
	[ ! -s "$2" ] || return 0
	work=$(mktemp -d) || return 1
	# From the installer image, the key is among its downloads, under the SHA-256 of its address (fetch_url).
	saved=${LINUX_TOOLBOX_DOWNLOADS:-/nonexistent}/$(printf '%s' "$1" | sha256sum | cut -d' ' -f1)
	if { cp "$saved" "$work/key" 2>/dev/null || "$apt_helper" download-file "$1" "$work/key" >/dev/null 2>&1; } &&
		[ -s "$work/key" ] &&
		{ [ -z "${3:-}" ] || gpg --homedir "$work" --with-colons --show-keys "$work/key" 2>/dev/null |
			awk -F: -v want="$3" '$1 == "fpr" && $10 == want {found = 1} END {exit !found}'; }; then
		install -D -m 644 "$work/key" "$2"
		rm -rf -- "$work"
		return 0
	fi
	rm -rf -- "$work"
	return 1
}

# catalog ORIGIN ICON PRINT_ICON: the catalogue of the repository ORIGIN, with the app read from the input, and the
# app's icon, ICON, from the base64 that PRINT_ICON prints.
catalog() {
	mkdir -p "$catalogs/xml" "$catalogs/icons/$1/128x128" &&
		"$3" | base64 -d >"$catalogs/icons/$1/128x128/$2" &&
		{
			printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' "<components version=\"1.0\" origin=\"$1\">"
			cat
			echo '</components>'
		} >"$catalogs/xml/$1.xml"
}

# The icons, from the packages: VS Code's /usr/share/pixmaps/vscode.png made 128x128, and Claude Desktop's
# /usr/share/icons/hicolor/128x128/apps/claude-desktop.png.
vscode_icon() {
	cat <<'ICON'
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
ICON
}

claude_desktop_icon() {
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
	catalog packages.microsoft.com com.microsoft.VSCode.png vscode_icon <<'EOF'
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
EOF
}

offer_claude_desktop() {
	fetch_key https://downloads.claude.ai/claude-desktop/key.asc "$claude_key" || return 1
	# Only this machine's architecture: with arm64 listed as well, apt reads that index too, and Software, given
	# two packages of the one name, shows the app as installed and to be updated.
	echo "deb [arch=$(dpkg --print-architecture) signed-by=$claude_key] https://downloads.claude.ai/claude-desktop/apt/stable stable main" \
		>/etc/apt/sources.list.d/claude-desktop.list || return 1
	catalog downloads.claude.ai com.anthropic.Claude.png claude_desktop_icon <<'EOF'
  <component type="desktop-application">
    <id>com.anthropic.Claude.desktop</id>
    <pkgname>claude-desktop</pkgname>
    <name>Claude</name>
    <summary>Desktop application for Claude.ai</summary>
    <description>
      <p>Desktop application for Claude.ai</p>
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
      <keyword>Claude</keyword>
      <keyword>Code</keyword>
      <keyword>LLM</keyword>
    </keywords>
  </component>
EOF
}

for app in vscode claude_desktop; do
	"offer_$app" || echo "debian-late: $app is not offered in Software: its key, source or catalogue could not be written" >&2
done

# NumLock is on at the login screen and at a first login, where GNOME starts with it off. For every user it is a
# default beside the toolbox's own, in the system database that the toolbox's image part publishes below, and
# GNOME goes on remembering the state each user leaves it in. The login screen reads a database of its own, which
# GDM makes anew from this folder each time it starts. Text consoles and the prompt for a disk's password keep
# the state the computer starts with.
numlock='[org/gnome/desktop/peripherals/keyboard]
numlock-state=true'
mkdir -p /etc/dconf/db/linux_toolbox.d /etc/dconf/profile
printf '%s\n' '# Written by linux-toolbox (debian-late.sh): NumLock on. Your own setting wins.' "$numlock" \
	>/etc/dconf/db/linux_toolbox.d/10-numlock
[ -e /etc/dconf/profile/user ] || echo user-db:user >/etc/dconf/profile/user
grep -Fqx system-db:linux_toolbox /etc/dconf/profile/user || echo system-db:linux_toolbox >>/etc/dconf/profile/user
! command -v dconf >/dev/null || dconf update /etc/dconf/db
if [ -d /usr/share/gdm/dconf ]; then
	printf '%s\n' '# Written by linux-toolbox (debian-late.sh): NumLock on at the login screen.' "$numlock" \
		>/usr/share/gdm/dconf/95-linux-toolbox
fi

# Tare's boot screen, from the installer image, whose mark debian-hooks.sh put in /tmp: a Plymouth theme of its
# own, tare, which the toolbox's boot step sets in place of bgrt. It is Plymouth's spinner, with its pictures,
# and Tare's mark in brass as its watermark: at the foot of the screen under the maker's logo, where the firmware
# has one, and in the middle of the screen where it has none (a virtual machine, a BIOS). With bgrt, Debian's
# initramfs hook puts Debian's own logo at the foot, as it does for any such theme with no watermark.png.
boot_mark=/tmp/linux-toolbox-boot.png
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
# Written by linux-toolbox (debian-late.sh): Plymouth's spinner with Tare's mark.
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
	fi
	rm -f "$boot_mark"
fi

# The toolbox, from the release's install.sh: its image part now, as root, and at the first start the one item
# that cannot run inside the installer (first_boot_items). The image part is the system part of the items below, with their settings
# (extensions, dock, look, prompt) as the defaults of every user, so nothing is left for a login to do. The other
# items, and Git setup, wait for a run of install.sh by hand: VS Code and Claude Desktop among them, or Software.
items='packages shell prompt firefox libreoffice software-next software gnome extensions look boot'
# Inside the installer, Linux does not let Flatpak set up the sandbox that Software Next needs: it alone is left
# for the first start. The settings the image part collected stay in their database, so a run of one item keeps them.
first_boot_items='software-next'
install -Dm644 /tmp/linux-toolbox-install.sh "$toolbox"
rm -f /tmp/linux-toolbox-install.sh
mkdir -p "${first_boot%/*}"
# At the first start, before the login screen, with one fixed line on the boot screen.
cat >"$first_boot" <<EOF
#!/bin/sh
# Linux Toolbox: what cannot run inside the installer, at the first start after the automated Debian install
# (written by debian-late.sh). linux-toolbox-first-boot.service starts it before the login screen, which shows
# one fixed line meanwhile. A run that fails is tried again at the next start, three times in all.
log=/var/log/linux-toolbox/first-boot.log
tries=/var/lib/linux-toolbox/first-boot-tries
mkdir -p "\${tries%/*}"
count=\$((\$(cat "\$tries" 2>/dev/null || echo 0) + 1))
echo "\$count" >"\$tries"
: >"\$log"
plymouth display-message --text='Finishing the setup...' 2>/dev/null || true
if LINUX_TOOLBOX_PART=image LINUX_TOOLBOX_ENVIRONMENT=desktop LINUX_TOOLBOX_ITEMS='$first_boot_items' \\
	bash $toolbox >>"\$log" 2>&1 </dev/null; then
	rm -f /var/log/linux-toolbox/first-boot.failed "\$tries"
	systemctl disable linux-toolbox-first-boot.service 2>/dev/null || true
else
	touch /var/log/linux-toolbox/first-boot.failed
	[ "\$count" -lt 3 ] || systemctl disable linux-toolbox-first-boot.service 2>/dev/null || true
fi
EOF
chmod 755 "$first_boot"
cat >/etc/systemd/system/linux-toolbox-first-boot.service <<EOF
[Unit]
Description=Finish the setup after the install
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
code=0
HOME=/root LINUX_TOOLBOX_PART=image LINUX_TOOLBOX_ENVIRONMENT=desktop LINUX_TOOLBOX_ITEMS="$items" \
	bash "$toolbox" >/var/log/linux-toolbox/system.log 2>&1 </dev/null || code=$?

# From the installer image, the disc's packages came first while the system was installed (debian-hooks.sh);
# from now on, updates come from Debian's mirror. An install with no network has no mirror in its sources yet:
# Debian's, as the installer writes them, with the security updates and the release updates. The installer
# then switches the disc off as a source.
rm -f "$disc_pin"
if ! grep -Eqs '^deb https?://' /etc/apt/sources.list; then
	codename=$(sed -n 's/^VERSION_CODENAME=//p' /etc/os-release 2>/dev/null || true)
	codename=${codename:-testing}
	printf '%s\n' '' "deb http://deb.debian.org/debian $codename main non-free-firmware" \
		"deb http://security.debian.org/debian-security $codename-security main non-free-firmware" \
		"deb http://deb.debian.org/debian $codename-updates main non-free-firmware" >>/etc/apt/sources.list
fi

rm -f -- "$0"
# The toolbox's own exit code is the script's.
(exit "$code")
