#!/usr/bin/env bash
# Tare: the setup of the desktop. The Debian installer runs it at the end of an install (debian-late.sh), as root
# inside the new system, and the package tare-desktop-settings has it there as /usr/share/tare/install.sh: run again,
# it puts back what is missing and leaves the rest as it is.
#
# Usage: sudo bash install.sh
#
# It installs and downloads what Tare is made of, for every user of the computer: the tools of a terminal, Mozilla's
# Firefox, LibreOffice and Tare Store with Flatpak. The settings of the
# desktop are not written here. They are the package tare-desktop-settings's, which is installed before the setup
# runs, and whose script the last step runs, for the settings that depend on what is installed by then. Every package
# comes from Debian, but for Firefox and the GitHub CLI, which come from their makers' own apt repositories: apt
# updates all of them. NVIDIA's and Docker's apt repositories are added as sources too, with nothing installed from
# them: CUDA and NVIDIA's driver, which Debian testing does not have, and Docker's own engine are then an apt install
# away.
# A step that fails does not stop the others: the setup then ends with an error that names it.
#
# TARE_DOWNLOADS=DIR  a folder of downloads made beforehand, each in a file named by the SHA-256 of its address, as
#   the installer image has one (build-debian-iso.sh): what is there is not downloaded.
# TARE_NO_UPDATE=1  apt's package lists are used as they are, with no apt-get update, as debian-late.sh asks on a system
#   copied from the system image.
# TARE_ROOT=DIR  a folder to write to in place of /, for the tests.
set -euo pipefail

root=${TARE_ROOT:-}
# The setup's messages and those of the programs it runs are in English, as its log is read. No program asks.
export LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive
unset LANGUAGE
umask 022

# ---------- Messages ----------
# debian-hooks.sh reads the number and the name of a step from its line here, for the installer's progress bar.
if [[ -t 1 && -z ${NO_COLOR-} ]]; then
	grey=$'\033[90m' green=$'\033[38;5;154m' yellow=$'\033[33m' red=$'\033[91m' bold=$'\033[1m' reset=$'\033[0m'
else
	grey='' green='' yellow='' red='' bold='' reset=''
fi
say() {
	printf ' %s[%s%s%s]%s %s\n' "$grey" "$1" "$2" "$grey" "$reset" "$3"
}
info() { say "$bold" ' INFO ' "$1"; }
ok() { say "$green" '  OK  ' "$1"; }
notice() { say "$yellow" 'NOTICE' "$1"; }
fail() {
	say "$red" 'FAILED' "$1" >&2
	exit 1
}

[[ -n $root ]] || ((EUID == 0)) || fail "Run it as root: sudo bash $0"
tmp_dir=$(mktemp -d)
trap 'rm -rf -- "$tmp_dir"' EXIT

# ---------- Files and downloads ----------
# write_file FILE TEXT: write a file of the system whole, unless it has that text already.
write_file() {
	local file=$root$1
	if [[ -f $file && $(<"$file") == "$2" ]]; then
		return 0
	fi
	mkdir -p "${file%/*}"
	printf '%s\n' "$2" >"$file.new"
	chmod 644 "$file.new"
	mv -f -- "$file.new" "$file"
}

# fetch_url ADDRESS FILE: from TARE_DOWNLOADS where it is there, and else from the network: HTTPS only, redirects
# included, and no more than a minute without data.
fetch_url() {
	local saved
	saved=$(printf '%s' "$1" | sha256sum)
	saved=${TARE_DOWNLOADS:-/nonexistent}/${saved%% *}
	if [[ -f $saved ]]; then
		cp -- "$saved" "$2"
		return
	fi
	curl -fsSL --proto '=https' --tlsv1.2 --retry 3 --retry-all-errors --speed-limit 1 --speed-time 60 -o "$2" "$1"
}

# ---------- Packages ----------
# Each package keeps the choices made in its files in /etc: an install never stops to ask about them.
apt_get() {
	apt-get -q -o DPkg::Lock::Timeout=300 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$@"
}

# apt-get update does not wait for the lock of the lists by itself.
apt_update() {
	local output tries=0
	[[ ${TARE_NO_UPDATE:-} != 1 ]] || return 0
	until output=$(apt_get update 2>&1 >/dev/null); do
		if [[ $output != *'Could not get lock'* ]] || ((++tries >= 30)); then
			printf '%s\n' "$output" >&2
			fail 'apt could not update its package lists'
		fi
		sleep 10
	done
	[[ -z $output ]] || printf '%s\n' "$output" >&2
}

