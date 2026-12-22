#!/usr/bin/env bash
# Tare: the setup of the desktop. The Debian installer runs it at the end of an install (debian-late.sh), as root
# inside the new system, and it stays there as /usr/local/share/tare/install.sh: run again, it puts back what is
# missing and leaves the rest as it is.
#
# Usage: sudo bash install.sh
#
# It sets Tare up for every user of the computer, as the system's defaults, which each user's own settings win over:
# the tools of a terminal with their prompt, Mozilla's Firefox, LibreOffice, GNOME Software with Flatpak, five
# extensions of GNOME, its look with Tare's icons, and the boot screen. Every package comes from Debian, but for
# Firefox and the GitHub CLI, which come from their makers' own apt repositories: apt updates all of them. A step that
# fails does not stop the others: the setup then ends with an error that names it.
#
# TARE_DOWNLOADS=DIR  a folder of downloads made beforehand, each in a file named by the SHA-256 of its address, as
#   the installer image has one (build-debian-iso.sh): what is there is not downloaded.
# TARE_ROOT=DIR  a folder to write to in place of /, for the tests.
set -euo pipefail

root=${TARE_ROOT:-}
# The setup's messages and those of the programs it runs are in English, as its log is read. No program asks.
export LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive
unset LANGUAGE
umask 022

# ---------- Messages ----------
# debian-hooks.sh reads the number and the name of a step from its line here, for the installer's progress bar.
if [[ -t 1 && -z ${NO_COLOR-} ]]; then
	grey=$'\033[90m' green=$'\033[38;5;154m' yellow=$'\033[33m' red=$'\033[91m' bold=$'\033[1m' reset=$'\033[0m'
else
	grey='' green='' yellow='' red='' bold='' reset=''
fi
say() {
	printf ' %s[%s%s%s]%s %s\n' "$grey" "$1" "$2" "$grey" "$reset" "$3"
}
info() { say "$bold" ' INFO ' "$1"; }
ok() { say "$green" '  OK  ' "$1"; }
notice() { say "$yellow" 'NOTICE' "$1"; }
fail() {
	say "$red" 'FAILED' "$1" >&2
	exit 1
}

[[ -n $root ]] || ((EUID == 0)) || fail "Run it as root: sudo bash $0"
tmp_dir=$(mktemp -d)
trap 'rm -rf -- "$tmp_dir"' EXIT

# ---------- Files and downloads ----------
# write_file FILE TEXT [MODE]: write a file of the system whole, unless it has that text already. Sets changed=1
# when it wrote it.
changed=0
write_file() {
	local file=$root$1
	if [[ -f $file && $(<"$file") == "$2" ]]; then
		return 0
	fi
	mkdir -p "${file%/*}"
	printf '%s\n' "$2" >"$file.new"
	chmod "${3:-644}" "$file.new"
	mv -f -- "$file.new" "$file"
	changed=1
}

# fetch_url ADDRESS FILE: from TARE_DOWNLOADS where it is there, and else from the network: HTTPS only, redirects
# included, and no more than a minute without data.
fetch_url() {
	local saved
	saved=$(printf '%s' "$1" | sha256sum)
	saved=${TARE_DOWNLOADS:-/nonexistent}/${saved%% *}
	if [[ -f $saved ]]; then
		cp -- "$saved" "$2"
		return
	fi
	curl -fsSL --proto '=https' --tlsv1.2 --retry 3 --speed-limit 1 --speed-time 60 -o "$2" "$1"
}

# ---------- Packages ----------
# Each package keeps the choices made in its files in /etc: an install never stops to ask about them.
apt_get() {
	apt-get -q -o DPkg::Lock::Timeout=300 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$@"
}

# apt-get update does not wait for the lock of the lists by itself.
apt_update() {
	local output tries=0
	until output=$(apt_get update 2>&1 >/dev/null); do
		if [[ $output != *'Could not get lock'* ]] || ((++tries >= 30)); then
			printf '%s\n' "$output" >&2
			fail 'apt could not update its package lists'
		fi
		sleep 10
	done
	[[ -z $output ]] || printf '%s\n' "$output" >&2
}

pkg_installed() {
	# shellcheck disable=SC2016 # dpkg-query fills Status in
	[[ $(dpkg-query -W -f='${Status}' "$1" 2>/dev/null) == 'install ok installed' ]]
}

pkg_version() {
	# shellcheck disable=SC2016
	dpkg-query -W -f='${Version}' "$1"
}

# The version apt would install, or "(none)", or nothing for a package it does not know.
pkg_candidate() {
	apt-cache policy "$1" 2>/dev/null | awk '$1 == "Candidate:" {print $2}'
}

