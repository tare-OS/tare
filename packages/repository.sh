#!/usr/bin/env bash
# Tare: make and sign the apt repository that serves Tare's own packages, and check it.
#
# Usage: packages/repository.sh index DEBS_DIR SITE_DIR
#        packages/repository.sh check DEBS_DIR
#        packages/repository.sh verify SITE_DIR DEBS_DIR
#   index   puts the packages of DEBS_DIR, which may have none, in SITE_DIR/pool and their signed index in
#           SITE_DIR/dists, in place of what those two had. Needs the secret signing key, as gpg --armor
#           --export-secret-subkeys writes it and without a passphrase, in TARE_SIGNING_KEY.
#   check   comes before a release. It ends with 1 and a line that says why when the packages' address is a
#           placeholder, when their key has less than 90 days left, or when the index at that address is missing or not
#           signed by that key.
#   verify  is that check of the signature for the folder SITE_DIR, before it is published, and of what is signed: the
#           index has the packages that are there, as they are.
# check and verify take the address, the suite and the public key from the tare-archive-keyring package in DEBS_DIR:
# those are what computers get. TARE_REPOSITORY_URL=URL is where check looks, in place of the package's address.
# Needs apt-ftparchive (apt-utils), gpg, gpgv, dpkg-deb and curl.
# First of all, no trace of the commands and no export of every variable, whoever asked for one: the first would show
# the secret key, and the second would give it to every program that this runs.
set +x +a
# Out of the environment before anything else runs: gpg alone gets the secret key, on its standard input.
signing_key=${TARE_SIGNING_KEY:-}
unset TARE_SIGNING_KEY
set -euo pipefail
export LC_ALL=C

fail() {
	printf 'repository: %s\n' "$1" >&2
	exit 1
}

case "${1:-} $#" in
'index 3' | 'verify 3' | 'check 2') ;;
*) fail "usage: $0 index DEBS_DIR SITE_DIR | check DEBS_DIR | verify SITE_DIR DEBS_DIR" ;;
esac
for command in apt-ftparchive gpg gpgv dpkg-deb curl; do
	command -v "$command" >/dev/null || fail "$command is required: make setup"
done
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

# The secret key is only ever in this folder, for as long as the script runs: bash runs the trap on a signal too.
# gpg's agent stops first. Its sockets are not in the folder: GnuPG makes a folder for them in /run/user, one for
# each GNUPGHOME.
work=$(mktemp -d)
export GNUPGHOME=$work/gnupg
clean_up() {
	gpgconf --homedir "$work/gnupg" --kill all || true
	gpgconf --homedir "$work/gnupg" --remove-socketdir || true
	rm -rf -- "$work"
} 2>/dev/null
trap clean_up EXIT
mkdir -m 700 -- "$GNUPGHOME"

