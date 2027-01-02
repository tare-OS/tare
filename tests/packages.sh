# shellcheck shell=bash
# Tare: the tests of Tare's own packages. The test file at the top of the repository reads this file and runs its
# tests; test_dir, pass and the tags are its own.
: "${test_dir:?run these with: bash test}"

# Stand-ins for the releases that the packages are made from: the dock, the top bar, the task switcher, the window
# tiling and True USB Write Progress, each a zip as its release has it, Tare Theme, and the sources of Tare Store and Git Accounts. They are made once for a run, in $test_dir/sources, which
# is TARE_SOURCES for every test (the test file sets it): no build of a test downloads anything, and none compiles
# the store or the icon service. These are their versions.
readonly dock_stand_in=9.1.0 topbar_stand_in=9.2.0 switcher_stand_in=9.8.0 tiling_stand_in=9.9.0 usb_stand_in=92 theme_stand_in=9.3.0 store_stand_in=9.5.0
readonly accounts_stand_in=9.6.0 actionlint_stand_in=9.7.0
# The names to GNOME of the task switcher, the window tiling and True USB Write Progress, which is another project's, and
# where a new account's home is copied from.
readonly switcher='tare-task-switcher@tare-os' tiling='tare-tiling@tare-os'
readonly usb='true-usb-progress@ktauchathuranga.github.io'
readonly skel_extensions=etc/skel/.local/share/gnome-shell/extensions

# checksum FILE: its SHA-256.
checksum() {
	sha256sum <"$1" | cut -d' ' -f1
}

# extension_zip FILE NAME UUID VERSION SHELLS [DEFAULT]: the zip of an extension's release. SHELLS is the list of
# GNOME Shell's versions in its metadata.json, as JSON. Its settings schema is not compiled, and has two keys; a file
# beside it gives them Tare's defaults, or the one line DEFAULT. It has its licence, long enough for a package to
# compress it as it does the real one: none with NO_LICENSE set, and an empty one with NO_LICENSE=empty. The top
# bar's has a notice of the other projects' work too. True USB Write Progress's is as its project makes it: VERSION is
# the number in "version", with no "version-name", and no schema: it has no settings.
extension_zip() {
	local file=$1 name=$2 dir
	dir=$(mktemp -d -p "$test_dir")
	mkdir "$dir/schemas"
	jq -n --arg uuid "$3" --arg version "$4" --argjson shells "$5" \
		'{uuid: $uuid, name: "A stand-in", "version-name": $version, version: 9, "shell-version": $shells}' \
		>"$dir/metadata.json"
	if [[ $name == true-usb-progress ]]; then
		jq -n --arg uuid "$3" --argjson version "$4" --argjson shells "$5" \
			'{uuid: $uuid, name: "A stand-in", version: $version, "shell-version": $shells}' >"$dir/metadata.json"
	fi
	echo "// $name" >"$dir/extension.js"
	case ${NO_LICENSE-} in
	'') seq -f "The licence of $name, line %g" 300 >"$dir/LICENSE" ;;
	empty) : >"$dir/LICENSE" ;;
	esac
	[[ $name != tare-topbar ]] || echo "The notice of $name" >"$dir/NOTICE"
	cat >"$dir/schemas/org.gnome.shell.extensions.$name.gschema.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<schemalist>
  <schema id="org.gnome.shell.extensions.$name" path="/org/gnome/shell/extensions/$name/">
    <key name="active-preset" type="s">
      <default>'default'</default>
    </key>
    <key name="show-overview-at-login" type="b">
      <default>true</default>
    </key>
  </schema>
</schemalist>
EOF
	printf '%s\n' "[org.gnome.shell.extensions.$name]" "${6-active-preset='tare'}" \
		>"$dir/schemas/10_$name.gschema.override"
	[[ -n ${6-} ]] || echo 'show-overview-at-login=false' >>"$dir/schemas/10_$name.gschema.override"
	[[ $name != true-usb-progress ]] || rm -r "$dir/schemas"
	rm -f "$file"
	(cd "$dir" && python3 -m zipfile -c "$file" ./*)
	rm -r "$dir"
}

# theme_archive FILE: a small release of Tare Theme: a theme for the pointer and one for each accent, the table of
# shades, and the script for the folders, folders ADWAITA THEMES, which here makes the teal one alone, from Adwaita's.
# As in the release, every file is root's and dated 1970, each theme has the licence, and each theme of an accent the
# notice of the drawings that are other projects' and the folder of their licences, which are long. The pointer's has no
# index.theme, so that no list of icon themes shows it. With NO_LICENSE set, the pointer's theme, from which the package
# takes the licence, has none. The source of the icon service is in it too, as far as packages/icons.sh reads it: here a
# Makefile, which debhelper takes as it takes the real one's Meson, puts its three files in place and compiles
# nothing, and stops where its tests were not run first. With NO_SERVICE set the release has none, as those before 1.3.0.
theme_archive() {
	local dir theme
	dir=$(mktemp -d -p "$test_dir")
	for theme in Tare Tare-{blue,teal,green,yellow,orange,red,pink,purple,slate}; do
		mkdir -p "$dir/$theme/scalable/apps"
		if [[ $theme == Tare ]]; then
			mkdir "$dir/$theme/cursors"
			echo 'the pointer' >"$dir/$theme/cursors/default"
		else
			printf '%s\n' '[Icon Theme]' "Name=$theme" >"$dir/$theme/index.theme"
		fi
		echo "$theme" >"$dir/$theme/scalable/apps/app.svg"
		echo "LibreOffice in $theme" >"$dir/$theme/scalable/apps/tare-libreoffice.svg"
		ln -s app.svg "$dir/$theme/scalable/apps/other-name.svg"
		[[ -n ${NO_LICENSE-} && $theme == Tare ]] || echo "The licence of Tare's icons" >"$dir/$theme/LICENSE"
		[[ $theme != Tare-* ]] || {
			mkdir "$dir/$theme/licenses"
			echo 'The notice of the icons' >"$dir/$theme/NOTICE"
			seq -f "Another project's licence, line %g" 300 >"$dir/$theme/licenses/MPL-2.0.txt"
		}
	done
	[[ -n ${NO_SERVICE-} ]] || {
		mkdir "$dir/service"
		printf '%s\n' '#!/bin/sh' 'echo "the icons"' >"$dir/service/tare-icons"
		printf '%s\n' '[Unit]' 'After=graphical-session.target' '[Service]' 'Type=oneshot' \
			'ExecStart=/usr/libexec/tare/tare-icons --sync' '[Install]' 'WantedBy=graphical-session.target' \
			>"$dir/service/tare-icons-sync.service"
		printf '%s\n' '[Path]' 'PathChanged=/usr/share/applications' '[Install]' 'WantedBy=graphical-session.target' \
			>"$dir/service/tare-icons-sync.path"
		printf '%s\n' 'all:' 'test:' $'\ttouch tested' 'install:' $'\ttest -e tested' \
			$'\tinstall -D -m 755 tare-icons $(DESTDIR)/usr/libexec/tare/tare-icons' \
			$'\tinstall -D -m 644 -t $(DESTDIR)/usr/lib/systemd/user tare-icons-sync.path tare-icons-sync.service' \
			>"$dir/service/Makefile"
	}
	echo 'the shades' >"$dir/shades"
	cat >"$dir/folders" <<'EOF'
#!/usr/bin/env bash
set -e
[[ -s $1/scalable/places/folder.svg && -s $(dirname "$0")/shades ]]
mkdir -p "$2/Tare-teal/scalable/places"
echo "teal, not $(<"$1/scalable/places/folder.svg")" >"$2/Tare-teal/scalable/places/folder.svg"
EOF
	tar -C "$dir" --mtime=@0 --owner=0 --group=0 --numeric-owner -czf "$1" .
	rm -r "$dir"
}

# store_archive FILE VERSION: the source archive of a release of Tare Store, as far as packages/store.sh reads one:
# one folder with a meson.build that names the version, and in build-aux/debian a packaging that makes one package,
# tare-store, of one file. Nothing in it is compiled, and its build needs debhelper alone. The package depends on
# three others, one with a version and one of a choice, as the real one's dependencies are written.
# STORE_MESON=VERSION is another version in meson.build, STORE_PACKAGE=NAME another package than tare-store,
# STORE_NEEDS=PACKAGE one more package that the build needs, and STORE_FOLDER=NAME another folder.
store_archive() {
	local file=$1 version=$2 dir source
	dir=$(mktemp -d -p "$test_dir")
	source=$dir/${STORE_FOLDER:-tare-store-$version}
	mkdir -p "$source/build-aux/debian/source"
	printf '%s\n' "project('gnome-software', 'c'," "  version : '${STORE_MESON:-$version}'," ')' >"$source/meson.build"
	echo 'the store' >"$source/gnome-software"
	# shellcheck disable=SC2016 # debhelper fills these in, not the shell
	printf '%s\n' 'Source: tare-store' 'Section: gnome' 'Priority: optional' 'Maintainer: Nobody <nobody@tare.test>' \
		"Build-Depends: debhelper-compat (= 13)${STORE_NEEDS:+, $STORE_NEEDS}" 'Standards-Version: 4.7.2' \
		'Rules-Requires-Root: no' '' "Package: ${STORE_PACKAGE:-tare-store}" 'Architecture: any' \
		'Depends: packagekit, flatpak (>= 1.16), fwupd | fwupdmgr, ${misc:Depends}' \
		'Provides: gnome-software (= ${binary:Version})' 'Description: stand-in for Tare Store' ' It has one file.' \
		>"$source/build-aux/debian/control"
	printf '%s\n' '#!/usr/bin/make -f' '%:' $'\tdh $@ --buildsystem=none' >"$source/build-aux/debian/rules"
	chmod +x "$source/build-aux/debian/rules"
	echo 'gnome-software usr/bin' >"$source/build-aux/debian/install"
	echo '3.0 (quilt)' >"$source/build-aux/debian/source/format"
	printf '%s\n' "tare-store (1:$version-1) unstable; urgency=medium" '' '  * The store, as its release has it.' '' \
		' -- Nobody <nobody@tare.test>  Thu, 01 Jan 2026 00:00:00 +0000' >"$source/build-aux/debian/changelog"
	tar -C "$dir" --mtime=@0 --owner=0 --group=0 --numeric-owner -cJf "$file" "${source##*/}"
	rm -r "$dir"
}

# accounts_archive FILE VERSION: the same of Git Accounts, for packages/git-accounts.sh. Its package, tare-git-accounts,
# depends on two others, and its changelog has no epoch, as the real one has none.
accounts_archive() {
	local file=$1 version=$2 dir source
	dir=$(mktemp -d -p "$test_dir")
	source=$dir/tare-git-accounts-$version
	mkdir -p "$source/build-aux/debian/source"
	printf '%s\n' "project('tare-git-accounts', 'c'," "  version : '$version'," ')' >"$source/meson.build"
	echo 'the app' >"$source/tare-git-accounts"
	# shellcheck disable=SC2016 # debhelper fills these in, not the shell
	printf '%s\n' 'Source: tare-git-accounts' 'Section: gnome' 'Priority: optional' 'Maintainer: Nobody <nobody@tare.test>' \
		'Build-Depends: debhelper-compat (= 13)' 'Standards-Version: 4.7.2' 'Rules-Requires-Root: no' '' \
		'Package: tare-git-accounts' 'Architecture: any' 'Depends: gh, git, ${misc:Depends}' \
		'Description: stand-in for Git Accounts' ' It has one file.' >"$source/build-aux/debian/control"
	printf '%s\n' '#!/usr/bin/make -f' '%:' $'\tdh $@ --buildsystem=none' >"$source/build-aux/debian/rules"
	chmod +x "$source/build-aux/debian/rules"
	echo 'tare-git-accounts usr/bin' >"$source/build-aux/debian/install"
	echo '3.0 (quilt)' >"$source/build-aux/debian/source/format"
	printf '%s\n' "tare-git-accounts ($version-1) unstable; urgency=medium" '' '  * Git Accounts, as its release has it.' '' \
		' -- Nobody <nobody@tare.test>  Thu, 01 Jan 2026 00:00:00 +0000' >"$source/build-aux/debian/changelog"
	tar -C "$dir" --mtime=@0 --owner=0 --group=0 --numeric-owner -cJf "$file" "${source##*/}"
	rm -r "$dir"
}

# actionlint_archive FILE: the archive of a release of actionlint, as far as packages/build.sh reads one. With NO_FILE
# set, it has not that file.
actionlint_archive() {
	local dir
	dir=$(mktemp -d -p "$test_dir")
	mkdir "$dir/man" "$dir/docs"
	printf '%s\n' '#!/bin/sh' 'echo "the linter"' >"$dir/actionlint"
	chmod 755 "$dir/actionlint"
	printf '%s\n' '.TH ACTIONLINT 1' '.SH NAME' 'actionlint \- the linter' >"$dir/man/actionlint.1"
	echo 'The licence of actionlint' >"$dir/LICENSE.txt"
	echo 'More of it' >"$dir/docs/usage.md"
	[[ -z ${NO_FILE-} ]] || rm "$dir/$NO_FILE"
	tar -C "$dir" --mtime=@0 --owner=0 --group=0 --numeric-owner -czf "$1" .
	rm -r "$dir"
}

# pins DIR: a sources.conf that pins the stand-ins as they are in DIR.
pins() {
	printf '%s\n' "dock_version=$dock_stand_in" "dock_sha256=$(checksum "$1/tare-dock-$dock_stand_in.zip")" \
		"topbar_version=$topbar_stand_in" "topbar_sha256=$(checksum "$1/tare-topbar-$topbar_stand_in.zip")" \
		"task_switcher_version=$switcher_stand_in" \
		"task_switcher_sha256=$(checksum "$1/tare-task-switcher-$switcher_stand_in.zip")" \
		"tiling_version=$tiling_stand_in" "tiling_sha256=$(checksum "$1/tare-tiling-$tiling_stand_in.zip")" \
		shell_version=51 "usb_version=$usb_stand_in" "usb_sha256=$(checksum "$1/true-usb-progress-$usb_stand_in.zip")" \
		"theme_version=$theme_stand_in" "theme_sha256=$(checksum "$1/tare-theme-$theme_stand_in.tar.gz")" \
		"store_version=$store_stand_in" "store_sha256=$(checksum "$1/tare-store-$store_stand_in.tar.xz")" \
		"git_accounts_version=$accounts_stand_in" \
		"git_accounts_sha256=$(checksum "$1/tare-git-accounts-$accounts_stand_in.tar.xz")" \
		"actionlint_version=$actionlint_stand_in" "actionlint_sha256=$(checksum "$1/actionlint-$actionlint_stand_in.tar.gz")"
}

# source_keys: in $test_dir/source-keys, the signing keys that stand in for those of the sources that tare-sources
# predefines, so that its build downloads none. It is one key made here, in keys/NAME for each source, and list is
# data/keys with its fingerprint.
source_keys() {
	local dir=$test_dir/source-keys name fingerprint
	mkdir -p "$dir/keys"
	mkdir -m 700 "$dir/gnupg"
	gpg --homedir "$dir/gnupg" --batch --quiet --trust-model always --passphrase '' --quick-gen-key 'A stand-in <key@tare.test>' \
		ed25519 sign never 2>/dev/null
	fingerprint=$(gpg --homedir "$dir/gnupg" --batch --trust-model always --with-colons --list-keys | awk -F: '$1 == "fpr" {print $10; exit}')
	while read -r name _; do
		[[ -n $name && $name != '#'* ]] || continue
		gpg --homedir "$dir/gnupg" --batch --trust-model always --armor --export "$fingerprint" >"$dir/keys/$name"
		echo "$name $fingerprint https://tare.test/$name" >>"$dir/list"
	done <packages/tare-sources/data/keys
	stop_gpg "$dir/gnupg"
}

# once NAME FUNCTION: the function, run by the first test of a run that gets here; one that comes meanwhile waits for it.
once() {
	(
		flock 9
		[[ ! -e $test_dir/$1.made ]] || exit 0
		"$2"
		: >"$test_dir/$1.made"
	) 9>"$test_dir/$1.lock"
}

# stand_in_sources: all of them, where the run has not made them yet, and beside their folder the sources.conf that pins
# them. The dock is for GNOME Shell 45 and later, the top bar for 46 and later, the task switcher for
# 51 alone, the window tiling for 50 and 51, True USB Write Progress for 45 to 51.
stand_in_sources() {
	once sources make_stand_in_sources
}
make_stand_in_sources() {
	local dir=$test_dir/sources
	mkdir -p "$dir"
	extension_zip "$dir/tare-dock-$dock_stand_in.zip" tare-dock tare-dock@tare-os "$dock_stand_in" '["51", "45", "46"]'
	extension_zip "$dir/tare-topbar-$topbar_stand_in.zip" tare-topbar tare-topbar@tare-os "$topbar_stand_in" '["46", "51"]'
	extension_zip "$dir/tare-task-switcher-$switcher_stand_in.zip" tare-task-switcher "$switcher" "$switcher_stand_in" '["51"]'
	extension_zip "$dir/tare-tiling-$tiling_stand_in.zip" tare-tiling "$tiling" "$tiling_stand_in" '["50", "51"]'
	extension_zip "$dir/true-usb-progress-$usb_stand_in.zip" true-usb-progress "$usb" "$usb_stand_in" '["45", "51"]'
	theme_archive "$dir/tare-theme-$theme_stand_in.tar.gz"
	store_archive "$dir/tare-store-$store_stand_in.tar.xz" "$store_stand_in"
	accounts_archive "$dir/tare-git-accounts-$accounts_stand_in.tar.xz" "$accounts_stand_in"
	actionlint_archive "$dir/actionlint-$actionlint_stand_in.tar.gz"
	source_keys
	pins "$dir" >"$dir.conf"
}

# packages_tree DIR: a copy of packages/ in DIR that pins the stand-ins in place of the releases. The icon service's
# packaging is Tare's own, and stays as it is but for two lines of its control file: the stand-in's build needs
# debhelper alone, with the package ICONS_NEEDS where that is set, and it is linked to no library, so what the package
# depends on is written there. tare-sources is Tare's own too: in place of its program there is a Makefile that
# compiles nothing and installs the definitions that packages/tare-sources.sh made, its data/keys names the stand-in
# keys, and its build needs debhelper alone, with the package SOURCES_NEEDS where that is set.
packages_tree() {
	stand_in_sources
	cp -R packages "$1"
	cp "$test_dir/sources.conf" "$1/sources.conf"
	sed -i "/^Build-Depends:/,/^[^ ]*:/ { /^ /d; s/^Build-Depends:.*/Build-Depends: debhelper-compat (= 13)${ICONS_NEEDS:+, $ICONS_NEEDS}/ }
		s/\\\${shlibs:Depends}/libcairo2 (>= 1.18.0), librsvg2-2/" "$1/tare-icons/debian/control"
	sed -i "/^Build-Depends:/,/^[^ ]*:/ { /^ /d; s/^Build-Depends:.*/Build-Depends: debhelper-compat (= 13)${SOURCES_NEEDS:+, $SOURCES_NEEDS}/ }" \
		"$1/tare-sources/debian/control"
	cp "$test_dir/source-keys/list" "$1/tare-sources/data/keys"
	rm -rf "$1/tare-sources/"{src,tests,meson.build,meson_options.txt}
	echo 'the program' >"$1/tare-sources/tare-sources"
	echo 'the policy' >"$1/tare-sources/dev.tareos.sources.policy"
	printf '%s\n' 'all:' 'install:' \
		$'\tinstall -D -m 755 tare-sources $(DESTDIR)/usr/bin/tare-sources' \
		$'\tinstall -D -m 644 -t $(DESTDIR)/usr/share/polkit-1/actions dev.tareos.sources.policy' \
		$'\tinstall -D -m 644 -t $(DESTDIR)/usr/share/man/man1 doc/tare-sources.1' \
		$'\tcd definitions && find . -type f -exec install -D -m 644 {} $(DESTDIR)/usr/share/tare/sources/{} \\;' \
		>"$1/tare-sources/Makefile"
}

# The packages, built once for all the tests of a run, in $test_dir/packages, from such a copy.
build_packages() {
	once packages make_test_packages
}
make_test_packages() {
	packages_tree "$test_dir/tree"
	TARE_PACKAGES_DIR=$test_dir/tree packages/build.sh 0.1.0~test "$test_dir/packages" >/dev/null
	TARE_PACKAGES_DIR=$test_dir/tree packages/store.sh 0.1.0~test "$test_dir/packages" >/dev/null
	TARE_PACKAGES_DIR=$test_dir/tree packages/git-accounts.sh 0.1.0~test "$test_dir/packages" >/dev/null
	TARE_PACKAGES_DIR=$test_dir/tree packages/icons.sh 0.1.0~test "$test_dir/packages" >/dev/null
	KEYS_DIR=$test_dir/source-keys/keys TARE_PACKAGES_DIR=$test_dir/tree \
		packages/tare-sources.sh 0.1.0~test "$test_dir/packages" >/dev/null
}

# packages_for_shells SHELLS OUT [USB_SHELLS]: Tare's packages in the folder OUT, as build_packages makes them but
# for the top bar, whose zip lists those versions of GNOME Shell, as JSON, and True USB Write Progress with USB_SHELLS.
packages_for_shells() {
	local dir
	stand_in_sources
	dir=$(mktemp -d -p "$test_dir")
	cp -R "$test_dir/sources" "$dir/sources"
	extension_zip "$dir/sources/tare-topbar-$topbar_stand_in.zip" tare-topbar tare-topbar@tare-os "$topbar_stand_in" "$1"
	[[ -z ${3-} ]] || extension_zip "$dir/sources/true-usb-progress-$usb_stand_in.zip" true-usb-progress "$usb" \
		"$usb_stand_in" "$3"
	packages_tree "$dir/tree"
	pins "$dir/sources" >"$dir/tree/sources.conf"
	TARE_SOURCES="$dir/sources" TARE_PACKAGES_DIR="$dir/tree" packages/build.sh 0.1.0 "$2" >/dev/null
	TARE_SOURCES="$dir/sources" TARE_PACKAGES_DIR="$dir/tree" packages/store.sh 0.1.0 "$2" >/dev/null
	TARE_SOURCES="$dir/sources" TARE_PACKAGES_DIR="$dir/tree" packages/git-accounts.sh 0.1.0 "$2" >/dev/null
	TARE_SOURCES="$dir/sources" TARE_PACKAGES_DIR="$dir/tree" packages/icons.sh 0.1.0 "$2" >/dev/null
	KEYS_DIR=$test_dir/source-keys/keys TARE_PACKAGES_DIR="$dir/tree" packages/tare-sources.sh 0.1.0 "$2" >/dev/null
}

# package_files NAME: the files and links in that built package, sorted, as ./usr/share/...
package_files() {
	dpkg-deb --fsys-tarfile "$test_dir/packages/$1"_*.deb | tar -t | sed '/\/$/d' | LC_ALL=C sort
}

# Tare's apt source: on, with Tare's key, and turned off without a key where the address or the key is missing.
test_packages_keyring() {
	local root="$test_dir/packages-keyring" bad wanted key=/usr/share/keyrings/tare-archive-keyring.gpg
	local source=etc/apt/sources.list.d/tare.sources
	mkdir -p "$root/empty"
	build_packages
	# The fifteen, and nothing else: six with Tare's version, nine with their own before it. tare-sources, the icon
	# service's, the store's and that of Git Accounts are for the architecture that built them, and actionlint and
	# NVIDIA's driver for amd64.
	diff -u <(printf '%s\n' "actionlint_$actionlint_stand_in~tare0.1.0~test_amd64.deb" \
		"gnome-shell-extension-tare-dock_$dock_stand_in+tare0.1.0~test_all.deb" \
		"gnome-shell-extension-tare-task-switcher_$switcher_stand_in+tare0.1.0~test_all.deb" \
		"gnome-shell-extension-tare-tiling_$tiling_stand_in+tare0.1.0~test_all.deb" \
		"gnome-shell-extension-tare-topbar_$topbar_stand_in+tare0.1.0~test_all.deb" tare-archive-keyring_0.1.0~test_all.deb \
		tare-branding_0.1.0~test_all.deb tare-desktop-settings_0.1.0~test_all.deb \
		"tare-git-accounts_$accounts_stand_in+tare0.1.0~test_$(dpkg --print-architecture).deb" \
		"tare-icons_$theme_stand_in+tare0.1.0~test_$(dpkg --print-architecture).deb" tare-nvidia-driver_0.1.0~test_amd64.deb \
		tare-release_0.1.0~test_all.deb "tare-sources_0.1.0~test_$(dpkg --print-architecture).deb" "tare-store_$store_stand_in+tare0.1.0~test_$(dpkg --print-architecture).deb" \
		"tare-theme_$theme_stand_in+tare0.1.0~test_all.deb") \
		<(LC_ALL=C ls "$test_dir/packages")
	dpkg-deb -x "$test_dir/packages"/tare-archive-keyring_*.deb "$root/fs"
	diff -u <(printf '%s\n' 'Types: deb' 'URIs: https://apt.tareos.dev' 'Suites: tare' 'Components: main' \
		'Architectures: amd64' "Signed-By: $key" 'Enabled: yes') "$root/fs/$source"
	# The key is this tree's, as apt reads it: not armored.
	mkdir -m 700 "$root/gnupg"
	cmp <(gpg --homedir "$root/gnupg" --batch --dearmor <packages/keyring/tare-archive-keyring.asc) "$root/fs$key"
	diff -u <(printf '%s\n' "./$source" ./usr/share/doc/tare-archive-keyring/changelog.gz \
		./usr/share/doc/tare-archive-keyring/copyright ".$key" ./usr/share/lintian/overrides/tare-archive-keyring) \
		<(package_files tare-archive-keyring)
	[[ $(dpkg-deb -f "$test_dir/packages"/tare-archive-keyring_*.deb Architecture) == all ]]
	# xz, whatever the build machine's default is.
	ar t "$test_dir/packages"/tare-archive-keyring_*.deb | grep_all -Fx data.tar.xz

	# A key alone does not turn the source on while the address is a placeholder. Debian's CD key stands in for Tare's.
	packages_tree "$root/tree"
	sed -i 's/^address=.*/address=apt.example.org/' "$root/tree/repository.conf"
	cp installers/debian-cd-key.asc "$root/tree/keyring/tare-archive-keyring.asc"
	TARE_PACKAGES_DIR="$root/tree" packages/build.sh 0.1.0 "$root/key" >/dev/null
	dpkg-deb -x "$root/key/tare-archive-keyring_0.1.0_all.deb" "$root/key/fs"
	grep -Fqx 'Enabled: no' "$root/key/fs/$source"
	[[ ! -e $root/key/fs$key ]]
	# With an address too, the source is on and the key is there.
	sed -i 's/^address=.*/address=apt.tare.test/' "$root/tree/repository.conf"
	TARE_PACKAGES_DIR="$root/tree" packages/build.sh 0.1.0 "$root/both" >/dev/null
	dpkg-deb -x "$root/both/tare-archive-keyring_0.1.0_all.deb" "$root/both/fs"
	diff -u <(printf '%s\n' 'Types: deb' 'URIs: https://apt.tare.test' 'Suites: tare' 'Components: main' \
		'Architectures: amd64' "Signed-By: $key" 'Enabled: yes') "$root/both/fs/$source"
	cmp <(gpg --homedir "$root/gnupg" --batch --dearmor <installers/debian-cd-key.asc) "$root/both/fs$key"
	# A key file that is cut short, that has no key, that has a secret key, alone or after the public one, or that has
	# a second public key, as an export of all that gpg has, is not packaged: the build stops, also while the address is
	# a placeholder. The key is one made for this.
	gpg --homedir "$root/gnupg" --batch --quiet --passphrase '' --quick-gen-key 'Test <test@tare.test>' ed25519 cert 1y \
		2>/dev/null
	gpg --homedir "$root/gnupg" --armor --export-secret-keys >"$root/secret.asc"
	gpg --homedir "$root/gnupg" --armor --export >"$root/public.asc"
	cat "$root/public.asc" "$root/secret.asc" >"$root/two.asc"
	head -n 20 installers/debian-cd-key.asc >"$root/cut.asc"
	sed '$d' "$root/public.asc" >"$root/no-end.asc"
	: >"$root/empty.asc"
	gpg --homedir "$root/gnupg" --batch --quiet --import installers/debian-cd-key.asc 2>/dev/null
	gpg --homedir "$root/gnupg" --armor --export >"$root/all.asc"
	for bad in secret two cut no-end empty all; do
		cp "$root/$bad.asc" "$root/tree/keyring/tare-archive-keyring.asc"
		if TARE_PACKAGES_DIR="$root/tree" packages/build.sh 0.1.0 "$root/bad" >"$root/err" 2>&1; then return 1; fi
		case $bad in
		secret | two) wanted='has a secret key: only the public one is for the package.' ;;
		all) wanted="has more than one key: only Tare's is for the package." ;;
		*) wanted='is not a whole public key.' ;;
		esac
		diff -u <(echo "build: keyring/tare-archive-keyring.asc $wanted") "$root/err"
		[[ ! -e $root/bad ]]
	done
	sed -i 's/^address=.*/address=apt.example.org/' "$root/tree/repository.conf"
	cp "$root/secret.asc" "$root/tree/keyring/tare-archive-keyring.asc"
	if TARE_PACKAGES_DIR="$root/tree" packages/build.sh 0.1.0 "$root/bad" 2>/dev/null; then return 1; fi
	[[ ! -e $root/bad ]]
	sed -i 's/^address=.*/address=apt.tare.test/' "$root/tree/repository.conf"
	# An address alone does not turn it on either.
	rm "$root/tree/keyring/tare-archive-keyring.asc"
	TARE_PACKAGES_DIR="$root/tree" packages/build.sh 0.1.0 "$root/address" >/dev/null
	dpkg-deb -x "$root/address/tare-archive-keyring_0.1.0_all.deb" "$root/address/fs"
	grep -Fqx 'Enabled: no' "$root/address/fs/$source"
	[[ ! -e $root/address/fs$key ]]

	for bad in '' v0.1.0 '0.1.0 x' 0.1.0-rc.1; do
		if packages/build.sh "$bad" "$root/out" 2>/dev/null; then return 1; fi
	done
	if PATH="$root/empty" "$BASH" packages/build.sh 0.1.0 "$root/out" 2>"$root/err"; then return 1; fi
	grep -Fqx 'build: debhelper is required: make setup' "$root/err"
	[[ ! -e $root/out ]]
	[[ $(grep -rlF apt.tareos.dev packages installers .github Makefile) == packages/repository.conf ]]
	pass "Tare's apt source: on with Tare's address and key, turned off without either, and bad keys and versions refused"
}

# The tests below run dpkg in a throwaway folder that stands for a system's /. They set fs to it, and tools to the
# folder that is all of PATH there.

# dpkg_tools DIR: a folder for PATH with dpkg, what dpkg needs and what the packages' scripts run, and nothing else.
# No test reaches this computer's GRUB, firmware or boot screen that way: grub-install, efibootmgr and update-grub are
# in it only as the stand-ins of grub_stand_ins, and Plymouth's, the initramfs's and the alternatives' as those of
# boot_stand_ins. Nor does one reach its GNOME: dconf, gsettings, gresource and djxl are those of settings_stand_ins.
dpkg_tools() {
	local name file
	mkdir -p "$1"
	for name in sh dpkg dpkg-deb dpkg-split dpkg-divert rm tar diff ldconfig start-stop-daemon ln readlink sed cat mkdir \
		cp mv awk chmod cmp find grep head nproc od rmdir tr xargs dpkg-query sort comm mktemp dirname; do
		file=$(PATH=$PATH:/usr/sbin:/sbin type -P "$name")
		ln -s "$file" "$1/$name"
	done
}

# dpkg_in ARGUMENT...: dpkg at work in $fs, with root's rights there alone. What it says is in $fs.log, and what it
# and the packages' scripts say on stderr in $fs.err, in English whatever this computer's language is; both are shown
# only when it fails. Its own log would be this computer's /var/log/dpkg.log, whatever --root says. A line of
# fakeroot's own, which it prints there now and then and which changes nothing, is taken out.
dpkg_in() {
	local code=0
	fakeroot -- env LC_ALL=C PATH="$tools" dpkg --root="$fs" --log=/dev/null --force-script-chrootless \
		--force-not-root "$@" >"$fs.log" 2>"$fs.err" || code=$?
	# Where needrestart is installed, as on GitHub's machines, dpkg also runs its hook, which misses touch in $tools.
	# That hook may still be at work when dpkg, and fakeroot with it, has ended: fakeroot then says so in three more
	# lines of its own, now and then, which change nothing either.
	sed -i -e '/^libfakeroot internal error: /d' -e '/^libfakeroot, when sending message: /d' \
		-e '/^fakeroot internal error #[0-9]*: /d' -e '/^semop([0-9]*): encountered an error: /d' \
		-e '/^\/usr\/lib\/needrestart\/dpkg-status: [0-9]*: touch: not found$/d' "$fs.err"
	if ((code != 0)); then
		cat "$fs.log" "$fs.err" >&2
		return "$code"
	fi
}

