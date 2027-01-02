#!/usr/bin/env bash
# Tare: build Tare's own Debian packages, those of debian/control beside this script, all from one source and with
# one version.
#
# Usage: packages/build.sh VERSION OUT_DIR
#   VERSION  digits first, then digits, small letters and . ~ +, such as 0.1.0 or 0.1.0~rc.1
#   OUT_DIR  the folder to write NAME_VERSION_ARCHITECTURE.deb to, for each package; it is made if it is missing
# The build works on a copy, in a temporary folder, of packages/, logos/ and installers/install.sh. There it fills
# the @WORDS@ of every file that ends in .in, from repository.conf, and writes debian/changelog. The date is
# SOURCE_DATE_EPOCH, or else the commit's, so that a build can be repeated.
# The apt source is turned on, with its key (keyring/tare-archive-keyring.asc), once there are both a key and an
# address: one under example.org is a placeholder. Until then it is turned off and the package has no key. A key file
# that is not one whole public key, or that has a secret one, stops the build.
# tare-branding's pictures are made here from logos/: the mark under Debian's names for its logos, and the emblems.
# TARE_PACKAGES_DIR=DIR takes that folder in place of packages/.
# Needs dh (debhelper), dpkg-buildpackage (dpkg-dev), rsvg-convert (librsvg2-bin), gpg for the key, and git
# for the commit's date.
set -euo pipefail
export LC_ALL=C

fail() {
	printf 'build: %s\n' "$1" >&2
	exit 1
}
# Each step that takes a while says what it does as it starts, and each package is named once it is written: on standard
# output, also from a function whose own output is a value. What stops the build is on standard error.
exec 3>&1
stage() {
	printf 'build: %s...\n' "$1" >&3
}

