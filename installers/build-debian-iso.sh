#!/usr/bin/env bash
# Linux Toolbox: build the installer image for Debian testing with the toolbox's answers inside it. It is the
# netinst image of Debian's stable release, whose installer is released as one tested piece, with
# debian-preseed.cfg as the installer's own answers (preseed.cfg in both of its initrds, read before the network
# starts), debian-hooks.sh, debian-late.sh and install.sh beside it in /linux-toolbox, and boot menus that name
# the toolbox. The image no longer says that it can install the base system itself, so the installer takes all of
# the new system from the mirror, in the suite the answers name: testing. The graphical installer gets GNOME's
# font (Adwaita Sans, AdwaitaSans-Regular.ttf beside this script, under the licence in AdwaitaSans-LICENSE),
# dark colours and Tare's banner; the boot menus get Tare's background and its brass for the chosen entry (the
# tare-*.png files beside this script, drawn from tare-logo.svg). Debian's signed boot loader and kernel stay as
# they are, so Secure Boot still starts it.
# The toolbox's own small downloads (shell tools, prompt, GNOME's extensions) are on the image as well, in
# /linux-toolbox/downloads, for the install to take in place of the network.
#
# Usage: installers/build-debian-iso.sh INSTALL_SH OUTPUT_ISO
#   INSTALL_SH  the release's install.sh, from bash bundle
#   OUTPUT_ISO  the image to write
# LINUX_TOOLBOX_NETINST=FILE takes that netinst image in place of downloading it; it must still match Debian's
# signed checksums. Needs curl, gpg, gpgv, xorriso, cpio, gzip, jq, md5sum and sha256sum.
set -euo pipefail

readonly netinst_url=https://cdimage.debian.org/debian-cd/current/amd64/iso-cd
# The Debian CD signing key, which signs the stable release's images, as https://www.debian.org/CD/verify lists
# it; the key itself is debian-cd-key.asc, beside this script.
readonly cd_key_fingerprint=DF9B9C49EAA9298432589D76DA87E80D6294BE9B
readonly title='Install Tare'
# What the image carries of the toolbox's own downloads. The shell tools, as install-shell-tools.sh asks GitHub
# for them: the maker's repository, and the pattern of the one file of its latest release, for amd64.
readonly release_tools=('koalaman/shellcheck \.linux\.x86_64\.tar\.gz$'
	'BurntSushi/ripgrep -x86_64-unknown-linux-musl\.tar\.gz$' 'mvdan/sh _linux_amd64$'
	'rhysd/actionlint _linux_amd64\.tar\.gz$')
# GNOME's extensions, as install-desktop.sh installs them: its gnome_extensions and more_extensions.
readonly extensions=(dhruva@narkagni appindicatorsupport@rgcjonas.gmail.com Bluetooth-Battery-Meter@maniacx.github.com
	hidetopbar@mathieu.bidon.ca no-overview@fthx Vitals@CoreCoding.com)

fail() {
	printf 'build-debian-iso: %s\n' "$1" >&2
	exit 1
}

