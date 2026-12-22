# shellcheck shell=bash
# Tare: the tests of the desktop setup, installers/install.sh. The test file at the top of the repository reads this
# file and runs its tests; test_dir, pass and the tags are its own.
: "${test_dir:?run these with: bash test}"

# A new Debian system in the folder $1/fs, and stand-ins for the commands the setup runs in $1/bin. apt has the
# packages it is asked for; $1/state lists what is installed, one "package version" a line, and $1/log every command.
# $1/install.sh is the setup, with the checksum of a small stand-in for the release of Tare's icons, $1/icons.tar.gz.
# Of the package tare-desktop-settings, which is installed before the setup runs, the system has what the setup
# uses: gtk.css for new accounts, the package's own file, and a stand-in for its script. The stand-ins for GNOME's,
# GTK's and GRUB's commands are for that script's own test (tests/packages.sh): the setup runs none of them.
setup_system() {
	local root=$1 command theme sum
	mkdir -p "$root/bin" "$root/fs/etc/default" "$root/fs/usr/share/applications" "$root/fs/home/ana" \
		"$root/fs/home/rui/.config/gtk-4.0" "$root/fs/var/lib/daemon" "$root/fs/usr/lib/x86_64-linux-gnu" \
		"$root/fs/etc/skel/.config/gtk-4.0" "$root/fs/usr/libexec/tare"
	: >"$root/log"
	: >"$root/fs/usr/lib/x86_64-linux-gnu/libgtk-3.so.0"
	echo 'firefox-esr 140.0-1' >"$root/state"
	echo '# Debian' >"$root/fs/etc/bash.bashrc"
	echo 'LANG=pt_PT.UTF-8' >"$root/fs/etc/default/locale"
	cp packages/settings/gtk.css "$root/fs/etc/skel/.config/gtk-4.0/gtk.css"
	ln -s "$root/bin/mock" "$root/fs/usr/libexec/tare/desktop-settings"
	touch "$root/fs/usr/share/applications/"{firefox-esr,org.gnome.Nautilus,org.gnome.Software}.desktop
	printf '%s\n' 'root:x:0:0:root:/root:/bin/bash' 'daemon:x:110:110::/var/lib/daemon:/usr/sbin/nologin' \
		'ana:x:1000:1000:Ana:/home/ana:/bin/bash' 'rui:x:1001:1001:Rui:/home/rui:/bin/bash' \
		'gone:x:1002:1002::/home/gone:/bin/bash' >"$root/fs/etc/passwd"
	echo '/* mine */' >"$root/fs/home/rui/.config/gtk-4.0/gtk.css"
	mkdir -p "$root/fs/usr/share/icons/Adwaita/scalable/places"
	echo blue >"$root/fs/usr/share/icons/Adwaita/scalable/places/folder.svg"
	for theme in Tare Tare-{blue,teal,green,yellow,orange,red,pink,purple,slate}; do
		mkdir -p "$root/icons/$theme/scalable/apps"
		printf '%s\n' '[Icon Theme]' "Name=$theme" "X-Tare-Version=$(sed -n 's/^icons_version=//p' installers/install.sh)" \
			>"$root/icons/$theme/index.theme"
		echo "$theme" >"$root/icons/$theme/scalable/apps/app.svg"
		echo "LibreOffice in $theme" >"$root/icons/$theme/scalable/apps/tare-libreoffice.svg"
		ln -s app.svg "$root/icons/$theme/scalable/apps/other-name.svg"
	done
	echo 'the shades' >"$root/icons/shades"
	# Its script for the folders: folders ADWAITA THEMES, with the shades beside it.
	cat >"$root/icons/folders" <<'EOF'
#!/usr/bin/env bash
set -e
[[ -s $1/scalable/places/folder.svg && -s $(dirname "$0")/shades ]]
mkdir -p "$2/Tare-teal/scalable/places"
echo "teal, not $(<"$1/scalable/places/folder.svg")" >"$2/Tare-teal/scalable/places/folder.svg"
EOF
	tar -C "$root/icons" -czf "$root/icons.tar.gz" .
	rm -r "$root/icons"
	sum=$(sha256sum <"$root/icons.tar.gz")
	sed "s/^icons_sha256=.*/icons_sha256=${sum%% *}/" installers/install.sh >"$root/install.sh"
	# While MOCK_BAD_KEY names a key, no download holds it. Mozilla's Firefox is there once its source is.
	cat >"$root/bin/mock" <<'EOF'
#!/usr/bin/env bash
printf '%s %s\n' "${0##*/}" "$*" >>"$MOCK/log"
last=${!#}
sources=$MOCK/fs/etc/apt/sources.list.d
case ${0##*/} in
dpkg) echo amd64 ;;
dpkg-query)
	version=$(awk -v package="$last" '$1 == package {print $2; exit}' "$MOCK/state")
	[[ -n $version ]] || exit 1
	case $* in
	*Status*) echo 'install ok installed' ;;
	*Version*) echo "$version" ;;
	esac
	;;
