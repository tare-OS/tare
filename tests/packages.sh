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
# boot_stand_ins. Nor does one reach its GNOME: dconf, gsettings, gresource and djxl are those of settings_stand_ins.
dpkg_tools() {
	local name file
	mkdir -p "$1"
	for name in sh dpkg dpkg-deb dpkg-split dpkg-divert rm tar diff ldconfig start-stop-daemon ln readlink sed cat mkdir \
		cp mv awk chmod cmp find grep head nproc od rmdir tr xargs; do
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
	# GNOME knows a picture by its first bytes, not by its name: an SVG whose tag starts after the first 256 is an
	# XML file to it, which it does not draw. So no SVG of the package has a longer comment before its tag.
	while IFS= read -r file; do
		head -c 256 "$files/$file" | grep -q '<svg'
	done < <(package_files tare-branding | grep '\.svg$')
	[[ $(package_files tare-branding | grep -c '\.svg$') == 8 ]]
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
		./usr/libexec/tare/desktop-settings ./usr/libexec/tare/gtk3-theme-auto ./usr/libexec/tare/png-catalog-icons \
		./usr/share/doc/tare-desktop-settings/changelog.gz ./usr/share/doc/tare-desktop-settings/copyright \
		./usr/share/gdm/dconf/95-tare ./usr/share/lintian/overrides/tare-desktop-settings ./usr/share/tare/accent-rules.awk \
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
	# Nothing still points at the scripts' old places. The packaged install.sh is left out: the tools of Tare's icons,
	# which it downloads, are its own and stay in /usr/local/share/tare/icons (test_setup has the rest of it).
	if grep -rI --exclude=install.sh '/usr/local/libexec/tare\|/usr/local/share/tare\|/etc/tare/' "$fs"; then return 1; fi
	grep -Fqx 'rules=/var/lib/tare' "$fs/usr/libexec/tare/gtk3-theme-auto"
	grep -Fq 'STARSHIP_CONFIG=/usr/share/tare/starship.toml' "$fs/usr/share/tare/bashrc"
	grep -Fqx 'ExecStart=/usr/libexec/tare/gtk3-theme-auto' "$fs/$service"
	# A service of every user's session, but for the login screen's, which is one of a system account.
	grep -Fqx 'ConditionUser=!@system' "$fs/$service"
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
	# What they say. NumLock on, the screen blank after 15 minutes and no suspend while plugged in, for every user and
	# at the login screen; the settings of four extensions; the window buttons, Super+D and the yellow accent.
	[[ $(tail -n +2 "$fs/usr/share/tare/dconf/10-numlock") == $'[org/gnome/desktop/peripherals/keyboard]\nnumlock-state=true' ]]
	diff -u <(printf '%s\n' '# Your own setting wins.' '[org/gnome/desktop/session]' 'idle-delay=uint32 900' '' \
		'[org/gnome/settings-daemon/plugins/power]' "sleep-inactive-ac-type='nothing'") \
		<(tail -n +2 "$fs/usr/share/tare/dconf/20-power")
	diff -u <(printf '%s\n' '[org/gnome/desktop/peripherals/keyboard]' 'numlock-state=true' '' \
		'[org/gnome/settings-daemon/plugins/power]' "sleep-inactive-ac-type='nothing'") \
		<(tail -n +2 "$fs/usr/share/gdm/dconf/95-tare")
	[[ $(grep '^\[org/gnome/shell/extensions/' "$fs/usr/share/tare/dconf/30-extensions" | xargs) == '[org/gnome/shell/extensions/dhruva] [org/gnome/shell/extensions/appindicator] [org/gnome/shell/extensions/Bluetooth-Battery-Meter] [org/gnome/shell/extensions/hidetopbar]' ]]
	diff -u - <(tail -n +2 "$fs/usr/share/tare/dconf/40-look") <<'EOF'
[org/gnome/desktop/wm/preferences]
button-layout='appmenu:minimize,maximize,close'

[org/gnome/desktop/wm/keybindings]
show-desktop=['<Super>d']

[org/gnome/desktop/interface]
accent-color='yellow'
EOF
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

# settings_stand_ins DIR ROOT: what desktop-settings runs of GNOME's, GTK's and GRUB's for PATH, in DIR, as the
# stand-ins of setup_system, which has made them in ROOT and which log each call there; and djxl, which turns any
# icon into "PNG". They need MOCK=ROOT, and bash.
settings_stand_ins() {
	local name
	for name in dconf gsettings gresource update-grub; do
		ln -s "$2/bin/mock" "$1/$name"
	done
	ln -s "$BASH" "$1/bash"
	# shellcheck disable=SC2016 # the stand-in's own $3
	printf '%s\n' '#!/bin/sh' 'echo PNG >"$3"' >"$1/djxl"
	chmod +x "$1/djxl"
}

# The desktop's settings that depend on the computer: what desktop-settings makes of what is installed there, on its
# own and as the package runs it, and that nothing of it is left once the package is removed.
test_packages_settings_script() {
	local root="$test_dir/packages-settings-script" fs bare empty tools nothing settings before name version
	local launcher=usr/local/share/applications/libreoffice-startcenter.desktop
	local icon=usr/local/share/icons/hicolor/scalable/apps/tare-libreoffice.svg dconf=etc/dconf/db/tare.d
	mkdir -p "$root"
	setup_system "$root"
	fs=$root/fs bare=$root/bare empty=$root/empty tools=$root/tools nothing=$root/nothing
	build_packages
	settings=$test_dir/packages/tare-desktop-settings_0.1.0~test_all.deb
	# PATH is one of these two folders and nothing of this computer's: with the stand-ins, and with no program of
	# GNOME's, GTK's or GRUB's at all.
	dpkg_tools "$tools"
	settings_stand_ins "$tools" "$root"
	dpkg_tools "$nothing"
	for name in dconf gsettings gresource update-grub djxl; do
		[[ -x $tools/$name && ! -e $nothing/$name ]]
	done
	# system DIR: a computer in DIR with the package's files, GRUB and LibreOffice. libreoffice NAME: its launcher.
	libreoffice() {
		printf '%s\n' '[Desktop Entry]' "Name=$1" 'Icon=libreoffice-startcenter' '[Desktop Action Writer]' 'Name=Writer' \
			'Icon=writer'
	}
	system() {
		mkdir -p "$1/usr/share/applications" "$1/usr/local/share" "$1/boot/grub"
		dpkg-deb -x "$settings" "$1"
		echo menu >"$1/boot/grub/grub.cfg"
		echo '# Debian' >"$1/etc/bash.bashrc"
		libreoffice LibreOffice >"$1/usr/share/applications/libreoffice-startcenter.desktop"
	}
	# run_in DIR ARGUMENT...: the script, at work in DIR. run: in $fs, which also has Tare's icons.
	run_in() {
		DPKG_ROOT=$1 MOCK=$root PATH=$tools sh packages/settings/desktop-settings "${@:2}"
	}
	run() { run_in "$fs" "$@"; }
	# everything: each file and folder of $fs, with what tells that it was written again.
	everything() {
		(cd "$fs" && find . -printf '%p %i %T@\n' | LC_ALL=C sort)
	}
	system "$fs"
	tar -xzf "$root/icons.tar.gz" -C "$fs/usr/share/icons"
	mkdir -p "$fs/var/lib/swcatalog/icons/debian/64x64"
	printf '\xff\x0a one' >"$fs/var/lib/swcatalog/icons/debian/64x64/one.jxl"
	(cd "$fs" && find . | LC_ALL=C sort) >"$root/before"

	run 2>"$root/err"
	[[ ! -s $root/err ]]
	diff -u <(printf '%s\n' user-db:user system-db:tare) "$fs/etc/dconf/profile/user"
	diff -u <(printf '%s\n' '[org/gnome/shell]' \
		"favorite-apps=['firefox-esr.desktop', 'org.gnome.Nautilus.desktop', 'org.gnome.Software.desktop', 'libreoffice-startcenter.desktop']") \
		<(tail -n +2 "$fs/$dconf/45-dock")
	diff -u <(printf '%s\n' '[org/gnome/desktop/interface]' "icon-theme='Tare-yellow'" "cursor-theme='Tare'") \
		<(tail -n +2 "$fs/$dconf/46-icons")
	diff -u <(libreoffice LibreOffice | sed 's/^Icon=libreoffice-startcenter$/Icon=tare-libreoffice/') "$fs/$launcher"
	cmp "$fs/$icon" "$fs/usr/share/icons/Tare-yellow/scalable/apps/tare-libreoffice.svg"
	diff -u <(printf '%s\n' '# Debian' '' '# Tare: history and prompt for every user, whose own settings in ~/.bashrc win' \
		'if [ -r /usr/share/tare/bashrc ]; then . /usr/share/tare/bashrc; fi') "$fs/etc/bash.bashrc"
	[[ $(<"$fs/var/lib/swcatalog/icons/debian/64x64/one.jxl") == PNG ]]
	[[ $(stat -c %a "$fs/$dconf/45-dock" "$fs/$launcher" "$fs/$icon" "$fs/etc/dconf/profile/user" | sort -u) == 644 ]]
	grep -Fqx "dconf update $fs/etc/dconf/db" "$root/log"
	[[ $(grep -c '^update-grub' "$root/log") == 1 ]]
	# dconf reads the two files.
	mkdir "$root/defaults"
	cp "$fs/$dconf/45-dock" "$fs/$dconf/46-icons" "$root/defaults/"
	dconf compile "$root/db" "$root/defaults"
	# The rules of GTK 3's light and dark style, read from the GTK 3 that is installed: those that carry the theme's
	# blue, each with only what has it and a name where the blue was, a shade as that name mixed with black or white.
	# The comment, the animation and the rule with no blue are left out.
	grep -Fqx "gresource extract $fs/usr/lib/x86_64-linux-gnu/libgtk-3.so.0 /org/gtk/libgtk/theme/Adwaita/gtk-contained.css" "$root/log"
	diff -u - "$fs/var/lib/tare/gtk3-accent.css" <<-'CSS'
		@define-color tare_accent_k27 mix(@tare_accent, black, 0.27);
		@define-color tare_accent_w50 mix(@tare_accent, white, 0.50);
		button { border-color: @tare_accent; }
		check:checked, radio:checked { background-image: linear-gradient(@tare_accent_k27, alpha(@tare_accent, 0.5)); }
		entry:focus { box-shadow: inset 0 0 0 1px @tare_accent_w50, 0 1px rgba(0, 0, 0, 0.07); }
		@define-color theme_selected_bg_color @tare_accent;
	CSS
	diff -u - "$fs/var/lib/tare/gtk3-accent-dark.css" <<-'CSS'
		@define-color tare_accent_k85 mix(@tare_accent, black, 0.85);
		row:selected { background-color: @tare_accent; border-color: @tare_accent_k85; }
		@define-color theme_selected_bg_color @tare_accent;
	CSS

	# A second run writes nothing and runs update-grub no second time.
	before=$(everything)
	: >"$root/log"
	run
	[[ $(everything) == "$before" ]]
	if grep '^update-grub' "$root/log"; then return 1; fi
	# It runs again when the boot settings have changed, also when the person took them away, and once each time.
	echo '# more' >>"$fs/etc/default/grub.d/tare-boot.cfg"
	run
	run
	rm "${fs:?}/etc/default/grub.d/tare-boot.cfg"
	run
	run
	[[ $(grep -c '^update-grub' "$root/log") == 2 ]]
	# Firefox, once it is there, has the place of Firefox ESR.
	touch "$fs/usr/share/applications/firefox.desktop"
	run
	grep -Fq "favorite-apps=['firefox.desktop', 'org.gnome.Nautilus.desktop'," "$fs/$dconf/45-dock"

	# A part that fails: 0 for dpkg, 1 for install.sh, and its name for both. The other parts are still done.
	rm "${fs:?}/${launcher:?}" "${fs:?}/etc/dconf/profile/user"
	MOCK_DCONF_FAIL=1 MOCK_NO_ADWAITA=1 run 2>"$root/err"
	diff -u <(printf 'desktop-settings: not done: %s\n' accent dconf) "$root/err"
	[[ -e $fs/$launcher && -e $fs/etc/dconf/profile/user && -s $fs/var/lib/tare/gtk3-accent.css ]]
	rm "${fs:?}/${launcher:?}"
	if MOCK_DCONF_FAIL=1 run --strict 2>"$root/err"; then return 1; fi
	[[ $(<"$root/err") == 'desktop-settings: not done: dconf' && -e $fs/$launcher ]]
	run --strict
	if run --wrong 2>"$root/err"; then return 1; fi
	[[ $(<"$root/err") == 'desktop-settings: usage: desktop-settings [--strict|--remove]' ]]

	# Without Tare's icons: LibreOffice keeps its own launcher, and GNOME its own icons and pointer. The same once
	# they are taken away.
	system "$bare"
	run_in "$bare" --strict
	mv "$fs/usr/share/icons/Tare" "$root/pointer"
	run --strict
	for name in "$bare" "$fs"; do
		[[ ! -e $name/$launcher && ! -e $name/$icon && ! -e $name/$dconf/46-icons && -e $name/$dconf/45-dock ]]
	done
	mv "$root/pointer" "$fs/usr/share/icons/Tare"
	# A launcher somebody put there themselves stays as it is, with the icons and when all is removed.
	mkdir -p "$fs/${launcher%/*}"
	libreoffice mine >"$fs/$launcher"
	run --strict
	run --remove
	diff -u <(libreoffice mine) "$fs/$launcher"
	rm "${fs:?}/${launcher:?}"

	# A launcher of LibreOffice's that asks for no icon cannot be given Tare's: the part fails and leaves none, since a
	# copy without the icon would pass for somebody's own.
	libreoffice LibreOffice | sed '/^Icon=libreoffice-startcenter$/d' >"$fs/usr/share/applications/libreoffice-startcenter.desktop"
	run 2>"$root/err"
	[[ $(<"$root/err") == 'desktop-settings: not done: launcher' && ! -e $fs/$launcher && ! -e $fs/$icon ]]
	run --remove
	[[ ! -e $fs/$launcher ]]
	libreoffice LibreOffice >"$fs/usr/share/applications/libreoffice-startcenter.desktop"
	# Half a file, as a write that was cut short leaves it, is one that dconf does not read, and it is gone after the
	# next run and when all is removed.
	run
	for name in '' --remove; do
		echo '[org/gnome' | tee "$root/defaults/.45-dock.new" "$fs/$dconf/.45-dock.new" >"$fs/$dconf/.46-icons.new"
		run ${name:+"$name"}
		[[ ! -e $fs/$dconf/.45-dock.new && ! -e $fs/$dconf/.46-icons.new ]]
	done
	dconf compile "$root/db" "$root/defaults"
	# That is the name the script writes under, and a write that fails leaves none.
	mkdir "$root/broken"
	# shellcheck disable=SC2016 # the stand-in's own variables
	printf '%s\n' '#!/bin/sh' 'echo "$2" >>"$MOCK/moved"' 'exit 1' >"$root/broken/mv"
	chmod +x "$root/broken/mv"
	tools=$root/broken:$tools run 2>"$root/err"
	diff -u <(printf 'desktop-settings: not done: %s\n' dock accent theme launcher profile) "$root/err"
	diff -u <(printf '%s\n' "$fs/$dconf/.45-dock.new" "$fs/$dconf/.46-icons.new") <(grep -F "/$dconf/" "$root/moved")
	[[ -z $(find "$fs" -name '*.new') ]]
	run --remove

	# Removed: nothing of what it made is left, and the two files it added a line to are as they were. The profile was
	# not there before.
	run
	[[ -e $fs/$launcher && -e $fs/$icon && -e $fs/$dconf/46-icons ]]
	touch "$fs/etc/dconf/db/tare"
	run --remove 2>"$root/err"
	[[ ! -s $root/err && $(<"$fs/etc/bash.bashrc") == '# Debian' ]]
	diff -u <(grep -v '/tare-boot.cfg$' "$root/before") <(cd "$fs" && find . ! -name firefox.desktop | LC_ALL=C sort)
	run --remove
	# A profile with a line of its own keeps it, and gets no line glued to one that has no end.
	mkdir -p "$fs/etc/dconf/profile"
	printf '%s\n%s' user-db:user system-db:site >"$fs/etc/dconf/profile/user"
	run
	diff -u <(printf '%s\n' user-db:user system-db:site system-db:tare) "$fs/etc/dconf/profile/user"
	run --remove
	diff -u <(printf '%s\n' user-db:user system-db:site) "$fs/etc/dconf/profile/user"

	# A system with nothing of GNOME: no GTK 3, LibreOffice, dconf, gsettings or GRUB, not even their folders. No
	# part fails there, nor where the programs are but no app of the dock is.
	mkdir -p "$empty/etc"
	DPKG_ROOT=$empty PATH=$nothing sh packages/settings/desktop-settings --strict 2>"$root/err"
	[[ ! -s $root/err && ! -e $empty/$dconf/45-dock && ! -e $empty/usr && ! -e $empty/var ]]
	: >"$root/log"
	run_in "$empty" --strict
	# An empty list is none that dconf could read.
	[[ ! -e $empty/$dconf/45-dock ]]
	if grep '^update-grub' "$root/log"; then return 1; fi
	DPKG_ROOT=$empty PATH=$nothing sh packages/settings/desktop-settings --remove
	[[ -z $(find "$empty" -type f) ]]

	# Nothing of a home is touched.
	if grep 'passwd\|/home\|/etc/skel\|chown' packages/settings/desktop-settings; then return 1; fi

	# As a package, with another that has LibreOffice's launcher, in two versions, one that has GTK 3's library, and one
	# that stands for the packages it depends on: dpkg runs the triggers of a package only once those are there. As on
	# a computer, the folders that stay are also another package's.
	fs=$root/dpkg
	export MOCK=$root
	systemd_stand_in "$tools"
	mkdir -p "$fs/var/lib/dpkg" "$fs/var/lib/systemd" "$fs/etc/systemd/user" "$fs/usr/share/icons" \
		"$fs/usr/local/share" "$fs/boot/grub"
	echo menu >"$fs/boot/grub/grub.cfg"
	echo '# Debian' >"$fs/etc/bash.bashrc"
	tar -xzf "$root/icons.tar.gz" -C "$fs/usr/share/icons"
	mkdir -p "$root/depends/DEBIAN" "$root/depends/etc" "$root/depends/usr/share"
	printf '%s\n' 'Package: depends' 'Version: 1' 'Architecture: all' 'Maintainer: Nobody <nobody@tare.test>' \
		"Provides: $(dpkg-deb -f "$settings" Depends)" 'Description: stands in for what the settings depend on' \
		>"$root/depends/DEBIAN/control"
	dpkg-deb --root-owner-group -b "$root/depends" "$root/depends.deb" >/dev/null
	for version in 1 2; do
		mkdir -p "$root/office$version/DEBIAN" "$root/office$version/usr/share/applications"
		printf '%s\n' 'Package: office' "Version: $version" 'Architecture: all' 'Maintainer: Nobody <nobody@tare.test>' \
			'Description: stands in for LibreOffice' >"$root/office$version/DEBIAN/control"
		libreoffice "Office $version" >"$root/office$version/usr/share/applications/libreoffice-startcenter.desktop"
		dpkg-deb --root-owner-group -b "$root/office$version" "$root/office$version.deb" >/dev/null
	done
	mkdir -p "$root/gtk/DEBIAN" "$root/gtk/usr/lib/x86_64-linux-gnu"
	printf '%s\n' 'Package: gtk' 'Version: 1' 'Architecture: all' 'Maintainer: Nobody <nobody@tare.test>' \
		'Description: stands in for GTK 3' >"$root/gtk/DEBIAN/control"
	: >"$root/gtk/usr/lib/x86_64-linux-gnu/libgtk-3.so.0"
	dpkg-deb --root-owner-group -b "$root/gtk" "$root/gtk.deb" >/dev/null
	(cd "$fs" && find . ! -path './var/lib/dpkg*' | LC_ALL=C sort) >"$root/before"
	# audited: the last run of dpkg had nothing to say on stderr, and dpkg finds nothing half done.
	audited() {
		[[ ! -s $fs.err ]]
		dpkg_in --audit
		[[ ! -s $fs.log && ! -s $fs.err ]]
	}
	: >"$root/log"
	dpkg_in -i "$root/depends.deb"
	dpkg_in -i "$settings"
	audited
	[[ ! -e $fs/$launcher && -s $fs/$dconf/46-icons ]]
	[[ $(grep -c '^update-grub' "$root/log") == 1 ]]
	grep -Fqx system-db:tare "$fs/etc/dconf/profile/user"
	dpkg_in -i "$root/office1.deb"
	audited
	grep -Fqx 'Name=Office 1' "$fs/$launcher"
	grep -Fqx 'Icon=tare-libreoffice' "$fs/$launcher"
	grep -Fqx "favorite-apps=['libreoffice-startcenter.desktop']" "$fs/$dconf/45-dock"
	dpkg_in -i "$root/office2.deb"
	audited
	grep -Fqx 'Name=Office 2' "$fs/$launcher"
	dpkg_in -r office
	audited
	[[ ! -e $fs/$launcher && ! -e $fs/$icon && ! -e $fs/$dconf/45-dock && ! -e $fs/var/lib/tare/gtk3-accent.css ]]
	dpkg_in -i "$root/gtk.deb"
	audited
	[[ -s $fs/var/lib/tare/gtk3-accent.css && -s $fs/var/lib/tare/gtk3-accent-dark.css ]]
	dpkg_in -P gtk
	audited
	[[ ! -e $fs/var/lib/tare/gtk3-accent.css && ! -e $fs/var/lib/tare/gtk3-accent-dark.css ]]
	[[ $(grep -c '^update-grub' "$root/log") == 1 ]]
	# Removed, purged and installed again: nothing is left, and all is made anew. A part that fails does not fail
	# the package.
	dpkg_in -i "$root/office1.deb"
	dpkg_in -r tare-desktop-settings
	audited
	[[ ! -e $fs/$launcher && ! -e $fs/var/lib/tare && $(<"$fs/etc/bash.bashrc") == '# Debian' ]]
	dpkg_in -P tare-desktop-settings
	audited
	dpkg_in -P office
	audited
	diff -u "$root/before" <(cd "$fs" && find . ! -path './var/lib/dpkg*' | LC_ALL=C sort)
	dpkg_in -i "$root/office1.deb"
	MOCK_DCONF_FAIL=1 dpkg_in -i "$settings"
	[[ $(<"$fs.err") == 'desktop-settings: not done: dconf' ]]
	[[ -e $fs/$launcher && -e $fs/$icon && -e $fs/$dconf/45-dock ]]
	# A removal that is called off makes them again.
	for name in 'prerm remove' 'postinst abort-remove'; do
		# shellcheck disable=SC2086 # a script and its argument
		DPKG_MAINTSCRIPT_PACKAGE=tare-desktop-settings DPKG_ROOT=$fs PATH=$tools sh "$fs/var/lib/dpkg/info/tare-desktop-settings."$name
		[[ $name != prerm* || ! -e $fs/$launcher ]]
	done
	[[ -e $fs/$launcher && -e $fs/$dconf/45-dock ]]
	dpkg_in --audit
	[[ ! -s $fs.log && ! -s $fs.err ]]
	pass "The desktop's settings: what is made of what is installed, kept up to date by dpkg, and gone with the package"
}

# The settings a shell reads, and those of GRUB, as the package has them: what Bash and grub-mkconfig make of them.
test_packages_settings_shell() {
	local root="$test_dir/packages-settings-shell" output
	# In a shell you type in: the history, with history -a once however often the file is read, and Starship with
	# Tare's settings, or with your own where you have some. Starship is a stand-in that marks that it started.
	mkdir -p "$root/user/.config" "$root/tools"
	printf '#!/bin/sh\necho starship_started=1\n' >"$root/tools/starship"
	chmod +x "$root/tools/starship"
	shell_settings() {
		# shellcheck disable=SC2016
		env -i HOME="$root/user" PATH="$root/tools:/usr/bin:/bin" FILE="$PWD/packages/settings/bashrc" bash --norc "$1" '
			. "$FILE"
			. "$FILE"
			printf "%s|%s|%s\n" "$PROMPT_COMMAND" "${STARSHIP_CONFIG-}" "${starship_started-}"' 2>/dev/null
	}
	[[ $(shell_settings -ic) == 'history -a|/usr/share/tare/starship.toml|1' ]]
	: >"$root/user/.config/starship.toml"
	[[ $(shell_settings -ic) == 'history -a||1' ]]
	# A script's shell gets none of it.
	[[ $(shell_settings -c) == '||' ]]
	unset -f shell_settings
	# Read by /bin/sh, as grub-mkconfig reads it: each kernel option once, and no picture behind GRUB unless you
	# chose one yourself.
	# shellcheck disable=SC2016
	output=$(GRUB_CMDLINE_LINUX_DEFAULT='quiet nomodeset' sh -c '. "$1"
		echo "$GRUB_TIMEOUT:$GRUB_TIMEOUT_STYLE:${GRUB_BACKGROUND+set}:$GRUB_BACKGROUND:$GRUB_CMDLINE_LINUX_DEFAULT"' -- \
		packages/settings/tare-boot.cfg)
	[[ $output == '1:hidden:set::quiet nomodeset splash loglevel=3' ]]
	# shellcheck disable=SC2016
	[[ $(GRUB_BACKGROUND=/boot/mine.png sh -c '. "$1"; echo "$GRUB_BACKGROUND"' -- \
		packages/settings/tare-boot.cfg) == /boot/mine.png ]]
	pass "The desktop's settings: history and prompt in a shell you type in, and GRUB's boot options"
}

# GTK 3 apps in GNOME's style and accent colour, and Tare's icons on the accent: the service's program, as a login
# starts it. gsettings is the stand-in of setup_system, and two files stand in for the accent rules, which
# desktop-settings makes (test_packages_settings_script).
test_packages_settings_theme() {
	local root="$test_dir/packages-settings-theme" theme output accent
	setup_system "$root"
	accent=$root/fs/var/lib/tare
	mkdir -p "$accent" "$root/fs/usr/share/icons"
	echo '/* the light rules */' >"$accent/gtk3-accent.css"
	echo '/* the dark rules */' >"$accent/gtk3-accent-dark.css"
	# Tare's icons, a theme for each accent, as the setup puts them there.
	tar -xzf "$root/icons.tar.gz" -C "$root/fs/usr/share/icons"
	# With GNOME's own blue it writes nothing. With another accent it writes the colour beside your gtk.css for
	# GTK 3, which gets one line in front of what it has; the rules are the dark ones in dark style. Back on blue, the
	# colour goes and the line stays. A change of the accent or the style is taken, and one of another setting is not.
	grep -Fqx 'rules=/var/lib/tare' packages/settings/gtk3-theme-auto
	sed "s#/var/lib/tare#$accent#; s# /usr/local/share/icons# $root/fs/usr/local/share/icons#; s# /usr/share/icons# $root/fs/usr/share/icons#" \
		packages/settings/gtk3-theme-auto >"$root/theme-auto"
	theme=(env -u XDG_CONFIG_HOME MOCK="$root" PATH="$root/bin:$PATH" HOME="$root/user" sh "$root/theme-auto")
	"${theme[@]}"
	[[ ! -e $root/user ]]
	mkdir -p "$root/user/.config/gtk-3.0"
	echo '/* mine */' >"$root/user/.config/gtk-3.0/gtk.css"
	MOCK_ACCENT=orange "${theme[@]}"
	MOCK_ACCENT=orange "${theme[@]}"
	diff -u <(printf '%s\n' '@import url("tare-accent.css");' '/* mine */') "$root/user/.config/gtk-3.0/gtk.css"
	[[ $(tail -n +2 "$root/user/.config/gtk-3.0/tare-accent.css") == "@import url(\"$accent/gtk3-accent.css\");"$'\n''@define-color tare_accent #ed5b00;' ]]
	: >"$root/log"
	MOCK_ACCENT=purple MOCK_STYLE=prefer-dark "${theme[@]}"
	[[ $(tail -n +2 "$root/user/.config/gtk-3.0/tare-accent.css") == "@import url(\"$accent/gtk3-accent-dark.css\");"$'\n''@define-color tare_accent #9141ac;' ]]
	grep -Fqx 'gsettings set org.gnome.desktop.interface gtk-theme Adwaita-dark' "$root/log"
	[[ $(grep -c '^gsettings get org.gnome.desktop.interface accent-color$' "$root/log") == 1 ]]
	: >"$root/log"
	MOCK_ACCENT=blue MOCK_CHANGES="accent-color: 'blue'" "${theme[@]}"
	[[ $(grep -c '^gsettings get org.gnome.desktop.interface accent-color$' "$root/log") == 2 ]]
	[[ $(wc -l <"$root/user/.config/gtk-3.0/tare-accent.css") == 1 ]]
	diff -u <(printf '%s\n' '@import url("tare-accent.css");' '/* mine */') "$root/user/.config/gtk-3.0/gtk.css"
	# Another GTK 3 theme is the user's own choice: it is not changed, in either style, and Tare's rules, which are
	# Adwaita's, are not laid over it. That is so from the moment it is chosen, and with Adwaita the colour is back.
	: >"$root/log"
	MOCK_ACCENT=orange "${theme[@]}"
	MOCK_GTK=Arc MOCK_ACCENT=orange "${theme[@]}"
	[[ $(wc -l <"$root/user/.config/gtk-3.0/tare-accent.css") == 1 ]]
	MOCK_GTK=Arc MOCK_STYLE=prefer-dark MOCK_ACCENT=orange "${theme[@]}"
	[[ $(wc -l <"$root/user/.config/gtk-3.0/tare-accent.css") == 1 ]]
	if grep -q '^gsettings set .* gtk-theme ' "$root/log"; then return 1; fi
	MOCK_GTK=Adwaita-dark MOCK_ACCENT=orange "${theme[@]}"
	grep -Fqx 'gsettings set org.gnome.desktop.interface gtk-theme Adwaita' "$root/log"
	grep -Fqx '@define-color tare_accent #ed5b00;' "$root/user/.config/gtk-3.0/tare-accent.css"
	: >"$root/log"
	MOCK_CHANGES="gtk-theme: 'Arc'" "${theme[@]}"
	[[ $(grep -c '^gsettings get org.gnome.desktop.interface gtk-theme$' "$root/log") == 2 ]]
	# And nothing is written for a user who never had the colour.
	mv "$root/user" "$root/user.before"
	MOCK_GTK=Arc MOCK_ACCENT=orange "${theme[@]}"
	[[ ! -e $root/user ]]
	mv "$root/user.before" "$root/user"
	# Tare's icons follow the accent, at the start and at a change, from the system's folders or the user's own. Of
	# the themes that are there, one for each accent, three are taken away, and two of them put elsewhere.
	rm -r "$root/fs/usr/share/icons/Tare-"{blue,teal,green}
	mkdir -p "$root/fs/usr/local/share/icons/Tare-blue" "$root/user/.local/share/icons/Tare-teal"
	touch "$root/fs/usr/local/share/icons/Tare-blue/index.theme" "$root/user/.local/share/icons/Tare-teal/index.theme"
	for output in blue red teal; do
		: >"$root/log"
		MOCK_ICONS=Tare-yellow MOCK_ACCENT=$output "${theme[@]}"
		[[ $(grep '^gsettings set .* icon-theme ' "$root/log") == "gsettings set org.gnome.desktop.interface icon-theme Tare-$output" ]]
	done
	: >"$root/log"
	MOCK_ICONS=Tare-yellow MOCK_ACCENT=blue MOCK_CHANGES="accent-color: 'blue'" "${theme[@]}"
	[[ $(grep -c '^gsettings set org.gnome.desktop.interface icon-theme Tare-blue$' "$root/log") == 2 ]]
	# Nothing is set where the icons are right already, where they are the user's own choice (Adwaita, or a theme
	# with a name like Tare's), or where the accent has no theme of Tare's here.
	: >"$root/log"
	MOCK_ICONS=Tare-teal MOCK_ACCENT=teal "${theme[@]}"
	MOCK_ICONS=Adwaita MOCK_ACCENT=teal "${theme[@]}"
	MOCK_ICONS=Papirus MOCK_ACCENT=teal "${theme[@]}"
	MOCK_ICONS=Tare-draft MOCK_ACCENT=teal "${theme[@]}"
	MOCK_ICONS=Tare-yellow MOCK_ACCENT=green "${theme[@]}"
	[[ $(grep -c '^gsettings get org.gnome.desktop.interface icon-theme$' "$root/log") == 5 ]]
	if grep -q '^gsettings set .* icon-theme ' "$root/log"; then return 1; fi
	# Where there are no rules, since GTK 3's Adwaita could not be read, GTK 3 apps keep their blue: nothing is written.
	rm -r "$accent" "$root/user"
	MOCK_ACCENT=orange "${theme[@]}"
	[[ ! -e $root/user ]]
	pass "The desktop's settings: GTK 3 apps in GNOME's style and accent colour, and Tare's icons in the accent"
}

# The program that apt runs after an update, and desktop-settings when the package is set up: the app catalogue's
# JPEG XL icons become PNG, under the same names.
test_packages_settings_catalog() {
	local root="$test_dir/packages-settings-catalog" icons
	icons=$root/fs/var/lib/swcatalog/icons/debian/64x64
	mkdir -p "$root/bin" "$icons" "$root/fs/var/lib/swcatalog/icons/other/64x64"
	printf '\xff\x0a one' >"$icons/one.jxl"
	printf '\xff\x0a bad' >"$icons/two.jxl"
	echo 'a PNG already' >"$root/fs/var/lib/swcatalog/icons/other/64x64/three.jxl"
	# djxl as a stand-in that cannot read one of them.
	# shellcheck disable=SC2016
	printf '%s\n' '#!/bin/sh' 'echo run >>"$MOCK/djxl"' 'if grep -aq bad "$2"; then exit 1; fi' 'echo PNG >"$3"' >"$root/bin/djxl"
	chmod +x "$root/bin/djxl"
	MOCK="$root" DPKG_ROOT="$root/fs" PATH="$root/bin:$PATH" sh packages/settings/png-catalog-icons
	[[ $(<"$icons/one.jxl") == PNG && $(<"$root/fs/var/lib/swcatalog/icons/other/64x64/three.jxl") == 'a PNG already' ]]
	[[ $(tail -c 3 "$icons/two.jxl") == bad && $(ls "$icons") == $'one.jxl\ntwo.jxl' && $(wc -l <"$root/djxl") == 2 ]]
	# A folder that is converted already is left alone.
	MOCK="$root" DPKG_ROOT="$root/fs" PATH="$root/bin:$PATH" sh packages/settings/png-catalog-icons
	[[ $(wc -l <"$root/djxl") == 2 ]]
	pass "The desktop's settings: the app catalogue's icons as PNG"
}
