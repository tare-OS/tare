# shellcheck shell=bash
# Tare: the tests of Tare's own packages. The test file at the top of the repository reads this file and runs its
# tests; test_dir, pass and the tags are its own.
: "${test_dir:?run these with: bash test}"

# The packages, built once for all the tests of a run, in $test_dir/packages.
build_packages() {
	[[ -d $test_dir/packages ]] || packages/build.sh 0.1.0~test "$test_dir/packages"
}

# package_files NAME: the files and links in that built package, sorted, as ./usr/share/...
package_files() {
	dpkg-deb --fsys-tarfile "$test_dir/packages/$1"_*.deb | tar -t | sed '/\/$/d' | LC_ALL=C sort
}

# Tare's apt source: turned off, and without a key, until the repository has both an address and a key.
test_packages_keyring() {
	local root="$test_dir/packages-keyring" bad key=/usr/share/keyrings/tare-archive-keyring.gpg
	local source=etc/apt/sources.list.d/tare.sources
	mkdir -p "$root/empty"
	build_packages
	[[ $(ls "$test_dir/packages") == tare-archive-keyring_0.1.0~test_all.deb* ]]
	[[ -z $(find "$test_dir/packages" -type f ! -name '*_0.1.0~test_all.deb') ]]
	dpkg-deb -x "$test_dir/packages"/tare-archive-keyring_*.deb "$root/fs"
	diff -u <(printf '%s\n' 'Types: deb' 'URIs: https://apt.example.org' 'Suites: forky' 'Components: main' \
		"Signed-By: $key" 'Enabled: no') "$root/fs/$source"
	[[ ! -e $root/fs$key ]]
	diff -u <(printf '%s\n' "./$source" ./usr/share/doc/tare-archive-keyring/changelog.gz \
		./usr/share/doc/tare-archive-keyring/copyright ./usr/share/lintian/overrides/tare-archive-keyring) \
		<(package_files tare-archive-keyring)
	[[ $(dpkg-deb -f "$test_dir/packages"/tare-archive-keyring_*.deb Architecture) == all ]]
	# xz, whatever the build machine's default is.
	ar t "$test_dir/packages"/tare-archive-keyring_*.deb | grep -Fqx data.tar.xz

	# A key alone does not turn the source on while the address is the placeholder. Debian's CD key stands in for Tare's.
	cp -R packages "$root/tree"
	cp installers/debian-cd-key.asc "$root/tree/keyring/tare-archive-keyring.asc"
	TARE_PACKAGES_DIR="$root/tree" packages/build.sh 0.1.0 "$root/key"
	dpkg-deb -x "$root/key/tare-archive-keyring_0.1.0_all.deb" "$root/key/fs"
	grep -Fqx 'Enabled: no' "$root/key/fs/$source"
	[[ ! -e $root/key/fs$key ]]
	# With an address too, the source is on and the key is there, as apt reads it: not armored.
	sed -i 's/^address=.*/address=apt.tare.test/' "$root/tree/repository.conf"
	TARE_PACKAGES_DIR="$root/tree" packages/build.sh 0.1.0 "$root/both"
	dpkg-deb -x "$root/both/tare-archive-keyring_0.1.0_all.deb" "$root/both/fs"
	diff -u <(printf '%s\n' 'Types: deb' 'URIs: https://apt.tare.test' 'Suites: forky' 'Components: main' \
		"Signed-By: $key" 'Enabled: yes') "$root/both/fs/$source"
	cmp <(gpg --batch --dearmor <installers/debian-cd-key.asc) "$root/both/fs$key"
	# An address alone does not turn it on either.
	rm "$root/tree/keyring/tare-archive-keyring.asc"
	TARE_PACKAGES_DIR="$root/tree" packages/build.sh 0.1.0 "$root/address"
	dpkg-deb -x "$root/address/tare-archive-keyring_0.1.0_all.deb" "$root/address/fs"
	grep -Fqx 'Enabled: no' "$root/address/fs/$source"
	[[ ! -e $root/address/fs$key ]]

	for bad in '' v0.1.0 '0.1.0 x' 0.1.0-rc.1; do
		if packages/build.sh "$bad" "$root/out" 2>/dev/null; then return 1; fi
	done
	if PATH="$root/empty" "$BASH" packages/build.sh 0.1.0 "$root/out" 2>"$root/err"; then return 1; fi
	grep -Fqx 'build: debhelper is required: make setup' "$root/err"
	[[ ! -e $root/out ]]
	[[ $(grep -rlF apt.example.org packages installers .github Makefile) == packages/repository.conf ]]
	pass "Tare's apt source: turned off without an address or a key, on with both, and bad versions refused"
}
