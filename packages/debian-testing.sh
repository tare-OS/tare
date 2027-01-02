#!/usr/bin/env bash
# Tare: build Tare's packages in a folder of Debian testing, on a computer that is not Debian testing. Tare Store and Git
# Accounts are compiled against the libraries of Debian testing, which only it has, and another system's debhelper
# writes other install scripts into every package. mmdebstrap makes the folder without root, in a user namespace, as
# installers/build-system-image.sh has it make the system image. This tree goes into the folder as it is, with what
# is not committed yet and without what git leaves out, and make packages runs there. The packages come out to
# OUT_DIR. make packages calls this by itself where the computer is not Debian testing, or with DEBIAN_FOLDER=1.
#
# Usage: packages/debian-testing.sh VERSION OUT_DIR
#   VERSION  Tare's version, as make packages takes it (TARE_VERSION)
#   OUT_DIR  the folder to write the packages to; it is made if it is missing
# TARE_DEBIAN_KEYRING names Debian's archive keyring, when it is not where debian-archive-keyring puts it.
# The packages' date is SOURCE_DATE_EPOCH, or else the commit's.
# Needs mmdebstrap, newuidmap (uidmap), Debian's archive keyring and git: make setup. And a network: the folder's
# own packages and the pinned archives are downloaded each time.
# shortcut: nothing of the folder is kept between two runs, about two minutes each; keep its packages in a cache of
# apt's when that time matters.
set -euo pipefail

fail() {
	printf 'debian-testing: %s\n' "$1" >&2
	exit 1
}

(($# == 2)) || fail 'usage: packages/debian-testing.sh VERSION OUT_DIR'
version=$1 out=$2
# It is written into a script, between quotes: only what a version is made of.
[[ $version =~ ^[0-9A-Za-z.+~:-]+$ ]] || fail "$version is not a version."
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo=$(dirname -- "$here")
keyring=${TARE_DEBIAN_KEYRING:-/usr/share/keyrings/debian-archive-keyring.gpg}
for command in mmdebstrap newuidmap git; do
	command -v "$command" >/dev/null || fail "$command is required: make setup"
done
[[ -s $keyring ]] || fail "$keyring is missing: Debian's archive keyring (debian-archive-keyring) is required."
date=${SOURCE_DATE_EPOCH:-$(git -C "$repo" log -1 --format=%ct)} ||
	fail 'No date for the packages: this is not a git clone, and SOURCE_DATE_EPOCH is not set.'

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/tree" "$work/out"
# The tree as it is: what git has and what is new in it. A file that git has and that is deleted here is left out.
(cd -- "$repo" && git ls-files -z -co --exclude-standard | while IFS= read -r -d '' file; do
	[[ ! -e $file && ! -L $file ]] || printf '%s\0' "$file"
done | tar --null -T - -cf -) | tar -xf - -C "$work/tree"

# What runs in the folder, as its root: what each compiled package needs, which its packaging says and apt reads
# there (as make setup has it), and then make's own way to build them all, so that the list of them is in one place.
cat >"$work/run" <<EOF
#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive SOURCE_DATE_EPOCH=$date
cd /build/tree
for name in store git-accounts icons tare-sources; do
	printf 'debian-testing: Installing what %s needs...\n' "\$name"
	packages/\$name.sh unpack "/tmp/needs-\$name"
	apt-get build-dep -y -q --no-install-recommends "/tmp/needs-\$name"
done
make packages TARE_VERSION='$version' CACHE= DEBIAN_FOLDER=
EOF

# progress: of what is piped to it, the lines that say what is being done, each as it comes: mmdebstrap's own steps, and
# what the scripts that build the packages say. The rest, apt's and the compilers' lines, is in the log alone.
progress() {
	sed -u -n -E -e 's/^I: (.*\.\.\.)$/debian-testing: \u\1/' \
		-e '/^(debian-testing|build|store|git-accounts|icons|tare-sources): (.*\.\.\.|Made .*)$/p'
}

printf 'debian-testing: Building the packages in a folder of Debian testing...\n' >&2
# The folder itself is thrown away: only the packages are taken out of it.
# The display of the desktop this runs on is kept from it: what runs in the folder may not open it, and an app's own
# tests, which leave out what needs a display where there is none, would fail.
# shellcheck disable=SC2016 # mmdebstrap gives each hook the folder as its $1
if ! env -u DISPLAY -u WAYLAND_DISPLAY mmdebstrap --mode=unshare --variant=buildd \
	--include=make,ca-certificates,curl,xz-utils,debhelper,dpkg-dev,fakeroot,gnupg,librsvg2-bin,libglib2.0-bin,dconf-cli,unzip,python3,jq,cpio \
	--customize-hook='mkdir "$1/build"' --customize-hook="copy-in $work/tree /build" \
	--customize-hook="upload $work/run /build/run" --customize-hook='chroot "$1" bash /build/run' \
	--customize-hook="copy-out /build/tree/dist/packages $work/out" \
	testing /dev/null "deb [signed-by=$keyring] http://deb.debian.org/debian testing main" 2>&1 | tee "$work/log" | progress >&2; then
	# mmdebstrap ends with a line for each process that ended, often more of them than the lines shown here.
	sed '/^I: PID /d' "$work/log" | tail -n 25 >&2
	fail 'The packages could not be built in a folder of Debian testing: its last lines are above.'
fi
mkdir -p "$out"
cp -- "$work"/out/packages/*.deb "$out/"
printf 'debian-testing: Made %s packages in %s\n' "$(find "$work/out/packages" -name '*.deb' | wc -l)" "$out" >&2