apt_install() {
	local package missing=()
	for package; do
		pkg_installed "$package" || missing+=("$package")
	done
	((${#missing[@]})) || return 0
	info "Installing ${missing[*]}..."
	apt_get install -y "${missing[@]}"
}

# add_repository NAME KEY_ADDRESS FINGERPRINT ADDRESS SUITE: a maker's apt repository, with its signing key. Of what
# the key's address gives, the one key with that fingerprint is taken; without it there, nothing is added.
add_repository() {
	local name=$1 key=/etc/apt/keyrings/$1.gpg gpg=(gpg --homedir "$tmp_dir/gnupg" --batch --quiet)
	if [[ ! -s $root$key ]]; then
		fetch_url "$2" "$tmp_dir/key" || return 1
		install -d -m 700 "$tmp_dir/gnupg"
		"${gpg[@]}" --import "$tmp_dir/key" 2>/dev/null || true
		"${gpg[@]}" --export "$3" >"$tmp_dir/$name.gpg" 2>/dev/null || true
		if [[ ! -s $tmp_dir/$name.gpg ]]; then
			notice "$2 does not hold the key $3: the repository $4 is not added"
			return 1
		fi
		install -D -m 644 "$tmp_dir/$name.gpg" "$root$key" || return 1
	fi
	write_file "/etc/apt/sources.list.d/$name.sources" "Types: deb
URIs: $4
Suites: $5
Components: main
Architectures: $(dpkg --print-architecture)
Signed-By: $key"
}

# language_pack NAME: the package NAME-LANGUAGE for the language of the system, when that is not US English and
# there is one: the one for the region (NAME-pt-br), and else the one for the language (NAME-fr).
language_pack() {
	local locale package candidate
	# shellcheck disable=SC1091 # a file of the system
	locale=$(. "$root/etc/default/locale" 2>/dev/null && printf '%s' "${LANG:-}") || true
	# pt_BR.UTF-8 and pt_BR@euro read pt-br.
	locale=${locale%%[.@]*}
	locale=${locale,,}
	locale=${locale//_/-}
	case $locale in '' | c | posix | en-us) return 0 ;; esac
	for package in "$1-$locale" "$1-${locale%%-*}"; do
		candidate=$(pkg_candidate "$package")
		if [[ -n $candidate && $candidate != '(none)' ]]; then
			echo "$package"
			return 0
		fi
	done
}

# ---------- GNOME's settings ----------
# publish_settings NAME TEXT: settings of GNOME as the defaults of every user, in a file of Tare's own database, which
# comes after each user's own. The name tare has no hyphen: dconf makes a D-Bus path of it to tell running apps
# of a change.
publish_settings() {
	local profile=$root/etc/dconf/profile/user
	write_file "/etc/dconf/db/tare.d/$1" "# Written by Tare (install.sh): the defaults of every user, whose own settings win.
$2"
	mkdir -p "${profile%/*}"
	[[ -e $profile ]] || echo user-db:user >"$profile"
	grep -Fqx system-db:tare "$profile" || echo system-db:tare >>"$profile"
	dconf update "$root/etc/dconf/db"
}

# ---------- Step 1: system packages ----------
# git with GitHub's own command-line tool, make, and the tools for JSON, searching and shell scripts.
step_packages() {
	local bad=0
	# What adding a repository takes. No update of apt's lists comes before both repositories are there: it takes
	# away the lists of a source that apt does not have yet, and an install with no network has those of Mozilla
	# and GitHub from the installer image.
	apt_install ca-certificates curl gnupg
	# The second of the two keys that https://github.com/cli/cli/blob/trunk/docs/install_linux.md lists; the first
	# expired on 2026-09-05.
	add_repository github-cli https://cli.github.com/packages/githubcli-archive-keyring.gpg \
		7F38BBB59D064DBCB3D84D725612B36462313325 https://cli.github.com/packages stable || bad=1
	add_repository mozilla https://packages.mozilla.org/apt/repo-signing-key.gpg \
		35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3 https://packages.mozilla.org/apt mozilla || bad=1
	# Mozilla's Firefox before any other.
	write_file /etc/apt/preferences.d/mozilla.pref 'Package: *
Pin: origin packages.mozilla.org
Pin-Priority: 1000'
	apt_update
	apt_install git gh make jq ripgrep shellcheck shfmt starship patch
	((! bad)) || fail 'A package repository could not be added'
	ok 'git, GitHub CLI, make, jq, ripgrep, ShellCheck, shfmt and Starship'
}

# ---------- Step 2: shell and prompt ----------
# Bash reads Tare's file from /etc/bash.bashrc, before your ~/.bashrc.
step_shell() {
	local rc=$root/etc/bash.bashrc hook='if [ -r /etc/tare/bashrc ]; then . /etc/tare/bashrc; fi'
	write_file /etc/tare/bashrc "$shell_settings"
	write_file /etc/tare/starship.toml "$prompt_settings"
	grep -Fqxs -- "$hook" "$rc" ||
		printf '\n%s\n%s\n' '# Tare: history and prompt for every user, whose own settings in ~/.bashrc win' "$hook" >>"$rc"
	ok 'Bash history and the Starship prompt'
}
shell_settings=$(
	cat <<'EOF'
# shellcheck shell=bash
# Written by Tare (install.sh), which has /etc/bash.bashrc read it, before your ~/.bashrc: your own settings win.

# Only for shells you type in.
case $- in *i*) ;; *) return ;; esac

# History: 50,000 lines in memory and 10,000 on disk, with their times. Each command is saved as it ends, so
# every shell's commands reach the file; a shell that is open reads the others' at its next start.
# shellcheck disable=SC2034
HISTSIZE=50000 HISTFILESIZE=10000 HISTCONTROL=ignoreboth HISTTIMEFORMAT='%F %T '
shopt -s histappend histverify
case "${PROMPT_COMMAND-} ${STARSHIP_PROMPT_COMMAND-}" in
*'history -a'*) ;;
*) PROMPT_COMMAND="history -a${PROMPT_COMMAND:+; $PROMPT_COMMAND}" ;;
esac

# The prompt: Starship with Tare's settings, or with your ~/.config/starship.toml when you have one.
if command -v starship >/dev/null; then
	if [ -z "${STARSHIP_CONFIG-}" ] && [ ! -e "$HOME/.config/starship.toml" ]; then
		export STARSHIP_CONFIG=/etc/tare/starship.toml
	fi
	eval "$(starship init bash)"
fi
EOF
)
prompt_settings=$(
	cat <<'EOF'
# Written by Tare (install.sh). Starship reads it when you have no ~/.config/starship.toml of your own.

# Show the user name everywhere, not only over SSH.
[username]
show_always = true

[hostname]
disabled = true

# Show the path from home (~/project/src) rather than from the repository's top folder.
[directory]
truncate_to_repo = false
EOF
)

# ---------- Step 3: Firefox ----------
# Whether a version of firefox is one that apt's lists have from Mozilla's repository.
from_mozilla() {
	apt-cache madison firefox 2>/dev/null |
		awk -F ' *[|] *' -v version="$1" '$2 == version && $3 ~ /packages\.mozilla\.org/ {found = 1} END {exit !found}'
}
step_firefox() {
	local pack
	if ! pkg_installed firefox || ! from_mozilla "$(pkg_version firefox)"; then
		# apt-get update succeeds even when it could not reach a repository.
		from_mozilla "$(pkg_candidate firefox)" || fail 'apt has no Firefox from packages.mozilla.org'
		info 'Installing Firefox...'
		apt_get install -y --allow-downgrades firefox
	fi
	# Debian's own browser: two Firefoxes in the menu. GNOME takes either.
	! pkg_installed firefox-esr || apt_get purge -y firefox-esr
	pack=$(language_pack firefox-l10n)
	[[ -z $pack ]] || apt_install "$pack"
	ok 'Firefox from Mozilla'
}

