#!/usr/bin/env bash
# Tare: get the desktop setup, install.sh, which the image carries and runs in the new system.
#
# Usage: installers/fetch-setup.sh OUT
#   OUT  the file to write; it is there only once every check has passed
# It is the install.sh of one release, pinned in versions.env: SETUP_REPO and SETUP_VERSION name the release,
# and SETUP_SHA256 is the file's checksum. Each can also come from the environment, which wins.
# SETUP=FILE takes that file in place of the release's, unchecked, to try a setup that is not released.
set -euo pipefail

fail() {
	printf 'fetch-setup: %s\n' "$1" >&2
	exit 1
}

(($# == 1)) || fail "usage: $0 OUT"
out=$1
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# setting NAME: from the environment, and else from versions.env, which is read and not run.
setting() {
	local value=${!1:-}
	[[ -n $value ]] || value=$(sed -n "s/^$1=//p" "$here/../versions.env")
	[[ -n $value ]] || fail "$1 is not set in versions.env."
	printf '%s\n' "$value"
}

[[ -z ${SETUP:-} || -f $SETUP ]] || fail "$SETUP is not a file."
mkdir -p "$(dirname -- "$out")"
# Beside OUT, so that it moves into place in one step.
new=$(mktemp "$out.XXXXXX")
trap 'rm -f -- "$new"' EXIT
if [[ -n ${SETUP:-} ]]; then
	cp -- "$SETUP" "$new"
	printf 'fetch-setup: %s is %s, not the pinned release\n' "$out" "$SETUP"
else
	# One to a line: a line with several stops only when the last of them fails.
	repo=$(setting SETUP_REPO)
	version=$(setting SETUP_VERSION)
	sum=$(setting SETUP_SHA256)
	url=https://github.com/$repo/releases/download/$version/install.sh
	curl -fsSL --proto '=https' --retry 3 -o "$new" "$url" || fail "Unable to download $url."
	[[ $(sha256sum <"$new") == "$sum  -" ]] ||
		fail "install.sh of $version does not match SETUP_SHA256 in versions.env."
	bash -n "$new" 2>/dev/null || fail "install.sh of $version is not a valid Bash script."
fi
chmod 644 "$new"
mv -f -- "$new" "$out"