# in_fs PATH: the file of $fs that PATH names in that system. A link is followed inside $fs, where a program of
# this computer would follow it to this computer's own files.
in_fs() {
	local path=$1 target
	while [[ -L $fs$path ]]; do
		target=$(readlink "$fs$path")
		[[ $target == /* ]] || target=${path%/*}/$target
		path=$target
	done
	printf '%s\n' "$fs$path"
}

# grub_name [menu]: the name GRUB goes by in $fs, read the way grub-install and GRUB's package scripts read their
# settings, or with "menu" the way grub-mkconfig does, which sets grub_mkconfig_dir first. Debian's own setting,
# in /etc/default/grub, is the system's NAME.
grub_name() {
	local file files=()
	for file in "$fs"/etc/default/grub.d/*.cfg; do
		files+=("$(in_fs "${file#"$fs"}")")
	done
	# shellcheck disable=SC2016 # the variables of the settings, read in sh as GRUB reads them
	(cd "$fs" && sh -c '[ "$1" != menu ] || grub_mkconfig_dir=/etc/grub.d; shift
		GRUB_DISTRIBUTOR=$(. usr/lib/os-release; echo "$NAME"); for x; do . "$x"; done; echo "$GRUB_DISTRIBUTOR"' \
		sh "${1-}" "${files[@]}")
}

# The system's name: Tare's from the moment the package is unpacked, through updates of base-files and of the
# package, and Debian's again when it is removed.
test_packages_release() {
	local root="$test_dir/packages-release" fs tools release n deb
	fs=$root/fs tools=$root/tools
	mkdir -p "$root"
	build_packages
	release=$test_dir/packages/tare-release_0.1.0~test_all.deb
	[[ $(dpkg-deb -f "$release" Architecture) == all ]]
	diff -u <(printf '%s\n' ./etc/apt/apt.conf.d/60tare-testing ./etc/default/grub.d/tare-release.cfg \
		./etc/dpkg/origins/tare ./etc/issue ./etc/issue.net \
		./usr/lib/os-release ./usr/libexec/tare/grub-name ./usr/share/doc/tare-release/changelog.gz \
		./usr/share/doc/tare-release/copyright ./usr/share/tare/apt-testing.conf ./usr/share/tare/grub-release.cfg \
		./usr/share/tare/issue \
		./usr/share/tare/issue.net ./usr/share/tare/tare-face.svg) <(package_files tare-release)
	# One plain file in /etc, the only one dpkg keeps when the package is removed; the others there are links.
	[[ $(dpkg-deb --fsys-tarfile "$release" | tar -tv | awk '/^-/ && $NF ~ /^\.\/etc\// {print $NF}') == ./etc/dpkg/origins/tare ]]
	[[ $(dpkg-deb --info "$release" conffiles) == /etc/dpkg/origins/tare ]]
	dpkg-deb --fsys-tarfile "$release" | tar -tv | grep_all '^-rwxr-xr-x .* \./usr/libexec/tare/grub-name$'
	dpkg-deb -x "$release" "$root/files"
	[[ $(readlink "$root/files/etc/issue") == /usr/share/tare/issue ]]
	[[ $(readlink "$root/files/etc/issue.net") == /usr/share/tare/issue.net ]]
	[[ $(readlink "$root/files/etc/default/grub.d/tare-release.cfg") == /usr/share/tare/grub-release.cfg ]]
	diff -u <(printf '%s\n' 'Tare \n \l' '') "$root/files/usr/share/tare/issue"
	diff -u <(echo Tare) "$root/files/usr/share/tare/issue.net"
	diff -u <(printf '%s\n' 'Vendor: Tare' 'Parent: Debian') "$root/files/etc/dpkg/origins/tare"
	[[ $(grep -v '^#' "$root/files/usr/share/tare/grub-release.cfg") == GRUB_DISTRIBUTOR=Tare ]]
	# The setting of apt's for the day that Debian releases and testing gets a new codename. Here with the real apt
	# and a repository in a folder, which the source names testing: once its codename is another, apt updates no more,
	# and with the file it does. Nothing else that a repository says of itself may change with it.
	[[ $(readlink "$root/files/etc/apt/apt.conf.d/60tare-testing") == /usr/share/tare/apt-testing.conf ]]
	local apt=$root/apt dist=$root/apt/repository/dists/testing setting=$root/files/usr/share/tare/apt-testing.conf
	[[ $(grep -v '^//' "$setting") == 'Acquire::AllowReleaseInfoChange::Codename "true";' ]]
	mkdir -p "$apt/lists/partial" "$apt/cache/archives/partial" "$apt/etc" "$dist/main/binary-amd64"
	: >"$apt/status"
	: >"$dist/main/binary-amd64/Packages"
	echo "deb [trusted=yes arch=amd64] file:$apt/repository testing main" >"$apt/etc/sources.list"
	# release_as DAY CODENAME [ORIGIN]: what the repository says of itself from that day on.
	release_as() {
		printf '%s\n' "Origin: ${3:-Debian}" 'Suite: testing' "Codename: $2" "Date: 0$1 Jan 2026 00:00:00 UTC" \
			'Architectures: amd64' 'Components: main' SHA256: \
			" $(sha256sum <"$dist/main/binary-amd64/Packages" | cut -d' ' -f1) 0 main/binary-amd64/Packages" >"$dist/Release"
	}
	# apt_update [FILE]: with none of this computer's settings, and with FILE's.
	apt_update() {
		{
			printf 'Dir::Etc::%s "/dev/null";\n' main parts sourceparts preferences preferencesparts
			printf '%s\n' "Dir::Etc::sourcelist \"$apt/etc/sources.list\";" "Dir::State::lists \"$apt/lists\";" \
				"Dir::State::status \"$apt/status\";" "Dir::Cache \"$apt/cache\";" 'Debug::NoLocking "true";' \
				"APT::Sandbox::User \"$(id -un)\";"
			[[ -z ${1:-} ]] || cat "$1"
		} >"$apt/apt.conf"
		LC_ALL=C APT_CONFIG=$apt/apt.conf apt-get update -q >"$apt/log" 2>&1
	}
	release_as 1 forky
	apt_update
	release_as 2 duke
	if apt_update; then return 1; fi
	grep -q "changed its 'Codename' value from 'forky' to 'duke'" "$apt/log"
	apt_update "$setting"
	apt_update
	release_as 3 duke Other
	if apt_update "$setting"; then return 1; fi
	grep -q "changed its 'Origin' value from 'Debian' to 'Other'" "$apt/log"

	# Tare's name file has no codename of Debian's as it comes: the package takes the line from Debian's own file.
	diff -u <(printf '%s\n' 'PRETTY_NAME="Tare"' 'NAME="Tare"' ID=tare ID_LIKE=debian LOGO=tare-logo \
		'HOME_URL="https://github.com/tare-OS/tare"' 'SUPPORT_URL="https://github.com/tare-OS/tare"' \
		'BUG_REPORT_URL="https://github.com/tare-OS/tare/issues"') "$root/files/usr/lib/os-release"

	# base-files, as far as Tare takes its place, and essential as it is: version N calls the system DebianN. The
	# first two have a codename each, as testing before and after a release of Debian's, and the third has none.
	for n in 1 2 3; do
		deb=$root/base$n
		mkdir -p "$deb/DEBIAN" "$deb/usr/lib" "$deb/etc/dpkg/origins"
		printf '%s\n' 'Package: base-files' "Version: $n" 'Architecture: all' 'Essential: yes' \
			'Maintainer: Nobody <nobody@tare.test>' 'Description: stand-in for base-files' >"$deb/DEBIAN/control"
		printf '%s\n' /etc/issue /etc/issue.net /etc/dpkg/origins/debian >"$deb/DEBIAN/conffiles"
		cat >"$deb/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ ! -e "$DPKG_ROOT/etc/dpkg/origins/default" ]; then
	ln -sf debian "$DPKG_ROOT/etc/dpkg/origins/default"
fi
EOF
		chmod 755 "$deb/DEBIAN/postinst"
		echo "NAME=Debian$n" >"$deb/usr/lib/os-release"
		case $n in
		1) echo VERSION_CODENAME=forky >>"$deb/usr/lib/os-release" ;;
		2) echo VERSION_CODENAME=duke >>"$deb/usr/lib/os-release" ;;
		esac
		ln -s ../usr/lib/os-release "$deb/etc/os-release"
		echo "Debian $n" >"$deb/etc/issue"
		echo "Debian $n for the network" >"$deb/etc/issue.net"
		echo 'Vendor: Debian' >"$deb/etc/dpkg/origins/debian"
		dpkg-deb --root-owner-group -b "$deb" "$deb.deb" >/dev/null
	done

	# warned [FILE...]: dpkg-divert's warning for each of Debian's files, as the last dpkg_in said them, and nothing
	# else on stderr. They come when a file of base-files, which is essential, is moved aside: at an install, and
	# not at an update. fakeroot's own line, which it prints now and then, does not count.
	warned() {
		diff -u <(for file; do
			echo "dpkg-divert: warning: diverting file '$file' from an Essential package with rename is dangerous, use --no-rename"
		done) <(grep -v '^libfakeroot internal error: ' "$fs.err" || true)
	}
	# The system as the four things that change show it: its name, the first line of the login text, dpkg's vendor,
	# and the name in Debian's file while that is moved aside.
	state() {
		printf '%s|%s|%s|%s\n' "$(sed -n 's/^NAME=//p' "$fs/usr/lib/os-release")" "$(head -n1 "$(in_fs /etc/issue)")" \
			"$(readlink "$fs/etc/dpkg/origins/default")" "$(sed -n 's/^NAME=//p' "$fs/usr/lib/os-release.debian" 2>/dev/null || true)"
	}
	# named CODENAME: Tare's name file as it comes, with that codename's line after it, or with none, and nothing of
	# the script's beside it.
	named() {
		diff -u <(cat "$root/files/usr/lib/os-release" && echo "${1:+VERSION_CODENAME=$1}" | sed '/^$/d') "$fs/usr/lib/os-release"
		[[ $(stat -c %a "$fs/usr/lib/os-release") == 644 && $(cd "$fs/usr/lib" && echo os-release*) == 'os-release os-release.debian' ]]
	}
	# A computer with a BIOS, or a container: no /sys/firmware/efi, and no program of GRUB's. GRUB's folder is there
	# to show that nothing touches it.
	dpkg_tools "$tools"
	mkdir -p "$fs/var/lib/dpkg" "$fs/boot/efi/EFI/debian"
	echo loader >"$fs/boot/efi/EFI/debian/grubx64.efi"
	dpkg_in -i "$root/base1.deb"
	[[ $(state) == 'Debian1|Debian 1|debian|' ]]
	dpkg_in --unpack "$release"
	warned /usr/lib/os-release /etc/issue /etc/issue.net
	# Cut off before configure: the name is Tare's already, and so is GRUB's setting, for both of its readers.
	grep -A1 '^Package: tare-release$' "$fs/var/lib/dpkg/status" | grep_all -x 'Status: install ok unpacked'
	[[ $(state) == '"Tare"|Tare \n \l|debian|Debian1' ]]
	[[ $(grub_name) == Tare ]]
	[[ $(grub_name menu) == Tare ]]
	dpkg_in --configure -a
	warned
	[[ $(state) == '"Tare"|Tare \n \l|tare|Debian1' ]]
	named forky
	dpkg_in --audit
	[[ ! -s $fs.log && ! -s $fs.err ]]
	# Debian releases: the codename follows in the run of dpkg that updates base-files, and stays through an update of
	# Tare's own package, below.
	dpkg_in -i "$root/base2.deb"
	warned
	[[ $(state) == '"Tare"|Tare \n \l|tare|Debian2' ]]
	named duke
	[[ $(<"$fs/etc/issue.debian") == 'Debian 2' && $(<"$fs/etc/issue.net.debian") == 'Debian 2 for the network' ]]
	[[ $(<"$(in_fs /etc/issue.net)") == Tare && $(readlink "$fs/etc/os-release") == ../usr/lib/os-release ]]
	dpkg_in -i "$release"
	warned
	[[ $(state) == '"Tare"|Tare \n \l|tare|Debian2' ]]
	named duke
	# Where Debian's file has no codename, Tare's has none either, and it is back with Debian's.
	dpkg_in -i "$root/base3.deb"
	warned
	named ''
	dpkg_in -i "$root/base2.deb"
	named duke
	dpkg_in --audit
	[[ ! -s $fs.log && ! -s $fs.err ]]
	# Removed: Debian's files are back, as base-files last updated them. Purged: nothing of Tare's is left.
	dpkg_in -r tare-release
	warned
	[[ $(state) == 'Debian2|Debian 2|debian|' ]]
	cmp "$root/base2/usr/lib/os-release" "$fs/usr/lib/os-release"
	[[ $(<"$fs/etc/issue.net") == 'Debian 2 for the network' && ! -L $fs/etc/issue && ! -L $fs/etc/issue.net ]]
	dpkg_in -P tare-release
	dpkg_in --audit
	[[ ! -s $fs.log && ! -s $fs.err && ! -s $fs/var/lib/dpkg/diversions ]]
	[[ -z $(cd "$fs" && find . -name '*.debian' -o -path '*tare*') ]]
	dpkg_in -i "$release"
	warned /usr/lib/os-release /etc/issue /etc/issue.net
	[[ $(state) == '"Tare"|Tare \n \l|tare|Debian2' ]]
	[[ $(grub_name) == Tare && $(grub_name menu) == Tare ]]
	[[ $(ls "$fs/boot/efi/EFI") == debian && $(<"$fs/boot/efi/EFI/debian/grubx64.efi") == loader ]]

	# The picture of new accounts is Tare's: a file of its own, as Debian's is, which the package's postinst makes. It
	# is no link: adduser makes no account while a link in /etc/skel leads out of the home. Here desktop-base came
	# after it, so its own, a conffile, goes aside, out of /etc/skel, of which a new home gets all. It is kept there
	# through updates, and comes back.
	[[ $(ls -A "$fs/etc/skel") == .face && ! -L $fs/etc/skel/.face ]]
	cmp "$fs/etc/skel/.face" logos/tare-face.svg
	# Nor does a package of Tare's bring such a link to /etc/skel itself.
	for deb in "$test_dir"/packages/tare-release_*.deb "$test_dir"/packages/tare-desktop-settings_*.deb; do
		if dpkg-deb --fsys-tarfile "$deb" | tar -tv | grep '^l.* \./etc/skel/.* -> /'; then return 1; fi
	done
	for n in 1 2; do
		deb=$root/desktop$n
		mkdir -p "$deb/DEBIAN" "$deb/etc/skel"
		printf '%s\n' 'Package: desktop-base' "Version: $n" 'Architecture: all' 'Maintainer: Nobody <nobody@tare.test>' \
			'Description: stand-in for desktop-base' >"$deb/DEBIAN/control"
		echo /etc/skel/.face >"$deb/DEBIAN/conffiles"
		echo "swirl $n" >"$deb/etc/skel/.face"
		dpkg-deb --root-owner-group -b "$deb" "$deb.deb" >/dev/null
	done
	for n in 1 2; do
		dpkg_in -i "$root/desktop$n.deb"
		[[ $(ls -A "$fs/etc/skel") == .face && ! -L $fs/etc/skel/.face ]]
		cmp "$fs/etc/skel/.face" logos/tare-face.svg
		[[ $(<"$fs/etc/skel-face.debian") == "swirl $n" ]]
	done
	dpkg_in -r tare-release
	[[ ! -L $fs/etc/skel/.face && $(<"$fs/etc/skel/.face") == 'swirl 2' && ! -e $fs/etc/skel-face.debian ]]
	dpkg_in -i "$release"
	[[ ! -L $fs/etc/skel/.face && $(<"$fs/etc/skel-face.debian") == 'swirl 2' ]]
	cmp "$fs/etc/skel/.face" logos/tare-face.svg
	# An update of the package puts its picture back where it was changed or deleted.
	echo 'not the picture' >"$fs/etc/skel/.face"
	dpkg_in -i "$release"
	cmp "$fs/etc/skel/.face" logos/tare-face.svg

	# An install that fails while it unpacks gives Debian's files back: dpkg then runs the new package's postrm.
	dpkg_in -P tare-release
	dpkg-deb -e "$release" "$root/control"
	if ! fakeroot -- env LC_ALL=C DPKG_ROOT="$fs" PATH="$tools" sh "$root/control/preinst" install 2>"$fs.err"; then
		cat "$fs.err" >&2
		return 1
	fi
	warned /usr/lib/os-release /etc/issue /etc/issue.net
	[[ ! -e $fs/usr/lib/os-release && -s $fs/var/lib/dpkg/diversions ]]
	fakeroot -- env DPKG_ROOT="$fs" PATH="$tools" sh "$root/control/postrm" abort-install
	[[ $(state) == 'Debian2|Debian 2|debian|' && ! -s $fs/var/lib/dpkg/diversions ]]
	[[ $(<"$fs/etc/skel/.face") == 'swirl 2' ]]
	pass "The system's name: Tare's once unpacked, through updates of base-files, and Debian's again when removed"
}

# grub_stand_ins DIR: grub-install, efibootmgr, update-grub and debconf-show for PATH, in DIR, as far as Tare's
# scripts can tell them from the real ones. They keep in DIR.state what a test looks at: log, each call of the first
# three on a line; firmware, the boot entries as efibootmgr prints them; answers, what debconf has of GRUB's, as
# debconf-show prints it; and fail, the one thing that is to go wrong.
grub_stand_ins() {
	mkdir -p "$1.state"
	cat >"$1/grub-install" <<'EOF'
#!/bin/sh
# GRUB under the name of its setting, which is Tare's: its folder, and its entry in the firmware, first in the order.
state=${0%/*}.state
echo "grub-install${*:+ $*}" >>"$state/log"
fail=$(cat "$state/fail")
case $* in
'' | --force-extra-removable) ;;
*)
	echo "grub-install: not a call the tests know: $*" >&2
	exit 64
	;;
esac
echo 'Installing for x86_64-efi platform.' >&2
if [ "$fail" = install ]; then
	echo 'grub-install: error: cannot find EFI directory.' >&2
	exit 1
fi
mkdir -p "$DPKG_ROOT/boot/efi/EFI/tare"
for file in shimx64.efi grubx64.efi mmx64.efi fbx64.efi BOOTX64.CSV grub.cfg; do
	[ "$fail" = "$file" ] || echo "Tare's $file" >"$DPKG_ROOT/boot/efi/EFI/tare/$file"
done
order=$(sed -n 's/^BootOrder: //p' "$state/firmware")
if [ "$fail" = order ]; then order=$order,0004; else order=0004,$order; fi
sed -i "s/^BootOrder: .*/BootOrder: $order/" "$state/firmware"
printf 'Boot0004* tare\tHD(1,GPT,2222,0x800,0x1e8000)/\\EFI\\tare\\shimx64.efi\n' >>"$state/firmware"
echo 'Installation finished. No error reported.' >&2
EOF
	cat >"$1/efibootmgr" <<'EOF'
#!/bin/sh
state=${0%/*}.state
echo "efibootmgr${*:+ $*}" >>"$state/log"
fail=$(cat "$state/fail")
case $* in
'')
	if [ "$fail" = list ]; then
		echo 'EFI variables are not supported on this system.' >&2
		exit 2
	fi
	cat "$state/firmware"
	;;
'-q -b '????' -B')
	if [ "$fail" = delete ]; then
		echo 'Could not delete variable: Permission denied' >&2
		exit 5
	fi
	sed -i "/^Boot$3[* ]/d; /^BootOrder: /{s/$3//; s/,,/,/; s/ ,/ /; s/,\$//}" "$state/firmware"
	;;
*)
	echo "efibootmgr: not a call the tests know: $*" >&2
	exit 64
	;;
esac
EOF
	cat >"$1/update-grub" <<'EOF'
#!/bin/sh
state=${0%/*}.state
echo "update-grub${*:+ $*}" >>"$state/log"
echo 'Generating grub configuration file ...' >&2
if [ "$(cat "$state/fail")" = menu ]; then
	echo '/usr/sbin/grub-probe: error: cannot find a device for / (is /dev mounted?).' >&2
	exit 1
fi
echo done >&2
EOF
	cat >"$1/debconf-show" <<'EOF'
#!/bin/sh
state=${0%/*}.state
if [ "$(cat "$state/fail")" = answers ] || [ "$1" != grub-efi-amd64 ]; then
	echo 'debconf: DbDriver "config": could not open /var/cache/debconf/config.dat' >&2
	exit 1
fi
cat "$state/answers"
EOF
	chmod +x "$1/grub-install" "$1/efibootmgr" "$1/update-grub" "$1/debconf-show"
}

# GRUB under Tare's name: moved once, on a computer with UEFI, and only when the new folder and its place in the
# firmware's order are sure; otherwise as it was, without failing the package.
test_packages_grub_name() {
	local root="$test_dir/packages-grub" fs tools state release efi what tab=$'\t'
	fs=$root/fs tools=$root/tools state=$root/tools.state efi=$root/fs/boot/efi/EFI
	# What is run where all goes well, up to the checks and to the end: with the removable copy, as after the
	# installer, and without it.
	local -r install='grub-install --force-extra-removable'
	local -r started="$install${tab}efibootmgr" moved="$install${tab}efibootmgr${tab}efibootmgr -q -b 0001 -B"
	local -r moved_plain="grub-install${tab}efibootmgr${tab}efibootmgr -q -b 0001 -B"
	build_packages
	release=$test_dir/packages/tare-release_0.1.0~test_all.deb
	dpkg_tools "$tools"
	dpkg_tools "$root/no-grub"
	grub_stand_ins "$tools"
	mkdir -p "$fs/var/lib/dpkg" "$root/debian"
	for what in shimx64.efi grubx64.efi mmx64.efi fbx64.efi BOOTX64.CSV grub.cfg; do
		echo "Debian's $what" >"$root/debian/$what"
	done

	# start [WHAT]: the computer as the installer leaves it, with WHAT to go wrong. GRUB is in Debian's folder, and
	# the firmware starts it first. Entry 0000 is another Debian's, on another disk, which is not Tare's to remove.
	# GRUB's answers are those of an install on an empty disk, where the installer turns on the copy in EFI/BOOT.
	start() {
		printf '%s\n' '  grub2/update_nvram: true' '* grub2/linux_cmdline_default: quiet' \
			'  grub2/force_efi_extra_removable: true' >"$state/answers"
		rm -rf "$efi"
		mkdir -p "$efi/BOOT"
		echo "Debian's shim" >"$efi/BOOT/BOOTX64.EFI"
		cp -R "$root/debian" "$efi/debian"
		printf '%s\n' 'BootCurrent: 0001' 'Timeout: 0 seconds' 'BootOrder: 0001,0000,0002' \
			"Boot0000* debian${tab}HD(1,GPT,1111,0x800,0x219800)/\\EFI\\debian\\shimx64.efi" \
			"Boot0001* debian${tab}HD(1,GPT,2222,0x800,0x1e8000)/\\EFI\\debian\\shimx64.efi" \
			"Boot0002* Internal Hard Disk${tab}PciRoot(0x0)/Pci(0x2,0x4)/NVMe(0x1,00)/HD(1,GPT,2222,0x800,0x1e8000)0000424f" \
			>"$state/firmware"
		echo "${1-}" >"$state/fail"
		: >"$state/log"
	}
	# calls: what was run of GRUB's and the firmware's, in order, with tabs between.
	calls() {
		paste -s "$state/log"
	}
	# as_it_was: Debian's folder and its entry in the firmware are untouched.
	as_it_was() {
		diff -r "$root/debian" "$efi/debian"
		grep -Fqx "Boot0001* debian${tab}HD(1,GPT,2222,0x800,0x1e8000)/\\EFI\\debian\\shimx64.efi" "$state/firmware"
	}
	# is_moved: GRUB is in Tare's folder and no longer in Debian's, the removable copy is as it was, the firmware
	# starts Tare's folder first, and the other Debian's entry is there.
	is_moved() {
		[[ $(ls "$efi") == $'BOOT\ntare' && $(<"$efi/BOOT/BOOTX64.EFI") == "Debian's shim" ]]
		diff <(ls "$root/debian") <(ls "$efi/tare")
		diff -u <(printf '%s\n' 'BootCurrent: 0001' 'Timeout: 0 seconds' 'BootOrder: 0004,0000,0002' \
			"Boot0000* debian${tab}HD(1,GPT,1111,0x800,0x219800)/\\EFI\\debian\\shimx64.efi" \
			"Boot0002* Internal Hard Disk${tab}PciRoot(0x0)/Pci(0x2,0x4)/NVMe(0x1,00)/HD(1,GPT,2222,0x800,0x1e8000)0000424f" \
			"Boot0004* tare${tab}HD(1,GPT,2222,0x800,0x1e8000)/\\EFI\\tare\\shimx64.efi") "$state/firmware"
	}
	# grub_name_move [PATH]: the script as the package has it, at work in $fs.
	grub_name_move() {
		DPKG_ROOT=$fs PATH=${1-$tools} "$root/files/usr/libexec/tare/grub-name" move 2>"$root/err"
	}
	# stays WHAT CALLS MESSAGE: with WHAT going wrong, the script ends with 0 after that one line, having run CALLS
	# and no more, and Debian's folder and entry are as they were.
	stays() {
		start "$1"
		grub_name_move
		diff -u <(echo "grub-name: GRUB keeps its folder EFI/debian and the firmware's entry for it: $3") "$root/err"
		[[ $(calls) == "$2" ]]
		as_it_was
	}

	# The script on its own. All goes well: Debian's entry and folder go, last, and nothing is said.
	dpkg-deb -x "$release" "$root/files"
	start
	grub_name_move
	[[ ! -s $root/err && $(calls) == "$moved" ]]
	is_moved
	# Each thing that can go wrong, with what the commands say themselves kept out of the one line.
	stays install "$install" 'grub-install failed (grub-install: error: cannot find EFI directory.).'
	stays grub.cfg "$install" 'grub-install left EFI/tare without grub.cfg.'
	stays shimx64.efi "$install" 'grub-install left EFI/tare without shimx64.efi.'
	stays list "$started" "efibootmgr did not list the firmware's boot entries."
	stays order "$started" "the firmware's first boot entry does not start EFI/tare."
	stays delete "$moved" 'efibootmgr did not remove the boot entry 0001.'
	# GRUB that was told to leave the firmware's entries alone is left alone: nothing is installed or removed.
	start
	sed -i 's|update_nvram: true|update_nvram: false|' "$state/answers"
	grub_name_move
	diff -u <(echo "grub-name: GRUB keeps its folder EFI/debian and the firmware's entry for it: GRUB is set up" \
		"not to change the firmware's boot entries (grub2/update_nvram), and its own package will use Tare's name" \
		'at its next update.') "$root/err"
	[[ -z $(calls) ]]
	as_it_was
	# GRUB without the removable copy is installed again without it, and moved the same.
	start
	sed -i 's|removable: true|removable: false|' "$state/answers"
	grub_name_move
	[[ ! -s $root/err && $(calls) == "$moved_plain" ]]
	is_moved
	# An answer that cannot be read is the default one, which is to change the entries and to make no removable
	# copy: debconf that fails, has no such question, or is not there.
	start answers
	grub_name_move
	[[ ! -s $root/err && $(calls) == "$moved_plain" ]]
	is_moved
	start
	: >"$state/answers"
	grub_name_move
	[[ ! -s $root/err && $(calls) == "$moved_plain" ]]
	is_moved
	start
	mv "$tools/debconf-show" "$root/debconf-show"
	grub_name_move
	mv "$root/debconf-show" "$tools/debconf-show"
	[[ ! -s $root/err && $(calls) == "$moved_plain" ]]
	is_moved
	# Where the firmware has lost the entry of Debian's folder, the folder still goes, and the other Debian's entry
	# is still not touched.
	start
	sed -i '/^Boot0001/d; s/^BootOrder: 0001,/BootOrder: /' "$state/firmware"
	grub_name_move
	[[ ! -s $root/err && $(calls) == "$started" ]]
	is_moved
	# A file that GRUB did not put in Debian's folder is not deleted with it.
	start
	echo "somebody's" >"$efi/debian/other.efi"
	grub_name_move
	grep -Fqx "grub-name: GRUB keeps its folder EFI/debian and the firmware's entry for it: grub-install left EFI/tare without other.efi." "$root/err"
	[[ $(<"$efi/debian/other.efi") == "somebody's" && $(calls) == "$install" ]]
	# Nothing to move: GRUB is not in Debian's folder, or there is no GRUB to install.
	start
	rm -r "$efi/debian"
	grub_name_move
	[[ ! -s $root/err && -z $(calls) ]]
	start
	grub_name_move "$root/no-grub"
	[[ ! -s $root/err && -z $(calls) ]]
	as_it_was
	if DPKG_ROOT=$fs PATH=$tools "$root/files/usr/libexec/tare/grub-name" 2>"$root/err"; then return 1; fi
	[[ $(<"$root/err") == 'grub-name: usage: grub-name move' ]]

	# The package. With UEFI and GRUB, its first install moves GRUB and then writes the menu anew; an update of it
	# writes the menu alone, also where GRUB is in Debian's folder.
	mkdir -p "$fs/sys/firmware/efi" "$fs/boot/grub"
	: >"$fs/boot/grub/grub.cfg"
	start
	dpkg_in -i "$release"
	[[ $(calls) == "$moved${tab}update-grub" ]]
	is_moved
	start
	dpkg_in -i "$release"
	[[ $(calls) == update-grub ]]
	as_it_was
	# The move that fails, and the menu that is not written, each say a line and leave the package set up.
	dpkg_in -P tare-release
	start order
	dpkg_in -i "$release"
	[[ $(calls) == "$started${tab}update-grub" ]]
	as_it_was
	[[ $(grep -c '^grub-name: ' "$fs.err") == 1 ]]
	dpkg_in -P tare-release
	start menu
	dpkg_in -i "$release"
	[[ $(calls) == "$moved${tab}update-grub" ]]
	grep -Fqx "tare-release: update-grub failed, so GRUB's menu keeps the name it had." "$fs.err"
	dpkg_in --audit
	[[ ! -s $fs.log && ! -s $fs.err ]]
	# With a BIOS there is no folder to move, only the menu; and GRUB that has no menu yet gets none.
	dpkg_in -P tare-release
	rmdir "$fs/sys/firmware/efi"
	start
	dpkg_in -i "$release"
	[[ $(calls) == update-grub ]]
	as_it_was
	dpkg_in -P tare-release
	rm "$fs/boot/grub/grub.cfg"
	start
	dpkg_in -i "$release"
	[[ -z $(calls) ]]
	# A container on a computer with UEFI, or the image's build: no program of GRUB's, and nothing is done.
	dpkg_in -P tare-release
	mkdir "$fs/sys/firmware/efi"
	: >"$fs/boot/grub/grub.cfg"
	start
	tools=$root/no-grub dpkg_in -i "$release"
	[[ -z $(calls) ]]
	as_it_was
	dpkg_in --audit
	[[ ! -s $fs.log && ! -s $fs.err ]]
	pass "GRUB's name: moved to Tare's once, with UEFI, when the new folder and entry are sure; otherwise as it was"
}

# alternatives_stand_in DIR: update-alternatives for PATH, in DIR: dpkg's own, held to the folder DPKG_ROOT with
# every path it writes to, so that what it is told is checked as it would be on a computer. With no DPKG_ROOT, which
# would be this computer, it does nothing and fails.
alternatives_stand_in() {
	cat >"$1/update-alternatives" <<EOF
#!/bin/sh
if [ -z "\$DPKG_ROOT" ]; then
	echo 'update-alternatives: the tests run this in a throwaway folder only' >&2
	exit 64
fi
exec '$(PATH=$PATH:/usr/sbin:/sbin type -P update-alternatives)' --root "\$DPKG_ROOT" --log /dev/null "\$@"
EOF
	chmod +x "$1/update-alternatives"
}

# boot_stand_ins DIR: plymouth-set-default-theme, update-initramfs and fc-cache for PATH, in DIR, as far as Tare's
# scripts can tell them from the real ones. They keep in DIR.state what a test looks at: log, each call that changes
# something on a line; theme, the one that is chosen, or nothing; and fail, the one thing that is to go wrong.
boot_stand_ins() {
	mkdir -p "$1.state"
	: >"$1.state/log"
	: >"$1.state/theme"
	: >"$1.state/fail"
	cat >"$1/plymouth-set-default-theme" <<'EOF'
#!/bin/sh
# As the real one, it answers with Debian's theme when none is chosen or the chosen one is not there, and does not
# choose one that is not there.
state=${0%/*}.state
theme_file() {
	echo "$DPKG_ROOT/usr/share/plymouth/themes/$1/$1.plymouth"
}
if [ $# = 0 ]; then
	theme=$(cat "$state/theme")
	[ -n "$theme" ] && [ -e "$(theme_file "$theme")" ] || theme=ceratopsian
	echo "$theme"
	exit
fi
echo "plymouth-set-default-theme $*" >>"$state/log"
if [ "$(cat "$state/fail")" = theme ]; then
	echo 'plymouth-set-default-theme: failed' >&2
	exit 1
fi
case $* in
--reset) : >"$state/theme" ;;
# With -R the real one builds the initramfs itself, there and then: Tare's scripts leave that to update-initramfs.
-* | *' '*)
	echo "plymouth-set-default-theme: not a call the tests know: $*" >&2
	exit 64
	;;
*)
	[ -e "$(theme_file "$1")" ] || exit 1
	echo "$1" >"$state/theme"
	;;
esac
EOF
	cat >"$1/update-initramfs" <<'EOF'
#!/bin/sh
state=${0%/*}.state
echo "update-initramfs${*:+ $*}" >>"$state/log"
[ "$(cat "$state/fail")" != initramfs ]
EOF
	cat >"$1/fc-cache" <<'EOF'
#!/bin/sh
state=${0%/*}.state
echo "fc-cache $*" >>"$state/log"
[ "$(cat "$state/fail")" != cache ]
EOF
	chmod +x "$1/plymouth-set-default-theme" "$1/update-initramfs" "$1/fc-cache"
}

# Tare's look before anybody logs in and on a new desktop: the logos and emblems in Debian's places, the boot screen
# and the wallpaper. What the person chose in their place stays.
test_packages_branding() {
	local root="$test_dir/packages-branding" fs tools state branding files themes flat kind size file schemas
	local args=() choose=$'plymouth-set-default-theme tare\tupdate-initramfs -u' rebuild='update-initramfs -u'
	fs=$root/fs tools=$root/tools state=$root/tools.state files=$root/files themes=$root/fs/usr/share/plymouth/themes
	mkdir -p "$root"
	build_packages
	branding=$test_dir/packages/tare-branding_0.1.0~test_all.deb
	dpkg-deb -x "$branding" "$files"
	[[ $(dpkg-deb -f "$branding" Architecture) == all ]]
	# After Plymouth, debhelper adds the backend that GNOME's settings need.
	[[ $(dpkg-deb -f "$branding" Depends) == 'plymouth, plymouth-themes, '*gsettings-backend ]]
	# In /etc, the defaults of fastfetch alone, as a link: a file there would stay when the package is removed, and
	# the next install would not be a first one, which chooses the boot screen. It shows Tare's mark as text.
	if dpkg-deb --info "$branding" conffiles >/dev/null 2>&1; then return 1; fi
	[[ $(package_files tare-branding | grep '^\./etc/') == ./etc/xdg/fastfetch/config.jsonc ]]
	[[ $(readlink "$files/etc/xdg/fastfetch/config.jsonc") == /usr/share/tare/fastfetch.jsonc ]]
	cmp "$files/usr/share/tare/tare-logo.txt" logos/tare-logo.txt
	[[ $(sed '/^\/\//d' "$files/usr/share/tare/fastfetch.jsonc" | jq -r '.logo.source, (.modules | length > 0)') == $'/usr/share/tare/tare-logo.txt\ntrue' ]]

	# The pictures: Debian's twelve names for the logos, and the twelve emblems, each as big as its name says.
	diff -u <(printf '%s\n' logo-128.png logo-256.png logo-64.png logo-text-128.png logo-text-256.png logo-text-64.png \
		logo-text-version-128.png logo-text-version-256.png logo-text-version-64.png logo-text-version.svg logo-text.svg logo.svg) \
		<(package_files tare-branding | sed -n 's#^\./usr/share/tare/logos/##p')
	cmp "$files/usr/share/tare/logos/logo-text-version-64.png" logos/tare-boot.png
	diff -u <(for kind in '' -symbolic -white; do
		printf '%s\n' "emblem-vendor$kind-128.png" "emblem-vendor$kind-256.png" "emblem-vendor$kind-64.png" "emblem-vendor$kind.svg"
	done | LC_ALL=C sort) <(package_files tare-branding | sed -n 's#^\./usr/share/tare/emblems/##p')
	# png_size FILE: its width and height, from its header.
	png_size() {
		od -An -tu1 -j16 -N8 "$1" | awk '{print $3 * 256 + $4, $7 * 256 + $8}'
	}
	for size in 64 128 256; do
		cmp "$files/usr/share/tare/logos/logo-$size.png" "logos/tare-logo-$size.png"
		for kind in '' -symbolic -white; do
			[[ $(png_size "$files/usr/share/tare/emblems/emblem-vendor$kind-$size.png") == "$size $size" ]]
		done
	done
	cmp "$files/usr/share/tare/logos/logo.svg" logos/tare-logo.svg
	cmp "$files/usr/share/tare/emblems/emblem-vendor.svg" logos/tare-logo.svg
	cmp "$files/usr/share/icons/hicolor/scalable/apps/tare-logo.svg" logos/tare-logo.svg
	cmp "$files/usr/share/backgrounds/tare/tare-wallpaper-dark.svg" logos/tare-wallpaper-dark.svg
	# The wallpapers GNOME shows are PNGs of the SVGs, at the size they are drawn for: an SVG is drawn again at every
	# login. Nobody could choose the light SVG, so it is not in the package.
	for file in tare-wallpaper-dark tare-wallpaper; do
		[[ $(png_size "$files/usr/share/backgrounds/tare/$file.png") == '3840 2160' ]]
	done
	[[ ! -e $files/usr/share/backgrounds/tare/tare-wallpaper.svg ]]
	# GNOME knows a picture by its first bytes, not by its name: an SVG whose tag starts after the first 256 is an
	# XML file to it, which it does not draw. So no SVG of the package has a longer comment before its tag.
	while IFS= read -r file; do
		head -c 256 "$files/$file" | grep_all '<svg'
	done < <(package_files tare-branding | grep '\.svg$')
	[[ $(package_files tare-branding | grep -c '\.svg$') == 8 ]]
	# The white emblem has no brass, the symbolic one a single colour.
	if grep -qi e5a50a "$files"/usr/share/tare/emblems/emblem-vendor-{white,symbolic}.svg; then return 1; fi
	grep -Fq '<circle cx="32" cy="32" r="28" fill="#ffffff"' "$files/usr/share/tare/emblems/emblem-vendor-white.svg"
	grep -Fq '<circle cx="32" cy="32" r="28" fill="#241f31"' "$files/usr/share/tare/emblems/emblem-vendor-symbolic.svg"
	mkdir -p "$root/dh"
	ln -s "$(type -P true)" "$root/dh/dh"
	if PATH="$root/dh" "$BASH" packages/build.sh 0.1.0 "$root/out" 2>"$root/err"; then return 1; fi
	grep -Fqx 'build: librsvg2-bin is required: make setup' "$root/err"

	# The alternative: Tare's folder at 60, with desktop-base's own twelve slave names.
	flat=$(tr -s '\\\n\t' ' ' <packages/debian/tare-branding.postinst | tr -s ' ')
	[[ $flat == *'update-alternatives --install /usr/share/images/vendor-logos vendor-logos /usr/share/tare/logos 60 '* ]]
	for kind in '' -symbolic -white; do
		for size in 64 128 256 scalable; do
			[[ $flat == *"--slave /usr/share/icons/vendor/"*" emblem-vendor$kind-$size /usr/share/tare/emblems/"* ]]
		done
	done

	# boot-theme on its own, in the unpacked package. The boot screen is Plymouth's spinner with its pictures, and
	# Tare's mark as its watermark, in the middle of the screen where the firmware has no logo.
	dpkg_tools "$tools"
	dpkg_tools "$root/no-plymouth"
	alternatives_stand_in "$tools"
	alternatives_stand_in "$root/no-plymouth"
	boot_stand_ins "$tools"
	# plymouth_themes DIR: Plymouth's own themes there, as far as Tare's scripts look at them.
	plymouth_themes() {
		local name
		for name in spinner bgrt ceratopsian; do
			mkdir -p "$1/$name"
			echo "Plymouth's own" >"$1/$name/$name.plymouth"
		done
		echo throbber >"$1/spinner/throbber-0001.png"
		echo lock >"$1/spinner/lock.png"
	}
	# boot_theme ARGUMENT...: the script, at work in the unpacked package.
	boot_theme() {
		DPKG_ROOT=$files PATH=$tools sh packages/branding/boot-theme "$@"
	}
	# calls: what was run of Plymouth's and the initramfs's, in order, with tabs between. The log is then empty.
	calls() {
		paste -s "$state/log"
		: >"$state/log"
	}
	local made=$files/usr/share/plymouth/themes/tare
	plymouth_themes "$files/usr/share/plymouth/themes"
	boot_theme make
	[[ $(cd "$made" && echo *) == 'lock.png tare.plymouth throbber-0001.png watermark.png' ]]
	cmp "$made/watermark.png" logos/tare-boot.png
	[[ $(<"$made/throbber-0001.png") == throbber ]]
	grep -Fqx 'ModuleName=two-step' "$made/tare.plymouth"
	grep -Fqx 'ImageDir=/usr/share/plymouth/themes/tare' "$made/tare.plymouth"
	grep -Fqx 'WatermarkVerticalAlignment=.45' "$made/tare.plymouth"
	[[ $(grep -c '^UseFirmwareBackground=false$' "$made/tare.plymouth") == 3 ]]
	# plymouth-set-default-theme reads a theme's module from a line that starts with ModuleName=, and Debian's
	# initramfs hook its pictures' folder from the one line with ImageDir.
	[[ $(grep -c 'ModuleName' "$made/tare.plymouth") == 1 ]]
	[[ $(grep -c 'ImageDir' "$made/tare.plymouth") == 1 ]]
	if grep -q '@' "$made/tare.plymouth"; then return 1; fi
	# With the maker's logo in the firmware, that is in the middle and the mark at the foot of the screen.
	mkdir -p "$files/sys/firmware/acpi/bgrt"
	touch "$files/sys/firmware/acpi/bgrt/image"
	boot_theme make
	grep -Fqx 'WatermarkVerticalAlignment=.96' "$made/tare.plymouth"
	[[ $(grep -c '^UseFirmwareBackground=true$' "$made/tare.plymouth") == 3 ]]
	# It is made and removed without a word to Plymouth or the initramfs while it is not the one in use.
	boot_theme remove
	[[ $(ls "$files/usr/share/plymouth/themes") == $'bgrt\nceratopsian\nspinner' && -z $(calls) ]]
	# No Plymouth spinner to build from: nothing is made, and it ends with 0.
	rm -rf "$files/usr/share/plymouth/themes/spinner"
	boot_theme make
	[[ $(ls "$files/usr/share/plymouth/themes") == $'bgrt\nceratopsian' && -z $(calls) ]]
	if boot_theme 2>"$root/err"; then return 1; fi
	[[ $(<"$root/err") == 'boot-theme: usage: boot-theme make|remove' ]]

	# The boot screen's font in the initramfs: a hook that initramfs-tools runs for each one it builds, after
	# Plymouth's own, which it names. The theme writes in Cantarell, and Debian's hook has that font there for its own
	# themes alone: without it Plymouth draws a box for each letter of "Installing Updates...".
	local hook=$files/usr/share/initramfs-tools/hooks/tare-boot-fonts system=$root/system initramfs=$root/initramfs
	local font=/usr/share/fonts/opentype/cantarell/Cantarell-VF.otf boxes='so the boot screen shows its text as boxes.'
	# boot_fonts ARGUMENT...: the hook, as mkinitramfs runs it for the initramfs whose files are in $initramfs.
	boot_fonts() {
		DPKG_ROOT=$system DESTDIR=$initramfs PATH=$tools "$hook" "$@" 2>"$root/err"
	}
	# in_initramfs THEME: a new initramfs, as Plymouth's hook leaves it with that theme in use.
	in_initramfs() {
		rm -rf "$initramfs"
		mkdir -p "$initramfs/usr/share/plymouth/themes/$1"
		touch "$initramfs/usr/share/plymouth/themes/$1/$1.plymouth"
	}
	[[ -x $hook ]]
	[[ $(boot_fonts prereqs) == plymouth && -z $(calls) ]]
	[[ $(grep 'Font=' "$files/usr/share/tare/tare.plymouth.in") == $'Font=Cantarell 12\nTitleFont=Cantarell Light 30' ]]
	# With Tare's theme in the initramfs, the font is there too, where the system has it, and fontconfig knows.
	mkdir -p "$system${font%/*}"
	echo Cantarell >"$system$font"
	in_initramfs tare
	boot_fonts
	cmp "$initramfs$font" "$system$font"
	[[ $(calls) == "fc-cache -s -y $initramfs" && ! -s $root/err ]]
	# Another theme in use, or an initramfs without Plymouth: nothing is added to it.
	in_initramfs bgrt
	boot_fonts
	[[ ! -e $initramfs/usr/share/fonts && -z $(calls) && ! -s $root/err ]]
	rm -rf "$initramfs"
	mkdir "$initramfs"
	boot_fonts
	[[ -z $(ls "$initramfs") && -z $(calls) && ! -s $root/err ]]
	# Whatever goes wrong is said in a line and the hook ends with 0: mkinitramfs builds nothing when a hook fails,
	# and the computer needs its initramfs more than a font.
	in_initramfs tare
	echo cache >"$state/fail"
	boot_fonts
	cmp "$initramfs$font" "$system$font"
	[[ $(calls) == "fc-cache -s -y $initramfs" ]]
	[[ $(<"$root/err") == 'tare-boot-fonts: fc-cache failed, so the boot screen may not find its font.' ]]
	: >"$state/fail"
	in_initramfs tare
	mkdir -p "$initramfs/usr/share/fonts"
	touch "$initramfs/usr/share/fonts/opentype"
	boot_fonts
	[[ -z $(calls) && $(<"$root/err") == *$'\n'"tare-boot-fonts: Cantarell could not be copied, $boxes" ]]
	in_initramfs tare
	rm -r "$system/usr/share/fonts"
	boot_fonts
	[[ ! -e $initramfs/usr/share/fonts && -z $(calls) ]]
	[[ $(<"$root/err") == "tare-boot-fonts: Cantarell is not installed, $boxes" ]]

	# The package, in a folder without Plymouth or desktop-base, as a container or the image's build: it is set up,
	# and no boot screen is made. dpkg there does not have the packages it depends on.
	mkdir -p "$fs/var/lib/dpkg/alternatives" "$fs/etc/alternatives"
	tools=$root/no-plymouth dpkg_in --force-depends -i "$branding"
	[[ ! -e $fs/usr/share/plymouth ]]
	[[ $(readlink "$fs/etc/alternatives/vendor-logos") == /usr/share/tare/logos ]]
	tools=$root/no-plymouth dpkg_in -P tare-branding
	[[ -z $(find "$fs" -name '*tare*' -o -name '*vendor*') ]]
	# Plymouth's programs without its spinner make none either, and none is chosen.
	dpkg_in --force-depends -i "$branding"
	[[ ! -e $fs/usr/share/plymouth && -z $(calls) ]]
	dpkg_in -P tare-branding

	# desktop-base, as far as Tare takes its place: its folder of logos and its emblems, at 50.
	mkdir -p "$fs/usr/share/desktop-base/debian-logos" "$fs/usr/share/images"
	for kind in '' -symbolic -white; do
		for size in 64 128 256 scalable; do
			case $size in scalable) file=scalable/emblems/emblem-vendor$kind.svg ;; *) file=${size}x$size/emblems/emblem-vendor$kind.png ;; esac
			mkdir -p "$fs/usr/share/icons/vendor/${file%/*}"
			echo "Debian's" >"$fs/usr/share/desktop-base/$kind-$size"
			args+=(--slave "/usr/share/icons/vendor/$file" "emblem-vendor$kind-$size" "/usr/share/desktop-base/$kind-$size")
		done
	done
	DPKG_ROOT=$fs PATH=$tools update-alternatives --quiet --install /usr/share/images/vendor-logos vendor-logos \
		/usr/share/desktop-base/debian-logos 50 "${args[@]}"
	# vendor WHOSE: the logos and the emblems that programs find are all WHOSE, Tare's or Debian's.
	vendor() {
		local link want
		for link in "$fs"/usr/share/icons/vendor/*/emblems/*; do
			want=${link##*/}
			case $link in */scalable/*) ;; *x64/*) want=${want%.png}-64.png ;; *x128/*) want=${want%.png}-128.png ;; *) want=${want%.png}-256.png ;; esac
			if [[ $1 == Tare ]]; then
				cmp "$(in_fs "${link#"$fs"}")" "$fs/usr/share/tare/emblems/$want"
			else
				[[ $(<"$(in_fs "${link#"$fs"}")") == "Debian's" ]]
			fi
		done
		[[ $(find "$fs/usr/share/icons/vendor" -type l | wc -l) == 12 ]]
		case $1 in
		Tare) [[ $(readlink "$fs/etc/alternatives/vendor-logos") == /usr/share/tare/logos ]] ;;
		*) [[ $(readlink "$fs/etc/alternatives/vendor-logos") == /usr/share/desktop-base/debian-logos ]] ;;
		esac
	}
	vendor Debian

	# With Plymouth, a first install makes the boot screen and chooses it, and asks for the initramfs as an update
	# does: update-initramfs builds it once, when the whole run of dpkg is done.
	plymouth_themes "$themes"
	dpkg_in --force-depends -i "$branding"
	[[ $(calls) == "$choose" && $(<"$state/theme") == tare ]]
	cmp "$themes/tare/watermark.png" "$(in_fs /usr/share/images/vendor-logos)/logo-text-version-64.png"
	vendor Tare
	# An update: the initramfs is built anew only when the boot screen has changed.
	dpkg_in --force-depends -i "$branding"
	[[ -z $(calls) && $(<"$state/theme") == tare ]]
	vendor Tare
	echo 'another throbber' >"$themes/spinner/throbber-0001.png"
	dpkg_in --force-depends -i "$branding"
	[[ $(calls) == "$rebuild" && $(<"$themes/tare/throbber-0001.png") == 'another throbber' ]]
	# An update when the person chose another theme, and Debian's logos: theirs stay. Tare's theme is kept up to date
	# beside it, and the initramfs, which does not have it, is left alone.
	echo bgrt >"$state/theme"
	DPKG_ROOT=$fs PATH=$tools update-alternatives --quiet --set vendor-logos /usr/share/desktop-base/debian-logos
	echo 'a third throbber' >"$themes/spinner/throbber-0001.png"
	dpkg_in --force-depends -i "$branding"
	[[ -z $(calls) && $(<"$state/theme") == bgrt && $(<"$themes/tare/throbber-0001.png") == 'a third throbber' ]]
	vendor Debian
	# Removed: so does theirs, and Tare's is gone.
	dpkg_in -r tare-branding
	[[ -z $(calls) && $(<"$state/theme") == bgrt && ! -e $themes/tare ]]
	vendor Debian
	# Installed again it is a first install, which chooses Tare's. Removed with it in use, Plymouth is back at its
	# default before the initramfs is built, and nothing of Tare's is left.
	DPKG_ROOT=$fs PATH=$tools update-alternatives --quiet --auto vendor-logos
	dpkg_in --force-depends -i "$branding"
	[[ $(calls) == "$choose" && $(<"$state/theme") == tare ]]
	vendor Tare
	dpkg_in -r tare-branding
	[[ $(calls) == "plymouth-set-default-theme --reset"$'\t'"$rebuild" && -z $(<"$state/theme") ]]
	vendor Debian
	[[ -z $(find "$fs" -name '*tare*') ]]
	dpkg_in --audit
	[[ ! -s $fs.log && ! -s $fs.err ]]

	# What goes wrong with the boot screen is said in a line, and the package is set up, updated and removed.
	echo theme >"$state/fail"
	dpkg_in --force-depends -i "$branding"
	[[ $(calls) == 'plymouth-set-default-theme tare' && -z $(<"$state/theme") ]]
	grep -Fqx "tare-branding: Tare's boot screen could not be set" "$fs.err"
	# A first install whose initramfs cannot be built has chosen the boot screen, for the next one that is built.
	dpkg_in -r tare-branding
	[[ -z $(calls) ]]
	echo initramfs >"$state/fail"
	dpkg_in --force-depends -i "$branding"
	[[ $(calls) == "$choose" && $(<"$state/theme") == tare ]]
	grep -Fqx 'tare-branding: update-initramfs failed, so the computer starts with the boot screen it had.' "$fs.err"
	echo tare >"$state/theme"
	echo initramfs >"$state/fail"
	echo throbber >"$themes/spinner/throbber-0001.png"
	dpkg_in --force-depends -i "$branding"
	[[ $(calls) == "$rebuild" ]]
	grep -Fqx 'boot-theme: update-initramfs failed, so the computer starts with the boot screen it had.' "$fs.err"
	mkdir "$themes/spinner/folder.png"
	dpkg_in --force-depends -i "$branding"
	[[ -z $(calls) && $(ls "$themes") == $'bgrt\nceratopsian\nspinner\ntare' && $(<"$themes/tare/throbber-0001.png") == throbber ]]
	grep -Fqx "tare-branding: Tare's boot screen could not be made" "$fs.err"
	echo theme >"$state/fail"
	dpkg_in -r tare-branding
	grep -Fqx "boot-theme: Plymouth's theme could not be reset." "$fs.err"
	[[ ! -e $themes/tare ]]
	dpkg_in --audit
	[[ ! -s $fs.log && ! -s $fs.err ]]

	# The wallpaper: the default of the desktop, light and dark, and of the lock screen, over desktop-base's. GNOME's
	# schemas are stood in for by the keys the settings are for.
	schemas=$fs/usr/share/glib-2.0/schemas
	local dark=file:///usr/share/backgrounds/tare/tare-wallpaper-dark.png light=file:///usr/share/backgrounds/tare/tare-wallpaper.png
	mkdir -p "$schemas" "$root/config/glib-2.0/settings"
	cat >"$schemas/desktop.gschema.xml" <<'EOF'
<schemalist>
	<schema id="org.gnome.desktop.background" path="/org/gnome/desktop/background/">
		<key name="picture-uri" type="s"><default>''</default></key>
		<key name="picture-uri-dark" type="s"><default>''</default></key>
	</schema>
	<schema id="org.gnome.desktop.screensaver" path="/org/gnome/desktop/screensaver/">
		<key name="picture-uri" type="s"><default>''</default></key>
	</schema>
</schemalist>
EOF
	printf '%s\n' '[org.gnome.desktop.background]' "picture-uri='debian'" '[org.gnome.desktop.screensaver]' \
		"picture-uri='debian'" >"$schemas/10_desktop-base.gschema.override"
	# wallpapers: the desktop's light and dark pictures and the lock screen's, for somebody whose own settings are in
	# $root/config, a file and not this computer's dconf.
	wallpapers() {
		local key
		glib-compile-schemas --strict "$schemas"
		for key in 'background picture-uri' 'background picture-uri-dark' 'screensaver picture-uri'; do
			# shellcheck disable=SC2086 # a schema and a key
			env -i PATH="$PATH" LD_LIBRARY_PATH="${LD_LIBRARY_PATH-}" HOME="$root" XDG_CONFIG_HOME="$root/config" \
				GSETTINGS_BACKEND=keyfile gsettings --schemadir "$schemas" get org.gnome.desktop.$key
		done
	}
	# listed: the light and dark pictures of Tare's entry among the backgrounds in GNOME's settings, each one installed.
	listed() {
		local picture
		sed -nE 's#^ *<(filename|filename-dark)>(.*)</\1>$#\2#p' "$fs/usr/share/gnome-background-properties/tare.xml" |
			while IFS= read -r picture; do
				[[ -s $fs$picture ]] || echo missing
				echo "file://$picture"
			done
	}
	: >"$state/fail"
	rmdir "$themes/spinner/folder.png"
	dpkg_in --force-depends -i "$branding"
	diff -u <(printf "'%s'\n" "$light" "$dark" "$dark") <(wallpapers)
	diff -u <(printf '%s\n' "$light" "$dark") <(listed)
	# A wallpaper the person chose stays through an update, and so does what they did not choose.
	printf '%s\n' '[org/gnome/desktop/background]' "picture-uri='file:///home/me/mine.jpg'" >"$root/config/glib-2.0/settings/keyfile"
	dpkg_in --force-depends -i "$branding"
	diff -u <(printf "'%s'\n" file:///home/me/mine.jpg "$dark" "$dark") <(wallpapers)

	# Without a light wallpaper in logos/, the dark one is the light picture too.
	mkdir -p "$root/repo/installers"
	cp -R logos "$root/repo/"
	packages_tree "$root/repo/packages"
	cp installers/install.sh "$root/repo/installers/"
	rm "$root/repo/logos/tare-wallpaper.svg"
	SOURCE_DATE_EPOCH=0 "$root/repo/packages/build.sh" 0.1.0 "$root/dark" >/dev/null
	rm "$root/config/glib-2.0/settings/keyfile"
	dpkg_in --force-depends -i "$root/dark/tare-branding_0.1.0_all.deb"
	diff -u <(printf "'%s'\n" "$dark" "$dark" "$dark") <(wallpapers)
	diff -u <(printf '%s\n' "$dark" "$dark") <(listed)
	pass "Tare's look: logos, emblems and wallpaper over Debian's, a boot screen where Plymouth is, and what was chosen kept"
}

# stand_in_package DIR NAME VERSION [FIELD...]: a package of that name and version, DIR/NAME_VERSION.deb, with the
# files of the folder DIR/NAME_VERSION, which is made if it is missing, and with those other fields.
stand_in_package() {
	local dir=$1/$2_$3
	mkdir -p "$dir/DEBIAN"
	printf '%s\n' "Package: $2" "Version: $3" 'Architecture: all' 'Maintainer: Nobody <nobody@tare.test>' "${@:4}" \
		'Description: a stand-in' >"$dir/DEBIAN/control"
	dpkg-deb --root-owner-group -b "$dir" "$dir.deb" >/dev/null
}

# installed NAME: how dpkg has that package in $fs, as "install ok installed", and its version.
installed() {
	dpkg-query --admindir="$fs/var/lib/dpkg" -W -f '${Status} ${Version}\n' "$1"
}

# The dock, the top bar, the task switcher and the window tiling as packages: each the zip of its release, under the release's version and with its settings
# schema compiled, for the GNOME Shell the zip names and every later one; and what stops the build: an archive that
# is not the pinned one, a zip that is another extension or version, and a schema that does not compile.
test_packages_extensions() {
	local root="$test_dir/packages-extensions" fs tools name dir doc notice sources before file
	local extensions=usr/share/gnome-shell/extensions address=https://github.com/tare-OS
	mkdir -p "$root/bin" "$root/web"
	build_packages
	# The releases this tree pins, in the shape make and sh both read: a version and a checksum for each.
	diff -u <(printf '%s\n' dock_version dock_sha256 topbar_version topbar_sha256 task_switcher_version \
		task_switcher_sha256 tiling_version tiling_sha256 shell_version usb_version usb_sha256 theme_version theme_sha256 store_version store_sha256 \
		git_accounts_version git_accounts_sha256 actionlint_version actionlint_sha256) \
		<(grep -v '^#' packages/sources.conf | cut -d= -f1)
	if grep -Evx '#.*|[a-z_]+_(version=[0-9]+(\.[0-9]+)*|sha256=[0-9a-f]{64})' packages/sources.conf; then return 1; fi
	# field NAME FIELD: that field of the built package.
	field() { dpkg-deb -f "$test_dir/packages/gnome-shell-extension-tare-$1"_*.deb "$2"; }
	[[ $(field dock Version) == "$dock_stand_in+tare0.1.0~test" && $(field topbar Version) == "$topbar_stand_in+tare0.1.0~test" ]]
	[[ $(field task-switcher Version) == "$switcher_stand_in+tare0.1.0~test" && $(field tiling Version) == "$tiling_stand_in+tare0.1.0~test" ]]
	# The oldest GNOME Shell of the zip's list, from its first test release on, and no newest one.
	[[ $(field dock Depends) == 'gnome-shell (>= 45~)' && $(field topbar Depends) == 'gnome-shell (>= 46~)' ]]
	[[ $(field task-switcher Depends) == 'gnome-shell (>= 51~)' && $(field tiling Depends) == 'gnome-shell (>= 50~)' ]]
	[[ $(field dock Architecture) == all && $(field topbar Architecture) == all ]]
	[[ $(field task-switcher Architecture) == all && $(field tiling Architecture) == all ]]
	for name in dock topbar task-switcher tiling; do
		dir=./$extensions/tare-$name@tare-os
		# The zip's own files, and in the package's own folder its licence, compressed as a long one is, and the top
		# bar's notice of the projects it joins.
		doc=./usr/share/doc/gnome-shell-extension-tare-$name
		[[ $name == topbar ]] && notice=("$doc/NOTICE" "$dir/NOTICE") || notice=()
		diff -u <(printf '%s\n' "$doc/LICENSE.gz" "${notice[@]::1}" "$doc/changelog.gz" "$doc/copyright" "$dir/LICENSE" \
			"${notice[@]:1}" "$dir/extension.js" "$dir/metadata.json" \
			"$dir/schemas/10_tare-$name.gschema.override" "$dir/schemas/gschemas.compiled" \
			"$dir/schemas/org.gnome.shell.extensions.tare-$name.gschema.xml") \
			<(package_files "gnome-shell-extension-tare-$name")
		# Root's, and for everybody to read, whatever the zip said.
		if dpkg-deb --fsys-tarfile "$test_dir/packages/gnome-shell-extension-tare-$name"_*.deb | tar -tv |
			grep -v '^\(-rw-r--r--\|drwxr-xr-x\) root/root '; then return 1; fi
	done

	# Installed beside a GNOME Shell (a stand-in): the zip's own files, and the defaults that came beside the schema
	# are the ones GNOME reads. gsettings reads the compiled file alone here, and no setting of this computer.
	fs=$root/fs tools=$root/tools
	dpkg_tools "$tools"
	mkdir -p "$fs/var/lib/dpkg"
	for name in 51.0-1 45~beta-1; do
		stand_in_package "$root" gnome-shell "$name"
	done
	before=$(cd "$fs" && find . ! -path './var/lib/dpkg*' | LC_ALL=C sort)
	dpkg_in -i "$root/gnome-shell_51.0-1.deb" "$test_dir/packages"/gnome-shell-extension-tare-{dock,topbar,task-switcher,tiling}_*.deb
	[[ ! -s $fs.err ]]
	for name in dock topbar task-switcher tiling; do
		dir=$fs/$extensions/tare-$name@tare-os
		unzip -p "$test_dir/sources/tare-$name"-*.zip metadata.json | cmp - "$dir/metadata.json"
		[[ $(jq -r .uuid "$dir/metadata.json") == "tare-$name@tare-os" ]]
		[[ $(GSETTINGS_BACKEND=memory gsettings --schemadir "$dir/schemas" get "org.gnome.shell.extensions.tare-$name" \
			active-preset) == "'tare'" ]]
		[[ $(GSETTINGS_BACKEND=memory gsettings --schemadir "$dir/schemas" get "org.gnome.shell.extensions.tare-$name" \
			show-overview-at-login) == false ]]
	done

	# A build with none of the archives downloads each from its project's release, once, and keeps it under a name with
	# its version. curl is a stand-in, which has what $root/web has; the tree pins the stand-ins.
	cat >"$root/bin/curl" <<'EOF'
#!/bin/sh
for address; do :; done
echo "$address" >>"$MOCK/asked"
file=${address##*/}
case $address in
https://extensions.gnome.org/api/v1/extensions/*/versions/*)
	file=${address#*/extensions/}
	file=${file%%/*}.zip
	;;
esac
while [ "$1" != -o ]; do shift; done
cp "$MOCK/web/$file" "$2" 2>/dev/null
EOF
	chmod +x "$root/bin/curl"
	packages_tree "$root/tree"
	cp "$test_dir/sources/tare-dock-$dock_stand_in.zip" "$root/web/tare-dock@tare-os.zip"
	cp "$test_dir/sources/tare-topbar-$topbar_stand_in.zip" "$root/web/tare-topbar@tare-os.zip"
	cp "$test_dir/sources/tare-task-switcher-$switcher_stand_in.zip" "$root/web/$switcher.zip"
	cp "$test_dir/sources/tare-tiling-$tiling_stand_in.zip" "$root/web/$tiling.zip"
	cp "$test_dir/sources/true-usb-progress-$usb_stand_in.zip" "$root/web/$usb.zip"
	cp "$test_dir/sources/tare-theme-$theme_stand_in.tar.gz" "$root/web/"
	cp "$test_dir/sources/actionlint-$actionlint_stand_in.tar.gz" "$root/web/actionlint_${actionlint_stand_in}_linux_amd64.tar.gz"
	# build OUT: a build of that tree, with the archives of $sources and that curl.
	build() {
		MOCK=$root PATH=$root/bin:$PATH TARE_SOURCES=$sources TARE_PACKAGES_DIR=$root/tree packages/build.sh 0.1.1 "$1"
	}
	sources=$root/kept
	# It says each step as it starts, a download among them, and each package it has written.
	build "$root/next" >"$root/said"
	diff -u <(sed -e 's/^/build: Downloading /' -e 's/$/.../' "$root/asked" &&
		printf 'build: %s...\n' 'Drawing the wallpapers' "Building Tare's packages, version 0.1.1" &&
		printf 'build: Made %s\n' "$root/next"/*.deb) "$root/said"
	diff -u <(printf '%s\n' "$address/tare-dock/releases/download/v$dock_stand_in/tare-dock@tare-os.zip" \
		"$address/tare-topbar/releases/download/v$topbar_stand_in/tare-topbar@tare-os.zip" \
		"$address/tare-task-switcher/releases/download/v$switcher_stand_in/$switcher.zip" \
		"$address/tare-tiling/releases/download/v$tiling_stand_in/$tiling.zip" \
		"https://extensions.gnome.org/api/v1/extensions/$usb/versions/$usb_stand_in/?format=zip" \
		"$address/tare-theme/releases/download/v$theme_stand_in/tare-theme-$theme_stand_in.tar.gz" \
		"https://github.com/rhysd/actionlint/releases/download/v$actionlint_stand_in/actionlint_${actionlint_stand_in}_linux_amd64.tar.gz") "$root/asked"
	diff -u <(cd "$test_dir/sources" && sha256sum -- actionlint* tare-dock* tare-task-switcher* tare-theme* tare-tiling* tare-topbar* true-usb-progress*) <(cd "$sources" && sha256sum -- *)
	# With every archive there already, no download is said.
	build "$root/again" >"$root/said"
	if grep -q Downloading "$root/said"; then return 1; fi
	[[ $(wc -l <"$root/asked") == 7 ]]
	for file in "$root/next"/*.deb; do
		cmp "$file" "$root/again/${file##*/}"
	done

	# An update, a removal and a purge: the newer version, and then nothing of either.
	dpkg_in -i "$root/next"/gnome-shell-extension-tare-{dock,topbar,task-switcher,tiling}_*.deb
	[[ $(installed gnome-shell-extension-tare-dock) == "install ok installed $dock_stand_in+tare0.1.1" ]]
	[[ $(installed gnome-shell-extension-tare-topbar) == "install ok installed $topbar_stand_in+tare0.1.1" ]]
	[[ $(installed gnome-shell-extension-tare-task-switcher) == "install ok installed $switcher_stand_in+tare0.1.1" ]]
	[[ $(installed gnome-shell-extension-tare-tiling) == "install ok installed $tiling_stand_in+tare0.1.1" ]]
	dpkg_in -r gnome-shell-extension-tare-dock
	[[ ! -e $fs/$extensions/tare-dock@tare-os && -e $fs/$extensions/tare-topbar@tare-os/extension.js ]]
	dpkg_in -i "$root/next"/gnome-shell-extension-tare-dock_*.deb
	[[ -s $fs/$extensions/tare-dock@tare-os/schemas/gschemas.compiled ]]
	dpkg_in -P gnome-shell-extension-tare-dock gnome-shell-extension-tare-topbar gnome-shell-extension-tare-task-switcher gnome-shell-extension-tare-tiling gnome-shell
	dpkg_in --audit
	[[ ! -s $fs.log && ! -s $fs.err ]]
	diff -u <(printf '%s\n' "$before") <(cd "$fs" && find . ! -path './var/lib/dpkg*' | LC_ALL=C sort)
	# An older GNOME Shell than an extension lists does not get it: here a test release of 45, which has the dock.
	dpkg_in -i "$root/gnome-shell_45~beta-1.deb" "$root/next"/gnome-shell-extension-tare-dock_*.deb
	if dpkg_in -i "$root/next"/gnome-shell-extension-tare-topbar_*.deb 2>/dev/null; then return 1; fi
	grep -Fq 'gnome-shell-extension-tare-topbar depends on gnome-shell (>= 46~)' "$fs.err"

	# stops MESSAGE: the build of that tree stops, and MESSAGE is the last it says. It writes no package.
	stops() {
		if build "$root/out" >"$root/err" 2>&1; then return 1; fi
		diff -u <(echo "build: $1") <(tail -n 1 "$root/err")
		[[ ! -e $root/out ]]
	}
	# fresh: $sources has the stand-ins again, and the tree pins them.
	sources=$root/sources
	fresh() {
		[[ ! -d $sources ]] || rm -r "$sources"
		cp -R "$test_dir/sources" "$sources"
		pins "$sources" >"$root/tree/sources.conf"
	}
	# An archive that is there with another checksum than the pinned one is not used, and not replaced either: the
	# build stops, and the file is as it was.
	for file in "tare-dock-$dock_stand_in.zip" "tare-theme-$theme_stand_in.tar.gz"; do
		fresh
		echo 'another archive' >"$sources/$file"
		name=${file%-*}
		stops "$sources/$file does not have the SHA-256 checksum that packages/sources.conf pins for $name: it is not used."
		[[ $(<"$sources/$file") == 'another archive' ]]
	done
	[[ $(wc -l <"$root/asked") == 7 ]]
	# A download with another checksum is not kept at all, and neither is one that fails.
	fresh
	rm "$sources/tare-topbar-$topbar_stand_in.zip"
	echo 'another archive' >"$root/web/tare-topbar@tare-os.zip"
	file=$address/tare-topbar/releases/download/v$topbar_stand_in/tare-topbar@tare-os.zip
	stops "$file does not have the SHA-256 checksum that packages/sources.conf pins for tare-topbar."
	rm "$root/web/tare-topbar@tare-os.zip"
	stops "Unable to download $file."
	diff -u <(printf '%s\n' "actionlint-$actionlint_stand_in.tar.gz" "tare-dock-$dock_stand_in.zip" \
		"tare-git-accounts-$accounts_stand_in.tar.xz" "tare-store-$store_stand_in.tar.xz" \
		"tare-task-switcher-$switcher_stand_in.zip" "tare-theme-$theme_stand_in.tar.gz" "tare-tiling-$tiling_stand_in.zip" "true-usb-progress-$usb_stand_in.zip") <(ls "$sources")
	# A zip that is another extension, another version of it, or no zip, each pinned as it is.
	file=$sources/tare-dock-$dock_stand_in.zip
	fresh
	extension_zip "$file" tare-dock other@tare-os "$dock_stand_in" '["51"]'
	pins "$sources" >"$root/tree/sources.conf"
	stops "$file is not the extension tare-dock@tare-os."
	extension_zip "$file" tare-dock tare-dock@tare-os 9.0.0 '["51"]'
	pins "$sources" >"$root/tree/sources.conf"
	stops "$file is not version $dock_stand_in of tare-dock@tare-os: its metadata.json says 9.0.0."
	echo 'no zip' >"$file"
	pins "$sources" >"$root/tree/sources.conf"
	stops "Unable to unpack $file."
	# True USB Write Progress's version is a number of its own, and is looked at too.
	fresh
	extension_zip "$sources/true-usb-progress-$usb_stand_in.zip" true-usb-progress "$usb" 93 '["51"]'
	pins "$sources" >"$root/tree/sources.conf"
	stops "$sources/true-usb-progress-$usb_stand_in.zip is not version $usb_stand_in of $usb: its metadata.json says 93."
	# One without its licence.
	fresh
	NO_LICENSE=1 extension_zip "$file" tare-dock tare-dock@tare-os "$dock_stand_in" '["51"]'
	pins "$sources" >"$root/tree/sources.conf"
	stops "$file has no LICENSE."
	NO_LICENSE=empty extension_zip "$file" tare-dock tare-dock@tare-os "$dock_stand_in" '["51"]'
	pins "$sources" >"$root/tree/sources.conf"
	stops "$file has no LICENSE."
	# A schema that does not compile, here for a default of a key it does not have: what the compiler says, and whose
	# schema it is.
	extension_zip "$file" tare-dock tare-dock@tare-os "$dock_stand_in" '["51"]' 'no-such-key=1'
	pins "$sources" >"$root/tree/sources.conf"
	stops 'The settings schema of tare-dock@tare-os does not compile.'
	grep -Fq no-such-key "$root/err"
	# An extension whose metadata.json names a schema that its zip does not have: only one with no settings goes without.
	mkdir "$root/bare"
	jq -n --arg uuid "$usb" --argjson version "$usb_stand_in" \
		'{uuid: $uuid, version: $version, "settings-schema": "a.schema"}' >"$root/bare/metadata.json"
	rm "$sources/true-usb-progress-$usb_stand_in.zip"
	(cd "$root/bare" && python3 -m zipfile -c "$sources/true-usb-progress-$usb_stand_in.zip" metadata.json)
	extension_zip "$file" tare-dock tare-dock@tare-os "$dock_stand_in" '["51"]'
	pins "$sources" >"$root/tree/sources.conf"
	stops "The settings schema of $usb does not compile."
	# And an archive that is no release of Tare Theme.
	fresh
	file=$sources/tare-theme-$theme_stand_in.tar.gz
	tar -czf "$file" -C "$root" bin
	pins "$sources" >"$root/tree/sources.conf"
	stops "$file is not a release of Tare Theme: it has no folders, shades or Tare/cursors."
	# And a release of them without its licence.
	NO_LICENSE=1 theme_archive "$file"
	pins "$sources" >"$root/tree/sources.conf"
	stops "$file has no Tare/LICENSE."
	pass "The dock, the top bar, the task switcher and the window tiling: packages from the pinned zips, schemas compiled, and any other archive refused"
}

# Tare Theme as a package: the themes, and the folder icons, which the package makes from the Adwaita that is
# installed, makes again when Adwaita changes, and takes away with itself. The desktop's settings have Tare's icons
# as the default only while they are installed, in whichever order the two packages come.
test_packages_theme() {
	local root="$test_dir/packages-icons" fs tools icons settings name before topbar=extensions/tare-topbar@tare-os
	local folder=usr/share/icons/Tare-teal/scalable/places/folder.svg defaults=etc/dconf/db/tare.d/46-icons
	mkdir -p "$root"
	setup_system "$root"
	build_packages
	icons=$test_dir/packages/tare-theme_$theme_stand_in+tare0.1.0~test_all.deb
	settings=$test_dir/packages/tare-desktop-settings_0.1.0~test_all.deb
	[[ $(dpkg-deb -f "$icons" Version) == "$theme_stand_in+tare0.1.0~test" && $(dpkg-deb -f "$icons" Architecture) == all ]]
	[[ -z $(dpkg-deb -f "$icons" Depends) && $(dpkg-deb -f "$icons" Recommends) == adwaita-icon-theme ]]
	# No file has the date of the release's archive, 1970, which Debian's checks refuse in a package.
	if dpkg-deb --fsys-tarfile "$icons" | tar -tv | grep ' 1970-'; then return 1; fi
	# The ten themes, a link in them still a link, the script for the folders with its table, the licence with the
	# notice and the licences of the drawings that are other projects', compressed as long ones are, and nothing else.
	# The copyright file, which is the same in all of Tare's packages, has a part for the dock, the top bar, the task switcher, the window tiling and each
	# project in it, the icons and each of those drawings, and the text of every licence that a part names.
	dpkg-deb --fsys-tarfile "$icons" | tar -xO ./usr/share/doc/tare-theme/copyright >"$root/copyright"
	# No part is left for a drawing that Tare Theme no longer has.
	if grep 'Epiphany\|Malcontent' "$root/copyright"; then return 1; fi
	for name in 'extensions/tare-dock@tare-os/*' "$topbar/"{'*',stylesheet.css,'locale/*','src/tray/*'} \
		"$topbar/schemas/org.gnome.shell.extensions.tare-topbar."{tray,bluetooth,hide}.gschema.xml \
		"$topbar/src/"{'bluetooth/*','hide/*',hide/intellihide.js,hide/desktopIconsIntegration.js} \
		"$topbar/src/prefs/"{PrefsWidgets,ResetButtons,SettingsSignals,ShortcutRow,AboutPage}.js 'icons/*' 'actionlint/*' \
		"extensions/$tiling/*" "extensions/$usb/*" "extensions/$switcher/"{'*',lib.js,effects/glitch_effect.glsl} \
		"extensions/$switcher/ui/icons/hicolor/scalable/actions/"{code,contribute,support,translate}-symbolic.svg \
		'icons/Tare-*/scalable/apps/libreoffice-'{writer,calc,impress,draw,math,base}.svg; do
		grep -Fxq -e "Files: $name" -e "       $name" "$root/copyright" || {
			echo "No part for $name in the copyright file." >&2
			return 1
		}
	done
	diff -u <(printf '%s\n' Expat GPL-3+ GPL-2+ BSD-1-clause BSD-3-clause BSD-3-clause-Go Apache-2.0 CC-BY-SA-4.0 MPL-2.0) <(awk -v RS= '/^License: / { print $2 }' "$root/copyright")
	# A part can be under more than one of them, as the program actionlint is with the libraries in it.
	diff -u <(awk -v RS= '/^License: / { print $2 }' "$root/copyright" | sort) \
		<(awk -v RS= -F '\n' '/^Files: / { for (i = 1; i <= NF; i++) if ($i ~ /^License: /) print substr($i, 10) }' "$root/copyright" | sed 's/ and /\n/g' | sort -u)
	[[ $(package_files tare-theme | grep -c '^\./usr/share/icons/Tare-[a-z]*/index\.theme$') == 9 ]]
	package_files tare-theme | grep_all -Fx ./usr/share/icons/Tare/cursors/default
	if package_files tare-theme | grep_all -Fx ./usr/share/icons/Tare/index.theme; then return 1; fi
	dpkg-deb --fsys-tarfile "$icons" | tar -tv | grep_all '^l.* \./usr/share/icons/Tare-yellow/scalable/apps/other-name\.svg -> app\.svg$'
	diff -u <(printf '%s\n' ./usr/share/doc/tare-theme/LICENSE ./usr/share/doc/tare-theme/NOTICE \
		./usr/share/doc/tare-theme/changelog.gz ./usr/share/doc/tare-theme/copyright \
		./usr/share/doc/tare-theme/licenses/MPL-2.0.txt.gz ./usr/share/tare/icons/folders ./usr/share/tare/icons/shades) \
		<(package_files tare-theme | grep -v '^\./usr/share/icons/Tare\(-[a-z]*\)\?/')

	fs=$root/dpkg tools=$root/tools
	export MOCK=$root
	dpkg_tools "$tools"
	settings_stand_ins "$tools" "$root"
	systemd_stand_in "$tools"
	mkdir -p "$fs/var/lib/dpkg" "$fs/var/lib/systemd" "$fs/etc/systemd/user" "$fs/usr/share/icons" "$fs/usr/local/share" \
		"$fs/boot/grub"
	echo menu >"$fs/boot/grub/grub.cfg"
	echo '# Debian' >"$fs/etc/bash.bashrc"
	# Adwaita's icons, in two versions with folders of another blue, and what the settings depend on. As on a computer,
	# the folders that stay are also another package's, which has a file of its own: one with folders alone, all of
	# them also in the packages of one run, is taken by dpkg for replaced, and forgotten.
	# /etc/systemd is one of those folders, systemd's own on a computer: the settings have a file below it.
	for name in 1-blue 2-navy; do
		mkdir -p "$root/adwaita-icon-theme_$name/usr/share/icons/Adwaita/scalable/places"
		echo "${name#*-}" >"$root/adwaita-icon-theme_$name/usr/share/icons/Adwaita/scalable/places/folder.svg"
		stand_in_package "$root" adwaita-icon-theme "$name"
	done
	mkdir -p "$root/depends_1/etc/systemd" "$root/depends_1/usr/share/icons"
	echo 'its own' >"$root/depends_1/usr/share/depends"
	stand_in_package "$root" depends 1 "Provides: $(dpkg-deb -f "$settings" Depends)"
	dpkg_in -i "$root/depends_1.deb"
	before=$(cd "$fs" && find . ! -path './var/lib/dpkg*' | LC_ALL=C sort)
	# audited: the last run of dpkg had nothing to say on stderr, and dpkg finds nothing half done.
	audited() {
		[[ ! -s $fs.err ]]
		dpkg_in --audit
		[[ ! -s $fs.log && ! -s $fs.err ]]
	}

	# Without Adwaita there is nothing to make the folders from: the package is installed all the same, and says so.
	dpkg_in -i "$icons"
	diff -u <(echo "tare-theme: Adwaita's folder icons could not be read: folders keep their blue whatever the accent colour") \
		"$fs.err"
	[[ $(installed tare-theme) == "install ok installed $theme_stand_in+tare0.1.0~test" ]]
	[[ ! -e $fs/$folder && -s $fs/usr/share/icons/Tare-teal/index.theme && -s $fs/usr/share/tare/icons/folders ]]
	# Adwaita comes, and changes: the folders are made of it each time, without a word.
	dpkg_in -i "$root/adwaita-icon-theme_1-blue.deb"
	audited
	[[ $(<"$fs/$folder") == 'teal, not blue' ]]
	dpkg_in -i "$root/adwaita-icon-theme_2-navy.deb"
	audited
	[[ $(<"$fs/$folder") == 'teal, not navy' ]]
	# So they are when the package itself is installed again, as an update is.
	rm "$fs/$folder"
	dpkg_in -i "$icons"
	audited
	[[ $(<"$fs/$folder") == 'teal, not navy' ]]
	# Removed: the folders it made go with it, and Adwaita's stay.
	dpkg_in -r tare-theme
	audited
	[[ -z $(find "$fs/usr/share/icons" -name 'Tare*') && ! -e $fs/usr/share/tare ]]
	[[ $(<"$fs/usr/share/icons/Adwaita/scalable/places/folder.svg") == navy ]]

	# The desktop's settings, first without the icons: GNOME keeps its own. Then the icons come, and are the default;
	# they go, and are not, while the settings stay installed.
	dpkg_in -i "$settings"
	audited
	[[ ! -e $fs/$defaults ]]
	dpkg_in -i "$icons"
	audited
	diff -u <(printf '%s\n' '[org/gnome/desktop/interface]' "icon-theme='Tare-yellow'" "cursor-theme='Tare'") \
		<(tail -n +2 "$fs/$defaults")
	dpkg_in -r tare-theme
	audited
	[[ ! -e $fs/$defaults && $(installed tare-desktop-settings) == 'install ok installed 0.1.0~test' ]]
	# The other order, and both in one run of dpkg: the same.
	dpkg_in -P tare-desktop-settings
	dpkg_in -i "$icons"
	dpkg_in -i "$settings"
	audited
	[[ -s $fs/$defaults && $(<"$fs/$folder") == 'teal, not navy' ]]
	dpkg_in -P tare-desktop-settings tare-theme
	dpkg_in -i "$settings" "$icons"
	audited
	[[ -s $fs/$defaults && $(<"$fs/$folder") == 'teal, not navy' ]]
	# All purged, the system is as it was.
	dpkg_in -P tare-desktop-settings tare-theme adwaita-icon-theme
	audited
	diff -u <(printf '%s\n' "$before") <(cd "$fs" && find . ! -path './var/lib/dpkg*' | LC_ALL=C sort)
	pass "Tare Theme: the themes, folders made from Adwaita and gone with the package, and the default only while installed"
}

# units_in_a_root: whether a package built here switches its user units on in the tests' throwaway root. Ubuntu's
# debhelper, from 13.31, has a package do that only where dpkg works on the running system (an empty DPKG_ROOT), so
# there the tests cannot see what they ask of the units, and say so once. Debian's debhelper has no such condition, and
# the packages that go on the image are built with that one, also on such a computer (packages/debian-testing.sh).
# shortcut: those checks are not run on such a computer at all; run the two tests in the Debian testing folder too
# when the units' packaging is changed on one.
units_in_a_root() {
	! grep -qs DPKG_ROOT /usr/share/debhelper/autoscripts/postinst-systemd-user-enable && return 0
	[[ -e $test_dir/units-said ]] ||
		echo " This computer's debhelper keeps user units off in a throwaway root: what the tests ask of them is not run here." >&2
	: >"$test_dir/units-said"
	return 1
}

# systemd_stand_in DIR: deb-systemd-helper for PATH, in DIR: Debian's own, which makes the links of a service that is
# switched on, in the folder DPKG_ROOT alone. With no DPKG_ROOT, which would be this computer, it does nothing and
# fails. deb-systemd-invoke, which talks to the users' running systemd, is not there at all.
systemd_stand_in() {
	cat >"$1/deb-systemd-helper" <<EOF
#!/bin/sh
if [ -z "\$DPKG_ROOT" ]; then
	echo 'deb-systemd-helper: the tests run this in a throwaway folder only' >&2
	exit 64
fi
exec '$(type -P deb-systemd-helper)' "\$@"
EOF
	chmod +x "$1/deb-systemd-helper"
}

# The desktop's settings that are the same on every computer: where each file is, that programs which read /etc find
# it there, and what an update does to a file or a service the person took away.
test_packages_settings_files() {
	local root="$test_dir/packages-settings" fs tools settings link name dropped skel_files=() plain service=usr/lib/systemd/user/tare-gtk3-theme.service
	local wanted=etc/systemd/user/graphical-session.target.wants/tare-gtk3-theme.service
	local old_wanted=etc/systemd/user/graphical-session.target.wants/gtk3-theme-auto.service state=var/lib/systemd/deb-systemd-user-helper-enabled
	fs=$root/files tools=$root/tools
	mkdir -p "$root"
	build_packages
	settings=$test_dir/packages/tare-desktop-settings_0.1.0~test_all.deb
	dpkg-deb -x "$settings" "$fs"
	[[ $(dpkg-deb -f "$settings" Architecture) == all ]]
	[[ $(dpkg-deb -f "$settings" Depends) == 'dconf-cli, libglib2.0-bin, gnome-themes-extra' ]]
	# The dock, the top bar, the task switcher, the window tiling, the theme, Git Accounts and actionlint come with it, also to a computer that had it before them, and each of
	# them can be taken away again.
	[[ $(dpkg-deb -f "$settings" Recommends) == 'gnome-shell-extension-tare-dock, gnome-shell-extension-tare-topbar, gnome-shell-extension-tare-task-switcher, gnome-shell-extension-tare-tiling, tare-theme, tare-icons, tare-git-accounts, actionlint' ]]
	# True USB Write Progress's, which has no schema, in the folder that a new account's home is copied from.
	skel_files+=("$skel_extensions/$usb/"{LICENSE,extension.js,metadata.json})
	plain=(etc/default/grub.d/tare-boot.cfg etc/skel/.config/gtk-4.0/gtk.css "${skel_files[@]}"
		etc/systemd/coredump.conf.d/tare-coredump-off.conf)
	diff -u <(printf '%s\n' ./etc/apt/apt.conf.d/60tare-png-catalog-icons ./etc/dconf/db/tare.d/10-numlock \
		./etc/dconf/db/tare.d/20-power ./etc/dconf/db/tare.d/30-extensions ./etc/dconf/db/tare.d/40-look \
		./etc/default/grub.d/tare-boot.cfg ./etc/skel/.config/gtk-4.0/gtk.css "${skel_files[@]/#/./}" \
		./etc/systemd/coredump.conf.d/tare-coredump-off.conf ./etc/xdg/gnome-mimeapps.list "./$service" \
		./usr/libexec/tare/desktop-settings ./usr/libexec/tare/gtk3-theme-auto ./usr/libexec/tare/png-catalog-icons \
		./usr/share/doc/tare-desktop-settings/changelog.gz ./usr/share/doc/tare-desktop-settings/copyright \
		./usr/share/gdm/dconf/95-tare ./usr/share/lintian/overrides/tare-desktop-settings ./usr/share/tare/accent-rules.awk \
		./usr/share/tare/apt-png-catalog-icons.conf ./usr/share/tare/bashrc \
		./usr/share/tare/dconf/10-numlock ./usr/share/tare/dconf/20-power ./usr/share/tare/dconf/30-extensions \
		./usr/share/tare/dconf/40-look ./usr/share/tare/grub/grub-mkconfig_lib ./usr/share/tare/install.sh \
		./usr/share/tare/mimeapps.list ./usr/share/tare/starship.toml) <(package_files tare-desktop-settings)
	# Crash dumps are off: systemd-coredump, which the setup installs, keeps and reads nothing of a crash while this file
	# is there. It is a plain file of /etc, which stays deleted for who deletes it to have the dumps.
	diff -u <(printf '%s\n' '[Coredump]' 'Storage=none' 'ProcessSizeMax=0') \
		<(grep -v '^#' "$root/files/etc/systemd/coredump.conf.d/tare-coredump-off.conf")
	# Audio files open in Amberol, the music player the setup installs, also the two kinds that Firefox asks for too:
	# GNOME reads the list from /etc/xdg before its own, and after each user's.
	[[ $(readlink "$root/files/etc/xdg/gnome-mimeapps.list") == /usr/share/tare/mimeapps.list ]]
	diff -u <(printf '%s\n' '[Default Applications]' 'audio/flac=io.bassi.Amberol.desktop' 'audio/ogg=io.bassi.Amberol.desktop') \
		<(grep -v '^#' "$root/files/usr/share/tare/mimeapps.list")
	# Three plain files in /etc, and the extension's; every other entry there is a link into /usr/share/tare that resolves.
	diff -u <(printf '%s\n' "${plain[@]}") \
		<(cd "$fs" && find etc -type f | LC_ALL=C sort)
	diff -u <(printf '/%s\n' "${plain[@]}") \
		<(dpkg-deb --info "$settings" conffiles | grep -v '^remove-on-upgrade ' | LC_ALL=C sort)
	while IFS= read -r link; do
		[[ $(readlink "$fs/$link") == /usr/share/tare/* && -f $(in_fs "/$link") ]]
	done < <(cd "$fs" && find etc -type l)
	for name in 10-numlock 20-power 30-extensions 40-look; do
		[[ $(readlink "$fs/etc/dconf/db/tare.d/$name") == "/usr/share/tare/dconf/$name" ]]
	done
	[[ $(readlink "$fs/etc/apt/apt.conf.d/60tare-png-catalog-icons") == /usr/share/tare/apt-png-catalog-icons.conf ]]
	[[ -x $fs/usr/libexec/tare/png-catalog-icons && -x $fs/usr/libexec/tare/gtk3-theme-auto ]]
	# Nothing still points at the scripts' old places.
	if grep -rI '/usr/local/libexec/tare\|/usr/local/share/tare\|/etc/tare/' "$fs"; then return 1; fi
	grep -Fqx 'rules=/var/lib/tare' "$fs/usr/libexec/tare/gtk3-theme-auto"
	grep -Fq 'STARSHIP_CONFIG=/usr/share/tare/starship.toml' "$fs/usr/share/tare/bashrc"
	grep -Fqx 'ExecStart=/usr/libexec/tare/gtk3-theme-auto' "$fs/$service"
	# A service of every user's session, but for the login screen's, which is one of a system account.
	grep -Fqx 'ConditionUser=!@system' "$fs/$service"
	# apt reads its setting, which runs the package's program.
	mkdir "$root/apt"
	ln -s "$fs/usr/share/tare/apt-png-catalog-icons.conf" "$root/apt/60tare-png-catalog-icons"
	printf '%s\n' "Dir::Etc::parts \"$root/apt\";" 'Dir::Etc::main "/dev/null";' >"$root/apt.conf"
	APT_CONFIG=$root/apt.conf apt-config dump --format '%v%n' APT::Update::Post-Invoke-Success |
		grep_all -Fx 'if [ -x /usr/libexec/tare/png-catalog-icons ]; then /usr/libexec/tare/png-catalog-icons || true; fi'
	# GNOME's defaults, as dconf reads them, with none of those that depend on the computer.
	dconf compile "$root/db" "$fs/usr/share/tare/dconf"
	dconf compile "$root/gdm-db" "$fs/usr/share/gdm/dconf"
	if grep -r 'favorite-apps\|icon-theme\|cursor-theme' "$fs/usr/share/tare/dconf"; then return 1; fi
	# What they say. NumLock on, no suspend while plugged in and the yellow accent, for every user and at the login screen; the screen not
	# blank by itself; the dock, the top bar, the task switcher, the window tiling and True USB Write Progress
	# switched on; the top bar solid, in the colour of what is behind it; the window buttons, Super+D, Super+E and Super+R; the dark
	# style.
	[[ $(tail -n +2 "$fs/usr/share/tare/dconf/10-numlock") == $'[org/gnome/desktop/peripherals/keyboard]\nnumlock-state=true' ]]
	diff -u <(printf '%s\n' '# Your own setting wins.' '[org/gnome/desktop/session]' 'idle-delay=uint32 0' '' \
		'[org/gnome/settings-daemon/plugins/power]' "sleep-inactive-ac-type='nothing'") \
		<(tail -n +2 "$fs/usr/share/tare/dconf/20-power")
	diff -u <(printf '%s\n' '[org/gnome/desktop/peripherals/keyboard]' 'numlock-state=true' '' \
		'[org/gnome/settings-daemon/plugins/power]' "sleep-inactive-ac-type='nothing'" '' \
		'[org/gnome/desktop/interface]' "accent-color='yellow'") \
		<(tail -n +2 "$fs/usr/share/gdm/dconf/95-tare")
	diff -u <(printf '%s\n' '[org/gnome/shell]' "enabled-extensions=['tare-dock@tare-os', 'tare-topbar@tare-os', '$switcher', '$tiling', '$usb']" '' \
		'[org/gnome/shell/extensions/tare-topbar]' 'background-opacity=100' 'match-background=true') \
		<(tail -n +2 "$fs/usr/share/tare/dconf/30-extensions")
	diff -u - <(tail -n +2 "$fs/usr/share/tare/dconf/40-look") <<'EOF'
[org/gnome/desktop/wm/preferences]
button-layout='appmenu:minimize,maximize,close'

[org/gnome/desktop/wm/keybindings]
show-desktop=['<Super>d']

[org/gnome/settings-daemon/plugins/media-keys]
home=['<Super>e']
custom-keybindings=['/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/tare-terminal/']

[org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/tare-terminal]
name='Terminal'
command='xdg-terminal-exec'
binding='<Super>r'

[org/gnome/desktop/interface]
accent-color='yellow'
color-scheme='prefer-dark'
EOF
	# The last one is as its project's zip has it.
	unzip -p "$test_dir/sources/true-usb-progress"-*.zip metadata.json | cmp - "$fs/$skel_extensions/$usb/metadata.json"
	# The other four are the ones the packages have, each in the folder of its name.
	for name in dock topbar task-switcher tiling; do
		package_files "gnome-shell-extension-tare-$name" |
			grep_all -Fx "./usr/share/gnome-shell/extensions/tare-$name@tare-os/metadata.json"
	done
	cmp "$fs/usr/share/tare/install.sh" installers/install.sh

	# Installed, the service is on for every user.
	fs=$root/fs
	dpkg_tools "$tools"
	systemd_stand_in "$tools"
	mkdir -p "$fs/var/lib/dpkg"
	dpkg_in --force-depends -i "$settings"
	if grep -F 'not found' "$fs.err"; then return 1; fi
	# The rest is of the service as the package switches it on, which cannot be seen here.
	units_in_a_root || return 0
	[[ $(readlink "$fs/$wanted") == "/$service" ]]
	# A deleted tare-boot.cfg stays deleted through an update, and so does the file that keeps crash dumps off, a
	# gtk.css for new accounts that was changed stays as it is, without a question, which nobody is there to answer,
	# and the service stays off for who switched it off.
	rm "${fs:?}/etc/default/grub.d/tare-boot.cfg" "${fs:?}/etc/systemd/coredump.conf.d/tare-coredump-off.conf" "${fs:?}/${wanted:?}"
	echo '/* mine */' >"$fs/etc/skel/.config/gtk-4.0/gtk.css"
	dpkg_in --force-depends -i "$settings" </dev/null
	[[ ! -e $fs/etc/default/grub.d/tare-boot.cfg && ! -L $fs/$wanted ]]
	[[ ! -e $fs/etc/systemd/coredump.conf.d/tare-coredump-off.conf ]]
	[[ $(<"$fs/etc/skel/.config/gtk-4.0/gtk.css") == '/* mine */' ]]
	# Installed anew, all is back; removed, the plain files stay until the package is purged.
	dpkg_in -P tare-desktop-settings
	dpkg_in --force-depends -i "$settings"
	[[ -e $fs/etc/default/grub.d/tare-boot.cfg && -L $fs/$wanted ]]
	[[ -e $fs/etc/systemd/coredump.conf.d/tare-coredump-off.conf ]]
	cmp "$fs/etc/skel/.config/gtk-4.0/gtk.css" "$root/files/etc/skel/.config/gtk-4.0/gtk.css"
	dpkg_in -r tare-desktop-settings
	diff -u <(printf '%s\n' "${plain[@]}") \
		<(cd "$fs" && find etc -type f | LC_ALL=C sort)
	dpkg_in -P tare-desktop-settings
	[[ -z $(find "$fs" -name '*tare*' -o -name 'gtk*' -o -name '*tiling*') ]]
	dpkg_in --audit
	[[ ! -s $fs.log && ! -s $fs.err ]]
	# An update from a Tare before 0.4.0, whose package also had Coverflow Alt-Tab and Tiling Assistant for new accounts: all of both goes, and no
	# empty folder stays for a new account to get. The package of before is this one with those files.
	dpkg-deb -R "$settings" "$root/before"
	dropped=()
	while read -r _ name; do
		dropped+=("$name")
		install -D -m 644 /dev/null "$root/before$name"
		echo "a file of $name" >"$root/before$name"
	done < <(grep '^remove-on-upgrade ' "$root/before/DEBIAN/conffiles")
	for name in CoverflowAltTab@palatis.blogspot.com tiling-assistant@leleat-on-github; do
		printf '%s\n' "${dropped[@]}" | grep_all -Fx "/$skel_extensions/$name/metadata.json"
	done
	sed -i 's/^remove-on-upgrade //' "$root/before/DEBIAN/conffiles"
	sed -i 's/^Version: .*/Version: 0.0.9/' "$root/before/DEBIAN/control"
	dpkg-deb --root-owner-group -b "$root/before" "$root/before.deb" >/dev/null
	dpkg_in --force-depends -i "$root/before.deb"
	[[ -s $fs${dropped[0]} ]]
	dpkg_in --force-depends -i "$settings" </dev/null
	diff -u <(echo "$usb") <(ls "$fs/$skel_extensions")
	dpkg_in -P tare-desktop-settings
	# An update from the service's name of before, gtk3-theme-auto.service: its link and what the helper knows of it
	# go, and the service of the new name is on. Where the old one was switched off for every user, the new one is off.
	was_named() {
		mkdir -p "$fs/$state/graphical-session.target.wants" "$fs/${wanted%/*}"
		echo "/$old_wanted" >"$fs/$state/gtk3-theme-auto.service.dsh-also"
		: >"$fs/$state/graphical-session.target.wants/gtk3-theme-auto.service"
	}
	was_named
	ln -s /usr/lib/systemd/user/gtk3-theme-auto.service "$fs/$old_wanted"
	dpkg_in --force-depends -i "$settings"
	[[ $(readlink "$fs/$wanted") == "/$service" && ! -L $fs/$old_wanted ]]
	[[ -z $(find "$fs/etc" "$fs/var/lib/systemd" -name 'gtk3-theme-auto*') ]]
	dpkg_in -P tare-desktop-settings
	was_named
	dpkg_in --force-depends -i "$settings"
	[[ ! -L $fs/$wanted && -f $fs/usr/lib/systemd/user/tare-gtk3-theme.service ]]
	[[ -z $(find "$fs/etc" "$fs/var/lib/systemd" -name 'gtk3-theme-auto*') ]]
	dpkg_in -P tare-desktop-settings
	dpkg_in --audit
	[[ -z $(find "$fs" -name '*tare*' -o -name 'gtk*') && ! -s $fs.log && ! -s $fs.err ]]
	pass "The desktop's settings: each file in its place, links in /etc that resolve, and what was taken away left so"
}

# settings_stand_ins DIR ROOT: what desktop-settings runs of GNOME's, GTK's and GRUB's for PATH, in DIR, as the
# stand-ins of setup_system, which has made them in ROOT and which log each call there; and djxl, which turns any
# icon into "PNG". They need MOCK=ROOT, and bash.
settings_stand_ins() {
	local name
	for name in dconf gsettings gresource update-grub; do
		ln -s "$2/bin/mock" "$1/$name"
	done
	ln -s "$BASH" "$1/bash"
	# shellcheck disable=SC2016 # the stand-in's own $3
	printf '%s\n' '#!/bin/sh' 'echo PNG >"$3"' >"$1/djxl"
	chmod +x "$1/djxl"
}

# The desktop's settings that depend on the computer: what desktop-settings makes of what is installed there, on its
# own and as the package runs it, and that nothing of it is left once the package is removed.
test_packages_settings_script() {
	local root="$test_dir/packages-settings-script" fs bare empty tools nothing settings before name version
	local launcher=usr/local/share/applications/libreoffice-startcenter.desktop
	local icon=usr/local/share/icons/hicolor/scalable/apps/tare-libreoffice.svg dconf=etc/dconf/db/tare.d
	mkdir -p "$root"
	setup_system "$root"
	fs=$root/fs bare=$root/bare empty=$root/empty tools=$root/tools nothing=$root/nothing
	build_packages
	settings=$test_dir/packages/tare-desktop-settings_0.1.0~test_all.deb
	# PATH is one of these two folders and nothing of this computer's: with the stand-ins, and with no program of
	# GNOME's, GTK's or GRUB's at all.
	dpkg_tools "$tools"
	settings_stand_ins "$tools" "$root"
	dpkg_tools "$nothing"
	for name in dconf gsettings gresource update-grub djxl; do
		[[ -x $tools/$name && ! -e $nothing/$name ]]
	done
	# system DIR: a computer in DIR with the package's files, GRUB and LibreOffice. libreoffice NAME: its launcher.
	libreoffice() {
		printf '%s\n' '[Desktop Entry]' "Name=$1" 'Icon=libreoffice-startcenter' '[Desktop Action Writer]' 'Name=Writer' \
			'Icon=writer'
	}
	system() {
		mkdir -p "$1/usr/share/applications" "$1/usr/local/share" "$1/boot/grub"
		dpkg-deb -x "$settings" "$1"
		echo menu >"$1/boot/grub/grub.cfg"
		echo '# Debian' >"$1/etc/bash.bashrc"
		libreoffice LibreOffice >"$1/usr/share/applications/libreoffice-startcenter.desktop"
	}
	# run_in DIR ARGUMENT...: the script, at work in DIR. run: in $fs, which also has Tare's icons.
	run_in() {
		DPKG_ROOT=$1 MOCK=$root PATH=$tools sh packages/settings/desktop-settings "${@:2}"
	}
	run() { run_in "$fs" "$@"; }
	# everything: each file and folder of $fs, with what tells that it was written again.
	everything() {
		(cd "$fs" && find . -printf '%p %i %T@\n' | LC_ALL=C sort)
	}
	system "$fs"
	# setup_system's computer has the store's launcher. Here the store comes later, to take its place in the dock.
	rm "$fs/usr/share/applications/org.gnome.Software.desktop"
	tar -xzf "$test_dir/sources/tare-theme-$theme_stand_in.tar.gz" -C "$fs/usr/share/icons"
	mkdir -p "$fs/var/lib/swcatalog/icons/debian/64x64"
	printf '\xff\x0a one' >"$fs/var/lib/swcatalog/icons/debian/64x64/one.jxl"
	(cd "$fs" && find . | LC_ALL=C sort) >"$root/before"

	run 2>"$root/err"
	[[ ! -s $root/err ]]
	diff -u <(printf '%s\n' user-db:user system-db:tare) "$fs/etc/dconf/profile/user"
	diff -u <(printf '%s\n' '[org/gnome/shell]' \
		"favorite-apps=['firefox-esr.desktop', 'org.gnome.Nautilus.desktop', 'libreoffice-startcenter.desktop', 'org.gnome.Ptyxis.desktop']") \
		<(tail -n +2 "$fs/$dconf/45-dock")
	diff -u <(printf '%s\n' '[org/gnome/desktop/interface]' "icon-theme='Tare-yellow'" "cursor-theme='Tare'") \
		<(tail -n +2 "$fs/$dconf/46-icons")
	diff -u <(libreoffice LibreOffice | sed 's/^Icon=libreoffice-startcenter$/Icon=tare-libreoffice/') "$fs/$launcher"
	cmp "$fs/$icon" "$fs/usr/share/icons/Tare-yellow/scalable/apps/tare-libreoffice.svg"
	diff -u <(printf '%s\n' '# Debian' '' '# Tare: history and prompt for every user, whose own settings in ~/.bashrc win' \
		'if [ -r /usr/share/tare/bashrc ]; then . /usr/share/tare/bashrc; fi') "$fs/etc/bash.bashrc"
	[[ $(<"$fs/var/lib/swcatalog/icons/debian/64x64/one.jxl") == PNG ]]
	[[ $(stat -c %a "$fs/$dconf/45-dock" "$fs/$launcher" "$fs/$icon" "$fs/etc/dconf/profile/user" | sort -u) == 644 ]]
	grep -Fqx "dconf update $fs/etc/dconf/db" "$root/log"
	[[ $(grep -c '^update-grub' "$root/log") == 1 ]]
	# dconf reads the two files.
	mkdir "$root/defaults"
	cp "$fs/$dconf/45-dock" "$fs/$dconf/46-icons" "$root/defaults/"
	dconf compile "$root/db" "$root/defaults"
	# The rules of GTK 3's light and dark style, read from the GTK 3 that is installed: those that carry the theme's
	# blue, each with only what has it and a name where the blue was, a shade as that name mixed with black or white.
	# The comment, the animation and the rule with no blue are left out.
	grep -Fqx "gresource extract $fs/usr/lib/x86_64-linux-gnu/libgtk-3.so.0 /org/gtk/libgtk/theme/Adwaita/gtk-contained.css" "$root/log"
	diff -u - "$fs/var/lib/tare/gtk3-accent.css" <<-'CSS'
		@define-color tare_accent_k27 mix(@tare_accent, black, 0.27);
		@define-color tare_accent_w50 mix(@tare_accent, white, 0.50);
		button { border-color: @tare_accent; }
		check:checked, radio:checked { background-image: linear-gradient(@tare_accent_k27, alpha(@tare_accent, 0.5)); }
		entry:focus { box-shadow: inset 0 0 0 1px @tare_accent_w50, 0 1px rgba(0, 0, 0, 0.07); }
		@define-color theme_selected_bg_color @tare_accent;
	CSS
	diff -u - "$fs/var/lib/tare/gtk3-accent-dark.css" <<-'CSS'
		@define-color tare_accent_k85 mix(@tare_accent, black, 0.85);
		row:selected { background-color: @tare_accent; border-color: @tare_accent_k85; }
		@define-color theme_selected_bg_color @tare_accent;
	CSS

	# A second run writes nothing and runs update-grub no second time.
	before=$(everything)
	: >"$root/log"
	run
	[[ $(everything) == "$before" ]]
	if grep '^update-grub' "$root/log"; then return 1; fi
	# It runs again when the boot settings have changed, also when the person took them away, and once each time.
	echo '# more' >>"$fs/etc/default/grub.d/tare-boot.cfg"
	run
	run
	rm "${fs:?}/etc/default/grub.d/tare-boot.cfg"
	run
	run
	[[ $(grep -c '^update-grub' "$root/log") == 2 ]]
	# Firefox, once it is there, has the place of Firefox ESR.
	touch "$fs/usr/share/applications/firefox.desktop"
	run
	grep -Fqx "favorite-apps=['firefox.desktop', 'org.gnome.Nautilus.desktop', 'libreoffice-startcenter.desktop', 'org.gnome.Ptyxis.desktop']" "$fs/$dconf/45-dock"
	# Tare Store, once it is there, is the last app of the dock.
	touch "$fs/usr/share/applications/org.gnome.Software.desktop"
	run
	grep -Fqx "favorite-apps=['firefox.desktop', 'org.gnome.Nautilus.desktop', 'libreoffice-startcenter.desktop', 'org.gnome.Ptyxis.desktop', 'org.gnome.Software.desktop']" "$fs/$dconf/45-dock"

	# A part that fails: 0 for dpkg, 1 for install.sh, and its name for both. The other parts are still done.
	rm "${fs:?}/${launcher:?}" "${fs:?}/etc/dconf/profile/user"
	MOCK_DCONF_FAIL=1 MOCK_NO_ADWAITA=1 run 2>"$root/err"
	diff -u <(printf 'desktop-settings: not done: %s\n' accent dconf) "$root/err"
	[[ -e $fs/$launcher && -e $fs/etc/dconf/profile/user && -s $fs/var/lib/tare/gtk3-accent.css ]]
	rm "${fs:?}/${launcher:?}"
	if MOCK_DCONF_FAIL=1 run --strict 2>"$root/err"; then return 1; fi
	[[ $(<"$root/err") == 'desktop-settings: not done: dconf' && -e $fs/$launcher ]]
	run --strict
	if run --wrong 2>"$root/err"; then return 1; fi
	[[ $(<"$root/err") == 'desktop-settings: usage: desktop-settings [--strict|--remove]' ]]

	# Without Tare's icons: LibreOffice keeps its own launcher, and GNOME its own icons and pointer. The same once
	# they are taken away.
	system "$bare"
	run_in "$bare" --strict
	mv "$fs/usr/share/icons/Tare" "$root/pointer"
	run --strict
	for name in "$bare" "$fs"; do
		[[ ! -e $name/$launcher && ! -e $name/$icon && ! -e $name/$dconf/46-icons && -e $name/$dconf/45-dock ]]
	done
	mv "$root/pointer" "$fs/usr/share/icons/Tare"
	# A launcher somebody put there themselves stays as it is, with the icons and when all is removed.
	mkdir -p "$fs/${launcher%/*}"
	libreoffice mine >"$fs/$launcher"
	run --strict
	run --remove
	diff -u <(libreoffice mine) "$fs/$launcher"
	rm "${fs:?}/${launcher:?}"

	# A launcher of LibreOffice's that asks for no icon cannot be given Tare's: the part fails and leaves none, since a
	# copy without the icon would pass for somebody's own.
	libreoffice LibreOffice | sed '/^Icon=libreoffice-startcenter$/d' >"$fs/usr/share/applications/libreoffice-startcenter.desktop"
	run 2>"$root/err"
	[[ $(<"$root/err") == 'desktop-settings: not done: launcher' && ! -e $fs/$launcher && ! -e $fs/$icon ]]
	run --remove
	[[ ! -e $fs/$launcher ]]
	libreoffice LibreOffice >"$fs/usr/share/applications/libreoffice-startcenter.desktop"
	# Half a file, as a write that was cut short leaves it, is one that dconf does not read, and it is gone after the
	# next run and when all is removed.
	run
	for name in '' --remove; do
		echo '[org/gnome' | tee "$root/defaults/.45-dock.new" "$fs/$dconf/.45-dock.new" >"$fs/$dconf/.46-icons.new"
		run ${name:+"$name"}
		[[ ! -e $fs/$dconf/.45-dock.new && ! -e $fs/$dconf/.46-icons.new ]]
	done
	dconf compile "$root/db" "$root/defaults"
	# That is the name the script writes under, and a write that fails leaves none.
	mkdir "$root/broken"
	# shellcheck disable=SC2016 # the stand-in's own variables
	printf '%s\n' '#!/bin/sh' 'echo "$2" >>"$MOCK/moved"' 'exit 1' >"$root/broken/mv"
	chmod +x "$root/broken/mv"
	tools=$root/broken:$tools run 2>"$root/err"
	diff -u <(printf 'desktop-settings: not done: %s\n' dock accent theme launcher profile) "$root/err"
	diff -u <(printf '%s\n' "$fs/$dconf/.45-dock.new" "$fs/$dconf/.46-icons.new") <(grep -F "/$dconf/" "$root/moved")
	[[ -z $(find "$fs" -name '*.new') ]]
	run --remove

	# Removed: nothing of what it made is left, and the two files it added a line to are as they were. The profile was
	# not there before.
	run
	[[ -e $fs/$launcher && -e $fs/$icon && -e $fs/$dconf/46-icons ]]
	touch "$fs/etc/dconf/db/tare"
	run --remove 2>"$root/err"
	[[ ! -s $root/err && $(<"$fs/etc/bash.bashrc") == '# Debian' ]]
	diff -u <(grep -v '/tare-boot.cfg$' "$root/before") <(cd "$fs" && find . ! -name firefox.desktop ! -name org.gnome.Software.desktop | LC_ALL=C sort)
	run --remove
	# A profile with a line of its own keeps it, and gets no line glued to one that has no end.
	mkdir -p "$fs/etc/dconf/profile"
	printf '%s\n%s' user-db:user system-db:site >"$fs/etc/dconf/profile/user"
	run
	diff -u <(printf '%s\n' user-db:user system-db:site system-db:tare) "$fs/etc/dconf/profile/user"
	run --remove
	diff -u <(printf '%s\n' user-db:user system-db:site) "$fs/etc/dconf/profile/user"

	# A system with nothing of GNOME: no GTK 3, LibreOffice, dconf, gsettings or GRUB, not even their folders. No
	# part fails there, nor where the programs are but no app of the dock is.
	mkdir -p "$empty/etc"
	DPKG_ROOT=$empty PATH=$nothing sh packages/settings/desktop-settings --strict 2>"$root/err"
	[[ ! -s $root/err && ! -e $empty/$dconf/45-dock && ! -e $empty/usr && ! -e $empty/var ]]
	: >"$root/log"
	run_in "$empty" --strict
	# An empty list is none that dconf could read.
	[[ ! -e $empty/$dconf/45-dock ]]
	if grep '^update-grub' "$root/log"; then return 1; fi
	DPKG_ROOT=$empty PATH=$nothing sh packages/settings/desktop-settings --remove
	[[ -z $(find "$empty" -type f) ]]

	# Nothing of a home is touched.
	if grep 'passwd\|/home\|/etc/skel\|chown' packages/settings/desktop-settings; then return 1; fi

	# As a package, with another that has LibreOffice's launcher, in two versions, one that has GTK 3's library, and one
	# that stands for the packages it depends on: dpkg runs the triggers of a package only once those are there. As on
	# a computer, the folders that stay are also another package's.
	fs=$root/dpkg
	export MOCK=$root
	systemd_stand_in "$tools"
	mkdir -p "$fs/var/lib/dpkg" "$fs/var/lib/systemd" "$fs/etc/systemd/user" "$fs/usr/share/icons" \
		"$fs/usr/local/share" "$fs/boot/grub"
	echo menu >"$fs/boot/grub/grub.cfg"
	echo '# Debian' >"$fs/etc/bash.bashrc"
	tar -xzf "$test_dir/sources/tare-theme-$theme_stand_in.tar.gz" -C "$fs/usr/share/icons"
	mkdir -p "$root/depends/DEBIAN" "$root/depends/etc/systemd" "$root/depends/usr/share"
	printf '%s\n' 'Package: depends' 'Version: 1' 'Architecture: all' 'Maintainer: Nobody <nobody@tare.test>' \
		"Provides: $(dpkg-deb -f "$settings" Depends)" 'Description: stands in for what the settings depend on' \
		>"$root/depends/DEBIAN/control"
	dpkg-deb --root-owner-group -b "$root/depends" "$root/depends.deb" >/dev/null
	for version in 1 2; do
		mkdir -p "$root/office$version/DEBIAN" "$root/office$version/usr/share/applications"
		printf '%s\n' 'Package: office' "Version: $version" 'Architecture: all' 'Maintainer: Nobody <nobody@tare.test>' \
			'Description: stands in for LibreOffice' >"$root/office$version/DEBIAN/control"
		libreoffice "Office $version" >"$root/office$version/usr/share/applications/libreoffice-startcenter.desktop"
		dpkg-deb --root-owner-group -b "$root/office$version" "$root/office$version.deb" >/dev/null
	done
	mkdir -p "$root/gtk/DEBIAN" "$root/gtk/usr/lib/x86_64-linux-gnu"
	printf '%s\n' 'Package: gtk' 'Version: 1' 'Architecture: all' 'Maintainer: Nobody <nobody@tare.test>' \
		'Description: stands in for GTK 3' >"$root/gtk/DEBIAN/control"
	: >"$root/gtk/usr/lib/x86_64-linux-gnu/libgtk-3.so.0"
	dpkg-deb --root-owner-group -b "$root/gtk" "$root/gtk.deb" >/dev/null
	(cd "$fs" && find . ! -path './var/lib/dpkg*' | LC_ALL=C sort) >"$root/before"
	# audited: the last run of dpkg had nothing to say on stderr, and dpkg finds nothing half done.
	audited() {
		[[ ! -s $fs.err ]]
		dpkg_in --audit
		[[ ! -s $fs.log && ! -s $fs.err ]]
	}
	: >"$root/log"
	dpkg_in -i "$root/depends.deb"
	dpkg_in -i "$settings"
	audited
	[[ ! -e $fs/$launcher && -s $fs/$dconf/46-icons ]]
	[[ $(grep -c '^update-grub' "$root/log") == 1 ]]
	grep -Fqx system-db:tare "$fs/etc/dconf/profile/user"
	dpkg_in -i "$root/office1.deb"
	audited
	grep -Fqx 'Name=Office 1' "$fs/$launcher"
	grep -Fqx 'Icon=tare-libreoffice' "$fs/$launcher"
	grep -Fqx "favorite-apps=['libreoffice-startcenter.desktop']" "$fs/$dconf/45-dock"
	dpkg_in -i "$root/office2.deb"
	audited
	grep -Fqx 'Name=Office 2' "$fs/$launcher"
	dpkg_in -r office
	audited
	[[ ! -e $fs/$launcher && ! -e $fs/$icon && ! -e $fs/$dconf/45-dock && ! -e $fs/var/lib/tare/gtk3-accent.css ]]
	dpkg_in -i "$root/gtk.deb"
	audited
	[[ -s $fs/var/lib/tare/gtk3-accent.css && -s $fs/var/lib/tare/gtk3-accent-dark.css ]]
	dpkg_in -P gtk
	audited
	[[ ! -e $fs/var/lib/tare/gtk3-accent.css && ! -e $fs/var/lib/tare/gtk3-accent-dark.css ]]
	[[ $(grep -c '^update-grub' "$root/log") == 1 ]]
	# Removed, purged and installed again: nothing is left, and all is made anew. A part that fails does not fail
	# the package.
	dpkg_in -i "$root/office1.deb"
	dpkg_in -r tare-desktop-settings
	audited
	[[ ! -e $fs/$launcher && ! -e $fs/var/lib/tare && $(<"$fs/etc/bash.bashrc") == '# Debian' ]]
	dpkg_in -P tare-desktop-settings
	audited
	dpkg_in -P office
	audited
	diff -u "$root/before" <(cd "$fs" && find . ! -path './var/lib/dpkg*' | LC_ALL=C sort)
	dpkg_in -i "$root/office1.deb"
	MOCK_DCONF_FAIL=1 dpkg_in -i "$settings"
	[[ $(<"$fs.err") == 'desktop-settings: not done: dconf' ]]
	[[ -e $fs/$launcher && -e $fs/$icon && -e $fs/$dconf/45-dock ]]
	# A removal that is called off makes them again.
	for name in 'prerm remove' 'postinst abort-remove'; do
		# shellcheck disable=SC2086 # a script and its argument
		DPKG_MAINTSCRIPT_PACKAGE=tare-desktop-settings DPKG_ROOT=$fs PATH=$tools sh "$fs/var/lib/dpkg/info/tare-desktop-settings."$name
		[[ $name != prerm* || ! -e $fs/$launcher ]]
	done
	[[ -e $fs/$launcher && -e $fs/$dconf/45-dock ]]
	dpkg_in --audit
	[[ ! -s $fs.log && ! -s $fs.err ]]
	pass "The desktop's settings: what is made of what is installed, kept up to date by dpkg, and gone with the package"
}

# The settings a shell reads, and those of GRUB, as the package has them: what Bash and grub-mkconfig make of them.
test_packages_settings_shell() {
	local root="$test_dir/packages-settings-shell" output
	# In a shell you type in: the history, with history -a once however often the file is read, and Starship with
	# Tare's settings, or with your own where you have some. Starship is a stand-in that marks that it started.
	mkdir -p "$root/user/.config" "$root/tools"
	printf '#!/bin/sh\necho starship_started=1\n' >"$root/tools/starship"
	chmod +x "$root/tools/starship"
	shell_settings() {
		# shellcheck disable=SC2016
		env -i HOME="$root/user" PATH="$root/tools:/usr/bin:/bin" FILE="$PWD/packages/settings/bashrc" bash --norc "$1" '
			. "$FILE"
			. "$FILE"
			printf "%s|%s|%s\n" "$PROMPT_COMMAND" "${STARSHIP_CONFIG-}" "${starship_started-}"' 2>/dev/null
	}
	# shell_alias: what neofetch is an alias of. Only the test's own tools are in its PATH, as the computer may have both.
	shell_alias() {
		# shellcheck disable=SC2016
		env -i HOME="$root/user" PATH="$root/tools" FILE="$PWD/packages/settings/bashrc" "$BASH" --norc -ic '
			. "$FILE"
			alias neofetch' 2>/dev/null || true
	}
	[[ $(shell_settings -ic) == 'history -a|/usr/share/tare/starship.toml|1' ]]
	: >"$root/user/.config/starship.toml"
	[[ $(shell_settings -ic) == 'history -a||1' ]]
	# neofetch is fastfetch where only that is installed, and stays itself where it is there.
	[[ $(shell_alias) == '' ]]
	ln -s starship "$root/tools/fastfetch"
	[[ $(shell_alias) == "alias neofetch='fastfetch'" ]]
	ln -s starship "$root/tools/neofetch"
	[[ $(shell_alias) == '' ]]
	# A script's shell gets none of it.
	[[ $(shell_settings -c) == '||' ]]
	unset -f shell_settings shell_alias
	# Read by /bin/sh, as grub-mkconfig reads it: each kernel option once, and no picture behind GRUB unless you
	# chose one yourself.
	# shellcheck disable=SC2016
	output=$(GRUB_CMDLINE_LINUX_DEFAULT='quiet nomodeset' sh -c '. "$1"
		echo "$GRUB_TIMEOUT:$GRUB_TIMEOUT_STYLE:${GRUB_BACKGROUND+set}:$GRUB_BACKGROUND:$GRUB_CMDLINE_LINUX_DEFAULT"' -- \
		packages/settings/tare-boot.cfg)
	[[ $output == '1:hidden:set::quiet nomodeset splash loglevel=3' ]]
	# shellcheck disable=SC2016
	[[ $(GRUB_BACKGROUND=/boot/mine.png sh -c '. "$1"; echo "$GRUB_BACKGROUND"' -- \
		packages/settings/tare-boot.cfg) == /boot/mine.png ]]
	# GRUB's lines about the kernel and the ramdisk: grub-mkconfig gives its scripts Tare's folder for GRUB's own, and
	# only where the package's file is there, which a removed package leaves this setting without. A script that turned
	# quiet_boot off before it reads the library, as Debian's 10_linux does, then has it on, with GRUB's library and
	# folder as they were. The folders are the test's, GRUB's with a stand-in for its library.
	mkdir -p "$root/tare" "$root/grub"
	echo 'grub_library=read' >"$root/grub/grub-mkconfig_lib"
	sed "s|/usr/share/tare/grub|$root/tare|g" packages/settings/tare-boot.cfg >"$root/tare-boot.cfg"
	grub_script() {
		# shellcheck disable=SC2016
		pkgdatadir=$root/grub sh -ec '. "$1"
			exec sh -ec "quiet_boot=0
				. \"\$pkgdatadir/grub-mkconfig_lib\"
				echo \"\$quiet_boot:\$grub_library:\$pkgdatadir\""' -- "$root/tare-boot.cfg"
	}
	[[ $(grub_script) == "0:read:$root/grub" ]]
	sed "s|/usr/share/grub|$root/grub|g" packages/settings/grub/grub-mkconfig_lib >"$root/tare/grub-mkconfig_lib"
	[[ $(grub_script) == "1:read:$root/grub" ]]
	unset -f grub_script
	pass "The desktop's settings: history and prompt in a shell you type in, and GRUB's boot options"
}

# GTK 3 apps in GNOME's style and accent colour, and Tare's icons on the accent: the service's program, as a login
# starts it. gsettings is the stand-in of setup_system, and two files stand in for the accent rules, which
# desktop-settings makes (test_packages_settings_script).
test_packages_settings_theme() {
	local root="$test_dir/packages-settings-theme" theme output accent
	setup_system "$root"
	stand_in_sources
	accent=$root/fs/var/lib/tare
	mkdir -p "$accent" "$root/fs/usr/share/icons"
	echo '/* the light rules */' >"$accent/gtk3-accent.css"
	echo '/* the dark rules */' >"$accent/gtk3-accent-dark.css"
	# Tare's icons, a theme for each accent, as the setup puts them there.
	tar -xzf "$test_dir/sources/tare-theme-$theme_stand_in.tar.gz" -C "$root/fs/usr/share/icons"
	# With GNOME's own blue it writes nothing. With another accent it writes the colour beside your gtk.css for
	# GTK 3, which gets one line in front of what it has; the rules are the dark ones in dark style. Back on blue, the
	# colour goes and the line stays. A change of the accent or the style is taken, and one of another setting is not.
	grep -Fqx 'rules=/var/lib/tare' packages/settings/gtk3-theme-auto
	sed "s#/var/lib/tare#$accent#; s# /usr/local/share/icons# $root/fs/usr/local/share/icons#; s# /usr/share/icons# $root/fs/usr/share/icons#" \
		packages/settings/gtk3-theme-auto >"$root/theme-auto"
	theme=(env -u XDG_CONFIG_HOME MOCK="$root" PATH="$root/bin:$PATH" HOME="$root/user" sh "$root/theme-auto")
	"${theme[@]}"
	[[ ! -e $root/user ]]
	mkdir -p "$root/user/.config/gtk-3.0"
	echo '/* mine */' >"$root/user/.config/gtk-3.0/gtk.css"
	MOCK_ACCENT=orange "${theme[@]}"
	MOCK_ACCENT=orange "${theme[@]}"
	diff -u <(printf '%s\n' '@import url("tare-accent.css");' '/* mine */') "$root/user/.config/gtk-3.0/gtk.css"
	[[ $(tail -n +2 "$root/user/.config/gtk-3.0/tare-accent.css") == "@import url(\"$accent/gtk3-accent.css\");"$'\n''@define-color tare_accent #ed5b00;' ]]
	: >"$root/log"
	MOCK_ACCENT=purple MOCK_STYLE=prefer-dark "${theme[@]}"
	[[ $(tail -n +2 "$root/user/.config/gtk-3.0/tare-accent.css") == "@import url(\"$accent/gtk3-accent-dark.css\");"$'\n''@define-color tare_accent #9141ac;' ]]
	grep -Fqx 'gsettings set org.gnome.desktop.interface gtk-theme Adwaita-dark' "$root/log"
	[[ $(grep -c '^gsettings get org.gnome.desktop.interface accent-color$' "$root/log") == 1 ]]
	: >"$root/log"
	MOCK_ACCENT=purple MOCK_CHANGES="accent-color: 'blue'" "${theme[@]}"
	# A change is taken from the monitor's own line: each setting is asked for once, at the start.
	[[ $(grep -c '^gsettings get ' "$root/log") == 4 && $(grep -c '^gsettings get .* accent-color$' "$root/log") == 1 ]]
	[[ $(wc -l <"$root/user/.config/gtk-3.0/tare-accent.css") == 1 ]]
	diff -u <(printf '%s\n' '@import url("tare-accent.css");' '/* mine */') "$root/user/.config/gtk-3.0/gtk.css"
	# Another GTK 3 theme is the user's own choice: it is not changed, in either style, and Tare's rules, which are
	# Adwaita's, are not laid over it. That is so from the moment it is chosen, and with Adwaita the colour is back.
	: >"$root/log"
	MOCK_ACCENT=orange "${theme[@]}"
	MOCK_GTK=Arc MOCK_ACCENT=orange "${theme[@]}"
	[[ $(wc -l <"$root/user/.config/gtk-3.0/tare-accent.css") == 1 ]]
	MOCK_GTK=Arc MOCK_STYLE=prefer-dark MOCK_ACCENT=orange "${theme[@]}"
	[[ $(wc -l <"$root/user/.config/gtk-3.0/tare-accent.css") == 1 ]]
	if grep -q '^gsettings set .* gtk-theme ' "$root/log"; then return 1; fi
	MOCK_GTK=Adwaita-dark MOCK_ACCENT=orange "${theme[@]}"
	grep -Fqx 'gsettings set org.gnome.desktop.interface gtk-theme Adwaita' "$root/log"
	grep -Fqx '@define-color tare_accent #ed5b00;' "$root/user/.config/gtk-3.0/tare-accent.css"
	: >"$root/log"
	MOCK_ACCENT=orange MOCK_CHANGES="gtk-theme: 'Arc'" "${theme[@]}"
	[[ $(grep -c '^gsettings get org.gnome.desktop.interface gtk-theme$' "$root/log") == 1 ]]
	[[ $(wc -l <"$root/user/.config/gtk-3.0/tare-accent.css") == 1 ]]
	# A change of the style is taken the same way, and the theme the service sets itself is not set a second time.
	: >"$root/log"
	MOCK_ACCENT=orange MOCK_CHANGES="color-scheme: 'prefer-dark'" "${theme[@]}"
	grep -Fqx "@import url(\"$accent/gtk3-accent-dark.css\");" "$root/user/.config/gtk-3.0/tare-accent.css"
	[[ $(grep -c '^gsettings set .* gtk-theme ' "$root/log") == 1 && $(grep -c '^gsettings get ' "$root/log") == 4 ]]
	# And nothing is written for a user who never had the colour.
	mv "$root/user" "$root/user.before"
	MOCK_GTK=Arc MOCK_ACCENT=orange "${theme[@]}"
	[[ ! -e $root/user ]]
	mv "$root/user.before" "$root/user"
	# Tare's icons follow the accent, at the start and at a change, from the system's folders or the user's own. Of
	# the themes that are there, one for each accent, three are taken away, and two of them put elsewhere.
	rm -r "$root/fs/usr/share/icons/Tare-"{blue,teal,green}
	mkdir -p "$root/fs/usr/local/share/icons/Tare-blue" "$root/user/.local/share/icons/Tare-teal"
	touch "$root/fs/usr/local/share/icons/Tare-blue/index.theme" "$root/user/.local/share/icons/Tare-teal/index.theme"
	for output in blue red teal; do
		: >"$root/log"
		MOCK_ICONS=Tare-yellow MOCK_ACCENT=$output "${theme[@]}"
		[[ $(grep '^gsettings set .* icon-theme ' "$root/log") == "gsettings set org.gnome.desktop.interface icon-theme Tare-$output" ]]
	done
	: >"$root/log"
	MOCK_ICONS=Tare-yellow MOCK_ACCENT=red MOCK_CHANGES="accent-color: 'blue'" "${theme[@]}"
	diff -u <(printf 'gsettings set org.gnome.desktop.interface icon-theme Tare-%s\n' red blue) \
		<(grep '^gsettings set .* icon-theme ' "$root/log")
	[[ $(grep -c '^gsettings get ' "$root/log") == 4 ]]
	# Nothing is set where the icons are right already, where they are the user's own choice (Adwaita, or a theme
	# with a name like Tare's), or where the accent has no theme of Tare's here.
	: >"$root/log"
	MOCK_ICONS=Tare-teal MOCK_ACCENT=teal "${theme[@]}"
	MOCK_ICONS=Adwaita MOCK_ACCENT=teal "${theme[@]}"
	MOCK_ICONS=Papirus MOCK_ACCENT=teal "${theme[@]}"
	MOCK_ICONS=Tare-draft MOCK_ACCENT=teal "${theme[@]}"
	MOCK_ICONS=Tare-yellow MOCK_ACCENT=green "${theme[@]}"
	[[ $(grep -c '^gsettings get org.gnome.desktop.interface icon-theme$' "$root/log") == 5 ]]
	if grep -q '^gsettings set .* icon-theme ' "$root/log"; then return 1; fi
	# Where there are no rules, since GTK 3's Adwaita could not be read, GTK 3 apps keep their blue: nothing is written.
	rm -r "$accent" "$root/user"
	MOCK_ACCENT=orange "${theme[@]}"
	[[ ! -e $root/user ]]
	pass "The desktop's settings: GTK 3 apps in GNOME's style and accent colour, and Tare's icons in the accent"
}

# The program that apt runs after an update, and desktop-settings when the package is set up: the app catalogue's
# JPEG XL icons become PNG, under the same names.
test_packages_settings_catalog() {
	local root="$test_dir/packages-settings-catalog" icons
	icons=$root/fs/var/lib/swcatalog/icons/debian/64x64
	mkdir -p "$root/bin" "$icons" "$root/fs/var/lib/swcatalog/icons/other/64x64"
	printf '\xff\x0a one' >"$icons/one.jxl"
	printf '\xff\x0a bad' >"$icons/two.jxl"
	echo 'a PNG already' >"$root/fs/var/lib/swcatalog/icons/other/64x64/three.jxl"
	# djxl as a stand-in that cannot read one of them.
	# shellcheck disable=SC2016
	printf '%s\n' '#!/bin/sh' 'echo run >>"$MOCK/djxl"' 'if grep -aq bad "$2"; then exit 1; fi' 'echo PNG >"$3"' >"$root/bin/djxl"
	chmod +x "$root/bin/djxl"
	MOCK="$root" DPKG_ROOT="$root/fs" PATH="$root/bin:$PATH" sh packages/settings/png-catalog-icons
	[[ $(<"$icons/one.jxl") == PNG && $(<"$root/fs/var/lib/swcatalog/icons/other/64x64/three.jxl") == 'a PNG already' ]]
	[[ $(tail -c 3 "$icons/two.jxl") == bad && $(ls "$icons") == $'one.jxl\ntwo.jxl' && $(wc -l <"$root/djxl") == 2 ]]
	# A folder that is converted already is left alone.
	MOCK="$root" DPKG_ROOT="$root/fs" PATH="$root/bin:$PATH" sh packages/settings/png-catalog-icons
	[[ $(wc -l <"$root/djxl") == 2 ]]
	pass "The desktop's settings: the app catalogue's icons as PNG"
}

# Tare Store as a package: built by packages/store.sh from the source archive of its release, with the packaging that
# is in the archive, under the store's version and then Tare's, with the epoch of the archive's changelog; and what
# stops the build, each with a line that says why: an archive that is not the pinned one, or not the pinned version,
# a packaging that makes another package, and a build that needs a package which is not installed. The archive is a
# stand-in with nothing to compile.
test_packages_store() {
	local root="$test_dir/packages-store" architecture deb sources file line version="1:$store_stand_in+tare0.1.0~test"
	architecture=$(dpkg --print-architecture)
	mkdir -p "$root/bin" "$root/web"
	build_packages
	# One package, for the architecture that built it, and no package of debugging symbols beside it.
	deb=$test_dir/packages/tare-store_$store_stand_in+tare0.1.0~test_$architecture.deb
	[[ $(find "$test_dir/packages" -name '*store*') == "$deb" ]]
	[[ $(dpkg-deb -f "$deb" Package Version Architecture | xargs) == "Package: tare-store Version: $version Architecture: $architecture" ]]
	# What it provides has that version, epoch and all, and it depends on what the packaging said.
	[[ $(dpkg-deb -f "$deb" Provides) == "gnome-software (= $version)" ]]
	[[ $(dpkg-deb -f "$deb" Depends) == 'packagekit, flatpak (>= 1.16), fwupd | fwupdmgr' ]]
	diff -u <(printf '%s\n' ./usr/bin/gnome-software ./usr/share/doc/tare-store/changelog.gz) <(package_files tare-store)
	# Its changelog is the build's own: this version, for Tare's suite, at the date of the build.
	line=$(dpkg-deb --fsys-tarfile "$deb" | tar -xO ./usr/share/doc/tare-store/changelog.gz | gzip -dc | sed -n 1p)
	[[ $line == "tare-store ($version) tare; urgency=medium" ]]
	# make packages builds it after the others, from the same folder of archives.
	make -n packages DEBIAN_FOLDER= | grep_all -Fx "TARE_SOURCES=dist/cache/sources packages/store.sh '0~dev' dist/packages"
	# The real file pins a release of the store.
	grep -Eqx 'store_version=[0-9]+(\.[0-9]+)*' packages/sources.conf
	grep -Eqx 'store_sha256=[0-9a-f]{64}' packages/sources.conf

	# run ARGUMENT...: the script for a tree and a folder of archives of this test's.
	packages_tree "$root/tree"
	sources=$root/sources
	file=$sources/tare-store-$store_stand_in.tar.xz
	run() {
		MOCK=$root PATH=$root/bin:$PATH TARE_SOURCES=$sources TARE_PACKAGES_DIR=$root/tree packages/store.sh "$@"
	}
	# stops MESSAGE: a build stops with that line alone, and writes no package.
	stops() {
		if run 0.1.1 "$root/bad" >"$root/out" 2>"$root/err"; then return 1; fi
		diff -u <(echo "store: $1") "$root/err"
		[[ ! -e $root/bad ]]
	}
	# archive: the folder of archives again, with a new archive of the store, made as the variables say and pinned as
	# it is.
	archive() {
		[[ ! -d $sources ]] || rm -r "$sources"
		cp -R "$test_dir/sources" "$sources"
		store_archive "$file.new" "$store_stand_in"
		mv "$file.new" "$file"
		pins "$sources" >"$root/tree/sources.conf"
	}
	# An archive that is there with another checksum than the pinned one is not used, and stays as it is.
	archive
	echo 'another archive' >"$file"
	stops "$file does not have the SHA-256 checksum that packages/sources.conf pins for tare-store: it is not used."
	[[ $(<"$file") == 'another archive' ]]
	# An archive that is not there is downloaded from the store's release, and kept only with the pinned checksum.
	# curl is a stand-in, which has what $root/web has.
	cat >"$root/bin/curl" <<'EOF'
#!/bin/sh
for address; do :; done
echo "$address" >>"$MOCK/asked"
while [ "$1" != -o ]; do shift; done
cp "$MOCK/web/${address##*/}" "$2" 2>/dev/null
EOF
	chmod +x "$root/bin/curl"
	archive
	mv "$file" "$root/web/"
	run 0.1.1 "$root/downloaded" >"$root/said"
	# Each step is said as it starts, and the package once it is written.
	diff -u <(printf 'store: %s\n' "Downloading $(<"$root/asked")..." "Building Tare Store $store_stand_in..." \
		"Made $(echo "$root/downloaded"/tare-store_*.deb)") "$root/said"
	diff -u <(echo "https://github.com/tare-OS/tare-store/releases/download/v$store_stand_in/tare-store-$store_stand_in.tar.xz") \
		"$root/asked"
	cmp -s "$file" "$root/web/tare-store-$store_stand_in.tar.xz"
	[[ $(dpkg-deb -f "$root/downloaded/tare-store_$store_stand_in+tare0.1.1_$architecture.deb" Version) == "1:$store_stand_in+tare0.1.1" ]]
	rm "$file"
	echo 'another archive' >"$root/web/tare-store-$store_stand_in.tar.xz"
	stops "https://github.com/tare-OS/tare-store/releases/download/v$store_stand_in/tare-store-$store_stand_in.tar.xz does not have the SHA-256 checksum that packages/sources.conf pins for tare-store."
	[[ ! -e $file && ! -e $file.part ]]
	# The pinned archive has to be the store, in the pinned version, with a packaging that makes tare-store alone.
	STORE_FOLDER=another-name archive
	stops "$file is not a release of Tare Store: it does not have the one folder tare-store-$store_stand_in."
	STORE_MESON=9.9.9 archive
	stops "$file is not version $store_stand_in of Tare Store: its meson.build says another."
	STORE_PACKAGE=gnome-software archive
	stops "Tare Store $store_stand_in does not make the one package tare-store: its packaging makes gnome-software."
	# What the build needs is the packaging's to say: a package of it that is not installed is named, also at a
	# terminal, where dpkg colours what it says.
	STORE_NEEDS=tare-no-such-package archive
	DPKG_COLORS=always stops "The build of Tare Store needs these packages of Debian testing, which are not installed: tare-no-such-package. make setup installs them."
	# Without a pin there is nothing to build, and a version that is none is refused as packages/build.sh refuses it.
	archive
	grep -v '^store_' "$test_dir/sources.conf" >"$root/tree/sources.conf"
	stops 'packages/sources.conf does not pin tare-store.'
	archive
	if run v0.1.1 "$root/bad" 2>"$root/err"; then return 1; fi
	diff -u <(echo "store: Not a version for a package: 'v0.1.1'.") "$root/err"

	# unpack leaves the source as a build takes it, for apt to read what the build needs, and builds nothing. It
	# makes the folder itself, and takes no folder that is there.
	run unpack "$root/unpacked/store"
	[[ -s $root/unpacked/store/meson.build && -x $root/unpacked/store/debian/rules && ! -e $root/unpacked/store/build-aux/debian ]]
	grep -Fqx 'Build-Depends: debhelper-compat (= 13)' "$root/unpacked/store/debian/control"
	grep -Fq "tare-store (1:$store_stand_in-1) unstable" "$root/unpacked/store/debian/changelog"
	if run unpack "$root/unpacked/store" 2>"$root/err"; then return 1; fi
	diff -u <(echo "store: $root/unpacked/store is there already: unpack makes the folder itself.") "$root/err"
	# The workflow that compiles the store installs what apt reads there, and the three that need the package call it.
	grep -Fq "packages/store.sh unpack \"\$RUNNER_TEMP/store\"" .github/workflows/store.yml
	grep -Fq "apt-get build-dep -y -q --no-install-recommends \"\$RUNNER_TEMP/store\"" .github/workflows/store.yml
	for file in check image release; do
		grep -Fqx '    uses: ./.github/workflows/store.yml' ".github/workflows/$file.yml"
	done
	pass "Tare Store: one package from its release's source, with its version and Tare's, and bad archives refused"
}

# Git Accounts as a package: built by packages/git-accounts.sh, which is packages/store.sh for another project, from the
# source archive of its release, under its version and then Tare's, with no epoch, since its changelog has none. What
# stops such a build is checked with the store's. The archive is a stand-in with nothing to compile.
test_packages_git_accounts() {
	local root="$test_dir/packages-git-accounts" architecture deb line version="$accounts_stand_in+tare0.1.0~test"
	architecture=$(dpkg --print-architecture)
	mkdir -p "$root"
	build_packages
	deb=$test_dir/packages/tare-git-accounts_${version}_$architecture.deb
	[[ $(dpkg-deb -f "$deb" Package Version Architecture | xargs) == "Package: tare-git-accounts Version: $version Architecture: $architecture" ]]
	[[ $(dpkg-deb -f "$deb" Depends) == 'gh, git' ]]
	line=$(dpkg-deb --fsys-tarfile "$deb" | tar -xO ./usr/share/doc/tare-git-accounts/changelog.gz | gzip -dc | sed -n 1p)
	[[ $line == "tare-git-accounts ($version) tare; urgency=medium" ]]
	# make packages builds it from the same folder of archives, and the real file pins a release of it.
	# Read to its end: make fails where grep -q leaves before its last line.
	make -n packages DEBIAN_FOLDER= | grep_all -Fx "TARE_SOURCES=dist/cache/sources packages/git-accounts.sh '0~dev' dist/packages"
	grep -Eqx 'git_accounts_version=[0-9]+(\.[0-9]+)*' packages/sources.conf
	grep -Eqx 'git_accounts_sha256=[0-9a-f]{64}' packages/sources.conf
	# It says what stops it under its own name, here a file without its pin, and the store's script builds no third project.
	packages_tree "$root/tree"
	grep -v '^git_accounts_' "$test_dir/sources.conf" >"$root/tree/sources.conf"
	if TARE_PACKAGES_DIR=$root/tree packages/git-accounts.sh 0.1.1 "$root/bad" 2>"$root/err"; then return 1; fi
	diff -u <(echo 'git-accounts: packages/sources.conf does not pin tare-git-accounts.') "$root/err"
	if TARE_PROJECT=another TARE_PACKAGES_DIR=$root/tree packages/store.sh 0.1.1 "$root/bad" 2>"$root/err"; then return 1; fi
	diff -u <(echo "store: TARE_PROJECT names no project that this builds: 'another'.") "$root/err"
	[[ ! -e $root/bad ]]
	# The workflow that compiles the store compiles this one too, with what apt reads in its packaging.
	for line in "packages/git-accounts.sh unpack \"\$RUNNER_TEMP/git-accounts\"" \
		"apt-get build-dep -y -q --no-install-recommends \"\$RUNNER_TEMP/git-accounts\"" \
		"packages/git-accounts.sh \"\$VERSION\" dist/packages"; do
		grep -Fq "$line" .github/workflows/store.yml
	done
	pass "Git Accounts: one package from its release's source, built as the store's is, with its version and Tare's"
}

# actionlint as a package: the program as its release has it, its manual page and its licence, in a version below any that
# Debian would give the same release, and a build that stops at an archive without one of the three.
test_packages_actionlint() {
	local root="$test_dir/packages-actionlint" deb file version="$actionlint_stand_in~tare0.1.0~test"
	mkdir -p "$root"
	build_packages
	deb=$test_dir/packages/actionlint_${version}_amd64.deb
	[[ $(dpkg-deb -f "$deb" Package Version Architecture | xargs) == "Package: actionlint Version: $version Architecture: amd64" ]]
	# It is one program that needs no library, and has ShellCheck look at the scripts in the workflows.
	[[ -z $(dpkg-deb -f "$deb" Depends) && $(dpkg-deb -f "$deb" Recommends) == shellcheck ]]
	dpkg --compare-versions "$version" lt "$actionlint_stand_in-1"
	dpkg --compare-versions "$version" lt "$actionlint_stand_in~tare0.1.0"
	diff -u <(printf '%s\n' ./usr/bin/actionlint ./usr/share/doc/actionlint/LICENSE.txt ./usr/share/doc/actionlint/changelog.gz \
		./usr/share/doc/actionlint/copyright ./usr/share/lintian/overrides/actionlint ./usr/share/man/man1/actionlint.1.gz) \
		<(package_files actionlint)
	dpkg-deb -x "$deb" "$root/fs"
	[[ $("$root/fs/usr/bin/actionlint") == 'the linter' && $(stat -c %a "$root/fs/usr/bin/actionlint") == 755 ]]
	cp -R "$test_dir/sources" "$root/sources"
	packages_tree "$root/tree"
	for file in actionlint man/actionlint.1 LICENSE.txt; do
		NO_FILE=$file actionlint_archive "$root/sources/actionlint-$actionlint_stand_in.tar.gz"
		pins "$root/sources" >"$root/tree/sources.conf"
		if TARE_SOURCES=$root/sources TARE_PACKAGES_DIR=$root/tree packages/build.sh 0.1.1 "$root/out" >"$root/err" 2>&1; then return 1; fi
		diff -u <(echo "build: $root/sources/actionlint-$actionlint_stand_in.tar.gz has no $file.") <(tail -n 1 "$root/err")
		[[ ! -e $root/out ]]
	done
	pass 'actionlint: the program as its release has it, below any version of Debian, and an archive without it refused'
}

# nvidia_stand_ins TOOLS: mokutil and dkms in TOOLS, and in $fs debconf's library as far as the package uses it. All
# write what they are asked to TOOLS.state/log. There too: secure-boot has what mokutil says of Secure Boot, and no
# such file stands for a computer without UEFI; key has whether the firmware knows DKMS's key, "not enrolled",
# "already in the enrollment request" or "already enrolled"; frontend is "noninteractive" where debconf shows no
# question; fail names what goes wrong. dkms makes the key's file, under DPKG_ROOT as the package's scripts read it.
nvidia_stand_ins() {
	mkdir -p "$1.state" "$fs/usr/share/debconf"
	cat >"$1/mokutil" <<'EOF'
#!/bin/sh
state=${0%/*}.state
case $1 in
--sb-state)
	echo "mokutil $*" >>"$state/log"
	if [ ! -e "$state/secure-boot" ]; then
		echo 'EFI variables are not supported on this system' >&2
		exit 1
	fi
	cat "$state/secure-boot"
	;;
--test-key)
	echo "mokutil $*" >>"$state/log"
	[ -e "$2" ] || {
		echo "Failed to open $2" >&2
		exit 255
	}
	echo "$2 is $(cat "$state/key")"
	;;
--import)
	read -r first
	read -r second
	echo "mokutil $*: $first $second" >>"$state/log"
	if [ "$(cat "$state/fail")" = import ] || [ "$first" != "$second" ]; then
		echo 'Failed to enroll new keys' >&2
		exit 1
	fi
	echo 'already in the enrollment request' >"$state/key"
	;;
--timeout)
	echo "mokutil $*" >>"$state/log"
	[ "$(cat "$state/fail")" != timeout ]
	;;
*)
	echo "mokutil: not a call the tests know: $*" >&2
	exit 64
	;;
esac
EOF
	cat >"$1/dkms" <<'EOF'
#!/bin/sh
state=${0%/*}.state
echo "dkms $*" >>"$state/log"
[ "$*" = generate_mok ] && [ "$(cat "$state/fail")" != dkms ] || exit 1
mkdir -p "$DPKG_ROOT/var/lib/dkms"
echo "DKMS's key" >"$DPKG_ROOT/var/lib/dkms/mok.pub"
EOF
	chmod +x "$1/mokutil" "$1/dkms"
	sed "s|@STATE@|$1.state|" >"$fs/usr/share/debconf/confmodule" <<'EOF'
_state='@STATE@'
db_settitle() { echo "debconf: title $1" >>"$_state/log"; }
db_fset() { [ "$2 $3" = 'seen false' ]; }
db_subst() { echo "debconf: subst $*" >>"$_state/log"; }
db_input() {
	[ "$(cat "$_state/frontend")" != noninteractive ] || return 30
	echo "debconf: input $1 $2" >>"$_state/log"
}
db_clear() { echo 'debconf: clear' >>"$_state/log"; }
db_go() {
	[ "$(cat "$_state/fail")" != debconf ] || exit 3
	echo 'debconf: go' >>"$_state/log"
}
EOF
}

# NVIDIA's driver as a package of Tare's: the driver and the kernel's headers by what it depends on, and a restart
# asked for each time it is set up. Where Secure Boot is on, DKMS's key is made where it is missing, and one line says
# when the firmware does not know it; set up again, as dpkg-reconfigure does, the package hands the key to the
# firmware with a code of four digits, and shows the code. Whatever goes wrong there, the package is set up.
test_packages_nvidia_driver() {
	local root="$test_dir/packages-nvidia" fs tools state deb name key code tab=$'\t'
	fs=$root/fs tools=$root/tools state=$root/tools.state key=$root/fs/var/lib/dkms/mok.pub
	local -r t=tare-nvidia-driver again='sudo dpkg-reconfigure tare-nvidia-driver'
	local -r looked="mokutil --sb-state${tab}mokutil --test-key $key"
	local -r hint="dkms-key: Secure Boot is on, and NVIDIA's driver does not start until this computer's firmware knows its key. To have it asked for at the next start, open the driver's page in Tare Store and choose Enable, or run: $again"
	build_packages
	deb=$test_dir/packages/tare-nvidia-driver_0.1.0~test_amd64.deb
	[[ $(dpkg-deb -f "$deb" Package Version Architecture | xargs) == 'Package: tare-nvidia-driver Version: 0.1.0~test Architecture: amd64' ]]
	# The driver does not ask for the kernel's headers itself, and without them its module is never built. Nor does
	# DKMS ask for openssl, which it makes its key with.
	[[ $(dpkg-deb -f "$deb" Depends) == 'nvidia-open, linux-headers-amd64, mokutil, openssl, debconf (>= 0.5) | debconf-2.0' ]]
	diff -u <(printf '%s\n' ./usr/libexec/tare/dkms-key ./usr/share/doc/tare-nvidia-driver/changelog.gz \
		./usr/share/doc/tare-nvidia-driver/copyright ./usr/share/lintian/overrides/tare-nvidia-driver) \
		<(package_files tare-nvidia-driver)
	diff -u <(printf "Template: $t/%s\n" title code import-failed) <(dpkg-deb --info "$deb" templates | grep '^Template: ')
	# Its entry in Tare Store, which comes with NVIDIA's source: for this package, with the cards it is for and the value
	# that has the store ask for the key. Its icon is where the store looks for one of that origin.
	local catalog=packages/tare-sources/data/sources/nvidia.catalog line
	for line in '<components version="1.0" origin="tare">' "<pkgname>$t</pkgname>" '<component type="driver">' \
		'<summary>For GeForce GTX 16, RTX 20 and newer cards</summary>' \
		'<value key="GnomeSoftware::requires-dkms-key">True</value>' '<modalias>pci:v000010DEd00001E*bc03*</modalias>'; do
		[[ $(grep -Fc "$line" "$catalog/xml/$t.xml") == 1 ]]
	done
	name=$(sed -n 's#^ *<icon type="cached" width="128" height="128">\(.*\)</icon>$#\1#p' "$catalog/xml/$t.xml")
	# A PNG gives its width and height in its bytes 17 to 24.
	[[ $(od -An -tx1 -N8 "$catalog/icons/tare/128x128/$name" | tr -d ' \n') == 89504e470d0a1a0a ]]
	[[ $(od -An -tu1 -j16 -N8 "$catalog/icons/tare/128x128/$name" | tr -s ' ') == ' 0 0 0 128 0 0 0 128' ]]
	if command -v appstreamcli >/dev/null; then
		appstreamcli validate --no-net "$catalog/xml/$t.xml" >/dev/null
	fi
	dpkg_tools "$tools"
	nvidia_stand_ins "$tools"
	mkdir -p "$fs/var/lib/dpkg" "$fs/run" "$root/debs"
	for name in nvidia-open linux-headers-amd64 mokutil openssl debconf; do
		stand_in_package "$root/debs" "$name" 1.5
	done
	dpkg_in -i "$root/debs"/*.deb

	# start [WHAT]: a computer with Secure Boot on, where DKMS has built the driver and signed it with a key that the
	# firmware does not know, and debconf with someone to show a question to; with WHAT to go wrong.
	start() {
		echo 'SecureBoot enabled' >"$state/secure-boot"
		echo 'not enrolled' >"$state/key"
		echo interactive >"$state/frontend"
		echo "${1-}" >"$state/fail"
		rm -rf "$fs/run/reboot-required" "$fs/run/reboot-required.pkgs"
		mkdir -p "${key%/*}"
		echo "DKMS's key" >"$key"
		: >"$state/log"
	}
	# set_up: the package installed, or installed again as an update does, and set up whatever happened. A restart is
	# asked for each time, for this package once: the driver starts with none.
	set_up() {
		dpkg_in -i "$deb"
		[[ $(installed tare-nvidia-driver) == 'install ok installed 0.1.0~test' ]]
		[[ -e $fs/run/reboot-required && $(<"$fs/run/reboot-required.pkgs") == tare-nvidia-driver ]]
	}
	# set_up_again: the package's script run as dpkg-reconfigure runs it, in $fs. What it says is in $fs.err.
	set_up_again() {
		env LC_ALL=C PATH="$tools" DPKG_ROOT="$fs" DEBCONF_RECONFIGURE=1 sh "$fs/var/lib/dpkg/info/$t.postinst" \
			configure '0.1.0~test' >"$fs.log" 2>"$fs.err"
	}
	calls() {
		paste -s "$state/log"
	}
	# not_handed_over: the firmware was handed no key.
	not_handed_over() {
		if grep -q 'mokutil --import\|mokutil --timeout' "$state/log"; then return 1; fi
	}

	# Installed: nothing is handed to the firmware and nothing is asked. One line says what is left to do, and how.
	start
	set_up
	diff -u <(echo "$looked") <(calls)
	diff -u <(echo "$hint") "$fs.err"
	# An update says it again while it is so, and asks for the restart under the package's name once.
	set_up
	diff -u <(echo "$hint") "$fs.err"
	# Nothing is said once the key waits for the next start, as after Tare Store or the installer asked for it, nor
	# once the firmware knows it.
	for name in 'already in the enrollment request' 'already enrolled' 'already in db'; do
		start
		echo "$name" >"$state/key"
		set_up
		diff -u <(echo "$looked") <(calls)
		[[ ! -s $fs.err ]]
	done

	# Without Secure Boot, and without UEFI, the driver starts unsigned: nothing is looked at further, and no key is
	# made. The restart is asked for all the same.
	start
	echo 'SecureBoot disabled' >"$state/secure-boot"
	rm "$key"
	set_up
	diff -u <(echo 'mokutil --sb-state') <(calls)
	start
	rm "$state/secure-boot" "$key"
	set_up
	diff -u <(echo 'mokutil --sb-state') <(calls)
	[[ ! -s $fs.err && ! -e $key ]]

	# No key, as where DKMS built no module: DKMS is asked to make it, where Tare Store looks for it. Where it
	# makes none, one line says so.
	start
	rm "$key"
	set_up
	diff -u <(echo "mokutil --sb-state${tab}dkms generate_mok${tab}mokutil --test-key $key") <(calls)
	[[ -s $key ]]
	diff -u <(echo "$hint") "$fs.err"
	start dkms
	rm "$key"
	set_up
	diff -u <(echo "mokutil --sb-state${tab}dkms generate_mok") <(calls)
	diff -u <(echo "dkms-key: DKMS has made no key, $key, so there is nothing to enrol and the driver does not start.") "$fs.err"
	# What mokutil says of the key and is not known: one line says it.
	start
	echo 'a stranger to it' >"$state/key"
	set_up
	diff -u <(echo "$looked") <(calls)
	diff -u <(echo "dkms-key: mokutil does not say whether DKMS's key is enrolled, so nothing is asked: $key is a stranger to it") "$fs.err"
	not_handed_over

	# Set up again, as dpkg-reconfigure does: the key is handed to the firmware with a code of four digits, each 1 to
	# 9, and shim's screen is told to wait. The code is shown, and debconf does not keep it. A restart is asked for.
	start
	set_up_again
	code=$(sed -n 's/^mokutil --import .*: \([1-9]\{4\}\) \1$/\1/p' "$state/log")
	[[ $code =~ ^[1-9]{4}$ ]]
	diff -u <(echo "$looked${tab}debconf: title $t/title${tab}debconf: subst $t/code CODE $code${tab}$(
	)debconf: input critical $t/code${tab}mokutil --import $key: $code $code${tab}mokutil --timeout -1${tab}$(
	)debconf: go${tab}debconf: subst $t/code CODE ") <(calls)
	[[ ! -s $fs.err && -e $fs/run/reboot-required && $(<"$fs/run/reboot-required.pkgs") == tare-nvidia-driver ]]
	# Again before that restart, nothing is handed over: one line says that the key waits, and what to do without
	# the code. Nor is anything, or said, once the firmware knows the key.
	: >"$state/log"
	set_up_again
	diff -u <(echo "$looked") <(calls)
	diff -u <(echo "dkms-key: The key waits for the next start already, with the code that was shown when it was asked for. Without that code, choose \"Continue boot\" on the blue screen, and then: $again") "$fs.err"
	start
	echo 'already enrolled' >"$state/key"
	set_up_again
	diff -u <(echo "$looked") <(calls)
	[[ ! -s $fs.err && ! -e $fs/run/reboot-required ]]
	# Where debconf shows nothing, nobody would have the code: the firmware is not asked, and one line says so.
	start
	echo noninteractive >"$state/frontend"
	set_up_again
	not_handed_over
	[[ $(sed -n '$p' "$state/log") == "debconf: subst $t/code CODE " && ! -e $fs/run/reboot-required ]]
	diff -u <(echo "dkms-key: The code cannot be shown here, so DKMS's key is not enrolled. In a terminal: $again") "$fs.err"
	# shim's screen that cannot be told to wait goes after ten seconds: the code is shown all the same, and one line
	# says so.
	start timeout
	set_up_again
	[[ $(grep -c '^mokutil --import\|^debconf: go' "$state/log") == 2 && -e $fs/run/reboot-required ]]
	diff -u <(echo 'dkms-key: mokutil did not take the wait: the blue screen at the next start goes after ten seconds, unless a key is pressed.') "$fs.err"
	# mokutil refuses the key: the code is not shown, the person is told, with what mokutil said, and the script
	# ends well.
	start import
	set_up_again
	diff -u <(printf '%s\n' 'debconf: clear' "debconf: subst $t/import-failed REASON Failed to enroll new keys" \
		"debconf: input critical $t/import-failed" 'debconf: go' "debconf: subst $t/code CODE ") \
		<(sed -n '/^debconf: clear$/,$p' "$state/log")
	[[ ! -e $fs/run/reboot-required ]]
	if grep -q 'mokutil --timeout' "$state/log"; then return 1; fi
	diff -u <(echo "dkms-key: mokutil did not take DKMS's key: Failed to enroll new keys. To try again: $again") "$fs.err"
	# The script itself fails: the package's own ends well all the same, and says so.
	start debconf
	set_up_again
	diff -u <(echo "tare-nvidia-driver: dkms-key failed, so DKMS's key is not enrolled. To try again: $again") "$fs.err"

	# It goes as any package does, and the driver stays until it is removed itself.
	dpkg_in -r tare-nvidia-driver
	[[ ! -e $fs/usr/libexec/tare/dkms-key && $(installed nvidia-open) == 'install ok installed 1.5' ]]
	unset -f start set_up set_up_again calls not_handed_over
	pass "NVIDIA's driver: with the kernel's headers and a restart asked for, DKMS's key made, and handed to the firmware with a code when set up again"
}

# The icon service as a package: built by packages/icons.sh from the folder service of Tare Theme's release, with the
# packaging in packages/tare-icons, under the theme's version and then Tare's; that its two units are on for every
# user; and what stops the build, each with a line that says why. The service is a stand-in with nothing to compile.
test_packages_icons() {
	local root="$test_dir/packages-icon-service" architecture deb sources file line unit fs tools version="$theme_stand_in+tare0.1.0~test"
	local control=packages/tare-icons/debian/control wants=etc/systemd/user/graphical-session.target.wants
	architecture=$(dpkg --print-architecture)
	mkdir -p "$root/bin" "$root/web"
	build_packages
	# One package, for the architecture that built it, and no package of debugging symbols beside it.
	deb=$test_dir/packages/tare-icons_${version}_$architecture.deb
	[[ $(find "$test_dir/packages" -name '*icons*') == "$deb" ]]
	[[ $(dpkg-deb -f "$deb" Package Version Architecture | xargs) == "Package: tare-icons Version: $version Architecture: $architecture" ]]
	# It depends on the libraries it is linked to, and only recommends the theme: the image's build asks Debian for what
	# a package depends on, and Debian does not have Tare's.
	[[ $(dpkg-deb -f "$deb" Depends) == 'libcairo2 (>= 1.18.0), librsvg2-2' && $(dpkg-deb -f "$deb" Recommends) == tare-theme ]]
	diff -u <(printf '%s\n' ./usr/lib/systemd/user/tare-icons-sync.path ./usr/lib/systemd/user/tare-icons-sync.service \
		./usr/libexec/tare/tare-icons ./usr/share/doc/tare-icons/changelog.gz ./usr/share/doc/tare-icons/copyright) \
		<(package_files tare-icons)
	# No file has the date of the release's archive, 1970, which Debian's checks refuse in a package.
	if dpkg-deb --fsys-tarfile "$deb" | tar -tv | grep ' 1970-'; then return 1; fi
	line=$(dpkg-deb --fsys-tarfile "$deb" | tar -xO ./usr/share/doc/tare-icons/changelog.gz | gzip -dc | sed -n 1p)
	[[ $line == "tare-icons ($version) tare; urgency=medium" ]]
	[[ $(dpkg-deb --fsys-tarfile "$deb" | tar -xO ./usr/share/doc/tare-icons/copyright | awk '/^License: / { print $2 }' | sort -u) == Expat ]]
	# The real packaging is linked to its libraries, and names all that the build asks Meson for.
	grep -Fqx "Depends: \${shlibs:Depends}, \${misc:Depends}" "$control"
	for line in libcairo2-dev libglib2.0-dev librsvg2-dev meson pkgconf zlib1g-dev; do
		sed -n '/^Build-Depends:/,/^Standards/p' "$control" | grep_all "[ ]$line\( (>= [0-9.]*)\)\{0,1\},\{0,1\}\$"
	done
	# make packages builds it too, from the same folder of archives, and make setup installs what that needs.
	make -n packages DEBIAN_FOLDER= | grep_all -Fx "TARE_SOURCES=dist/cache/sources packages/icons.sh '0~dev' dist/packages"
	line=$(make -n setup)
	grep -Fq "TARE_SOURCES=dist/cache/sources packages/icons.sh unpack \"\$dir/icons\"" <<<"$line"
	grep -Fq "sudo apt-get build-dep -y --no-install-recommends \"\$dir/icons\"" <<<"$line"

	# Installed, both units are on for every user, and one that was switched off stays off; purged, nothing is left.
	if units_in_a_root; then
		fs=$root/dpkg tools=$root/tools
		export MOCK=$root
		dpkg_tools "$tools"
		systemd_stand_in "$tools"
		mkdir -p "$fs/var/lib/dpkg" "$fs/var/lib/systemd" "$fs/etc/systemd/user" "$root/depends_1/usr/share"
		: >"$fs/var/lib/dpkg/status"
		echo 'its own' >"$root/depends_1/usr/share/depends"
		stand_in_package "$root" depends 1 'Provides: libcairo2 (= 1.18.0), librsvg2-2'
		dpkg_in -i "$root/depends_1.deb"
		dpkg_in -i "$deb"
		for unit in path service; do
			[[ $(readlink "$fs/$wants/tare-icons-sync.$unit") == /usr/lib/systemd/user/tare-icons-sync.$unit ]]
		done
		rm "${fs:?}/${wants:?}/tare-icons-sync.path"
		dpkg_in -i "$deb"
		[[ ! -e $fs/$wants/tare-icons-sync.path && -L $fs/$wants/tare-icons-sync.service ]]
		dpkg_in -P tare-icons
		[[ -z $(find "$fs/etc/systemd/user" "$fs/usr" -name 'tare-icons*') ]]
	fi

	# run ARGUMENT...: the script for a tree and a folder of archives of this test's.
	packages_tree "$root/tree"
	sources=$root/sources
	file=$sources/tare-theme-$theme_stand_in.tar.gz
	run() {
		MOCK=$root PATH=$root/bin:$PATH TARE_SOURCES=$sources TARE_PACKAGES_DIR=$root/tree packages/icons.sh "$@"
	}
	# stops MESSAGE: a build stops with that line alone, and writes no package.
	stops() {
		if run 0.1.1 "$root/bad" >"$root/out" 2>"$root/err"; then return 1; fi
		diff -u <(echo "icons: $1") "$root/err"
		[[ ! -e $root/bad ]]
	}
	# archive: a new archive of the theme in the folder of archives, made as the variables say and pinned as it is.
	cp -R "$test_dir/sources" "$sources"
	archive() {
		theme_archive "$file"
		pins "$sources" >"$root/tree/sources.conf"
	}
	# A release from before the service, which has no such folder.
	NO_SERVICE=1 archive
	stops "$file has no folder service: Tare Theme has the icon service since 1.3.0."
	# An archive that is there with another checksum than the pinned one is not used, and stays as it is.
	archive
	echo 'another archive' >"$file"
	stops "$file does not have the SHA-256 checksum that packages/sources.conf pins for tare-theme: it is not used."
	[[ $(<"$file") == 'another archive' ]]
	# An archive that is not there is downloaded from the theme's release, and kept only with the pinned checksum.
	# curl is a stand-in, which has what $root/web has.
	cat >"$root/bin/curl" <<'EOF'
#!/bin/sh
for address; do :; done
echo "$address" >>"$MOCK/asked"
while [ "$1" != -o ]; do shift; done
cp "$MOCK/web/${address##*/}" "$2" 2>/dev/null
EOF
	chmod +x "$root/bin/curl"
	archive
	mv "$file" "$root/web/"
	run 0.1.1 "$root/downloaded" >"$root/said"
	# Each step is said as it starts, and the package once it is written.
	diff -u <(printf 'icons: %s\n' "Downloading $(<"$root/asked")..." \
		"Building the icon service of Tare Theme $theme_stand_in..." \
		"Made $(echo "$root/downloaded"/tare-icons_*.deb)") "$root/said"
	line=https://github.com/tare-OS/tare-theme/releases/download/v$theme_stand_in/tare-theme-$theme_stand_in.tar.gz
	diff -u <(echo "$line") "$root/asked"
	cmp -s "$file" "$root/web/${file##*/}"
	[[ -s $root/downloaded/tare-icons_$theme_stand_in+tare0.1.1_$architecture.deb ]]
	mv "$file" "$root/"
	echo 'another archive' >"$root/web/${file##*/}"
	stops "$line does not have the SHA-256 checksum that packages/sources.conf pins for tare-theme."
	[[ ! -e $file && ! -e $file.part ]]
	# A package that the build needs and that is not installed is named, also at a terminal, where dpkg colours what it says.
	mv "$root/${file##*/}" "$file"
	mv "$root/tree" "$root/first-tree"
	ICONS_NEEDS=tare-no-such-package packages_tree "$root/tree"
	pins "$sources" >"$root/tree/sources.conf"
	DPKG_COLORS=always stops "The icon service's build needs these packages of Debian testing, which are not installed: tare-no-such-package. make setup installs them."
	# Without a pin there is nothing to build, and a version that is none is refused as packages/build.sh refuses it.
	grep -v '^theme_' "$test_dir/sources.conf" >"$root/tree/sources.conf"
	stops 'packages/sources.conf does not pin tare-theme.'
	if run v0.1.1 "$root/bad" 2>"$root/err"; then return 1; fi
	diff -u <(echo "icons: Not a version for a package: 'v0.1.1'.") "$root/err"

	# unpack leaves the source as a build takes it, for apt to read what the build needs, and builds nothing. It
	# makes the folder itself, and takes no folder that is there.
	pins "$sources" >"$root/tree/sources.conf"
	run unpack "$root/unpacked/icons"
	[[ -s $root/unpacked/icons/tare-icons-sync.path && -x $root/unpacked/icons/debian/rules && ! -e $root/unpacked/icons/tested ]]
	cmp "$root/tree/tare-icons/debian/control" "$root/unpacked/icons/debian/control"
	if run unpack "$root/unpacked/icons" 2>"$root/err"; then return 1; fi
	diff -u <(echo "icons: $root/unpacked/icons is there already: unpack makes the folder itself.") "$root/err"
	# The workflow that compiles the store compiles this one too, and hands over both.
	for line in "packages/icons.sh unpack \"\$RUNNER_TEMP/icons\"" "packages/icons.sh \"\$VERSION\" dist/packages" \
		"apt-get build-dep -y -q --no-install-recommends \"\$RUNNER_TEMP/icons\""; do
		grep -Fq "$line" .github/workflows/store.yml
	done
	grep -Fqx '          path: dist/packages/*.deb' .github/workflows/store.yml
	pass "The icon service: one package from Tare Theme's release, its units on for every user, and bad archives refused"
}

# tare-sources as a package: built by packages/tare-sources.sh from the folder of that name beside it, with Tare's
# version, and with the definitions that make-definitions.sh makes there, which have the keys that the repository has
# not; and what stops the build, each with lines that say why. The program is a stand-in with nothing to compile, and
# the keys are stand-ins too.
test_packages_sources() {
	local root="$test_dir/packages-tare-sources" architecture deb line name fingerprint sources fs tools version=0.1.0~test
	local control=packages/tare-sources/debian/control list=$test_dir/source-keys/list keys=$test_dir/source-keys/keys
	local names=(claude-desktop docker github-cli mozilla nvidia vscode)
	architecture=$(dpkg --print-architecture)
	mkdir -p "$root"
	build_packages
	# One package, for the architecture that built it, and no package of debugging symbols beside it.
	deb=$test_dir/packages/tare-sources_${version}_$architecture.deb
	[[ $(find "$test_dir/packages" -name 'tare-sources*') == "$deb" ]]
	[[ $(dpkg-deb -f "$deb" Package Version Architecture | xargs) == "Package: tare-sources Version: $version Architecture: $architecture" ]]
	[[ $(dpkg-deb -f "$deb" Depends) == 'apt, debconf, gpg, gpgconf, pkexec' ]]
	diff -u <(printf '%s\n' ./usr/bin/tare-sources ./usr/share/doc/tare-sources/changelog.gz \
		./usr/share/doc/tare-sources/copyright ./usr/share/man/man1/tare-sources.1.gz \
		./usr/share/polkit-1/actions/dev.tareos.sources.policy \
		./usr/share/tare/sources/{claude-desktop,docker,github-cli,mozilla,nvidia,vscode}.sources \
		./usr/share/tare/sources/{docker,mozilla,nvidia}.pref \
		./usr/share/tare/sources/claude-desktop.catalog/icons/downloads.claude.ai/128x128/com.anthropic.Claude.png \
		./usr/share/tare/sources/claude-desktop.catalog/xml/downloads.claude.ai.xml \
		./usr/share/tare/sources/mozilla.catalog/icons/packages.mozilla.org/128x128/firefox.png \
		./usr/share/tare/sources/mozilla.catalog/xml/packages.mozilla.org.xml \
		./usr/share/tare/sources/nvidia.catalog/icons/tare/128x128/dev.tareos.NvidiaDriver.png \
		./usr/share/tare/sources/nvidia.catalog/xml/tare-nvidia-driver.xml \
		./usr/share/tare/sources/vscode.catalog/icons/packages.microsoft.com/128x128/com.microsoft.VSCode.png \
		./usr/share/tare/sources/vscode.catalog/xml/packages.microsoft.com.xml | LC_ALL=C sort) \
		<(package_files tare-sources)
	diff -u <(printf '%s\n' ./postinst ./postrm) \
		<(dpkg-deb --ctrl-tarfile "$deb" | tar -t | grep -E '/(preinst|postinst|prerm|postrm)$' | LC_ALL=C sort)
	dpkg-deb --fsys-tarfile "$deb" | tar -tv >"$root/list"
	grep -q '^-rwxr-xr-x root/root .* \./usr/bin/tare-sources$' "$root/list"
	grep ' \./usr/share/tare/sources/' "$root/list" >"$root/definitions"
	if grep -Ev '^(-rw-r--r--|drwxr-xr-x) root/root ' "$root/definitions"; then return 1; fi
	# Each installed source has its key; the repository has none.
	dpkg-deb -x "$deb" "$root/fs"
	for name in "${names[@]}"; do
		grep -Fqx 'Signed-By:' "$root/fs/usr/share/tare/sources/$name.sources"
		grep -Fqx ' -----BEGIN PGP PUBLIC KEY BLOCK-----' "$root/fs/usr/share/tare/sources/$name.sources"
	done
	if grep -rliE '^Signed-By[[:space:]]*:|BEGIN PGP' packages/tare-sources/data; then return 1; fi

	# Its two scripts, run by dpkg in another system's folder: there the program is not run, which this computer's
	# sources would feel, and nothing is said. Only a purge deletes what the program kept.
	fs=$root/dpkg tools=$root/tools
	dpkg_tools "$tools"
	mkdir -p "$fs/var/lib/dpkg"
	: >"$fs/var/lib/dpkg/status"
	stand_in_package "$root" depends 1 "Provides: $(dpkg-deb -f "$deb" Depends)"
	dpkg_in -i "$root/depends_1.deb"
	dpkg_in -i "$deb"
	[[ ! -s $fs.err ]]
	mkdir -p "$fs/var/lib/tare-sources/off"
	dpkg_in -r tare-sources
	[[ ! -s $fs.err && -d $fs/var/lib/tare-sources/off ]]
	dpkg_in -P tare-sources
	[[ ! -s $fs.err && -d $fs/var/lib && ! -e $fs/var/lib/tare-sources ]]

	# The real packaging is compiled with all of hardening, takes the definitions, and names what it depends on and
	# what its build and tests need.
	grep -Fqx "Depends: \${shlibs:Depends}, \${misc:Depends}, apt, debconf, gpg, gpgconf, pkexec" "$control"
	grep -Fqx 'Architecture: any' "$control"
	for line in libglib2.0-dev libjson-glib-dev meson pkgconf apt-utils gpg gpg-agent gpgconf procps; do
		sed -n '/^Build-Depends:/,/^Standards/p' "$control" | grep_all "[ ]$line\( (>= [0-9.]*)\)\{0,1\},\{0,1\}\$"
	done
	grep -Fqx 'export DEB_BUILD_MAINT_OPTIONS = hardening=+all' packages/tare-sources/debian/rules
	grep -Fqx $'\tdh_auto_configure -- -Ddefinitions=$(CURDIR)/definitions' packages/tare-sources/debian/rules
	# The C tests run in the package's build.
	if grep -E 'override_dh_auto_test|nocheck' packages/tare-sources/debian/rules; then return 1; fi
	# What the real meson.build installs, which the stand-in's Makefile cannot show: every file of data/sources and no
	# other, and the policy, all for everybody to read.
	local build=packages/tare-sources/meson.build
	diff -u <(find packages/tare-sources/data/sources -type f -printf '%P\n' | LC_ALL=C sort) \
		<(sed -n "/^definition_files = \[\$/,/^\]\$/ s/^  '\(.*\)',\$/\1/p" "$build" | LC_ALL=C sort)
	diff -u <(printf '%s\n' '  install_data(path,' \
		"    install_dir: get_option('datadir') / 'tare' / 'sources' / fs.parent(name)," \
		"    install_mode: 'rw-r--r--')") <(sed -n '/^  install_data(path,$/,/)$/p' "$build")
	[[ -f packages/tare-sources/data/dev.tareos.sources.policy ]]
	diff -u <(printf '%s\n' "install_data('data/dev.tareos.sources.policy'," \
		"  install_dir: get_option('datadir') / 'polkit-1' / 'actions'," \
		"  install_mode: 'rw-r--r--')") <(sed -n "/^install_data('data\/dev\.tareos\.sources\.policy',\$/,/)\$/p" "$build")
	grep -Fqx "install_man('doc/tare-sources.1')" "$build"
	# make packages builds it too, and make setup installs what that needs.
	make -n packages DEBIAN_FOLDER= | grep_all -Fx "packages/tare-sources.sh '0~dev' dist/packages"
	line=$(make -n setup)
	grep -Fq "packages/tare-sources.sh unpack \"\$dir/sources\"" <<<"$line"
	grep -Fq "sudo apt-get build-dep -y --no-install-recommends \"\$dir/sources\"" <<<"$line"

	# make-definitions.sh itself, on a copy of the source with its own data/keys: the definitions with their keys,
	# and no folder at all where a key is not in its file, or the file is not there.
	packages_tree "$root/tree"
	sources=$root/tree/tare-sources
	KEYS_DIR=$keys "$sources/make-definitions.sh" "$root/made"
	for name in "${names[@]}"; do
		grep -Fqx 'Signed-By:' "$root/made/$name.sources"
	done
	fingerprint=$(awk '$1 == "docker" {print $2}' "$list")
	sed -i "/^docker /s/$fingerprint/0000000000000000000000000000000000000000/" "$sources/data/keys"
	if KEYS_DIR=$keys "$sources/make-definitions.sh" "$root/wrong" 2>"$root/err"; then return 1; fi
	diff -u <(echo "make-definitions: docker: the key 0000000000000000000000000000000000000000 is not in its maker's file.") \
		"$root/err"
	[[ ! -e $root/wrong ]]
	cp "$list" "$sources/data/keys"
	cp -R "$keys" "$root/keys"
	rm "$root/keys/vscode"
	if KEYS_DIR=$root/keys "$sources/make-definitions.sh" "$root/missing" 2>"$root/err"; then return 1; fi
	diff -u <(echo "make-definitions: vscode: $root/keys/vscode, for the key $fingerprint, is not there.") "$root/err"
	[[ ! -e $root/missing ]]
	# It downloads each key from the address in data/keys, and a server that drops the connection once does not stop it.
	# curl is a stand-in, whose every first try is dropped: as the real one does, it tries again only with
	# --retry-all-errors, as --retry alone is for a timeout and some answers of a server.
	mkdir "$root/bin"
	cat >"$root/bin/curl" <<'EOF'
#!/bin/sh
for address; do :; done
echo "$address" >>"$MOCK/asked"
case " $* " in
*' --retry-all-errors '*) ;;
*)
	echo 'curl: (56) Recv failure: Connection reset by peer' >&2
	exit 56
	;;
esac
while [ "$1" != -o ]; do shift; done
cp "$MOCK/web/${address##*/}" "$2"
EOF
	chmod +x "$root/bin/curl"
	cp -R "$keys" "$root/web"
	MOCK=$root PATH=$root/bin:$PATH "$sources/make-definitions.sh" "$root/downloaded"
	diff -u <(awk '{print $3}' "$list") "$root/asked"
	diff -r "$root/made" "$root/downloaded"

	# run ARGUMENT...: the script for a tree of this test's.
	run() {
		KEYS_DIR=${KEYS_DIR:-$keys} TARE_PACKAGES_DIR=$root/tree packages/tare-sources.sh "$@"
	}
	# stops MESSAGE...: a build stops with those lines alone, and writes no package.
	stops() {
		if run 0.1.1 "$root/bad" >"$root/out" 2>"$root/err"; then return 1; fi
		diff -u <(printf '%s\n' "$@") "$root/err"
		[[ ! -e $root/bad ]]
	}
	# Each step is said as it starts, and the package once it is written.
	run 0.1.1 "$root/built" >"$root/said"
	diff -u <(printf 'tare-sources: %s\n' 'Making the definitions of the sources...' 'Building tare-sources...' \
		"Made $root/built/tare-sources_0.1.1_$architecture.deb") "$root/said"
	# A key that cannot be had stops the build, and the source is named.
	KEYS_DIR=$root/keys stops "make-definitions: vscode: $root/keys/vscode, for the key $fingerprint, is not there." \
		'tare-sources: The definitions of the sources could not be made: tare-sources is not built.'
	# A package that the build needs and that is not installed is named, also at a terminal, where dpkg colours what it
	# says.
	mv "$root/tree" "$root/first-tree"
	SOURCES_NEEDS=tare-no-such-package packages_tree "$root/tree"
	DPKG_COLORS=always stops "tare-sources: The build of tare-sources needs these packages of Debian testing, which are not installed: tare-no-such-package. make setup installs them."
	if run v0.1.1 "$root/bad" 2>"$root/err"; then return 1; fi
	diff -u <(echo "tare-sources: Not a version for a package: 'v0.1.1'.") "$root/err"

	# unpack leaves the source as apt reads what the build needs, and builds and downloads nothing. It makes the folder
	# itself, and takes no folder that is there.
	run unpack "$root/unpacked/sources"
	[[ -x $root/unpacked/sources/debian/rules && -x $root/unpacked/sources/make-definitions.sh ]]
	[[ ! -e $root/unpacked/sources/definitions ]]
	cmp "$root/tree/tare-sources/debian/control" "$root/unpacked/sources/debian/control"
	if run unpack "$root/unpacked/sources" 2>"$root/err"; then return 1; fi
	diff -u <(echo "tare-sources: $root/unpacked/sources is there already: unpack makes the folder itself.") "$root/err"
	# The workflow that compiles the store compiles this one too, and runs its tests with the memory checks.
	for line in "packages/tare-sources.sh unpack \"\$RUNNER_TEMP/sources\"" \
		"packages/tare-sources.sh \"\$VERSION\" dist/packages" \
		"apt-get build-dep -y -q --no-install-recommends \"\$RUNNER_TEMP/sources\"" \
		"packages/tare-sources/make-definitions.sh \"\$RUNNER_TEMP/definitions\"" \
		"-Db_sanitize=address,undefined -Ddefinitions=\"\$RUNNER_TEMP/definitions\"" \
		"meson test -C \"\$RUNNER_TEMP/sources-asan\""; do
		grep -Fq -e "$line" .github/workflows/store.yml
	done
	pass "tare-sources: one package with Tare's version, its sources with their keys, and bad keys refused"
}

# The pins: make pins writes in sources.conf the latest release of the dock, the top bar, the task switcher, the window tiling,
# the theme, the store and Git Accounts, each with the SHA-256 that GitHub gives for its archive, and of True USB Write Progress, which is on
# extensions.gnome.org, with that of the zip, the only archive it downloads, and only for a newer pin. Its check,
# which a release's pull request has to pass, downloads none and stops at an older pin. A release that either cannot
# take leaves the file as it was. GitHub is a curl of the test's, which answers for each project with the file of its
# name in web, and so is extensions.gnome.org, with usb.json and usb.zip there. It answers in a file alone,
# with -o: of an answer taken from its output, a connection that drops would leave the first part before the next try.
# packages/debian-testing.sh: the packages built in a folder of Debian testing, with a stand-in for mmdebstrap that
# keeps what it was given and makes one package where the real one would bring them out.
test_packages_folder() {
	local root="$test_dir/packages-folder" output code name
	mkdir -p "$root/bin" "$root/seen"
	cat >"$root/bin/mmdebstrap" <<'STAND_IN'
#!/bin/bash
printf '%s\n' "$@" >"$MOCK/seen/arguments"
printf '%s\n' "${!DISPLAY@}" "${!WAYLAND_DISPLAY@}" >"$MOCK/seen/displays"
if [[ -n ${MOCK_FAIL:-} ]]; then
	echo 'E: no such suite' >&2
	# What the real one says of each process as it ends, after the error and more of it than is shown.
	printf 'I: PID %s exited with exit code 0\n' {1..40} >&2
	exit 1
fi
for argument; do
	case $argument in
	--customize-hook=copy-in\ *) read -r _ tree _ <<<"${argument#*=}" && cp -R "$tree" "$MOCK/seen/tree" ;;
	--customize-hook=upload\ *) read -r _ file _ <<<"${argument#*=}" && cp "$file" "$MOCK/seen/run" ;;
	--customize-hook=copy-out\ *)
		read -r _ _ out <<<"${argument#*=}"
		mkdir -p "$out/packages" && echo package >"$out/packages/tare-release_1.2~rc.1_all.deb"
		;;
	esac
done
STAND_IN
	printf '%s\n' '#!/bin/sh' >"$root/bin/newuidmap"
	chmod +x "$root/bin/mmdebstrap" "$root/bin/newuidmap"
	echo key >"$root/keyring"
	run() {
		MOCK=$root PATH=$root/bin:$PATH TARE_DEBIAN_KEYRING=$root/keyring SOURCE_DATE_EPOCH=1700000000 \
			DISPLAY=:0 WAYLAND_DISPLAY=wayland-0 packages/debian-testing.sh "$@"
	}
	# Debian testing, checked against Debian's own keyring, with make and the tools that build packages in it.
	run '1.2~rc.1' "$root/out" 2>"$root/err"
	[[ $(<"$root/out/tare-release_1.2~rc.1_all.deb") == package && $(ls "$root/out") == 'tare-release_1.2~rc.1_all.deb' ]]
	grep -Fqx "debian-testing: Made 1 packages in $root/out" "$root/err"
	grep -Fqx -- '--mode=unshare' "$root/seen/arguments"
	grep -Fqx "deb [signed-by=$root/keyring] http://deb.debian.org/debian testing main" "$root/seen/arguments"
	grep -Eq -- '^--include=make,.*,debhelper,dpkg-dev,' "$root/seen/arguments"
	# The desktop's display stays out of it: an app's own tests would try to open it there, and be refused.
	[[ -z $(tr -d '\n' <"$root/seen/displays") ]]
	# This tree goes in as it is, without what git leaves out, such as dist, and without git's own folder.
	[[ -x $root/seen/tree/packages/build.sh && -s $root/seen/tree/Makefile ]]
	[[ ! -e $root/seen/tree/dist && ! -e $root/seen/tree/.git ]]
	# In the folder: what each compiled package needs, then make's own way to build them all, there and not in one
	# more folder, with the version and the date given.
	grep -Fqx "make packages TARE_VERSION='1.2~rc.1' CACHE= DEBIAN_FOLDER=" "$root/seen/run"
	grep -Fq 'SOURCE_DATE_EPOCH=1700000000' "$root/seen/run"
	bash -n "$root/seen/run"
	# Every package that make setup reads the needs of is one whose needs are installed in the folder.
	diff -u <(make -n setup | sed -n 's#.*packages/\([a-z-]*\)\.sh unpack.*#\1#p' | LC_ALL=C sort -u) \
		<(sed -n 's/^for name in \(.*\); do$/\1/p' "$root/seen/run" | tr ' ' '\n' | LC_ALL=C sort -u)
	# make packages takes this way when told to, as it does by itself where the computer is not Debian testing, and
	# its own way otherwise.
	[[ $(make -n packages DEBIAN_FOLDER=1 | sed -n 2p) == "packages/debian-testing.sh '0~dev' dist/packages" ]]
	if make -n packages DEBIAN_FOLDER= | grep_all debian-testing; then return 1; fi
	# By itself: Debian testing, which has no release number, builds with its own tools. Debian stable has one, and
	# its debhelper is an older one; Ubuntu, Tare itself and a computer that does not say what it is are no Debian.
	printf '%s\n' 'PRETTY_NAME="Debian GNU/Linux forky/sid"' ID=debian VERSION_CODENAME=forky >"$root/os-testing"
	printf '%s\n' 'PRETTY_NAME="Debian GNU/Linux 13 (trixie)"' ID=debian 'VERSION_ID="13"' VERSION_CODENAME=trixie >"$root/os-stable"
	printf '%s\n' 'PRETTY_NAME="Ubuntu 26.04 LTS"' ID=ubuntu ID_LIKE=debian 'VERSION_ID="26.04"' >"$root/os-ubuntu"
	printf '%s\n' 'PRETTY_NAME="Tare"' ID=tare ID_LIKE=debian VERSION_CODENAME=forky >"$root/os-tare"
	if make -n packages OS_RELEASE="$root/os-testing" | grep_all debian-testing; then return 1; fi
	for name in stable ubuntu tare none; do
		[[ $(make -n packages OS_RELEASE="$root/os-$name" | sed -n 2p) == "packages/debian-testing.sh '0~dev' dist/packages" ]]
	done
	# Refusals: what is not a version, a folder that mmdebstrap cannot make, a keyring that is not there. None leaves
	# a folder of packages.
	rm -r "$root/out"
	for name in "1'; touch $root/run-as-code" '1 0' ''; do
		code=0
		output=$(run "$name" "$root/out" 2>&1) || code=$?
		[[ $code == 1 && $output == "debian-testing: $name is not a version." && ! -e $root/out && ! -e $root/run-as-code ]]
	done
	# The lines of the log that are shown are the ones with the error, and not those of each process that ended.
	code=0
	output=$(MOCK_FAIL=1 run 1.0 "$root/out" 2>&1) || code=$?
	[[ $code == 1 && ! -e $root/out ]]
	diff -u <(printf 'debian-testing: %s\n' 'Building the packages in a folder of Debian testing...' | cat - <(echo 'E: no such suite') \
		<(echo 'debian-testing: The packages could not be built in a folder of Debian testing: its last lines are above.')) <(echo "$output")
	code=0
	output=$(MOCK=$root PATH=$root/bin:$PATH TARE_DEBIAN_KEYRING=$root/none packages/debian-testing.sh 1.0 "$root/out" 2>&1) || code=$?
	[[ $code == 1 && $output == "debian-testing: $root/none is missing: Debian's archive keyring (debian-archive-keyring) is required." ]]
	unset -f run
	pass 'The packages in a folder of Debian testing: this tree as it is, what each needs, make packages there, refusals'
}