# index DEBS_DIR SITE_DIR. All of it is made beside the site, which changes only once the index is signed.
index() {
	local new=$work/site site=$2 suite deb secrets
	[[ -n $signing_key ]] || fail 'TARE_SIGNING_KEY is not set: it holds the secret signing key.'
	[[ -d $1 ]] || fail "$1 is not a folder."
	# shellcheck source=repository.conf
	suite=$(. "$here/repository.conf" && printf '%s' "$suite")
	local dist=$new/dists/$suite
	mkdir -p "$new/pool/main" "$dist/main/binary-amd64"
	for deb in "$1"/*.deb; do
		[[ ! -e $deb ]] || cp -- "$deb" "$new/pool/main/"
	done
	# apt-ftparchive takes settings from apt's: none of this computer's.
	printf '%s\n' 'Dir::Etc::parts "/dev/null";' 'Dir::Etc::main "/dev/null";' >"$work/apt.conf"
	export APT_CONFIG=$work/apt.conf
	# One package at a time, so that their order is that of their names.
	for deb in "$new"/pool/main/*.deb; do
		[[ -e $deb ]] || continue
		(cd -- "$new" && apt-ftparchive -q packages "pool/main/${deb##*/}") 2>"$work/apt.log" ||
			fail "Unable to index ${deb##*/}: $(tail -n 1 "$work/apt.log")"
	done >"$dist/main/binary-amd64/Packages"
	gzip -9nk "$dist/main/binary-amd64/Packages"
	# No Valid-Until: nothing signs the index again between releases.
	(cd -- "$new" && apt-ftparchive -q -o APT::FTPArchive::Release::Origin=Tare \
		-o APT::FTPArchive::Release::Label=Tare -o APT::FTPArchive::Release::Suite="$suite" \
		-o APT::FTPArchive::Release::Codename="$suite" -o APT::FTPArchive::Release::Architectures=amd64 \
		-o APT::FTPArchive::Release::Components=main release "dists/$suite") >"$work/Release" 2>"$work/apt.log" ||
		fail "Unable to write the index's Release file: $(tail -n 1 "$work/apt.log")"
	mv -- "$work/Release" "$dist/Release"

	printf '%s\n' "$signing_key" | gpg --batch --quiet --import 2>/dev/null ||
		fail 'TARE_SIGNING_KEY has no key that gpg can read.'
	signing_key=
	# The main key stays offline. Field 15 is "#" where its secret part is not there, as in what gpg
	# --export-secret-subkeys writes.
	secrets=$(gpg --batch --with-colons --list-secret-keys 2>/dev/null) || fail 'Unable to list the key in TARE_SIGNING_KEY.'
	[[ -z $(awk -F: '$1 == "sec" && $15 != "#"' <<<"$secrets") ]] ||
		fail "TARE_SIGNING_KEY has the main key's secret: give it that of the signing subkey alone."
	local sign=(gpg --batch --quiet --no-tty --pinentry-mode error)
	if ! "${sign[@]}" --output "$dist/InRelease" --clearsign "$dist/Release" 2>"$work/gpg.log" ||
		! "${sign[@]}" --output "$dist/Release.gpg" --armor --detach-sign "$dist/Release" 2>"$work/gpg.log"; then
		fail "Unable to sign the index: $(tail -n 1 "$work/gpg.log")"
	fi

	mkdir -p -- "$site"
	rm -rf -- "${site:?}/pool" "${site:?}/dists"
	cp -R -- "$new/." "$site/"
}