apt-cache)
	case $1:$last in
	policy:firefox)
		[[ -e $sources/mozilla.sources ]] && echo '  Candidate: 150.0~build1' || echo '  Candidate: (none)'
		;;
	policy:firefox-l10n-pt-pt | policy:libreoffice-l10n-pt) echo '  Candidate: 1' ;;
	policy:*) echo '  Candidate: (none)' ;;
	madison:firefox)
		[[ ! -e $sources/mozilla.sources ]] ||
			echo '   firefox | 150.0~build1 | https://packages.mozilla.org/apt mozilla/main amd64 Packages'
		;;
	esac
	;;
apt-get)
	case " $* " in
	*' update '*)
		# While MOCK_LOCKED names a file that is not there, another apt holds the lock of the lists.
		if [[ -n ${MOCK_LOCKED:-} && ! -e $MOCK_LOCKED ]]; then
			touch "$MOCK_LOCKED"
			echo 'E: Could not get lock /var/lib/apt/lists/lock. It is held by process 1 (apt-get)' >&2
			exit 100
		fi
		echo "sources: $(ls "$sources" 2>/dev/null | xargs)" >>"$MOCK/log"
		;;
	*' purge '*)
		sed -i "/^$last /d" "$MOCK/state"
		rm -f "$MOCK/fs/usr/share/applications/$last.desktop"
		;;
	*' install '*)
		[[ " $* " != *" ${MOCK_NO_PACKAGE:-none} "* ]] || exit 100
		packages=" $* "
		for package in ${packages#* install }; do
			case $package in
			-*) continue ;;
			firefox) echo 'firefox 150.0~build1' ;;
			*) echo "$package 1.0-1" ;;
			esac >>"$MOCK/state"
			echo "$package" >>"$MOCK/packages"
			case $package in
			firefox) touch "$MOCK/fs/usr/share/applications/firefox.desktop" ;;
			libreoffice-writer)
				touch "$MOCK/fs/usr/share/applications/libreoffice-writer.desktop"
				printf '%s\n' '[Desktop Entry]' 'Name=LibreOffice' 'Icon=libreoffice-startcenter' \
					'[Desktop Action Writer]' 'Name=Writer' \
					>"$MOCK/fs/usr/share/applications/libreoffice-startcenter.desktop"
				;;
			esac
		done
		;;
	esac
	;;
gpg)
	case $* in
	*--export*) [[ $last == "${MOCK_BAD_KEY:-}" ]] || echo "key $last" ;;
	esac
	;;
curl)
	while (($#)); do
		case $1 in
		-o) out=$2 ;;
		https://*) url=$1 ;;
		esac
		shift
	done
	[[ -z ${MOCK_NO_ADDRESS:-} || $url != *"$MOCK_NO_ADDRESS"* ]] || exit 22
	echo "$url" >>"$MOCK/addresses"
	case $url in
	*/tare-theme/*) cp "$MOCK/${MOCK_ICONS_FILE:-icons.tar.gz}" "$out" ;;
	*) echo "from $url" >"$out" ;;
	esac
	;;
gnome-shell) echo 'GNOME Shell 51.2' ;;
# Unpacked as root, an extension's files are root's alone.
gnome-extensions)
	umask 077
	name=$(sed -n 's#^from https://.*/download-extension/\(.*\)\.shell-extension\.zip.*#\1#p' "$last")
	mkdir -p "$XDG_DATA_HOME/gnome-shell/extensions/$name"
	echo '{}' >"$XDG_DATA_HOME/gnome-shell/extensions/$name/metadata.json"
	;;
# Debian's dock, cut to a few launchers, and for the theme service the style, the theme, the accent and the icons.
gsettings)
	case $* in
	'get org.gnome.shell favorite-apps')
		echo "['firefox-esr.desktop', 'org.gnome.Evolution.desktop', 'org.gnome.Nautilus.desktop', 'org.gnome.Software.desktop']"
		;;
	'get org.gnome.desktop.interface color-scheme') echo "'${MOCK_STYLE:-default}'" ;;
	'get org.gnome.desktop.interface gtk-theme') echo "'${MOCK_GTK:-Adwaita}'" ;;
	'get org.gnome.desktop.interface accent-color') echo "'${MOCK_ACCENT:-blue}'" ;;
	'get org.gnome.desktop.interface icon-theme') echo "'${MOCK_ICONS:-Adwaita}'" ;;
	'monitor org.gnome.desktop.interface') printf '%s\n' "font-name: 'Sans 11'" ${MOCK_CHANGES:+"$MOCK_CHANGES"} ;;
	esac
	;;