# The version that make gives the packages when it is told none: on a release's branch, dev/vX.Y.Z, one that apt sorts
# after the release before it and before X.Y.Z itself. With 0~dev, the first update of a system installed from such a
# build would put the last release's packages in the place of the branch's.
test_packages_version() {
	local root="$test_dir/packages-version" branch version
	# Here the branch is a real one, of a repository of the test's own: test gives the other tests none.
	version() {
		env -u TARE_BRANCH make --no-print-directory -n -C "$root" -f "$PWD/Makefile" packages DEBIAN_FOLDER=1 "$@" |
			sed -n "s|^packages/debian-testing\.sh '\(.*\)' dist/packages\$|\1|p"
	}
	mkdir "$root"
	# No git repository, as where the source is an archive.
	[[ $(version) == '0~dev' ]]
	git init -q "$root"
	while read -r branch version; do
		git -C "$root" symbolic-ref HEAD "refs/heads/$branch"
		diff -u <(echo "$branch $version") <(echo "$branch $(version)")
	done <<-'BRANCHES'
		dev/v0.4.0 0.4.0~dev
		dev/v0.10.12 0.10.12~dev
		dev/v0.5.0-rc.1 0.5.0~rc.1~dev
		main 0~dev
		dev/next 0~dev
		dev/v0.4 0~dev
		dev/v0.4.0x 0~dev
		feat/dev/v0.4.0 0~dev
		dev/v0.4.0';touch${IFS}run-as-code;' 0~dev
	BRANCHES
	[[ ! -e $root/run-as-code ]]
	# A version that is given is the one they get, on a release's branch too. No branch is out on a checkout of a commit.
	git -C "$root" symbolic-ref HEAD refs/heads/dev/v0.4.0
	[[ $(version TARE_VERSION=1.2.3) == 1.2.3 ]]
	[[ $(TARE_VERSION=1.2.3 version) == 1.2.3 ]]
	git -C "$root" -c user.name=test -c user.email=test@example.org -c commit.gpgsign=false commit -q --allow-empty -m test
	git -C "$root" checkout -q --detach
	[[ $(version) == '0~dev' ]]
	dpkg --compare-versions 0.3.0 lt 0.4.0~dev
	dpkg --compare-versions 0.4.0~dev lt 0.4.0
	dpkg --compare-versions 0.5.0~rc.1~dev lt 0.5.0~rc.1
	unset -f version
	pass "The packages' version: a development one of the release on its branch, 0~dev on another, or the one given"
}

