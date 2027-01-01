#!/usr/bin/env bash
# Tare: build the installer image for Debian testing with Tare's answers inside it. It is the
# netinst image of Debian's stable release, whose installer is released as one tested piece, with
# debian-preseed.cfg as the installer's own answers (preseed.cfg in both of its initrds, read before the network
# starts), debian-hooks.sh, debian-late.sh and install.sh beside it in /tare, and boot menus that name
# Tare. In place of the stable release's packages the image has those of the new system (the package
# pool, below), so the installer takes all of it from the image, with no mirror. The graphical installer gets GNOME's
# font (Adwaita Sans, AdwaitaSans-Regular.ttf beside this script, under the licence in AdwaitaSans-LICENSE),
# dark colours and Tare's banner and icons; the boot menus get Tare's background and its brass for the chosen entry (the
# tare-*.png files in logos, drawn from its tare-logo.svg). The menu and the installer take the screen's
# own resolution, up to full HD, in place of Debian's 800 by 600. Debian's signed boot loader and kernel stay as
# they are, so Secure Boot still starts it. The menus have two entries: the install and the rescue
# mode.
# The desktop setup's own small downloads (keys and the files of the Flatpak remotes) are on the image as well, in
# /tare/downloads, for the install to take in place of the network. So are Tare's own packages, in
# /tare/packages, each as NAME.deb: the new system's name, its logos, boot screen and wallpaper, its apt source, the
# desktop's settings, the dock, the top bar, the theme, Tare Store and Git Accounts, which debian-late.sh installs.
#
# Usage: installers/build-debian-iso.sh OUTPUT_ISO
#   OUTPUT_ISO  the image to write; a report of what takes its room goes beside it, in OUTPUT.sizes.txt, and to
#               the output
# TARE_PACKAGES=DIR takes Tare's packages from that folder, as packages/build.sh, packages/icons.sh,
# packages/tare-sources.sh, packages/store.sh and packages/git-accounts.sh write them. Without it they are built here,
# first of all, with the version TARE_VERSION, or 0~dev: that needs what the five scripts need, and Debian testing for
# the icon service, tare-sources, the store and Git Accounts.
# TARE_NETINST=FILE takes that netinst image in place of downloading it; it must still match Debian's
# signed checksums. TARE_CACHE=DIR keeps the two large downloads in that folder from one build to the
# next: the netinst image, and the packages in DIR/packages. A build takes from there what still matches
# Debian's signed checksums, of the image and of each package, downloads the rest, and leaves in the folder what
# it used and nothing else, so the image is the one a build without the folder makes.
# TARE_SYSTEM_IMAGE=1 also puts the system on the image as one file, /live/filesystem.squashfs, which
# build-system-image.sh, beside this script, makes from the packages on the image, with the list of its packages in
# /tare/system.packages, and leaves those packages out of the pool; and the component of Debian's installer that copies
# such a file to the disk, live-installer. gnome and gnome-core stay in the pool whatever the system image has, because
# debian-late.sh packages reads its list of GNOME's packages from them (trim_pool, below). Unset or empty, the
# image has none of it.
# GH_TOKEN, where it is set, goes to GitHub's API and nowhere else: the build asks it for a maker's release of a tool
# that Debian testing does not have (maker_releases, below), and GitHub answers an address without a token only 60
# times an hour. curl reads it from its input: an argument is for every user of the computer to read.
# Needs curl, gpg, gpgv, xorriso, cpio, gzip, md5sum, sha256sum, tar, apt, dpkg-deb and jq; with TARE_SYSTEM_IMAGE=1
# also mmdebstrap, tar2sqfs (squashfs-tools-ng) and newuidmap (uidmap).
# First of all, no trace of the commands, whoever asked for one: it would show the token.
set +x
token=${GH_TOKEN:-}
unset GH_TOKEN
set -euo pipefail

readonly netinst_url=https://cdimage.debian.org/debian-cd/current/amd64/iso-cd
# The Debian CD signing key, which signs the stable release's images, as https://www.debian.org/CD/verify lists
# it; the key itself is debian-cd-key.asc, beside this script.
readonly cd_key_fingerprint=DF9B9C49EAA9298432589D76DA87E80D6294BE9B
readonly title='Install Tare'
# Tare's two extensions of GNOME Shell, each with its package: the image is not built for a GNOME Shell that one of
# them does not list.
readonly extensions=(tare-dock@tare-os tare-topbar@tare-os)
# The package pool's packages besides the ones the installer's own lists give (the base system, the standard
# utilities, the desktop and GNOME, English). The kernel and the boot loader, with initramfs-tools, which the
# installer uses; what the installer adds for the hardware, the disks and the partitioning it finds; and what the
# setup, install.sh, installs, with what Tare's own packages depend on (packages/debian/control), which apt takes
# from the disc as it installs them. What Tare Store, the icon service and tare-sources depend on is not here: their
# packages say it, below. GRUB for BIOS goes in apart: it cannot share a system with GRUB for UEFI.
readonly boot_packages=(linux-image-amd64 initramfs-tools grub-efi-amd64 grub-efi-amd64-signed shim-signed efibootmgr)
readonly installer_packages=(installation-report eject laptop-detect os-prober lvm2 cryptsetup cryptsetup-initramfs
	btrfs-progs xfsprogs mdadm dosfstools qemu-guest-agent spice-vdagent open-vm-tools open-vm-tools-desktop)
readonly setup_packages=(ca-certificates curl gnupg git gh make firefox
	libreoffice-writer libreoffice-calc libreoffice-impress libreoffice-gnome
	flatpak libjxl-tools gnome-shell-extension-manager systemd-coredump
	gnome-themes-extra plymouth plymouth-themes dconf-cli dconf-gsettings-backend libglib2.0-bin)
# What the setup installs and the system works without: the terminal's tools, the scanner app, Boxes, Amberol, the
# music player, and fingerprint sign-in (libpam-fprintd, which brings fprintd). Debian takes a package out of testing
# while it has a serious bug, and puts it back later. One that testing does not have is left out of the image, which
# is built all the same, and the setup leaves it out too (apt_install_optional in install.sh, with the same
# packages), unless its maker has a release to take in its place (maker_releases), or Debian a package of it
# elsewhere (debian_elsewhere). Boxes and fingerprint sign-in have neither, and are only ever left out.
readonly optional_packages=(jq ripgrep shellcheck shfmt starship rustup fastfetch simple-scan gnome-boxes amberol libpam-fprintd)
# With Boxes comes libvirt, and two of the packages that recommends are left out of the pool, as the setup leaves them
# out of the system (apt_without in install.sh, with the same two): its storage drivers for LVM and iSCSI, which bring
# lvm2 and open-iscsi. apt leaves out a package that is named with a - at its end, and gives nothing for a set that
# names one it does not know: so one that apt does not know by name any more is not named.
readonly boxes_without=(libvirt-daemon-driver-storage-logical libvirt-daemon-driver-storage-iscsi)
# Six of them have a maker who releases the program itself on GitHub, as one file or in an archive. Where Debian
# testing does not have one of the six, the image gets the maker's latest release in its place, as a package of
# Debian's name (maker_package, below), and the setup installs it as it would Debian's. Each line: the package, the
# maker's project, a pattern for the one file of a release that is for Linux on amd64, the program's name, and what
# the program needs of the system. All but fastfetch are static programs, which need nothing.
readonly maker_releases=(
	'jq jqlang/jq ^jq-linux-amd64$ jq'
	'ripgrep BurntSushi/ripgrep -x86_64-unknown-linux-musl[.]tar[.]gz$ rg'
	'shellcheck koalaman/shellcheck [.]linux[.]x86_64[.]tar[.]gz$ shellcheck'
	'shfmt mvdan/sh _linux_amd64$ shfmt'
	'starship starship/starship ^starship-x86_64-unknown-linux-musl[.]tar[.]gz$ starship'
	'fastfetch fastfetch-cli/fastfetch ^fastfetch-linux-amd64[.]tar[.]gz$ fastfetch libc6 (>= 2.34)'
)
# rustup, Document Scanner and Amberol have no such release. Where Debian testing does not have one of the three, the
# image gets Debian's own package from another place of Debian's, the first that has one which installs on testing
# (debian_package, below): unstable, which most often still has a package that testing lost, then testing as it was
# so many days ago, from Debian's snapshots (snapshot.debian.org), which keep every package Debian ever had.
readonly debian_elsewhere=(rustup simple-scan amberol)
readonly snapshot_days=(7 30 90 180)
# The image is not written without Document Scanner: with none of those places, the build stops.
readonly never_left_out=(simple-scan)
readonly bios_packages=(grub-pc)
# What an install takes from the pool also where the system comes from one file (TARE_SYSTEM_IMAGE): what depends on the
# computer, which that file leaves out, and the two packages that debian-late.sh reads its list of GNOME's from. Of GRUB
# that is every part for one kind of firmware, BIOS or UEFI: the installer first removes the other kind's, and stops
# where the system has parts of it that something else needs.
readonly always_in_pool=(grub-efi-amd64 grub-efi-amd64-bin grub-efi-amd64-signed shim-signed efibootmgr grub-pc grub-pc-bin
	intel-microcode amd64-microcode lvm2 cryptsetup cryptsetup-initramfs mdadm btrfs-progs xfsprogs qemu-guest-agent
	spice-vdagent open-vm-tools gnome gnome-core)