pkg_installed() {
	# shellcheck disable=SC2016 # dpkg-query fills Status in
	[[ $(dpkg-query -W -f='${Status}' "$1" 2>/dev/null) == 'install ok installed' ]]
}

pkg_version() {
	# shellcheck disable=SC2016
	dpkg-query -W -f='${Version}' "$1"
}

# The version apt would install, or "(none)", or nothing for a package it does not know.
pkg_candidate() {
	apt-cache policy "$1" 2>/dev/null | awk '$1 == "Candidate:" {print $2}'
}

# apt_without PACKAGE...: what apt is told to leave out of an install of those packages, in without. With Boxes comes
# libvirt, which recommends its storage drivers, and two of them bring lvm2 and open-iscsi, which Boxes does not use:
# it keeps its machines as files. They are the tools of disks that most computers do not have, and lvm2 is the
# installer's to add, where the disks use it (computer_packages in build-system-image.sh). apt leaves out a package
# that is named with a - at its end, and removes it where it is installed: so a driver that someone installed is not
# named, and stays. Nor is one that apt does not know by name any more, as after Debian renames it: apt installs
# nothing of a run that names such a package.
apt_without() {
	local package
	without=()
	[[ " $* " == *' gnome-boxes '* ]] || return 0
	for package in "${boxes_without[@]}"; do
		pkg_installed "$package" || [[ -z $(pkg_candidate "$package") ]] || without+=("$package-")
	done
}