test_packages_pins() {
	local root="$test_dir/packages-pins" api=https://api.github.com/repos conf token='' before
	local new_dock new_topbar new_tiling new_usb new_theme other
	local info="https://extensions.gnome.org/extension-info/?uuid=" zip="https://extensions.gnome.org/api/v1/extensions/$usb/versions/97/?format=zip"
	mkdir -p "$root/bin" "$root/web"
	cat >"$root/bin/curl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >>"$MOCK/asked"
for address; do
	[ "$address" != @- ] || cat >"$MOCK/header"
done
case $address in
https://extensions.gnome.org/extension-info/*) file=usb.json ;;
https://extensions.gnome.org/*'?format=zip') file=usb.zip ;;
*)
	file=${address%/releases/latest}
	file=${file##*/}.json
	;;
esac
while [ "$1" != -o ]; do shift; done
cp "$MOCK/web/$file" "$2" 2>/dev/null
EOF
	chmod +x "$root/bin/curl"
	packages_tree "$root/tree"
	conf=$root/tree/sources.conf
	# With a comment, as the real file has.
	{
		echo '# The releases.'
		cat "$test_dir/sources.conf"
	} >"$conf"
	# shellcheck source=packages/sources.conf
	. "$conf"
	new_dock=$(printf '%064d' 1) new_topbar=$(printf '%064d' 2) new_theme=$(printf '%064d' 3) other=$(printf '%064d' 4)
	new_tiling=$(printf '%064d' 5)
	# release NAME TAG ARCHIVE SHA256: what GitHub says of the latest release of NAME, which has another file too.
	release() {
		jq -n --arg tag "$2" --arg archive "$3" --arg sha "$4" '{tag_name: $tag, assets: [
			{name: "notes.txt", digest: ("sha256:" + ("f" * 64))}, {name: $archive, digest: ("sha256:" + $sha)}]}' \
			>"$root/web/$1.json"
	}
	# usb_release SHELL VERSION: what extensions.gnome.org says of True USB Write Progress, with an older one for GNOME
	# Shell 50 and a newer one for 52.
	usb_release() {
		jq -n --arg shell "$1" --argjson version "$2" '{version: null, shell_version_map: ({"50": {version: 88},
			"52": {version: 99}} + {($shell): {version: $version}})}' >"$root/web/usb.json"
	}
	# run [check]: the script for that tree, with that curl, and with the token $token where there is one.
	run() {
		MOCK=$root PATH=$root/bin:$PATH TARE_PACKAGES_DIR=$root/tree GH_TOKEN=$token packages/pins.sh "$@"
	}
	# The dock is its latest release, and the top bar, the window tiling and the theme are not.
	release tare-dock "v$dock_stand_in" tare-dock@tare-os.zip "$dock_sha256"
	release tare-topbar v9.2.1 tare-topbar@tare-os.zip "$new_topbar"
	release tare-tiling v9.9.1 "$tiling.zip" "$new_tiling"
	release tare-theme v9.4.0 tare-theme-9.4.0.tar.gz "$new_theme"
	# Nor is True USB Write Progress the latest for the GNOME Shell that the file names, 51.
	usb_release 51 97
	echo 'the zip of 97' >"$root/web/usb.zip"
	new_usb=$(checksum "$root/web/usb.zip")
	# The store is its latest release too, and so are the task switcher, Git Accounts and actionlint, in every case below.
	release tare-task-switcher "v$switcher_stand_in" "$switcher.zip" "$task_switcher_sha256"
	release tare-store "v$store_stand_in" "tare-store-$store_stand_in.tar.xz" "$store_sha256"
	release tare-git-accounts "v$accounts_stand_in" "tare-git-accounts-$accounts_stand_in.tar.xz" "$git_accounts_sha256"
	release actionlint "v$actionlint_stand_in" "actionlint_${actionlint_stand_in}_linux_amd64.tar.gz" "$actionlint_sha256"
	before=$(<"$conf")
	# The check says which, and writes nothing.
	if run check >"$root/out" 2>"$root/err"; then return 1; fi
	diff -u <(printf 'pins: %s\n' "tare-topbar is pinned at $topbar_stand_in, and its latest release is 9.2.1." \
		"tare-tiling is pinned at $tiling_stand_in, and its latest release is 9.9.1." \
		"true-usb-progress is pinned at $usb_stand_in, and its latest release is 97." \
		"tare-theme is pinned at $theme_stand_in, and its latest release is 9.4.0." \
		'packages/sources.conf does not pin the latest releases: make pins') "$root/err"
	[[ ! -s $root/out && $(<"$conf") == "$before" ]]
	# It asks of each, once, downloads nothing, and without a token it sends no header from its input.
	diff -u <(
		printf "$api/%s/releases/latest\n" tare-OS/tare-dock tare-OS/tare-topbar tare-OS/tare-task-switcher tare-OS/tare-tiling
		printf "$info%s\n" "$usb"
		printf "$api/%s/releases/latest\n" tare-OS/tare-theme tare-OS/tare-store tare-OS/tare-git-accounts rhysd/actionlint
	) <(sed 's/.* //' "$root/asked")
	if grep -Fq -- '@-' "$root/asked"; then return 1; fi
	# Without check it writes the four, says so, and leaves the rest of the file. It downloads the one zip, once.
	: >"$root/asked"
	run >"$root/out" 2>"$root/err"
	diff -u <(printf '%s\n' "tare-topbar: $topbar_stand_in to 9.2.1" "tare-tiling: $tiling_stand_in to 9.9.1" \
		"true-usb-progress: $usb_stand_in to 97" \
		"tare-theme: $theme_stand_in to 9.4.0") "$root/out"
	[[ ! -s $root/err ]]
	diff -u <(printf '%s\n' '# The releases.' "dock_version=$dock_stand_in" "dock_sha256=$dock_sha256" \
		topbar_version=9.2.1 "topbar_sha256=$new_topbar" \
		"task_switcher_version=$switcher_stand_in" "task_switcher_sha256=$task_switcher_sha256" tiling_version=9.9.1 "tiling_sha256=$new_tiling" \
		shell_version=51 usb_version=97 "usb_sha256=$new_usb" theme_version=9.4.0 "theme_sha256=$new_theme" \
		"store_version=$store_stand_in" "store_sha256=$store_sha256" \
		"git_accounts_version=$accounts_stand_in" "git_accounts_sha256=$git_accounts_sha256" \
		"actionlint_version=$actionlint_stand_in" "actionlint_sha256=$actionlint_sha256") "$conf"
	[[ $(sed 's/.* //' "$root/asked" | grep -Fcx "$zip") == 1 && $(grep -Fc 'format=zip' "$root/asked") == 1 ]]
	# Then the check passes, and a second run has nothing to write.
	run check >"$root/out" 2>"$root/err"
	[[ ! -s $root/out && ! -s $root/err ]]
	before=$(<"$conf")
	run >"$root/out" 2>"$root/err"
	diff -u <(echo 'packages/sources.conf pins the latest releases already.') "$root/out"
	[[ ! -s $root/err && $(<"$conf") == "$before" ]]

	# A token goes to curl for GitHub alone, on its input, and never as an argument, which every user of the computer can read.
	rm "$root/asked"
	token='secret-of-the-test'
	run check
	token=''
	diff -u <(echo 'Authorization: Bearer secret-of-the-test') "$root/header"
	[[ $(grep -Fc -- '-H @-' "$root/asked") == 8 ]]
	if grep -Fq secret-of-the-test "$root/asked"; then return 1; fi
	if grep -F extensions.gnome.org "$root/asked" | grep_all -F -- '@-'; then return 1; fi

	# stops MESSAGE: neither the script nor its check takes what GitHub says now: MESSAGE is the last each says, and
	# the file stays as it was.
	stopped() {
		local message=$1 before
		shift
		before=$(<"$conf")
		if run "$@" >"$root/out" 2>"$root/err"; then return 1; fi
		diff -u <(echo "pins: $message") <(tail -n 1 "$root/err")
		[[ ! -s $root/out && $(<"$conf") == "$before" ]]
	}
	stops() {
		stopped "$1"
		stopped "$1" check
	}
	# No answer for the theme: the newer dock, which comes first, is not written either.
	release tare-dock v9.1.1 tare-dock@tare-os.zip "$new_dock"
	mv "$root/web/tare-theme.json" "$root/kept.json"
	stops 'Unable to read the latest release of tare-theme.'
	# An answer that is not GitHub's.
	echo 'not JSON' >"$root/web/tare-theme.json"
	stops 'Unable to read the latest release of tare-theme.'
	# A tag that is no version.
	release tare-theme nightly tare-theme-9.4.0.tar.gz "$new_theme"
	stops "The latest release of tare-theme has the tag 'nightly', which is not a version such as v1.2.0."
	# A release without its archive, here with the one of the version before, and one whose archive has no SHA-256.
	release tare-theme v9.5.0 tare-theme-9.4.0.tar.gz "$new_theme"
	stops 'GitHub gives no SHA-256 for tare-theme-9.5.0.tar.gz of tare-theme 9.5.0.'
	release tare-theme v9.5.0 tare-theme-9.5.0.tar.gz ''
	stops 'GitHub gives no SHA-256 for tare-theme-9.5.0.tar.gz of tare-theme 9.5.0.'
	mv "$root/kept.json" "$root/web/tare-theme.json"
	# The pinned version with another archive than the pinned one: a release's archive does not change.
	release tare-topbar v9.2.1 tare-topbar@tare-os.zip "$other"
	stops "tare-topbar 9.2.1 is pinned with another SHA-256 than GitHub gives for tare-topbar@tare-os.zip."
	release tare-topbar v9.2.1 tare-topbar@tare-os.zip "$new_topbar"
	# True USB Write Progress: no answer, none for that GNOME Shell, and a newer one whose zip does not download.
	mv "$root/web/usb.json" "$root/kept.json"
	stops 'Unable to read the latest release of true-usb-progress.'
	usb_release 53 98
	stops 'extensions.gnome.org has no version of true-usb-progress for GNOME Shell 51, which shell_version names.'
	usb_release 51 98
	mv "$root/web/usb.zip" "$root/kept.zip"
	stopped 'Unable to download true-usb-progress 98.'
	mv "$root/kept.zip" "$root/web/usb.zip"
	mv "$root/kept.json" "$root/web/usb.json"
	# A file that does not pin one of them.
	sed -i '/^theme_/d' "$conf"
	stops 'packages/sources.conf does not pin tare-theme.'

	# make pins runs it, and a release's pull request, which comes from a branch dev/v, has to pass its check.
	# Read to its end: make fails where grep -q leaves before its last line.
	make -n pins | grep_all -Fx packages/pins.sh
	grep -Fqx "    if: github.event_name == 'pull_request' && startsWith(github.head_ref, 'dev/v')" .github/workflows/check.yml
	grep -Fqx '        run: packages/pins.sh check' .github/workflows/check.yml
	pass "The pins: the latest dock, top bar, task switcher, window tiling and theme written by make pins, and a release stopped at an older one"
}

