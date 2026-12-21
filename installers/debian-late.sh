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
# one. Neither repository has an app catalogue, without which Software shows no app of theirs: an entry for each
# goes into the system's catalogue, in /var/lib, which Software Next reads too. An app whose key cannot be
# downloaded, or is not its maker's, is left out, and the install goes on.
apt_helper=/usr/lib/apt/apt-helper
catalog=/var/lib/swcatalog/xml/linux-toolbox.xml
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

offer_vscode() {
	command -v gpg >/dev/null || DEBIAN_FRONTEND=noninteractive apt-get install -y -q gnupg >/dev/null || return 1
	fetch_key https://packages.microsoft.com/keys/microsoft.asc "$microsoft_key" \
		BC528686B50D79E339D3721CEB3E94ADBE1229CF || return 1
	printf '%s\n' 'Types: deb' 'URIs: https://packages.microsoft.com/repos/code' 'Suites: stable' 'Components: main' \
		"Architectures: $(dpkg --print-architecture)" "Signed-By: $microsoft_key" \
		>/etc/apt/sources.list.d/vscode.sources || return 1
	# Otherwise the package adds a vscode.list of its own when it is installed, the same source twice.
	echo 'code code/add-microsoft-repo boolean false' | debconf-set-selections || return 1
	cat >>"$catalog" <<'EOF'
  <component type="desktop-application">
    <id>com.microsoft.VSCode.desktop</id>
    <pkgname>code</pkgname>
    <name>Visual Studio Code</name>
    <summary>Code editor with debugging, Git and extensions</summary>
    <description>
      <p>Visual Studio Code is Microsoft's code editor, with debugging, Git and extensions for most languages. It comes from Microsoft's own apt repository, which also updates it.</p>
    </description>
    <developer id="com.microsoft"><name>Microsoft</name></developer>
    <project_license>LicenseRef-proprietary</project_license>
    <url type="homepage">https://code.visualstudio.com</url>
    <launchable type="desktop-id">com.microsoft.VSCode.desktop</launchable>
    <icon type="stock">vscode</icon>
    <icon type="stock">application-x-executable</icon>
    <categories>
      <category>Development</category>
      <category>TextEditor</category>
      <category>IDE</category>
    </categories>
  </component>
EOF
}

offer_claude_desktop() {
	fetch_key https://downloads.claude.ai/claude-desktop/key.asc "$claude_key" || return 1
	echo "deb [arch=amd64,arm64 signed-by=$claude_key] https://downloads.claude.ai/claude-desktop/apt/stable stable main" \
		>/etc/apt/sources.list.d/claude-desktop.list || return 1
	cat >>"$catalog" <<'EOF'
  <component type="desktop-application">
    <id>com.anthropic.Claude.desktop</id>
    <pkgname>claude-desktop</pkgname>
    <name>Claude</name>
    <summary>Anthropic's AI assistant, as a desktop app</summary>
    <description>
      <p>Claude Desktop is Anthropic's app for chatting and working with Claude. It comes from Anthropic's own apt repository, which also updates it.</p>
    </description>
    <developer id="com.anthropic"><name>Anthropic</name></developer>
    <project_license>LicenseRef-proprietary</project_license>
    <url type="homepage">https://claude.ai/download</url>
    <launchable type="desktop-id">com.anthropic.Claude.desktop</launchable>
    <icon type="stock">application-x-executable</icon>
    <categories>
      <category>Office</category>
      <category>Utility</category>
    </categories>
  </component>
EOF
}

mkdir -p "${catalog%/*}"
printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<components version="1.0" origin="linux-toolbox">' >"$catalog"
offered=
for app in vscode claude_desktop; do
	if "offer_$app"; then
		offered="$offered $app"
	else
		echo "debian-late: $app is not offered in Software: its signing key could not be installed" >&2
	fi
done
if [ -n "$offered" ]; then
	echo '</components>' >>"$catalog"
else
	rm -f "$catalog"
fi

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