(($# == 2)) && [[ -n $2 ]] || fail "usage: $0 VERSION OUT_DIR"
readonly version=$1 out_dir=$2
[[ $version =~ ^[0-9][0-9a-z.~+]*$ ]] || fail "Not a version for a package: '$version'."
command -v dh >/dev/null || fail 'debhelper is required: make setup'
command -v rsvg-convert >/dev/null || fail 'librsvg2-bin is required: make setup'
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
packages=${TARE_PACKAGES_DIR:-$repo/packages}
date=${SOURCE_DATE_EPOCH:-$(git -C "$repo" log -1 --format=%ct)} ||
	fail 'No date for the packages: this is not a git clone, and SOURCE_DATE_EPOCH is not set.'
# shellcheck source=repository.conf
. "$packages/repository.conf"

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
source=$work/source
mkdir -p "$source/installers"
cp -R -- "$packages/." "$source/"
cp -R -- "$repo/logos" "$source/logos"
cp -- "$repo/installers/install.sh" "$source/installers/"

# The key is looked at also while the address is a placeholder. A key that is cut short makes gpg fail; the file's last
# line tells when it was cut between two of its parts. For a secret key gpg starts its agent, whose sockets are not in
# the temporary folder.
if [[ -e $source/keyring/tare-archive-keyring.asc ]]; then
	key=keyring/tare-archive-keyring.asc whole=yes
	mkdir -m 700 "$work/gnupg"
	keys=$(gpg --homedir "$work/gnupg" --batch --with-colons --show-keys "$source/$key" 2>/dev/null) || whole=no
	gpgconf --homedir "$work/gnupg" --kill all 2>/dev/null || true
	gpgconf --homedir "$work/gnupg" --remove-socketdir 2>/dev/null || true
	if grep -Eq '^(sec|ssb):' <<<"$keys"; then
		fail "$key has a secret key: only the public one is for the package."
	fi
	if [[ $whole == no ]] || ! grep -q '^pub:' <<<"$keys" ||
		! grep -Fqx -e '-----END PGP PUBLIC KEY BLOCK-----' "$source/$key"; then
		fail "$key is not a whole public key."
	fi
	# apt would trust each of them.
	[[ $(grep -c '^pub:' <<<"$keys") == 1 ]] || fail "$key has more than one key: only Tare's is for the package."
fi

# The dock, the top bar, the task switcher, the window tiling, True USB Write Progress, the theme and actionlint: each the release that sources.conf pins, by
# the SHA-256 of its archive. take NAME FILE ADDRESS SHA256 gives the archive's path. It is kept in TARE_SOURCES under FILE, which has its
# version, and downloaded only where it is not there. One that is there with another checksum stops the build, and
# stays as it is.
# shellcheck source=sources.conf
. "$packages/sources.conf"
sources=${TARE_SOURCES:-$work/sources}
mkdir -p -- "$sources"
take() {
	local file=$sources/$2
	if [[ ! -e $file ]]; then
		command -v curl >/dev/null || fail "curl is required to download $3: make setup"
		stage "Downloading $3"
		curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --retry-all-errors -o "$file.part" "$3" ||
			fail "Unable to download $3."
		[[ $(sha256sum <"$file.part") == "$4  -" ]] || {
			rm -f -- "$file.part"
			fail "$3 does not have the SHA-256 checksum that packages/sources.conf pins for $1."
		}
		mv -- "$file.part" "$file"
	fi
	[[ $(sha256sum <"$file") == "$4  -" ]] ||
		fail "$file does not have the SHA-256 checksum that packages/sources.conf pins for $1: it is not used."
	printf '%s\n' "$file"
}
# extension NAME UUID VERSION SHA256 ADDRESS: the zip of the release, which is at ADDRESS, unpacked as GNOME Shell will
# find it. The zip must be the extension and the version it is taken for: its version-name, or its version, a number,
# where it has no name for it. Its settings schema is compiled here, with the defaults beside it: an extension from a
# zip gets that from the tool that installs it, and one from a package from nobody. One with no settings has no schema:
# its metadata.json names none, and its zip has no folder for it.
extension() {
	local name=$1 uuid=$2 zip found dir=$source/extensions/$2
	command -v unzip >/dev/null || fail 'unzip is required: make setup'
	command -v jq >/dev/null || fail 'jq is required: make setup'
	command -v glib-compile-schemas >/dev/null || fail 'libglib2.0-bin is required: make setup'
	zip=$(take "$name" "$name-$3.zip" "$5" "$4")
	mkdir -p -- "$dir"
	unzip -q -- "$zip" -d "$dir" || fail "Unable to unpack $zip."
	[[ $(jq -r '.uuid' "$dir/metadata.json") == "$uuid" ]] || fail "$zip is not the extension $uuid."
	found=$(jq -r '."version-name" // .version' "$dir/metadata.json")
	[[ $found == "$3" ]] || fail "$zip is not version $3 of $uuid: its metadata.json says $found."
	if [[ -d $dir/schemas || $(jq 'has("settings-schema")' "$dir/metadata.json") == true ]]; then
		glib-compile-schemas --strict "$dir/schemas" 2>"$work/schemas.err" || {
			cat -- "$work/schemas.err" >&2
			fail "The settings schema of $uuid does not compile."
		}
	fi
	chmod -R u=rwX,go=rX -- "$dir"
}
# tare_extension NAME VERSION SHA256: one of Tare's own, which has a package of its name. Its licence, and its notice of
# the other projects' work in it where it has one, go in the package's /usr/share/doc too, beside the copyright file
# that names them. What Tare Store shows of it, its description and its launcher, comes in the zip's folder data, and
# its icon is the one its settings show: the package puts them where the store finds them, under the description's
# name, and the extension's own folder goes without data. Its entry in the catalogue, with the icon as a PNG, is in
# tare-desktop-settings, so that the store still offers it once its package is removed. The entry is the description
# with the names of the package and of that PNG.
store=$source/store entries=$work/entries.xml
tare_extension() {
	local name=$1 uuid=$1@tare-os file dir=$source/extensions/$1@tare-os zip=$sources/$1-$2.zip id entry
	local package=gnome-shell-extension-$1 description
	extension "$name" "$uuid" "$2" "$3" "https://github.com/tare-OS/$name/releases/download/v$2/$uuid.zip"
	[[ -s $dir/LICENSE ]] || fail "$zip has no LICENSE."
	for file in LICENSE NOTICE; do
		[[ ! -e $dir/$file ]] || echo "extensions/$uuid/$file" >>"$source/debian/$package.docs"
	done
	description=("$dir"/data/*.metainfo.xml)
	[[ ${#description[@]} == 1 && -s ${description[0]} ]] || fail "$zip does not have one data/*.metainfo.xml."
	id=${description[0]##*/}
	id=${id%.metainfo.xml}
	for file in "data/$id.desktop" icons/logo.svg; do
		[[ -s $dir/$file ]] || fail "$zip has no $file."
	done
	entry=$(sed -e '/^<?xml .*?>$/d' -e '/^<!--.*-->$/d' \
		-e "s|^\( *\)<id>$id</id>\$|&\n\1<pkgname>$package</pkgname>|" \
		-e "s|<icon type=\"stock\">$id</icon>|<icon type=\"cached\" width=\"128\" height=\"128\">$id.png</icon>|" \
		"${description[0]}")
	[[ $entry == '<component '*'</component>' && $entry == *"<pkgname>$package</pkgname>"* &&
		$entry == *">$id.png</icon>"* ]] || fail "$zip has a data/$id.metainfo.xml that the catalogue cannot be made from."
	printf '%s\n' "$entry" >>"$entries"
	mkdir -p -- "$store"
	mv -- "$dir/data" "$store/$name"
	cp -- "$dir/icons/logo.svg" "$store/$name/$id.svg"
	rsvg-convert -w 128 -h 128 -o "$store/$name/$id.png" "$store/$name/$id.svg" || fail "Unable to draw $id.png."
	printf '%s\n' "store/$name/$id.metainfo.xml usr/share/metainfo" "store/$name/$id.desktop usr/share/applications" \
		"store/$name/$id.svg usr/share/icons/hicolor/scalable/apps" >>"$source/debian/$package.install"
	echo "store/$name/$id.png usr/share/swcatalog/icons/$address/128x128" >>"$source/debian/tare-desktop-settings.install"
}
tare_extension tare-dock "$dock_version" "$dock_sha256"
tare_extension tare-topbar "$topbar_version" "$topbar_sha256"
tare_extension tare-task-switcher "$task_switcher_version" "$task_switcher_sha256"
tare_extension tare-tiling "$tiling_version" "$tiling_sha256"
# The store names an app's source after its catalogue's origin, which is the address of Tare's packages.
{
	printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' "<components version=\"1.0\" origin=\"$address\">"
	cat -- "$entries"
	echo '</components>'
} >"$store/tare-extensions.xml"
echo 'store/tare-extensions.xml usr/share/swcatalog/xml' >>"$source/debian/tare-desktop-settings.install"
# True USB Write Progress, which is another project's and goes in tare-desktop-settings, for the homes of new accounts.
# debian/copyright names its licence.
usb='true-usb-progress@ktauchathuranga.github.io'
extension true-usb-progress "$usb" "$usb_version" "$usb_sha256" \
	"https://extensions.gnome.org/api/v1/extensions/$usb/versions/$usb_version/?format=zip"
# Tare Theme: ten themes, and the script that gives them Adwaita's folders in each accent's colour, with its table. The
# release dates every file 1970, which a package must not: they get this moment's, and from dh the changelog's.
theme=$(take tare-theme "tare-theme-$theme_version.tar.gz" \
	"https://github.com/tare-OS/tare-theme/releases/download/v$theme_version/tare-theme-$theme_version.tar.gz" "$theme_sha256")
mkdir -- "$source/icons"
tar -xzf "$theme" --touch --no-same-owner --no-same-permissions -C "$source/icons" || fail "Unable to unpack $theme."
[[ -e $source/icons/folders && -e $source/icons/shades && -d $source/icons/Tare/cursors ]] ||
	fail "$theme is not a release of Tare Theme: it has no folders, shades or Tare/cursors."
chmod -R u=rwX,go=rX -- "$source/icons"
# Their licence too, with the notice of the drawings that are other projects' and those projects' licences, which every
# theme of an accent has: the yellow one's.
[[ -s $source/icons/Tare/LICENSE ]] || fail "$theme has no Tare/LICENSE."
echo icons/Tare/LICENSE >>"$source/debian/tare-theme.docs"
for file in NOTICE licenses; do
	[[ ! -e $source/icons/Tare-yellow/$file ]] || echo "icons/Tare-yellow/$file" >>"$source/debian/tare-theme.docs"
done

# actionlint, which Debian does not have: the program as its project releases it, for amd64 alone, with its manual page
# and its licence.
actionlint=$(take actionlint "actionlint-$actionlint_version.tar.gz" \
	"https://github.com/rhysd/actionlint/releases/download/v$actionlint_version/actionlint_${actionlint_version}_linux_amd64.tar.gz" \
	"$actionlint_sha256")
mkdir -- "$source/actionlint"
tar -xzf "$actionlint" --touch --no-same-owner --no-same-permissions -C "$source/actionlint" || fail "Unable to unpack $actionlint."
for file in actionlint man/actionlint.1 LICENSE.txt; do
	[[ -s $source/actionlint/$file ]] || fail "$actionlint has no $file."
done

enabled=no
if [[ $address != *.example.org && -e $source/keyring/tare-archive-keyring.asc ]]; then
	enabled=yes
	gpg --homedir "$work/gnupg" --batch --quiet --dearmor <"$source/keyring/tare-archive-keyring.asc" \
		>"$source/keyring/tare-archive-keyring.gpg" || fail "Unable to read Tare's key."
	echo 'keyring/tare-archive-keyring.gpg usr/share/keyrings' >>"$source/debian/tare-archive-keyring.install"
fi

# Tare's logos under the names of desktop-base's debian-logos. The names with text get the mark alone until there is
# a logo with the name as an SVG, but for the one the login screen shows, which has a picture with the name.
logos=$source/logos branding=$source/branding
mkdir -- "$branding/logos" "$branding/emblems"
for name in logo logo-text logo-text-version; do
	cp -- "$logos/tare-logo.svg" "$branding/logos/$name.svg"
	for size in 64 128 256; do
		cp -- "$logos/tare-logo-$size.png" "$branding/logos/$name-$size.png"
	done
done
cp -- "$logos/tare-boot.png" "$branding/logos/logo-text-version-64.png"
# The emblems: the mark as it is, in one dark colour, and in white.
cp -- "$logos/tare-logo.svg" "$branding/emblems/emblem-vendor.svg"
sed 's/#e5a50a/#241f31/' "$logos/tare-logo.svg" >"$branding/emblems/emblem-vendor-symbolic.svg"
sed 's/#e5a50a/#ffffff/' "$logos/tare-logo.svg" >"$branding/emblems/emblem-vendor-white.svg"
for name in emblem-vendor emblem-vendor-symbolic emblem-vendor-white; do
	for size in 64 128 256; do
		rsvg-convert -w "$size" -h "$size" -o "$branding/emblems/$name-$size.png" "$branding/emblems/$name.svg" ||
			fail "Unable to draw $name-$size.png."
	done
done
# The wallpapers, drawn here as PNGs. GNOME draws an SVG again at every login and waits for it before it shows the
# desktop, and the grain and the blurs of these take seconds. The dark SVG stays in the package beside its PNG,
# for whoever chose it in GNOME's settings while it was the picture.
stage 'Drawing the wallpapers'
mkdir -- "$branding/backgrounds"
for name in tare-wallpaper-dark tare-wallpaper; do
	[[ -e $logos/$name.svg ]] || continue
	rsvg-convert -o "$branding/backgrounds/$name.png" "$logos/$name.svg" || fail "Unable to draw $name.png."
	echo "branding/backgrounds/$name.png usr/share/backgrounds/tare" >>"$source/debian/tare-branding.install"
done
# The light wallpaper is the desktop's light picture. Without one in logos/, the dark one is the light picture too.
if [[ -e $logos/tare-wallpaper.svg ]]; then
	sed -i '/^\[org\.gnome\.desktop\.background\]$/,/^$/s|^\(picture-uri=.*\)/tare-wallpaper-dark\.png|\1/tare-wallpaper.png|' \
		"$branding/20_tare-branding.gschema.override"
	sed -i 's|\(<filename>.*\)/tare-wallpaper-dark\.png|\1/tare-wallpaper.png|' "$branding/tare.xml"
fi

while IFS= read -r -d '' file; do
	sed "s|@ADDRESS@|$address|g; s|@SUITE@|$suite|g; s|@ENABLED@|$enabled|g" "$file" >"${file%.in}"
done < <(find "$source" -name '*.in' -print0)

{
	printf 'tare (%s) %s; urgency=medium\n\n' "$version" "$suite"
	printf '  * Tare %s: https://github.com/tare-OS/tare/releases\n\n' "$version"
	printf ' -- %s  %s\n' "$(sed -n 's/^Maintainer: //p' "$source/debian/control")" "$(date -u -R -d "@$date")"
} >"$source/debian/changelog"

# -d: whether dh is there is known already, also when it does not come from a package. dpkg-buildpackage writes the
# packages beside the source, with a .buildinfo and a .changes that nobody needs.
stage "Building Tare's packages, version $version"
if ! (cd -- "$source" && dpkg-buildpackage -b -us -uc -d) >"$work/log" 2>&1; then
	cat -- "$work/log" >&2
	fail 'The packages did not build.'
fi
mkdir -p -- "$out_dir"
cp -- "$work"/*.deb "$out_dir/"
for file in "$work"/*.deb; do
	printf 'build: Made %s\n' "$out_dir/${file##*/}"
done
