# shellcheck shell=bash
# Tare: the tests of the desktop setup, installers/install.sh. The test file at the top of the repository reads this
# file and runs its tests; test_dir, pass and the tags are its own.
: "${test_dir:?run these with: bash test}"

# Where an account has its own extensions, in its home, and the three that Tare puts there.
readonly home_extensions=.local/share/gnome-shell/extensions
readonly coverflow_home=$home_extensions/CoverflowAltTab@palatis.blogspot.com
readonly tiling_home=$home_extensions/tiling-assistant@leleat-on-github
readonly usb_home=$home_extensions/true-usb-progress@ktauchathuranga.github.io

# A new Debian system in the folder $1/fs, and stand-ins for the commands the setup runs in $1/bin. apt has the
# packages it is asked for; $1/state lists what is installed, one "package version" a line, and $1/log every command.
# $1/install.sh is the setup.
# Of the package tare-desktop-settings, which is installed before the setup runs, the system has what the setup
# uses: gtk.css, and stand-ins for Tiling Assistant, Coverflow Alt-Tab and True USB Write Progress, for new accounts, and a stand-in for its
# script. The stand-ins for GNOME's,
# GTK's and GRUB's commands are for that script's own test (tests/packages.sh): the setup runs none of them.
setup_system() {
	local root=$1 command
	mkdir -p "$root/bin" "$root/fs/etc/default" "$root/fs/usr/share/applications" "$root/fs/home/ana" \
		"$root/fs/home/rui/.config/gtk-4.0" "$root/fs/var/lib/daemon" "$root/fs/usr/lib/x86_64-linux-gnu" \
		"$root/fs/etc/skel/.config/gtk-4.0" "$root/fs/usr/libexec/tare"
	: >"$root/log"
	: >"$root/fs/usr/lib/x86_64-linux-gnu/libgtk-3.so.0"
	echo 'firefox-esr 140.0-1' >"$root/state"
	echo '# Debian' >"$root/fs/etc/bash.bashrc"
	echo 'LANG=pt_PT.UTF-8' >"$root/fs/etc/default/locale"
	cp packages/settings/gtk.css "$root/fs/etc/skel/.config/gtk-4.0/gtk.css"
	mkdir -p "$root/fs/etc/skel/$tiling_home/schemas" "$root/fs/home/rui/$tiling_home"
	echo '{"version": 94}' >"$root/fs/etc/skel/$tiling_home/metadata.json"
	echo 'the schemas' >"$root/fs/etc/skel/$tiling_home/schemas/gschemas.compiled"
	mkdir "$root/fs/etc/skel/$coverflow_home" "$root/fs/etc/skel/$usb_home"
	echo '{"version": 97}' >"$root/fs/etc/skel/$usb_home/metadata.json"
	echo '{"version": 96}' >"$root/fs/etc/skel/$coverflow_home/metadata.json"
	echo '{"version": 95}' >"$root/fs/home/rui/$tiling_home/metadata.json"
	ln -s "$root/bin/mock" "$root/fs/usr/libexec/tare/desktop-settings"
	# The file of tare-desktop-settings that keeps crash dumps off.
	mkdir -p "$root/fs/etc/systemd/coredump.conf.d"
	printf '%s\n' '[Coredump]' 'Storage=none' 'ProcessSizeMax=0' >"$root/fs/etc/systemd/coredump.conf.d/tare-coredump-off.conf"
	touch "$root/fs/usr/share/applications/"{firefox-esr,org.gnome.{Nautilus,Ptyxis,Settings,Software,TextEditor}}.desktop
	printf '%s\n' 'root:x:0:0:root:/root:/bin/bash' 'daemon:x:110:110::/var/lib/daemon:/usr/sbin/nologin' \
		'ana:x:1000:1000:Ana:/home/ana:/bin/bash' 'rui:x:1001:1001:Rui:/home/rui:/bin/bash' \
		'gone:x:1002:1002::/home/gone:/bin/bash' >"$root/fs/etc/passwd"
	echo '/* mine */' >"$root/fs/home/rui/.config/gtk-4.0/gtk.css"
	mkdir -p "$root/fs/usr/share/icons/Adwaita/scalable/places"
	echo blue >"$root/fs/usr/share/icons/Adwaita/scalable/places/folder.svg"
	cp installers/install.sh "$root/install.sh"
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
	# The tools the setup can do without: apt has each, but for the ones MOCK_GONE names, which Debian testing does
	# not have. apt does not know those: it says nothing of them, and an install that names one stops.
	policy:jq | policy:ripgrep | policy:shellcheck | policy:shfmt | policy:starship | policy:rustup | policy:fastfetch | \
		policy:gnome-boxes | policy:amberol | policy:libpam-fprintd | policy:simple-scan)
		[[ " ${MOCK_GONE:-} " == *" $last "* ]] || echo '  Candidate: 1.0-1'
		;;
	# The two packages that are left out with Boxes: apt knows each by its name, also where it has no version of it,
	# but for the ones MOCK_UNKNOWN names. Of those it says nothing.
	policy:libvirt-daemon-driver-storage-*)
		[[ " ${MOCK_UNKNOWN:-} " == *" $last "* ]] || echo '  Candidate: (none)'
		;;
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
		for package in ${MOCK_GONE:-}; do
			[[ " $* " != *" $package "* ]] || exit 100
		done
		# Nor of one that names, with its mark, a package it does not know.
		for package in ${MOCK_UNKNOWN:-}; do
			[[ " $* " != *" $package- "* ]] || exit 100
		done
		packages=" $* "
		for package in ${packages#* install }; do
			case $package in
			-*) continue ;;
			# A name with apt's mark, a - at its end, is not to be installed: apt removes that package where it
			# is installed.
			*-)
				sed -i "/^${package%-} /d" "$MOCK/state"
				continue
				;;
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
	echo "from $url" >"$out"
	;;
