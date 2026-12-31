#!/usr/bin/env bash
# Tare: build tare-store, the package of Tare Store, from the release of https://github.com/tare-OS/tare-store that
# sources.conf beside this script pins. The store is a program in C: unlike Tare's other packages, which
# packages/build.sh makes, its package is compiled, for one architecture, against the libraries of the Debian
# testing it is built on. So it is built on Debian testing alone, and every release of Tare builds it again.
#
# Usage: packages/store.sh VERSION OUT_DIR
#        packages/store.sh unpack DIR
#   VERSION  Tare's version, as packages/build.sh takes it, such as 0.1.0 or 0.1.0~rc.1
#   OUT_DIR  the folder to write tare-store_VERSION_ARCHITECTURE.deb to; it is made if it is missing
#   unpack   builds nothing. It leaves the store's source in DIR, which must not be there yet, as a build takes it:
#            apt-get build-dep DIR then installs what the build needs.
# The archive is the release's source archive, tare-store-VERSION.tar.xz, taken by its SHA-256 as packages/build.sh
# takes the dock's: kept in TARE_SOURCES, downloaded only where it is not there, and never used with another
# checksum. It must be the pinned version by its own meson.build, and its Debian packaging, build-aux/debian, must
# make one package, tare-store.
# The package's version is the store's and then Tare's, 1:1.0.2+tare0.1.1: a newer store and a newer Tare both give
# a higher one, so apt takes a build against newer libraries. The epoch (1:) is the one of the archive's own
# changelog. The date is SOURCE_DATE_EPOCH, or else the commit's.
# TARE_PACKAGES_DIR=DIR takes that folder's sources.conf and repository.conf in place of those beside this script.
# Needs dpkg-buildpackage and dpkg-checkbuilddeps (dpkg-dev), dh (debhelper), xz, curl for a download, git for the
# commit's date, and what the store's own packaging asks for.
set -euo pipefail
# What dpkg says is read below: in English, and without the colours it has at a terminal.
export LC_ALL=C DPKG_COLORS=never

fail() {
	printf 'store: %s\n' "$1" >&2
	exit 1
}
# Each step that takes a while says what it does as it starts, and the package is named once it is written: on standard
# output. What stops the build is on standard error.
stage() {
	printf 'store: %s...\n' "$1"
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
[[ -n ${store_version:-} && -n ${store_sha256:-} ]] || fail 'packages/sources.conf does not pin tare-store.'

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

# The archive, as packages/build.sh takes the three it builds from: by the checksum that is pinned.
sources=${TARE_SOURCES:-$work/sources}
mkdir -p -- "$sources"
archive=$sources/tare-store-$store_version.tar.xz
address=https://github.com/tare-OS/tare-store/releases/download/v$store_version/tare-store-$store_version.tar.xz
if [[ ! -e $archive ]]; then
	command -v curl >/dev/null || fail "curl is required to download $address: make setup"
	stage "Downloading $address"
	curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --retry-all-errors -o "$archive.part" "$address" ||
		fail "Unable to download $address."
	[[ $(sha256sum <"$archive.part") == "$store_sha256  -" ]] || {
		rm -f -- "$archive.part"
		fail "$address does not have the SHA-256 checksum that packages/sources.conf pins for tare-store."
	}
	mv -- "$archive.part" "$archive"
fi
[[ $(sha256sum <"$archive") == "$store_sha256  -" ]] ||
	fail "$archive does not have the SHA-256 checksum that packages/sources.conf pins for tare-store: it is not used."

# The source: one folder, named for the version, with the version in its meson.build as the store's own release
# checks it there. Its packaging goes where dpkg looks for it.
mkdir -- "$work/unpacked"
tar -xJf "$archive" --no-same-owner --no-same-permissions -C "$work/unpacked" || fail "Unable to unpack $archive."
source=$work/unpacked/tare-store-$store_version
[[ -d $source && $(ls -A -- "$work/unpacked") == "tare-store-$store_version" ]] ||
	fail "$archive is not a release of Tare Store: it does not have the one folder tare-store-$store_version."
grep -Fqx "  version : '$store_version'," "$source/meson.build" 2>/dev/null ||
	fail "$archive is not version $store_version of Tare Store: its meson.build says another."
[[ -s $source/build-aux/debian/control && -s $source/build-aux/debian/changelog && ! -e $source/debian ]] ||
	fail "$archive has no Debian packaging in build-aux/debian."
made=$(sed -n 's/^Package: //p' "$source/build-aux/debian/control" | tr '\n' ' ')
[[ $made == 'tare-store ' ]] ||
	fail "Tare Store $store_version does not make the one package tare-store: its packaging makes ${made% }."
mv -- "$source/build-aux/debian" "$source/debian"
chmod -R u=rwX,go=rX -- "$source"

if [[ $1 == unpack ]]; then
	mkdir -p -- "$(dirname -- "$2")"
	mv -- "$source" "$2"
	exit 0
fi
readonly version=$1 out_dir=$2

# The epoch is the store's to choose: Debian's gnome-core asks for gnome-software 51 or newer, which the package
# provides with its own version.
epoch=$(sed -n '1s/^[^ ]* (\([0-9]*:\).*/\1/p' "$source/debian/changelog")
{
	printf 'tare-store (%s%s+tare%s) %s; urgency=medium\n\n' "$epoch" "$store_version" "$version" "$suite"
	printf '  * Tare Store %s, built for Tare %s:\n    https://github.com/tare-OS/tare-store/releases\n\n' \
		"$store_version" "$version"
	printf ' -- %s  %s\n' "$(sed -n 's/^Maintainer: //p' "$source/debian/control")" "$(date -u -R -d "@$date")"
} >"$source/debian/changelog"

# What the build needs is the packaging's to say, and it changes with the store. dpkg names what is missing.
if ! (cd -- "$source" && dpkg-checkbuilddeps) 2>"$work/needs"; then
	needs=$(sed -n 's/^dpkg-checkbuilddeps: error: unmet build dependencies: //p' "$work/needs")
	[[ -n $needs ]] || fail "The store's packaging cannot be read: $(tail -n 1 "$work/needs")"
	fail "The store's build needs these packages of Debian testing, which are not installed: $needs. make setup installs them."
fi
# No package of debugging symbols: nothing takes one. -d: what the build needs was checked just above.
stage "Building Tare Store $store_version"
if ! (cd -- "$source" && DEB_BUILD_OPTIONS=noautodbgsym dpkg-buildpackage -b -us -uc -d) >"$work/log" 2>&1; then
	cat -- "$work/log" >&2
	fail 'The store did not build.'
fi
built=("$work/unpacked"/*.deb)
[[ ${#built[@]} == 1 && $(dpkg-deb -f "${built[0]}" Package 2>/dev/null) == tare-store ]] ||
	fail "The store's build did not make the one package tare-store."
mkdir -p -- "$out_dir"
cp -- "${built[0]}" "$out_dir/"
printf 'store: Made %s\n' "$out_dir/${built[0]##*/}"
