#!/usr/bin/env bash
# Tare: the setup of the desktop. The Debian installer runs it at the end of an install (debian-late.sh), as root
# inside the new system, and the package tare-desktop-settings has it there as /usr/share/tare/install.sh: run again,
# it puts back what is missing and leaves the rest as it is.
#
# Usage: sudo bash install.sh
#
# It installs and downloads what Tare is made of, for every user of the computer: the tools of a terminal, Mozilla's
# Firefox, LibreOffice, GNOME Software with Flatpak, five extensions of GNOME, and Tare's icons. The settings of the
# desktop are not written here. They are the package tare-desktop-settings's, which is installed before the setup
# runs, and whose script the last step runs, for the settings that depend on what is installed by then. Every package
# comes from Debian, but for Firefox and the GitHub CLI, which come from their makers' own apt repositories: apt
# updates all of them. A step that fails does not stop the others: the setup then ends with an error that names it.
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
# write_file FILE TEXT: write a file of the system whole, unless it has that text already.
write_file() {
	local file=$root$1
	if [[ -f $file && $(<"$file") == "$2" ]]; then
		return 0
	fi
	mkdir -p "${file%/*}"
	printf '%s\n' "$2" >"$file.new"
	chmod 644 "$file.new"
	mv -f -- "$file.new" "$file"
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

# ---------- Step 1: system packages ----------
# git with GitHub's own command-line tool, make, the tools for JSON, searching and shell scripts, and Starship, the
# prompt that the shell's settings in tare-desktop-settings start.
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

# ---------- Step 2: Firefox ----------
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

# ---------- Step 3: LibreOffice ----------
# Writer, Calc and Impress, drawn with GTK, and GNOME's Document Scanner. The dock gets one launcher for all of
# them, the Start Center, with an icon of Tare's own (tare-desktop-settings).
step_libreoffice() {
	local pack
	pack=$(language_pack libreoffice-l10n)
	apt_install libreoffice-writer libreoffice-calc libreoffice-impress libreoffice-gnome simple-scan ${pack:+"$pack"}
	ok 'LibreOffice Writer, Calc and Impress, and Document Scanner'
}

# ---------- Step 4: GNOME Software ----------
# GNOME Software installs and updates Debian's packages and Flatpak apps, which come from Flathub and FlatPark, for
# every user. Debian's app catalogue has its icons in JPEG XL, and GTK 4 draws nothing for such an app icon: with
# djxl, of libjxl-tools, a program of tare-desktop-settings makes them PNG.
step_software() {
	apt_install gnome-software gnome-software-plugin-flatpak flatpak libjxl-tools
	add_remote flathub https://dl.flathub.org/repo/flathub.flatpakrepo
	add_remote flatpark https://dl.flatpark.org/flatpark.flatpakrepo
	ok 'GNOME Software with Flathub and FlatPark'
}
add_remote() {
	local file=$tmp_dir/$1.flatpakrepo
	! grep -Fqx "$1" < <(flatpak remotes --system --columns=name 2>/dev/null) || return 0
	fetch_url "$2" "$file"
	flatpak remote-add --system --if-not-exists "$1" "$file"
}

# ---------- Step 5: GNOME extensions ----------
# From extensions.gnome.org, in their releases for this GNOME Shell and for every user: Dhruva (the dock),
# AppIndicator (tray icons), Bluetooth Battery Meter, Hide Top Bar, and No overview at start-up, which lands a
# login on the desktop. Extension Manager lists and updates them. That they are switched on, and their settings, are
# GNOME's defaults in tare-desktop-settings, which names the same five.
extensions=(dhruva@narkagni appindicatorsupport@rgcjonas.gmail.com Bluetooth-Battery-Meter@maniacx.github.com
	hidetopbar@mathieu.bidon.ca no-overview@fthx)
extensions_dir=$root/usr/local/share/gnome-shell/extensions
step_extensions() {
	local extension version missing=()
	apt_install gnome-shell-extension-manager
	[[ $(gnome-shell --version) =~ ([0-9]+) ]] || fail 'Could not read the version of GNOME Shell'
	version=${BASH_REMATCH[1]}
	for extension in "${extensions[@]}"; do
		install_extension "$extension" "$version" || missing+=("$extension")
	done
	fix_extension dhruva@narkagni Dhruva "$dhruva_fixes"
	fix_extension no-overview@fthx 'No overview' "$overview_fixes"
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

# ---------- Step 6: Tare's icons ----------
# Tare's icons and pointer, with the folders in each of GNOME's accents. The script of tare-desktop-settings makes
# them GNOME's defaults, and gives LibreOffice's launcher Tare's icon, only where the icons are: so this step comes
# before the last, which runs it.
step_icons() {
	install_icons || fail "Tare's icons $icons_version are not installed"
	ok "Tare's icons and pointer, with folders in each accent colour"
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

# ---------- Step 7: desktop settings ----------
# The settings are the package tare-desktop-settings's, which debian-late.sh installs before the setup: those that
# are the same on every computer are its files, and its script makes the others of what is installed here (the dock's
# apps, Tare's icons as GNOME's defaults, LibreOffice's launcher, the accent rules of GTK 3 apps). dpkg runs that
# script too, each time one of them changes, and without ever failing. Here it runs once more, last and strict: a
# part it cannot make fails this step. The setup's own part is gtk.css for the accounts that are there.
step_settings() {
	local script=$root/usr/libexec/tare/desktop-settings
	[[ -x $script ]] || fail 'The package tare-desktop-settings is not installed'
	write_window_buttons
	# It names each part that it could not make. DPKG_ROOT is where it works: empty on a real system.
	DPKG_ROOT=$root "$script" --strict || fail 'The settings of this computer could not all be made'
	ok "Window buttons for the accounts that are there, and the desktop's settings from tare-desktop-settings"
}

# Minimize, maximize and close, set close together in GTK 4 apps. gtk.css is a file of each account, which GTK 4
# reads from no folder of the system: the package has it where a new account's home is copied from, and from there
# it goes into the home of each person's account that is there already and has none. That is done here, once, and
# not by the package's script, which root runs at every update: it would follow links that an account controls, and
# put back a file someone deleted. Where the file for new accounts was taken away, no account gets one.
write_window_buttons() {
	local css=.config/gtk-4.0/gtk.css uid gid home dir
	[[ -f $root/etc/skel/$css ]] || return 0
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

# ---------- The steps ----------
steps=(packages firefox libreoffice software extensions icons settings)
names=('System packages' Firefox LibreOffice 'GNOME Software' 'GNOME extensions' "Tare's icons" 'Desktop settings')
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
