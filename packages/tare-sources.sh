#!/usr/bin/env bash
# Tare: build tare-sources, the package of the program that turns the sources of packages on and off, from the folder
# tare-sources beside this script. It is a program in C, so its package is compiled as Tare Store's is (store.sh), for
# one architecture and on Debian testing alone, and every release of Tare builds it again.
#
# Usage: packages/tare-sources.sh VERSION OUT_DIR
#        packages/tare-sources.sh unpack DIR
#   VERSION  Tare's version, as packages/build.sh takes it, such as 0.1.0 or 0.1.0~rc.1
#   OUT_DIR  the folder to write tare-sources_VERSION_ARCHITECTURE.deb to; it is made if it is missing
#   unpack   builds and downloads nothing. It leaves the program's source in DIR, which must not be there yet, for
#            apt-get build-dep DIR to install what the build needs.
# A build first has tare-sources/make-definitions.sh make the definitions of the sources that Tare predefines, with
# their makers' keys, which it downloads: the repository has none. KEYS_DIR=DIR takes the files of that folder instead.
# The package's version is Tare's. The date is SOURCE_DATE_EPOCH, or else the commit's.
# TARE_PACKAGES_DIR=DIR takes that folder's repository.conf and tare-sources in place of those beside this script.
# Needs dpkg-buildpackage and dpkg-checkbuilddeps (dpkg-dev), dh (debhelper), gpg and gpgconf, curl for a download,
# git for the commit's date, and what the packaging asks for.
set -euo pipefail
# What dpkg says is read below: in English, and without the colours it has at a terminal.
export LC_ALL=C DPKG_COLORS=never

fail() {
	printf 'tare-sources: %s\n' "$1" >&2
	exit 1
}
# Each step that takes a while says what it does as it starts, and the package is named once it is written: on standard
# output. What stops the build is on standard error.
stage() {
	printf 'tare-sources: %s...\n' "$1"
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
	command -v gpg >/dev/null || fail 'gpg is required: make setup'
	command -v gpgconf >/dev/null || fail 'gpgconf is required: make setup'
	[[ -n ${KEYS_DIR:-} ]] || command -v curl >/dev/null || fail 'curl is required to download the keys: make setup'
	date=${SOURCE_DATE_EPOCH:-$(git -C "$repo" log -1 --format=%ct)} ||
		fail 'No date for the package: this is not a git clone, and SOURCE_DATE_EPOCH is not set.'
fi
# shellcheck source=repository.conf
. "$packages/repository.conf"

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

# The source: a copy of the folder, without definitions that somebody made in it, which could be old.
source=$work/tare-sources
cp -R -- "$packages/tare-sources" "$source"
rm -rf -- "$source/definitions"
chmod -R u=rwX,go=rX -- "$source"

if [[ $1 == unpack ]]; then
	mkdir -p -- "$(dirname -- "$2")"
	mv -- "$source" "$2"
	exit 0
fi
readonly version=$1 out_dir=$2

{
	printf 'tare-sources (%s) %s; urgency=medium\n\n' "$version" "$suite"
	printf '  * tare-sources of Tare %s:\n    https://github.com/tare-OS/tare/releases\n\n' "$version"
	printf ' -- %s  %s\n' "$(sed -n 's/^Maintainer: //p' "$source/debian/control")" "$(date -u -R -d "@$date")"
} >"$source/debian/changelog"

if ! (cd -- "$source" && dpkg-checkbuilddeps) 2>"$work/needs"; then
	needs=$(sed -n 's/^dpkg-checkbuilddeps: error: unmet build dependencies: //p' "$work/needs")
	[[ -n $needs ]] || fail "The packaging of tare-sources cannot be read: $(tail -n 1 "$work/needs")"
	fail "The build of tare-sources needs these packages of Debian testing, which are not installed: $needs. make setup installs them."
fi
# A new folder of this build's, so that meson takes these definitions and no others.
stage 'Making the definitions of the sources'
"$source/make-definitions.sh" "$source/definitions" ||
	fail 'The definitions of the sources could not be made: tare-sources is not built.'
# No package of debugging symbols: nothing takes one. -d: what the build needs was checked just above.
stage 'Building tare-sources'
if ! (cd -- "$source" && DEB_BUILD_OPTIONS=noautodbgsym dpkg-buildpackage -b -us -uc -d) >"$work/log" 2>&1; then
	cat -- "$work/log" >&2
	fail 'tare-sources did not build.'
fi
built=("$work"/*.deb)
[[ ${#built[@]} == 1 && $(dpkg-deb -f "${built[0]}" Package 2>/dev/null) == tare-sources ]] ||
	fail 'The build of tare-sources did not make the one package tare-sources.'
mkdir -p -- "$out_dir"
cp -- "${built[0]}" "$out_dir/"
printf 'tare-sources: Made %s\n' "$out_dir/${built[0]##*/}"
