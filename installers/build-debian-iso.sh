#!/usr/bin/env bash
# Linux Toolbox: build the installer image for Debian testing with the toolbox's answers inside it. It is
# Debian's weekly netinst image with debian-preseed.cfg as the installer's own answers (preseed.cfg in both of
# its initrds, read before the network starts), debian-hooks.sh, debian-late.sh and install.sh beside it in
# /linux-toolbox, and boot menus that name the toolbox. The graphical installer gets GNOME's font (Adwaita Sans,
# AdwaitaSans-Regular.ttf beside this script, under the licence in AdwaitaSans-LICENSE) and dark colours.
# Debian's signed boot loader and kernel stay as they are, so Secure Boot still starts it.
#
# Usage: installers/build-debian-iso.sh INSTALL_SH OUTPUT_ISO
#   INSTALL_SH  the release's install.sh, from bash bundle
#   OUTPUT_ISO  the image to write
# LINUX_TOOLBOX_NETINST=FILE takes that netinst image in place of downloading it; it must still match Debian's
# signed checksums. Needs curl, gpg, gpgv, xorriso, cpio, gzip, md5sum and sha256sum.
set -euo pipefail

readonly netinst_url=https://cdimage.debian.org/cdimage/weekly-builds/amd64/iso-cd
readonly netinst_name=debian-testing-amd64-netinst.iso
# The Debian Testing CDs Automatic Signing Key, as https://www.debian.org/CD/verify lists it; the key itself is
# debian-testing-cd-key.asc, beside this script.
readonly cd_key_fingerprint=F41D30342F3546695F65C66942468F4009EA8AC3
readonly title='Install Linux Toolbox'

fail() {
	printf 'build-debian-iso: %s\n' "$1" >&2
	exit 1
}