# read_package DEBS_DIR: the address, the suite and the file of the public key that the package gives computers.
read_package() {
	local found=("$1"/tare-archive-keyring*.deb) source=$work/package/etc/apt/sources.list.d/tare.sources
	[[ ${#found[@]} == 1 && -e ${found[0]} ]] || fail "$1 does not have one tare-archive-keyring package."
	dpkg-deb -x "${found[0]}" "$work/package" 2>/dev/null || fail "Unable to read ${found[0]}."
	address=$(sed -n 's|^URIs: https://||p' "$source")
	suite=$(sed -n 's/^Suites: //p' "$source")
	keyring=$work/package/usr/share/keyrings/tare-archive-keyring.gpg
}

# signing_subkeys: those of the package's key that are neither expired nor revoked, each as "FINGERPRINT END", with the
# end in seconds: the main key's when that comes first, and the year 9999 when there is none.
signing_subkeys() {
	gpg --batch --with-colons --show-keys "$keyring" 2>/dev/null | awk -F: '
		function end(time) { return time == "" ? 253402300799 : time + 0 }
		$1 == "pub" {main_good = $2 !~ /[eirn]/; main_end = end($7); good = 0}
		$1 == "sub" {good = main_good && $2 !~ /[eirn]/ && $12 ~ /s/; last = end($7); if (main_end < last) last = main_end}
		$1 == "fpr" && good {printf "%s %.0f\n", $10, last; good = 0}'
}

# signed_by_key [--output TEXT] FILE...: whether the file, or the signature and its file, has one signature, by one of
# those subkeys. The text that is signed goes to the file TEXT.
# gpgv also ends with 0 for a key that has expired or was revoked: its status lines tell.
signed_by_key() {
	local status signer
	status=$(gpgv --status-fd 1 --keyring "$keyring" "$@" 2>/dev/null) || return 1
	[[ $(awk '$2 ~ /^(GOOD|BAD|ERR|EXP|EXPKEY|REVKEY)SIG$/ {print $2}' <<<"$status") == GOODSIG ]] || return 1
	signer=$(awk '$2 == "VALIDSIG" {print $3}' <<<"$status")
	[[ $'\n'$(signing_subkeys) == *$'\n'"$signer "* ]]
}

# signed_index DIST NAME: whether the key signed DIST/InRelease, and it is one clear-signed block with nothing before or
# after it, with the text of DIST/Release. apt takes no other. NAME is what a message calls DIST.
signed_index() {
	signed_by_key --output "$work/signed" "$1/InRelease" ||
		fail "$2/InRelease is not signed by the key in tare-archive-keyring."
	awk '/^-----/ {marks = marks $0; if (!first) first = NR; last = NR}
		END {exit !(first == 1 && last == NR && marks == "-----BEGIN PGP SIGNED MESSAGE-----" \
			"-----BEGIN PGP SIGNATURE-----" "-----END PGP SIGNATURE-----")}' "$1/InRelease" ||
		fail "$2/InRelease is not one clear-signed block with nothing around it."
	cmp -s -- "$work/signed" "$1/Release" || fail "$2/InRelease does not have the text of Release."
}

# listed LIST FILE SHA256 SIZE: ends the script unless the file is there with that sum and size, which LIST gives it.
listed() {
	[[ -f $2 ]] || fail "$2 is missing."
	[[ $(stat -c %s -- "$2") == "$4" && $(sha256sum <"$2") == "$3  -" ]] || fail "$2 is not the file that $1 lists."
}

# check DEBS_DIR
check() {
	local url file end last=0
	read_package "$1"
	[[ $address != *.example.org ]] ||
		fail "$address is a placeholder: set the repository's address in packages/repository.conf."
	[[ -s $keyring ]] || fail 'The tare-archive-keyring package has no key.'
	# The one that ends last counts: it is there to follow the others, and computers have it with this release.
	while read -r _ end; do
		((end <= last)) || last=$end
	done < <(signing_subkeys)
	((last > 0)) || fail "The key in tare-archive-keyring has no signing subkey that is still valid."
	((last - EPOCHSECONDS >= 90 * 86400)) ||
		fail "The signing subkey in tare-archive-keyring has $(((last - EPOCHSECONDS) / 86400)) days left, and a release needs 90: renew it first."
	url=${TARE_REPOSITORY_URL:-https://$address}/dists/$suite
	mkdir -- "$work/live"
	for file in InRelease Release; do
		curl -fsSL --proto '=https,file' --retry 3 --retry-all-errors -o "$work/live/$file" "$url/$file" \
			2>"$work/curl.log" ||
			fail "Unable to download $url/$file: $(tail -n 1 "$work/curl.log")"
	done
	signed_index "$work/live" "$url"
}

# verify SITE_DIR DEBS_DIR
verify() {
	local dist file sum size
	read_package "$2"
	[[ -s $keyring ]] || fail 'The tare-archive-keyring package has no key.'
	dist=$1/dists/$suite
	signed_index "$dist" "$dist"
	signed_by_key "$dist/Release.gpg" "$dist/Release" ||
		fail "$dist/Release is not signed by the key in tare-archive-keyring."
	for file in main/binary-amd64/Packages main/binary-amd64/Packages.gz; do
		read -r sum size < <(awk -v file="$file" '/^[^ ]/ {on = $1 == "SHA256:"}
			on && $3 == file {print $1, $2}' "$dist/Release") || fail "$dist/Release does not list $file."
		listed Release "$dist/$file" "$sum" "$size"
	done
	while read -r sum size file; do
		listed Packages "$1/$file" "$sum" "$size"
	done < <(awk '
		function package() { if (some) print sum, size, file; some = 0; sum = size = file = "none" }
		BEGIN {package()}
		/./ {some = 1}
		/^SHA256: / {sum = $2}
		/^Size: / {size = $2}
		/^Filename: / {file = $2}
		/^$/ {package()}
		END {package()}' "$dist/main/binary-amd64/Packages")
}

"$@"
