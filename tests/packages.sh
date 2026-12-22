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

# The tests below run dpkg in a throwaway folder that stands for a system's /. They set fs to it, and tools to the
# folder that is all of PATH there.

# dpkg_tools DIR: a folder for PATH with dpkg, what dpkg needs and what the packages' scripts run, and nothing else.
# No test reaches this computer's GRUB, firmware or boot screen that way: grub-install, efibootmgr and update-grub are
# in it only as the stand-ins of grub_stand_ins, and Plymouth's, the initramfs's and the alternatives' as those of
# boot_stand_ins.
dpkg_tools() {
	local name file
	mkdir -p "$1"
	for name in sh dpkg dpkg-deb dpkg-split dpkg-divert rm tar diff ldconfig start-stop-daemon ln readlink sed cat mkdir \
		cp mv; do
		file=$(PATH=$PATH:/usr/sbin:/sbin type -P "$name")
		ln -s "$file" "$1/$name"
	done
}

# dpkg_in ARGUMENT...: dpkg at work in $fs, with root's rights there alone. What it says is in $fs.log, and what it
# and the packages' scripts say on stderr in $fs.err, in English whatever this computer's language is; both are shown
# only when it fails. Its own log would be this computer's /var/log/dpkg.log, whatever --root says.
dpkg_in() {
	if ! fakeroot -- env LC_ALL=C PATH="$tools" dpkg --root="$fs" --log=/dev/null --force-script-chrootless \
		--force-not-root "$@" >"$fs.log" 2>"$fs.err"; then
		cat "$fs.log" "$fs.err" >&2
		return 1
	fi
}