# For the theme service: the style, the theme, the accent and the icons.
gsettings)
	case $* in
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
	[[ -e $themes/Tare-yellow/index.theme && -d $themes/Tare/cursors ]] && icons=with || icons=without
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
	for command in apt-cache apt-get curl dconf dpkg dpkg-query flatpak gpg gresource gsettings sleep systemctl \
		update-grub; do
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
	diff -u <(printf ' [ INFO ] %s\n' '1/5 System packages' '2/5 Firefox' '3/5 LibreOffice' '4/5 Tare Store' \
		'5/5 Desktop settings') <(grep -E ' [0-9]+/[0-9]+ ' <<<"$output")
	[[ $(tail -n 1 <<<"$output") == ' [  OK  ] Tare is set up' ]]
	if grep -E 'FAILED|NOTICE' <<<"$output"; then return 1; fi

	diff -u <(printf '%s\n' amberol ca-certificates curl fastfetch firefox firefox-l10n-pt-pt flatpak gh git \
		gnome-boxes gnome-shell-extension-manager gnupg jq \
		libjxl-tools libpam-fprintd libreoffice-calc libreoffice-gnome libreoffice-impress libreoffice-l10n-pt \
		libreoffice-writer make \
		ripgrep rustup shellcheck shfmt simple-scan starship systemd-coredump tare-store) <(LC_ALL=C sort "$root/packages")
	diff -u - <(LC_ALL=C sort "$root/addresses") <<'EOF'
https://cli.github.com/packages/githubcli-archive-keyring.gpg
https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/8793F200.pub
https://dl.flathub.org/repo/flathub.flatpakrepo
https://dl.flatpark.org/flatpark.flatpakrepo
https://download.docker.com/linux/debian/gpg
https://packages.mozilla.org/apt/repo-signing-key.gpg
EOF
	# Every file but those in /usr/share, which are the packages'. No extension and no icon is among them: Tare's dock,
	# top bar and theme are packages of their own (tests/packages.sh). Of those in /etc, bash.bashrc, locale and passwd were the system's, and
	# gtk.css and the two extensions for new accounts the package's.
	diff -u - <(cd "$root/fs" && find . -path ./usr/share -prune -o -type f -size +0 -print | LC_ALL=C sort) <<'EOF'