# Tare's own packages that go on the image, the ones debian-late.sh installs.
readonly tare_packages=(tare-archive-keyring tare-release tare-branding tare-desktop-settings gnome-shell-extension-tare-dock gnome-shell-extension-tare-topbar tare-theme tare-icons tare-sources tare-store tare-git-accounts actionlint)

fail() {
	printf 'build-debian-iso: %s\n' "$1" >&2
	exit 1
}

# Each stage says what it does as it starts. On a terminal, the two large downloads also show how far they are:
# curl's bar for the netinst image, and one line for the packages, from apt's own status lines.
live=
if [[ -t 2 ]]; then
	live=1
fi
stage() {
	printf 'build-debian-iso: %s...\n' "$1" >&2
}
# apt's status lines (dlstatus:FILE:PERCENT:TEXT) as one line that updates in place; read to the end either way.
apt_progress() {
	local kind _ percent text
	while IFS=: read -r kind _ percent text; do
		if [[ -n $live && $kind == dlstatus ]]; then
			printf '\r  %3d%%  %s\033[K' "${percent%.*}" "$text" >&2
		fi
	done
	if [[ -n $live ]]; then
		printf '\r\033[K' >&2
	fi
}

(($# == 1)) || fail "usage: $0 OUTPUT_ISO"
output=$1
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
system_image=${TARE_SYSTEM_IMAGE:-}
[[ -z $system_image || $system_image == 1 ]] || fail "TARE_SYSTEM_IMAGE is 1 or nothing, and not '$system_image'."
commands=(curl gpg gpgv xorriso cpio gzip md5sum sha256sum tar apt-get apt-cache apt-ftparchive dpkg-deb jq)
# What build-system-image.sh needs is asked for here too: its turn comes after all the downloads.
[[ -z $system_image ]] || commands+=(mmdebstrap tar2sqfs newuidmap)
for command in "${commands[@]}"; do
	command -v "$command" >/dev/null || fail "$command is required."
done
work=$(mktemp -d)
# The agent that gpg starts for its folder below stops first. Its sockets are not in that folder: GnuPG makes a folder
# for them in /run/user, one for each GNUPGHOME.
clean_up() {
	if [[ -d ${work:?}/gnupg ]]; then
		gpgconf --homedir "$work/gnupg" --kill all 2>/dev/null || true
		gpgconf --homedir "$work/gnupg" --remove-socketdir 2>/dev/null || true
	fi
	rm -rf -- "$work"
}
trap clean_up EXIT
cache=${TARE_CACHE:-}
if [[ -n $cache ]]; then
	mkdir -p "$cache/packages"
	cache=$(cd -- "$cache" && pwd)
fi

# Tare's own packages, first: a build of them that fails, or a folder without one of them, stops here, before
# anything is downloaded. On the image each has its name alone, without its version.
packages=${TARE_PACKAGES:-}
if [[ -n $packages ]]; then
	stage "Taking Tare's packages from $packages"
else
	stage "Building Tare's packages"
	packages=$work/packages
	# Each says itself what is wrong, and its steps where this build says its own.
	"$here/../packages/build.sh" "${TARE_VERSION:-0~dev}" "$packages" >&2 || exit 1
	"$here/../packages/icons.sh" "${TARE_VERSION:-0~dev}" "$packages" >&2 || exit 1
	"$here/../packages/tare-sources.sh" "${TARE_VERSION:-0~dev}" "$packages" >&2 || exit 1
	"$here/../packages/store.sh" "${TARE_VERSION:-0~dev}" "$packages" >&2 || exit 1
	"$here/../packages/git-accounts.sh" "${TARE_VERSION:-0~dev}" "$packages" >&2 || exit 1
fi
mkdir -p "$work/disc/tare/packages"
for name in "${tare_packages[@]}"; do
	built=("$packages/${name}"_*.deb)
	[[ ${#built[@]} == 1 && -s ${built[0]} ]] ||
		fail "$packages does not have one package $name: make packages builds them, in dist/packages."
	cp -- "${built[0]}" "$work/disc/tare/packages/$name.deb"
done
# What the four packages that are compiled depend on, for the package pool: PackageKit, Flatpak and fwupd for Tare
# Store, gh and git for Git Accounts, gpg and pkexec among others for tare-sources, and for them and the icon service the libraries each was compiled
# against, which its build writes in the package and no list here could follow. Of a choice, the first; whether testing
# has each in the version asked for is apt's to say, when it works out the pool.
needed=
for name in tare-icons tare-sources tare-store tare-git-accounts; do
	needs=$(dpkg-deb -f "$work/disc/tare/packages/$name.deb" Depends) && [[ -n $needs ]] ||
		fail "$name.deb does not say what it depends on."
	needed+="$needs,"
done
mapfile -t needed_packages < <(tr ',' '\n' <<<"$needed" | sed -E 's/^ +//; s/[ (|:].*//' | grep . | LC_ALL=C sort -u)

download() {
	local show=-s
	if [[ -n $live && $1 == *.iso ]]; then
		show=--progress-bar
	fi
	curl -fSL "$show" --proto '=https' --retry 3 --retry-all-errors -o "$2" "$netinst_url/$1" ||
		fail "Unable to download $netinst_url/$1."
}

# Debian's checksums, with a good signature by its stable images' key: VALIDSIG ends with the fingerprint of
# the signing key's primary key.
stage "Checking Debian's signed checksums of its stable images"
download SHA256SUMS "$work/SHA256SUMS"
download SHA256SUMS.sign "$work/SHA256SUMS.sign"
gpg --batch --quiet --dearmor <"$here/debian-cd-key.asc" >"$work/key.gpg"
status=$(gpgv --status-fd 1 --keyring "$work/key.gpg" "$work/SHA256SUMS.sign" "$work/SHA256SUMS" 2>/dev/null) ||
	fail "Debian's checksums do not have a good signature by its stable images' key."
[[ $(awk '$2 == "VALIDSIG" {print $NF}' <<<"$status") == "$cd_key_fingerprint" ]] ||
	fail "Debian's checksums are not signed by the key $cd_key_fingerprint."
# The image has its release's version in its name; the checksums also list Debian Edu's and the Mac's images.
listed=$(awk '$2 ~ /^debian-[0-9][0-9.]*-amd64-netinst\.iso$/ {print $1, $2}' "$work/SHA256SUMS")
read -r sum netinst_name <<<"$listed"
[[ $sum =~ ^[0-9a-f]{64}$ && $listed != *$'\n'* ]] ||
	fail "Debian's checksums do not list one debian-VERSION-amd64-netinst.iso."
netinst=${TARE_NETINST:-$work/$netinst_name}
if [[ -n ${TARE_NETINST:-} ]]; then
	stage "Checking $netinst against them"
elif [[ -n $cache && -s $cache/$netinst_name && $(sha256sum <"$cache/$netinst_name") == "$sum  -" ]]; then
	netinst=$cache/$netinst_name
	stage "Taking $netinst_name from $cache"
else
	# Into the folder kept between builds, where there is one, in place of an earlier release's image.
	if [[ -n $cache ]]; then
		netinst=$cache/$netinst_name
		find "$cache" -maxdepth 1 -name 'debian-*-amd64-netinst.iso' -delete
	fi
	stage "Downloading $netinst_name"
	download "$netinst_name" "$netinst"
fi
[[ $(sha256sum <"$netinst") == "$sum  -" ]] ||
	fail "$netinst does not match Debian's signed checksum of $netinst_name, its current stable image."

stage "Adding the answers and Tare's look to the installer"
# The files that change, taken out of the image. md5sum.txt lists the image's files for its integrity check.
changed=(/install.amd/initrd.gz /install.amd/gtk/initrd.gz /boot/grub/grub.cfg /boot/grub/theme/1 /boot/grub/theme/dark-1
	/boot/grub/theme/hl_c.png /isolinux/gtk.cfg /isolinux/txt.cfg /isolinux/menu.cfg /isolinux/stdmenu.cfg
	/isolinux/splash.png)
extract=()
for file in "${changed[@]}" /md5sum.txt; do
	mkdir -p "$work/iso${file%/*}"
	extract+=(-extract "$file" "$work/iso$file")
done
xorriso -osirrox on -indev "$netinst" "${extract[@]}" -extract /.disk/info "$work/info" 2>"$work/xorriso.log" ||
	fail "Unable to read $netinst: $(tail -n 3 "$work/xorriso.log")"
chmod -R u+w "$work/iso"

# The installer loads its kernel's modules from packages on the image, so both have to be of one kernel version:
# with the modules of another one it stops at "No kernel modules were found". md5sum.txt names every package.
module_kernels=$(sed -n 's#^.*/[^/_]*-modules-\([^/_]*\)-di_[^/]*\.udeb$#\1#p' "$work/iso/md5sum.txt" | sort -u)
[[ -n $module_kernels ]] || fail "$netinst_name has no kernel module packages for its installer."
# live-installer needs three more of the installer's components, which it does not bring: the kernel's modules to open
# the system's one file, and the tools that copy the files' extended attributes.
if [[ -n $system_image ]]; then
	for component in squashfs-modules loop-modules attr-udeb; do
		grep -Eq "/$component(-[^/]*-di)?_[^/]*\.udeb\$" "$work/iso/md5sum.txt" ||
			fail "$netinst_name has no $component, which live-installer needs."
	done
fi

# The answers and the three scripts, added to each initrd as a cpio archive of their own, owned by root.
mkdir -p "$work/payload/tare"
cp "$here/debian-preseed.cfg" "$work/payload/preseed.cfg"
cp "$here/debian-hooks.sh" "$here/debian-late.sh" "$here/install.sh" "$work/payload/tare/"
files=(preseed.cfg tare tare/debian-hooks.sh tare/debian-late.sh tare/install.sh)
# For the graphical installer alone, the look: Adwaita Sans with the rule that puts it in front of the installer's
# DejaVu Sans, and the dark colours after the lines of the installer's own gtkrc, which name its theme and font.
# Tare's banner takes the place of Debian's two, the usual one and the one of its high-contrast theme, and its two
# icons that of Debian's, beside notes and warnings. The installer draws the banner as it is, in the middle, and
# stretches its first and last column over the rest of the screen: the art fades out to the ground of the page there.
look=(etc/fonts/conf.d/30-tare.conf usr/share/fonts/truetype/adwaita
	usr/share/fonts/truetype/adwaita/AdwaitaSans-Regular.ttf etc/gtk-2.0/gtkrc
	usr/share/graphics/logo_debian.png usr/share/graphics/logo_debian_dark.png
	usr/share/graphics/note_icon.png usr/share/graphics/warning_icon.png)
mkdir -p "$work/payload/etc/fonts/conf.d" "$work/payload/etc/gtk-2.0" "$work/payload/usr/share/fonts/truetype/adwaita"
cp "$here/debian-installer-fonts.conf" "$work/payload/etc/fonts/conf.d/30-tare.conf"
cp "$here/AdwaitaSans-Regular.ttf" "$work/payload/usr/share/fonts/truetype/adwaita/"
mkdir -p "$work/payload/usr/share/graphics"
cp "$here/../logos/tare-banner.png" "$work/payload/usr/share/graphics/logo_debian.png"
cp "$here/../logos/tare-banner.png" "$work/payload/usr/share/graphics/logo_debian_dark.png"
cp "$here/../logos/tare-note.png" "$work/payload/usr/share/graphics/note_icon.png"
cp "$here/../logos/tare-warning.png" "$work/payload/usr/share/graphics/warning_icon.png"
for initrd in /install.amd/initrd.gz /install.amd/gtk/initrd.gz; do
	gzip -dc "$work/iso$initrd" >"$work/initrd"
	kernel=$(cpio --quiet -t <"$work/initrd" | sed -n 's#^\(usr/\)\{0,1\}lib/modules/\([^/]*\)$#\2#p' | sort -u)
	[[ -n $kernel && $kernel == "$module_kernels" ]] ||
		fail "$netinst_name does not fit together: the installer in $initrd has the kernel ${kernel:-(none)}, and the image's kernel modules are for ${module_kernels//$'\n'/, }. Its installer would stop at \"No kernel modules were found\"."
	added=("${files[@]}")
	if [[ $initrd == */gtk/* ]]; then
		gtkrc=$(cpio --quiet -i --to-stdout etc/gtk-2.0/gtkrc <"$work/initrd")
		[[ $gtkrc == *gtk-theme-name* && $gtkrc == *gtk-font-name* ]] ||
			fail "$initrd no longer has /etc/gtk-2.0/gtkrc with its theme and font."
		printf '%s\n' "$gtkrc" "$(<"$here/debian-installer-gtkrc")" >"$work/payload/etc/gtk-2.0/gtkrc"
		for file in logo_debian note_icon warning_icon; do
			grep -Fqx "usr/share/graphics/$file.png" < <(cpio --quiet -t <"$work/initrd") ||
				fail "$initrd no longer has its picture /usr/share/graphics/$file.png."
		done
		added+=("${look[@]}")
	fi
	(cd "$work/payload" && printf '%s\n' "${added[@]}" | cpio --quiet -o -H newc -R 0:0 -A -F "$work/initrd")
	gzip -9nc "$work/initrd" >"$work/iso$initrd"
done

# The boot menus name Tare. Each text must be there as it is in Debian's image, or the build stops.
replace() {
	local file=$work/iso$1 text
	text=$(<"$file")
	[[ $text == *"$2"* ]] || fail "$1 no longer has: $2"
	printf '%s\n' "${text//"$2"/"$3"}" >"$file"
}
# The same for a whole line that has the release's version, or a character that differs between releases: $2 is
# an extended regular expression for the line.
retitle() {
	grep -Eqx -- "$2" "$work/iso$1" || fail "$1 no longer has a line like: $2"
	sed -E -i "s#^($2)\$#$3#" "$work/iso$1"
}
replace /boot/grub/grub.cfg "menuentry --hotkey=g 'Graphical install'" "menuentry --hotkey=g '$title'"
replace /boot/grub/grub.cfg "menuentry --hotkey=i 'Install'" "menuentry --hotkey=r 'Rescue mode'"
retitle /boot/grub/theme/1 'title-text: "Debian GNU/Linux [^"]*"' 'title-text: "Tare, based on Debian testing"'
retitle /boot/grub/theme/dark-1 'title-text: "Debian GNU/Linux [^"]*"' 'title-text: "Tare, based on Debian testing"'
# The line under that title, which the BIOS menu has as its title.
for theme in 1 dark-1; do
	replace "/boot/grub/theme/$theme" 'text = "Debian GNU/Linux UEFI Installer menu"' 'text = "Installer menu (UEFI mode)"'
done
replace /isolinux/gtk.cfg 'menu label ^Graphical install' "menu label ^$title"
replace /isolinux/txt.cfg 'menu label ^Install' 'menu label ^Rescue mode'
retitle /isolinux/menu.cfg 'menu title .?Debian GNU/Linux installer menu \(BIOS mode\)' 'menu title Tare installer, based on Debian'
# Two entries, in place of Debian's menu: the install, and the rescue mode, which installs nothing. Debian's other
# entries are left out. The expert and automated installs, the high-contrast one and the one with speech, which is
# the text install read aloud, are other installs than the one the answers are for; with a BIOS, the one with speech
# also started by itself after 30 seconds. Both menus have Debian's two installs first and everything else after
# them: the rest is cut off, and the second, the text install, becomes the rescue mode with rescue/enable=true, which
# is how Debian's own starts. Without that option it is the text install still, for a screen the graphical installer
# does not work on (README.md).
menu=$work/iso/boot/grub/grub.cfg
grep -q '^submenu ' "$menu" || fail '/boot/grub/grub.cfg no longer has its submenus after the two installs.'
sed -i '/^submenu /,$d' "$menu"
rescue=$(sed -n "/^menuentry --hotkey=r 'Rescue mode' {\$/,/^}\$/p" "$menu")
[[ $rescue == *' --- '*$'\n}' ]] || fail '/boot/grub/grub.cfg no longer has the text install as one entry with its kernel options.'
replace /boot/grub/grub.cfg "$rescue" "${rescue/ --- / rescue\/enable=true --- }"
grep -qx 'include txt\.cfg' "$work/iso/isolinux/menu.cfg" || fail '/isolinux/menu.cfg no longer has: include txt.cfg'
sed -i '/^include txt\.cfg$/q' "$work/iso/isolinux/menu.cfg"
rescue=$(<"$work/iso/isolinux/txt.cfg")
[[ $rescue == 'label install'$'\n'*' --- '* ]] || fail '/isolinux/txt.cfg no longer is the one entry, label install, with its kernel options.'
rescue=${rescue/#label install/label rescue}
printf '%s\n' "${rescue/ --- / rescue\/enable=true --- }" >"$work/iso/isolinux/txt.cfg"
# Their look: Tare's background, which both menus show (GRUB's theme and grub.cfg name the BIOS menu's file),
# and brass with dark text for the chosen entry, in place of Debian's blue with white. Colours are #AARRGGBB.
for file in /isolinux/splash.png /boot/grub/theme/hl_c.png; do
	[[ -s $work/iso$file ]] || fail "$netinst_name no longer has $file."
done
cp "$here/../logos/tare-splash.png" "$work/iso/isolinux/splash.png"
cp "$here/../logos/tare-highlight.png" "$work/iso/boot/grub/theme/hl_c.png"
replace /isolinux/stdmenu.cfg '#ffffffff #76a1d0ff' '#ff1e1e1e #ffe5a50a'
# The resolution. Debian's menu is 800 by 600 and the installer keeps the menu's (gfxpayload=keep), stretched
# over a larger screen. With UEFI, GRUB takes full HD where the screen has it, and else the screen's own: a 4K
# screen has full HD too, and the installer's print stays readable there. The background for it is a full-HD one
# of its own, cut to the screen's shape from the bottom right, where the mark and its glow are, and never
# stretched; it goes on the image as /tare/tare-menu.png, with the files added below. Debian's high-contrast menu has a
# plain ground and keeps it. With a BIOS, the menu stays as it is and the kernel gets 1024 by 768 (vga=791),
# the largest mode every BIOS has, in place of 800 by 600 (vga=788).
# Once an entry is chosen, GRUB clears a box in the middle for its messages, 70% of the screen high where the theme
# does not say, which cut the top off the mark. At 60% it ends above the mark and the glow.
replace /boot/grub/grub.cfg 'set gfxmode=800x600' 'set gfxmode=1920x1080,auto'
menu_background='desktop-image: "/tare/tare-menu.png"\ndesktop-image-scale-method: "crop"'
menu_background+='\ndesktop-image-h-align: "right"\ndesktop-image-v-align: "bottom"\nterminal-height: "60%"'
retitle /boot/grub/theme/1 'desktop-image: "[^"]*"' "$menu_background"
! grep -q '^desktop-image:' "$work/iso/boot/grub/theme/dark-1" ||
	retitle /boot/grub/theme/dark-1 'desktop-image: "[^"]*"' "$menu_background"
mkdir -p "$work/disc/tare"
cp "$here/../logos/tare-menu.png" "$work/disc/tare/"
replace /isolinux/gtk.cfg 'vga=788' 'vga=791'
replace /isolinux/txt.cfg 'vga=788' 'vga=791'

# The setup's own downloads, made now and put on the image in /tare/downloads, so that an install
# takes them from there and not from the network: the signing keys of the package repositories and the files of the
# Flatpak remotes. Each file is named by the SHA-256 of its address, which is how
# install.sh looks for it; index.txt lists them. An address that is not here is downloaded by the install as ever. The scripts
# check each key's fingerprint, as they do that of a key they download.
stage "Downloading the setup's files: keys and Flatpak remotes"
mkdir "$work/downloads"
save() {
	local name
	name=$(printf '%s' "$1" | sha256sum)
	curl -fsSL --proto '=https' --retry 3 --retry-all-errors -o "$work/downloads/${name%% *}" "$1" || return 1
	printf '%s  %s\n' "${name%% *}" "$1" >>"$work/downloads/index.txt"
}
# The keys of the package repositories of Mozilla, GitHub, Microsoft (VS Code), Anthropic (Claude), NVIDIA (CUDA and
# its driver) and Docker, and the two Flatpak remotes. Of NVIDIA's and Docker's repositories the image has the key
# alone: the setup installs nothing from them.
for url in https://packages.mozilla.org/apt/repo-signing-key.gpg https://cli.github.com/packages/githubcli-archive-keyring.gpg \
	https://packages.microsoft.com/keys/microsoft.asc https://downloads.claude.ai/claude-desktop/key.asc \
	https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/8793F200.pub \
	https://download.docker.com/linux/debian/gpg \
	https://dl.flathub.org/repo/flathub.flatpakrepo https://dl.flatpark.org/flatpark.flatpakrepo; do
	save "$url" || fail "Unable to download $url."
done
### The package pool
# The system the image installs is on it: every package of Debian testing an install takes, as Debian's mirror
# has them while the image is built, in /pool beside the installer's own, with an index of their own in
# /dists/CODENAME under the label tare-disc. The installer takes its base system from there
# (/.disk/base_installable), and apt the rest: debian-hooks.sh turns Debian's mirror off while it installs, so
# that everything comes from the disc, with a network and without one, and nothing is upgraded meanwhile. Every
# language the installer offers has its packages there too (the languages, below). apt downloads
# the packages and checks them against Debian's signed index; the image's own index is not signed, which the
# installer allows of a disc, and the image as a whole has its SHA-256 beside it. Firefox and gh, from Mozilla's
# and GitHub's repositories, go to /tare/apt with those repositories' lists, which debian-hooks.sh
# hands to apt as its own. The stable release's packages, which only an install of stable takes, are left out.
# TARE_DEBIAN_KEYRING names Debian's archive keyring, when it is not where debian-archive-keyring puts it.
debian_keyring=${TARE_DEBIAN_KEYRING:-/usr/share/keyrings/debian-archive-keyring.gpg}
[[ -s $debian_keyring ]] || fail "$debian_keyring is missing: Debian's archive keyring (debian-archive-keyring) is required."
apt_dir=$work/apt
mkdir -p "$apt_dir/sources" "$apt_dir/preferences" "$apt_dir/lists/partial" "$apt_dir/cache/archives/partial" \
	"$apt_dir/keys"
: >"$apt_dir/status"
# apt with settings of its own, for an empty amd64 system: this machine's packages and sources play no part, and
# neither do its own settings for apt, which apt would read after this file, with the programs they name to be run
# before and after apt's work.
printf '%s\n' 'Dir::Etc::parts "/dev/null";' 'Dir::Etc::main "/dev/null";' \
	'Dir::Etc::SourceList "/dev/null";' "Dir::Etc::SourceParts \"$apt_dir/sources\";" \
	'Dir::Etc::Preferences "/dev/null";' "Dir::Etc::PreferencesParts \"$apt_dir/preferences\";" \
	"Dir::State::Lists \"$apt_dir/lists\";" "Dir::State::status \"$apt_dir/status\";" \
	"Dir::Cache \"$apt_dir/cache\";" 'APT::Architecture "amd64";' 'APT::Architectures { "amd64"; };' \
	'APT::Install-Recommends "true";' 'APT::Sandbox::User "root";' 'Acquire::Languages "none";' \
	'Debug::NoLocking "true";' >"$apt_dir/apt.conf"
export APT_CONFIG=$apt_dir/apt.conf
# The keys of Mozilla's and GitHub's repositories, from the downloads above: each the one key install.sh
# checks for, and nothing else of the file.
mkdir -m 700 "$work/gnupg"
repository_key() {
	local name
	name=$(printf '%s' "$1" | sha256sum)
	gpg --homedir "$work/gnupg" --batch --quiet --import "$work/downloads/${name%% *}" 2>/dev/null || true
	gpg --homedir "$work/gnupg" --batch --export "$2" >"$3" 2>/dev/null || true
	[[ -s $3 ]] || fail "The key from $1 does not have the fingerprint $2."
}
repository_key https://packages.mozilla.org/apt/repo-signing-key.gpg 35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3 \
	"$apt_dir/keys/mozilla.gpg"
repository_key https://cli.github.com/packages/githubcli-archive-keyring.gpg 7F38BBB59D064DBCB3D84D725612B36462313325 \
	"$apt_dir/keys/github-cli.gpg"
# The sources as the installer and the setup write them, so that the lists have the names apt gives them there.
# Debian's first, alone, as the installer has it when debian-late.sh works out GNOME's packages without the apps
# Tare leaves out: it keeps every other browser out, and Mozilla's Firefox would be one. The pin that keeps
# those apps out goes among apt's settings here. apt-get update goes on past a list it could not get: each one is
# checked for.
update_lists() {
	apt-get update -qq 2>"$work/apt.log" || fail "Unable to update the package lists: $(tail -n 3 "$work/apt.log")"
	for list in "$@"; do
		[[ -s $apt_dir/lists/$list ]] || fail "The package list ${list%%_*} did not download: $(tail -n 3 "$work/apt.log")"
	done
}
stage "Reading the package lists of Debian testing, Mozilla and GitHub"
printf '%s\n' 'Types: deb' 'URIs: http://deb.debian.org/debian' 'Suites: testing' 'Components: main non-free-firmware' \
	"Signed-By: $debian_keyring" >"$apt_dir/sources/debian.sources"
update_lists deb.debian.org_debian_dists_testing_InRelease
codename=$(sed -n 's/^Codename: //p' "$apt_dir/lists/deb.debian.org_debian_dists_testing_InRelease")
[[ $codename =~ ^[a-z]+$ ]] || fail "Debian's package lists for testing do not name its codename."
# Tare's packages are for one Debian, by its codename (packages/repository.conf): the system's name file has it, and
# so has Tare's apt source. Once Debian's testing is the next one, an install would leave them out.
# shellcheck source=../packages/repository.conf
suite=$(. "$here/../packages/repository.conf" && printf '%s' "$suite")
[[ $codename == "$suite" ]] ||
	fail "Debian testing is $codename, and Tare's packages are for $suite (packages/repository.conf): an install from this image would leave them out."
gnome=$(TARE_INSTALLER_PIN=$apt_dir/preferences/installer.pref sh "$here/debian-late.sh" packages) ||
	fail "Unable to work out GNOME's packages without the apps Tare leaves out."
printf '%s\n' 'Types: deb' 'URIs: https://packages.mozilla.org/apt' 'Suites: mozilla' 'Components: main' \
	"Signed-By: $apt_dir/keys/mozilla.gpg" '' 'Types: deb' 'URIs: https://cli.github.com/packages' 'Suites: stable' \
	'Components: main' "Signed-By: $apt_dir/keys/github-cli.gpg" >"$apt_dir/sources/makers.sources"
printf '%s\n' 'Package: *' 'Pin: origin packages.mozilla.org' 'Pin-Priority: 1000' >"$apt_dir/preferences/mozilla.pref"
update_lists packages.mozilla.org_apt_dists_mozilla_InRelease cli.github.com_packages_dists_stable_InRelease
# Each set of packages as apt would install it on an empty system: their addresses, then the packages, which apt
# checks against the signed lists.
: >"$work/addresses"
# With a folder kept between builds, a set's packages come from there where the folder has them as the signed
# lists have them: each list gives a package's file, by its path in the repository, with its SHA-256, and a
# package's address ends in that path. apt takes a package that is in its cache as downloaded, so it then
# downloads only the others, and those go to the folder for the next build.
fetch_set() {
	local address file path sum kept=0 all=0
	apt-get --print-uris -qq -y install "$@" >"$work/set" 2>"$work/apt.log" ||
		fail "Unable to download the packages: $(tail -n 3 "$work/apt.log")"
	cat "$work/set" >>"$work/addresses"
	: >"$work/new"
	if [[ -n $cache ]]; then
		# A list's last package may end with the list, and not with an empty line.
		[[ -e $work/sums ]] || awk 'function end() {if (path != "" && sum != "") print path, sum; path = sum = ""}
			FNR == 1 || /^$/ {end()} /^Filename:/ {path = $2} /^SHA256:/ {sum = $2} END {end()}' \
			"$apt_dir"/lists/*_Packages | LC_ALL=C sort -u >"$work/sums"
		while read -r address file _; do
			address=${address//\'/}
			path=$(printf '%b' "${address//%/\\x}")
			printf '%s %s\n' "pool/${path#*/pool/}" "$file"
		done <"$work/set" | LC_ALL=C sort >"$work/wanted"
		while read -r _ file sum; do
			all=$((all + 1))
			if [[ -n $sum && -s $cache/packages/$file && $(sha256sum <"$cache/packages/$file") == "$sum  -" ]]; then
				cp -- "$cache/packages/$file" "$apt_dir/cache/archives/$file"
				kept=$((kept + 1))
			else
				printf '%s\n' "$file" >>"$work/new"
			fi
		done < <(LC_ALL=C join -a 1 "$work/wanted" "$work/sums")
		printf 'build-debian-iso: %d of these %d packages are in %s\n' "$kept" "$all" "$cache/packages" >&2
	fi
	apt-get --download-only -qq -y -o APT::Status-Fd=3 install "$@" 3>&1 >/dev/null 2>>"$work/apt.log" | apt_progress ||
		fail "Unable to download the packages: $(tail -n 3 "$work/apt.log")"
	while read -r file; do
		cp -- "$apt_dir/cache/archives/$file" "$cache/packages/$file"
	done <"$work/new"
}
# The languages: what the installer adds for the language chosen, for every language it has, so that an install
# in any of them needs no network. Its own list (tasksel-data, which the set below brings) names a task for a
# language, one for that language's desktop and, for some, one for its GNOME: those, and not the tasks for the
# desktops the image does not have, which ask for one of them (Enhances).
language_tasks() {
	local package
	package=$(find "$apt_dir/cache/archives" -maxdepth 1 -name 'tasksel-data_*.deb' | sort | sed -n 1p)
	[[ -n $package ]] || return 1
	dpkg-deb --fsys-tarfile "$package" | tar -xO ./usr/share/tasksel/descs/debian-tasks.desc | LC_ALL=C awk '
		BEGIN { RS = ""; FS = "\n" }
		{
			name = ""; language = 0; enhances = ""
			for (i = 1; i <= NF; i++) {
				if ($i ~ /^Task: /) name = substr($i, 7)
				if ($i ~ /^Section: l10n/) language = 1
				if ($i ~ /^Enhances: /) enhances = substr($i, 11)
			}
			if (language) { languages[name] = 1; asks[name] = enhances }
		}
		END {
			for (name in languages) {
				keep = 1
				count = split(asks[name], other, /, */)
				for (i = 1; i <= count; i++)
					if (other[i] != "" && other[i] != "desktop" && other[i] != "gnome-desktop" && !(other[i] in languages)) keep = 0
				if (keep) print "task-" name
			}
		}' | sort
}
# Left out of them, to keep the image small: the extra weights of the Noto fonts (the
# regular and bold ones stay), GIMP's manual (one language's task recommends it; GIMP is not installed) and
# LibreOffice's help in other languages than English (its Help menu opens the help on the web). A task or a package
# only recommends these: one that came to depend on one would stop the build here.
printf '%s\n' 'Package: libreoffice-help-common libreoffice-help-en-us' 'Pin: release *' 'Pin-Priority: 500' '' \
	'Package: fonts-noto-cjk-extra fonts-noto-extra fonts-noto-ui-extra /^gimp-help-/ /^libreoffice-help-/' \
	'Pin: release *' 'Pin-Priority: -1' >"$apt_dir/preferences/languages.pref"
stage "Downloading the packages of Debian testing for the image, about 1.2 GB"
# maker_package PACKAGE: the latest release of that tool's maker, as a package in $work/added, and its version in
# maker_version; 1 for a tool that has no such release. GitHub says which release is the latest, never a prerelease,
# and gives the SHA-256 of each of its files: the file is downloaded from GitHub and must have that checksum. The
# package has Debian's name for the tool and the program in /usr/bin, with nothing else of the release: no manual
# and no completions. Its version, 0~tare with the maker's own after it, is below any version Debian gives, so once
# Debian testing has the tool again an upgrade installs Debian's package in its place, and nothing of this one is
# left. A release that cannot be taken stops the build: an image without the tool is not written by mistake.
maker_package() {
	local line package project pattern program depends tag version found file address digest folder root
	local arguments=(-fsS --proto '=https' --retry 3 --retry-all-errors -H 'Accept: application/vnd.github+json')
	for line in "${maker_releases[@]}"; do
		read -r package project pattern program depends <<<"$line"
		[[ $package != "$1" ]] || break
		package=
	done
	[[ -n $package ]] || return 1
	folder=$work/makers/$package
	mkdir -p "$folder/files" "$folder/root/DEBIAN" "$folder/root/usr/bin" "$work/added"
	# No redirect is followed here: the token is for GitHub's API alone.
	if [[ -n $token ]]; then
		printf 'Authorization: Bearer %s\n' "$token" |
			curl "${arguments[@]}" -H @- -o "$folder/release.json" "https://api.github.com/repos/$project/releases/latest"
	else
		curl "${arguments[@]}" -o "$folder/release.json" "https://api.github.com/repos/$project/releases/latest"
	fi || fail "Unable to read the latest release of $project, for $package, which Debian testing does not have now."
	tag=$(jq -er '.tag_name' "$folder/release.json" 2>/dev/null) ||
		fail "Unable to read the latest release of $project, for $package, which Debian testing does not have now."
	# The tag is the version, after a v or the project's name: v1.28.1, jq-1.8.2.
	version=${tag#"${tag%%[0-9]*}"}
	[[ $tag =~ ^[A-Za-z-]*[0-9]+(\.[0-9]+)*$ ]] ||
		fail "The latest release of $project has the tag '$tag', which is not a version."
	found=$(jq -r --arg pattern "$pattern" '[.assets[]? | select(.name | test($pattern))] |
		if length == 1 then .[0] | [.name, .browser_download_url, .digest // ""] | @tsv else empty end' \
		"$folder/release.json" 2>/dev/null) || found=
	IFS=$'\t' read -r file address digest <<<"$found" || true
	[[ $file =~ ^[A-Za-z0-9._+-]+$ && $address == "https://github.com/$project/releases/download/"* ]] ||
		fail "The release $version of $project does not have one file for Linux on amd64, which $package is made from."
	[[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] || fail "GitHub gives no SHA-256 for $file of $project."
	curl -fsSL --proto '=https' --retry 3 --retry-all-errors -o "$folder/$file" "$address" ||
		fail "Unable to download $address."
	[[ $(sha256sum <"$folder/$file") == "${digest#sha256:}  -" ]] ||
		fail "$file of $project does not have the SHA-256 that GitHub gives for it."
	# The program: the file itself, or the one program of that name in the archive.
	if [[ $file == *.tar.gz ]]; then
		tar -xzf "$folder/$file" -C "$folder/files" --no-same-owner ||
			fail "Unable to read $file of $project."
		mapfile -t found < <(find "$folder/files" -type f -name "$program" -perm -u+x)
		[[ ${#found[@]} == 1 ]] || fail "$file of $project does not have one program $program."
		install -m 755 "${found[0]}" "$folder/root/usr/bin/$program"
	else
		install -m 755 "$folder/$file" "$folder/root/usr/bin/$program"
	fi
	root=$folder/root
	{
		printf '%s\n' "Package: $package" "Version: 0~tare$version" 'Architecture: amd64' \
			"$(grep -m 1 '^Maintainer: ' "$here/../packages/debian/control")" \
			"Installed-Size: $((($(stat -c %s "$root/usr/bin/$program") + 1023) / 1024))"
		[[ -z $depends ]] || printf 'Depends: %s\n' "$depends"
		printf '%s\n' 'Section: utils' 'Priority: optional' "Homepage: https://github.com/$project" \
			"Description: $program $version, as its maker releases it" \
			" The program alone, in place of Debian's package $package, which Debian testing did not have when" \
			" Tare's installer image was built. Its version is below any that Debian gives: once Debian testing" \
			" has $package again, an upgrade installs Debian's package in its place."
	} >"$root/DEBIAN/control"
	dpkg-deb --root-owner-group --build "$root" "$work/added/${package}_0~tare${version}_amd64.deb" >/dev/null ||
		fail "Unable to make a package of $file of $project."
	maker_version=$version
}
# debian_package PACKAGE: Debian's own package of that tool from another place of Debian's, as a file in $work/added,
# named in debian_file, with its version in debian_version and the place in debian_place; 1 for a tool that is not
# taken so, and where no place has one. A second apt reads the places, one at a time, with settings and lists of
# its own, so that the image's apt never knows a package of theirs but this one: it downloads the package and checks
# it against the place's list, which Debian's archive key signed. A snapshot's signature is older than it says it is
# valid for, which is not checked there. The package must then install on an empty system with testing's packages,
# as the image's apt works it out: unstable's is often built for libraries that testing does not have yet.
debian_package() {
	local package=$1 place folder=$work/elsewhere candidate found
	[[ " ${debian_elsewhere[*]} " == *" $package "* ]] || return 1
	if [[ ! -e $folder/apt.conf ]]; then
		mkdir -p "$folder/sources" "$folder/preferences" "$folder/lists/partial" "$folder/cache/archives/partial" \
			"$work/added"
		: >"$folder/status"
		sed "s#\"$apt_dir/#\"$folder/#" "$apt_dir/apt.conf" >"$folder/apt.conf"
	fi
	for place in unstable "${snapshot_days[@]}"; do
		if [[ $place == unstable ]]; then
			debian_place=unstable
			printf '%s\n' 'Types: deb' 'URIs: http://deb.debian.org/debian' 'Suites: unstable' 'Components: main' \
				"Signed-By: $debian_keyring" >"$folder/sources/debian.sources"
		else
			debian_place="testing as it was $place days ago"
			printf '%s\n' 'Types: deb' \
				"URIs: https://snapshot.debian.org/archive/debian/$(date -u -d "-$place days" +%Y%m%dT000000Z)" \
				'Suites: testing' 'Components: main' 'Check-Valid-Until: no' "Signed-By: $debian_keyring" \
				>"$folder/sources/debian.sources"
		fi
		rm -rf "$folder/get"
		mkdir "$folder/get"
		# A place that does not answer is one that does not have the package: the next is asked.
		APT_CONFIG=$folder/apt.conf apt-get update -qq 2>>"$work/apt.log" || continue
		candidate=$(APT_CONFIG=$folder/apt.conf LC_ALL=C apt-cache policy "$package" 2>/dev/null | sed -n 's/^ *Candidate: //p')
		[[ -n $candidate && $candidate != '(none)' ]] || continue
		(cd "$folder/get" && APT_CONFIG=$folder/apt.conf apt-get download -qq "$package" >/dev/null 2>>"$work/apt.log") || continue
		mapfile -t found < <(find "$folder/get" -maxdepth 1 -name "${package}_*.deb")
		[[ ${#found[@]} == 1 ]] || continue
		apt-get -s -qq -y install "${found[0]}" >/dev/null 2>>"$work/apt.log" || continue
		# In the pool a package's file has no epoch in its name, which apt writes in the name it downloads to.
		debian_file=${found[0]##*/}
		debian_file=$work/added/${debian_file/_*%3a/_}
		mv -- "${found[0]}" "$debian_file"
		debian_version=$candidate
		return 0
	done
	return 1
}
# Of the packages the setup can do without, the ones that Debian testing has now: apt knows no version to install
# of the others, and an install that names one of them stops there. Of those others, the ones with a maker's release
# or with a package of Debian's elsewhere are files for the pool, which the index below lists as it does the rest.
# Debian's are named to apt by their files, so that what they depend on comes with the system's set. The others are
# left out, but for the ones the image is not built without.
optional=() missing=() maker_version='' debian_file='' debian_version='' debian_place=''
for package in "${optional_packages[@]}"; do
	candidate=$(LC_ALL=C apt-cache policy "$package" 2>/dev/null | sed -n 's/^ *Candidate: //p')
	if [[ -n $candidate && $candidate != '(none)' ]]; then
		optional+=("$package")
	elif maker_package "$package"; then
		missing+=("$package now: the image has its maker's release, $maker_version, in its place.")
	elif debian_package "$package"; then
		optional+=("$debian_file")
		missing+=("$package now: the image has Debian's $debian_version in its place, from $debian_place.")
	elif [[ " ${never_left_out[*]} " == *" $package "* ]]; then
		days=$(printf '%s, ' "${snapshot_days[@]::${#snapshot_days[@]}-1}")
		fail "Debian testing does not have $package now, and neither unstable nor testing as it was ${days%, } or ${snapshot_days[-1]} days ago has one that installs on it. The image is not built without it."
	else
		missing+=("$package now: the image is built without it.")
	fi
done
# Said here, and again at the end of the build, where it is not lost among the downloads.
say_missing() {
	((${#missing[@]})) || return 0
	printf 'build-debian-iso: Debian testing does not have %s\n' "${missing[@]}" >&2
}
say_missing
# shellcheck disable=SC2206 # one word per package
system_packages=('?priority(required)' '?priority(important)' '?priority(standard)' task-desktop task-gnome-desktop
	task-english $gnome "${boot_packages[@]}" "${installer_packages[@]}" "${setup_packages[@]}" "${needed_packages[@]}"
	"${optional[@]}")
if [[ " ${optional[*]} " == *' gnome-boxes '* ]]; then
	for package in "${boxes_without[@]}"; do
		[[ -z $(LC_ALL=C apt-cache policy "$package" 2>/dev/null) ]] || system_packages+=("$package-")
	done
fi
fetch_set "${system_packages[@]}"
# The languages go in with the system's own set and not apart, so that apt gives them what that set already has
# in place of another package that would do; the set above stays whole, whatever the two together leave out.
# Firefox's language packs are Mozilla's, one for each language of the Firefox on the image: its repository still
# lists packs of older versions, for languages it no longer has.
languages=$(language_tasks) && [[ -n $languages ]] ||
	fail "Unable to read the installer's languages from tasksel-data, among the packages downloaded."
firefox_version=$(LC_ALL=C apt-cache policy firefox 2>/dev/null | sed -n 's/^ *Candidate: //p')
[[ -n $firefox_version && $firefox_version != '(none)' ]] || fail "Mozilla's package lists have no Firefox."
# The version as a pattern that reads each of its signs as itself.
# shellcheck disable=SC2001 # a sign at a time, which the shell's own replacing cannot name
firefox_version=$(sed 's/[^A-Za-z0-9]/[&]/g' <<<"$firefox_version")
stage "Downloading the packages of every language, about 0.5 GB"
# shellcheck disable=SC2086 # one word per task
fetch_set "${system_packages[@]}" $languages "?and(?name(^firefox-l10n-),?version(^$firefox_version\$))"
fetch_set "${bios_packages[@]}"
# The firmware. The installer finds what a computer needs among the packages of its own disc, by the devices' names
# and by what the kernel asked for, and those packages are Debian stable's, as old as the installer. An install takes
# testing's of the same names from the pool (debian-hooks.sh), with more devices' files in them, and only those of the
# computer: the system image has none. The names are the ones in the installer's list of its firmware, which has a line
# for each file: the file, its package's file and the component. One that testing does not have is left to the
# installer's own file, and so are all of them where the installer has no such list.
firmware=()
xorriso -osirrox on -indev "$netinst" -extract /firmware/Contents-firmware "$work/Contents-firmware" 2>"$work/xorriso.log" || true
if [[ -s $work/Contents-firmware ]]; then
	while read -r package; do
		candidate=$(LC_ALL=C apt-cache policy "$package" 2>/dev/null | sed -n 's/^ *Candidate: //p')
		if [[ -n $candidate && $candidate != '(none)' ]]; then
			firmware+=("$package")
		else
			printf "build-debian-iso: Debian testing has no %s: an install takes the installer's own file of it\n" "$package" >&2
		fi
	done < <(awk '{sub(/_.*/, "", $2); print $2}' "$work/Contents-firmware" | LC_ALL=C sort -u)
else
	printf 'build-debian-iso: %s has no list of its firmware (/firmware/Contents-firmware): the pool gets none\n' "$netinst" >&2
fi
if ((${#firmware[@]})); then
	stage 'Downloading the firmware that the installer knows, about 0.3 GB'
	fetch_set "${firmware[@]}"
fi
# gnome and gnome-core alone, without what they ask for: debian-late.sh reads its list of GNOME's packages from
# them, and the install pins the two out. Without them in the index, the GNOME task installs no GNOME. The pin
# that kept them out of the sets above goes first.
rm -f "$apt_dir/preferences/installer.pref"
if ! (cd "$apt_dir/cache/archives" && apt-get download --print-uris -qq gnome gnome-core >>"$work/addresses" &&
	apt-get download -qq gnome gnome-core >/dev/null) 2>"$work/apt.log"; then
	fail "Unable to download gnome and gnome-core: $(tail -n 3 "$work/apt.log")"
fi
stage 'Indexing the packages'
# The folder kept between builds has this build's packages and no others: an older version of one is of no use
# to the next build. Both lists in the order of the bytes: not every sort and comm agree on a language's order, and
# a name that comm reads as out of place would be taken for one the build has no use for.
if [[ -n $cache ]]; then
	awk '{print $2}' "$work/addresses" | LC_ALL=C sort -u >"$work/used"
	while read -r file; do
		rm -f -- "$cache/packages/$file"
	done < <(find "$cache/packages" -maxdepth 1 -name '*.deb' -printf '%f\n' | LC_ALL=C sort | LC_ALL=C comm -23 - "$work/used")
fi
# Debian's packages go to the pool at the path they have on the mirror, the others to /tare/apt under
# the name apt gives them in its cache.
disc=$work/disc
mkdir -p "$disc/pool" "$disc/tare/apt/lists" "$disc/tare/apt/archives"
sort -u "$work/addresses" | while read -r address file _; do
	address=${address//\'/}
	case $address in
	http://deb.debian.org/debian/pool/*)
		path=${address#http://deb.debian.org/debian/}
		path=$(printf '%b' "${path//%/\\x}")
		mkdir -p "$disc/${path%/*}"
		mv -- "$apt_dir/cache/archives/$file" "$disc/$path"
		;;
	*) mv -- "$apt_dir/cache/archives/$file" "$disc/tare/apt/archives/" ;;
	esac
done
cp "$apt_dir"/lists/packages.mozilla.org_* "$apt_dir"/lists/cli.github.com_* "$disc/tare/apt/lists/"
# The makers' releases and Debian's packages from elsewhere, where Debian's mirror has the packages of those names.
for file in "$work"/added/*.deb; do
	[[ -e $file ]] || continue
	package=${file##*/}
	package=${package%%_*}
	mkdir -p "$disc/pool/main/${package:0:1}/$package"
	mv -- "$file" "$disc/pool/main/${package:0:1}/$package/"
done
# The index: the pool's packages under the image's own label; the installer's own components (udebs), whose index
# the stable release's folder had, beside them.
stable=$(sed -n 's#^[0-9a-f]\{32\}  \./dists/\([a-z]*\)/Release$#\1#p' "$work/iso/md5sum.txt")
[[ $stable =~ ^[a-z]+$ ]] || fail "$netinst_name does not have one release's folder in /dists."
index=$disc/dists/$codename/main
mkdir -p "$index/binary-amd64"
xorriso -osirrox on -indev "$netinst" -extract "/dists/$stable/main/debian-installer" "$index/debian-installer" \
	2>"$work/xorriso.log" || fail "Unable to read the installer's components from $netinst: $(tail -n 3 "$work/xorriso.log")"
chmod -R u+w "$index"
# Each package's priority and section are Debian's, from its own lists: those in a package's file are often not
# the archive's (whiptail's says optional, the archive's important), and the base system and the standard task
# are chosen by priority.
awk '/^Package:/ {name = $2} /^Priority:/ {priority = $2} /^Section:/ {section = $2}
	/^$/ {if (name && priority && section) print name, priority, section; name = priority = section = ""}' \
	"$apt_dir"/lists/deb.debian.org_debian_dists_testing_*_binary-amd64_Packages >"$work/override" 2>/dev/null || true
[[ -s $work/override ]] || fail "Debian's package lists for testing do not give the packages' priorities."
(cd "$disc" && apt-ftparchive -q packages pool "$work/override") >"$index/binary-amd64/Packages" 2>"$work/apt.log" ||
	fail "Unable to index the packages: $(tail -n 3 "$work/apt.log")"
gzip -9nk "$index/binary-amd64/Packages"
# live-installer, the component of Debian's installer that copies a system to the disk from one file, which the netinst
# does not have. It is the stable release's, as the installer is: an apt of its own reads that release's components, so
# that the image's apt never knows them, and checks it against the list that Debian's archive key signed. It goes to the
# pool only now: the index above is of the new system's packages, and apt-ftparchive would list a component among them.
add_live_installer() {
	local folder=$work/installer-apt components=$index/debian-installer/binary-amd64 found path stanza
	mkdir -p "$folder/sources" "$folder/preferences" "$folder/lists/partial" "$folder/cache/archives/partial" "$folder/get"
	: >"$folder/status"
	sed "s#\"$apt_dir/#\"$folder/#" "$apt_dir/apt.conf" >"$folder/apt.conf"
	printf '%s\n' 'Types: deb' 'URIs: http://deb.debian.org/debian' "Suites: $stable" \
		'Components: main/debian-installer' "Signed-By: $debian_keyring" >"$folder/sources/debian.sources"
	if ! (cd "$folder/get" && export APT_CONFIG=$folder/apt.conf && apt-get update -qq &&
		apt-get download -qq live-installer >/dev/null) 2>"$work/apt.log"; then
		fail "Unable to download live-installer, of Debian $stable's installer: $(tail -n 3 "$work/apt.log")"
	fi
	mapfile -t found < <(find "$folder/get" -maxdepth 1 -name 'live-installer_*.udeb')
	[[ ${#found[@]} == 1 ]] || fail "Debian $stable's installer does not have one live-installer."
	path=pool/main/l/live-installer/${found[0]##*/}
	stanza=$(APT_CONFIG=$folder/apt.conf apt-cache show live-installer 2>>"$work/apt.log" | sed "s#^Filename: .*#Filename: $path#") &&
		[[ $stanza == *"Filename: $path"* ]] ||
		fail "Debian $stable's package lists do not describe live-installer: $(tail -n 3 "$work/apt.log")"
	mkdir -p "$disc/${path%/*}"
	mv -- "${found[0]}" "$disc/$path"
	# The installer's index, with this one after what it lists, an empty line after each.
	gzip -dc "$components/Packages.gz" >"$work/components" || fail "Unable to read the installer's index of its components."
	printf '%s\n\n' "$(<"$work/components")" "$stanza" >"$components/Packages"
	gzip -9nc "$components/Packages" >"$components/Packages.gz"
}
if [[ -n $system_image ]]; then
	stage "Adding live-installer to the installer's components"
	add_live_installer
fi
# The Release file, with the checksums of the indexes, and /tare/pool, both from the indexes as they are.
describe_pool() {
	# apt-ftparchive would give an old Release file's checksum in the new one.
	rm -f -- "$disc/dists/$codename/Release"
	(cd "$disc" && apt-ftparchive -q -o APT::FTPArchive::Release::Origin=Debian \
		-o APT::FTPArchive::Release::Label=tare-disc -o APT::FTPArchive::Release::Suite=testing \
		-o APT::FTPArchive::Release::Codename="$codename" -o APT::FTPArchive::Release::Architectures=amd64 \
		-o APT::FTPArchive::Release::Components=main release "dists/$codename") >"$work/Release" ||
		fail "Unable to write the index's Release file."
	mv "$work/Release" "$disc/dists/$codename/Release"
	# debian-hooks.sh knows the image by this list of its packages, one "name version" a line.
	awk '/^Package:/ {name = $2} /^Version:/ {print name, $2}' "$index/binary-amd64/Packages" >"$disc/tare/pool"
}
describe_pool
# Tare's dock and top bar each list the GNOME Shells they are for, and GNOME switches off one that does not list its
# own: the image is not built with a GNOME Shell that either does not know.
shell_version=$(awk '$1 == "gnome-shell" {print $2}' "$disc/tare/pool")
[[ ${shell_version#*:} =~ ^([0-9]+) ]] || fail "The package pool has no GNOME Shell."
shell_version=${BASH_REMATCH[1]}
for extension in "${extensions[@]}"; do
	package=gnome-shell-extension-${extension%@*}
	listed=$(dpkg-deb --fsys-tarfile "$disc/tare/packages/$package.deb" |
		tar -xO "./usr/share/gnome-shell/extensions/$extension/metadata.json" | jq -r '."shell-version"[]') ||
		fail "$package.deb has no metadata.json for $extension."
	grep -Fqx "$shell_version" <<<"$listed" ||
		fail "$extension is not for GNOME Shell $shell_version, which Debian testing has: it lists $(xargs <<<"$listed"). The image is not built without it."
done
# Tiling Assistant, Coverflow Alt-Tab and True USB Write Progress are other projects', and GNOME updates them in each account: the image is built
# all the same, and GNOME leaves one off until its project has a version for that GNOME Shell.
for extension in tiling-assistant@leleat-on-github CoverflowAltTab@palatis.blogspot.com \
	true-usb-progress@ktauchathuranga.github.io; do
	listed=$(dpkg-deb --fsys-tarfile "$disc/tare/packages/tare-desktop-settings.deb" |
		tar -xO "./etc/skel/.local/share/gnome-shell/extensions/$extension/metadata.json" | jq -r '."shell-version"[]') ||
		fail "tare-desktop-settings.deb has no metadata.json for $extension."
	grep -Fqx "$shell_version" <<<"$listed" ||
		printf 'build-debian-iso: %s is not for GNOME Shell %s, which Debian testing has: it lists %s. It stays off until GNOME finds an update of it.\n' \
			"$extension" "$shell_version" "$(xargs <<<"$listed")" >&2
done

# md5sum.txt gets the new sums of the files it lists, those of the pool, its index and the downloads, and loses
# the stable release's packages and folder; then the image is written with Debian's own boot setup (BIOS, UEFI
# and the hybrid USB layout) replayed from the netinst. /.disk/base_installable, the image's word that the base
# system can come from it, stays: the base system now on it is testing's.
map=()
for file in "${changed[@]}"; do
	sum=$(md5sum <"$work/iso$file")
	sed -i "s#^[0-9a-f]\{32\}  \.${file//./\\.}\$#${sum%  -}  .$file#" "$work/iso/md5sum.txt"
	map+=(-map "$work/iso$file" "$file")
done
grep -q '  \./\.disk/base_installable$' "$work/iso/md5sum.txt" ||
	fail "$netinst_name no longer has /.disk/base_installable, which tells its installer where the base system is."
mapfile -t stale < <(sed -n -E 's#^[0-9a-f]{32}  \.(/pool/(main|contrib)/.*\.deb)$#\1#p' "$work/iso/md5sum.txt")
sed -i -E "\\#  \\./pool/(main|contrib)/.*\\.deb\$#d; \\#  \\./dists/$stable/#d" "$work/iso/md5sum.txt"
mv "$work/downloads" "$disc/tare/downloads"
# What the system image has goes from the pool: an install copies it and never asks apt for it. A package goes where the
# index gives it the name and the version that the system image has; gnome and gnome-core stay all the same. The index
# loses their entries and is not made anew, which would read the whole pool again and list live-installer with it.
trim_pool() {
	local file package absent=()
	awk -v gone="$work/gone" '
		!pool { installed[$1 " " $2] = 1; next }
		{
			name = version = file = ""
			count = split($0, lines, "\n")
			for (i = 1; i <= count; i++) {
				if (lines[i] ~ /^Package: /) name = substr(lines[i], 10)
				if (lines[i] ~ /^Version: /) version = substr(lines[i], 10)
				if (lines[i] ~ /^Filename: /) file = substr(lines[i], 11)
			}
			if (name != "gnome" && name != "gnome-core" && ((name " " version) in installed)) print file >gone
			else printf "%s\n\n", $0
		}' "$disc/tare/system.packages" RS= pool=1 "$index/binary-amd64/Packages" >"$work/Packages" ||
		fail "Unable to leave out of the pool what the system image has."
	[[ -s $work/gone ]] || fail "The system image has none of the pool's packages, which it is made from."
	while read -r file; do
		rm -- "$disc/$file"
	done <"$work/gone"
	find "$disc/pool" -type d -empty -delete
	mv "$work/Packages" "$index/binary-amd64/Packages"
	gzip -9nc "$index/binary-amd64/Packages" >"$index/binary-amd64/Packages.gz"
	describe_pool
	for package in "${always_in_pool[@]}" "${firmware[@]}"; do
		grep -q "^$package " "$disc/tare/pool" || absent+=("$package")
	done
	((${#absent[@]} == 0)) || {
		package=$(printf '%s, ' "${absent[@]}")
		fail "The pool does not have ${package%, }, which an install takes from there: the system image has it and should not, or the build never put it in the pool."
	}
}
# The system as one file, last of what goes on the disc: it is installed from the disc's folder as an install without a
# network does it, from the pool by its index and Release file, with Tare's packages and the downloads above. apt's
# settings of this build are not for it. The script says itself what is wrong.
if [[ -n $system_image ]]; then
	stage 'Building the system image from the packages'
	mkdir "$disc/live"
	env -u APT_CONFIG "$here/build-system-image.sh" "$disc" "$codename" "$disc/live/filesystem.squashfs" >&2 || exit 1
	mv "$disc/live/filesystem.squashfs.packages" "$disc/tare/system.packages"
	map+=(-map "$disc/live" /live)
	stage 'Leaving out of the pool what the system image has'
	trim_pool
fi
(cd "$disc" && find . -type f -exec md5sum {} +) >>"$work/iso/md5sum.txt"
map+=(-map "$disc/pool" /pool -map "$disc/dists/$codename" "/dists/$codename" -map "$disc/tare" /tare
	-map "$work/iso/md5sum.txt" /md5sum.txt)
stage "Writing $output"
rm -f -- "$output"
xorriso -indev "$netinst" -outdev "$output" -rm_r "/dists/$stable" /dists/stable -- -rm "${stale[@]}" -- "${map[@]}" \
	-boot_image any replay 2>"$work/xorriso.log" ||
	fail "Unable to write $output: $(tail -n 3 "$work/xorriso.log")"
size=$(stat -c %s "$output")
printf 'build-debian-iso: %s, from %s, with %s packages of Debian testing (%s)\n' "$output" "$(<"$work/info")" \
	"$(wc -l <"$disc/tare/pool")" "$codename"

# What takes the image's room, for choosing what to leave out: its parts, and its largest packages, each with up
# to three of the image's packages that depend on it or recommend it (the image's own index says which). A
# package with none is one the install asks for by name, or by its priority. Sizes are in MiB,
# and written the one way whatever the language of the machine that builds.
folder_size() {
	du -sb -- "$1" | cut -f1
}
sizes() {
	# sed and not head for the first 30: head stops reading, which ends sort, and with it the build.
	local pool_size makers_size downloads_size system_size=0 system=() largest
	pool_size=$(folder_size "$disc/pool")
	makers_size=$(folder_size "$disc/tare/apt")
	downloads_size=$(folder_size "$disc/tare/downloads")
	if [[ -n $system_image ]]; then
		system_size=$(folder_size "$disc/live/filesystem.squashfs")
		system=("$system_size" 'The system, as one file')
	fi
	printf '%s %s\n' "$size" "The image" \
		"$pool_size" "Debian testing's packages" "$makers_size" "Mozilla's and GitHub's packages, with their lists" \
		"$downloads_size" "The setup's downloads" "${system[@]}" \
		"$((size - pool_size - makers_size - downloads_size - system_size))" "Debian's installer, its components and the firmware" |
		LC_ALL=C awk '{size = $1; sub(/^-?[0-9]+ /, ""); printf "%8.1f MiB  %s\n", size / 1048576, $0}'
	largest=$(find "$disc/pool" "$disc/tare/apt/archives" -name '*.deb' -printf '%s %f\n' | sort -rn | sed -n '1,30p')
	printf '\nThe %s largest packages, and the packages on the image that ask for each:\n' "$(wc -l <<<"$largest")"
	LC_ALL=C awk '
		FNR == NR { sub(/_.*/, "", $2); wanted[$2] = 1; order[++count] = $2; bytes[$2] = $1; next }
		/^Package:/ { package = $2 }
		/^(Pre-Depends|Depends|Recommends):/ {
			sub(/^[^:]*: /, "")
			gsub(/\([^)]*\)|\[[^]]*\]|:any/, "")
			parts = split($0, asked, /[,|]/)
			for (i = 1; i <= parts; i++) {
				name = asked[i]
				gsub(/ /, "", name)
				if (!wanted[name] || seen[name, package]++) continue
				if (++askers[name] <= 3) by[name] = by[name] (by[name] ? ", " : "") package
			}
		}
		END {
			for (i = 1; i <= count; i++) {
				name = order[i]
				more = askers[name] > 3 ? " and " askers[name] - 3 " more" : ""
				printf "%8.1f MiB  %s%s\n", bytes[name] / 1048576, name, by[name] ? "  (" by[name] more ")" : ""
			}
		}' - "$index/binary-amd64/Packages" <<<"$largest"
}
sizes | tee "${output%.iso}.sizes.txt"
say_missing