# in_fs PATH: the file of $fs that PATH names in that system. A link is followed inside $fs, where a program of
# this computer would follow it to this computer's own files.
in_fs() {
	local path=$1 target
	while [[ -L $fs$path ]]; do
		target=$(readlink "$fs$path")
		[[ $target == /* ]] || target=${path%/*}/$target
		path=$target
	done
	printf '%s\n' "$fs$path"
}

# grub_name [menu]: the name GRUB goes by in $fs, read the way grub-install and GRUB's package scripts read their
# settings, or with "menu" the way grub-mkconfig does, which sets grub_mkconfig_dir first. Debian's own setting,
# in /etc/default/grub, is the system's NAME.
grub_name() {
	local file files=()
	for file in "$fs"/etc/default/grub.d/*.cfg; do
		files+=("$(in_fs "${file#"$fs"}")")
	done
	# shellcheck disable=SC2016 # the variables of the settings, read in sh as GRUB reads them
	(cd "$fs" && sh -c '[ "$1" != menu ] || grub_mkconfig_dir=/etc/grub.d; shift
		GRUB_DISTRIBUTOR=$(. usr/lib/os-release; echo "$NAME"); for x; do . "$x"; done; echo "$GRUB_DISTRIBUTOR"' \
		sh "${1-}" "${files[@]}")
}

# The system's name: Tare's from the moment the package is unpacked, through updates of base-files and of the
# package, and Debian's again when it is removed.
test_packages_release() {
	local root="$test_dir/packages-release" fs tools release n deb
	fs=$root/fs tools=$root/tools
	mkdir -p "$root"
	build_packages
	release=$test_dir/packages/tare-release_0.1.0~test_all.deb
	[[ $(dpkg-deb -f "$release" Architecture) == all ]]
	diff -u <(printf '%s\n' ./etc/default/grub.d/tare-release.cfg ./etc/dpkg/origins/tare ./etc/issue ./etc/issue.net \
		./usr/lib/os-release ./usr/libexec/tare/grub-name ./usr/share/doc/tare-release/changelog.gz \
		./usr/share/doc/tare-release/copyright ./usr/share/tare/grub-release.cfg ./usr/share/tare/issue \
		./usr/share/tare/issue.net) <(package_files tare-release)
	# One plain file in /etc, the only one dpkg keeps when the package is removed; the others there are links.
	[[ $(dpkg-deb --fsys-tarfile "$release" | tar -tv | awk '/^-/ && $NF ~ /^\.\/etc\// {print $NF}') == ./etc/dpkg/origins/tare ]]
	[[ $(dpkg-deb --info "$release" conffiles) == /etc/dpkg/origins/tare ]]
	dpkg-deb --fsys-tarfile "$release" | tar -tv | grep -q '^-rwxr-xr-x .* \./usr/libexec/tare/grub-name$'
	dpkg-deb -x "$release" "$root/files"
	[[ $(readlink "$root/files/etc/issue") == /usr/share/tare/issue ]]
	[[ $(readlink "$root/files/etc/issue.net") == /usr/share/tare/issue.net ]]
	[[ $(readlink "$root/files/etc/default/grub.d/tare-release.cfg") == /usr/share/tare/grub-release.cfg ]]
	diff -u <(printf '%s\n' 'Tare \n \l' '') "$root/files/usr/share/tare/issue"
	diff -u <(echo Tare) "$root/files/usr/share/tare/issue.net"
	diff -u <(printf '%s\n' 'Vendor: Tare' 'Parent: Debian') "$root/files/etc/dpkg/origins/tare"
	[[ $(grep -v '^#' "$root/files/usr/share/tare/grub-release.cfg") == GRUB_DISTRIBUTOR=Tare ]]

	# base-files, as far as Tare takes its place, and essential as it is: version N calls the system DebianN.
	for n in 1 2; do
		deb=$root/base$n
		mkdir -p "$deb/DEBIAN" "$deb/usr/lib" "$deb/etc/dpkg/origins"
		printf '%s\n' 'Package: base-files' "Version: $n" 'Architecture: all' 'Essential: yes' \
			'Maintainer: Nobody <nobody@tare.test>' 'Description: stand-in for base-files' >"$deb/DEBIAN/control"
		printf '%s\n' /etc/issue /etc/issue.net /etc/dpkg/origins/debian >"$deb/DEBIAN/conffiles"
		cat >"$deb/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if [ ! -e "$DPKG_ROOT/etc/dpkg/origins/default" ]; then
	ln -sf debian "$DPKG_ROOT/etc/dpkg/origins/default"
fi
EOF
		chmod 755 "$deb/DEBIAN/postinst"
		echo "NAME=Debian$n" >"$deb/usr/lib/os-release"
		ln -s ../usr/lib/os-release "$deb/etc/os-release"
		echo "Debian $n" >"$deb/etc/issue"
		echo "Debian $n for the network" >"$deb/etc/issue.net"
		echo 'Vendor: Debian' >"$deb/etc/dpkg/origins/debian"
		dpkg-deb --root-owner-group -b "$deb" "$deb.deb" >/dev/null
	done

	# warned [FILE...]: dpkg-divert's warning for each of Debian's files, as the last dpkg_in said them, and nothing
	# else on stderr. They come when a file of base-files, which is essential, is moved aside: at an install, and
	# not at an update. fakeroot's own line, which it prints now and then, does not count.
	warned() {
		diff -u <(for file; do
			echo "dpkg-divert: warning: diverting file '$file' from an Essential package with rename is dangerous, use --no-rename"
		done) <(grep -v '^libfakeroot internal error: ' "$fs.err" || true)
	}
	# The system as the four things that change show it: its name, the first line of the login text, dpkg's vendor,
	# and the name in Debian's file while that is moved aside.
	state() {
		printf '%s|%s|%s|%s\n' "$(sed -n 's/^NAME=//p' "$fs/usr/lib/os-release")" "$(head -n1 "$(in_fs /etc/issue)")" \
			"$(readlink "$fs/etc/dpkg/origins/default")" "$(sed -n 's/^NAME=//p' "$fs/usr/lib/os-release.debian" 2>/dev/null || true)"
	}
	# A computer with a BIOS, or a container: no /sys/firmware/efi, and no program of GRUB's. GRUB's folder is there
	# to show that nothing touches it.
	dpkg_tools "$tools"
	mkdir -p "$fs/var/lib/dpkg" "$fs/boot/efi/EFI/debian"
	echo loader >"$fs/boot/efi/EFI/debian/grubx64.efi"
	dpkg_in -i "$root/base1.deb"
	[[ $(state) == 'Debian1|Debian 1|debian|' ]]
	dpkg_in --unpack "$release"
	warned /usr/lib/os-release /etc/issue /etc/issue.net
	# Cut off before configure: the name is Tare's already, and so is GRUB's setting, for both of its readers.
	grep -A1 '^Package: tare-release$' "$fs/var/lib/dpkg/status" | grep -qx 'Status: install ok unpacked'
	[[ $(state) == '"Tare"|Tare \n \l|debian|Debian1' ]]
	[[ $(grub_name) == Tare ]]
	[[ $(grub_name menu) == Tare ]]
	dpkg_in --configure -a
	warned
	[[ $(state) == '"Tare"|Tare \n \l|tare|Debian1' ]]
	dpkg_in --audit
	[[ ! -s $fs.log && ! -s $fs.err ]]
	dpkg_in -i "$root/base2.deb"
	warned
	[[ $(state) == '"Tare"|Tare \n \l|tare|Debian2' ]]
	[[ $(<"$fs/etc/issue.debian") == 'Debian 2' && $(<"$fs/etc/issue.net.debian") == 'Debian 2 for the network' ]]
	[[ $(<"$(in_fs /etc/issue.net)") == Tare && $(readlink "$fs/etc/os-release") == ../usr/lib/os-release ]]
	dpkg_in -i "$release"
	warned
	[[ $(state) == '"Tare"|Tare \n \l|tare|Debian2' ]]
	diff -u <(printf '%s\n' 'PRETTY_NAME="Tare"' 'NAME="Tare"' ID=tare ID_LIKE=debian VERSION_CODENAME=forky LOGO=tare-logo \
		'HOME_URL="https://github.com/tare-OS/tare"' 'SUPPORT_URL="https://github.com/tare-OS/tare"' \
		'BUG_REPORT_URL="https://github.com/tare-OS/tare/issues"') "$fs/usr/lib/os-release"
	# Removed: Debian's files are back, as base-files last updated them. Purged: nothing of Tare's is left.
	dpkg_in -r tare-release
	warned
	[[ $(state) == 'Debian2|Debian 2|debian|' ]]
	[[ $(<"$fs/etc/issue.net") == 'Debian 2 for the network' && ! -L $fs/etc/issue && ! -L $fs/etc/issue.net ]]
	dpkg_in -P tare-release
	dpkg_in --audit
	[[ ! -s $fs.log && ! -s $fs.err && ! -s $fs/var/lib/dpkg/diversions ]]
	[[ -z $(cd "$fs" && find . -name '*.debian' -o -path '*tare*') ]]
	dpkg_in -i "$release"
	warned /usr/lib/os-release /etc/issue /etc/issue.net
	[[ $(state) == '"Tare"|Tare \n \l|tare|Debian2' ]]
	[[ $(grub_name) == Tare && $(grub_name menu) == Tare ]]
	[[ $(ls "$fs/boot/efi/EFI") == debian && $(<"$fs/boot/efi/EFI/debian/grubx64.efi") == loader ]]

	# An install that fails while it unpacks gives Debian's files back: dpkg then runs the new package's postrm.
	dpkg_in -P tare-release
	dpkg-deb -e "$release" "$root/control"
	if ! fakeroot -- env LC_ALL=C DPKG_ROOT="$fs" PATH="$tools" sh "$root/control/preinst" install 2>"$fs.err"; then
		cat "$fs.err" >&2
		return 1
	fi
	warned /usr/lib/os-release /etc/issue /etc/issue.net
	[[ ! -e $fs/usr/lib/os-release && -s $fs/var/lib/dpkg/diversions ]]
	fakeroot -- env DPKG_ROOT="$fs" PATH="$tools" sh "$root/control/postrm" abort-install
	[[ $(state) == 'Debian2|Debian 2|debian|' && ! -s $fs/var/lib/dpkg/diversions ]]
	pass "The system's name: Tare's once unpacked, through updates of base-files, and Debian's again when removed"
}

# grub_stand_ins DIR: grub-install, efibootmgr, update-grub and debconf-show for PATH, in DIR, as far as Tare's
# scripts can tell them from the real ones. They keep in DIR.state what a test looks at: log, each call of the first
# three on a line; firmware, the boot entries as efibootmgr prints them; answers, what debconf has of GRUB's, as
# debconf-show prints it; and fail, the one thing that is to go wrong.
grub_stand_ins() {
	mkdir -p "$1.state"
	cat >"$1/grub-install" <<'EOF'
#!/bin/sh
# GRUB under the name of its setting, which is Tare's: its folder, and its entry in the firmware, first in the order.
state=${0%/*}.state
echo "grub-install${*:+ $*}" >>"$state/log"
fail=$(cat "$state/fail")
case $* in
'' | --force-extra-removable) ;;
*)
	echo "grub-install: not a call the tests know: $*" >&2
	exit 64
	;;
esac
echo 'Installing for x86_64-efi platform.' >&2
if [ "$fail" = install ]; then
	echo 'grub-install: error: cannot find EFI directory.' >&2
	exit 1
fi
mkdir -p "$DPKG_ROOT/boot/efi/EFI/tare"
for file in shimx64.efi grubx64.efi mmx64.efi fbx64.efi BOOTX64.CSV grub.cfg; do
	[ "$fail" = "$file" ] || echo "Tare's $file" >"$DPKG_ROOT/boot/efi/EFI/tare/$file"
done
order=$(sed -n 's/^BootOrder: //p' "$state/firmware")
if [ "$fail" = order ]; then order=$order,0004; else order=0004,$order; fi
sed -i "s/^BootOrder: .*/BootOrder: $order/" "$state/firmware"
printf 'Boot0004* tare\tHD(1,GPT,2222,0x800,0x1e8000)/\\EFI\\tare\\shimx64.efi\n' >>"$state/firmware"
echo 'Installation finished. No error reported.' >&2
EOF
	cat >"$1/efibootmgr" <<'EOF'
#!/bin/sh
state=${0%/*}.state
echo "efibootmgr${*:+ $*}" >>"$state/log"
fail=$(cat "$state/fail")
case $* in
'')
	if [ "$fail" = list ]; then
		echo 'EFI variables are not supported on this system.' >&2
		exit 2
	fi
	cat "$state/firmware"
	;;
'-q -b '????' -B')
	if [ "$fail" = delete ]; then
		echo 'Could not delete variable: Permission denied' >&2
		exit 5
	fi
	sed -i "/^Boot$3[* ]/d; /^BootOrder: /{s/$3//; s/,,/,/; s/ ,/ /; s/,\$//}" "$state/firmware"
	;;
*)
	echo "efibootmgr: not a call the tests know: $*" >&2
	exit 64
	;;
esac
EOF
	cat >"$1/update-grub" <<'EOF'
#!/bin/sh
state=${0%/*}.state
echo "update-grub${*:+ $*}" >>"$state/log"
echo 'Generating grub configuration file ...' >&2
if [ "$(cat "$state/fail")" = menu ]; then
	echo '/usr/sbin/grub-probe: error: cannot find a device for / (is /dev mounted?).' >&2
	exit 1
fi
echo done >&2
EOF
	cat >"$1/debconf-show" <<'EOF'
#!/bin/sh
state=${0%/*}.state
if [ "$(cat "$state/fail")" = answers ] || [ "$1" != grub-efi-amd64 ]; then
	echo 'debconf: DbDriver "config": could not open /var/cache/debconf/config.dat' >&2
	exit 1
fi
cat "$state/answers"
EOF
	chmod +x "$1/grub-install" "$1/efibootmgr" "$1/update-grub" "$1/debconf-show"
}

# GRUB under Tare's name: moved once, on a computer with UEFI, and only when the new folder and its place in the
# firmware's order are sure; otherwise as it was, without failing the package.
test_packages_grub_name() {
	local root="$test_dir/packages-grub" fs tools state release efi what tab=$'\t'
	fs=$root/fs tools=$root/tools state=$root/tools.state efi=$root/fs/boot/efi/EFI
	# What is run where all goes well, up to the checks and to the end: with the removable copy, as after the
	# installer, and without it.
	local -r install='grub-install --force-extra-removable'
	local -r started="$install${tab}efibootmgr" moved="$install${tab}efibootmgr${tab}efibootmgr -q -b 0001 -B"
	local -r moved_plain="grub-install${tab}efibootmgr${tab}efibootmgr -q -b 0001 -B"
	build_packages
	release=$test_dir/packages/tare-release_0.1.0~test_all.deb
	dpkg_tools "$tools"
	dpkg_tools "$root/no-grub"
	grub_stand_ins "$tools"
	mkdir -p "$fs/var/lib/dpkg" "$root/debian"
	for what in shimx64.efi grubx64.efi mmx64.efi fbx64.efi BOOTX64.CSV grub.cfg; do
		echo "Debian's $what" >"$root/debian/$what"
	done

	# start [WHAT]: the computer as the installer leaves it, with WHAT to go wrong. GRUB is in Debian's folder, and
	# the firmware starts it first. Entry 0000 is another Debian's, on another disk, which is not Tare's to remove.
	# GRUB's answers are those of an install on an empty disk, where the installer turns on the copy in EFI/BOOT.
	start() {
		printf '%s\n' '  grub2/update_nvram: true' '* grub2/linux_cmdline_default: quiet' \
			'  grub2/force_efi_extra_removable: true' >"$state/answers"
		rm -rf "$efi"
		mkdir -p "$efi/BOOT"
		echo "Debian's shim" >"$efi/BOOT/BOOTX64.EFI"
		cp -R "$root/debian" "$efi/debian"
		printf '%s\n' 'BootCurrent: 0001' 'Timeout: 0 seconds' 'BootOrder: 0001,0000,0002' \
			"Boot0000* debian${tab}HD(1,GPT,1111,0x800,0x219800)/\\EFI\\debian\\shimx64.efi" \
			"Boot0001* debian${tab}HD(1,GPT,2222,0x800,0x1e8000)/\\EFI\\debian\\shimx64.efi" \
			"Boot0002* Internal Hard Disk${tab}PciRoot(0x0)/Pci(0x2,0x4)/NVMe(0x1,00)/HD(1,GPT,2222,0x800,0x1e8000)0000424f" \
			>"$state/firmware"
		echo "${1-}" >"$state/fail"
		: >"$state/log"
	}
	# calls: what was run of GRUB's and the firmware's, in order, with tabs between.
	calls() {
		paste -s "$state/log"
	}
	# as_it_was: Debian's folder and its entry in the firmware are untouched.
	as_it_was() {
		diff -r "$root/debian" "$efi/debian"
		grep -Fqx "Boot0001* debian${tab}HD(1,GPT,2222,0x800,0x1e8000)/\\EFI\\debian\\shimx64.efi" "$state/firmware"
	}
	# is_moved: GRUB is in Tare's folder and no longer in Debian's, the removable copy is as it was, the firmware
	# starts Tare's folder first, and the other Debian's entry is there.
	is_moved() {
		[[ $(ls "$efi") == $'BOOT\ntare' && $(<"$efi/BOOT/BOOTX64.EFI") == "Debian's shim" ]]
		diff <(ls "$root/debian") <(ls "$efi/tare")
		diff -u <(printf '%s\n' 'BootCurrent: 0001' 'Timeout: 0 seconds' 'BootOrder: 0004,0000,0002' \
			"Boot0000* debian${tab}HD(1,GPT,1111,0x800,0x219800)/\\EFI\\debian\\shimx64.efi" \
			"Boot0002* Internal Hard Disk${tab}PciRoot(0x0)/Pci(0x2,0x4)/NVMe(0x1,00)/HD(1,GPT,2222,0x800,0x1e8000)0000424f" \
			"Boot0004* tare${tab}HD(1,GPT,2222,0x800,0x1e8000)/\\EFI\\tare\\shimx64.efi") "$state/firmware"
	}
	# grub_name_move [PATH]: the script as the package has it, at work in $fs.
	grub_name_move() {
		DPKG_ROOT=$fs PATH=${1-$tools} "$root/files/usr/libexec/tare/grub-name" move 2>"$root/err"
	}
	# stays WHAT CALLS MESSAGE: with WHAT going wrong, the script ends with 0 after that one line, having run CALLS
	# and no more, and Debian's folder and entry are as they were.
	stays() {
		start "$1"
		grub_name_move
		diff -u <(echo "grub-name: GRUB keeps its folder EFI/debian and the firmware's entry for it: $3") "$root/err"
		[[ $(calls) == "$2" ]]
		as_it_was
	}

	# The script on its own. All goes well: Debian's entry and folder go, last, and nothing is said.
	dpkg-deb -x "$release" "$root/files"
	start
	grub_name_move
	[[ ! -s $root/err && $(calls) == "$moved" ]]
	is_moved
	# Each thing that can go wrong, with what the commands say themselves kept out of the one line.
	stays install "$install" 'grub-install failed (grub-install: error: cannot find EFI directory.).'
	stays grub.cfg "$install" 'grub-install left EFI/tare without grub.cfg.'
	stays shimx64.efi "$install" 'grub-install left EFI/tare without shimx64.efi.'
	stays list "$started" "efibootmgr did not list the firmware's boot entries."
	stays order "$started" "the firmware's first boot entry does not start EFI/tare."
	stays delete "$moved" 'efibootmgr did not remove the boot entry 0001.'
	# GRUB that was told to leave the firmware's entries alone is left alone: nothing is installed or removed.
	start
	sed -i 's|update_nvram: true|update_nvram: false|' "$state/answers"
	grub_name_move
	diff -u <(echo "grub-name: GRUB keeps its folder EFI/debian and the firmware's entry for it: GRUB is set up" \
		"not to change the firmware's boot entries (grub2/update_nvram), and its own package will use Tare's name" \
		'at its next update.') "$root/err"
	[[ -z $(calls) ]]
	as_it_was
	# GRUB without the removable copy is installed again without it, and moved the same.
	start
	sed -i 's|removable: true|removable: false|' "$state/answers"
	grub_name_move
	[[ ! -s $root/err && $(calls) == "$moved_plain" ]]
	is_moved
	# An answer that cannot be read is the default one, which is to change the entries and to make no removable
	# copy: debconf that fails, has no such question, or is not there.
	start answers
	grub_name_move
	[[ ! -s $root/err && $(calls) == "$moved_plain" ]]
	is_moved
	start
	: >"$state/answers"
	grub_name_move
	[[ ! -s $root/err && $(calls) == "$moved_plain" ]]
	is_moved
	start
	mv "$tools/debconf-show" "$root/debconf-show"
	grub_name_move
	mv "$root/debconf-show" "$tools/debconf-show"
	[[ ! -s $root/err && $(calls) == "$moved_plain" ]]
	is_moved
	# Where the firmware has lost the entry of Debian's folder, the folder still goes, and the other Debian's entry
	# is still not touched.
	start
	sed -i '/^Boot0001/d; s/^BootOrder: 0001,/BootOrder: /' "$state/firmware"
	grub_name_move
	[[ ! -s $root/err && $(calls) == "$started" ]]
	is_moved
	# A file that GRUB did not put in Debian's folder is not deleted with it.
	start
	echo "somebody's" >"$efi/debian/other.efi"
	grub_name_move
	grep -Fqx "grub-name: GRUB keeps its folder EFI/debian and the firmware's entry for it: grub-install left EFI/tare without other.efi." "$root/err"
	[[ $(<"$efi/debian/other.efi") == "somebody's" && $(calls) == "$install" ]]
	# Nothing to move: GRUB is not in Debian's folder, or there is no GRUB to install.
	start
	rm -r "$efi/debian"
	grub_name_move
	[[ ! -s $root/err && -z $(calls) ]]
	start
	grub_name_move "$root/no-grub"
	[[ ! -s $root/err && -z $(calls) ]]
	as_it_was
	if DPKG_ROOT=$fs PATH=$tools "$root/files/usr/libexec/tare/grub-name" 2>"$root/err"; then return 1; fi
	[[ $(<"$root/err") == 'grub-name: usage: grub-name move' ]]

	# The package. With UEFI and GRUB, its first install moves GRUB and then writes the menu anew; an update of it
	# writes the menu alone, also where GRUB is in Debian's folder.
	mkdir -p "$fs/sys/firmware/efi" "$fs/boot/grub"
	: >"$fs/boot/grub/grub.cfg"
	start
	dpkg_in -i "$release"
	[[ $(calls) == "$moved${tab}update-grub" ]]
	is_moved
	start
	dpkg_in -i "$release"
	[[ $(calls) == update-grub ]]
	as_it_was
	# The move that fails, and the menu that is not written, each say a line and leave the package set up.
	dpkg_in -P tare-release
	start order
	dpkg_in -i "$release"
	[[ $(calls) == "$started${tab}update-grub" ]]
	as_it_was
	[[ $(grep -c '^grub-name: ' "$fs.err") == 1 ]]
	dpkg_in -P tare-release
	start menu
	dpkg_in -i "$release"
	[[ $(calls) == "$moved${tab}update-grub" ]]
	grep -Fqx "tare-release: update-grub failed, so GRUB's menu keeps the name it had." "$fs.err"
	dpkg_in --audit
	[[ ! -s $fs.log && ! -s $fs.err ]]
	# With a BIOS there is no folder to move, only the menu; and GRUB that has no menu yet gets none.
	dpkg_in -P tare-release
	rmdir "$fs/sys/firmware/efi"
	start
	dpkg_in -i "$release"
	[[ $(calls) == update-grub ]]
	as_it_was
	dpkg_in -P tare-release
	rm "$fs/boot/grub/grub.cfg"
	start
	dpkg_in -i "$release"
	[[ -z $(calls) ]]
	# A container on a computer with UEFI, or the image's build: no program of GRUB's, and nothing is done.
	dpkg_in -P tare-release
	mkdir "$fs/sys/firmware/efi"
	: >"$fs/boot/grub/grub.cfg"
	start
	tools=$root/no-grub dpkg_in -i "$release"
	[[ -z $(calls) ]]
	as_it_was
	dpkg_in --audit
	[[ ! -s $fs.log && ! -s $fs.err ]]
	pass "GRUB's name: moved to Tare's once, with UEFI, when the new folder and entry are sure; otherwise as it was"
}

# alternatives_stand_in DIR: update-alternatives for PATH, in DIR: dpkg's own, held to the folder DPKG_ROOT with
# every path it writes to, so that what it is told is checked as it would be on a computer. With no DPKG_ROOT, which
# would be this computer, it does nothing and fails.
alternatives_stand_in() {
	cat >"$1/update-alternatives" <<EOF
#!/bin/sh
if [ -z "\$DPKG_ROOT" ]; then
	echo 'update-alternatives: the tests run this in a throwaway folder only' >&2
	exit 64
fi
exec '$(PATH=$PATH:/usr/sbin:/sbin type -P update-alternatives)' --root "\$DPKG_ROOT" --log /dev/null "\$@"
EOF
	chmod +x "$1/update-alternatives"
}

# boot_stand_ins DIR: plymouth-set-default-theme and update-initramfs for PATH, in DIR, as far as Tare's scripts can
# tell them from the real ones. They keep in DIR.state what a test looks at: log, each call that changes something on
# a line; theme, the one that is chosen, or nothing; and fail, the one thing that is to go wrong.
boot_stand_ins() {
	mkdir -p "$1.state"
	: >"$1.state/log"
	: >"$1.state/theme"
	: >"$1.state/fail"
	cat >"$1/plymouth-set-default-theme" <<'EOF'
#!/bin/sh
# As the real one, it answers with Debian's theme when none is chosen or the chosen one is not there, and does not
# choose one that is not there.
state=${0%/*}.state
theme_file() {
	echo "$DPKG_ROOT/usr/share/plymouth/themes/$1/$1.plymouth"
}
if [ $# = 0 ]; then
	theme=$(cat "$state/theme")
	[ -n "$theme" ] && [ -e "$(theme_file "$theme")" ] || theme=ceratopsian
	echo "$theme"
	exit
fi
echo "plymouth-set-default-theme $*" >>"$state/log"
if [ "$(cat "$state/fail")" = theme ]; then
	echo 'plymouth-set-default-theme: failed' >&2
	exit 1
fi
case $* in
--reset) : >"$state/theme" ;;
'-R '*)
	[ -e "$(theme_file "$2")" ] || exit 1
	echo "$2" >"$state/theme"
	echo 'update-initramfs: Generating /boot/initrd.img'
	;;
*)
	echo "plymouth-set-default-theme: not a call the tests know: $*" >&2
	exit 64
	;;
esac
EOF
	cat >"$1/update-initramfs" <<'EOF'
#!/bin/sh
state=${0%/*}.state
echo "update-initramfs${*:+ $*}" >>"$state/log"
[ "$(cat "$state/fail")" != initramfs ]
EOF
	chmod +x "$1/plymouth-set-default-theme" "$1/update-initramfs"
}

# Tare's look before anybody logs in and on a new desktop: the logos and emblems in Debian's places, the boot screen
# and the wallpaper. What the person chose in their place stays.
test_packages_branding() {
	local root="$test_dir/packages-branding" fs tools state branding files themes flat kind size file schemas
	local args=() choose='plymouth-set-default-theme -R tare' rebuild='update-initramfs -u'
	fs=$root/fs tools=$root/tools state=$root/tools.state files=$root/files themes=$root/fs/usr/share/plymouth/themes
	mkdir -p "$root"
	build_packages
	branding=$test_dir/packages/tare-branding_0.1.0~test_all.deb
	dpkg-deb -x "$branding" "$files"
	[[ $(dpkg-deb -f "$branding" Architecture) == all ]]
	# After Plymouth, debhelper adds the backend that GNOME's settings need.
	[[ $(dpkg-deb -f "$branding" Depends) == 'plymouth, plymouth-themes, '*gsettings-backend ]]
	[[ ! -e $files/etc ]]

	# The pictures: Debian's twelve names for the logos, and the twelve emblems, each as big as its name says.
	diff -u <(printf '%s\n' logo-128.png logo-256.png logo-64.png logo-text-128.png logo-text-256.png logo-text-64.png \
		logo-text-version-128.png logo-text-version-256.png logo-text-version-64.png logo-text-version.svg logo-text.svg logo.svg) \
		<(package_files tare-branding | sed -n 's#^\./usr/share/tare/logos/##p')
	cmp "$files/usr/share/tare/logos/logo-text-version-64.png" logos/tare-boot.png
	diff -u <(for kind in '' -symbolic -white; do
		printf '%s\n' "emblem-vendor$kind-128.png" "emblem-vendor$kind-256.png" "emblem-vendor$kind-64.png" "emblem-vendor$kind.svg"
	done | LC_ALL=C sort) <(package_files tare-branding | sed -n 's#^\./usr/share/tare/emblems/##p')
	# png_size FILE: its width and height, from its header.
	png_size() {
		od -An -tu1 -j16 -N8 "$1" | awk '{print $3 * 256 + $4, $7 * 256 + $8}'
	}
	for size in 64 128 256; do
		cmp "$files/usr/share/tare/logos/logo-$size.png" "logos/tare-logo-$size.png"
		for kind in '' -symbolic -white; do
			[[ $(png_size "$files/usr/share/tare/emblems/emblem-vendor$kind-$size.png") == "$size $size" ]]
		done
	done
	cmp "$files/usr/share/tare/logos/logo.svg" logos/tare-logo.svg
	cmp "$files/usr/share/tare/emblems/emblem-vendor.svg" logos/tare-logo.svg
	cmp "$files/usr/share/icons/hicolor/scalable/apps/tare-logo.svg" logos/tare-logo.svg
	cmp "$files/usr/share/backgrounds/tare/tare-wallpaper-dark.svg" logos/tare-wallpaper-dark.svg
	# The white emblem has no brass, the symbolic one a single colour.
	if grep -qi e5a50a "$files"/usr/share/tare/emblems/emblem-vendor-{white,symbolic}.svg; then return 1; fi
	grep -Fq '<circle cx="32" cy="32" r="28" fill="#ffffff"' "$files/usr/share/tare/emblems/emblem-vendor-white.svg"
	grep -Fq '<circle cx="32" cy="32" r="28" fill="#241f31"' "$files/usr/share/tare/emblems/emblem-vendor-symbolic.svg"
	mkdir -p "$root/dh"
	ln -s "$(type -P true)" "$root/dh/dh"
	if PATH="$root/dh" "$BASH" packages/build.sh 0.1.0 "$root/out" 2>"$root/err"; then return 1; fi
	grep -Fqx 'build: librsvg2-bin is required: make setup' "$root/err"

	# The alternative: Tare's folder at 60, with desktop-base's own twelve slave names.
	flat=$(tr -s '\\\n\t' ' ' <packages/debian/tare-branding.postinst | tr -s ' ')
	[[ $flat == *'update-alternatives --install /usr/share/images/vendor-logos vendor-logos /usr/share/tare/logos 60 '* ]]
	for kind in '' -symbolic -white; do
		for size in 64 128 256 scalable; do
			[[ $flat == *"--slave /usr/share/icons/vendor/"*" emblem-vendor$kind-$size /usr/share/tare/emblems/"* ]]
		done
	done

	# boot-theme on its own, in the unpacked package. The boot screen is Plymouth's spinner with its pictures, and
	# Tare's mark as its watermark, in the middle of the screen where the firmware has no logo.
	dpkg_tools "$tools"
	dpkg_tools "$root/no-plymouth"
	alternatives_stand_in "$tools"
	alternatives_stand_in "$root/no-plymouth"
	boot_stand_ins "$tools"
	# plymouth_themes DIR: Plymouth's own themes there, as far as Tare's scripts look at them.
	plymouth_themes() {
		local name
		for name in spinner bgrt ceratopsian; do
			mkdir -p "$1/$name"
			echo "Plymouth's own" >"$1/$name/$name.plymouth"
		done
		echo throbber >"$1/spinner/throbber-0001.png"
		echo lock >"$1/spinner/lock.png"
	}
	# boot_theme ARGUMENT...: the script, at work in the unpacked package.
	boot_theme() {
		DPKG_ROOT=$files PATH=$tools sh packages/branding/boot-theme "$@"
	}
	# calls: what was run of Plymouth's and the initramfs's, in order, with tabs between. The log is then empty.
	calls() {
		paste -s "$state/log"
		: >"$state/log"
	}
	local made=$files/usr/share/plymouth/themes/tare
	plymouth_themes "$files/usr/share/plymouth/themes"
	boot_theme make
	[[ $(cd "$made" && echo *) == 'lock.png tare.plymouth throbber-0001.png watermark.png' ]]
	cmp "$made/watermark.png" logos/tare-boot.png
	[[ $(<"$made/throbber-0001.png") == throbber ]]
	grep -Fqx 'ModuleName=two-step' "$made/tare.plymouth"
	grep -Fqx 'ImageDir=/usr/share/plymouth/themes/tare' "$made/tare.plymouth"
	grep -Fqx 'WatermarkVerticalAlignment=.45' "$made/tare.plymouth"
	[[ $(grep -c '^UseFirmwareBackground=false$' "$made/tare.plymouth") == 3 ]]
	# plymouth-set-default-theme reads a theme's module from a line that starts with ModuleName=, and Debian's
	# initramfs hook its pictures' folder from the one line with ImageDir.
	[[ $(grep -c 'ModuleName' "$made/tare.plymouth") == 1 ]]
	[[ $(grep -c 'ImageDir' "$made/tare.plymouth") == 1 ]]
	if grep -q '@' "$made/tare.plymouth"; then return 1; fi
	# With the maker's logo in the firmware, that is in the middle and the mark at the foot of the screen.
	mkdir -p "$files/sys/firmware/acpi/bgrt"
	touch "$files/sys/firmware/acpi/bgrt/image"
	boot_theme make
	grep -Fqx 'WatermarkVerticalAlignment=.96' "$made/tare.plymouth"
	[[ $(grep -c '^UseFirmwareBackground=true$' "$made/tare.plymouth") == 3 ]]
	# It is made and removed without a word to Plymouth or the initramfs while it is not the one in use.
	boot_theme remove
	[[ $(ls "$files/usr/share/plymouth/themes") == $'bgrt\nceratopsian\nspinner' && -z $(calls) ]]
	# No Plymouth spinner to build from: nothing is made, and it ends with 0.
	rm -rf "$files/usr/share/plymouth/themes/spinner"
	boot_theme make
	[[ $(ls "$files/usr/share/plymouth/themes") == $'bgrt\nceratopsian' && -z $(calls) ]]
	if boot_theme 2>"$root/err"; then return 1; fi
	[[ $(<"$root/err") == 'boot-theme: usage: boot-theme make|remove' ]]

	# The package, in a folder without Plymouth or desktop-base, as a container or the image's build: it is set up,
	# and no boot screen is made. dpkg there does not have the packages it depends on.
	mkdir -p "$fs/var/lib/dpkg/alternatives" "$fs/etc/alternatives"
	tools=$root/no-plymouth dpkg_in --force-depends -i "$branding"
	[[ ! -e $fs/usr/share/plymouth ]]
	[[ $(readlink "$fs/etc/alternatives/vendor-logos") == /usr/share/tare/logos ]]
	tools=$root/no-plymouth dpkg_in -P tare-branding
	[[ -z $(find "$fs" -name '*tare*' -o -name '*vendor*') ]]
	# Plymouth's programs without its spinner make none either, and none is chosen.
	dpkg_in --force-depends -i "$branding"
	[[ ! -e $fs/usr/share/plymouth && -z $(calls) ]]
	dpkg_in -P tare-branding

	# desktop-base, as far as Tare takes its place: its folder of logos and its emblems, at 50.
	mkdir -p "$fs/usr/share/desktop-base/debian-logos" "$fs/usr/share/images"
	for kind in '' -symbolic -white; do
		for size in 64 128 256 scalable; do
			case $size in scalable) file=scalable/emblems/emblem-vendor$kind.svg ;; *) file=${size}x$size/emblems/emblem-vendor$kind.png ;; esac
			mkdir -p "$fs/usr/share/icons/vendor/${file%/*}"
			echo "Debian's" >"$fs/usr/share/desktop-base/$kind-$size"
			args+=(--slave "/usr/share/icons/vendor/$file" "emblem-vendor$kind-$size" "/usr/share/desktop-base/$kind-$size")
		done
	done
	DPKG_ROOT=$fs PATH=$tools update-alternatives --quiet --install /usr/share/images/vendor-logos vendor-logos \
		/usr/share/desktop-base/debian-logos 50 "${args[@]}"
	# vendor WHOSE: the logos and the emblems that programs find are all WHOSE, Tare's or Debian's.
	vendor() {
		local link want
		for link in "$fs"/usr/share/icons/vendor/*/emblems/*; do
			want=${link##*/}
			case $link in */scalable/*) ;; *x64/*) want=${want%.png}-64.png ;; *x128/*) want=${want%.png}-128.png ;; *) want=${want%.png}-256.png ;; esac
			if [[ $1 == Tare ]]; then
				cmp "$(in_fs "${link#"$fs"}")" "$fs/usr/share/tare/emblems/$want"
			else
				[[ $(<"$(in_fs "${link#"$fs"}")") == "Debian's" ]]
			fi
		done
		[[ $(find "$fs/usr/share/icons/vendor" -type l | wc -l) == 12 ]]
		case $1 in
		Tare) [[ $(readlink "$fs/etc/alternatives/vendor-logos") == /usr/share/tare/logos ]] ;;
		*) [[ $(readlink "$fs/etc/alternatives/vendor-logos") == /usr/share/desktop-base/debian-logos ]] ;;
		esac
	}
	vendor Debian

	# With Plymouth, a first install makes the boot screen and chooses it.
	plymouth_themes "$themes"
	dpkg_in --force-depends -i "$branding"
	[[ $(calls) == "$choose" && $(<"$state/theme") == tare ]]
	cmp "$themes/tare/watermark.png" "$(in_fs /usr/share/images/vendor-logos)/logo-text-version-64.png"
	vendor Tare
	# An update: the initramfs is built anew only when the boot screen has changed.
	dpkg_in --force-depends -i "$branding"
	[[ -z $(calls) && $(<"$state/theme") == tare ]]
	vendor Tare
	echo 'another throbber' >"$themes/spinner/throbber-0001.png"
	dpkg_in --force-depends -i "$branding"
	[[ $(calls) == "$rebuild" && $(<"$themes/tare/throbber-0001.png") == 'another throbber' ]]
	# An update when the person chose another theme, and Debian's logos: theirs stay. Tare's theme is kept up to date
	# beside it, and the initramfs, which does not have it, is left alone.
	echo bgrt >"$state/theme"
	DPKG_ROOT=$fs PATH=$tools update-alternatives --quiet --set vendor-logos /usr/share/desktop-base/debian-logos
	echo 'a third throbber' >"$themes/spinner/throbber-0001.png"
	dpkg_in --force-depends -i "$branding"
	[[ -z $(calls) && $(<"$state/theme") == bgrt && $(<"$themes/tare/throbber-0001.png") == 'a third throbber' ]]
	vendor Debian
	# Removed: so does theirs, and Tare's is gone.
	dpkg_in -r tare-branding
	[[ -z $(calls) && $(<"$state/theme") == bgrt && ! -e $themes/tare ]]
	vendor Debian
	# Installed again it is a first install, which chooses Tare's. Removed with it in use, Plymouth is back at its
	# default before the initramfs is built, and nothing of Tare's is left.
	DPKG_ROOT=$fs PATH=$tools update-alternatives --quiet --auto vendor-logos
	dpkg_in --force-depends -i "$branding"
	[[ $(calls) == "$choose" && $(<"$state/theme") == tare ]]
	vendor Tare
	dpkg_in -r tare-branding
	[[ $(calls) == "plymouth-set-default-theme --reset"$'\t'"$rebuild" && -z $(<"$state/theme") ]]
	vendor Debian
	[[ -z $(find "$fs" -name '*tare*') ]]
	dpkg_in --audit
	[[ ! -s $fs.log && ! -s $fs.err ]]

	# What goes wrong with the boot screen is said in a line, and the package is set up, updated and removed.
	echo theme >"$state/fail"
	dpkg_in --force-depends -i "$branding"
	[[ $(calls) == "$choose" ]]
	grep -Fqx "tare-branding: Tare's boot screen could not be set" "$fs.err"
	echo tare >"$state/theme"
	echo initramfs >"$state/fail"
	echo throbber >"$themes/spinner/throbber-0001.png"
	dpkg_in --force-depends -i "$branding"
	[[ $(calls) == "$rebuild" ]]
	grep -Fqx 'boot-theme: update-initramfs failed, so the computer starts with the boot screen it had.' "$fs.err"
	mkdir "$themes/spinner/folder.png"
	dpkg_in --force-depends -i "$branding"
	[[ -z $(calls) && $(ls "$themes") == $'bgrt\nceratopsian\nspinner\ntare' && $(<"$themes/tare/throbber-0001.png") == throbber ]]
	grep -Fqx "tare-branding: Tare's boot screen could not be made" "$fs.err"
	echo theme >"$state/fail"
	dpkg_in -r tare-branding
	grep -Fqx "boot-theme: Plymouth's theme could not be reset." "$fs.err"
	[[ ! -e $themes/tare ]]
	dpkg_in --audit
	[[ ! -s $fs.log && ! -s $fs.err ]]

	# The wallpaper: the default of the desktop, light and dark, and of the lock screen, over desktop-base's. GNOME's
	# schemas are stood in for by the keys the settings are for.
	schemas=$fs/usr/share/glib-2.0/schemas
	local dark=file:///usr/share/backgrounds/tare/tare-wallpaper-dark.svg light=file:///usr/share/backgrounds/tare/tare-wallpaper.svg
	mkdir -p "$schemas" "$root/config/glib-2.0/settings"
	cat >"$schemas/desktop.gschema.xml" <<'EOF'
<schemalist>
	<schema id="org.gnome.desktop.background" path="/org/gnome/desktop/background/">
		<key name="picture-uri" type="s"><default>''</default></key>
		<key name="picture-uri-dark" type="s"><default>''</default></key>
	</schema>
	<schema id="org.gnome.desktop.screensaver" path="/org/gnome/desktop/screensaver/">
		<key name="picture-uri" type="s"><default>''</default></key>
	</schema>
</schemalist>
EOF
	printf '%s\n' '[org.gnome.desktop.background]' "picture-uri='debian'" '[org.gnome.desktop.screensaver]' \
		"picture-uri='debian'" >"$schemas/10_desktop-base.gschema.override"
	# wallpapers: the desktop's light and dark pictures and the lock screen's, for somebody whose own settings are in
	# $root/config, a file and not this computer's dconf.
	wallpapers() {
		local key
		glib-compile-schemas --strict "$schemas"
		for key in 'background picture-uri' 'background picture-uri-dark' 'screensaver picture-uri'; do
			# shellcheck disable=SC2086 # a schema and a key
			env -i PATH="$PATH" LD_LIBRARY_PATH="${LD_LIBRARY_PATH-}" HOME="$root" XDG_CONFIG_HOME="$root/config" \
				GSETTINGS_BACKEND=keyfile gsettings --schemadir "$schemas" get org.gnome.desktop.$key
		done
	}
	: >"$state/fail"
	rmdir "$themes/spinner/folder.png"
	dpkg_in --force-depends -i "$branding"
	diff -u <(printf "'%s'\n" "$dark" "$dark" "$dark") <(wallpapers)
	# A wallpaper the person chose stays through an update, and so does what they did not choose.
	printf '%s\n' '[org/gnome/desktop/background]' "picture-uri='file:///home/me/mine.jpg'" >"$root/config/glib-2.0/settings/keyfile"
	dpkg_in --force-depends -i "$branding"
	diff -u <(printf "'%s'\n" file:///home/me/mine.jpg "$dark" "$dark") <(wallpapers)

	# Once logos/ has a light wallpaper, that is the light picture alone.
	mkdir -p "$root/repo/installers"
	cp -R packages logos "$root/repo/"
	cp installers/install.sh "$root/repo/installers/"
	echo '<svg xmlns="http://www.w3.org/2000/svg"/>' >"$root/repo/logos/tare-wallpaper.svg"
	SOURCE_DATE_EPOCH=0 "$root/repo/packages/build.sh" 0.1.0 "$root/light"
	rm "$root/config/glib-2.0/settings/keyfile"
	dpkg_in --force-depends -i "$root/light/tare-branding_0.1.0_all.deb"
	diff -u <(printf "'%s'\n" "$light" "$dark" "$dark") <(wallpapers)
	cmp "$fs/usr/share/backgrounds/tare/tare-wallpaper.svg" "$root/repo/logos/tare-wallpaper.svg"
	pass "Tare's look: logos, emblems and wallpaper over Debian's, a boot screen where Plymouth is, and what was chosen kept"
}

# install_sh_extensions: the extensions that install.sh downloads, as a list of GNOME's settings has them.
install_sh_extensions() {
	sed -n '/^extensions=(/,/)$/p' installers/install.sh | sed 's/^extensions=(//; s/)$//' | xargs printf "'%s', " |
		sed 's/, $//'
}

# systemd_stand_in DIR: deb-systemd-helper for PATH, in DIR: Debian's own, which makes the links of a service that is
# switched on, in the folder DPKG_ROOT alone. With no DPKG_ROOT, which would be this computer, it does nothing and
# fails. deb-systemd-invoke, which talks to the users' running systemd, is not there at all.
systemd_stand_in() {
	cat >"$1/deb-systemd-helper" <<EOF
#!/bin/sh
if [ -z "\$DPKG_ROOT" ]; then
	echo 'deb-systemd-helper: the tests run this in a throwaway folder only' >&2
	exit 64
fi
exec '$(type -P deb-systemd-helper)' "\$@"
EOF
	chmod +x "$1/deb-systemd-helper"
}

# The desktop's settings that are the same on every computer: where each file is, that programs which read /etc find
# it there, and what an update does to a file or a service the person took away.
test_packages_settings_files() {
	local root="$test_dir/packages-settings" fs tools settings link name service=usr/lib/systemd/user/gtk3-theme-auto.service
	local wanted=etc/systemd/user/graphical-session.target.wants/gtk3-theme-auto.service
	fs=$root/files tools=$root/tools
	mkdir -p "$root"
	build_packages
	settings=$test_dir/packages/tare-desktop-settings_0.1.0~test_all.deb
	dpkg-deb -x "$settings" "$fs"
	[[ $(dpkg-deb -f "$settings" Architecture) == all ]]
	[[ $(dpkg-deb -f "$settings" Depends) == 'dconf-cli, libglib2.0-bin, gnome-themes-extra' ]]
	diff -u <(printf '%s\n' ./etc/apt/apt.conf.d/60tare-png-catalog-icons ./etc/dconf/db/tare.d/10-numlock \
		./etc/dconf/db/tare.d/20-power ./etc/dconf/db/tare.d/30-extensions ./etc/dconf/db/tare.d/40-look \
		./etc/default/grub.d/tare-boot.cfg ./etc/skel/.config/gtk-4.0/gtk.css "./$service" \
		./usr/libexec/tare/gtk3-theme-auto ./usr/libexec/tare/png-catalog-icons \
		./usr/share/doc/tare-desktop-settings/changelog.gz ./usr/share/doc/tare-desktop-settings/copyright \
		./usr/share/gdm/dconf/95-tare ./usr/share/lintian/overrides/tare-desktop-settings \
		./usr/share/tare/apt-png-catalog-icons.conf ./usr/share/tare/bashrc \
		./usr/share/tare/dconf/10-numlock ./usr/share/tare/dconf/20-power ./usr/share/tare/dconf/30-extensions \
		./usr/share/tare/dconf/40-look ./usr/share/tare/install.sh \
		./usr/share/tare/starship.toml) <(package_files tare-desktop-settings)
	# Two plain files in /etc; every other entry there is a link into /usr/share/tare that resolves.
	diff -u <(printf '%s\n' etc/default/grub.d/tare-boot.cfg etc/skel/.config/gtk-4.0/gtk.css) \
		<(cd "$fs" && find etc -type f | LC_ALL=C sort)
	diff -u <(printf '%s\n' /etc/default/grub.d/tare-boot.cfg /etc/skel/.config/gtk-4.0/gtk.css) \
		<(dpkg-deb --info "$settings" conffiles | LC_ALL=C sort)
	while IFS= read -r link; do
		[[ $(readlink "$fs/$link") == /usr/share/tare/* && -f $(in_fs "/$link") ]]
	done < <(cd "$fs" && find etc -type l)
	for name in 10-numlock 20-power 30-extensions 40-look; do
		[[ $(readlink "$fs/etc/dconf/db/tare.d/$name") == "/usr/share/tare/dconf/$name" ]]
	done
	[[ $(readlink "$fs/etc/apt/apt.conf.d/60tare-png-catalog-icons") == /usr/share/tare/apt-png-catalog-icons.conf ]]
	[[ -x $fs/usr/libexec/tare/png-catalog-icons && -x $fs/usr/libexec/tare/gtk3-theme-auto ]]
	# Nothing still points at the scripts' old places. The packaged install.sh is left out: it has them for as long as
	# it writes these files itself.
	if grep -rI --exclude=install.sh '/usr/local/libexec/tare\|/usr/local/share/tare\|/etc/tare/' "$fs"; then return 1; fi
	grep -Fqx 'rules=/var/lib/tare' "$fs/usr/libexec/tare/gtk3-theme-auto"
	grep -Fq 'STARSHIP_CONFIG=/usr/share/tare/starship.toml' "$fs/usr/share/tare/bashrc"
	grep -Fqx 'ExecStart=/usr/libexec/tare/gtk3-theme-auto' "$fs/$service"
	# apt reads its setting, which runs the package's program.
	mkdir "$root/apt"
	ln -s "$fs/usr/share/tare/apt-png-catalog-icons.conf" "$root/apt/60tare-png-catalog-icons"
	printf '%s\n' "Dir::Etc::parts \"$root/apt\";" 'Dir::Etc::main "/dev/null";' >"$root/apt.conf"
	APT_CONFIG=$root/apt.conf apt-config dump --format '%v%n' APT::Update::Post-Invoke-Success |
		grep -Fqx 'if [ -x /usr/libexec/tare/png-catalog-icons ]; then /usr/libexec/tare/png-catalog-icons || true; fi'
	# GNOME's defaults, as dconf reads them, with none of those that depend on the computer.
	dconf compile "$root/db" "$fs/usr/share/tare/dconf"
	dconf compile "$root/gdm-db" "$fs/usr/share/gdm/dconf"
	if grep -r 'favorite-apps\|icon-theme\|cursor-theme' "$fs/usr/share/tare/dconf"; then return 1; fi
	# The package's list of extensions is the one install.sh downloads.
	[[ $(install_sh_extensions) == "'dhruva@narkagni', "* ]]
	[[ $(sed -n 's/^enabled-extensions=//p' "$fs/usr/share/tare/dconf/30-extensions") == "[$(install_sh_extensions)]" ]]
	cmp "$fs/usr/share/tare/install.sh" installers/install.sh

	# Installed, the service is on for every user.
	fs=$root/fs
	dpkg_tools "$tools"
	systemd_stand_in "$tools"
	mkdir -p "$fs/var/lib/dpkg"
	dpkg_in --force-depends -i "$settings"
	if grep -F 'not found' "$fs.err"; then return 1; fi
	[[ $(readlink "$fs/$wanted") == "/$service" ]]
	# A deleted tare-boot.cfg stays deleted through an update, a gtk.css for new accounts that was changed stays as it
	# is, without a question, which nobody is there to answer, and the service stays off for who switched it off.
	rm "${fs:?}/etc/default/grub.d/tare-boot.cfg" "${fs:?}/${wanted:?}"
	echo '/* mine */' >"$fs/etc/skel/.config/gtk-4.0/gtk.css"
	dpkg_in --force-depends -i "$settings" </dev/null
	[[ ! -e $fs/etc/default/grub.d/tare-boot.cfg && ! -L $fs/$wanted ]]
	[[ $(<"$fs/etc/skel/.config/gtk-4.0/gtk.css") == '/* mine */' ]]
	# Installed anew, all is back; removed, the two plain files stay until the package is purged.
	dpkg_in -P tare-desktop-settings
	dpkg_in --force-depends -i "$settings"
	[[ -e $fs/etc/default/grub.d/tare-boot.cfg && -L $fs/$wanted ]]
	cmp "$fs/etc/skel/.config/gtk-4.0/gtk.css" "$root/files/etc/skel/.config/gtk-4.0/gtk.css"
	dpkg_in -r tare-desktop-settings
	diff -u <(printf '%s\n' etc/default/grub.d/tare-boot.cfg etc/skel/.config/gtk-4.0/gtk.css) \
		<(cd "$fs" && find etc -type f | LC_ALL=C sort)
	dpkg_in -P tare-desktop-settings
	[[ -z $(find "$fs" -name '*tare*' -o -name 'gtk*') ]]
	dpkg_in --audit
	[[ ! -s $fs.log && ! -s $fs.err ]]
	pass "The desktop's settings: each file in its place, links in /etc that resolve, and what was taken away left so"
}