./etc/apt/keyrings/docker.gpg
./etc/apt/keyrings/github-cli.gpg
./etc/apt/keyrings/mozilla.gpg
./etc/apt/keyrings/nvidia.gpg
./etc/apt/preferences.d/docker.pref
./etc/apt/preferences.d/mozilla.pref
./etc/apt/preferences.d/nvidia.pref
./etc/apt/sources.list.d/docker.sources
./etc/apt/sources.list.d/github-cli.sources
./etc/apt/sources.list.d/mozilla.sources
./etc/apt/sources.list.d/nvidia.sources
./etc/bash.bashrc
./etc/default/locale
./etc/passwd
./etc/skel/.config/gtk-4.0/gtk.css
./etc/skel/.local/share/gnome-shell/extensions/CoverflowAltTab@palatis.blogspot.com/metadata.json
./etc/skel/.local/share/gnome-shell/extensions/tiling-assistant@leleat-on-github/metadata.json
./etc/skel/.local/share/gnome-shell/extensions/tiling-assistant@leleat-on-github/schemas/gschemas.compiled
./etc/skel/.local/share/gnome-shell/extensions/true-usb-progress@ktauchathuranga.github.io/metadata.json
./etc/systemd/coredump.conf.d/tare-coredump-off.conf
./home/ana/.config/gtk-4.0/gtk.css
./home/ana/.local/share/gnome-shell/extensions/CoverflowAltTab@palatis.blogspot.com/metadata.json
./home/ana/.local/share/gnome-shell/extensions/tiling-assistant@leleat-on-github/metadata.json
./home/ana/.local/share/gnome-shell/extensions/tiling-assistant@leleat-on-github/schemas/gschemas.compiled
./home/ana/.local/share/gnome-shell/extensions/true-usb-progress@ktauchathuranga.github.io/metadata.json
./home/rui/.config/gtk-4.0/gtk.css
./home/rui/.local/share/gnome-shell/extensions/CoverflowAltTab@palatis.blogspot.com/metadata.json
./home/rui/.local/share/gnome-shell/extensions/tiling-assistant@leleat-on-github/metadata.json
./home/rui/.local/share/gnome-shell/extensions/true-usb-progress@ktauchathuranga.github.io/metadata.json
EOF

	# Every source is there before apt updates its lists, once: an update takes away the lists of a source that is
	# not there yet, which an install with no network has from the image.
	[[ $(grep '^sources: ' "$root/log") == 'sources: docker.sources github-cli.sources mozilla.sources nvidia.sources' ]]
	diff -u <(printf '%s\n' 'Types: deb' 'URIs: https://packages.mozilla.org/apt' 'Suites: mozilla' 'Components: main' \
		'Architectures: amd64' 'Signed-By: /etc/apt/keyrings/mozilla.gpg') "$root/fs/etc/apt/sources.list.d/mozilla.sources"
	grep -Fqx 'URIs: https://cli.github.com/packages' "$root/fs/etc/apt/sources.list.d/github-cli.sources"
	# NVIDIA's repository is one folder, with no components. Nothing is installed from it (the packages, above),
	# and Debian's dkms stays ahead of the one it has.
	diff -u <(printf '%s\n' 'Types: deb' 'URIs: https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/' \
		'Suites: /' 'Architectures: amd64' 'Signed-By: /etc/apt/keyrings/nvidia.gpg') "$root/fs/etc/apt/sources.list.d/nvidia.sources"
	[[ $(<"$root/fs/etc/apt/keyrings/nvidia.gpg") == 'key 02182E60104FCDC26EAE1B8597A5D4CB8793F200' ]]
	diff -u <(printf '%s\n' 'Package: dkms dh-dkms dkms-*' 'Pin: origin developer.download.nvidia.com' 'Pin-Priority: 100') \
		"$root/fs/etc/apt/preferences.d/nvidia.pref"
	# Docker's repository is the one for Debian's stable release, the newest Docker has, with its packages in the
	# component stable. Nothing is installed from it (the packages, above), and it gives only what Debian does not
	# have: a package that both have stays Debian's.
	diff -u <(printf '%s\n' 'Types: deb' 'URIs: https://download.docker.com/linux/debian' 'Suites: trixie' \
		'Components: stable' 'Architectures: amd64' 'Signed-By: /etc/apt/keyrings/docker.gpg') \
		"$root/fs/etc/apt/sources.list.d/docker.sources"
	[[ $(<"$root/fs/etc/apt/keyrings/docker.gpg") == 'key 9DC858229FC7DD38854AE2D88D81803C0EBFCD88' ]]
	diff -u <(printf '%s\n' 'Package: *' 'Pin: origin download.docker.com' 'Pin-Priority: 100') \
		"$root/fs/etc/apt/preferences.d/docker.pref"
	# Of each download, the one key that Tare knows.
	[[ $(<"$root/fs/etc/apt/keyrings/mozilla.gpg") == 'key 35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3' ]]
	[[ $(<"$root/fs/etc/apt/keyrings/github-cli.gpg") == 'key 7F38BBB59D064DBCB3D84D725612B36462313325' ]]
	diff -u <(printf '%s\n' 'Package: *' 'Pin: origin packages.mozilla.org' 'Pin-Priority: 1000') \
		"$root/fs/etc/apt/preferences.d/mozilla.pref"
	# Two runs of apt install all of it: what adding a repository takes, and then, with the repositories there,
	# what every step installs, at once. Each run reads apt's lists and ends with the triggers of what it installed,
	# so one for each step and kind of package would be six. Mozilla's Firefox is in it, to take the place of
	# Debian's, and the tools the system works without, which apt has here. Boxes is one of them, and apt is told to
	# leave out the two of libvirt's storage drivers that it recommends and that bring lvm2 and open-iscsi: each is
	# named with apt's mark, a - at its end.
	[[ $(grep -c '^apt-get .* install ' "$root/log") == 2 ]]
	[[ $(grep '^apt-get .* install ' "$root/log" | sed -n '1s/^.* install //p') == '-y ca-certificates curl gnupg' ]]
	[[ $(grep '^apt-get .* install ' "$root/log" | sed -n '2s/^.* install //p') == "-y --allow-downgrades git gh make \
gnome-shell-extension-manager systemd-coredump libreoffice-writer libreoffice-calc libreoffice-impress libreoffice-gnome \
tare-store flatpak libjxl-tools jq ripgrep shellcheck shfmt starship rustup fastfetch gnome-boxes amberol libpam-fprintd simple-scan \
libreoffice-l10n-pt \
firefox firefox-l10n-pt-pt libvirt-daemon-driver-storage-logical- libvirt-daemon-driver-storage-iscsi-" ]]
	grep -q '^apt-get .* purge -y firefox-esr$' "$root/log"

	[[ ! -e $root/fs/usr/local/share/gnome-shell && $(ls "$root/fs/usr/share/icons") == Adwaita ]]
	grep -Eq '^flatpak remote-add --system --if-not-exists flathub .*/flathub\.flatpakrepo$' "$root/log"
	grep -Eq '^flatpak remote-add --system --if-not-exists flatpark .*/flatpark\.flatpakrepo$' "$root/log"

	# The last step. gtk.css goes from the package's file, which stays as it is, into the home of a person's account
	# that has none.
	cmp "$root/fs/etc/skel/.config/gtk-4.0/gtk.css" packages/settings/gtk.css
	cmp "$root/fs/home/ana/.config/gtk-4.0/gtk.css" "$root/fs/etc/skel/.config/gtk-4.0/gtk.css"
	grep -Fq 'windowcontrols > button' "$root/fs/home/ana/.config/gtk-4.0/gtk.css"
	[[ $(<"$root/fs/home/rui/.config/gtk-4.0/gtk.css") == '/* mine */' ]]
	# So do Tiling Assistant, Coverflow Alt-Tab and True USB Write Progress, whole. Who has one of them keeps it, whatever its version, and gets
	# the others.
	diff -r "$root/fs/etc/skel/$home_extensions" "$root/fs/home/ana/$home_extensions"
	diff -r "$root/fs/etc/skel/$coverflow_home" "$root/fs/home/rui/$coverflow_home"
	diff -r "$root/fs/etc/skel/$usb_home" "$root/fs/home/rui/$usb_home"
	[[ $(<"$root/fs/home/rui/$tiling_home/metadata.json") == '{"version": 95}' ]]
	[[ ! -e $root/fs/var/lib/daemon/.config && ! -e $root/fs/var/lib/daemon/.local && ! -e $root/fs/home/gone && ! -e $root/home ]]
	# Then the package's script, strict, once, told where the system is.
	[[ $(grep -c '^desktop-settings ' "$root/log") == 1 ]]
	grep -Fqx 'desktop-settings --strict' "$root/log"
	grep -q "^desktop-settings: in $root/fs, " "$root/log"
	# The settings are that script's to make: the setup runs none of GNOME's, GTK's, systemd's or GRUB's commands for
	# them, and leaves the file that Bash reads alone.
	if grep -E '^(dconf|gsettings|gresource|systemctl|update-grub) ' "$root/log"; then return 1; fi
	[[ $(<"$root/fs/etc/bash.bashrc") == '# Debian' ]]

	# Run again: nothing is installed, downloaded or written, and what is missing comes back.
	before=$(cd "$root/fs" && find . -type f -exec md5sum {} + | sort)
	rm "$root/packages" "$root/addresses" "$root/fs/home/ana/.config/gtk-4.0/gtk.css"
	rm -r "${root:?}/fs/home/ana/.local"
	: >"$root/log"
	"${run[@]}" >/dev/null
	[[ ! -e $root/packages && ! -e $root/addresses ]]
	# With Boxes installed, apt is told nothing of the two drivers: its mark would remove one that was added since.
	if grep -q 'libvirt-daemon-driver-storage' "$root/log"; then return 1; fi
	[[ $(cd "$root/fs" && find . -type f -exec md5sum {} + | sort) == "$before" ]]
	if grep -q '^flatpak remote-add ' "$root/log"; then return 1; fi
	grep -Fqx 'desktop-settings --strict' "$root/log"
	# That run updated apt's lists. With TARE_NO_UPDATE=1 the same run leaves them as they are, and finishes as well.
	[[ $(grep -c '^apt-get .*update' "$root/log") == 1 ]]
	: >"$root/log"
	output=$(TARE_NO_UPDATE=1 "${run[@]}" 2>&1)
	if grep '^apt-get .*update' "$root/log"; then return 1; fi
	[[ $(tail -n 1 <<<"$output") == ' [  OK  ] Tare is set up' ]]
	# A gtk.css or an extension for new accounts that somebody took away is their choice: no account gets it, and nothing
	# fails.
	rm "$root/fs/etc/skel/.config/gtk-4.0/gtk.css" "$root/fs/home/ana/.config/gtk-4.0/gtk.css"
	rm -r "${root:?}/fs/etc/skel/.local" "${root:?}/fs/home/ana/.local"
	output=$("${run[@]}" 2>&1)
	[[ $(tail -n 1 <<<"$output") == ' [  OK  ] Tare is set up' ]]
	[[ ! -e $root/fs/home/ana/.config/gtk-4.0/gtk.css && ! -e $root/fs/etc/skel/.config/gtk-4.0/gtk.css ]]
	[[ ! -e $root/fs/home/ana/.local && ! -e $root/fs/etc/skel/.local ]]
	# A copy that stops halfway, here at a file that cannot be read, leaves nothing that GNOME would take for the
	# extension, and the step says so. The other extension is put there all the same.
	mkdir -p "$root/fs/etc/skel/$tiling_home" "$root/fs/etc/skel/$coverflow_home"
	echo '{"version": 96}' >"$root/fs/etc/skel/$coverflow_home/metadata.json"
	echo '{"version": 94}' >"$root/fs/etc/skel/$tiling_home/metadata.json"
	if ((EUID != 0)); then
		echo 'no one reads this' >"$root/fs/etc/skel/$tiling_home/prefs.js"
		chmod 000 "$root/fs/etc/skel/$tiling_home/prefs.js"
		if output=$("${run[@]}" 2>&1); then return 1; fi
		[[ $(tail -n 1 <<<"$output") == ' [FAILED] Not finished: Desktop settings' ]]
		[[ ! -e $root/fs/home/ana/$tiling_home && -s $root/fs/home/ana/$coverflow_home/metadata.json ]]
	fi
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

	# A key that is not Mozilla's: no Mozilla source, and no Firefox from anywhere else. A Flatpak remote that cannot
	# be downloaded: the steps after it run, to the last.
	if output=$(MOCK_BAD_KEY=35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3 MOCK_NO_ADDRESS=flatpark "${run[@]}" 2>&1); then
		return 1
	fi
	grep -Fq 'does not hold the key 35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3' <<<"$output"
	[[ $(tail -n 1 <<<"$output") == ' [FAILED] Not finished: System packages, Firefox, Tare Store' ]]
	[[ ! -e $root/fs/etc/apt/sources.list.d/mozilla.sources && ! -e $root/fs/etc/apt/keyrings/mozilla.gpg ]]
	if grep -Eq '^firefox' "$root/packages" || grep -q ' purge ' "$root/log"; then return 1; fi
	grep -Fqx gh "$root/packages"
	grep -q '^flatpak remote-add --system --if-not-exists flathub ' "$root/log"
	if grep -q '^flatpak remote-add --system --if-not-exists flatpark ' "$root/log"; then return 1; fi
	[[ -s $root/fs/home/ana/.config/gtk-4.0/gtk.css ]]
	grep -Fqx 'desktop-settings --strict' "$root/log"
	# Debian's own Firefox is still there.
	grep -q '^firefox-esr ' "$root/state"

	# The next run, with all of it there, finishes the rest.
	output=$("${run[@]}" 2>&1)
	[[ $(tail -n 1 <<<"$output") == ' [  OK  ] Tare is set up' ]]
	grep -q '^flatpak remote-add --system --if-not-exists flatpark ' "$root/log"
	grep -q '^firefox 150' "$root/state"
	if grep -q '^firefox-esr ' "$root/state"; then return 1; fi

	# Another apt that holds the lists' lock is waited for.
	: >"$root/log"
	MOCK_LOCKED="$root/locked" "${run[@]}" >/dev/null
	[[ $(grep -c '^apt-get .*update' "$root/log") == 2 ]]
	grep -Fqx 'sleep 10' "$root/log"
	# A tool the system works without is left out while Debian testing does not have it, and the setup says so, here
	# for one of the first step and the one of the third: each step's other packages are installed and the setup
	# finishes. A later run, with the tools back in testing, installs them.
	rm -r "$root"
	setup_system "$root"
	output=$(MOCK_GONE='starship simple-scan' "${run[@]}" 2>&1)
	diff -u <(printf ' [NOTICE] Debian testing does not have %s now: it is left out. Once it is back, sudo apt install %s adds it\n' \
		starship starship simple-scan simple-scan) <(grep -F NOTICE <<<"$output")
	[[ $(tail -n 1 <<<"$output") == ' [  OK  ] Tare is set up' ]]
	grep -Fqx ' [  OK  ] git, GitHub CLI, make, jq, ripgrep, ShellCheck, shfmt, Starship, rustup, fastfetch, Extension Manager, Boxes, Amberol, fingerprint sign-in and systemd-coredump, except starship' <<<"$output"
	grep -Fqx ' [  OK  ] LibreOffice Writer, Calc and Impress, and Document Scanner, except simple-scan' <<<"$output"
	grep -Fqx shfmt "$root/packages"
	grep -Fqx gnome-shell-extension-manager "$root/packages"
	grep -Fqx libreoffice-writer "$root/packages"
	if grep -Eqx 'starship|simple-scan' "$root/packages"; then return 1; fi
	output=$("${run[@]}" 2>&1)
	if grep -Eq 'NOTICE|except' <<<"$output"; then return 1; fi
	grep -Fqx starship "$root/packages"
	grep -Fqx simple-scan "$root/packages"
	# Boxes is one of them. Where Debian testing does not have it, apt is not told of the two drivers either.
	rm -r "$root"
	setup_system "$root"
	output=$(MOCK_GONE=gnome-boxes "${run[@]}" 2>&1)
	# What adds it later is the setup, and not apt alone, which would bring the two drivers with it.
	[[ $(grep -F NOTICE <<<"$output") == ' [NOTICE] Debian testing does not have gnome-boxes now: it is left out. Once it is back, sudo bash /usr/share/tare/install.sh adds it' ]]
	grep -Fqx ' [  OK  ] git, GitHub CLI, make, jq, ripgrep, ShellCheck, shfmt, Starship, rustup, fastfetch, Extension Manager, Boxes, Amberol, fingerprint sign-in and systemd-coredump, except gnome-boxes' <<<"$output"
	[[ $(tail -n 1 <<<"$output") == ' [  OK  ] Tare is set up' ]]
	grep -Fqx fastfetch "$root/packages"
	if grep -Fqx gnome-boxes "$root/packages" || grep -q 'libvirt-daemon-driver-storage' "$root/log"; then return 1; fi
	# One of the two drivers that someone installed stays: apt's mark would remove it, so the setup does not name it.
	rm -r "$root"
	setup_system "$root"
	echo 'libvirt-daemon-driver-storage-logical 1.0-1' >>"$root/state"
	"${run[@]}" >/dev/null
	[[ $(grep '^apt-get .* install ' "$root/log" | sed -n '2p') == *' gnome-boxes '*' firefox-l10n-pt-pt libvirt-daemon-driver-storage-iscsi-' ]]
	grep -q '^libvirt-daemon-driver-storage-logical ' "$root/state"
	if grep -q '^libvirt-daemon-driver-storage-iscsi ' "$root/state"; then return 1; fi
	# systemd-coredump is installed only where the file that keeps it off is there, so that the setup never turns crash
	# dumps on: without tare-desktop-settings, or for who deleted the file and then removed the package, it is left
	# out, and the setup says so and finishes.
	rm -r "$root"
	setup_system "$root"
	rm "$root/fs/etc/systemd/coredump.conf.d/tare-coredump-off.conf"
	output=$("${run[@]}" 2>&1)
	[[ $(grep -F NOTICE <<<"$output") == ' [NOTICE] systemd-coredump is left out: /etc/systemd/coredump.conf.d/tare-coredump-off.conf, which keeps crash dumps off, is not there' ]]
	[[ $(tail -n 1 <<<"$output") == ' [  OK  ] Tare is set up' ]]
	grep -Fqx ' [  OK  ] git, GitHub CLI, make, jq, ripgrep, ShellCheck, shfmt, Starship, rustup, fastfetch, Extension Manager, Boxes, Amberol, fingerprint sign-in and systemd-coredump, except systemd-coredump' <<<"$output"
	grep -Fqx gnome-shell-extension-manager "$root/packages"
	if grep -Fqx systemd-coredump "$root/packages"; then return 1; fi
	# Where it is installed already, nothing is said: the dumps are then on by someone's choice.
	echo 'systemd-coredump 1.0-1' >>"$root/state"
	output=$("${run[@]}" 2>&1)
	if grep -q NOTICE <<<"$output"; then return 1; fi
	# A driver that apt does not know by name any more, as after Debian renames it, is not named to apt: apt installs
	# nothing of a run that names a package it does not know, with the mark too.
	rm -r "$root"
	setup_system "$root"
	output=$(MOCK_UNKNOWN=libvirt-daemon-driver-storage-iscsi "${run[@]}" 2>&1)
	[[ $(tail -n 1 <<<"$output") == ' [  OK  ] Tare is set up' ]]
	if grep -q NOTICE <<<"$output"; then return 1; fi
	[[ $(grep '^apt-get .* install ' "$root/log" | sed -n '2p') == *' firefox-l10n-pt-pt libvirt-daemon-driver-storage-logical-' ]]
	grep -Fqx gnome-boxes "$root/packages"
	# A package that apt cannot install fails its own step alone. The one run for all the steps names it, so apt
	# installs nothing of that run, and the setup says so: each step then installs its own, and all but that
	# package is there.
	rm -r "$root"
	setup_system "$root"
	if output=$(MOCK_NO_PACKAGE=simple-scan "${run[@]}" 2>&1); then return 1; fi
	[[ $(tail -n 1 <<<"$output") == ' [FAILED] Not finished: LibreOffice' ]]
	[[ $(grep -F NOTICE <<<"$output") == ' [NOTICE] apt could not install them in one run: each step installs its own' ]]
	diff -u <(printf '%s\n' amberol ca-certificates curl fastfetch firefox firefox-l10n-pt-pt flatpak gh git \
		gnome-boxes gnome-shell-extension-manager gnupg jq \
		libjxl-tools libpam-fprintd libreoffice-calc libreoffice-gnome libreoffice-impress libreoffice-l10n-pt \
		libreoffice-writer make \
		ripgrep rustup shellcheck shfmt starship systemd-coredump tare-store) <(LC_ALL=C sort "$root/packages")
	grep -q '^apt-get .* install -y --allow-downgrades firefox$' "$root/log"
	# The first step's own run leaves the two drivers out as the one run does.
	grep -q '^apt-get .* install -y jq ripgrep shellcheck shfmt starship rustup fastfetch gnome-boxes amberol libpam-fprintd libvirt-daemon-driver-storage-logical- libvirt-daemon-driver-storage-iscsi-$' "$root/log"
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
	[[ ! -e $root/fs/home/ana/.config ]]
	grep -Fqx gh "$root/packages"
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
		echo "from $address" >"$saved"
	done <"$test_dir/setup-addresses"
	TARE_DOWNLOADS="$root/downloads" "${run[@]}" >/dev/null
	[[ ! -e $root/addresses ]]
	[[ -s $root/fs/etc/apt/keyrings/mozilla.gpg ]]
	grep -Eq '^flatpak remote-add --system --if-not-exists flatpark .*/flatpark\.flatpakrepo$' "$root/log"
	pass "the setup: the installer image's downloads in place of the network"
}