# apt_in DIR ARGUMENT...: apt on the system in DIR, which apt.conf there describes, and with none of this computer's
# settings. A warning is a failure too: it is all that apt says of an index it does not take.
apt_in() {
	local dir=$1
	shift
	APT_CONFIG=$dir/apt.conf LC_ALL=C apt "$@" 2>"$dir/err"
	if grep -E '^(E|W|Error|Warning): ' "$dir/err" >&2; then return 1; fi
}

# signing_key NAME MADE TIME: a key as Tare's will be, in GNUPGHOME, and its fingerprint: a main key that only
# certifies and a signing subkey, both made on the date MADE; the subkey is valid for TIME.
signing_key() {
	local fingerprint made
	made=$(date -u -d "$2" +%Y%m%dT%H%M%S)
	test_gpg --faked-system-time "$made" --quick-gen-key "$1 <$1@tare.test>" ed25519 cert 5y
	fingerprint=$(gpg --with-colons --list-keys "$1@tare.test" | awk -F: '$1 == "fpr" {print $10; exit}')
	test_gpg --faked-system-time "$made" --quick-add-key "$fingerprint" ed25519 sign "$3"
	printf '%s\n' "$fingerprint"
}

# test_gpg ARGUMENT...: gpg with nobody at it, for keys without a passphrase. What it says is shown when it fails.
test_gpg() {
	if ! gpg --passphrase '' "$@" 2>"$GNUPGHOME/err"; then
		cat "$GNUPGHOME/err" >&2
		return 1
	fi
}