# ---------- Step 4: LibreOffice ----------
# Writer, Calc and Impress, drawn with GTK, and GNOME's Document Scanner. The dock gets one launcher for all of
# them, the Start Center (step_look), with an icon of Tare's own: a copy of the launcher that asks for it.
step_libreoffice() {
	local pack apps=/usr/local/share/applications launcher=libreoffice-startcenter.desktop
	pack=$(language_pack libreoffice-l10n)
	apt_install libreoffice-writer libreoffice-calc libreoffice-impress libreoffice-gnome simple-scan ${pack:+"$pack"}
	write_file /usr/local/share/icons/hicolor/scalable/apps/tare-libreoffice.svg "$libreoffice_icon"
	# Only the launcher's own icon: its actions (Writer, Calc and the rest) name none.
	write_file "$apps/$launcher" "$(sed '/^\[Desktop Entry\]/,/^\[Desktop Action/ s/^Icon=.*/Icon=tare-libreoffice/' \
		"$root/usr/share/applications/$launcher")"
	ok 'LibreOffice Writer, Calc and Impress, and Document Scanner'
}
libreoffice_icon=$(
	cat <<'EOF'
<svg xmlns="http://www.w3.org/2000/svg" width="256" height="256" viewBox="0 0 256 256">
  <defs>
    <linearGradient id="paper" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#ffffff"/>
      <stop offset="1" stop-color="#e9edf2"/>
    </linearGradient>
    <linearGradient id="fold" x1="0" y1="1" x2="1" y2="0">
      <stop offset="0" stop-color="#c9d1dc"/>
      <stop offset="1" stop-color="#f4f6f9"/>
    </linearGradient>
    <filter id="shadow" x="-20%" y="-20%" width="140%" height="140%">
      <feDropShadow dx="0" dy="4" stdDeviation="5" flood-color="#000" flood-opacity="0.35"/>
    </filter>
  </defs>

  <!-- no background tile: the document alone, enlarged to fill the icon -->
  <g transform="translate(128 128) scale(1.2) translate(-126 -129)">
    <!-- document with folded corner -->
    <g filter="url(#shadow)">
      <path d="M70 44 H158 L196 82 V200 a14 14 0 0 1 -14 14 H70 a14 14 0 0 1 -14 -14 V58 a14 14 0 0 1 14 -14 Z" fill="url(#paper)"/>
      <path d="M158 44 L196 82 H170 a12 12 0 0 1 -12 -12 Z" fill="url(#fold)"/>
    </g>

    <!-- suite bars: Writer, Calc, Impress, Draw -->
    <rect x="78" y="100" width="98" height="16" rx="8" fill="#2a8ef0"/>
    <rect x="78" y="126" width="78" height="16" rx="8" fill="#22b35e"/>
    <rect x="78" y="152" width="98" height="16" rx="8" fill="#f2711c"/>
    <rect x="78" y="178" width="58" height="16" rx="8" fill="#f5c211"/>
  </g>
</svg>
EOF
)

# ---------- Step 5: GNOME Software ----------
# GNOME Software installs and updates Debian's packages and Flatpak apps, which come from Flathub and FlatPark, for
# every user.
step_software() {
	apt_install gnome-software gnome-software-plugin-flatpak flatpak libjxl-tools
	add_remote flathub https://dl.flathub.org/repo/flathub.flatpakrepo
	add_remote flatpark https://dl.flatpark.org/flatpark.flatpakrepo
	write_file /usr/local/libexec/tare/png-catalog-icons "$catalog_icons" 755
	write_file /etc/apt/apt.conf.d/60tare-png-catalog-icons "$catalog_icons_hook"
	# The icons that are there already, without waiting for an update. Not in a test, which has none of its own.
	[[ -n $root ]] || /usr/local/libexec/tare/png-catalog-icons
	ok 'GNOME Software with Flathub and FlatPark'
}
add_remote() {
	local file=$tmp_dir/$1.flatpakrepo
	! grep -Fqx "$1" < <(flatpak remotes --system --columns=name 2>/dev/null) || return 0
	fetch_url "$2" "$file"
	flatpak remote-add --system --if-not-exists "$1" "$file"
}
# Debian's app catalogue has its icons in JPEG XL, and GTK 4 draws nothing for such an app icon: GNOME Software
# shows most apps without one. After each update of apt's lists, this makes them PNG under the same names, which
# GTK draws by their content (Debian bug report sent on 2026-12-20).
catalog_icons=$(
	cat <<'EOF'
#!/bin/sh
# Written by Tare (install.sh). apt runs it after each update, through /etc/apt/apt.conf.d/60tare-png-catalog-icons:
# it converts the app catalogue's JPEG XL icons to PNG, under the same names, because GTK draws nothing for a
# JPEG XL app icon.
command -v djxl >/dev/null || exit 0
is_jxl() {
	case $(head -c 2 "$1" | od -An -tx1 | tr -d ' \n') in
	ff0a | 0000) return 0 ;;
	esac
	return 1
}
# An update replaces a whole folder, so its first icon tells whether the folder is converted.
for dir in /var/lib/swcatalog/icons/*/*/; do
	set -- "$dir"*.jxl
	if [ ! -f "$1" ] || ! is_jxl "$1"; then
		continue
	fi
	find "$dir" -maxdepth 1 -name '*.jxl' -type f -print0 |
		xargs -0 -r -n 16 -P "$(nproc)" sh -c '
			for file; do
				if djxl --quiet "$file" "$file.png" >/dev/null 2>&1; then
					mv -f "$file.png" "$file"
				else
					rm -f "$file.png"
				fi
			done' sh
done
EOF
)
catalog_icons_hook=$(
	cat <<'EOF'
// Written by Tare (install.sh): convert the app catalogue's JPEG XL icons to PNG.
// It runs after 50appstream's refresh, which unpacks the icons.
APT::Update::Post-Invoke-Success {
	"if [ -x /usr/local/libexec/tare/png-catalog-icons ]; then /usr/local/libexec/tare/png-catalog-icons || true; fi";
};
EOF
)

# ---------- Step 6: GNOME extensions ----------
# From extensions.gnome.org, in their releases for this GNOME Shell and for every user: Dhruva (the dock),
# AppIndicator (tray icons), Bluetooth Battery Meter, Hide Top Bar, and No overview at start-up, which lands a
# login on the desktop. Extension Manager lists and updates them.
extensions=(dhruva@narkagni appindicatorsupport@rgcjonas.gmail.com Bluetooth-Battery-Meter@maniacx.github.com
	hidetopbar@mathieu.bidon.ca no-overview@fthx)
