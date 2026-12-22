#!/usr/bin/env bash
# Tare: build Tare's own Debian packages, those of debian/control beside this script, all from one source and with
# one version.
#
# Usage: packages/build.sh VERSION OUT_DIR
#   VERSION  digits first, then digits, small letters and . ~ +, such as 0.1.0 or 0.1.0~rc.1
#   OUT_DIR  the folder to write NAME_VERSION_all.deb to, for each package; it is made if it is missing
# The build works on a copy, in a temporary folder, of packages/, logos/ and installers/install.sh. There it fills
# the @WORDS@ of every file that ends in .in, from repository.conf, and writes debian/changelog. The date is
# SOURCE_DATE_EPOCH, or else the commit's, so that a build can be repeated.
# The apt source is turned on, with its key (keyring/tare-archive-keyring.asc), once there are both a key and an
# address: one under example.org is a placeholder. Until then it is turned off and the package has no key.
# TARE_PACKAGES_DIR=DIR takes that folder in place of packages/.
# Needs dh (debhelper), dpkg-buildpackage (dpkg-dev), gpg for the key, and git for the commit's date.
set -euo pipefail
export LC_ALL=C

fail() {
	printf 'build: %s\n' "$1" >&2
	exit 1
}

(($# == 2)) && [[ -n $2 ]] || fail "usage: $0 VERSION OUT_DIR"
readonly version=$1 out_dir=$2
[[ $version =~ ^[0-9][0-9a-z.~+]*$ ]] || fail "Not a version for a package: '$version'."
command -v dh >/dev/null || fail 'debhelper is required: make setup'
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

enabled=no
if [[ $address != *.example.org && -e $source/keyring/tare-archive-keyring.asc ]]; then
	enabled=yes
	gpg --homedir "$work" --batch --quiet --dearmor <"$source/keyring/tare-archive-keyring.asc" \
		>"$source/keyring/tare-archive-keyring.gpg" || fail "Unable to read Tare's key."
	echo 'keyring/tare-archive-keyring.gpg usr/share/keyrings' >>"$source/debian/tare-archive-keyring.install"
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
if ! (cd -- "$source" && dpkg-buildpackage -b -us -uc -d) >"$work/log" 2>&1; then
	cat -- "$work/log" >&2
	fail 'The packages did not build.'
fi
mkdir -p -- "$out_dir"
cp -- "$work"/*.deb "$out_dir/"