(($# == 2)) || fail "usage: $0 INSTALL_SH OUTPUT_ISO"
install_sh=$1 output=$2
[[ -s $install_sh ]] || fail "$install_sh is missing or empty."
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
for command in curl gpg gpgv xorriso cpio gzip md5sum sha256sum; do
	command -v "$command" >/dev/null || fail "$command is required."
done
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

download() {
	curl -fsSL --proto '=https' --retry 3 -o "$2" "$netinst_url/$1" || fail "Unable to download $netinst_url/$1."
}

# Debian's checksums, with a good signature by its testing images' key: VALIDSIG ends with the fingerprint of
# the signing key's primary key.
download SHA256SUMS "$work/SHA256SUMS"
download SHA256SUMS.sign "$work/SHA256SUMS.sign"
gpg --batch --quiet --dearmor <"$here/debian-testing-cd-key.asc" >"$work/key.gpg"
status=$(gpgv --status-fd 1 --keyring "$work/key.gpg" "$work/SHA256SUMS.sign" "$work/SHA256SUMS" 2>/dev/null) ||
	fail "Debian's checksums do not have a good signature by its testing images' key."
[[ $(awk '$2 == "VALIDSIG" {print $NF}' <<<"$status") == "$cd_key_fingerprint" ]] ||
	fail "Debian's checksums are not signed by the key $cd_key_fingerprint."
sum=$(awk -v name="$netinst_name" '$2 == name {print $1}' "$work/SHA256SUMS")
[[ $sum =~ ^[0-9a-f]{64}$ ]] || fail "Debian's checksums do not list $netinst_name."
netinst=${LINUX_TOOLBOX_NETINST:-$work/$netinst_name}
[[ -n ${LINUX_TOOLBOX_NETINST:-} ]] || download "$netinst_name" "$netinst"
[[ $(sha256sum <"$netinst") == "$sum  -" ]] ||
	fail "$netinst does not match Debian's signed checksum: Debian publishes a new image each week."

# The files that change, taken out of the image. md5sum.txt lists the image's files for its integrity check.
changed=(/install.amd/initrd.gz /install.amd/gtk/initrd.gz /boot/grub/grub.cfg /boot/grub/theme/1 /boot/grub/theme/dark-1
	/isolinux/gtk.cfg /isolinux/txt.cfg /isolinux/menu.cfg)
extract=()
for file in "${changed[@]}" /md5sum.txt; do
	mkdir -p "$work/iso${file%/*}"
	extract+=(-extract "$file" "$work/iso$file")
done
xorriso -osirrox on -indev "$netinst" "${extract[@]}" -extract /.disk/info "$work/info" 2>"$work/xorriso.log" ||
	fail "Unable to read $netinst: $(tail -n 3 "$work/xorriso.log")"
chmod -R u+w "$work/iso"

# The answers and the three scripts, added to each initrd as a cpio archive of their own, owned by root.
mkdir -p "$work/payload/linux-toolbox"
cp "$here/debian-preseed.cfg" "$work/payload/preseed.cfg"
cp "$here/debian-hooks.sh" "$here/debian-late.sh" "$work/payload/linux-toolbox/"
cp "$install_sh" "$work/payload/linux-toolbox/install.sh"
files=(preseed.cfg linux-toolbox linux-toolbox/debian-hooks.sh linux-toolbox/debian-late.sh linux-toolbox/install.sh)
# For the graphical installer alone, the look: Adwaita Sans with the rule that puts it in front of the installer's
# DejaVu Sans, and the dark colours after the lines of the installer's own gtkrc, which name its theme and font.
look=(etc/fonts/conf.d/30-linux-toolbox.conf usr/share/fonts/truetype/adwaita
	usr/share/fonts/truetype/adwaita/AdwaitaSans-Regular.ttf etc/gtk-2.0/gtkrc)
mkdir -p "$work/payload/etc/fonts/conf.d" "$work/payload/etc/gtk-2.0" "$work/payload/usr/share/fonts/truetype/adwaita"
cp "$here/debian-installer-fonts.conf" "$work/payload/etc/fonts/conf.d/30-linux-toolbox.conf"
cp "$here/AdwaitaSans-Regular.ttf" "$work/payload/usr/share/fonts/truetype/adwaita/"
for initrd in /install.amd/initrd.gz /install.amd/gtk/initrd.gz; do
	gzip -dc "$work/iso$initrd" >"$work/initrd"
	added=("${files[@]}")
	if [[ $initrd == */gtk/* ]]; then
		gtkrc=$(cpio --quiet -i --to-stdout etc/gtk-2.0/gtkrc <"$work/initrd")
		[[ $gtkrc == *gtk-theme-name* && $gtkrc == *gtk-font-name* ]] ||
			fail "$initrd no longer has /etc/gtk-2.0/gtkrc with its theme and font."
		printf '%s\n' "$gtkrc" "$(<"$here/debian-installer-gtkrc")" >"$work/payload/etc/gtk-2.0/gtkrc"
		added+=("${look[@]}")
	fi
	(cd "$work/payload" && printf '%s\n' "${added[@]}" | cpio --quiet -o -H newc -R 0:0 -A -F "$work/initrd")
	gzip -9nc "$work/initrd" >"$work/iso$initrd"
done

# The boot menus name the toolbox. Each text must be there as it is in Debian's image, or the build stops.
replace() {
	local file=$work/iso$1 text
	text=$(<"$file")
	[[ $text == *"$2"* ]] || fail "$1 no longer has: $2"
	printf '%s\n' "${text//"$2"/"$3"}" >"$file"
}
replace /boot/grub/grub.cfg "menuentry --hotkey=g 'Graphical install'" "menuentry --hotkey=g '$title'"
replace /boot/grub/grub.cfg "menuentry --hotkey=i 'Install'" "menuentry --hotkey=i 'Install Linux Toolbox in text mode'"
replace /boot/grub/theme/1 'title-text: "Debian GNU/Linux testing"' 'title-text: "Linux Toolbox, based on Debian testing"'
replace /boot/grub/theme/dark-1 'title-text: "Debian GNU/Linux testing"' 'title-text: "Linux Toolbox, based on Debian testing"'
replace /isolinux/gtk.cfg 'menu label ^Graphical install' "menu label ^$title"
replace /isolinux/txt.cfg 'menu label ^Install' 'menu label Install Linux Toolbox in ^text mode'
replace /isolinux/menu.cfg 'menu title _Debian GNU/Linux installer menu (BIOS mode)' 'menu title Linux Toolbox installer, based on Debian'

# md5sum.txt gets the new sums of the files it lists; then the image is written with Debian's own boot setup
# (BIOS, UEFI and the hybrid USB layout) replayed from the netinst.
map=()
for file in "${changed[@]}"; do
	sum=$(md5sum <"$work/iso$file")
	sed -i "s#^[0-9a-f]\{32\}  \.${file//./\\.}\$#${sum%  -}  .$file#" "$work/iso/md5sum.txt"
	map+=(-map "$work/iso$file" "$file")
done
map+=(-map "$work/iso/md5sum.txt" /md5sum.txt)
rm -f -- "$output"
xorriso -indev "$netinst" -outdev "$output" "${map[@]}" -boot_image any replay 2>"$work/xorriso.log" ||
	fail "Unable to write $output: $(tail -n 3 "$work/xorriso.log")"
printf 'build-debian-iso: %s, from %s\n' "$output" "$(<"$work/info")"