# Adwaita's style sheets as GTK 3's library holds them, cut to a few rules: its blue and two shades of it, a rule
# and a colour name with none, a comment and an animation. The dark one has a blue of its own.
gresource)
	[[ -z ${MOCK_NO_ADWAITA:-} ]] || exit 1
	case $last in
	*/gtk-contained.css)
		printf '%s\n' '/* Buttons } */' 'button { color: #2e3436; border-color: #3584e4; }' 'check:checked,' \
			'radio:checked { background-image: linear-gradient(#185fb4, rgba(53, 132, 228, 0.5)); color: #ffffff; }' \
			'@keyframes pulse { from { color: #3584e4; } to { color: #000000; } }' 'label { color: #2e3436; }' \
			'entry:focus { box-shadow: inset 0 0 0 1px #9ac2f2, 0 1px rgba(0, 0, 0, 0.07); }' \
			'@define-color theme_fg_color #2e3436;' '@define-color theme_selected_bg_color #3584e4;'
		;;
	*/gtk-contained-dark.css)
		printf '%s\n' 'row:selected { background-color: #15539e; border-color: #030c17; }' \
			'@define-color theme_selected_bg_color #15539e;'
		;;
	esac
	;;
# While MOCK_DCONF_FAIL is set, dconf cannot make its database.
dconf) [[ -z ${MOCK_DCONF_FAIL:-} ]] || exit 1 ;;
# The script of the package tare-desktop-settings, which the setup runs last: it says where it was told to work, and
# whether Tare's icons were there by then. While MOCK_SETTINGS_FAIL is set, a part of it fails.
desktop-settings)
	themes=${DPKG_ROOT-}/usr/share/icons
	[[ -e $themes/Tare-yellow/index.theme && -e $themes/Tare/index.theme ]] && icons=with || icons=without
	echo "desktop-settings: in ${DPKG_ROOT-no folder}, $icons Tare's icons" >>"$MOCK/log"
	[[ -z ${MOCK_SETTINGS_FAIL:-} ]] || exit 1
	;;
flatpak)
	case $1 in
	remotes) cat "$MOCK/remotes" 2>/dev/null ;;
	remote-add) echo "${*: -2:1}" >>"$MOCK/remotes" ;;
	esac
	;;
esac
exit 0
EOF
	chmod +x "$root/bin/mock"
	for command in apt-cache apt-get curl dconf dpkg dpkg-query flatpak gnome-extensions gnome-shell gpg gresource \
		gsettings sleep systemctl update-grub; do
		ln -s mock "$root/bin/$command"
	done
}

