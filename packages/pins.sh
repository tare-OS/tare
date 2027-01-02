#!/usr/bin/env bash
# Tare: pin the latest releases of the dock, the top bar, the task switcher, the window tiling, True USB Write Progress, the theme, the store,
# Git Accounts and actionlint, which Tare's packages are made from, or check that they are the pinned ones.
#
# Usage: packages/pins.sh [check]
#   With no argument it writes, for each of the nine, the version of its latest release and the SHA-256 of that
#   release's archive in sources.conf beside this script, and says what it changed. The rest of the file stays.
#   check  writes nothing. It ends with 1, and a line for each of the nine that is not its latest release.
# The latest release is the one GitHub calls so, which is never a prerelease. The SHA-256 is the one GitHub gives for
# the archive, so no archive is downloaded: packages/build.sh, packages/icons.sh and packages/store.sh download it, and
# stop unless it has that checksum. True USB Write Progress is on extensions.gnome.org, which gives no checksum: a
# newer version of it is downloaded to take it, and only to write it. Its latest is the one for the GNOME Shell that shell_version names.
# A release that this cannot take stops both before anything is written: one that GitHub does not answer for, a tag
# that is no version, an archive that is missing or has no SHA-256, and the pinned version with another SHA-256 than
# the pinned one, since a release's archive does not change.
# GH_TOKEN, where it is set, goes to GitHub, which answers an address without one only 60 times an hour. curl reads it
# from its input: an argument is for every user of the computer to read. make pins sets it to the token of gh.
# TARE_PACKAGES_DIR=DIR takes that folder in place of packages/.
# Needs curl and jq.
# First of all, no trace of the commands, whoever asked for one: it would show the token.
set +x
token=${GH_TOKEN:-}
unset GH_TOKEN
set -euo pipefail
export LC_ALL=C

fail() {
	printf 'pins: %s\n' "$1" >&2
	exit 1
}

case "${1:-} $#" in
' 0' | 'check 1') ;;
*) fail "usage: $0 [check]" ;;
esac
readonly mode=${1:-write}
for command in curl jq; do
	command -v "$command" >/dev/null || fail "$command is required: make setup"
done
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
readonly conf=${TARE_PACKAGES_DIR:-$here}/sources.conf
# shellcheck source=sources.conf
. "$conf"

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cp -- "$conf" "$work/sources.conf"

# latest OWNER/NAME: what GitHub says of the latest release of that project, as JSON. No redirect is followed: the
# token is for GitHub's API alone. The answer goes through a file, which curl empties before it tries again: taken from
# curl's output, it would have the part that came before a connection dropped too.
latest() {
	local arguments=(-fsS --proto '=https' --retry 3 --retry-all-errors -H 'Accept: application/vnd.github+json'
		-o "$work/answer" -D "$work/headers")
	rm -f -- "$work/headers"
	if [[ -n $token ]]; then
		printf 'Authorization: Bearer %s\n' "$token" |
			curl "${arguments[@]}" -H @- "https://api.github.com/repos/$1/releases/latest"
	else
		curl "${arguments[@]}" "https://api.github.com/repos/$1/releases/latest"
	fi && cat -- "$work/answer"
}