apt_install() {
	local package missing=() without
	for package; do
		pkg_installed "$package" || missing+=("$package")
	done
	((${#missing[@]})) || return 0
	info "Installing ${missing[*]}..."
	apt_without "${missing[@]}"
	apt_get install -y "${missing[@]}" "${without[@]}"
}

# apt_install_optional PACKAGE...: the tools the system works without. Debian takes a package out of testing while
# it has a serious bug, and apt installs nothing of an install that names a package it does not have. So each is
# installed only where apt has a version of it. The others are left out, each with a notice, and left_out names
# them for the step's own message. The image is built from the same list (optional_packages in build-debian-iso.sh),
# and has a maker's release or Debian's package from elsewhere where testing has none: apt then has a version, from
# the image. Boxes has neither: the image is built without it while testing does not have it.
apt_install_optional() {
	local package candidate how there=()
	left_out=()
	for package; do
		candidate=$(pkg_candidate "$package")
		if pkg_installed "$package" || [[ -n $candidate && $candidate != '(none)' ]]; then
			there+=("$package")
		else
			left_out+=("$package")
			# Boxes comes back with the setup, which leaves the two drivers out: apt alone would bring them.
			how="sudo apt install $package"
			[[ $package != gnome-boxes ]] || how='sudo bash /usr/share/tare/install.sh'
			notice "Debian testing does not have $package now: it is left out. Once it is back, $how adds it"
		fi
	done
	((! ${#there[@]})) || apt_install "${there[@]}"
}

# add_repository NAME KEY_ADDRESS FINGERPRINT ADDRESS SUITE [COMPONENT]: a maker's apt repository, with its signing
# key. Of what the key's address gives, the one key with that fingerprint is taken; without it there, nothing is
# added. A suite that ends in / is a folder of the address with the packages and their index in it, which has no
# components; any other has the component named, or main.
add_repository() {
	local name=$1 key=/etc/apt/keyrings/$1.gpg gpg=(gpg --homedir "$tmp_dir/gnupg" --batch --quiet)
	if [[ ! -s $root$key ]]; then
		fetch_url "$2" "$tmp_dir/key" || return 1
		install -d -m 700 "$tmp_dir/gnupg"
		"${gpg[@]}" --import "$tmp_dir/key" 2>/dev/null || true
		"${gpg[@]}" --export "$3" >"$tmp_dir/$name.gpg" 2>/dev/null || true
		if [[ ! -s $tmp_dir/$name.gpg ]]; then
			notice "$2 does not hold the key $3: the repository $4 is not added"
			return 1
		fi
		install -D -m 644 "$tmp_dir/$name.gpg" "$root$key" || return 1
	fi
	local components=$'\nComponents: '${6:-main}
	[[ $5 != */ ]] || components=
	write_file "/etc/apt/sources.list.d/$name.sources" "Types: deb
URIs: $4
Suites: $5$components
Architectures: $(dpkg --print-architecture)
Signed-By: $key"
}

# language_pack NAME: the package NAME-LANGUAGE for the language of the system, when that is not US English and
# there is one: the one for the region (NAME-pt-br), and else the one for the language (NAME-fr).
language_pack() {
	local locale package candidate
	# shellcheck disable=SC1091 # a file of the system
	locale=$(. "$root/etc/default/locale" 2>/dev/null && printf '%s' "${LANG:-}") || true
	# pt_BR.UTF-8 and pt_BR@euro read pt-br.
	locale=${locale%%[.@]*}
	locale=${locale,,}
	locale=${locale//_/-}
	case $locale in '' | c | posix | en-us) return 0 ;; esac
	for package in "$1-$locale" "$1-${locale%%-*}"; do
		candidate=$(pkg_candidate "$package")
		if [[ -n $candidate && $candidate != '(none)' ]]; then
			echo "$package"
			return 0
		fi
	done
}

# ---------- All the packages, in one run ----------
# What the steps install with apt, each step's own. The tools, Boxes, Amberol, fingerprint sign-in and the scanner are
# the ones the system works without (apt_install_optional). Of what comes with Boxes, two packages are left out
# (apt_without).
# systemd-coredump is systemd's own and there with it: tare-desktop-settings, which is installed before this runs, has
# the file that keeps it off (dump_packages, below).
readonly system_packages=(git gh make gnome-shell-extension-manager)
readonly dumps_off=/etc/systemd/coredump.conf.d/tare-coredump-off.conf
readonly system_tools=(jq ripgrep shellcheck shfmt starship rustup fastfetch gnome-boxes amberol libpam-fprintd)
readonly boxes_without=(libvirt-daemon-driver-storage-logical libvirt-daemon-driver-storage-iscsi)
readonly office_packages=(libreoffice-writer libreoffice-calc libreoffice-impress libreoffice-gnome)
readonly office_tools=(simple-scan)
readonly store_packages=(tare-store flatpak libjxl-tools)

# install_ahead: all of it that is missing, in one run of apt, once every repository is there and apt has its lists.
# Each run of apt reads those lists anew and ends with the triggers of what it installed, the index of the manual
# among them: a run for each step and kind of package took several times as long. The steps still ask for their
# packages, each for its own, and find them installed. Of the tools, only those that apt has. Mozilla's Firefox
# and its language only where apt has that Firefox, as its own step takes it: also in the place of another Firefox
# that is installed.
# When apt cannot make the run, it installs nothing of it. Each step then installs its own, and the one with the
# package that apt cannot install fails alone.
# dump_packages: systemd-coredump, in dumps, only where the file that keeps it off is there. Installed without that
# file it keeps every crash's dump, which the setup never turns on: the file is missing where tare-desktop-settings is
# not installed, and where someone deleted it to have the dumps and later removed the package.
dump_packages() {
	dumps=()
	[[ ! -e $root$dumps_off ]] || dumps=(systemd-coredump)
}

install_ahead() {
	local package candidate pack missing=() options=() without dumps
	dump_packages
	for package in "${system_packages[@]}" "${dumps[@]}" "${office_packages[@]}" "${store_packages[@]}"; do
		pkg_installed "$package" || missing+=("$package")
	done
	for package in "${system_tools[@]}" "${office_tools[@]}"; do
		if ! pkg_installed "$package"; then
			candidate=$(pkg_candidate "$package")
			[[ -z $candidate || $candidate == '(none)' ]] || missing+=("$package")
		fi
	done
	pack=$(language_pack libreoffice-l10n)
	[[ -z $pack ]] || pkg_installed "$pack" || missing+=("$pack")
	if from_mozilla "$(pkg_candidate firefox)"; then
		if ! pkg_installed firefox || ! from_mozilla "$(pkg_version firefox)"; then
			missing+=(firefox)
			options=(--allow-downgrades)
		fi
		pack=$(language_pack firefox-l10n)
		[[ -z $pack ]] || pkg_installed "$pack" || missing+=("$pack")
	fi
	((${#missing[@]})) || return 0
	info "Installing ${missing[*]}..."
	apt_without "${missing[@]}"
	apt_get install -y "${options[@]}" "${missing[@]}" "${without[@]}" ||
		notice 'apt could not install them in one run: each step installs its own'
}

# ---------- Step 1: system packages ----------
# git with GitHub's own command-line tool, make, the tools for JSON, searching and shell scripts, Starship, the
# prompt that the shell's settings in tare-desktop-settings start, Extension Manager, which opens the settings of
# Tare's dock and top bar, Boxes, GNOME's app for virtual machines, and Amberol, which plays the audio files you
# open: tare-desktop-settings has it as the app for the kinds that Firefox asks for too. The dock, the top bar and Tare
# Theme are packages of Tare's own, which debian-late.sh installs.
# systemd-coredump keeps what a program that crashes had in memory, for whoever looks for the fault. It is installed
# and off: tare-desktop-settings has /etc/systemd/coredump.conf.d/tare-coredump-off.conf, and who deletes that file
# has the dumps.
# rustup is for Rust, which Debian has in an older release than its makers': it downloads Rust's own release for the
# user who asks for it.
# libpam-fprintd is fingerprint sign-in: it brings fprintd, the service that reads a finger, and is the part that GDM
# asks at the login and lock screens, where Settings then offers to enrol one on a computer with a reader. Debian has
# it off for sudo and the console, and the setup leaves that so.
# The tools, Boxes, Amberol and fingerprint sign-in are installed where Debian testing has them
# (apt_install_optional): the shell's settings start Starship, and name fastfetch neofetch, only where each is
# installed.
step_packages() {
	local left_out dumps bad=0 nvidia_repository=https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64
	# What adding a repository takes. No update of apt's lists comes before every repository is there: it takes
	# away the lists of a source that apt does not have yet, and an install with no network has those of Mozilla
	# and GitHub from the installer image.
	apt_install ca-certificates curl gnupg
	# The second of the two keys that https://github.com/cli/cli/blob/trunk/docs/install_linux.md lists; the first
	# expired on 2026-09-05.
	add_repository github-cli https://cli.github.com/packages/githubcli-archive-keyring.gpg \
		7F38BBB59D064DBCB3D84D725612B36462313325 https://cli.github.com/packages stable || bad=1
	add_repository mozilla https://packages.mozilla.org/apt/repo-signing-key.gpg \
		35BAA0B33E9EB396F59CA838C0BA5CE6DC6315A3 https://packages.mozilla.org/apt mozilla || bad=1
	# Mozilla's Firefox before any other.
	write_file /etc/apt/preferences.d/mozilla.pref 'Package: *
Pin: origin packages.mozilla.org
Pin-Priority: 1000'
	# NVIDIA's repository, for CUDA and NVIDIA's driver: a source and nothing installed. It is the one for Debian's
	# stable release, the newest NVIDIA has, and for x86-64 alone. It has a dkms of its own, newer than Debian's:
	# Debian's stays the one apt installs. No other package of Debian's can be kept ahead: NVIDIA's driver asks
	# for its own version of each of the others.
	if [[ $(dpkg --print-architecture) == amd64 ]]; then
		add_repository nvidia "$nvidia_repository/8793F200.pub" 02182E60104FCDC26EAE1B8597A5D4CB8793F200 \
			"$nvidia_repository/" / || bad=1
		write_file /etc/apt/preferences.d/nvidia.pref 'Package: dkms dh-dkms dkms-*
Pin: origin developer.download.nvidia.com
Pin-Priority: 100'
	fi
	# Docker's repository, for Docker's own engine: a source and nothing installed, as NVIDIA's is. It is the one for
	# Debian's stable release, the newest Docker has, with its packages in the component stable. It gives only what
	# Debian does not have: a package that both have stays Debian's.
	add_repository docker https://download.docker.com/linux/debian/gpg 9DC858229FC7DD38854AE2D88D81803C0EBFCD88 \
		https://download.docker.com/linux/debian trixie stable || bad=1
	write_file /etc/apt/preferences.d/docker.pref 'Package: *
Pin: origin download.docker.com
Pin-Priority: 100'
	apt_update
	install_ahead
	dump_packages
	apt_install "${system_packages[@]}" "${dumps[@]}"
	apt_install_optional "${system_tools[@]}"
	if ((! ${#dumps[@]})) && ! pkg_installed systemd-coredump; then
		notice "systemd-coredump is left out: $dumps_off, which keeps crash dumps off, is not there"
		left_out+=(systemd-coredump)
	fi
	((! bad)) || fail 'A package repository could not be added'
	ok "git, GitHub CLI, make, jq, ripgrep, ShellCheck, shfmt, Starship, rustup, fastfetch, Extension Manager, Boxes, Amberol, fingerprint sign-in and systemd-coredump${left_out[*]:+, except ${left_out[*]}}"
}

# ---------- Step 2: Firefox ----------
# Whether a version of firefox is one that apt's lists have from Mozilla's repository.
from_mozilla() {
	apt-cache madison firefox 2>/dev/null |
		awk -F ' *[|] *' -v version="$1" '$2 == version && $3 ~ /packages\.mozilla\.org/ {found = 1} END {exit !found}'
}
step_firefox() {
	local pack
	if ! pkg_installed firefox || ! from_mozilla "$(pkg_version firefox)"; then
		# apt-get update succeeds even when it could not reach a repository.
		from_mozilla "$(pkg_candidate firefox)" || fail 'apt has no Firefox from packages.mozilla.org'
		info 'Installing Firefox...'
		apt_get install -y --allow-downgrades firefox
	fi
	# Debian's own browser: two Firefoxes in the menu. GNOME takes either.
	! pkg_installed firefox-esr || apt_get purge -y firefox-esr
	pack=$(language_pack firefox-l10n)
	[[ -z $pack ]] || apt_install "$pack"
	ok 'Firefox from Mozilla'
}

# ---------- Step 3: LibreOffice ----------
# Writer, Calc and Impress, drawn with GTK, and GNOME's Document Scanner. The dock gets one launcher for all of
# them, the Start Center, with an icon of Tare's own (tare-desktop-settings).
step_libreoffice() {
	local pack left_out
	pack=$(language_pack libreoffice-l10n)
	apt_install "${office_packages[@]}" ${pack:+"$pack"}
	apt_install_optional "${office_tools[@]}"
	ok "LibreOffice Writer, Calc and Impress, and Document Scanner${left_out[*]:+, except ${left_out[*]}}"
}

# ---------- Step 4: Tare Store ----------
# Tare Store installs and updates Debian's packages and Flatpak apps, which come from Flathub and FlatPark, for
# every user. It is Tare's own package, tare-store, which debian-late.sh installs before the setup with Tare's
# others, and which takes the place of Debian's GNOME Software: here apt has nothing to do for it, or takes it from
# Tare's apt source where it was removed. Debian's app catalogue has its icons in JPEG XL, and GTK 4 draws nothing
# for such an app icon: with djxl, of libjxl-tools, a program of tare-desktop-settings makes them PNG.
step_software() {
	apt_install "${store_packages[@]}"
	add_remote flathub https://dl.flathub.org/repo/flathub.flatpakrepo
	add_remote flatpark https://dl.flatpark.org/flatpark.flatpakrepo
	ok 'Tare Store with Flathub and FlatPark'
}
add_remote() {
	local file=$tmp_dir/$1.flatpakrepo
	! grep -Fqx "$1" < <(flatpak remotes --system --columns=name 2>/dev/null) || return 0
	fetch_url "$2" "$file"
	flatpak remote-add --system --if-not-exists "$1" "$file"
}

# ---------- Step 5: desktop settings ----------
# The settings are the package tare-desktop-settings's, which debian-late.sh installs before the setup: those that
# are the same on every computer are its files, and its script makes the others of what is installed here (the dock's
# apps, Tare's icons as GNOME's defaults, LibreOffice's launcher, the accent rules of GTK 3 apps). dpkg runs that
# script too, each time one of them changes, and without ever failing. Here it runs once more, last and strict: a
# part it cannot make fails this step. The setup's own part is gtk.css and the two extensions of
# other projects for the accounts that are there.
step_settings() {
	local script=$root/usr/libexec/tare/desktop-settings
	[[ -x $script ]] || fail 'The package tare-desktop-settings is not installed'
	write_window_buttons
	# It names each part that it could not make. DPKG_ROOT is where it works: empty on a real system.
	DPKG_ROOT=$root "$script" --strict || fail 'The settings of this computer could not all be made'
	write_extensions || fail 'Tiling Assistant, Coverflow Alt-Tab and True USB Write Progress could not be put in every account'
	ok "Window buttons, Tiling Assistant, Coverflow Alt-Tab and True USB Write Progress for the accounts that are there, and the desktop's settings from tare-desktop-settings"
}

# Minimize, maximize and close, set close together in GTK 4 apps. gtk.css is a file of each account, which GTK 4
# reads from no folder of the system: the package has it where a new account's home is copied from, and from there
# it goes into the home of each person's account that is there already and has none. That is done here, once, and
# not by the package's script, which root runs at every update: it would follow links that an account controls, and
# put back a file someone deleted. Where the file for new accounts was taken away, no account gets one.
write_window_buttons() {
	local css=.config/gtk-4.0/gtk.css uid gid home dir
	[[ -f $root/etc/skel/$css ]] || return 0
	while IFS=: read -r _ _ uid gid _ home _; do
		[[ $uid =~ ^[0-9]+$ && $gid =~ ^[0-9]+$ && $uid -ge 1000 && $uid -lt 60000 ]] || continue
		home=$root$home
		[[ $home == /?* && -d $home && ! -e $home/$css && ! -L $home/$css ]] || continue
		# The folders and the file are the account's own, as if it had made them.
		for dir in "$home/.config" "$home/.config/gtk-4.0"; do
			[[ -d $dir ]] || {
				mkdir "$dir"
				((EUID != 0)) || chown "$uid:$gid" "$dir"
			}
		done
		cp -- "$root/etc/skel/$css" "$home/$css"
		((EUID != 0)) || chown "$uid:$gid" "$home/$css"
	done <"$root/etc/passwd"
}

# Tiling Assistant, Coverflow Alt-Tab and True USB Write Progress, extensions that GNOME updates by itself only where they are in an account's
# home. The package has them where a new account's home is copied from, and from there each goes into the home of each
# person's account that is there already and does not have it, whatever version it has. As gtk.css they are put there
# once, here, and nobody gets one that was taken away for new accounts. They are copied as the account and not as root,
# so the files are the account's own, and a link in its home leads root nowhere. A copy that stops halfway is taken
# away again: GNOME would take it for the extension, and the next run for one that is there.
write_extensions() {
	local folder=.local/share/gnome-shell/extensions extension uid gid home as bad=0
	while IFS=: read -r _ _ uid gid _ home _; do
		[[ $uid =~ ^[0-9]+$ && $gid =~ ^[0-9]+$ && $uid -ge 1000 && $uid -lt 60000 ]] || continue
		home=$root$home
		[[ $home == /?* && -d $home ]] || continue
		as=()
		((EUID != 0)) || as=(setpriv --reuid "$uid" --regid "$gid" --clear-groups)
		for extension in tiling-assistant@leleat-on-github CoverflowAltTab@palatis.blogspot.com \
			true-usb-progress@ktauchathuranga.github.io; do
			extension=$folder/$extension
			[[ -d $root/etc/skel/$extension && ! -e $home/$extension && ! -L $home/$extension ]] || continue
			if ! "${as[@]}" mkdir -p -- "$home/$folder" ||
				! "${as[@]}" cp -R -- "$root/etc/skel/$extension" "$home/$extension"; then
				"${as[@]}" rm -rf -- "${home:?}/$extension"
				bad=1
			fi
		done
	done <"$root/etc/passwd"
	return "$bad"
}

# ---------- The steps ----------
steps=(packages firefox libreoffice software settings)
names=('System packages' Firefox LibreOffice 'Tare Store' 'Desktop settings')
failed=()
for i in "${!steps[@]}"; do
	info "$((i + 1))/${#steps[@]} ${names[i]}"
	# Each in a shell of its own, which its first error ends. set -e has no effect in a command that is tested.
	set +e
	(
		set -e
		"step_${steps[i]}"
	)
	code=$?
	set -e
	((code == 0)) || failed+=("${names[i]}")
done
if ((${#failed[@]})); then
	list=$(printf '%s, ' "${failed[@]}")
	fail "Not finished: ${list%, }"
fi
ok 'Tare is set up'