# The whole setup on a new system: its steps, and every package, download and file, by name. What is not in these
# lists is not part of Tare. Then the same again, which changes nothing.
test_setup() {
	local root="$test_dir/setup" run output before
	setup_system "$root"
	run=(env MOCK="$root" PATH="$root/bin:$PATH" TARE_ROOT="$root/fs" HOME="$root/home" bash "$root/install.sh")
	# What is left writes no settings: the package tare-desktop-settings has them.
	if grep -q 'publish_settings\|/etc/tare/\|/usr/local/libexec/tare\|gtk3-theme-auto\|tare-boot.cfg\|plymouth' installers/install.sh; then
		return 1
	fi
	output=$("${run[@]}" 2>&1)
	diff -u <(printf ' [ INFO ] %s\n' '1/7 System packages' '2/7 Firefox' '3/7 LibreOffice' '4/7 GNOME Software' \
		'5/7 GNOME extensions' "6/7 Tare's icons" '7/7 Desktop settings') <(grep -E ' [0-9]+/[0-9]+ ' <<<"$output")
	[[ $(tail -n 1 <<<"$output") == ' [  OK  ] Tare is set up' ]]
	# The stand-ins for the extensions have none of the lines that the fixes go to.
	if grep -E 'FAILED|NOTICE' <<<"$output" | grep -vE '(Dhruva|No overview): a fix does not fit'; then return 1; fi

	diff -u <(printf '%s\n' ca-certificates curl firefox firefox-l10n-pt-pt flatpak gh git \
		gnome-shell-extension-manager gnome-software gnome-software-plugin-flatpak gnupg jq \
		libjxl-tools libreoffice-calc libreoffice-gnome libreoffice-impress libreoffice-l10n-pt libreoffice-writer make \
		patch ripgrep shellcheck shfmt simple-scan starship) <(LC_ALL=C sort "$root/packages")
	diff -u - <(LC_ALL=C sort "$root/addresses") <<'EOF'
https://cli.github.com/packages/githubcli-archive-keyring.gpg
https://dl.flathub.org/repo/flathub.flatpakrepo
https://dl.flatpark.org/flatpark.flatpakrepo
https://extensions.gnome.org/download-extension/Bluetooth-Battery-Meter@maniacx.github.com.shell-extension.zip?shell_version=51
https://extensions.gnome.org/download-extension/appindicatorsupport@rgcjonas.gmail.com.shell-extension.zip?shell_version=51
https://extensions.gnome.org/download-extension/dhruva@narkagni.shell-extension.zip?shell_version=51
https://extensions.gnome.org/download-extension/hidetopbar@mathieu.bidon.ca.shell-extension.zip?shell_version=51
https://extensions.gnome.org/download-extension/no-overview@fthx.shell-extension.zip?shell_version=51
https://github.com/tare-OS/tare-theme/releases/download/v1.1.0/tare-theme-1.1.0.tar.gz
https://packages.mozilla.org/apt/repo-signing-key.gpg
EOF
	# Every file but those in /usr/share, which are the packages' and Tare's icons (test_setup_tare_icons). Of those in
	# /etc, bash.bashrc, locale and passwd were the system's, and gtk.css for new accounts the package's.
	diff -u - <(cd "$root/fs" && find . -path ./usr/share -prune -o -type f -size +0 -print | LC_ALL=C sort) <<'EOF'
./etc/apt/keyrings/github-cli.gpg
./etc/apt/keyrings/mozilla.gpg
./etc/apt/preferences.d/mozilla.pref
./etc/apt/sources.list.d/github-cli.sources
./etc/apt/sources.list.d/mozilla.sources
./etc/bash.bashrc
./etc/default/locale
./etc/passwd
./etc/skel/.config/gtk-4.0/gtk.css
./home/ana/.config/gtk-4.0/gtk.css
./home/rui/.config/gtk-4.0/gtk.css
./usr/local/share/gnome-shell/extensions/Bluetooth-Battery-Meter@maniacx.github.com/metadata.json
./usr/local/share/gnome-shell/extensions/appindicatorsupport@rgcjonas.gmail.com/metadata.json
./usr/local/share/gnome-shell/extensions/dhruva@narkagni/metadata.json
./usr/local/share/gnome-shell/extensions/hidetopbar@mathieu.bidon.ca/metadata.json
./usr/local/share/gnome-shell/extensions/no-overview@fthx/metadata.json
./usr/local/share/tare/icons/folders
./usr/local/share/tare/icons/shades
EOF

	# Every source is there before apt updates its lists, once: an update takes away the lists of a source that is
	# not there yet, which an install with no network has from the image.
	[[ $(grep '^sources: ' "$root/log") == 'sources: github-cli.sources mozilla.sources' ]]
	diff -u <(printf '%s\n' 'Types: deb' 'URIs: https://packages.mozilla.org/apt' 'Suites: mozilla' 'Components: main' \
		'Architectures: amd64' 'Signed-By: /etc/apt/keyrings/mozilla.gpg') "$root/fs/etc/apt/sources.list.d/mozilla.sources"
	grep -Fqx 'URIs: https://cli.github.com/packages' "$root/fs/etc/apt/sources.list.d/github-cli.sources"
	# Of each download, the one key that Tare knows.
	[[ $(<"$root/fs/etc/apt/keyrings/mozilla.gpg") == 'key 35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3' ]]
	[[ $(<"$root/fs/etc/apt/keyrings/github-cli.gpg") == 'key 7F38BBB59D064DBCB3D84D725612B36462313325' ]]
	diff -u <(printf '%s\n' 'Package: *' 'Pin: origin packages.mozilla.org' 'Pin-Priority: 1000') \
		"$root/fs/etc/apt/preferences.d/mozilla.pref"
	grep -q '^apt-get .* install -y --allow-downgrades firefox$' "$root/log"
	grep -q '^apt-get .* purge -y firefox-esr$' "$root/log"

	[[ $(stat -c %a "$root/fs/usr/local/share/gnome-shell/extensions/dhruva@narkagni/metadata.json") == 644 ]]
	[[ $(stat -c %a "$root/fs/usr/local/share/gnome-shell/extensions/dhruva@narkagni") == 755 ]]
	grep -Eq '^flatpak remote-add --system --if-not-exists flathub .*/flathub\.flatpakrepo$' "$root/log"
	grep -Eq '^flatpak remote-add --system --if-not-exists flatpark .*/flatpark\.flatpakrepo$' "$root/log"

	# The last step. gtk.css goes from the package's file, which stays as it is, into the home of a person's account
	# that has none.
	cmp "$root/fs/etc/skel/.config/gtk-4.0/gtk.css" packages/settings/gtk.css
	cmp "$root/fs/home/ana/.config/gtk-4.0/gtk.css" "$root/fs/etc/skel/.config/gtk-4.0/gtk.css"
	grep -Fq 'windowcontrols > button' "$root/fs/home/ana/.config/gtk-4.0/gtk.css"
	[[ $(<"$root/fs/home/rui/.config/gtk-4.0/gtk.css") == '/* mine */' ]]
	[[ ! -e $root/fs/var/lib/daemon/.config && ! -e $root/fs/home/gone && ! -e $root/home ]]
	# Then the package's script, strict, once, told where the system is, and with Tare's icons there for it to find:
	# it makes them GNOME's defaults, and LibreOffice's launcher, only where they are.
	[[ $(grep -c '^desktop-settings ' "$root/log") == 1 ]]
	grep -Fqx 'desktop-settings --strict' "$root/log"
	grep -Fqx "desktop-settings: in $root/fs, with Tare's icons" "$root/log"
	# The settings are that script's to make: the setup runs none of GNOME's, GTK's, systemd's or GRUB's commands for
	# them, and leaves the file that Bash reads alone.
	if grep -E '^(dconf|gsettings|gresource|systemctl|update-grub) ' "$root/log"; then return 1; fi
	[[ $(<"$root/fs/etc/bash.bashrc") == '# Debian' ]]

	# Run again: nothing is installed, downloaded or written, and what is missing comes back.
	before=$(cd "$root/fs" && find . -type f -exec md5sum {} + | sort)
	rm "$root/packages" "$root/addresses" "$root/fs/home/ana/.config/gtk-4.0/gtk.css"
	: >"$root/log"
	"${run[@]}" >/dev/null
	[[ ! -e $root/packages && ! -e $root/addresses ]]
	[[ $(cd "$root/fs" && find . -type f -exec md5sum {} + | sort) == "$before" ]]
	if grep -Eq '^(flatpak remote-add|gnome-extensions) ' "$root/log"; then
		return 1
	fi
	grep -Fqx 'desktop-settings --strict' "$root/log"
	# A gtk.css for new accounts that somebody took away is their choice: no account gets one, and nothing fails.
	rm "$root/fs/etc/skel/.config/gtk-4.0/gtk.css" "$root/fs/home/ana/.config/gtk-4.0/gtk.css"
	output=$("${run[@]}" 2>&1)
	[[ $(tail -n 1 <<<"$output") == ' [  OK  ] Tare is set up' ]]
	[[ ! -e $root/fs/home/ana/.config/gtk-4.0/gtk.css && ! -e $root/fs/etc/skel/.config/gtk-4.0/gtk.css ]]
	pass 'the setup: its steps, and every package, download and file it adds'
}

