#!/usr/bin/env bash
# Tare: build tare-icons, the package of the icon service, from the release of https://github.com/tare-OS/tare-theme
# that sources.conf beside this script pins. The service gives the icons of installed apps that Tare Theme does not
# draw the theme's colours. Its source is the folder service of the theme's archive. It is a program in C, so its
# package is compiled as Tare Store's is (store.sh), for one architecture and on Debian testing alone, and every
# release of Tare builds it again.
#
# Usage: packages/icons.sh VERSION OUT_DIR
#        packages/icons.sh unpack DIR
#   VERSION  Tare's version, as packages/build.sh takes it, such as 0.1.0 or 0.1.0~rc.1
#   OUT_DIR  the folder to write tare-icons_VERSION_ARCHITECTURE.deb to; it is made if it is missing
#   unpack   builds nothing. It leaves the service's source in DIR, which must not be there yet, as a build takes it:
#            apt-get build-dep DIR then installs what the build needs.
# The archive is the one packages/build.sh makes tare-theme from, tare-theme-VERSION.tar.gz, taken by the same
# SHA-256: kept in TARE_SOURCES, downloaded only where it is not there, and never used with another checksum. The
# Debian packaging is Tare's own, tare-icons/debian beside this script.
# The package's version is the theme's and then Tare's, 1.3.0+tare0.2.0: a newer theme and a newer Tare both give a
# higher one, so apt takes a build against newer libraries. The date is SOURCE_DATE_EPOCH, or else the commit's.
# TARE_PACKAGES_DIR=DIR takes that folder's sources.conf, repository.conf and tare-icons in place of those beside
# this script.
# Needs dpkg-buildpackage and dpkg-checkbuilddeps (dpkg-dev), dh (debhelper), curl for a download, git for the
# commit's date, and what the packaging asks for.
set -euo pipefail
# What dpkg says is read below: in English, and without the colours it has at a terminal.
export LC_ALL=C DPKG_COLORS=never

fail() {
	printf 'icons: %s\n' "$1" >&2
	exit 1
}
# Each step that takes a while says what it does as it starts, and the package is named once it is written: on standard
# output. What stops the build is on standard error.
stage() {
	printf 'icons: %s...\n' "$1"
}

(($# == 2)) && [[ -n $2 ]] || fail "usage: $0 VERSION OUT_DIR | unpack DIR"
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
packages=${TARE_PACKAGES_DIR:-$repo/packages}
if [[ $1 == unpack ]]; then
	[[ ! -e $2 ]] || fail "$2 is there already: unpack makes the folder itself."
else
	[[ $1 =~ ^[0-9][0-9a-z.~+]*$ ]] || fail "Not a version for a package: '$1'."
	command -v dh >/dev/null || fail 'debhelper is required: make setup'
	command -v dpkg-checkbuilddeps >/dev/null || fail 'dpkg-dev is required: make setup'
	date=${SOURCE_DATE_EPOCH:-$(git -C "$repo" log -1 --format=%ct)} ||
		fail 'No date for the package: this is not a git clone, and SOURCE_DATE_EPOCH is not set.'
fi
# shellcheck source=repository.conf
. "$packages/repository.conf"
# shellcheck source=sources.conf
. "$packages/sources.conf"
[[ -n ${theme_version:-} && -n ${theme_sha256:-} ]] || fail 'packages/sources.conf does not pin tare-theme.'

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

# The archive, as packages/build.sh takes it: by the checksum that is pinned.
sources=${TARE_SOURCES:-$work/sources}
mkdir -p -- "$sources"
archive=$sources/tare-theme-$theme_version.tar.gz
address=https://github.com/tare-OS/tare-theme/releases/download/v$theme_version/tare-theme-$theme_version.tar.gz
if [[ ! -e $archive ]]; then
	command -v curl >/dev/null || fail "curl is required to download $address: make setup"
	stage "Downloading $address"
	curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --retry-all-errors -o "$archive.part" "$address" ||
		fail "Unable to download $address."
	[[ $(sha256sum <"$archive.part") == "$theme_sha256  -" ]] || {
		rm -f -- "$archive.part"
		fail "$address does not have the SHA-256 checksum that packages/sources.conf pins for tare-theme."
	}
	mv -- "$archive.part" "$archive"
fi
[[ $(sha256sum <"$archive") == "$theme_sha256  -" ]] ||
	fail "$archive does not have the SHA-256 checksum that packages/sources.conf pins for tare-theme: it is not used."

# The source: that one folder, with Tare's packaging where dpkg looks for it. The release dates every file 1970, which
# a package must not: they get this moment's, and from dh the changelog's.
mkdir -- "$work/unpacked"
tar -xzf "$archive" --touch --no-same-owner --no-same-permissions -C "$work/unpacked" || fail "Unable to unpack $archive."
[[ -d $work/unpacked/service ]] ||
	fail "$archive has no folder service: Tare Theme has the icon service since 1.3.0."
source=$work/tare-icons
mv -- "$work/unpacked/service" "$source"
cp -R -- "$packages/tare-icons/debian" "$source/debian"
chmod -R u=rwX,go=rX -- "$source"

if [[ $1 == unpack ]]; then
	mkdir -p -- "$(dirname -- "$2")"
	mv -- "$source" "$2"
	exit 0
fi
readonly version=$1 out_dir=$2

{
	printf 'tare-icons (%s+tare%s) %s; urgency=medium\n\n' "$theme_version" "$version" "$suite"
	printf '  * The icon service of Tare Theme %s, built for Tare %s:\n    https://github.com/tare-OS/tare-theme/releases\n\n' \
		"$theme_version" "$version"
	printf ' -- %s  %s\n' "$(sed -n 's/^Maintainer: //p' "$source/debian/control")" "$(date -u -R -d "@$date")"
} >"$source/debian/changelog"

if ! (cd -- "$source" && dpkg-checkbuilddeps) 2>"$work/needs"; then
	needs=$(sed -n 's/^dpkg-checkbuilddeps: error: unmet build dependencies: //p' "$work/needs")
	[[ -n $needs ]] || fail "The icon service's packaging cannot be read: $(tail -n 1 "$work/needs")"
	fail "The icon service's build needs these packages of Debian testing, which are not installed: $needs. make setup installs them."
fi
# No package of debugging symbols: nothing takes one. -d: what the build needs was checked just above.
stage "Building the icon service of Tare Theme $theme_version"
if ! (cd -- "$source" && DEB_BUILD_OPTIONS=noautodbgsym dpkg-buildpackage -b -us -uc -d) >"$work/log" 2>&1; then
	cat -- "$work/log" >&2
	fail 'The icon service did not build.'
fi
built=("$work"/*.deb)
[[ ${#built[@]} == 1 && $(dpkg-deb -f "${built[0]}" Package 2>/dev/null) == tare-icons ]] ||
	fail "The icon service's build did not make the one package tare-icons."
mkdir -p -- "$out_dir"
cp -- "${built[0]}" "$out_dir/"
printf 'icons: Made %s\n' "$out_dir/${built[0]##*/}"