(($# == 2)) || fail "usage: $0 INSTALL_SH OUTPUT_ISO"
install_sh=$1 output=$2
[[ -s $install_sh ]] || fail "$install_sh is missing or empty."
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
for command in curl gpg gpgv xorriso cpio gzip jq md5sum sha256sum; do
	command -v "$command" >/dev/null || fail "$command is required."
done
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

download() {
	curl -fsSL --proto '=https' --retry 3 -o "$2" "$netinst_url/$1" || fail "Unable to download $netinst_url/$1."
}

# Debian's checksums, with a good signature by its stable images' key: VALIDSIG ends with the fingerprint of
# the signing key's primary key.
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
netinst=${LINUX_TOOLBOX_NETINST:-$work/$netinst_name}
[[ -n ${LINUX_TOOLBOX_NETINST:-} ]] || download "$netinst_name" "$netinst"
[[ $(sha256sum <"$netinst") == "$sum  -" ]] ||
	fail "$netinst does not match Debian's signed checksum of $netinst_name, its current stable image."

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

# The answers and the three scripts, added to each initrd as a cpio archive of their own, owned by root.
mkdir -p "$work/payload/linux-toolbox"
cp "$here/debian-preseed.cfg" "$work/payload/preseed.cfg"
cp "$here/debian-hooks.sh" "$here/debian-late.sh" "$work/payload/linux-toolbox/"
cp "$install_sh" "$work/payload/linux-toolbox/install.sh"
files=(preseed.cfg linux-toolbox linux-toolbox/debian-hooks.sh linux-toolbox/debian-late.sh linux-toolbox/install.sh)
# For the graphical installer alone, the look: Adwaita Sans with the rule that puts it in front of the installer's
# DejaVu Sans, and the dark colours after the lines of the installer's own gtkrc, which name its theme and font.
# Tare's banner takes the place of Debian's two, the usual one and the one of its high-contrast theme.
look=(etc/fonts/conf.d/30-linux-toolbox.conf usr/share/fonts/truetype/adwaita
	usr/share/fonts/truetype/adwaita/AdwaitaSans-Regular.ttf etc/gtk-2.0/gtkrc
	usr/share/graphics/logo_debian.png usr/share/graphics/logo_debian_dark.png)
mkdir -p "$work/payload/etc/fonts/conf.d" "$work/payload/etc/gtk-2.0" "$work/payload/usr/share/fonts/truetype/adwaita"
cp "$here/debian-installer-fonts.conf" "$work/payload/etc/fonts/conf.d/30-linux-toolbox.conf"
cp "$here/AdwaitaSans-Regular.ttf" "$work/payload/usr/share/fonts/truetype/adwaita/"
mkdir -p "$work/payload/usr/share/graphics"
cp "$here/tare-banner.png" "$work/payload/usr/share/graphics/logo_debian.png"
cp "$here/tare-banner.png" "$work/payload/usr/share/graphics/logo_debian_dark.png"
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
		grep -Fqx usr/share/graphics/logo_debian.png < <(cpio --quiet -t <"$work/initrd") ||
			fail "$initrd no longer has its banner, /usr/share/graphics/logo_debian.png."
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
replace /boot/grub/grub.cfg "menuentry --hotkey=i 'Install'" "menuentry --hotkey=i 'Install Tare in text mode'"
retitle /boot/grub/theme/1 'title-text: "Debian GNU/Linux [^"]*"' 'title-text: "Tare, based on Debian testing"'
retitle /boot/grub/theme/dark-1 'title-text: "Debian GNU/Linux [^"]*"' 'title-text: "Tare, based on Debian testing"'
replace /isolinux/gtk.cfg 'menu label ^Graphical install' "menu label ^$title"
replace /isolinux/txt.cfg 'menu label ^Install' 'menu label Install Tare in ^text mode'
retitle /isolinux/menu.cfg 'menu title .?Debian GNU/Linux installer menu \(BIOS mode\)' 'menu title Tare installer, based on Debian'
# Their look: Tare's background, which both menus show (GRUB's theme and grub.cfg name the BIOS menu's file),
# and brass with dark text for the chosen entry, in place of Debian's blue with white. Colours are #AARRGGBB.
for file in /isolinux/splash.png /boot/grub/theme/hl_c.png; do
	[[ -s $work/iso$file ]] || fail "$netinst_name no longer has $file."
done
cp "$here/tare-splash.png" "$work/iso/isolinux/splash.png"
cp "$here/tare-highlight.png" "$work/iso/boot/grub/theme/hl_c.png"
replace /isolinux/stdmenu.cfg '#ffffffff #76a1d0ff' '#ff1e1e1e #ffe5a50a'

# The toolbox's own downloads, made now and put on the image in /linux-toolbox/downloads, so that an install
# takes them from there and not from the network: the shell tools, the prompt and GNOME's extensions, some 20 MB.
# Each file is named by the SHA-256 of its address, which is how fetch_url (lib.sh) looks for it; index.txt lists
# them. They are today's releases, as "latest" names them now: GitHub's answer to that is saved too. An address
# that is not here, or has changed since, is downloaded by the install as ever. Keys of package repositories
# are left to the install: one saved here would outlive the key it stands for.
# GH_TOKEN, when set, goes to api.github.com alone: without a login it allows 60 requests an hour per IP.
mkdir "$work/downloads"
save() {
	local name config=''
	name=$(printf '%s' "$1" | sha256sum)
	saved=$work/downloads/${name%% *}
	[[ $1 != https://api.github.com/* || -z ${GH_TOKEN:-} ]] || config="header = \"Authorization: Bearer $GH_TOKEN\""
	# The token goes to curl on stdin (-K -), so other users cannot read it from the process list.
	curl -fsSL --proto '=https' --retry 3 -K - -o "$saved" "$1" <<<"$config" || return 1
	printf '%s  %s\n' "${name%% *}" "$1" >>"$work/downloads/index.txt"
}
# jq and Starship, each with the checksum its step checks it against.
starship=https://github.com/starship/starship/releases/latest/download/starship-x86_64-unknown-linux-musl.tar.gz
for url in https://github.com/jqlang/jq/releases/latest/download/sha256sum.txt \
	https://github.com/jqlang/jq/releases/latest/download/jq-linux-amd64 "$starship.sha256" "$starship"; do
	save "$url" || fail "Unable to download $url."
done
# The tools install-shell-tools.sh takes from each maker's latest release: GitHub's list of that release, and
# the one file of it that the script picks, checked against the list's SHA-256 as the script checks it.
for tool in "${release_tools[@]}"; do
	url=https://api.github.com/repos/${tool%% *}/releases/latest
	save "$url" || fail "Unable to download $url."
	asset=$(jq -er --arg pattern "${tool#* }" '[.assets[] | select(.name | test($pattern))] |
		if length == 1 then .[0] | [.browser_download_url, .digest] | @tsv
		else error("expected one matching release asset") end' "$saved") ||
		fail "The latest release of ${tool%% *} does not have one file that matches ${tool#* }."
	IFS=$'\t' read -r url digest <<<"$asset"
	[[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] || fail "GitHub did not provide a SHA-256 digest for ${tool%% *}."
	save "$url" || fail "Unable to download $url."
	[[ $(sha256sum <"$saved") == "${digest#sha256:}  -" ]] || fail "$url does not match GitHub's SHA-256 digest."
done
# GNOME's extensions come in a release for each GNOME Shell: the one of Debian testing today, as Debian's
# archive names it. An extension with no release for it yet is left to the install.
url='https://api.ftp-master.debian.org/madison?package=gnome-shell&s=testing&a=amd64&f=json'
save "$url" || fail "Unable to ask Debian for the GNOME Shell of testing: $url"
shell_version=$(jq -er '.[0]["gnome-shell"].testing | keys[0]' "$saved") &&
	[[ ${shell_version#*:} =~ ^([0-9]+) ]] || fail "Debian did not name the GNOME Shell of testing."
shell_version=${BASH_REMATCH[1]}
rm -f -- "$saved"
sed -i '$d' "$work/downloads/index.txt"
for extension in "${extensions[@]}"; do
	save "https://extensions.gnome.org/download-extension/$extension.shell-extension.zip?shell_version=$shell_version" ||
		printf 'build-debian-iso: no release of %s for GNOME Shell %s: the install downloads it\n' "$extension" "$shell_version" >&2
done

# md5sum.txt gets the new sums of the files it lists, and the downloads; then the image is written with Debian's own boot setup
# (BIOS, UEFI and the hybrid USB layout) replayed from the netinst. /.disk/base_installable is the image's word
# that the base system can come from it, which would be the stable release's: without it the installer asks the
# mirror, before it partitions, and installs the suite of the answers from there.
map=()
for file in "${changed[@]}"; do
	sum=$(md5sum <"$work/iso$file")
	sed -i "s#^[0-9a-f]\{32\}  \.${file//./\\.}\$#${sum%  -}  .$file#" "$work/iso/md5sum.txt"
	map+=(-map "$work/iso$file" "$file")
done
grep -q '  \./\.disk/base_installable$' "$work/iso/md5sum.txt" ||
	fail "$netinst_name no longer has /.disk/base_installable, which tells its installer where the base system is."
sed -i '/  \.\/\.disk\/base_installable$/d' "$work/iso/md5sum.txt"
for file in "$work"/downloads/*; do
	sum=$(md5sum <"$file")
	printf '%s  ./linux-toolbox/downloads/%s\n' "${sum%  -}" "${file##*/}" >>"$work/iso/md5sum.txt"
done
map+=(-map "$work/downloads" /linux-toolbox/downloads -map "$work/iso/md5sum.txt" /md5sum.txt)
rm -f -- "$output"
xorriso -indev "$netinst" -outdev "$output" "${map[@]}" -rm /.disk/base_installable -- -boot_image any replay \
	2>"$work/xorriso.log" ||
	fail "Unable to write $output: $(tail -n 3 "$work/xorriso.log")"
printf 'build-debian-iso: %s, from %s\n' "$output" "$(<"$work/info")"