# What an install does when something is missing: the other steps still run, and the setup ends with an error that
# names the ones that did not.
test_setup_failures() {
	local root="$test_dir/setup-failures" run output
	setup_system "$root"
	run=(env MOCK="$root" PATH="$root/bin:$PATH" TARE_ROOT="$root/fs" HOME="$root/home" bash "$root/install.sh")
	# Without root it does nothing. (As root, it would run for real.)
	if ((EUID != 0)); then
		if output=$(env -u TARE_ROOT bash installers/install.sh 2>&1); then return 1; fi
		[[ $output == ' [FAILED] Run it as root: sudo bash installers/install.sh' ]]
	fi

	# A key that is not Mozilla's: no Mozilla source, and no Firefox from anywhere else. An extension that has no
	# release: the others are there, and the steps after it run, to the last.
	if output=$(MOCK_BAD_KEY=35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3 MOCK_NO_ADDRESS=hidetopbar "${run[@]}" 2>&1); then
		return 1
	fi
	grep -Fq 'does not hold the key 35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3' <<<"$output"
	[[ $(tail -n 1 <<<"$output") == ' [FAILED] Not finished: System packages, Firefox, GNOME extensions' ]]
	[[ ! -e $root/fs/etc/apt/sources.list.d/mozilla.sources && ! -e $root/fs/etc/apt/keyrings/mozilla.gpg ]]
	if grep -Eq '^firefox' "$root/packages" || grep -q ' purge ' "$root/log"; then return 1; fi
	grep -Fqx gh "$root/packages"
	[[ $(find "$root/fs/usr/local/share/gnome-shell/extensions" -name metadata.json | wc -l) == 4 ]]
	[[ -s $root/fs/usr/share/icons/Tare-yellow/index.theme && -s $root/fs/home/ana/.config/gtk-4.0/gtk.css ]]
	grep -Fqx 'desktop-settings --strict' "$root/log"
	# Debian's own Firefox is still there.
	grep -q '^firefox-esr ' "$root/state"

	# The next run, with all of it there, finishes the rest.
	output=$("${run[@]}" 2>&1)
	[[ $(tail -n 1 <<<"$output") == ' [  OK  ] Tare is set up' ]]
	[[ $(find "$root/fs/usr/local/share/gnome-shell/extensions" -name metadata.json | wc -l) == 5 ]]
	grep -q '^firefox 150' "$root/state"
	if grep -q '^firefox-esr ' "$root/state"; then return 1; fi

	# Another apt that holds the lists' lock is waited for.
	: >"$root/log"
	MOCK_LOCKED="$root/locked" "${run[@]}" >/dev/null
	[[ $(grep -c '^apt-get .*update' "$root/log") == 2 ]]
	grep -Fqx 'sleep 10' "$root/log"
	# A package that apt cannot install fails its own step alone.
	rm -r "$root"
	setup_system "$root"
	if output=$(MOCK_NO_PACKAGE=simple-scan "${run[@]}" 2>&1); then return 1; fi
	[[ $(tail -n 1 <<<"$output") == ' [FAILED] Not finished: LibreOffice' ]]
	# A part of the desktop's settings that the package's script could not make fails the last step: the script names
	# the part, and the setup the step.
	if output=$(MOCK_SETTINGS_FAIL=1 "${run[@]}" 2>&1); then return 1; fi
	grep -Fqx 'desktop-settings --strict' "$root/log"
	grep -Fq ' [FAILED] The settings of this computer could not all be made' <<<"$output"
	[[ $(tail -n 1 <<<"$output") == ' [FAILED] Not finished: Desktop settings' ]]
	# So does a system without the package tare-desktop-settings, which the error names: nothing of the step is done,
	# and the steps before it are.
	rm -r "$root"
	setup_system "$root"
	rm -r "$root/fs/usr/libexec" "$root/fs/etc/skel"
	if output=$("${run[@]}" 2>&1); then return 1; fi
	grep -Fq ' [FAILED] The package tare-desktop-settings is not installed' <<<"$output"
	[[ $(tail -n 1 <<<"$output") == ' [FAILED] Not finished: Desktop settings' ]]
	[[ ! -e $root/fs/home/ana/.config && -s $root/fs/usr/share/icons/Tare-yellow/index.theme ]]
	if grep -q '^desktop-settings' "$root/log"; then return 1; fi
	pass 'the setup: a step that fails is named, and the others still run'
}