extensions_dir=$root/usr/local/share/gnome-shell/extensions
step_extensions() {
	local extension version missing=()
	apt_install gnome-shell-extension-manager dconf-cli
	[[ $(gnome-shell --version) =~ ([0-9]+) ]] || fail 'Could not read the version of GNOME Shell'
	version=${BASH_REMATCH[1]}
	for extension in "${extensions[@]}"; do
		install_extension "$extension" "$version" || missing+=("$extension")
	done
	fix_extension dhruva@narkagni Dhruva "$dhruva_fixes"
	fix_extension no-overview@fthx 'No overview' "$overview_fixes"
	publish_settings 30-extensions "[org/gnome/shell]
enabled-extensions=[$(printf "'%s', " "${extensions[@]}" | sed 's/, $//')]

$extension_settings"
	((${#missing[@]} == 0)) || fail "Not installed: ${missing[*]}"
	ok 'Dock, tray icons, Bluetooth batteries, Hide Top Bar and No overview'
}
install_extension() {
	local dir=$extensions_dir/$1
	[[ ! -d $dir ]] || return 0
	info "Installing the extension $1..."
	fetch_url "https://extensions.gnome.org/download-extension/$1.shell-extension.zip?shell_version=$2" \
		"$tmp_dir/extension.zip" || return 1
	# It unpacks into the data folder of whoever runs it, and that is every user's here. Without GNOME's own file
	# access (gvfs), which would start for it.
	HOME=$tmp_dir XDG_DATA_HOME=$root/usr/local/share GIO_USE_VFS=local GSETTINGS_BACKEND=memory \
		gnome-extensions install --force "$tmp_dir/extension.zip" || return 1
	# Its files are the ones of its archive: every user has to read them, and none may change them.
	((EUID != 0)) || chown -R root:root "$dir"
	chmod -R u=rwX,go=rX "$dir"
}
# The settings of the extensions; what is not here keeps the extension's own default.
extension_settings=$(
	cat <<'EOF'
[org/gnome/shell/extensions/dhruva]
active-preset='macos'
blur-brightness=0.26000000000000001
blur-enabled=true
blur-highlight-angle=310.0
blur-intensity=9.0
blur-tint-opacity=0.20000000000000001
blur-vibrancy=1.6000000000000001
border-radius=33
click-effect='bounce'
clock-font-size=14
dock-margin=6
dock-theme='ash'
dynamic-panel=true
grid-button-position='END'
grid-icon-color='#77767b'
hide-mode='intelligent'
hover-zoom=true
hover-zoom-factor=1.3999999999999999
icon-size=46
indicator-glow=true
minimize-effect='magic-lamp'
scroll-action-app=true
scroll-action-dock=true
show-app-separator=true
show-apps-preview=true
show-mounts=true
show-music-pill=true
show-notification-badges=true
show-on-all-monitors=true
show-trash=true
use-24h-clock=true
use-old-grid-icon=true

[org/gnome/shell/extensions/appindicator]
compact-mode-enabled=true
icon-brightness=0.0
icon-contrast=0.0
icon-opacity=240
icon-saturation=0.0
icon-size=0

[org/gnome/shell/extensions/Bluetooth-Battery-Meter]
circle-widget-color=0
circle-widget-custom-colors=['#ff7800', '#ff7800', '#15c931', '#15c931', '#15c931', '#15c931', '#15c931', '#15c931', '#15c931', '#15c931']
disable-level-in-icon=false
enable-battery-indicator-text=false
enable-battery-level-text=true
enable-companion=true
enable-multi-indicator-mode=true
hide-bluetooth-indicator=2
indicator-type=1
level-bar-position=1
level-indicator-color=1
level-indicator-custom-colors=['#ff7800', '#ff7800', '#15c931', '#15c931', '#15c931', '#15c931', '#15c931', '#15c931', '#15c931', '#15c931']
level-indicator-type=0
popup-in-quick-settings=false
swap-icon-text=true

[org/gnome/shell/extensions/hidetopbar]
enable-active-window=false
enable-intellihide=false
hot-corner=true
keep-round-corners=true
mouse-sensitive=true
mouse-triggers-overview=false
show-in-overview=true
EOF
)
# fix_extension EXTENSION NAME FIXES: put the fixes, of those below, into the installed extension. A fix has to match
# the lines it names exactly, since an extension has others that look much like them. One that is there already is
# passed over, and one that does not fit is left out: that release changed the lines, with its own fix or without.
fix_extension() {
	local dir=$extensions_dir/$1 name=$2 line i names=() diffs=()
	[[ -d $dir ]] || return 0
	while IFS= read -r line; do
		if [[ $line == 'fix: '* ]]; then
			names+=("${line#fix: }")
			diffs+=('')
		else
			diffs[-1]+=$line$'\n'
		fi
	done <<<"$3"
	for i in "${!names[@]}"; do
		if patch -d "$dir" -p1 -R -F0 -f -s --dry-run <<<"${diffs[i]}" >/dev/null 2>&1; then
			:
		elif patch -d "$dir" -p1 -N -F0 -f -s --dry-run <<<"${diffs[i]}" >/dev/null 2>&1; then
			patch -d "$dir" -p1 -N -F0 -f -s --no-backup-if-mismatch <<<"${diffs[i]}" >/dev/null
			ok "$name: ${names[i]}"
		else
			notice "$name: a fix does not fit this release: ${names[i]}"
		fi
	done
}
# Fixes to Dhruva that wait in pull requests at github.com/NarkAgni/dhruva, as each request's diff under a "fix:"
# line that names it. Take one out when a release of Dhruva has it.
dhruva_fixes=$(
	cat <<'DHRUVA_FIXES'
fix: Empty Trash in the Recycle Bin's right-click menu (pull request 171)
diff --git a/src/ui/context-menu/AppContextMenu.js b/src/ui/context-menu/AppContextMenu.js
index 1578311..046d9ba 100644
--- a/src/ui/context-menu/AppContextMenu.js
+++ b/src/ui/context-menu/AppContextMenu.js
@@ -324,7 +324,8 @@ export default class AppContextMenu {
             addSeparator(this.panel);
         }

-        if ((this.app.get_id ? this.app.get_id() : '') === 'dhruva-module-recycle-bin') {
+        const appId = this.app.get_id ? this.app.get_id() : '';
+        if (appId === 'dhruva-module-recycle-bin' || appId === 'dhruva-sys-trash' || (this.buttonActor && this.buttonActor._isTrash)) {
             attachTrashActions(this);
         }

fix: sharp icons while hover zoom is on (pull request 173)
diff --git a/src/ui/dock/DockItemBuilder.js b/src/ui/dock/DockItemBuilder.js
index 7ac039f..77a104f 100644
--- a/src/ui/dock/DockItemBuilder.js
+++ b/src/ui/dock/DockItemBuilder.js
@@ -188,7 +188,10 @@ export function buildAppButton(dockUI, app, isRunning, finalActiveWindows, isFoc
     appBox.set_pivot_point(0.5, 0.5);

     const actualMaxZoom = hoverZoom ? (1.0 + (zoomFactor - 1.0) * 2.0) : 1.0;
-    const renderSize = Math.ceil(iconSize * actualMaxZoom);
+    // Load the zoomed copy at twice its largest on-screen size. A texture of exactly
+    // that size is resampled at a near 1:1 ratio on every frame of the zoom, which
+    // smears icons the theme can scale to any size (256px, SVG or a single pixmap).
+    const renderSize = Math.ceil(iconSize * actualMaxZoom * 2.0);
     const icon = app.create_icon_texture(iconSize);
     icon.set_size(iconSize, iconSize);

diff --git a/src/ui/modules/AppGridModule.js b/src/ui/modules/AppGridModule.js
index 80185d4..d8047f2 100644
--- a/src/ui/modules/AppGridModule.js
+++ b/src/ui/modules/AppGridModule.js
@@ -57,7 +57,9 @@ export function buildAppGridModule(dockUI, iconSize, actualMaxZoom) {
     }

     const gridIconSize = Math.floor(iconSize * scaleMultiplier);
-    const gridRenderSize = Math.ceil(gridIconSize * actualMaxZoom);
+    // Twice the largest on-screen size, so the zoomed copy is always downscaled
+    // from a larger texture (see buildAppButton in DockItemBuilder.js).
+    const gridRenderSize = Math.ceil(gridIconSize * actualMaxZoom * 2.0);
     const gridColor = Settings.gridIconColor || '#ffffff';

     let gridIcon;
diff --git a/src/ui/modules/DockModules.js b/src/ui/modules/DockModules.js
index d6f7fcb..6bebe98 100644
--- a/src/ui/modules/DockModules.js
+++ b/src/ui/modules/DockModules.js
@@ -166,7 +166,9 @@ export function buildModules(dockUI, iconSize) {
         const isCustomFile = isString && !isEmoji && (iconOrName.startsWith('/') || iconOrName.startsWith('file://'));

         const modIconSize = (isString && iconOrName.startsWith('user-trash')) ? Math.floor(iconSize * 0.95) : iconSize;
-        const renderSize = Math.ceil(modIconSize * actualMaxZoom);
+        // Twice the largest on-screen size, so the zoomed copy is always downscaled
+        // from a larger texture (see buildAppButton in DockItemBuilder.js).
+        const renderSize = Math.ceil(modIconSize * actualMaxZoom * 2.0);

         let iconActor;

fix: scroll volume on the Music Pill (pull request 174)
diff --git a/src/ui/modules/music/MusicPlayerService.js b/src/ui/modules/music/MusicPlayerService.js
index 4502ca7..4a1cdca 100644
--- a/src/ui/modules/music/MusicPlayerService.js
+++ b/src/ui/modules/music/MusicPlayerService.js
@@ -564,9 +564,41 @@ export const MusicPlayerService = GObject.registerClass({
         }

         changeVolume(step) {
-            const current = this._cachedProperty('Volume');
-            const currentVol = current ? current.unpack() : 0.5;
-            this._setPlayerProperty('Volume', new GLib.Variant('d', Math.max(0.0, Math.min(1.0, currentVol + step))));
+            if (!this._playerProxy || !this._cancellable) return;
+
+            // Some players (Firefox) never emit PropertiesChanged for Volume,
+            // so the proxy cache goes stale. Read the live value before each
+            // step, and batch notches that arrive while a read is in flight.
+            this._pendingVolumeStep = (this._pendingVolumeStep || 0) + step;
+            if (this._volumeQueryInFlight) return;
+            this._volumeQueryInFlight = true;
+
+            const busName = this._activePlayerBus;
+            this._playerProxy.call(
+                'org.freedesktop.DBus.Properties.Get',
+                new GLib.Variant('(ss)', [MPRIS_INTERFACE, 'Volume']),
+                Gio.DBusCallFlags.NONE,
+                1000,
+                this._cancellable,
+                (proxy, res) => {
+                    this._volumeQueryInFlight = false;
+                    const totalStep = this._pendingVolumeStep || 0;
+                    this._pendingVolumeStep = 0;
+
+                    let currentVol;
+                    try {
+                        [currentVol] = proxy.call_finish(res).recursiveUnpack();
+                    } catch (_e) {
+                        const cached = this._cachedProperty('Volume');
+                        currentVol = cached ? cached.unpack() : 0.5;
+                    }
+                    if (this._isStale(busName) || !this._playerProxy) return;
+
+                    const value = new GLib.Variant('d', Math.max(0.0, Math.min(1.0, currentVol + totalStep)));
+                    this._setPlayerProperty('Volume', value);
+                    this._playerProxy.set_cached_property('Volume', value);
+                }
+            );
         }

         toggleShuffle() {
DHRUVA_FIXES
)
# No overview hides the overview at GNOME's signal that it has started. GNOME often gives that signal before it comes
# to its extensions, at a first login above all, and the overview then stayed open.
overview_fixes=$(
	cat <<'OVERVIEW_FIXES'
fix: the overview closed also where GNOME starts before its extensions
--- a/extension.js
+++ b/extension.js
@@ -10,4 +10,7 @@
 export default class NoOverviewExtension {
     enable() {
+        // Tare: GNOME often says that it has started before it comes to this extension, and no signal comes then.
+        if (!Main.layoutManager._startingUp)
+            Main.overview.hide();
         Main.layoutManager.connectObject('startup-complete', () => Main.overview.hide(), this);
     }
OVERVIEW_FIXES
)

# ---------- Step 7: GNOME look ----------
# The dock's apps, the window buttons, Super+D, the yellow accent, Tare's icons and pointer, and GTK 3 apps in GNOME's
# light or dark style. The icons and GTK 3 apps follow the accent.
step_look() {
	local dock icons='' failed=
	apt_install gnome-themes-extra
	install_icons || failed=1
	# Also those of an earlier release, while a newer one could not be had.
	if [[ -e $root$icons_dir/Tare-yellow/index.theme && -e $root$icons_dir/Tare/index.theme ]]; then
		icons="
icon-theme='Tare-yellow'
cursor-theme='Tare'"
	fi
	dock=$(dock_apps)
	publish_settings 40-look "[org/gnome/shell]
favorite-apps=[$dock]

[org/gnome/desktop/wm/preferences]
button-layout='appmenu:minimize,maximize,close'

[org/gnome/desktop/wm/keybindings]
show-desktop=['<Super>d']

[org/gnome/desktop/interface]
accent-color='yellow'$icons"
	write_window_buttons
	write_accent_rules
	# A service of every user's session, but for the login screen's, which is one of a system account.
	write_file /usr/local/libexec/tare/gtk3-theme-auto "$theme_program" 755
	write_file /etc/systemd/user/gtk3-theme-auto.service "$theme_service"
	systemctl ${root:+--root="$root"} --global enable gtk3-theme-auto.service
	[[ -z $failed ]] || fail "Tare's icons $icons_version are not installed"
	ok "Dock, window buttons, Super+D, Tare's icons and GTK 3 apps in GNOME's style"
}

# Tare's icons and pointer: a release of tare-OS/tare-theme, whose archive is the one with this checksum. The installer
# image has the archive (build-debian-iso.sh, which reads these three lines). A newer release is a new version and
# its checksum here.
icons_version=1.1.0
icons_sha256=7d4214f0d837cd050c14a003f3946f7976a40bffd036b41adf8e0287cadcaa64
icons_address=https://github.com/tare-OS/tare-theme/releases/download/v$icons_version/tare-theme-$icons_version.tar.gz
# The pointer, and the icons in each of GNOME's accents. They are in /usr/share/icons and not in /usr/local/share/icons:
# X11 programs and GNOME look for a pointer there alone, and it is the one folder of icons a Flatpak app is shown.
icon_themes=(Tare Tare-{blue,teal,green,yellow,orange,red,pink,purple,slate})
icons_dir=/usr/share/icons

# The release is taken where a theme is missing or is of another release. Its script for the folders, which are
# Adwaita's in each accent's colour, stays on the computer with its table of colours: it runs each time, for an Adwaita
# that apt has updated since, and writes only what has changed. The two go in last, so that they are there only
# once every theme is.
install_icons() {
	local dir=$root$icons_dir tools=$root/usr/local/share/tare/icons new=$tmp_dir/icons theme needed=
	[[ -e $tools/folders ]] || needed=1
	for theme in "${icon_themes[@]}"; do
		grep -Fqx "X-Tare-Version=$icons_version" "$dir/$theme/index.theme" 2>/dev/null || needed=1
	done
	if [[ -n $needed ]]; then
		info "Installing Tare's icons $icons_version..."
		fetch_url "$icons_address" "$new.tar.gz" || return 1
		if [[ $(sha256sum <"$new.tar.gz") != "$icons_sha256  -" ]]; then
			notice "$icons_address is not the release of Tare's icons that the setup knows: it is not used"
			return 1
		fi
		mkdir -p "$new" "$dir" && tar -xzf "$new.tar.gz" --no-same-owner --no-same-permissions -C "$new" || return 1
		rm -rf -- "$tools" || return 1
		for theme in "${icon_themes[@]}"; do
			rm -rf -- "${dir:?}/$theme" && mv -- "$new/$theme" "$dir/" || return 1
		done
		mkdir -p "$tools" && mv -- "$new/shades" "$new/folders" "$tools/" || return 1
	fi
	bash "$tools/folders" "$dir/Adwaita" "$dir" ||
		notice "Adwaita's folder icons could not be read: folders keep their blue whatever the accent colour"
}

# The apps of the dock, as a list of GNOME's settings: those that Debian's GNOME has there and that are installed,
# with Firefox in the place of Firefox ESR, and LibreOffice.
dock_apps() {
	local app apps=()
	while IFS= read -r app; do
		[[ $app != firefox-esr.desktop || ! -e $root/usr/share/applications/firefox.desktop ]] || app=firefox.desktop
		if [[ -e $root/usr/share/applications/$app && " ${apps[*]} " != *" '$app' "* ]]; then
			apps+=("'$app'")
		fi
	done < <(
		GSETTINGS_BACKEND=memory gsettings get org.gnome.shell favorite-apps | grep -o "'[^']*'" | tr -d "'"
		echo libreoffice-startcenter.desktop
	)
	((${#apps[@]} == 0)) || printf '%s, ' "${apps[@]}" | sed 's/, $//'
}

# Minimize, maximize and close, set close together in GTK 4 apps. gtk.css is a file of each account, which GTK 4
# reads from no folder of the system: it goes where a new account's home is copied from, and into the home of each
# person's account that is there already and has none.
write_window_buttons() {
	local css=.config/gtk-4.0/gtk.css uid gid home dir
	write_file "/etc/skel/$css" '/* Tare: window buttons set close together */
windowcontrols {
  border-spacing: 0;
}
windowcontrols > button {
  margin: 0 1px;
}'
	while IFS=: read -r _ _ uid gid _ home _; do
		[[ $uid =~ ^[0-9]+$ && $gid =~ ^[0-9]+$ && $uid -ge 1000 && $uid -lt 60000 ]] || continue
		home=$root$home
		[[ $home == /?* && -d $home && ! -e $home/$css && ! -L $home/$css ]] || continue
		# The folders and the file are the account's own, as if it had made them.
		for dir in "$home/.config" "$home/.config/gtk-4.0"; do
			[[ -d $dir ]] || {
				mkdir "$dir"
				((EUID != 0)) || chown "$uid:$gid" "$dir"
			}
		done
		cp -- "$root/etc/skel/$css" "$home/$css"
		((EUID != 0)) || chown "$uid:$gid" "$home/$css"
	done <"$root/etc/passwd"
}

# GTK 3's Adwaita has its blue written out in each rule, so GTK 3 apps do not follow GNOME's accent colour by
# themselves. Its style sheets are inside GTK 3's library: the rules that carry the blue go from there into two
# files, light and dark, with a colour's name where the blue was, and the service below gives that name the accent's
# colour. They are those of the GTK 3 installed now; a run of the setup writes them again.
write_accent_rules() {
	local library variant rules
	library=$(find "$root/usr/lib" -maxdepth 2 -name libgtk-3.so.0 2>/dev/null | sed -n 1p)
	for variant in '' -dark; do
		if ! rules=$(gresource extract "$library" "/org/gtk/libgtk/theme/Adwaita/gtk-contained$variant.css" 2>/dev/null |
			accent_rules); then
			notice "GTK 3's Adwaita could not be read: GTK 3 apps keep their blue whatever the accent colour"
			return 0
		fi
		write_file "/usr/local/share/tare/gtk3-accent$variant.css" "$rules"
	done
}

# From one of those style sheets, read as input: every rule that carries the theme's blue, with only the
# declarations that have it, and @tare_accent where the blue was. A darker or lighter blue becomes that colour
# mixed with black or white, as much as gives the theme's own shade when the colour is its blue. The colour names
# the theme gives an app's own style sheet (theme_selected_bg_color) follow. Fails when the sheet has no such rule.
accent_rules() {
	# shellcheck disable=SC2016 # awk's own $0
	LC_ALL=C awk '
		function hexval(text, i, value) {
			value = 0
			text = tolower(text)
			for (i = 1; i <= length(text); i++) value = value * 16 + index("0123456789abcdef", substr(text, i, 1)) - 1
			return value
		}
		# Whether a colour is one of the blues of the theme: its hue, and enough of it to tell from a grey.
		function is_accent(r, g, b, max, min, hue) {
			max = r > g ? r : g
			if (b > max) max = b
			min = r < g ? r : g
			if (b < min) min = b
			if (max == 0 || (max - min) / max < 0.35 || max != b) return 0
			hue = 4 + (r - g) / (max - min)
			return hue >= 3.3 && hue <= 4.02
		}
		function distance(r, g, b, r2, g2, b2, d, e) {
			d = r > r2 ? r - r2 : r2 - r
			e = g > g2 ? g - g2 : g2 - g
			if (e > d) d = e
			e = b > b2 ? b - b2 : b2 - b
			return e > d ? e : d
		}
		# The name that stands for a blue: the accent itself, or the accent mixed with as much black or white as
		# brings the blue of the theme closest to this one.
		function name_of(r, g, b, key, p, d, best, found) {
			key = r "," g "," b
			if (key in names) return names[key]
			best = distance(r, g, b, base_r, base_g, base_b)
			found = "tare_accent"
			for (p = 1; p <= 99; p++) {
				d = distance(r, g, b, base_r * (100 - p) / 100, base_g * (100 - p) / 100, base_b * (100 - p) / 100)
				if (d < best) {
					best = d
					found = sprintf("tare_accent_k%02d", p)
				}
				d = distance(r, g, b, base_r + (255 - base_r) * p / 100, base_g + (255 - base_g) * p / 100,
					base_b + (255 - base_b) * p / 100)
				if (d < best) {
					best = d
					found = sprintf("tare_accent_w%02d", p)
				}
			}
			if (found != "tare_accent" && !(found in defined)) {
				defined[found] = 1
				defines = defines sprintf("@define-color %s mix(@tare_accent, %s, 0.%s);\n", found,
					found ~ /_k..$/ ? "black" : "white", substr(found, length(found) - 1))
			}
			return names[key] = found
		}
		# A declaration with the names of the accent where its blues were, or nothing when it has no blue.
		function recoloured(text, out, hit, token, part, n, r, g, b) {
			out = ""
			hit = 0
			while (match(text, /#[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]|rgba?\([^()]*\)/)) {
				token = substr(text, RSTART, RLENGTH)
				out = out substr(text, 1, RSTART - 1)
				text = substr(text, RSTART + RLENGTH)
				if (token ~ /^#/) {
					r = hexval(substr(token, 2, 2))
					g = hexval(substr(token, 4, 2))
					b = hexval(substr(token, 6, 2))
					n = 3
				} else {
					n = split(token, part, /[(), ]+/) - 2
					r = part[2] + 0
					g = part[3] + 0
					b = part[4] + 0
				}
				if ((n != 3 && n != 4) || !is_accent(r, g, b)) {
					out = out token
					continue
				}
				hit = 1
				out = out (n == 4 ? "alpha(@" name_of(r, g, b) ", " part[5] ")" : "@" name_of(r, g, b))
			}
			return hit ? out text : ""
		}
		{ sheet = sheet $0 "\n" }
		END {
			gsub(/\/\*[^*]*\*+([^\/*][^*]*\*+)*\//, "", sheet)
			# The blue of the theme, which every other blue is told from.
			if (!match(sheet, /@define-color theme_selected_bg_color #[0-9a-fA-F]+/)) exit 1
			base = substr(sheet, RSTART + RLENGTH - 6, 6)
			base_r = hexval(substr(base, 1, 2))
			base_g = hexval(substr(base, 3, 2))
			base_b = hexval(substr(base, 5, 2))
			blocks = split(sheet, block, "}")
			for (rule = 1; rule <= blocks; rule++) {
				at = index(block[rule], "{")
				if (!at) {
					# The names the theme gives its colours for the style sheet of an app, the ones that are blue.
					count = split(block[rule], declaration, ";")
					for (i = 1; i <= count; i++)
						if (match(declaration[i], /@define-color [a-z_]+ /)) {
							name = substr(declaration[i], RSTART, RLENGTH)
							text = recoloured(substr(declaration[i], RSTART + RLENGTH))
							if (text != "") named = named name text ";\n"
						}
					continue
				}
				selector = substr(block[rule], 1, at - 1)
				gsub(/[ \t\r\n]+/, " ", selector)
				sub(/^ /, "", selector)
				sub(/ $/, "", selector)
				# Not the steps of an animation, nor what holds them.
				if (selector == "" || selector ~ /^(@|from$|to$|[0-9.]+%$)/) continue
				count = split(substr(block[rule], at + 1), declaration, ";")
				body = ""
				for (i = 1; i <= count; i++) {
					gsub(/^[ \t\r\n]+|[ \t\r\n]+$/, "", declaration[i])
					text = recoloured(declaration[i])
					if (text != "") body = body " " text ";"
				}
				if (body != "") out = out selector " {" body " }\n"
			}
			if (out == "") exit 1
			printf "%s%s%s", defines, out, named
		}'
}

theme_program=$(
	cat <<'EOF'
#!/bin/sh
# Written by Tare (install.sh): GTK 3 apps follow GNOME's light or dark style and its accent colour. The colour goes
# into a file beside your gtk.css for GTK 3, which gets one line that asks for it the first time the accent is
# another than blue. A GTK 3 app takes the colour when it starts; one in a Flatpak sandbox does not read these files.
# Tare's icons are one theme for each accent, and follow it too.
rules=/usr/local/share/tare
css_dir=${XDG_CONFIG_HOME:-$HOME/.config}/gtk-3.0
import='@import url("tare-accent.css");'
apply() {
	case "$(gsettings get org.gnome.desktop.interface color-scheme)" in
	"'prefer-dark'") theme=Adwaita-dark file=$rules/gtk3-accent-dark.css ;;
	*) theme=Adwaita file=$rules/gtk3-accent.css ;;
	esac
	[ "$(gsettings get org.gnome.desktop.interface gtk-theme)" = "'$theme'" ] ||
		gsettings set org.gnome.desktop.interface gtk-theme "$theme"
	# GNOME's accent colours, as its GTK 4 apps draw them. Blue is the theme's own.
	case "$(gsettings get org.gnome.desktop.interface accent-color 2>/dev/null)" in
	"'teal'") colour='#2190a4' ;;
	"'green'") colour='#3a944a' ;;
	"'yellow'") colour='#c88800' ;;
	"'orange'") colour='#ed5b00' ;;
	"'red'") colour='#e62d42' ;;
	"'pink'") colour='#d56199' ;;
	"'purple'") colour='#9141ac' ;;
	"'slate'") colour='#6f8396' ;;
	*) colour= ;;
	esac
	if [ -n "$colour" ] && [ -f "$file" ]; then
		text="/* Tare: GTK 3 apps in GNOME's accent colour; written again when it or the style changes */
@import url(\"$file\");
@define-color tare_accent $colour;"
	elif [ -e "$css_dir/tare-accent.css" ]; then
		text='/* Tare: GTK 3 apps in their own blue; written again when the accent colour changes */'
	else
		return 0
	fi
	[ "$(cat "$css_dir/tare-accent.css" 2>/dev/null)" = "$text" ] || {
		mkdir -p "$css_dir"
		printf '%s\n' "$text" >"$css_dir/tare-accent.css"
	}
	# GTK 3 reads gtk.css: its first line asks for that file, and the rest of it stays as it is.
	[ -z "$colour" ] || grep -qxF "$import" "$css_dir/gtk.css" 2>/dev/null || {
		rest=$(cat "$css_dir/gtk.css" 2>/dev/null)
		printf '%s\n' "$import" ${rest:+"$rest"} >"$css_dir/gtk.css"
	}
}
# Another icon theme is your own choice and stays, and so do Tare's icons where the accent has no theme of theirs here.
apply_icons() {
	icons=$(gsettings get org.gnome.desktop.interface icon-theme)
	case $icons in
	"'Tare-blue'" | "'Tare-teal'" | "'Tare-green'" | "'Tare-yellow'" | "'Tare-orange'" | "'Tare-red'" | "'Tare-pink'" | \
		"'Tare-purple'" | "'Tare-slate'") ;;
	*) return 0 ;;
	esac
	accent=$(gsettings get org.gnome.desktop.interface accent-color 2>/dev/null | tr -d "'")
	[ "$icons" != "'Tare-$accent'" ] || return 0
	for folder in "${XDG_DATA_HOME:-$HOME/.local/share}/icons" /usr/local/share/icons /usr/share/icons; do
		if [ -f "$folder/Tare-$accent/index.theme" ]; then
			gsettings set org.gnome.desktop.interface icon-theme "Tare-$accent"
			return 0
		fi
	done
}
apply
apply_icons
gsettings monitor org.gnome.desktop.interface | while read -r key _; do
	case $key in
	color-scheme:) apply ;;
	accent-color:)
		apply
		apply_icons
		;;
	esac
done
EOF
)
theme_service="[Unit]
Description=GTK 3 apps and Tare's icons follow GNOME's light or dark style and accent colour
PartOf=graphical-session.target
After=graphical-session.target
ConditionUser=!@system

[Service]
ExecStart=/usr/local/libexec/tare/gtk3-theme-auto
Restart=on-failure

[Install]
WantedBy=graphical-session.target"

# ---------- Step 8: boot screen ----------
# Tare's boot screen where debian-late.sh has made it, and else the maker's logo, with GRUB's menu hidden. A computer
# that GRUB does not start keeps its own kernel options.
step_boot() {
	local theme=bgrt
	apt_install plymouth plymouth-themes
	[[ ! -e $root/usr/share/plymouth/themes/tare/tare.plymouth ]] || theme=tare
	# -R makes the initramfs anew, which has the theme.
	[[ $(PATH=$PATH:/usr/sbin plymouth-set-default-theme 2>/dev/null) == "$theme" ]] ||
		PATH=$PATH:/usr/sbin plymouth-set-default-theme -R "$theme"
	if [[ -f $root/etc/default/grub ]]; then
		changed=0
		write_file /etc/default/grub.d/tare-boot.cfg "$boot_options"
		((! changed)) || PATH=$PATH:/usr/sbin update-grub
	fi
	ok 'Boot screen, with the GRUB menu hidden: press Esc while the computer starts to see it'
}
# grub-mkconfig reads it with /bin/sh, after /etc/default/grub. One second of a hidden menu, not none: GRUB looks for
# Esc only while it waits. splash starts the boot screen, and loglevel=3 keeps the firmware's ACPI complaints off
# it; each is added once to the options already there. An empty GRUB_BACKGROUND is Debian's way to say no picture:
# without it Debian's blue wallpaper fills the screen for a moment. A picture you chose yourself stays.
boot_options=$(
	cat <<'EOF'
# Written by Tare (install.sh): the boot screen while the computer starts, and no GRUB menu.
# Press Esc while the computer starts to see the menu. To undo it, delete this file and run sudo update-grub.
GRUB_TIMEOUT=1
GRUB_TIMEOUT_STYLE=hidden
for tare_option in quiet splash loglevel=3; do
	case " $GRUB_CMDLINE_LINUX_DEFAULT " in
	*" $tare_option "*) ;;
	*) GRUB_CMDLINE_LINUX_DEFAULT="${GRUB_CMDLINE_LINUX_DEFAULT:+$GRUB_CMDLINE_LINUX_DEFAULT }$tare_option" ;;
	esac
done
[ -n "${GRUB_BACKGROUND+x}" ] || GRUB_BACKGROUND=
unset tare_option
EOF
)

# ---------- The steps ----------
steps=(packages shell firefox libreoffice software extensions look boot)
names=('System packages' 'Shell and prompt' Firefox LibreOffice 'GNOME Software' 'GNOME extensions' 'GNOME look'
	'Boot screen')
failed=()
for i in "${!steps[@]}"; do
	info "$((i + 1))/${#steps[@]} ${names[i]}"
	# Each in a shell of its own, which its first error ends. set -e has no effect in a command that is tested.
	set +e
	(
		set -e
		"step_${steps[i]}"
	)
	code=$?
	set -e
	((code == 0)) || failed+=("${names[i]}")
done
if ((${#failed[@]})); then
	list=$(printf '%s, ' "${failed[@]}")
	fail "Not finished: ${list%, }"
fi
ok 'Tare is set up'