# keyring_debs DIR KEY: in DIR, the tare-archive-keyring package of $debs with that key of GNUPGHOME in place of its
# own, under the name it has in a release.
keyring_debs() {
	local dir=$1
	mkdir "$dir"
	dpkg-deb -R "$debs"/tare-archive-keyring_*.deb "$dir/tree"
	gpg --export "$2" >"$dir/tree/usr/share/keyrings/tare-archive-keyring.gpg"
	dpkg-deb --root-owner-group -b "$dir/tree" "$dir/tare-archive-keyring.deb" >/dev/null
	rm -r "${dir:?}/tree"
}

# signed_site DIR KEY [OPTION...]: $root/site in DIR, with its index signed anew by that key alone.
signed_site() {
	local dir=$1/dists/tare key=$2
	shift 2
	cp -R "$root/site" "${dir%/dists/*}"
	rm "$dir/InRelease" "$dir/Release.gpg"
	test_gpg "$@" -u "$key" --clearsign -o "$dir/InRelease" "$dir/Release"
	test_gpg "$@" -u "$key" --armor --detach-sign -o "$dir/Release.gpg" "$dir/Release"
}

# refused WORDS COMMAND...: that the command fails and says why in one line, which has the words. It is in $root/err.
refused() {
	local wanted=$1
	shift
	if "$@" >"$root/err" 2>&1; then return 1; fi
	[[ $(wc -l <"$root/err") == 1 ]]
	grep -Fq "$wanted" "$root/err"
}