# The downloads that the installer image has, each under the SHA-256 of its address, are taken from there, with no
# network at all.
test_setup_downloads() {
	local root="$test_dir/setup-downloads" run address saved
	setup_system "$root"
	run=(env MOCK="$root" PATH="$root/bin:$PATH" TARE_ROOT="$root/fs" HOME="$root/home" bash "$root/install.sh")
	"${run[@]}" >/dev/null
	mv "$root/addresses" "$test_dir/setup-addresses"
	rm -r "$root"
	setup_system "$root"
	mkdir "$root/downloads"
	while read -r address; do
		saved=$root/downloads/$(printf '%s' "$address" | sha256sum | cut -d' ' -f1)
		case $address in
		*/tare-theme/*) cp "$root/icons.tar.gz" "$saved" ;;
		*) echo "from $address" >"$saved" ;;
		esac
	done <"$test_dir/setup-addresses"
	TARE_DOWNLOADS="$root/downloads" "${run[@]}" >/dev/null
	[[ ! -e $root/addresses ]]
	[[ -s $root/fs/usr/local/share/gnome-shell/extensions/no-overview@fthx/metadata.json ]]
	[[ -s $root/fs/usr/share/icons/Tare-yellow/index.theme ]]
	pass "the setup: the installer image's downloads in place of the network"
}

# Tare's icons: a release of tare-OS/tare-theme, checked against the checksum the setup has, in /usr/share/icons, with
# the folders in each accent made from the Adwaita of the computer. What is made of them, GNOME's defaults and
# LibreOffice's launcher, is the package tare-desktop-settings's (test_packages_settings_script).
test_setup_tare_icons() {
	local root="$test_dir/setup-tare-icons" run output icons tools theme
	setup_system "$root"
	run=(env MOCK="$root" PATH="$root/bin:$PATH" TARE_ROOT="$root/fs" HOME="$root/home" bash "$root/install.sh")
	icons=$root/fs/usr/share/icons
	tools=$root/fs/usr/local/share/tare/icons
	# An archive that is not the one Tare knows: none of it is used, the step fails by name, and the last step still
	# runs, without the icons.
	echo 'something else' >"$root/other"
	if output=$(MOCK_ICONS_FILE=other "${run[@]}" 2>&1); then return 1; fi
	grep -Fq "is not the release of Tare's icons that the setup knows" <<<"$output"
	grep -Fq " [FAILED] Tare's icons 1.1.0 are not installed" <<<"$output"
	[[ $(tail -n 1 <<<"$output") == " [FAILED] Not finished: Tare's icons" ]]
	[[ $(ls "$icons") == Adwaita && ! -e $tools ]]
	grep -Fqx "desktop-settings: in $root/fs, without Tare's icons" "$root/log"
	# Nor when it cannot be downloaded.
	if output=$(MOCK_NO_ADDRESS=tare-theme "${run[@]}" 2>&1); then return 1; fi
	[[ $(tail -n 1 <<<"$output") == " [FAILED] Not finished: Tare's icons" && $(ls "$icons") == Adwaita ]]
	# The next run has it: nine themes and the pointer, each whole, which every user can read.
	"${run[@]}" >/dev/null
	diff -u <(printf '%s\n' Adwaita Tare Tare-{blue,green,orange,pink,purple,red,slate,teal,yellow}) <(LC_ALL=C ls "$icons")
	for theme in Tare Tare-blue Tare-yellow; do
		[[ $(<"$icons/$theme/scalable/apps/other-name.svg") == "$theme" ]]
	done
	[[ $(stat -c %a "$icons/Tare-blue") == 755 && $(stat -c %a "$icons/Tare-blue/index.theme") == 644 ]]
	[[ $(<"$icons/Tare-teal/scalable/places/folder.svg") == 'teal, not blue' ]]
	grep -Fqx "desktop-settings: in $root/fs, with Tare's icons" "$root/log"
	# Run again after an update of Adwaita, it makes the folders again, with nothing to download.
	rm "$root/addresses"
	echo 'another blue' >"$icons/Adwaita/scalable/places/folder.svg"
	"${run[@]}" >/dev/null
	[[ ! -e $root/addresses && $(<"$icons/Tare-teal/scalable/places/folder.svg") == 'teal, not another blue' ]]
	# A theme that is gone, or one of another release with a file this one does not have, is put right.
	rm -r "$icons/Tare-red"
	sed -i 's/^X-Tare-Version=.*/X-Tare-Version=0.9.0/' "$icons/Tare-blue/index.theme"
	touch "$icons/Tare-blue/old.svg"
	"${run[@]}" >/dev/null
	[[ $(<"$root/addresses") == */tare-theme/* && -s $icons/Tare-red/index.theme && ! -e $icons/Tare-blue/old.svg ]]
	if grep -rq '=0\.9\.0$' "$icons"; then return 1; fi
	# While a newer release cannot be downloaded, the icons that are there stay, for the last step to find.
	sed -i 's/^X-Tare-Version=.*/X-Tare-Version=0.9.0/' "$icons"/Tare*/index.theme
	: >"$root/log"
	if output=$(MOCK_NO_ADDRESS=tare-theme "${run[@]}" 2>&1); then return 1; fi
	[[ $(tail -n 1 <<<"$output") == " [FAILED] Not finished: Tare's icons" ]]
	[[ -s $icons/Tare-yellow/index.theme ]]
	grep -Fqx "desktop-settings: in $root/fs, with Tare's icons" "$root/log"
	# With no folder of Adwaita's to read, the setup says so and goes on: folders stay blue.
	rm -r "$icons/Adwaita"
	output=$("${run[@]}" 2>&1)
	grep -Fq "Adwaita's folder icons could not be read: folders keep their blue whatever the accent colour" <<<"$output"
	[[ $(tail -n 1 <<<"$output") == ' [  OK  ] Tare is set up' && ! -e $icons/Tare-teal/scalable/places ]]
	pass "the setup: Tare's icons and pointer, checked, with folders in each accent colour"
}

# The fixes to Dhruva: each goes into the release it fits, once, and one that does not fit is left out and named.
test_setup_dhruva() {
	local root="$test_dir/setup-dhruva" dhruva run output
	setup_system "$root"
	dhruva=$root/fs/usr/local/share/gnome-shell/extensions/dhruva@narkagni
	run=(env MOCK="$root" PATH="$root/bin:$PATH" TARE_ROOT="$root/fs" HOME="$root/home" bash "$root/install.sh")
	# Dhruva as extensions.gnome.org ships it, cut to the lines that the fixes find there.
	mkdir -p "$dhruva"
	sed -n "/<<'DHRUVA_FIXES'\$/,/^DHRUVA_FIXES\$/p" installers/install.sh | sed '1d;$d' | awk -v dir="$dhruva" '
		/^\+\+\+ b\// { file = dir "/" substr($0, 7); system("mkdir -p \"$(dirname \"" file "\")\""); next }
		/^@@/ { body = 1; next }
		/^(fix: |diff |index |--- )/ { body = 0; next }
		body && !/^\+/ { print substr($0, 2) >>file }'
	[[ $(find "$dhruva" -name '*.js' | wc -l) == 5 ]]
	output=$("${run[@]}")
	[[ $(grep -c 'Dhruva: ' <<<"$output") == 3 ]]
	grep -Fq "_isTrash" "$dhruva/src/ui/context-menu/AppContextMenu.js"
	[[ -z $(find "$dhruva" -name '*.orig' -o -name '*.rej') ]]
	# Run again, they are there already.
	output=$("${run[@]}")
	if grep -Fq 'Dhruva: ' <<<"$output"; then return 1; fi
	# A release that has other lines where a fix goes.
	echo 'if (isTrash(this.app)) attachTrashActions(this);' >"$dhruva/src/ui/context-menu/AppContextMenu.js"
	output=$("${run[@]}")
	[[ $(grep -F 'Dhruva: ' <<<"$output") == *"NOTICE"*"does not fit"* ]]
	[[ $(<"$dhruva/src/ui/context-menu/AppContextMenu.js") == 'if (isTrash(this.app)) attachTrashActions(this);' ]]
	pass 'the setup: the fixes to Dhruva, where they fit'
}

# No overview: the fix for a login where GNOME comes to the extension after it has started goes into the release it
# fits, once.
test_setup_overview() {
	local root="$test_dir/setup-overview" file run output
	setup_system "$root"
	file=$root/fs/usr/local/share/gnome-shell/extensions/no-overview@fthx/extension.js
	run=(env MOCK="$root" PATH="$root/bin:$PATH" TARE_ROOT="$root/fs" HOME="$root/home" bash "$root/install.sh")
	mkdir -p "${file%/*}"
	# As extensions.gnome.org ships it.
	cat >"$file" <<'EOF'
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

export default class NoOverviewExtension {
    enable() {
        Main.layoutManager.connectObject('startup-complete', () => Main.overview.hide(), this);
    }

    disable() {
        Main.layoutManager.disconnectObject(this);
    }
}
EOF
	output=$("${run[@]}")
	[[ $(grep -c 'No overview: ' <<<"$output") == 1 ]]
	# It hides the overview at once where GNOME has started already, and else at its signal, as before.
	diff -u - "$file" <<'EOF'
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

export default class NoOverviewExtension {
    enable() {
        // Tare: GNOME often says that it has started before it comes to this extension, and no signal comes then.
        if (!Main.layoutManager._startingUp)
            Main.overview.hide();
        Main.layoutManager.connectObject('startup-complete', () => Main.overview.hide(), this);
    }

    disable() {
        Main.layoutManager.disconnectObject(this);
    }
}
EOF
	# Run again, it is there already.
	output=$("${run[@]}")
	if grep -Fq 'No overview: ' <<<"$output"; then return 1; fi
	pass 'the setup: the fix to No overview, for a login where GNOME starts first'
}