# unanswered NAME: stops, where GitHub did not answer for NAME. Its limit has its own message: the last answer's headers
# say that no request is left, and when there are more.
unanswered() {
	local reset=''
	[[ ! -f $work/headers ]] || reset=$(tr -d '\r' <"$work/headers" | awk '
		/^HTTP\// {status = $2; left = reset = ""}
		tolower($1) == "x-ratelimit-remaining:" {left = $2}
		tolower($1) == "x-ratelimit-reset:" {reset = $2}
		END {if ((status == 403 || status == 429) && left == "0") print reset}')
	[[ $reset =~ ^[0-9]{1,12}$ ]] || fail "Unable to read the latest release of $1."
	reset=$(date -d "@$reset" +%H:%M)
	[[ -z $token ]] || fail "GitHub takes no more requests with this GH_TOKEN until $reset."
	fail "GitHub takes no more requests from this address without a token until $reset. With one it takes more: gh auth login, then make pins"
}

# pin KEY OWNER/NAME ARCHIVE: the latest release of that project, for the two lines of sources.conf that start with KEY.
# ARCHIVE is the name of its archive, with VERSION where the name has the version. The lines are changed in the copy
# of the file, and $behind gets a line where they were another release.
behind=()
pin() {
	local key=$1 name=${2##*/} release tag version archive digest pinned_version=$1_version pinned_sha=$1_sha256
	[[ -n ${!pinned_version:-} && -n ${!pinned_sha:-} ]] || fail "packages/sources.conf does not pin $name."
	release=$(latest "$2") || unanswered "$name"
	tag=$(jq -er '.tag_name' <<<"$release" 2>/dev/null) || fail "Unable to read the latest release of $name."
	[[ $tag =~ ^v[0-9]+(\.[0-9]+)*$ ]] ||
		fail "The latest release of $name has the tag '$tag', which is not a version such as v1.2.0."
	version=${tag#v}
	archive=${3//VERSION/$version}
	digest=$(jq -r --arg name "$archive" '[.assets[]? | select(.name == $name) | .digest] | first // ""' <<<"$release")
	[[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] || fail "GitHub gives no SHA-256 for $archive of $name $version."
	if [[ $version == "${!pinned_version}" ]]; then
		[[ ${digest#sha256:} == "${!pinned_sha}" ]] ||
			fail "$name $version is pinned with another SHA-256 than GitHub gives for $archive."
		return 0
	fi
	behind+=("$name ${!pinned_version} $version")
	sed -i "s/^${key}_version=.*/${key}_version=$version/; s/^${key}_sha256=.*/${key}_sha256=${digest#sha256:}/" \
		"$work/sources.conf"
}
# pin_gnome KEY UUID: the same for an extension on extensions.gnome.org, which is asked without the token.
pin_gnome() {
	local key=$1 name=${2%@*} site=https://extensions.gnome.org info version sha pinned_version=$1_version
	local pinned_sha=$1_sha256
	[[ -n ${!pinned_version:-} && -n ${!pinned_sha:-} && -n ${shell_version:-} ]] ||
		fail "packages/sources.conf does not pin $name."
	info=$(curl -fsS --proto '=https' --retry 3 --retry-all-errors -o "$work/answer" "$site/extension-info/?uuid=$2" &&
		cat -- "$work/answer") ||
		fail "Unable to read the latest release of $name."
	version=$(jq -r --arg shell "$shell_version" '.shell_version_map[$shell].version // ""' <<<"$info" 2>/dev/null) ||
		fail "Unable to read the latest release of $name."
	[[ $version =~ ^[0-9]+$ ]] ||
		fail "extensions.gnome.org has no version of $name for GNOME Shell $shell_version, which shell_version names."
	[[ $version != "${!pinned_version}" ]] || return 0
	behind+=("$name ${!pinned_version} $version")
	[[ $mode != check ]] || return 0
	curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --retry-all-errors -o "$work/$name.zip" \
		"$site/api/v1/extensions/$2/versions/$version/?format=zip" || fail "Unable to download $name $version."
	sha=$(sha256sum <"$work/$name.zip")
	sed -i "s/^${key}_version=.*/${key}_version=$version/; s/^${key}_sha256=.*/${key}_sha256=${sha%% *}/" "$work/sources.conf"
}
pin dock tare-OS/tare-dock tare-dock@tare-os.zip
pin topbar tare-OS/tare-topbar tare-topbar@tare-os.zip
pin task_switcher tare-OS/tare-task-switcher tare-task-switcher@tare-os.zip
pin tiling tare-OS/tare-tiling tare-tiling@tare-os.zip
pin_gnome usb true-usb-progress@ktauchathuranga.github.io
pin theme tare-OS/tare-theme tare-theme-VERSION.tar.gz
pin store tare-OS/tare-store tare-store-VERSION.tar.xz
pin git_accounts tare-OS/tare-git-accounts tare-git-accounts-VERSION.tar.xz
pin actionlint rhysd/actionlint actionlint_VERSION_linux_amd64.tar.gz

if [[ $mode == check ]]; then
	((${#behind[@]})) || exit 0
	for line in "${behind[@]}"; do
		read -r name pinned version <<<"$line"
		printf 'pins: %s is pinned at %s, and its latest release is %s.\n' "$name" "$pinned" "$version" >&2
	done
	fail 'packages/sources.conf does not pin the latest releases: make pins'
fi
if ((${#behind[@]} == 0)); then
	echo 'packages/sources.conf pins the latest releases already.'
	exit 0
fi
# Into the file that is there, which stays the file it was, with its permissions.
cat -- "$work/sources.conf" >"$conf"
for line in "${behind[@]}"; do
	read -r name pinned version <<<"$line"
	printf '%s: %s to %s\n' "$name" "$pinned" "$version"
done