# changed_site: $root/site anew in $root/changed, for a test to change something in it.
changed_site() {
	rm -rf "${root:?}/changed"
	cp -R "$root/site" "$root/changed"
}

# holds_secret HEX FILE...: the files that have those bytes, as they are or written in hexadecimal, as in GnuPG's own
# key files.
holds_secret() {
	local hex=$1 file
	shift
	for file; do
		if [[ $({ od -An -v -tx1 "$file" | tr -d ' \n' && echo && tr -d ' \n' <"$file"; } | grep -aciF "$hex" || true) != 0 ]]; then
			printf '%s\n' "$file"
		fi
	done
}

# The repository: an index that apt takes from the key alone, signed with a secret that goes nowhere else, and the
# check that comes before a release.
test_packages_repository() {
	local root="$test_dir/packages-repository" debs older_debs good short other renewed subkeys secret file time pid
	local release hashes secret_hex leaks packages=main/binary-amd64/Packages
	# Every key here is one made for this test, in a GNUPGHOME of the test's.
	local -x GNUPGHOME=$root/gnupg HOME=$root/home TMPDIR=$root/tmp
	debs=$root/debs older_debs=$test_dir/packages release=$root/site/dists/tare/Release
	mkdir -p "$root/none" "$root/bin" "$root/reversed" "$HOME" "$TMPDIR"
	mkdir -m 700 "$GNUPGHOME"
	printf '%s\n' batch quiet 'trust-model always' >"$GNUPGHOME/gpg.conf"
	build_packages
	good=$(signing_key good now 2y)
	short=$(signing_key short now 60d)
	other=$(signing_key other now 2y)
	secret=$(gpg --armor --export-secret-subkeys "$good")
	# The lines of the secret key, none of which may turn up anywhere.
	grep -E '^[A-Za-z0-9+/=]{40,}$' <<<"$secret" >"$root/secret-lines"
	[[ -s $root/secret-lines ]]
	# And its bytes, but for the first few, which gpg may leave out when they are zeros: from the signing subkey's file in
	# GNUPGHOME. That file and an export that is not armored show that holds_secret finds them in either form.
	file=$(gpg --with-colons --with-keygrip --list-secret-keys "$good" | awk -F: '$1 == "ssb" {on = 1} $1 == "grp" && on {print $10}')
	file=$GNUPGHOME/private-keys-v1.d/$file.key
	secret_hex=$(tr -d ' \n' <"$file" | sed 's/.*(d#\([0-9A-F]*\)#.*/\1/')
	secret_hex=${secret_hex: -48}
	[[ $secret_hex =~ ^[0-9A-F]{48}$ ]]
	gpg --export-secret-subkeys "$good" >"$root/secret.gpg"
	[[ $(holds_secret "$secret_hex" "$file" "$root/secret-lines" "$root/secret.gpg") == "$file"$'\n'"$root/secret.gpg" ]]
	packages_tree "$root/tree"
	gpg --armor --export "$good" >"$root/tree/keyring/tare-archive-keyring.asc"
	gpg --export "$good" >"$root/key.gpg"
	sed -i 's/^address=.*/address=apt.tare.test/' "$root/tree/repository.conf"
	TARE_PACKAGES_DIR="$root/tree" packages/build.sh 0.1.1 "$debs" >/dev/null

	# With no packages: a signed index that apt takes.
	TARE_SIGNING_KEY=$secret packages/repository.sh index "$root/none" "$root/site" >"$root/out" 2>&1
	gpgv --keyring "$root/key.gpg" "$root/site/dists/tare/InRelease" 2>/dev/null
	[[ -e $root/site/dists/tare/main/binary-amd64/Packages && ! -s $root/site/dists/tare/main/binary-amd64/Packages ]]
	packages/repository.sh verify "$root/site" "$debs"
	# A system with version 0.1.0~test of the packages, and the apt source and the key of the new ones.
	dpkg-deb -x "$debs"/tare-archive-keyring_*.deb "$root/fs"
	mkdir -p "$root/apt/etc/apt/sources.list.d" "$root/apt/etc/apt/preferences.d" "$root/apt/var/lib/apt/lists/partial" \
		"$root/apt/var/cache/apt/archives/partial"
	sed "s|^URIs:.*|URIs: file://$root/site|; s|^Signed-By: |&$root/fs|" "$root/fs/etc/apt/sources.list.d/tare.sources" \
		>"$root/apt/etc/apt/sources.list.d/tare.sources"
	for file in "$older_debs"/*.deb; do
		printf 'Status: install ok installed\n'
		dpkg-deb -f "$file"
		echo
	done >"$root/apt/status"
	printf '%s\n' "Dir \"$root/apt\";" "Dir::State::status \"$root/apt/status\";" 'Dir::Etc::parts "/dev/null";' \
		'Dir::Etc::main "/dev/null";' 'APT::Architecture "amd64";' 'APT::Architectures "amd64";' \
		'Acquire::Languages "none";' >"$root/apt/apt.conf"
	apt_in "$root/apt" update >/dev/null
	apt_in "$root/apt" list --upgradable >"$root/upgradable"
	if grep 'tare-' "$root/upgradable"; then return 1; fi

	# With the packages, in place of what the site had.
	TARE_SIGNING_KEY=$secret packages/repository.sh index "$debs" "$root/site" >>"$root/out" 2>&1
	gpgv --keyring "$root/key.gpg" "$root/site/dists/tare/InRelease" 2>/dev/null
	gpgv --keyring "$root/key.gpg" "$root/site/dists/tare/Release.gpg" "$release" 2>/dev/null
	# These sixteen files and no other.
	diff -u <(printf '%s\n' dists/tare/InRelease dists/tare/Release dists/tare/Release.gpg "dists/tare/$packages" \
		"dists/tare/$packages.gz" "pool/main/actionlint_$actionlint_stand_in~tare0.1.1_amd64.deb" \
		"pool/main/gnome-shell-extension-tare-dock_$dock_stand_in+tare0.1.1_all.deb" \
		"pool/main/gnome-shell-extension-tare-task-switcher_$switcher_stand_in+tare0.1.1_all.deb" \
		"pool/main/gnome-shell-extension-tare-tiling_$tiling_stand_in+tare0.1.1_all.deb" \
		"pool/main/gnome-shell-extension-tare-topbar_$topbar_stand_in+tare0.1.1_all.deb" \
		pool/main/tare-archive-keyring_0.1.1_all.deb pool/main/tare-branding_0.1.1_all.deb \
		pool/main/tare-desktop-settings_0.1.1_all.deb pool/main/tare-nvidia-driver_0.1.1_amd64.deb \
		pool/main/tare-release_0.1.1_all.deb "pool/main/tare-theme_$theme_stand_in+tare0.1.1_all.deb") \
		<(find "$root/site" -type f -printf '%P\n' | LC_ALL=C sort)
	diff -u <(printf '%s\n' 'Architectures: amd64' 'Codename: tare' 'Components: main' 'Label: Tare' 'Origin: Tare' \
		'Suite: tare') <(grep '^[A-Z][a-z-]*: ' "$release" | grep -v '^Date: ' | LC_ALL=C sort)
	if grep -q '^Valid-Until' "$release"; then return 1; fi
	hashes=$(awk '/^[^ ]/ {on = $1 == "SHA256:"} on && NF == 3 {print $1, $2, $3}' "$release")
	for file in main/binary-amd64/Packages main/binary-amd64/Packages.gz; do
		grep -Fqx "$(sha256sum <"$root/site/dists/tare/$file" | cut -d ' ' -f 1) $(stat -c %s "$root/site/dists/tare/$file") $file" \
			<<<"$hashes"
	done
	[[ $(wc -l <<<"$hashes") == 2 ]]
	cmp <(gzip -dc "$root/site/dists/tare/main/binary-amd64/Packages.gz") "$root/site/dists/tare/main/binary-amd64/Packages"
	# apt, on the system that has 0.1.0~test, sees 0.1.1 in the repository as an update, from that key alone: of all
	# ten, five of them with their own version before Tare's: the three that are compiled are not among these.
	apt_in "$root/apt" update >/dev/null
	apt_in "$root/apt" list --upgradable >"$root/upgradable"
	# Five have Tare's version alone, NVIDIA's driver among them.
	[[ $(grep -c '^tare-[a-z-]*/.* 0\.1\.1 ' "$root/upgradable") == 5 ]]
	[[ $(grep -c '^\(gnome-shell-extension-tare-[a-z]*\|tare-theme\)/.* 9\.[123]\.0+tare0\.1\.1 ' "$root/upgradable") == 3 ]]
	# The same packages, whatever order their folder has them in, give the same index but for its date.
	for file in $(cd "$debs" && ls -r); do
		cp "$debs/$file" "$root/reversed/"
	done
	TARE_SIGNING_KEY=$secret packages/repository.sh index "$root/reversed" "$root/again" >>"$root/out" 2>&1
	cmp "$root/site/dists/tare/main/binary-amd64/Packages" "$root/again/dists/tare/main/binary-amd64/Packages"
	diff -u <(grep -v '^Date: ' "$release") <(grep -v '^Date: ' "$root/again/dists/tare/Release")

	# The check passes, and verify on the folder, with the packages' names as a release has them too.
	TARE_REPOSITORY_URL=file://$root/site packages/repository.sh check "$debs" >>"$root/out" 2>&1
	packages/repository.sh verify "$root/site" "$debs" >>"$root/out" 2>&1
	[[ ! -s $root/out ]]
	keyring_debs "$root/good-debs" "$good"
	packages/repository.sh verify "$root/site" "$root/good-debs"
	# It refuses a placeholder, no package, no index, another key's signature, and a key with 60 days left; each
	# with one line.
	mkdir "$root/placeholder-debs"
	dpkg-deb -R "$debs"/tare-archive-keyring_*.deb "$root/placeholder"
	sed -i 's/apt\.tare\.test/apt.example.org/' "$root/placeholder/etc/apt/sources.list.d/tare.sources"
	dpkg-deb --root-owner-group -b "$root/placeholder" "$root/placeholder-debs/tare-archive-keyring.deb" >/dev/null
	refused 'apt.example.org is a placeholder' packages/repository.sh check "$root/placeholder-debs"
	refused 'does not have one tare-archive-keyring package' packages/repository.sh check "$root/none"
	TARE_REPOSITORY_URL=file://$root/missing refused 'Unable to download' packages/repository.sh check "$debs"
	signed_site "$root/other-site" "$other"
	# apt does not take that one either.
	sed -i "s|^URIs:.*|URIs: file://$root/other-site|" "$root/apt/etc/apt/sources.list.d/tare.sources"
	if apt_in "$root/apt" update >/dev/null 2>"$root/err"; then return 1; fi
	grep -q 'signature\|not signed' "$root/err"
	TARE_REPOSITORY_URL=file://$root/other-site refused 'is not signed by' packages/repository.sh check "$debs"
	refused 'is not signed by' packages/repository.sh verify "$root/other-site" "$debs"
	keyring_debs "$root/short-debs" "$short"
	TARE_REPOSITORY_URL=file://$root/site refused ' days left' packages/repository.sh check "$root/short-debs"
	# An index changed after it was signed, and a folder where only Release.gpg is another key's.
	changed_site
	sed -i 's/^Origin: Tare$/Origin: Other/' "$root/changed/dists/tare/InRelease"
	refused 'InRelease is not signed by' packages/repository.sh verify "$root/changed" "$debs"
	changed_site
	cp "$root/other-site/dists/tare/Release.gpg" "$root/changed/dists/tare/"
	refused 'Release is not signed by' packages/repository.sh verify "$root/changed" "$debs"
	# A good signature by the key, but of another text than Release's.
	changed_site
	sed 's/^Origin: Tare$/Origin: Other/' "$release" >"$root/other-release"
	test_gpg --yes -u "$good" --clearsign -o "$root/changed/dists/tare/InRelease" "$root/other-release"
	refused 'InRelease does not have the text of Release' packages/repository.sh verify "$root/changed" "$debs"
	TARE_REPOSITORY_URL=file://$root/changed refused 'InRelease does not have the text of Release' \
		packages/repository.sh check "$debs"
	# Text before or after the signed block, two blocks, and a signed message that is not clear-signed. gpgv takes them.
	test_gpg -u "$good" --sign -o "$root/binary" "$release"
	test_gpg -u "$good" --armor --sign -o "$root/armored" "$release"
	{ echo 'Origin: Other' && cat "$root/site/dists/tare/InRelease"; } >"$root/before-block"
	{ cat "$root/site/dists/tare/InRelease" && echo 'Origin: Other'; } >"$root/after-block"
	for file in before-block after-block binary armored; do
		changed_site
		cp "$root/$file" "$root/changed/dists/tare/InRelease"
		gpgv --keyring "$root/key.gpg" "$root/changed/dists/tare/InRelease" 2>/dev/null
		refused 'InRelease is not one clear-signed block' packages/repository.sh verify "$root/changed" "$debs"
		TARE_REPOSITORY_URL=file://$root/changed refused 'InRelease is not one clear-signed block' \
			packages/repository.sh check "$debs"
	done
	# A file of the index and a package that changed after they were listed, in size or only in what they say, or are
	# gone.
	for file in "dists/tare/$packages" "dists/tare/$packages.gz" pool/main/tare-branding_0.1.1_all.deb; do
		changed_site
		echo >>"$root/changed/$file"
		refused "$file is not the file that" packages/repository.sh verify "$root/changed" "$debs"
		changed_site
		printf 'x' | dd of="$root/changed/$file" bs=1 seek=20 conv=notrunc status=none
		[[ $(stat -c %s "$root/changed/$file") == "$(stat -c %s "$root/site/$file")" ]]
		refused "$file is not the file that" packages/repository.sh verify "$root/changed" "$debs"
		rm "$root/changed/$file"
		refused "$file is missing" packages/repository.sh verify "$root/changed" "$debs"
	done

	# A key that was renewed: one signing subkey ended a year ago, one has 60 days left, one is revoked, and one comes
	# after them. That last one is enough, but gpgv ends with 0 for a signature by any of the four.
	time=$(date -u -d '2 years ago' +%Y%m%dT%H%M%S)
	renewed=$(signing_key renewed '2 years ago' 1y)
	for file in 60d 2y 2y; do
		test_gpg --quick-add-key "$renewed" ed25519 sign "$file"
	done
	mapfile -t subkeys < <(gpg --with-colons --list-keys "$renewed" | awk -F: '$1 == "fpr" {print $10}')
	((${#subkeys[@]} == 5))
	signed_site "$root/expired-site" "${subkeys[1]}!" --faked-system-time "$time"
	signed_site "$root/ending-site" "${subkeys[2]}!"
	signed_site "$root/revoked-site" "${subkeys[3]}!"
	signed_site "$root/renewed-site" "${subkeys[4]}!"
	printf '%s\n' 'key 3' revkey y 1 '' y save |
		test_gpg --no-tty --command-fd 0 --edit-key "$renewed" >/dev/null
	[[ $(gpg --with-colons --list-keys "$renewed" | awk -F: '$1 == "sub" {printf "%s", $2}') == e-r- ]]
	keyring_debs "$root/renewed-debs" "$renewed"
	gpg --export "$renewed" >"$root/renewed.gpg"
	for file in expired revoked; do
		gpgv --keyring "$root/renewed.gpg" "$root/$file-site/dists/tare/InRelease" 2>/dev/null
		refused 'is not signed by' packages/repository.sh verify "$root/$file-site" "$root/renewed-debs"
		TARE_REPOSITORY_URL=file://$root/$file-site refused 'is not signed by' \
			packages/repository.sh check "$root/renewed-debs"
	done
	for file in ending renewed; do
		packages/repository.sh verify "$root/$file-site" "$root/renewed-debs"
		TARE_REPOSITORY_URL=file://$root/$file-site packages/repository.sh check "$root/renewed-debs"
	done
	# A main key without its signing subkey.
	test_gpg --quick-gen-key 'main <main@tare.test>' ed25519 cert 5y
	keyring_debs "$root/main-debs" main@tare.test
	TARE_REPOSITORY_URL=file://$root/site refused 'no signing subkey' packages/repository.sh check "$root/main-debs"

	# The secret key is given to gpg alone, on its standard input. A gpg that writes down how each is called sees it
	# neither among the arguments nor in the environment; it can also wait where the index is signed.
	# shellcheck disable=SC2016
	printf '%s\n' '#!/bin/sh' '{ printf "%s\n" "$@"; env; } >>"$MOCK/calls"' 'case " $* " in' '*" --clearsign "*)' \
		'	gpgconf --list-dirs socketdir >"$MOCK/sockets"' '	stat -c %a "$GNUPGHOME" >"$MOCK/mode"' \
		'	[ -z "$MOCK_WAIT" ] || { echo $$ >"$MOCK/waiting"; exec sleep 60; }' '	;;' 'esac' \
		"exec $(type -P gpg) \"\$@\"" >"$root/bin/gpg"
	chmod +x "$root/bin/gpg"
	MOCK=$root MOCK_WAIT='' PATH="$root/bin:$PATH" TARE_SIGNING_KEY=$secret \
		packages/repository.sh index "$debs" "$root/again" >>"$root/out" 2>&1
	[[ $(<"$root/mode") == 700 ]]
	grep -Fqx -e --import "$root/calls"
	# It was at work in a GNUPGHOME of its own, not in the one it was called with, which is this test's.
	[[ $(<"$root/sockets") != "$(gpgconf --list-dirs socketdir)" ]]
	[[ ! -e $(<"$root/sockets") ]]
	# Nothing of the script's own is left, whether it ends well, fails or is stopped, and what was in the folder stays
	# as it was when it does not end well.
	[[ -z $(ls -A "$TMPDIR") ]]
	cp "$root/again/dists/tare/InRelease" "$root/before"
	refused 'TARE_SIGNING_KEY is not set' packages/repository.sh index "$debs" "$root/again"
	TARE_SIGNING_KEY=${secret:0:300} refused 'TARE_SIGNING_KEY has no key that gpg can read' \
		packages/repository.sh index "$debs" "$root/again"
	if grep -Fqf "$root/secret-lines" "$root/err"; then return 1; fi
	# With the main key's secret too, which is never to be on GitHub.
	TARE_SIGNING_KEY=$(gpg --armor --export-secret-keys "$good") refused "TARE_SIGNING_KEY has the main key's secret" \
		packages/repository.sh index "$debs" "$root/again"
	# The public key by mistake.
	TARE_SIGNING_KEY=$(gpg --armor --export "$good") refused 'Unable to sign the index' \
		packages/repository.sh index "$debs" "$root/again"
	TARE_SIGNING_KEY=$secret refused 'is not a folder' packages/repository.sh index "$root/missing" "$root/again"
	refused 'usage:' packages/repository.sh
	MOCK=$root MOCK_WAIT=1 PATH="$root/bin:$PATH" TARE_SIGNING_KEY=$secret \
		packages/repository.sh index "$debs" "$root/again" >>"$root/out" 2>&1 &
	pid=$!
	for ((time = 0; time < 200; time++)); do
		[[ ! -s $root/waiting ]] || break
		sleep 0.1
	done
	kill -TERM "$pid"
	if wait "$pid" 2>/dev/null; then return 1; fi
	kill "$(<"$root/waiting")"
	[[ -z $(ls -A "$TMPDIR") ]]
	[[ ! -e $(<"$root/sockets") ]]
	cmp "$root/before" "$root/again/dists/tare/InRelease"
	# Traced, it does not show the key either.
	TARE_SIGNING_KEY=$secret env SHELLOPTS=xtrace packages/repository.sh index "$debs" "$root/again" >"$root/traced" 2>&1
	TARE_SIGNING_KEY=$secret bash -x packages/repository.sh index "$debs" "$root/again" >"$root/traced-too" 2>&1
	grep -Fqx '+ set +x +a' "$root/traced"
	grep -Fqx '+ set +x +a' "$root/traced-too"
	# Nor does a program that it runs before gpg get the key, where the caller has every variable exported: a mktemp that
	# writes down its environment.
	mkdir "$root/exported"
	# shellcheck disable=SC2016
	printf '%s\n' '#!/bin/sh' 'env >>"$MOCK/environment"' "exec $(type -P mktemp) \"\$@\"" >"$root/exported/mktemp"
	chmod +x "$root/exported/mktemp"
	MOCK=$root PATH="$root/exported:$PATH" TARE_SIGNING_KEY=$secret env SHELLOPTS=allexport \
		packages/repository.sh index "$debs" "$root/again" >>"$root/out" 2>&1
	grep -Fqx "MOCK=$root" "$root/environment"
	if grep -Fqf "$root/secret-lines" "$root/environment"; then return 1; fi
	# The secret key never reaches a file of the site, the output or a program's arguments, in any form, and nothing was
	# made in the HOME that the script was given.
	mapfile -d '' -t leaks < <(find "$root/site" "$root/again" "$root/out" "$root/calls" "$root/traced" "$root/traced-too" \
		-type f -print0)
	((${#leaks[@]} == 36))
	if grep -lF 'PRIVATE KEY' "${leaks[@]}"; then return 1; fi
	if grep -lFf "$root/secret-lines" "${leaks[@]}"; then return 1; fi
	if grep -laF '(private-key' "${leaks[@]}"; then return 1; fi
	[[ -z $(holds_secret "$secret_hex" "${leaks[@]}") ]]
	[[ ! -s $root/out && -z $(ls -A "$HOME") ]]
	pass "Tare's apt repository: an index that apt takes from its key alone, a secret that stays one, and the release check"
}
