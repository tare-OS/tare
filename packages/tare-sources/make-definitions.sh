#!/usr/bin/env bash
# Tare: make the definitions of the sources that Tare predefines, which tare-sources is built with. The folder
# data/sources beside this script has them without their makers' signing keys, and data/keys says which key each one
# has and where its maker publishes it. This downloads the keys, checks them, and puts each in its source.
#
# Usage: make-definitions.sh OUT_DIR
#   OUT_DIR  the folder to make: a copy of data/sources in which every NAME.sources has its key, in the field
#            Signed-By. An OUT_DIR that an earlier run made is replaced; a folder with anything else in it is not.
# meson takes the folder by its full path: meson setup BUILD_DIR -Ddefinitions=OUT_DIR.
# From each file it takes only the key with the fingerprint in data/keys. Any source whose key cannot be had, is not
# in the file, has expired or was revoked stops it, and OUT_DIR is then as it was.
# KEYS_DIR=DIR takes the file DIR/NAME in place of each download.
# Needs gpg, and curl for a download.
set -euo pipefail
export LC_ALL=C
umask 022

fail() {
	printf 'make-definitions: %s\n' "$1" >&2
	exit 1
}

(($# == 1)) && [[ -n $1 ]] || fail "usage: $0 OUT_DIR"
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
readonly data=$here/data
command -v gpg >/dev/null || fail 'gpg is required.'
[[ -n ${KEYS_DIR:-} ]] || command -v curl >/dev/null || fail 'curl is required to download the keys.'

# What may be replaced is only a folder that this made: another could be somebody's own.
out_dir=$(realpath -m -- "$1")
[[ $out_dir/ != "$(realpath -- "$data")"/* ]] || fail "$1 is where the sources without keys are."
if [[ -e $out_dir ]]; then
	[[ -d $out_dir ]] || fail "$1 is there, and is not a folder."
	while IFS= read -r -d '' path; do
		[[ -e $data/sources/${path##*/} ]] || fail "$1 has ${path##*/} in it, which this did not make: it is not replaced."
	done < <(find "$out_dir" -mindepth 1 -maxdepth 1 -print0)
fi
readonly out_dir

work=$(mktemp -d)
beside=
# What was there before goes back if this is stopped between the two moves at the end.
clean_up() {
	gpgconf --homedir "$work/gnupg" --kill all 2>/dev/null || true
	gpgconf --homedir "$work/gnupg" --remove-socketdir 2>/dev/null || true
	rm -rf -- "$work"
	[[ -n $beside ]] || return 0
	[[ ! -e $beside/old || -e $out_dir ]] || mv -T -- "$beside/old" "$out_dir"
	rm -rf -- "$beside"
}
trap clean_up EXIT
mkdir -m 700 -- "$work/gnupg"
mkdir -- "$work/keys"

# take_key NAME FINGERPRINT FILE: that one key of the file, as text, in $work/keys/NAME.
take_key() {
	local gpg=(gpg --homedir "$work/gnupg" --no-options --batch --quiet --no-autostart
		--no-default-keyring --keyring "$work/gnupg/$1.kbx") state
	# It also fails for a file with one good key and one that it cannot read. What counts is what it took.
	"${gpg[@]}" --import -- "$3" 2>/dev/null || true
	# A line pub or sub for each key, and after it one with its fingerprint. gpg finds a key by the fingerprint of
	# a subkey too, and anyone can add another's key to their own as one: it must be there once, as a main key.
	state=$("${gpg[@]}" --with-colons --list-keys 2>/dev/null | awk -F: -v want="$2" '
		$1 == "pub" || $1 == "sub" {type = $1; validity = $2}
		$1 == "fpr" && $10 == want {found++; if (type == "pub") state = validity == "" ? "-" : validity}
		END {print found == 1 ? state : ""}') || true
	case $state in
	'') fail "$1: the key $2 is not in its maker's file." ;;
	e) fail "$1: the key $2 has expired." ;;
	r) fail "$1: the key $2 was revoked." ;;
	i | d | n) fail "$1: the key $2 is not valid." ;;
	esac
	"${gpg[@]}" --armor --export "$2" >"$work/keys/$1" 2>/dev/null && [[ -s $work/keys/$1 ]] ||
		fail "$1: the key $2 could not be exported."
}

while read -r name fingerprint address rest || [[ -n $name ]]; do
	[[ -n $name && $name != '#'* ]] || continue
	[[ $name =~ ^[a-z0-9-]+$ && $fingerprint =~ ^[0-9A-F]{40}$ && $address == https://* && -z $rest ]] ||
		fail "data/keys: the line of $name is not NAME FINGERPRINT ADDRESS."
	[[ ! -e $work/keys/$name ]] || fail "data/keys has two lines for $name."
	[[ -f $data/sources/$name.sources ]] || fail "data/keys has the key of $name, which is not in data/sources."
	if [[ -n ${KEYS_DIR:-} ]]; then
		file=$KEYS_DIR/$name
		[[ -f $file && -r $file ]] || fail "$name: $file, for the key $fingerprint, is not there."
	else
		file=$work/download
		# A server that stalls or never ends must not hold the build, and one that drops the connection must not stop
		# it: --retry alone does not try again for that.
		curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --retry-all-errors --connect-timeout 20 \
			--max-time 120 --max-filesize 1048576 -o "$file" "$address" ||
			fail "$name: unable to download $address, for the key $fingerprint."
	fi
	take_key "$name" "$fingerprint" "$file"
	rm -f -- "$work/download"
done <"$data/keys"

# Every key is there. The folder is made beside OUT_DIR, so that it takes its place whole.
cp -R -- "$data/sources" "$work/new"
for source in "$work"/new/*.sources; do
	name=$(basename -- "$source" .sources)
	[[ -e $work/keys/$name ]] || fail "$name: data/keys has no line for it."
	! grep -qi '^Signed-By[[:space:]]*:' "$source" || fail "$name: data/sources/$name.sources has a key of its own."
	# As apt wants a value of more than one line: each indented, and a dot for an empty one.
	{
		echo 'Signed-By:'
		sed 's/^$/./; s/^/ /' "$work/keys/$name"
	} >>"$source"
done
chmod -R u=rwX,go=rX -- "$work/new"

mkdir -p -- "$(dirname -- "$out_dir")"
beside=$(mktemp -d -- "$(dirname -- "$out_dir")/.make-definitions.XXXXXX")
cp -R -- "$work/new" "$beside/new"
[[ ! -e $out_dir ]] || mv -T -- "$out_dir" "$beside/old"
mv -T -- "$beside/new" "$out_dir"
