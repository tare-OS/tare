# shellcheck shell=bash
# Tare: the tests of the Debian installer image. The test file at the top of the repository reads this
# file and runs its tests; test_dir, pass and the tags are its own.
: "${test_dir:?run these with: bash test}"

# Tare's packages, in the order the installer's scripts name them. The tests of the packages themselves, and what
# builds them here (build_packages), are in tests/packages.sh.
readonly tare_package_names=(tare-archive-keyring tare-release tare-branding tare-desktop-settings
	gnome-shell-extension-tare-dock gnome-shell-extension-tare-topbar gnome-shell-extension-tare-task-switcher gnome-shell-extension-tare-tiling tare-theme tare-icons tare-sources tare-store tare-git-accounts actionlint)

# Tare's own names, in every file: no other project is named. And a clean system: what the installer image carries and
# sets up has none of the programs that are not Tare's. The words are in pieces, so that this test does not find itself.
test_tare_names() {
	local found
	found=$(
		grep -rniIE --exclude-dir=.git --exclude-dir=dist 'tool''box' . || true
		grep -rniIwE 'codex|nvm|node|nodejs|golang|vitals|budslink|yaru' installers || true
	)
	if [[ -n $found ]]; then
		cut -c1-160 <<<"$found" >&2
		return 1
	fi
	grep -Fq 'url=https://github.com/tare-OS/tare/releases/latest/download/debian-preseed.cfg' installers/debian-preseed.cfg
	pass 'Tare names: its own variables, files, folders and preseed address, and no program that is not its own'
}

# The tools make check runs, which it downloads itself: a download that is not the pinned one stops it before
# anything is installed. curl is a stand-in that gives another file. The Check workflow runs it for real.
test_lint_tools() {
	local root="$test_dir/lint-tools"
	mkdir -p "$root/bin"
	cat >"$root/bin/curl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$MOCK_LOG"
while (($#)); do
	[[ $1 != -o ]] || echo another >"$2"
	shift
done
EOF
	chmod +x "$root/bin/curl"
	if env PATH="$root/bin:$PATH" MOCK_LOG="$root/log" bash tests/install-lint-tools.sh "$root/tools" 2>"$root/err"; then
		return 1
	fi
	grep -Eqx 'install-lint-tools: [^ ]+ does not match its SHA-256\.' "$root/err"
	[[ $(wc -l <"$root/log") == 1 && ! -e $root/tools ]]
	if bash tests/install-lint-tools.sh 2>"$root/err"; then return 1; fi
	grep -Fqx 'install-lint-tools: usage: tests/install-lint-tools.sh DIR' "$root/err"
	# make check runs those, and none that is installed.
	diff -u <(printf 'dist/cache/lint-tools/%s\n' shellcheck shfmt actionlint) \
		<(make -n check | grep -Eo '^[^ ]*(shellcheck|shfmt|actionlint) ' | tr -d ' ')
	pass 'lint tools: another file than the pinned one refused, nothing installed, and no other tool run'
}

# Every download is tried again when a server drops the connection, which is not among what curl's --retry is for: each
# that has it has --retry-all-errors too.
test_downloads() {
	local found
	found=$(grep -rnE -- '--retry [0-9]' installers packages tests/install-lint-tools.sh .github/workflows)
	if grep -vF -- ' --retry-all-errors ' <<<"$found" >&2; then return 1; fi
	pass 'Downloads: each is tried again when its connection drops'
}

# debian-hooks.sh, in the shell given (the installer's is BusyBox): the installer's commands and libraries are
# stand-ins, and its folders are in the test folder.
test_debian_hooks() {
	local root="$test_dir/debian-hooks" code run command cdrom kind name locale country layout
	rm -rf "$root"
	mkdir -p "$root/bin" "$root/image" "$root/target/tmp" "$root/target/var/log/tare"
	cat >"$root/bin/mock" <<'EOF'
#!/usr/bin/env bash
printf '%s %s\n' "${0##*/}" "$*" >>"$MOCK_LOG"
case ${0##*/} in
chroot)
	# What "key" runs in the new system: mokutil, whose answer about the key is in the file key-state, openssl, and
	# the shell that makes the code. None has the installer's descriptor 3, and only the one that is handed the key
	# has an input, with the code twice.
	if [[ " $* " == *' mokutil '* || " $* " == *' openssl '* || " $* " == *' sh -c '* ]]; then
		if { : >&3; } 2>/dev/null; then
			echo 'chroot: descriptor 3 is open' >>"$MOCK_LOG"
		fi
		[[ " $* " == *' mokutil --import '* || " $* " == *' sh -c '* || /dev/stdin -ef /dev/null ]] ||
			echo 'chroot: has input' >>"$MOCK_LOG"
	fi
	case " $* " in
	*' mokutil --sb-state '*)
		echo "${MOCK_SECURE_BOOT-SecureBoot enabled}"
		exit 0
		;;
	*' openssl req '*)
		[[ -z ${MOCK_NO_OPENSSL:-} ]] || exit 1
		echo key >"$1/var/lib/dkms/mok.key"
		echo certificate >"$1/var/lib/dkms/mok.pub"
		exit 0
		;;
	*' mokutil --test-key '*)
		echo "/var/lib/dkms/mok.pub is $(<"${MOCK_LOG%/*}/key-state")"
		exit 0
		;;
	*' mokutil --import '*)
		read -r first
		read -r second
		echo "mokutil: given $first $second" >>"$MOCK_LOG"
		if [[ -n ${MOCK_NO_IMPORT:-} ]]; then
			printf '%s\n' 'input password: ' 'Failed to enroll new keys'
			exit 1
		fi
		echo 'already in the enrollment request' >"${MOCK_LOG%/*}/key-state"
		exit 0
		;;
	*' mokutil --timeout '*) exit "${MOCK_TIMEOUT_CODE:-0}" ;;
	*' sh -c '*)
		printf '%s' "${MOCK_DIGITS-4821}"
		exit 0
		;;
	esac
	if [[ ${*: -1} == packages ]]; then
		[[ -n ${MOCK_LIST:-} ]] && echo "$MOCK_LIST"
	else
		[[ ! -e $1/tmp/tare-downloads/index.txt ]] || echo 'chroot: has the downloads' >>"$MOCK_LOG"
		[[ ! -s $1/tmp/tare-packages/tare-release.deb ]] ||
			echo "chroot: has tare-release.deb, $(<"$1/tmp/tare-packages/tare-release.deb")" >>"$MOCK_LOG"
		[[ ! -e $1/etc/apt/apt.conf.d/00tare-disc ]] || echo "chroot: $(<"$1/etc/apt/apt.conf.d/00tare-disc")" >>"$MOCK_LOG"
		[[ ! -e $1/etc/apt/sources.list ]] || sed 's/^/chroot sources: /' "$1/etc/apt/sources.list" >>"$MOCK_LOG"
		# No way to answer the installer: no input, and descriptor 3 closed.
		[[ /dev/stdin -ef /dev/null ]] || echo 'chroot: has input' >>"$MOCK_LOG"
		if { : >&3; } 2>/dev/null; then
			echo 'chroot: descriptor 3 is open' >>"$MOCK_LOG"
		fi
		# The setup's log, as install.sh writes it: two steps, with its colours.
		printf ' \033[90m[\033[1m INFO \033[90m]\033[0m %s\n' 'Package repositories' '5/16 Starship prompt' \
			'Installing 1/2 of it...' >"$1/var/log/tare/system.log"
		"$MOCK_SLEEP" 0.3
		printf ' \033[90m[\033[1m INFO \033[90m]\033[0m %s\n' '6/16 Firefox' >>"$1/var/log/tare/system.log"
		"$MOCK_SLEEP" 0.3
		exit "${MOCK_CODE:-0}"
	fi
	;;
debconf-get)
	case $1 in
	debian-installer/country) echo PT ;;
	tare/nvidia-card) [[ -n ${MOCK_CARD:-} ]] && echo "$MOCK_CARD" ;;
	mirror/http/hostname) echo deb.debian.org ;;
	mirror/http/directory) echo /debian ;;
	mirror/suite) echo testing ;;
	esac
	;;
wget) exit "${MOCK_WGET_CODE:-0}" ;;
# The installer's own fetch, from beside the answers: the file, unless MOCK_FETCH_FAIL is set.
preseed_fetch) [[ -z ${MOCK_FETCH_FAIL:-} ]] && echo fetched >"$2" ;;
log-output) shift 2 && exec "$@" ;;
sleep) "$MOCK_SLEEP" 0.05 ;;
# The installer's way to run a command in the new system: what the switch for its initramfs has as it runs.
# Or, for tasksel, what tells it that it is the installer's, and whether apt still has the image's settings.
in-target)
	if [[ $* == *tasksel* ]]; then
		echo "in-target: tasks only ${DEBIAN_TASKS_ONLY:-}, $(ls "${MOCK_LOG%/*}/target/etc/apt/apt.conf.d")" >>"$MOCK_LOG"
		exit "${MOCK_TASKS_CODE:-0}"
	fi
	echo "in-target: $(grep '^update_initramfs=' "${MOCK_LOG%/*}/target/etc/initramfs-tools/update-initramfs.conf")" >>"$MOCK_LOG"
	exit "${MOCK_BUILD_CODE:-0}"
	;;
# The installer's way to load one more of its own components.
anna-install) exit "${MOCK_ANNA_CODE:-0}" ;;
# The installer's way to mount its disc again.
load-install-cd) exit "${MOCK_DISC_CODE:-0}" ;;
# The installer's way to install a package in the new system with apt.
apt-install) exit "${MOCK_FIRMWARE_CODE:-0}" ;;
esac
EOF
	chmod +x "$root/bin/mock"
	for command in chroot debconf-get debconf-set log-output logger wget mount umount sleep ip preseed_fetch in-target anna-install load-install-cd apt-install; do
		ln -s mock "$root/bin/$command"
	done
	# The installer's own library: an installer that does not take our texts (MOCK_LOAD_CODE) has no text of ours
	# to fill in either.
	# shellcheck disable=SC2016 # the stand-ins expand their own arguments
	printf '%s\n' 'db_x_loadtemplatefile() { echo "db_x_loadtemplatefile $*" >>"$MOCK_LOG"; return "${MOCK_LOAD_CODE:-0}"; }' \
		'db_subst() { echo "db_subst $*" >>"$MOCK_LOG"; case $1 in tare/*) return "${MOCK_LOAD_CODE:-0}" ;; esac; }' \
		'db_progress() { echo "db_progress $*" >>"$MOCK_LOG"; return "${MOCK_PROGRESS_CODE:-0}"; }' \
		'db_set() { echo "db_set $*" >>"$MOCK_LOG"; }' 'db_fset() { echo "db_fset $*" >>"$MOCK_LOG"; }' \
		'db_input() { echo "db_input $*" >>"$MOCK_LOG"; return "${MOCK_INPUT_CODE:-0}"; }' \
		'db_clear() { echo db_clear >>"$MOCK_LOG"; }' \
		'db_go() { echo db_go >>"$MOCK_LOG"; return "${MOCK_GO_CODE:-0}"; }' \
		'db_get() { RET=${MOCK_ANSWER:-}; }' \
		"db_metaget() { RET=\$(sed -n \"\\#^Template: \$1\\\$#,/^\\\$/s/^\$2: //p\" '$root/questions') && [ -n \"\$RET\" ]; }" \
		>"$root/confmodule"
	# shellcheck disable=SC2016
	printf '%s\n' 'chroot_setup() { echo chroot_setup >>"$MOCK_LOG"; return "${MOCK_CHROOT_CODE:-0}"; }' \
		'chroot_cleanup() { echo chroot_cleanup >>"$MOCK_LOG"; }' >"$root/chroot-setup.sh"
	# A BusyBox built to run its own tools first (busybox-static, as on GitHub's runners) takes chroot, logger and
	# sleep from itself and not from the PATH, whatever is on it. A function comes before both, in any shell.
	{
		echo '#!/bin/sh'
		for command in chroot logger wget mount umount sleep ip; do
			printf '%s() { "%s/bin/%s" "$@"; }\n' "$command" "$root" "$command"
		done
		sed -e "s#/usr/share/debconf/confmodule#$root/confmodule#; s#/usr/lib/chroot-setup.sh#$root/chroot-setup.sh#" \
			-e "s#/usr/lib/pre-pkgsel.d#$root/pre-pkgsel.d#; s#/tare\$#$root/image#; s#/target\\([/ ]\\)#$root/target\\1#g" \
			-e "s#^templates=/tmp/#templates=$root/#; s#^disc=/cdrom\$#disc=$root/cdrom#" \
			-e "s#^initramfs_held=/tmp/#initramfs_held=$root/#; s#^kept_conf=/tmp/#kept_conf=$root/#" \
			-e "s#^finish_parts=/usr/lib/#finish_parts=$root/#; s#^netcfg_front=/sbin/#netcfg_front=$root/front-#" \
			-e "s#^cards=/sys/class/net\$#cards=$root/cards#" \
			-e "s#^pci=/sys/bus/pci/devices\$#pci=$root/pci#; s#^key_code=/tmp/#key_code=$root/#" \
			-e "s#^meminfo=/proc/meminfo\$#meminfo=$root/meminfo#; s#^read_mark=/tmp/#read_mark=$root/#" \
			-e "s#^mounts=/proc/mounts\$#mounts=$root/mounts#; s#^disc_id=/var/lib/#disc_id=$root/#" \
			-e "s#^base_parts=/usr/lib/#base_parts=$root/#; s#^installer_firmware=/usr/lib/#installer_firmware=$root/installer-#" \
			-e "s#^firmware_cache=/var/cache/#firmware_cache=$root/cache-#" \
			-e "s#^keyboard_config=/usr/share/console-setup/#keyboard_config=$root/#" \
			-e "s#^keyboard_mark=/tmp/#keyboard_mark=$root/#; s#^keyboard_settings=/etc/default/#keyboard_settings=$root/settings-#" \
			installers/debian-hooks.sh
	} >"$root/image/debian-hooks.sh"
	echo late >"$root/image/debian-late.sh"
	echo setup >"$root/image/install.sh"
	# The stand-in for sleep is first on the PATH, so it gets the real one by its path. The scripts run inside the
	# installer, which they can talk to.
	run=(
		env PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_SLEEP="$(command -v sleep)" DEBIAN_HAS_FRONTEND=1
		DEBCONF_REDIR=1
	)
	# The installer's countries, a list for each continent, with names that have a comma or an accent, and the lists in
	# other languages beside the English one. They are in its database alone: it deletes the files they come from
	# before "early" runs. And its keyboard step, which takes the keyboard from the locale.
	# shellcheck disable=SC2016 # the installer fills TXT1 in
	printf '%s\n' 'Template: localechooser/countrylist/Africa' 'Type: select' 'Indices-pt.UTF-8: 2, 1, 3' \
		'Choices-C: CD, CI, ZW' "Choices: Congo\\, The Democratic Republic of the, Côte d'Ivoire, Zimbabwe" \
		'Choices-pt.UTF-8: Congo, Costa do Marfim, Zimbabué' 'Description: ${TXT1}' '' \
		'Template: localechooser/countrylist/Indian_Ocean' 'Type: select' 'Choices-C: HR, PT, AX' \
		'Choices: Croatia, Portugal, Åland Islands' 'Description: ${TXT1}' '' \
		'Template: localechooser/continentlist' 'Type: select' 'Choices-C: Africa, Indian Ocean' 'Choices: Africa, Indian Ocean' '' \
		'Template: localechooser/shortlist/en' 'Type: select' 'Choices-C: ZW, other' 'Choices: Zimbabwe, other' \
		>"$root/questions"
	# shellcheck disable=SC2016 # the installer's script expands its own
	printf '%s\n' '#!/bin/sh' 'locale=$1' 'case "$locale" in' '*_PT*)' 'echo pt' ';;' 'de_*)' 'echo de' ';;' \
		'*)' 'echo us' ';;' 'esac' >"$root/keyboard-configuration.config"
	chmod 755 "$root/keyboard-configuration.config"
	cp "$root/keyboard-configuration.config" "$root/keyboard.orig"
	# Early: the installer gets a hook that asks for the packages before it installs the software, under a name
	# that reads well after its "Running", and our texts for its progress bars: one under the hook's name, which
	# is where it looks for that hook's text, and one for the end, with a part to fill in.
	: >"$root/log"
	# shellcheck disable=SC2086 # the shell and its argument
	"${run[@]}" $1 "$root/image/debian-hooks.sh" early
	[[ $(ls "$root/pre-pkgsel.d") == 10desktop-packages && -x $root/pre-pkgsel.d/10desktop-packages ]]
	[[ $(<"$root/pre-pkgsel.d/10desktop-packages") == $'#!/bin/sh\n'"exec sh $root/image/debian-hooks.sh packages" ]]
	diff -u <(printf '%s\n' "db_x_loadtemplatefile $root/tare.templates tare" \
		"db_x_loadtemplatefile $root/tare.templates.countries localechooser") "$root/log"
	# For English, the installer's short list of countries becomes the list of all of them, in the order of their
	# names, each with its own code, and without the "other" that led to the rest.
	# shellcheck disable=SC2016 # the installer fills the texts in
	diff -u <(printf '%s\n' 'Template: localechooser/shortlist/en' 'Type: select' 'Choices-C: AX, CD, CI, HR, PT, ZW' \
		"Choices: Åland Islands, Congo\\, The Democratic Republic of the, Côte d'Ivoire, Croatia, Portugal, Zimbabwe" \
		'Description: ${TXT1}' ' ${TXT2}') "$root/tare.templates.countries"
	# The keyboard step asks debian-hooks.sh which locale to take the keyboard from, just before it does: once, also
	# where "early" runs again. Without an answer it goes on with the one it has.
	[[ -x $root/keyboard-configuration.config ]]
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" early
	[[ $(grep -c 'debian-hooks.sh keyboard' "$root/keyboard-configuration.config") == 1 ]]
	diff <(grep -v 'debian-hooks.sh keyboard' "$root/keyboard-configuration.config") "$root/keyboard.orig"
	# English says nothing of the keyboard, so the chosen country does. Debian's rules go by the locale's country for
	# some (en_PT) and by its language for others (de_DE). Any other language keeps its own locale.
	while read -r locale country layout; do
		rm -f "$root/tare.keyboard-locale"
		# shellcheck disable=SC2086
		[[ $("${run[@]}" MOCK_ANSWER="${country#-}" $1 "$root/keyboard-configuration.config" "$locale") == "$layout" ]] ||
			{ echo "$locale in $country does not get the keyboard $layout" && return 1; }
	done <<<$'en_US.UTF-8 PT pt\nen_US.UTF-8 US us\nen_US.UTF-8 AT de\npt_PT.UTF-8 DE pt\nC PT us\nen_US.UTF-8 - us'
	# The first suggestion leaves an answer given beforehand alone. Going back to choose another country drops the
	# keyboard suggested for the one before, which the step would keep; the same country again does not.
	: >"$root/log"
	rm -f "$root/tare.keyboard-locale"
	echo settings >"$root/settings-keyboard"
	for country in US US PT; do
		echo "$country, $(cat "$root/settings-keyboard")" >>"$root/log"
		# shellcheck disable=SC2086
		"${run[@]}" MOCK_ANSWER="$country" $1 "$root/keyboard-configuration.config" en_US.UTF-8 >/dev/null
	done
	diff -u <(printf '%s\n' 'US, settings' 'US, settings' 'PT, settings' 'db_set keyboard-configuration/xkb-keymap ' \
		'db_set keyboard-configuration/layoutcode ' 'db_set keyboard-configuration/variantcode ') "$root/log"
	[[ ! -e $root/settings-keyboard ]]
	mv "$root/image/debian-hooks.sh" "$root/image/away"
	[[ $("${run[@]}" sh "$root/keyboard-configuration.config" pt_PT.UTF-8 2>/dev/null) == pt ]]
	mv "$root/image/away" "$root/image/debian-hooks.sh"
	# An installer with other lists or another keyboard step keeps its own, and its log says so.
	mv "$root/questions" "$root/questions.away"
	echo 'echo another' >"$root/keyboard-configuration.config"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" early 2>/dev/null
	grep -q '^logger -t tare The list of every country could not be made' "$root/log"
	grep -q '^logger -t tare The keyboard is not suggested from the country' "$root/log"
	[[ $(<"$root/keyboard-configuration.config") == 'echo another' ]]
	mv "$root/questions.away" "$root/questions"
	cp "$root/keyboard.orig" "$root/keyboard-configuration.config"
	# And three parts in its last stage. One after the part of its own that changes the new system's sources.list last
	# (10apt-cdrom-setup); one after the last of its own that put something in the initramfs (08hw-detect,
	# the processor's microcode, and 10update-initramfs); and the one for the key of NVIDIA's driver, after those. All
	# before the one that unmounts the new system.
	[[ $(ls "$root/finish-install.d") == $'11apt-sources\n12initramfs\n13driver-key' ]]
	[[ -x $root/finish-install.d/11apt-sources && -x $root/finish-install.d/12initramfs && -x $root/finish-install.d/13driver-key ]]
	[[ $(<"$root/finish-install.d/13driver-key") == $'#!/bin/sh\n'"exec sh $root/image/debian-hooks.sh key" ]]
	[[ $(<"$root/finish-install.d/11apt-sources") == $'#!/bin/sh\n'"exec sh $root/image/debian-hooks.sh sources" ]]
	[[ $(<"$root/finish-install.d/12initramfs") == $'#!/bin/sh\n'"exec sh $root/image/debian-hooks.sh initramfs" ]]
	# And a front for its network step, which asks our question and then runs the installer's own, with the
	# arguments it was given.
	[[ -x $root/front-netcfg ]]
	# shellcheck disable=SC2016 # the front expands its own arguments
	[[ $(<"$root/front-netcfg") == $'#!/bin/sh\n'"sh $root/image/debian-hooks.sh connect "'"$@" || true'$'\nexec /bin/netcfg "$@"' ]]
	# shellcheck disable=SC2016 # the installer fills TEXT in
	diff -u <(printf '%s\n' 'Template: pkgsel/progress/desktop-packages' 'Type: text' \
		"Description: Preparing to install the desktop..." '' 'Template: finish-install/progress/apt-sources' 'Type: text' \
		"Description: Removing the installer's sources.list..." '' 'Template: finish-install/progress/initramfs' \
		'Type: text' 'Description: Building the files the system starts with...' '' \
		'Template: finish-install/progress/driver-key' 'Type: text' 'Description: Looking at the graphics card...' '' \
		'Template: tare/progress/setup' 'Type: text' 'Description: ${TEXT}...') "$root/tare.templates"
	# An installer that does not take them, or none to talk to, leaves the hook in place, and says so in its log.
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" MOCK_LOAD_CODE=1 $1 "$root/image/debian-hooks.sh" early
	grep -q '^logger -t tare The installer did not take the texts' "$root/log"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" DEBIAN_HAS_FRONTEND= $1 "$root/image/debian-hooks.sh" early
	# shellcheck disable=SC2086
	"${run[@]}" DEBCONF_REDIR= $1 "$root/image/debian-hooks.sh" early
	if grep -q '^db_' "$root/log"; then
		return 1
	fi
	[[ -x $root/pre-pkgsel.d/10desktop-packages ]]
	: >"$root/log"
	# Packages: the list debian-late.sh gives in the new system goes to the installer; without one, nothing does.
	# shellcheck disable=SC2086
	"${run[@]}" MOCK_LIST='nautilus gnome-shell' $1 "$root/image/debian-hooks.sh" packages
	[[ $(<"$root/target/tmp/debian-late.sh") == late ]]
	grep -Fqx "chroot $root/target sh /tmp/debian-late.sh packages" "$root/log"
	grep -Fqx 'debconf-set pkgsel/include nautilus gnome-shell' "$root/log"
	grep -Fqx 'logger -t tare GNOME without the apps left out: 2 packages' "$root/log"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" packages
	if grep -q '^debconf-set' "$root/log"; then
		return 1
	fi
	grep -q '^logger -t tare No package list' "$root/log"
	[[ ! -e $root/target/etc/apt/preferences.d/tare-disc.pref ]]
	# Network: Debian's own images are left alone, and keep the mirror the answers turn on. Tare's image,
	# with a package pool, installs from the disc alone: the mirror is turned off, and the security and release
	# updates with it, without a look at the network.
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" network
	# But for the texts, which the installer is given again.
	[[ $(<"$root/log") == "db_x_loadtemplatefile $root/tare.templates tare" ]]
	# Connect, in front of the network step: with Debian's own image, which needs the network, nothing is asked.
	mkdir -p "$root/cards/lo" "$root/cards/wlan0/device" "$root/cards/wlan0/wireless"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" connect
	[[ ! -s $root/log ]]
	mkdir -p "$root/cdrom/.disk" "$root/cdrom/tare"
	touch "$root/cdrom/.disk/base_installable" "$root/cdrom/tare/pool"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" network
	diff -u <(printf '%s\n' "db_x_loadtemplatefile $root/tare.templates tare" \
		'debconf-set apt-setup/use_mirror false' 'debconf-set apt-setup/services-select ' \
		"logger -t tare Everything comes from the disc: Debian's mirror is not used during the install") \
		"$root/log"
	if grep -q '^wget' "$root/log"; then
		return 1
	fi
	# From Tare's image, with Wi-Fi and no cable: the question, new each time, and its answer. Without a
	# network, the installer's network step is told to set none up; with one, to go on as ever.
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" MOCK_ANSWER='Go on without a network' $1 "$root/image/debian-hooks.sh" connect
	diff -u <(printf '%s\n' "db_x_loadtemplatefile $root/tare.templates.network tare" \
		'db_set tare/network Set up a network' 'db_fset tare/network seen false' \
		'db_input critical tare/network' db_go 'db_set netcfg/enable false' \
		'logger -t tare No network is set up: the answer to the question before the network step') "$root/log"
	diff -u <(printf '%s\n' 'Template: tare/network' 'Type: select' \
		'Choices: Set up a network, Go on without a network' 'Default: Set up a network' \
		'Description: Set up a network now?' ' No network cable is connected to this computer.' ' .' \
		' The install does not need a network: everything it installs is on the installer image. A Wi-Fi' \
		' network set up now is kept for the new system, which can also be given one later, in its settings.') \
		"$root/tare.templates.network"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" MOCK_ANSWER='Set up a network' $1 "$root/image/debian-hooks.sh" connect
	[[ $(tail -n 1 "$root/log") == 'db_set netcfg/enable true' ]]
	# Going back from the question leaves the network step as it was.
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" MOCK_GO_CODE=30 MOCK_ANSWER='Go on without a network' $1 "$root/image/debian-hooks.sh" connect
	[[ $(tail -n 1 "$root/log") == db_go ]]
	# A cable with no link is asked about too, once its card is on and has had a moment; with a link, the
	# network step sets the network up by itself, and nothing is asked.
	mkdir -p "$root/cards/eth0/device"
	echo 0 >"$root/cards/eth0/carrier"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" connect
	[[ $(head -n 1 "$root/log") == 'ip link set eth0 up' ]]
	grep -Fqx 'db_input critical tare/network' "$root/log"
	echo 1 >"$root/cards/eth0/carrier"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" connect
	[[ $(<"$root/log") == 'ip link set eth0 up' ]]
	# Nothing is asked with no card at all, of the step's other uses, or with no installer to talk to.
	rm -r "$root/cards/eth0" "$root/cards/wlan0"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" connect
	mkdir -p "$root/cards/wlan0/device" "$root/cards/wlan0/phy80211"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" connect write_loopback
	# shellcheck disable=SC2086
	"${run[@]}" DEBIAN_HAS_FRONTEND= $1 "$root/image/debian-hooks.sh" connect
	[[ ! -s $root/log ]]
	rm -r "$root/cards"
	# Packages, from the image: the disc's packages come before the mirror's while the installer installs.
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" packages
	diff -u <(printf '%s\n' 'Package: *' 'Pin: release l=tare-disc' 'Pin-Priority: 990') \
		"$root/target/etc/apt/preferences.d/tare-disc.pref"
	# An image with the installed system on it, and the memory for it: the first step with the disc mounted has it
	# read ahead, once however often the steps run.
	local image="$root/cdrom/live/filesystem.squashfs"
	mkdir -p "${image%/*}"
	head -c 1048576 /dev/zero >"$image"
	echo 'MemAvailable:    4194304 kB' >"$root/meminfo"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" connect
	[[ $(<"$root/log") == 'logger -t tare The system image is being read ahead' ]]
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" connect
	# And the installer's component that copies that system is loaded, after the mirror is turned off.
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" network
	[[ $(grep -c 'being read ahead' "$root/log") == 1 ]]
	diff -u <(printf '%s\n' "logger -t tare Everything comes from the disc: Debian's mirror is not used during the install" \
		'anna-install live-installer' 'logger -t tare The system comes from the image: live-installer is loaded') \
		<(tail -n 3 "$root/log")
	# With it comes a part that the installer runs once that system is copied, before its own 50install-firmware.
	local parts="$root/post-base-installer.d" loose="$root/installer-firmware" linked="$root/target/usr/lib/firmware"
	[[ $(ls "$parts") == 40copied-system && -x $parts/40copied-system ]]
	touch "$parts/50install-firmware"
	[[ $(ls "$parts") == $'40copied-system\n50install-firmware' ]]
	[[ $(<"$parts/40copied-system") == $'#!/bin/sh\n'"exec sh $root/image/debian-hooks.sh copied" ]]
	# The installer's script stops at a file of its own that is a link in the new system: that one goes from the
	# installer's folder, and what the new system has as a file, or does not have, stays to be copied.
	mkdir -p "$loose" "$linked" "$root/target/etc/default"
	touch "$loose/"{regulatory.db,plain.bin,absent.bin} "$linked/plain.bin"
	ln -s /nowhere/regulatory.db "$linked/regulatory.db"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" copied
	[[ $(ls "$loose") == $'absent.bin\nplain.bin' && -L $linked/regulatory.db && -f $linked/plain.bin ]]
	[[ $(<"$root/log") == "logger -t tare The installer's own firmware file regulatory.db is not copied: the new system has it from a package" ]]
	# One that cannot be removed is said in the log, and the part still ends well. Root can remove it all the same.
	if ((EUID)); then
		touch "$loose/regulatory.db"
		chmod 555 "$loose"
		: >"$root/log"
		# shellcheck disable=SC2086
		"${run[@]}" $1 "$root/image/debian-hooks.sh" copied 2>/dev/null
		chmod 755 "$loose"
		[[ -e $loose/regulatory.db ]]
		grep -q "^logger -t tare The installer's own firmware file regulatory.db could not be removed" "$root/log"
	fi
	# The part has made the link to the system's locale too, which the installer's copy leaves out. One that is there,
	# even to a file that is not there yet, or a file in its place, is left as it is.
	local locale="$root/target/etc/default/locale"
	[[ -L $locale && $(readlink "$locale") == ../locale.conf ]]
	ln -sfn /nowhere/locale "$locale"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" copied
	[[ $(readlink "$locale") == /nowhere/locale ]]
	rm "$locale"
	echo 'LANG=pt_PT.UTF-8' >"$locale"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" copied
	[[ ! -L $locale && $(<"$locale") == LANG=pt_PT.UTF-8 ]]
	# Neither is a link that could not be made.
	if grep -q 'The link /etc/default/locale' "$root/log"; then
		return 1
	fi
	# One that cannot be made is said in the log, once, and the part still ends well.
	rm -r "${locale%/*}"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" copied 2>/dev/null
	[[ $(grep -c '^logger -t tare The link /etc/default/locale could not be made' "$root/log") == 1 ]]
	mkdir "${locale%/*}"
	# The same part turns the new system's switch for its initramfs off, as "packages" does where the installer
	# installs the packages itself: "initramfs" then turns it on again and builds the one initramfs.
	local switch="$root/target/etc/initramfs-tools/update-initramfs.conf" held="$root/tare.initramfs"
	mkdir -p "${switch%/*}"
	printf '%s\n' '# update_initramfs [ yes | all | no ]' '' 'update_initramfs=yes' '' 'backup_initramfs=no' >"$switch"
	cp "$switch" "$root/switch"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" copied
	diff -u <(sed 's/^update_initramfs=yes$/update_initramfs=no/' "$root/switch") "$switch"
	[[ -e $held ]]
	grep -Fqx 'logger -t tare The initramfs is not built again until the end of the install, once and with all of it' "$root/log"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" initramfs
	cmp "$root/switch" "$switch"
	[[ ! -e $held ]]
	diff -u <(printf '%s\n' 'in-target update-initramfs -u -k all' 'in-target: update_initramfs=yes') \
		<(grep '^in-target' "$root/log")
	# A switch that is off already, or a system without one, is left as it is, and is not ours to turn on.
	echo 'update_initramfs=no' >"$switch"
	for kind in off none; do
		[[ $kind == off ]] || rm "$switch"
		: >"$root/log"
		# shellcheck disable=SC2086
		"${run[@]}" $1 "$root/image/debian-hooks.sh" copied
		[[ ! -e $held ]]
		if grep -q 'The initramfs' "$root/log"; then
			return 1
		fi
		[[ $kind == none ]] || grep -Fqx 'update_initramfs=no' "$switch"
	done
	[[ ! -e $switch ]]
	# It ends well with no firmware folder in the new system, and with none in the installer.
	rm -r "$root/target/usr"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" copied
	grep -q '^logger -t tare The new system has no firmware folder' "$root/log"
	[[ -e $loose/plain.bin ]]
	rm -r "$loose"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" copied
	# A part that cannot be written does not stop the install either.
	rm -r "$parts"
	touch "$parts"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" network 2>/dev/null
	grep -q "^logger -t tare The part that runs once the system is copied could not be written" "$root/log"
	rm "$parts"
	# Where "connect" never ran, "network" has it read ahead.
	rm "$root/tare.read-ahead"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" network
	grep -Fqx 'logger -t tare The system image is being read ahead' "$root/log"
	# The hook does not wait for the reading, which has none of the installer's descriptors: with a pipe in the
	# image's place, the reading lasts until something is written there, and the hook and its output end before.
	rm "$root/tare.read-ahead" "$image"
	mkfifo "$image"
	# shellcheck disable=SC2016,SC2086 # the inner shell expands its own arguments
	timeout 10 bash -c '[[ -z $("$@" 3>&1 6>&1) ]]' _ "${run[@]}" $1 "$root/image/debian-hooks.sh" connect
	# shellcheck disable=SC2016
	timeout 10 bash -c ': >"$1"' _ "$image"
	rm "$image"
	head -c 1048576 /dev/zero >"$image"
	# With less memory than the image and 1 GiB, it is not read ahead, and the step goes on; the same where the
	# memory is not known.
	for kind in 512 1024 0; do
		rm "$root/tare.read-ahead"
		: >"$root/log"
		echo "MemAvailable:    $((kind * 1024)) kB" >"$root/meminfo"
		((kind)) || : >"$root/meminfo"
		# shellcheck disable=SC2086
		"${run[@]}" $1 "$root/image/debian-hooks.sh" connect
		[[ $(<"$root/log") == "logger -t tare The system image is not read ahead: 1 MiB, and $kind MiB of memory are free" ]]
	done
	# Where the mark that it was done cannot be written, it is not read ahead, nor is anything said of it, and the step
	# goes on and ends well. Root can write it all the same.
	if ((EUID)); then
		rm "$root/tare.read-ahead"
		echo 'MemAvailable:    4194304 kB' >"$root/meminfo"
		: >"$root/log"
		chmod 555 "$root"
		code=0
		# shellcheck disable=SC2086
		"${run[@]}" $1 "$root/image/debian-hooks.sh" connect 2>/dev/null || code=$?
		chmod 755 "$root"
		[[ $code == 0 && ! -s $root/log && ! -e $root/tare.read-ahead ]]
		: >"$root/tare.read-ahead"
	fi
	# A component that cannot be loaded is said in the log, and the step fails: the installer then shows that its
	# command failed, before it partitions a disk. The pool has no base system to install. No part of ours is written.
	rm -r "$parts"
	: >"$root/log"
	code=0
	# shellcheck disable=SC2086
	"${run[@]}" MOCK_ANNA_CODE=1 $1 "$root/image/debian-hooks.sh" network || code=$?
	((code == 1))
	[[ $(tail -n 1 "$root/log") == 'logger -t tare live-installer could not be loaded: the install cannot go on, as the pool of this image does not have the packages of the system image' ]]
	if grep -q 'live-installer is loaded' "$root/log"; then
		return 1
	fi
	[[ ! -e $parts ]]
	# With no such system on the disc, neither happens.
	rm -r "$root/cdrom/live"
	rm "$root/tare.read-ahead"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" network
	if grep -q 'anna-install\|read ahead' "$root/log"; then
		return 1
	fi
	[[ ! -e $root/tare.read-ahead && ! -e $parts ]]
	rm -r "$root/cdrom" "$root/target/etc"
	# Late: debian-late.sh runs in the new system with the country chosen and no way to answer the installer, under
	# a text of our own below the progress bar, which the installer is given first, and which then names each step
	# of the setup's log, once. Its exit code is the hook's.
	: >"$root/log"
	rm "$root/target/tmp/debian-late.sh"
	code=0
	# shellcheck disable=SC2086
	"${run[@]}" MOCK_CODE=3 $1 "$root/image/debian-hooks.sh" late || code=$?
	((code == 3))
	[[ $(<"$root/target/tmp/debian-late.sh") == late && $(<"$root/target/tmp/tare-install.sh") == setup ]]
	diff -u <(printf '%s\n' 'debconf-get debian-installer/country' chroot_setup) <(grep -v '^preseed_fetch' "$root/log" | head -n 2)
	grep -Fqx "chroot $root/target env DEBIAN_FRONTEND=noninteractive TARE_COUNTRY=PT sh /tmp/debian-late.sh" "$root/log"
	if grep '^chroot: ' "$root/log" | grep_all -v 'has tare-release.deb'; then
		return 1
	fi
	diff -u <(
		echo "db_x_loadtemplatefile $root/tare.templates tare"
		for text in '' ': Starship prompt (5 of 16)' ': Firefox (6 of 16)'; do
			printf '%s\n' "db_subst tare/progress/setup TEXT Setting up the desktop$text" \
				'db_progress INFO tare/progress/setup'
		done
	) <(grep '^db_' "$root/log")
	[[ $(tail -n 1 "$root/log") == chroot_cleanup ]]
	# An installer that does not take our text shows its own, with the part it leaves to fill in.
	: >"$root/log"
	rm "$root/target/var/log/tare/system.log"
	# shellcheck disable=SC2086
	"${run[@]}" MOCK_LOAD_CODE=1 $1 "$root/image/debian-hooks.sh" late
	diff -u <(
		echo "db_x_loadtemplatefile $root/tare.templates tare"
		for text in '' ': Starship prompt (5 of 16)' ': Firefox (6 of 16)'; do
			printf '%s\n' "db_subst tare/progress/setup TEXT Setting up the desktop$text" \
				"db_subst finish-install/progress/fallback SCRIPT the desktop setup$text" \
				'db_progress INFO finish-install/progress/fallback'
		done
	) <(grep '^db_' "$root/log")
	grep -q '^chroot .* sh /tmp/debian-late.sh$' "$root/log"
	# A text that cannot be shown at all does not stop the install: the script still runs, and its code counts.
	: >"$root/log"
	rm "$root/target/var/log/tare/system.log"
	code=0
	# shellcheck disable=SC2086
	"${run[@]}" MOCK_PROGRESS_CODE=1 MOCK_CODE=4 $1 "$root/image/debian-hooks.sh" late || code=$?
	((code == 4))
	diff -u <(printf '%s\n' 'db_subst tare/progress/setup TEXT Setting up the desktop' \
		'db_progress INFO tare/progress/setup' \
		'db_subst finish-install/progress/fallback SCRIPT the desktop setup' \
		'db_progress INFO finish-install/progress/fallback') <(grep '^db_' "$root/log" | sed -n 2,5p)
	grep -q '^chroot .* sh /tmp/debian-late.sh$' "$root/log"
	[[ $(tail -n 1 "$root/log") == chroot_cleanup ]]
	# The bar. So far the installer's last stage was not one we know, without the part that runs this in it, and
	# its bar was left alone. Where that part is one of its seven, the second, the bar is ours while the setup runs:
	# from nothing to 100, at 5 and then where each step starts (the fifth of 16, the sixth), under the installer's
	# own title. Then the installer has its bar again, of seven steps with one done.
	touch "$root/finish-install.d/"{01first,07preseed,94save-logs,95umount}
	: >"$root/log"
	rm "$root/target/var/log/tare/system.log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" late
	diff -u <(printf '%s\n' 'db_progress START 0 100 finish-install/progress/title' \
		'db_progress INFO tare/progress/setup' 'db_progress SET 28' \
		'db_progress INFO tare/progress/setup' 'db_progress SET 34' \
		'db_progress INFO tare/progress/setup' 'db_progress START 0 7 finish-install/progress/title' \
		'db_progress SET 1') <(grep '^db_progress' "$root/log")
	[[ $(tail -n 1 "$root/log") == chroot_cleanup ]]
	# An installer that does not start our bar keeps its own, and nothing is given back.
	: >"$root/log"
	rm "$root/target/var/log/tare/system.log"
	# shellcheck disable=SC2086
	"${run[@]}" MOCK_PROGRESS_CODE=1 $1 "$root/image/debian-hooks.sh" late
	[[ $(grep -c '^db_progress START' "$root/log") == 1 ]]
	if grep -q '^db_progress SET' "$root/log"; then
		return 1
	fi
	# Nor is a stage without our part in it touched.
	rm "$root/finish-install.d/07preseed"
	: >"$root/log"
	rm "$root/target/var/log/tare/system.log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" late
	if grep -Eq '^db_progress (START|SET)' "$root/log"; then
		return 1
	fi
	rm -r "$root/finish-install.d"
	# Tare's own packages, which debian-late.sh installs. So far the disc had none, as Debian's own image: each was
	# fetched from beside the answers, while the script could still talk to the installer, which preparing the new
	# system ends. The new system has them while the script runs, and not after.
	diff -u <(for name in "${tare_package_names[@]}"; do
		echo "preseed_fetch $name.deb $root/target/tmp/tare-packages/$name.deb"
	done) <(grep '^preseed_fetch' "$root/log")
	[[ $(grep -E '^(preseed_fetch|chroot_setup)' "$root/log" | tail -n 1) == chroot_setup ]]
	grep -Fqx 'chroot: has tare-release.deb, fetched' "$root/log"
	[[ ! -e $root/target/tmp/tare-packages ]]
	# One that cannot be fetched does not stop the install: the log names it, and debian-late.sh still runs, which
	# says at its end what is missing.
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" MOCK_FETCH_FAIL=1 $1 "$root/image/debian-hooks.sh" late
	diff -u <(printf "logger -t tare Tare's package %s.deb could not be fetched from beside the answers\n" \
		"${tare_package_names[@]}") <(grep "^logger .*Tare's package" "$root/log")
	grep -q '^chroot .* sh /tmp/debian-late.sh$' "$root/log"
	if grep -q 'chroot: has tare-release.deb' "$root/log"; then
		return 1
	fi
	[[ ! -e $root/target/tmp/tare-packages ]]
	# The installer image has the setup's downloads on the disc: the new system has them while the script
	# runs, and not after.
	if grep -q downloads "$root/log"; then
		return 1
	fi
	mkdir -p "$root/cdrom/tare/downloads"
	echo index >"$root/cdrom/tare/downloads/index.txt"
	# And Tare's packages: taken from the disc, with nothing fetched.
	mkdir "$root/cdrom/tare/packages"
	echo 'from the disc' >"$root/cdrom/tare/packages/tare-release.deb"
	# So are Mozilla's and GitHub's lists and packages, put where apt keeps its own.
	mkdir -p "$root/cdrom/tare/apt/lists" "$root/cdrom/tare/apt/archives" \
		"$root/target/var/lib/apt/lists" "$root/target/var/cache/apt/archives"
	echo list >"$root/cdrom/tare/apt/lists/packages.mozilla.org_apt_dists_mozilla_InRelease"
	echo deb >"$root/cdrom/tare/apt/archives/firefox_1_amd64.deb"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" late
	grep -Fqx 'chroot: has the downloads' "$root/log"
	[[ ! -e $root/target/tmp/tare-downloads && -e $root/cdrom/tare/downloads/index.txt ]]
	grep -Fqx 'chroot: has tare-release.deb, from the disc' "$root/log"
	[[ ! -e $root/target/tmp/tare-packages && -s $root/cdrom/tare/packages/tare-release.deb ]]
	if grep -q '^preseed_fetch' "$root/log"; then
		return 1
	fi
	[[ $(<"$root/target/var/lib/apt/lists/packages.mozilla.org_apt_dists_mozilla_InRelease") == list ]]
	[[ $(<"$root/target/var/cache/apt/archives/firefox_1_amd64.deb") == deb ]]
	# With the image's package pool, the disc is where apt in the new system reads it while the setup runs, and
	# apt does not mount it itself; then it is unmounted, and apt's settings are as they were.
	mkdir -p "$root/target/etc/apt/apt.conf.d"
	touch "$root/cdrom/tare/pool"
	# apt-cdrom kept the disc's index but not its Release, which is not signed: the Release goes beside it, and the
	# disc's line is trusted only while the setup runs.
	cdrom='Debian%20GNU_Linux%2013%20-%20NETINST_dists_forky'
	# A CD or DVD that the installer has mounted, and that apt in the new system can mount itself.
	echo "/dev/sr0 $root/cdrom iso9660 ro,relatime 0 0" >"$root/mounts"
	printf '%s\n' 0123456789abcdef-2 'Debian GNU/Linux 13 - NETINST' >"$root/install-cd.id"
	mkdir -p "$root/cdrom/dists/forky"
	echo 'Label: tare-disc' >"$root/cdrom/dists/forky/Release"
	echo index >"$root/target/var/lib/apt/lists/${cdrom}_main_binary-amd64_Packages"
	printf '%s\n' '# comment' 'deb cdrom:[Debian GNU/Linux 13 - NETINST]/ forky main' >"$root/target/etc/apt/sources.list"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" late
	diff -u <(printf '%s\n' "mount -o bind $root/cdrom $root/target/media/cdrom" 'chroot: APT::CDROM::NoMount "true";' \
		"umount $root/target/media/cdrom") <(grep -E '^(mount|umount|chroot:)' "$root/log" | grep -Ev 'downloads|tare-release')
	[[ ! -e $root/target/etc/apt/apt.conf.d/00tare-disc ]]
	[[ $(<"$root/target/var/lib/apt/lists/${cdrom}_Release") == 'Label: tare-disc' ]]
	grep -Fqx 'chroot sources: deb [trusted=yes] cdrom:[Debian GNU/Linux 13 - NETINST]/ forky main' "$root/log"
	diff -u <(printf '%s\n' '# comment' 'deb cdrom:[Debian GNU/Linux 13 - NETINST]/ forky main') "$root/target/etc/apt/sources.list"
	# The installer has run Debian's tasksel itself in an install of its packages: it is not run again,
	# and the disc stays where it is.
	if grep -q "tasksel\|^load-install-cd\|^umount $root/cdrom\$" "$root/log"; then
		return 1
	fi
	# A system copied from the image has Tare's packages installed: they are neither copied from the disc nor
	# fetched, and the rest goes to it as ever.
	local hidden="$root/target/etc/apt/apt.conf.d/00tare-install"
	echo 'Dir::Etc::SourceParts "/nonexistent";' >"$hidden"
	for kind in disc none; do
		[[ $kind == disc ]] || rm -r "$root/cdrom/tare/packages"
		: >"$root/log"
		# shellcheck disable=SC2086
		"${run[@]}" $1 "$root/image/debian-hooks.sh" late
		if grep -q 'chroot: has tare-release.deb\|^preseed_fetch' "$root/log"; then
			return 1
		fi
		grep -Fqx 'chroot: has the downloads' "$root/log"
		grep -q '^chroot .* sh /tmp/debian-late.sh$' "$root/log"
		# Debian's tasksel, which the installer does not run then, installs the language's packages: with the image's
		# settings for apt still there, and before this script prepares the new system, which in-target does itself
		# and refuses to do twice. The installer's disc is unmounted meanwhile, for apt in the new system to mount,
		# and is back before the rest reads it.
		diff -u <(printf '%s\n' "umount $root/cdrom" 'in-target sh -c tasksel --new-install' \
			'in-target: tasks only 1, 00tare-install' "load-install-cd $root/target" \
			chroot_setup "chroot $root/target env DEBIAN_FRONTEND=noninteractive TARE_COUNTRY=PT sh /tmp/debian-late.sh") \
			<(grep -E "^(in-target|load-install-cd|umount $root/cdrom\$|chroot_setup|chroot /)" "$root/log")
		if grep -q "The language's packages" "$root/log"; then
			return 1
		fi
	done
	# debian-late.sh takes the file that says so away as it starts. Chosen again in the installer's menu after that, the
	# step takes the system for a copied one still: the file is there as it was, before anything asks for it.
	rm "$hidden"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" late
	[[ $(<"$hidden") == 'Dir::Etc::SourceParts "/nonexistent";' ]]
	grep -Fqx 'in-target: tasks only 1, 00tare-install' "$root/log"
	grep -Fqx 'logger -t tare The last step runs again: the system is one copied from the image, as before' "$root/log"
	grep -q '^chroot .* sh /tmp/debian-late.sh$' "$root/log"
	if grep -q 'chroot: has tare-release.deb\|^preseed_fetch' "$root/log"; then
		return 1
	fi
	# Where that run cannot start, debian-late.sh does not take the file away: put back here, it goes again, as apt in
	# the new system would see no source with it.
	rm "$hidden"
	: >"$root/log"
	code=0
	# shellcheck disable=SC2086
	"${run[@]}" MOCK_CHROOT_CODE=1 $1 "$root/image/debian-hooks.sh" late || code=$?
	((code == 1))
	[[ ! -e $hidden ]]
	grep -Fqx 'logger -t tare Unable to prepare the new system: debian-late.sh did not run' "$root/log"
	# A first run that cannot start leaves it, for the next one.
	echo 'Dir::Etc::SourceParts "/nonexistent";' >"$hidden"
	code=0
	# shellcheck disable=SC2086
	"${run[@]}" MOCK_CHROOT_CODE=1 $1 "$root/image/debian-hooks.sh" late || code=$?
	[[ $code == 1 && -e $hidden ]]
	# A tasksel that fails is said in the log, the disc is back all the same, and the setup still runs, whose exit
	# code is the hook's.
	: >"$root/log"
	code=0
	# shellcheck disable=SC2086
	"${run[@]}" MOCK_TASKS_CODE=1 MOCK_CODE=3 $1 "$root/image/debian-hooks.sh" late || code=$?
	((code == 3))
	grep -Fqx "logger -t tare The language's packages are not installed: tasksel ended with an error" "$root/log"
	diff -u <(printf '%s\n' "load-install-cd $root/target" chroot_setup) \
		<(grep -E '^(load-install-cd|chroot_setup)' "$root/log")
	grep -q '^chroot .* sh /tmp/debian-late.sh$' "$root/log"
	[[ $(tail -n 1 "$root/log") == chroot_cleanup ]]
	# So is a disc that does not come back, which the setup then does without.
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" MOCK_DISC_CODE=1 $1 "$root/image/debian-hooks.sh" late
	grep -Fqx "logger -t tare The installation disc could not be mounted again: the setup goes on without what is on it" "$root/log"
	grep -q '^chroot .* sh /tmp/debian-late.sh$' "$root/log"
	# A disc that is not mounted is not unmounted, nor one that apt does not mount itself, such as a USB stick, which
	# has no such file of the installer's: tasksel runs with the disc where it is.
	for kind in unmounted stick; do
		: >"$root/mounts"
		if [[ $kind == stick ]]; then
			echo "/dev/sda1 $root/cdrom iso9660 ro,relatime 0 0" >"$root/mounts"
			rm "$root/install-cd.id"
		fi
		: >"$root/log"
		# shellcheck disable=SC2086
		"${run[@]}" $1 "$root/image/debian-hooks.sh" late
		grep -Fqx 'in-target sh -c tasksel --new-install' "$root/log"
		if grep -q "^load-install-cd\|^umount $root/cdrom\$" "$root/log"; then
			return 1
		fi
	done
	# The firmware the computer needs. The installer finds it and keeps each package in a folder of its own, from its
	# disc, which has Debian stable's; its software step then installs those files, and that step does not run where
	# the system was copied. The image's pool has Debian testing's of the same names: what the pool has is installed
	# from there, with apt and nothing apt would only recommend, and its file leaves the installer's folder. What the
	# new system has already leaves it too: the installer's older file would go over it. The rest is the installer's
	# own part's, run as its software step runs it. All of it before this script prepares the new system.
	local firmware="$root/cache-firmware" part="$root/pre-pkgsel.d/50install-firmware"
	# shellcheck disable=SC2016 # the stand-in expands its own
	printf '%s\n' '#!/bin/sh' "cd '$firmware' 2>/dev/null || exit 0" 'echo "50install-firmware: $(echo *)" >>"$MOCK_LOG"' \
		'exit "${MOCK_PART_CODE:-0}"' >"$part"
	chmod +x "$part"
	printf '%s\n' 'firmware-amd-graphics 20261019-1' 'firmware-sof-signed 2026.09.2-1' 'gnome 1:51+2' >"$root/cdrom/tare/pool"
	fill_firmware() {
		rm -rf "$firmware"
		mkdir -p "$firmware" "$root/target/var/lib/dpkg/info"
		touch "$firmware/firmware-amd-graphics_20250410-2_all.deb" "$firmware/firmware-realtek_20250410-2_all.deb" \
			"$firmware/firmware-sof-signed_2025.01-1_all.deb" "$firmware/components"
	}
	fill_firmware
	touch "$root/target/var/lib/dpkg/info/firmware-sof-signed.list"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" late
	diff -u <(printf '%s\n' 'apt-install --no-recommends firmware-amd-graphics' \
		'50install-firmware: components firmware-realtek_20250410-2_all.deb' chroot_setup) \
		<(grep -E '^(apt-install|50install-firmware|chroot_setup)' "$root/log")
	grep -Fqx "logger -t tare Firmware from the image's packages: firmware-amd-graphics" "$root/log"
	grep -Fqx "logger -t tare The new system has firmware-sof-signed: the installer's older file of it is not installed over it" "$root/log"
	[[ $(ls "$firmware") == $'components\nfirmware-realtek_20250410-2_all.deb' ]]
	# Several that the pool has go in one run of apt.
	rm "$root/target/var/lib/dpkg/info/firmware-sof-signed.list"
	fill_firmware
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" late
	grep -Fqx 'apt-install --no-recommends firmware-amd-graphics firmware-sof-signed' "$root/log"
	grep -Fqx "logger -t tare Firmware from the image's packages: firmware-amd-graphics firmware-sof-signed" "$root/log"
	grep -Fqx '50install-firmware: components firmware-realtek_20250410-2_all.deb' "$root/log"
	# What apt cannot install from the pool stays the installer's own part's, which is said, and the setup still runs.
	fill_firmware
	: >"$root/log"
	code=0
	# shellcheck disable=SC2086
	"${run[@]}" MOCK_FIRMWARE_CODE=1 MOCK_CODE=3 $1 "$root/image/debian-hooks.sh" late || code=$?
	((code == 3))
	grep -Fqx "logger -t tare Firmware could not be installed from the image's packages: the installer's own files are installed in their place (firmware-amd-graphics firmware-sof-signed)" "$root/log"
	grep -Fqx '50install-firmware: components firmware-amd-graphics_20250410-2_all.deb firmware-realtek_20250410-2_all.deb firmware-sof-signed_2025.01-1_all.deb' "$root/log"
	grep -q '^chroot .* sh /tmp/debian-late.sh$' "$root/log"
	# So does it where the installer's own part fails, or where the installer has none.
	fill_firmware
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" MOCK_PART_CODE=1 $1 "$root/image/debian-hooks.sh" late
	grep -Fqx "logger -t tare The installer's firmware step ended with an error: firmware that the computer needs may be missing" "$root/log"
	grep -q '^chroot .* sh /tmp/debian-late.sh$' "$root/log"
	chmod -x "$part"
	fill_firmware
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" late
	grep -Fqx 'apt-install --no-recommends firmware-amd-graphics firmware-sof-signed' "$root/log"
	grep -Fqx "logger -t tare The installer has no firmware step: firmware that the computer needs may be missing (firmware-realtek)" "$root/log"
	if grep -q '^50install-firmware' "$root/log"; then
		return 1
	fi
	chmod +x "$part"
	# A computer that needs none: apt is not run for it.
	rm -r "$firmware"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" late
	if grep -q '^apt-install\|[Ff]irmware' "$root/log"; then
		return 1
	fi
	# Where the installer installed the packages itself, its software step has done all of this: "packages", below.
	fill_firmware
	rm "$hidden" "$root/tare.image-conf"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" late
	if grep -q '^apt-install\|^50install-firmware' "$root/log"; then
		return 1
	fi
	[[ $(find "$firmware" -type f | wc -l) == 4 && ! -e $hidden ]]
	touch "$hidden"
	rm -r "$firmware" "$part"
	rm -r "$root/cdrom" "$root/target/etc/apt/sources.list" "$hidden"
	# Sources: once the installer has turned the disc's line off and said so, its sources.list names no source any
	# more, and goes: apt asks for that file to be modernized whatever is in it, comments alone too. Debian's
	# sources are in debian.sources, where debian-late.sh wrote them, and stay as they are.
	local list="$root/target/etc/apt/sources.list" sources="$root/target/etc/apt/sources.list.d/debian.sources" line
	mkdir -p "${sources%/*}"
	echo ours >"$sources"
	printf '%s\n' '#deb cdrom:[Debian GNU/Linux 13 - NETINST]/ forky main' '' \
		'# This system was installed using removable media.' '  # and a comment after spaces' >"$list"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" sources
	[[ ! -e $list && $(<"$sources") == ours && $(ls "${sources%/*}") == debian.sources ]]
	grep -q "^logger -t tare The installer's sources.list names no source any more: removed" "$root/log"
	# A sources.list that still names a source is left as it is, and the install goes on: a mirror, as the
	# installer writes it from Debian's own image, or a disc still on.
	for line in 'deb http://deb.debian.org/debian/ forky main' 'deb-src http://deb.debian.org/debian/ forky main' \
		'deb cdrom:[Debian GNU/Linux 13 - NETINST]/ forky main' '	deb [trusted=yes] file:/media forky main'; do
		printf '%s\n' '# comment' "$line" '' >"$list"
		# shellcheck disable=SC2086
		"${run[@]}" $1 "$root/image/debian-hooks.sh" sources
		[[ $(sed -n 2p "$list") == "$line" && $(<"$sources") == ours ]]
	done
	# And with no sources.list there is nothing to do.
	rm "$list"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" sources
	[[ ! -e $list && $(<"$sources") == ours ]]
	rm -r "$root/target/etc"
	# The initramfs: each run of apt that has something for it builds it anew, a quarter of a minute each, and the
	# install has several. From "packages" on, the new system's own switch has them build nothing, and "initramfs"
	# turns it on again, as the file was, and builds the one that has all of it.
	mkdir -p "${switch%/*}"
	printf '%s\n' '# update_initramfs [ yes | all | no ]' '' 'update_initramfs=yes' '' 'backup_initramfs=no' >"$switch"
	cp "$switch" "$root/switch"
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" packages
	diff -u <(sed 's/^update_initramfs=yes$/update_initramfs=no/' "$root/switch") "$switch"
	[[ -e $held ]]
	grep -q '^logger -t tare The initramfs is not built again until the end' "$root/log"
	# Asked again, as when the installer's software step is run a second time, it stays off and is still ours to
	# turn on.
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" packages
	grep -Fqx 'update_initramfs=no' "$switch"
	[[ -e $held ]]
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" initramfs
	cmp "$root/switch" "$switch"
	[[ ! -e $held ]]
	diff -u <(printf '%s\n' 'in-target update-initramfs -u -k all' 'in-target: update_initramfs=yes') \
		<(grep '^in-target' "$root/log")
	grep -q '^logger -t tare The initramfs is built, once for the whole install' "$root/log"
	# One that cannot be built is said in the log, and the part fails: the switch is on again all the same, so that
	# the new system builds its own from then on.
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" packages
	: >"$root/log"
	code=0
	# shellcheck disable=SC2086
	"${run[@]}" MOCK_BUILD_CODE=1 $1 "$root/image/debian-hooks.sh" initramfs || code=$?
	[[ $code == 1 && ! -e $held ]]
	cmp "$root/switch" "$switch"
	grep -Fqx "logger -t tare The initramfs could not be built: the system starts from the one it had, the installer's own with the kernel or the system image's, without what the install added to it" "$root/log"
	# A switch that "packages" did not turn off is not ours to turn on, and nothing is built: one that is on, one
	# that is set another way, and a system with no such file, which builds its initramfs with another tool.
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" initramfs
	if grep -q '^in-target' "$root/log"; then
		return 1
	fi
	sed -i 's/^update_initramfs=yes$/update_initramfs=all/' "$switch"
	cp "$switch" "$root/switch"
	for kind in all none; do
		[[ $kind == all ]] || rm "$switch"
		: >"$root/log"
		# shellcheck disable=SC2086
		"${run[@]}" $1 "$root/image/debian-hooks.sh" packages
		# shellcheck disable=SC2086
		"${run[@]}" $1 "$root/image/debian-hooks.sh" initramfs
		[[ ! -e $held ]]
		if grep -q '^in-target\|The initramfs' "$root/log"; then
			return 1
		fi
		[[ $kind == none ]] || cmp "$root/switch" "$switch"
	done
	[[ ! -e $switch ]]
	# The firmware, where the installer installs the packages: its software step runs "packages" before its own
	# firmware part, and the pool's firmware goes in there, once the initramfs is held. The installer's part then
	# finds the files of the rest, and is not run from here.
	mkdir -p "$root/cdrom/tare" "${switch%/*}" "$root/pre-pkgsel.d"
	printf '%s\n' 'firmware-amd-graphics 20261019-1' 'firmware-sof-signed 2026.09.2-1' >"$root/cdrom/tare/pool"
	# shellcheck disable=SC2016
	printf '%s\n' '#!/bin/sh' 'echo "50install-firmware: run" >>"$MOCK_LOG"' >"$part"
	chmod +x "$part"
	echo 'update_initramfs=yes' >"$switch"
	fill_firmware
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" packages
	diff -u <(printf '%s\n' 'logger -t tare The initramfs is not built again until the end of the install, once and with all of it' \
		'apt-install --no-recommends firmware-amd-graphics firmware-sof-signed' \
		"logger -t tare Firmware from the image's packages: firmware-amd-graphics firmware-sof-signed") \
		<(grep -E '^(apt-install|50install-firmware|logger -t tare (The initramfs|Firmware))' "$root/log")
	[[ $(ls "$firmware") == $'components\nfirmware-realtek_20250410-2_all.deb' ]]
	# Debian's own image has no pool: all of it is the installer's.
	rm -r "$root/cdrom"
	fill_firmware
	: >"$root/log"
	# shellcheck disable=SC2086
	"${run[@]}" $1 "$root/image/debian-hooks.sh" packages
	if grep -q '^apt-install\|^50install-firmware\|Firmware' "$root/log"; then
		return 1
	fi
	[[ $(find "$firmware" -type f | wc -l) == 4 ]]
	unset -f fill_firmware
	rm -r "$firmware" "$part" "$held"
	rm -r "$root/target/etc"
	# Key: on a computer with a graphics card of NVIDIA's and Secure Boot on, the key that DKMS would sign NVIDIA's
	# driver with is made in the new system, the way DKMS makes it, and the firmware is asked to take it at the next
	# start, with a code of four digits that the installer shows. The code is lined up to be shown before the firmware
	# is asked, and the installer keeps it no longer than it shows it. shim's screen is told to wait. Nothing that is
	# run in the new system has the installer's answers to read, or its descriptor to answer on.
	local dkms="$root/target/var/lib/dkms" asked shown
	local -r in_system="chroot $root/target env LC_ALL=C"
	# card [MAKER KIND]...: the computer's PCI devices.
	card() {
		rm -rf "$root/pci"
		mkdir -p "$root/pci"
		while (($#)); do
			mkdir "$root/pci/0000:0$#:00.0"
			echo "$1" >"$root/pci/0000:0$#:00.0/vendor"
			echo "$2" >"$root/pci/0000:0$#:00.0/class"
			shift 2
		done
	}
	# key [VARIABLE=VALUE]...: the step, on a computer whose firmware does not know the key, with those set. It ends
	# well whatever happens, and nothing it runs in the new system can read the installer's answers or answer it.
	key() {
		: >"$root/log"
		# shellcheck disable=SC2086
		"${run[@]}" "$@" $shell "$root/image/debian-hooks.sh" key <"$root/questions" 3>"$root/answered"
		if grep -q '^chroot: ' "$root/log"; then return 1; fi
		[[ ! -s $root/answered ]]
	}
	local shell=$1
	asked=$(printf '%s\n' "$in_system mokutil --test-key /var/lib/dkms/mok.pub" \
		"chroot $root/target sh -c tr -dc 1-9 </dev/urandom | head -c 4" \
		"db_x_loadtemplatefile $root/tare.templates.key tare" 'db_subst tare/driver-key CODE 4821' \
		'db_input critical tare/driver-key' "$in_system mokutil --import /var/lib/dkms/mok.pub" \
		'mokutil: given 4821 4821' "$in_system mokutil --timeout -1")
	shown=$(printf '%s\n' chroot_cleanup db_go 'db_subst tare/driver-key CODE ')
	card 0x8086 0x030000 0x10de 0x030000
	echo 'not enrolled' >"$root/key-state"
	rm -rf "$dkms" "$root/tare.driver-key"
	key
	diff -u <(printf '%s\n' chroot_setup "$in_system mokutil --sb-state" \
		"$in_system openssl req -new -x509 -nodes -days 36500 -subj /CN=DKMS module signing key -newkey rsa:2048 -keyout /var/lib/dkms/mok.key -addext extendedKeyUsage=codeSigning -outform DER -out /var/lib/dkms/mok.pub" \
		"$asked" "logger -t tare The firmware was asked to take the key of NVIDIA's driver at the next start: the code is shown" \
		"$shown") "$root/log"
	[[ $(<"$dkms/mok.key") == key && $(<"$dkms/mok.pub") == certificate ]]
	# What the installer shows has the code as its title, and says what to choose on shim's screen.
	# shellcheck disable=SC2016 # the installer fills CODE in
	diff -u <(printf '%s\n' 'Template: tare/driver-key' 'Type: note' 'Description: Write down this code: ${CODE}') \
		<(head -n 3 "$root/tare.templates.key")
	grep -Fq 'Choose "Enroll MOK", "Continue" and "Yes" there, type the code and press Enter, and choose "Reboot".' "$root/tare.templates.key"
	grep -Fq '"Continue boot", the first line of that screen, leaves the key out' "$root/tare.templates.key"
	if grep -v '^Template: \|^Type: \|^Description: \|^ ' "$root/tare.templates.key"; then return 1; fi
	# The code stays in the installer's memory, for its owner alone: run again from the installer's menu, the step
	# finds the firmware asked already, and shows that code again, which it marks as not seen for that.
	[[ $(<"$root/tare.driver-key") == 4821 && $(stat -c %a "$root/tare.driver-key") == 600 ]]
	key MOCK_DIGITS=9999
	diff -u <(printf '%s\n' chroot_setup "$in_system mokutil --sb-state" "$in_system mokutil --test-key /var/lib/dkms/mok.pub" \
		"db_x_loadtemplatefile $root/tare.templates.key tare" 'db_subst tare/driver-key CODE 4821' \
		'db_fset tare/driver-key seen false' 'db_input critical tare/driver-key' \
		"logger -t tare The firmware has the key of NVIDIA's driver to take at the next start already: the code is shown again" \
		"$shown") "$root/log"
	# Without that code, nothing is shown, and the log says so. Nor where the firmware knows the key.
	rm "$root/tare.driver-key"
	key
	diff -u <(printf '%s\n' chroot_setup "$in_system mokutil --sb-state" "$in_system mokutil --test-key /var/lib/dkms/mok.pub" \
		"logger -t tare The firmware was asked to take the key of NVIDIA's driver before, with a code that is not known here: nothing is shown" \
		chroot_cleanup) "$root/log"
	for kind in 'already enrolled' 'already in db'; do
		echo "$kind" >"$root/key-state"
		key
		[[ $(grep -c '' "$root/log") == 5 ]]
		grep -Fqx "logger -t tare The firmware knows the key of NVIDIA's driver already: nothing to ask" "$root/log"
	done
	echo 'a stranger to it' >"$root/key-state"
	key
	[[ $(grep -c '' "$root/log") == 5 ]]
	grep -Fqx "logger -t tare mokutil does not say whether the firmware knows the key of NVIDIA's driver, so it is not asked: /var/lib/dkms/mok.pub is a stranger to it" "$root/log"
	# A key that is there already is the one handed over: DKMS, or an install before this one, made it. A card for
	# a laptop's second screen driver (0302) counts, and so does the answer that says there is a card, which is how
	# the install test runs this in a virtual machine.
	echo 'not enrolled' >"$root/key-state"
	card 0x10de 0x030200
	key
	diff -u <(printf '%s\n' chroot_setup "$in_system mokutil --sb-state" "$asked" \
		"logger -t tare The firmware was asked to take the key of NVIDIA's driver at the next start: the code is shown" \
		"$shown") "$root/log"
	echo 'not enrolled' >"$root/key-state"
	rm "$root/tare.driver-key"
	card
	key MOCK_CARD=true
	diff -u <(printf '%s\n' 'debconf-get tare/nvidia-card' chroot_setup "$in_system mokutil --sb-state" "$asked" \
		"logger -t tare The firmware was asked to take the key of NVIDIA's driver at the next start: the code is shown" \
		"$shown") "$root/log"
	# No card of NVIDIA's: another maker's card, a sound device of NVIDIA's, an answer that says no, or no device
	# at all. Nothing is looked at in the new system, and no key is made.
	echo 'not enrolled' >"$root/key-state"
	rm -r "$dkms" "$root/tare.driver-key" "$root/tare.templates.key"
	card 0x8086 0x030000 0x10de 0x040300
	for kind in '' false; do
		key MOCK_CARD=$kind
		diff -u <(printf '%s\n' 'debconf-get tare/nvidia-card' \
			"logger -t tare No graphics card of NVIDIA's: the firmware is not asked to take a driver's key") "$root/log"
	done
	card
	key
	[[ $(sed -n '$p' "$root/log") == "logger -t tare No graphics card of NVIDIA's: the firmware is not asked to take a driver's key" ]]
	[[ ! -e $dkms && ! -e $root/tare.templates.key ]]
	# Without Secure Boot, and on a computer without UEFI, the driver needs no key: none is made.
	card 0x10de 0x030000
	for kind in 'SecureBoot disabled' 'EFI variables are not supported on this system'; do
		key MOCK_SECURE_BOOT="$kind"
		diff -u <(printf '%s\n' chroot_setup "$in_system mokutil --sb-state" \
			"logger -t tare Secure Boot is not on: NVIDIA's driver needs no key enrolled on this computer" chroot_cleanup) "$root/log"
	done
	[[ ! -e $dkms/mok.key ]]
	# Each thing that goes wrong is one line in the installer's log, the firmware is not asked, and the install goes
	# on. No key, where openssl makes none; no code; a new system that cannot be prepared.
	key MOCK_NO_OPENSSL=1
	[[ $(sed -n '$p' "$root/log") == chroot_cleanup && $(grep -c '^logger' "$root/log") == 1 ]]
	grep -Fqx "logger -t tare The key of NVIDIA's driver could not be made, with openssl in the new system: the firmware is not asked to take it" "$root/log"
	for kind in 12 12345 4021 abcd ''; do
		key MOCK_DIGITS=$kind
		[[ $(sed -n '$p' "$root/log") == chroot_cleanup && $(grep -c '^logger' "$root/log") == 1 ]]
		grep -Fqx "logger -t tare No code could be made: the firmware is not asked to take the key of NVIDIA's driver" "$root/log"
		if grep -q 'mokutil --import\|^db_' "$root/log"; then return 1; fi
	done
	key MOCK_CHROOT_CODE=1
	diff -u <(printf '%s\n' chroot_setup \
		"logger -t tare Unable to prepare the new system: the firmware is not asked to take the key of NVIDIA's driver") "$root/log"
	# An installer that does not take the text, or does not show it, as where the answers given beforehand say that
	# it was seen: nobody would have the code, so the firmware is not asked, and the installer does not keep the code.
	key MOCK_LOAD_CODE=1
	grep -Fqx "logger -t tare The installer did not take the text that shows the code: the firmware is not asked to take the key of NVIDIA's driver" "$root/log"
	if grep -q 'mokutil --import\|^db_input\|^db_go' "$root/log"; then return 1; fi
	[[ $(sed -n '$p' "$root/log") == logger* && $(grep -c '^logger' "$root/log") == 1 ]]
	key MOCK_INPUT_CODE=30
	grep -Fqx "logger -t tare The installer does not show the code, as where the answers given beforehand say it was seen: the firmware is not asked to take the key of NVIDIA's driver" "$root/log"
	if grep -q 'mokutil --import\|^db_go' "$root/log"; then return 1; fi
	[[ $(grep '^db_subst' "$root/log" | sed -n '$p') == 'db_subst tare/driver-key CODE ' && $(grep -c '^logger' "$root/log") == 1 ]]
	# mokutil does not take the key: the code is not shown, and the log has what mokutil said.
	key MOCK_NO_IMPORT=1
	diff -u <(printf '%s\n' 'mokutil: given 4821 4821' db_clear 'db_subst tare/driver-key CODE ' chroot_cleanup \
		"logger -t tare mokutil did not take the key of NVIDIA's driver: Failed to enroll new keys") \
		<(sed -n '/^mokutil: given/,$p' "$root/log")
	[[ ! -e $root/tare.driver-key ]]
	# shim's screen that cannot be told to wait goes after ten seconds: the code is shown all the same.
	key MOCK_TIMEOUT_CODE=1
	diff -u <(printf '%s\n' "logger -t tare The firmware was asked to take the key of NVIDIA's driver at the next start, on a screen that goes after ten seconds, as mokutil did not take the wait: the code is shown" \
		"$shown") <(sed -n '/^logger/,$p' "$root/log")
	# With no installer to talk to, there is nobody to show a code to.
	echo 'not enrolled' >"$root/key-state"
	key DEBIAN_HAS_FRONTEND=
	diff -u <(echo "logger -t tare No installer to show a code: the firmware is not asked to take the key of NVIDIA's driver") "$root/log"
	unset -f card key
	rm -r "$root/pci" "$root/target/var/lib" "$root/key-state" "$root/answered"
}

# The answers for the Debian installer, and the scripts they run in it and at its end.
test_debian_install() {
	local root="$test_dir/debian-install" output boot_line early file country given catalogs catalog code name packages
	mkdir -p "$root/bin"
	# This machine's debconf checks the answers, but for the one that marks a question of the installer as seen:
	# it does not have that question.
	if command -v debconf-set-selections >/dev/null; then
		debconf-set-selections -c <(grep -v '^d-i localechooser/preferred-locale seen ' installers/debian-preseed.cfg)
	fi
	# The installer image has the setup's three files in /tare; otherwise the installer fetches them
	# there from beside the answers. Either way debian-hooks.sh early runs then, and debian-hooks.sh late at the end.
	early=$(sed -n 's#^d-i preseed/early_command string ##p' installers/debian-preseed.cfg)
	early=${early//\/tare/$root/image}
	mkdir -p "$root/image" "$root/late-bin"
	# shellcheck disable=SC2016 # the stand-ins expand their own arguments
	printf '%s\n' '#!/bin/sh' 'echo "preseed_fetch $1" >>"$MOCK_LOG"' \
		'echo "echo \"$1 \$*\" >>\"\$MOCK_LOG\"" >"$2"' >"$root/late-bin/preseed_fetch"
	chmod +x "$root/late-bin/preseed_fetch"
	for file in debian-hooks.sh debian-late.sh install.sh; do
		# shellcheck disable=SC2016
		echo 'echo "image $*" >>"$MOCK_LOG"' >"$root/image/$file"
	done
	PATH="$root/late-bin:$PATH" MOCK_LOG="$root/log" sh -c "$early"
	[[ $(<"$root/log") == 'image early' ]]
	rm -r "$root/image" "$root/log"
	PATH="$root/late-bin:$PATH" MOCK_LOG="$root/log" sh -c "$early"
	diff -u <(printf '%s\n' 'preseed_fetch debian-hooks.sh' 'preseed_fetch debian-late.sh' 'preseed_fetch install.sh' \
		'debian-hooks.sh early') "$root/log"
	rm -r "$root/image" "$root/log"
	grep -Fqx 'd-i preseed/late_command string sh /tare/debian-hooks.sh late' installers/debian-preseed.cfg
	# The installer's last screen says that the install is complete and that the installation media is to come
	# out: the answers do not mark it as seen, so the installer waits there and does not restart by itself.
	if grep -q '^d-i finish-install/reboot_in_progress ' installers/debian-preseed.cfg; then return 1; fi
	# Once the network is set up, before partitioning: Tare's image turns the mirror off. With Debian's own
	# image and no network at all, the install goes on without the mirror and does not ask.
	grep -Fqx 'd-i partman/early_command string sh /tare/debian-hooks.sh network' installers/debian-preseed.cfg
	grep -Fqx 'd-i apt-setup/no_mirror boolean true' installers/debian-preseed.cfg
	# The language, the country, the keyboard and the time zone are asked: the answers name none of them, and
	# hide the question about a language with no locale for the country.
	if grep -Eq '^d-i (debian-installer/(language|country|locale)|keyboard-configuration/|time/zone) ' installers/debian-preseed.cfg; then
		return 1
	fi
	grep -Fqx 'd-i localechooser/preferred-locale seen true' installers/debian-preseed.cfg
	test_debian_hooks sh
	! command -v busybox >/dev/null || test_debian_hooks 'busybox sh'
	# Read from the image before the network starts, the answers say the domain too.
	grep -Fqx 'd-i netcfg/get_domain string lan' installers/debian-preseed.cfg
	# The README gives the same boot line as the answers.
	boot_line=$(sed -n 's/^#   \(auto=true .*\)/\1/p' installers/debian-preseed.cfg)
	[[ $boot_line == *'/releases/latest/download/debian-preseed.cfg' ]]
	grep -Fqx "$boot_line" README.md
	# gnome brings two apps left out, Evolution and Tweaks. gnome-core brings apps that are kept, Orca and Weather among
	# them, one of them not installed, GNOME's wallpapers, which are left out too, a choice among browsers and a virtual
	# package. Only the installed ones it keeps are marked, with the emoji font and malcontent, which Settings needs to
	# list the apps; what is installed of the ones left out goes: Firefox ESR, the wallpapers and Parental Controls.
	cat >"$root/bin/mock" <<'EOF'
#!/usr/bin/env bash
printf '%s %s\n' "${0##*/}" "$*" >>"$MOCK_LOG"
case ${0##*/} in
apt-cache)
	case $* in
	'showpkg x-terminal-emulator') printf '%s\n' 'Package: x-terminal-emulator' 'Reverse Provides: ' 'alacritty 1 (= )' \
		'ptyxis 1 (= )' 'xterm 1 (= )' '' && exit ;;
	'showpkg x-www-browser') printf '%s\n' 'Reverse Provides: ' 'firefox-esr 1 (= )' 'chromium 1 (= )' && exit ;;
	'showpkg gnome-www-browser') printf '%s\n' 'Reverse Provides: ' 'epiphany-browser 1 (= )' 'chromium 1 (= )' && exit ;;
	esac
	[[ $* != 'depends gnome gnome-core' ]] || printf '%s\n' gnome '  Depends: gnome-core' '  Depends: evolution' \
		'  Depends: file-roller' '  Depends: gnome-tweaks' '  Depends: nautilus' '  Recommends: wsdd'
	printf '%s\n' gnome-core '  Depends: gnome-shell' '  Depends: orca' '  Depends: gnome-weather' \
		'  Depends: gnome-connections' '  Depends: nautilus' '  Depends: gnome-backgrounds' '  Suggests: gnome-boxes' \
		' |Recommends: firefox-esr' \
		' |Recommends: firefox' '  Recommends: <gnome-www-browser>' '    firefox-esr'
	;;
# apt fails every time while MOCK_APT_FAIL is 1, and otherwise where it is asked for what MOCK_APT_FAIL names. Where
# MOCK_APT names the real apt-get, that one is asked for Tare's packages, as far as downloading: what it says is in
# the file MOCK_APT_SAID.
apt-get)
	# Whether GitHub's source is there as Tare's packages are installed, and with which keys.
	[[ $* != 'install -y -q '*/tare-release.deb* || ! -e ${MOCK_LOG%/*}/fs/etc/apt/sources.list.d/github-cli.sources ]] ||
		echo "apt-get: GitHub's source is there, with" "$(ls "${MOCK_LOG%/*}/fs/etc/apt/keyrings" | tr '\n' ' ')" >>"$MOCK_LOG"
	if [[ -n ${MOCK_APT:-} && $* == 'install -y -q '*/tare-release.deb* ]]; then
		exec "$MOCK_APT" --download-only "$@" >"$MOCK_APT_SAID" 2>&1
	fi
	[[ ${MOCK_APT_FAIL:-} != 1 && " $* " != *"${MOCK_APT_FAIL:-not asked for}"* ]]
	;;
dpkg-query) [[ " $MOCK_INSTALLED " != *" ${!#} "* ]] || echo 'ii ' ;;
locale) printf '%s\n' C ${MOCK_LOCALES:-} ;;
dpkg) echo amd64 ;;
# Serves a key for each maker but the one MOCK_NO_KEY names; gpg reads its maker's fingerprint, or MOCK_FINGERPRINT.
apt-helper) [[ $2 != *"${MOCK_NO_KEY:-none}"* ]] && echo "key from $2" >"$3" ;;
gpg)
	fingerprint=BC528686B50D79E339D3721CEB3E94ADBE1229CF
	! grep -q claude "${!#}" || fingerprint=31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE
	! grep -qs github "${!#}" || fingerprint=7F38BBB59D064DBCB3D84D725612B36462313325
	echo "fpr:::::::::${MOCK_FINGERPRINT:-$fingerprint}:"
	;;
debconf-set-selections) cat >>"$MOCK_LOG" ;;
esac
EOF
	chmod +x "$root/bin/mock"
	mkdir -p "$root/fs/usr/lib/apt"
	ln -s ../../../../bin/mock "$root/fs/usr/lib/apt/apt-helper"
	for command in apt-cache dpkg-query apt-mark apt-get update-locale locale locale-gen systemctl dpkg gpg \
		debconf-set-selections dconf; do
		ln -s mock "$root/bin/$command"
	done
	# tare-sources is one of its own, so that this computer's is never run.
	# It logs its call with those of the two sources that are there by then: a pattern that nothing matches stays.
	# shellcheck disable=SC2016
	printf '%s\n' '#!/bin/sh' 'cd "${0%/bin/*}/fs/etc/apt/sources.list.d" || exit 1' \
		'echo "tare-sources $* with" claude-desktop.sources* vscode.sources* >>"$MOCK_LOG"' \
		'exit "${MOCK_REFRESH_FAIL:-0}"' >"$root/bin/tare-sources"
	chmod +x "$root/bin/tare-sources"
	# Its system paths move into the test folder. install.sh is a stand-in that records that it ran, the folder of
	# downloads it was given, and the file and the shell it was run as, and ends with the code MOCK_FAIL. It also
	# records that it was told to leave apt's lists alone, and that the other sources were still hidden from apt.
	mkdir -p "$root/fs/tmp" "$root/fs/etc/systemd/system"
	# shellcheck disable=SC2016
	printf '%s\n' 'echo "install.sh${TARE_DOWNLOADS:+ with $TARE_DOWNLOADS}" >>"$MOCK_LOG"' \
		'echo "setup: ${BASH_VERSION:+bash }$0" >>"$MOCK_LOG"' \
		'[[ -z ${TARE_NO_UPDATE:-} ]] || echo "TARE_NO_UPDATE=$TARE_NO_UPDATE" >>"$MOCK_LOG"' \
		'[[ ! -e ${0%/tmp/*}/etc/apt/apt.conf.d/00tare-install ]] || echo "sources hidden" >>"$MOCK_LOG"' \
		'exit "${MOCK_FAIL:-0}"' >"$root/fs/tmp/tare-install.sh"
	mkdir -p "$root/fs/etc/apt/preferences.d" "$root/fs/etc/apt/sources.list.d" "$root/fs/etc/default" "$root/fs/usr/share/i18n"
	echo 'LANG="en_US.UTF-8"' >"$root/fs/etc/default/locale"
	printf '%s\n' '# Debian has these' 'ca_ES.UTF-8 UTF-8' 'ca_ES@valencia UTF-8' 'en_US.UTF-8 UTF-8' 'es_ES.UTF-8 UTF-8' \
		'fr_BE.UTF-8 UTF-8' 'hi_IN UTF-8' 'nl_BE.UTF-8 UTF-8' 'pt_PT ISO-8859-1' 'pt_PT.UTF-8 UTF-8' >"$root/fs/usr/share/i18n/SUPPORTED"
	late_script() {
		sed -E "s#(/usr/local/|/usr/share/i18n/|/usr/lib/apt/|/etc/systemd/|/etc/apt/|/etc/dconf/|/usr/share/gdm/|/etc/default/|/etc/locale.gen|/etc/os-release|/etc/skel|/etc/passwd|/var/log/|/var/lib/|/tmp/|/usr/share/swcatalog|/usr/libexec/|/usr/sbin/|/etc/ssl/|/sys/firmware/|/boot/efi/)#$root/fs\\1#g" \
			installers/debian-late.sh >"$root/late.sh"
		cp "$root/setup-stand-in" "$root/fs/tmp/tare-install.sh"
		: >"$root/log"
	}
	mv "$root/fs/tmp/tare-install.sh" "$root/setup-stand-in"
	# Asked by the installer before it installs the software: what gnome and gnome-core ask for, each once, without
	# the two, the apps left out (Firefox ESR among them, and so the whole choice of browsers: the setup installs
	# Mozilla's Firefox), a virtual package and a suggestion, then the three that stay whatever becomes of the apps
	# that bring them. Orca and GNOME's own small apps are in the list: Tare has them. The apps left out are
	# pinned out while apt tries the list and the installer installs it, and so is every other terminal and
	# graphical browser, each once: none comes with a package that recommends any.
	late_script
	output=$(PATH="$root/bin:$PATH" MOCK_LOG="$root/log" sh "$root/late.sh" packages)
	[[ $output == 'file-roller nautilus wsdd gnome-shell orca gnome-weather gnome-connections fonts-noto-color-emoji geoclue-2.0 malcontent' ]]
	grep -Fqx "apt-get -s -q -y install task-desktop task-gnome-desktop $output" "$root/log"
	output=$(<"$root/fs/etc/apt/preferences.d/tare-installer.pref")
	[[ $output == $'Package: gnome gnome-core evolution evolution-plugins gnome-tweaks firefox-esr epiphany-browser alacritty gnome-backgrounds malcontent-gui gnome-software gnome-software-common gnome-software-plugin-deb gnome-software-plugin-flatpak gnome-software-plugin-fwupd xterm chromium konqueror\nPin: release *\nPin-Priority: -1' ]]
	# A list that apt cannot install is no list, and leaves no pin: the installer then installs all of GNOME.
	if output=$(PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_APT_FAIL=1 sh "$root/late.sh" packages); then
		return 1
	fi
	[[ -z $output && ! -e $root/fs/etc/apt/preferences.d/tare-installer.pref && -e $root/late.sh ]]
	# Tare's own packages are in /tmp, as debian-hooks.sh leaves them: the ones this tree builds, each under its name
	# alone, for the Debian the system is.
	build_packages
	packages="$root/fs/tmp/tare-packages"
	mkdir "$packages"
	for name in "${tare_package_names[@]}"; do
		cp "$test_dir/packages/${name}"_*.deb "$packages/$name.deb"
	done
	echo 'VERSION_CODENAME=forky' >"$root/fs/etc/os-release"
	# At the end the pin goes. English in Portugal: the formats are Portugal's, and its locale is made when it is
	# missing.
	echo pin >"$root/fs/etc/apt/preferences.d/tare-installer.pref"
	# The first account was made before Tare's packages, with Debian's picture; another has chosen its own.
	mkdir -p "$root/fs/etc/skel" "$root/homes/"{first,chosen,none}
	echo "Tare's" >"$root/fs/etc/skel/.face"
	echo "Debian's" | tee "$root/fs/etc/skel-face.debian" >"$root/homes/first/.face"
	echo 'their own' >"$root/homes/chosen/.face"
	for name in first chosen none; do
		echo "$name:x:$(id -u):$(id -g):$name:$root/homes/$name:/bin/bash"
	done >"$root/fs/etc/passwd"
	late_script
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED='gnome-shell orca gnome-connections firefox-esr gnome-backgrounds malcontent malcontent-gui fonts-noto-color-emoji' \
		TARE_COUNTRY=PT sh "$root/late.sh"
	[[ ! -e $root/fs/etc/apt/preferences.d/tare-installer.pref ]]
	# Debian's picture became Tare's, the chosen one stayed, and an account with none got none.
	[[ ! -L $root/homes/first/.face && $(<"$root/homes/first/.face") == "Tare's" ]]
	[[ ! -L $root/homes/chosen/.face && $(<"$root/homes/chosen/.face") == 'their own' ]]
	[[ -z $(ls -A "$root/homes/none") ]]
	grep -Fqx 'apt-mark manual fonts-noto-color-emoji malcontent gnome-shell orca gnome-connections' "$root/log"
	grep -Fqx 'apt-get purge -y firefox-esr gnome-backgrounds malcontent-gui' "$root/log"
	grep -Fqx 'apt-get autoremove --purge -y' "$root/log"
	[[ $(<"$root/fs/etc/locale.gen") == 'pt_PT.UTF-8 UTF-8' ]]
	grep -Fqx 'locale-gen ' "$root/log"
	grep -Fqx "update-locale LC_NUMERIC=pt_PT.UTF-8 LC_TIME=pt_PT.UTF-8 LC_MONETARY=pt_PT.UTF-8 LC_PAPER=pt_PT.UTF-8 $(
	)LC_MEASUREMENT=pt_PT.UTF-8 LC_NAME=pt_PT.UTF-8 LC_ADDRESS=pt_PT.UTF-8 LC_TELEPHONE=pt_PT.UTF-8" "$root/log"
	# The setup runs as root here, for every user, so nothing waits for a login: the file the installer brought, read
	# by bash.
	grep -Fqx install.sh "$root/log"
	grep -Fqx "setup: bash $root/fs/tmp/tare-install.sh" "$root/log"
	# Before it, Tare's fourteen packages are installed from their files, with one run of apt, which takes what they depend
	# on from the sources the installer left: no list is updated first, so no address is tried.
	grep -Eqx "apt-get install -y -q (-o [^ ]+ )*$(printf "$packages/%s.deb " "${tare_package_names[@]}" | sed 's/ $//')" "$root/log"
	[[ $(grep -n '^apt-get install .*tare-release.deb\|^install.sh' "$root/log" | head -n 1) == *tare-release.deb* ]]
	# They are the same fourteen, in the same order, in the four places that name them: here, in the hook that fetches
	# them where the disc has none, in the image's build, and in the install test, for the tree's.
	name=$(sed -n 's/^install_packages \(tare-.*\)$/\1/p' installers/debian-late.sh)
	[[ $name == "${tare_package_names[*]}" ]]
	((${#tare_package_names[@]} == 14))
	[[ $(sed -n "s/^tare_packages='\(.*\)'\$/\1/p" installers/debian-hooks.sh) == "$name" ]]
	[[ $(sed -n 's/^readonly tare_packages=(\(.*\))$/\1/p' installers/build-debian-iso.sh) == "$name" ]]
	[[ $(sed -n 's/^readonly tare_packages=(\(.*\))$/\1/p' installers/install-test.sh) == "$name" ]]
	# So are they in the workflow that publishes them with a release, and in the one that indexes a release's. Both
	# have one package more, which no install has until someone asks for it: NVIDIA's driver.
	grep -Fq "for name in $name tare-nvidia-driver; do" .github/workflows/release.yml
	grep -Fq "for name in $name tare-nvidia-driver; do" .github/workflows/repository.yml
	for name in "${tare_package_names[@]}" tare-nvidia-driver; do
		grep -Eq "^ +(dist/[a-z.-]+ )*dist/$name\.deb( |\)|\$)" .github/workflows/release.yml
	done
	if grep -q '^apt-get .*update' "$root/log"; then
		return 1
	fi
	# The release starts the workflow that indexes them on main, where the signing key is, and its job ends as that
	# run does. The step is the workflow's last, run here as GitHub runs it, with a gh that says what GH_SAYS has:
	# the newest run's number at each asking, then that run's state at each.
	sed -n '/^      - name: Start the Repository workflow on main, and wait for it$/,$p' .github/workflows/release.yml |
		sed -n '/^        run: |$/,$p' | sed '1d; s/^          //' >"$root/start-repository"
	grep -Fq 'gh workflow run repository.yml' "$root/start-repository"
	if grep -q 'uses: .*repository\.yml' .github/workflows/release.yml; then return 1; fi
	mkdir "$root/gh"
	cat >"$root/gh/gh" <<'EOF'
#!/usr/bin/env bash
echo "gh $*" >>"$GH_LOG"
[[ $1 == api ]] || exit 0
[[ $2 == */actions/workflows/repository.yml/runs\?event=workflow_dispatch\&branch=main\&per_page=1 ||
	$2 == repos/tare-OS/tare/actions/runs/7 ]] || exit 1
said=$(head -n 1 "$GH_SAYS")
sed -i 1d "$GH_SAYS"
printf '%b\n' "$said"
EOF
	cat >"$root/gh/sleep" <<'EOF'
#!/bin/sh
echo "sleep $*" >>"$GH_LOG"
EOF
	chmod +x "$root/gh/gh" "$root/gh/sleep"
	local started=(env PATH="$root/gh:$PATH" GH_LOG="$root/gh.log" GH_SAYS="$root/gh.says" GITHUB_REPOSITORY=tare-OS/tare
		GITHUB_SERVER_URL=https://github.test bash --noprofile --norc -eo pipefail "$root/start-repository")
	# The run is not there at once, and is then waited for.
	printf '%s\n' 5 5 7 'in_progress\t' 'completed\tsuccess' >"$root/gh.says"
	: >"$root/gh.log"
	output=$(TAG=v0.1.1 "${started[@]}")
	[[ $output == 'The Repository run: https://github.test/tare-OS/tare/actions/runs/7' ]]
	grep -Fqx 'gh workflow run repository.yml -R tare-OS/tare --ref main -f tag=v0.1.1' "$root/gh.log"
	[[ $(grep -c '^gh api repos/tare-OS/tare/actions/runs/7 ' "$root/gh.log") == 2 && ! -s $root/gh.says ]]
	# A run that fails, one that never starts, and a tag that is no release's: each ends the job with an error.
	printf '%s\n' 5 7 'completed\tfailure' >"$root/gh.says"
	if output=$(TAG=v0.1.1 "${started[@]}") || [[ $output != *"::error::The Repository run ended as 'failure'."* ]]; then
		return 1
	fi
	for _ in {1..40}; do echo 5; done >"$root/gh.says"
	if output=$(TAG=v0.1.1 "${started[@]}") || [[ $output != '::error::The Repository workflow did not start.'* ]]; then
		return 1
	fi
	: >"$root/gh.log"
	for name in '' v0.1.1-rc.1 0.1.1; do
		if output=$(TAG=$name "${started[@]}") || [[ $output != "::error::'$name' is not the tag of a release"* ]]; then
			return 1
		fi
	done
	[[ ! -s $root/gh.log ]]
	# With the image's downloads beside it (debian-hooks.sh puts them there), the setup is told where they are.
	late_script
	mkdir "$root/fs/tmp/tare-downloads"
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" TARE_COUNTRY=PT sh "$root/late.sh"
	grep -Fqx "install.sh with $root/fs/tmp/tare-downloads" "$root/log"
	rmdir "$root/fs/tmp/tare-downloads"
	# Installed from the image with no network, the system has no mirror in its sources: Debian's goes in, for
	# testing by that name and not by its codename, with its security and release updates, after the setup, and the
	# pin that put the disc first goes. It is written in apt's current format, in debian.sources, with Debian's key named; the
	# installer's sources.list, with the disc's line, is left to the installer.
	local debian_sources="$root/fs/etc/apt/sources.list.d/debian.sources"
	echo 'deb cdrom:[Debian]/ forky main' >"$root/fs/etc/apt/sources.list"
	echo pin >"$root/fs/etc/apt/preferences.d/tare-disc.pref"
	late_script
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" TARE_COUNTRY=PT sh "$root/late.sh"
	diff -u <(printf '%s\n' 'Types: deb' 'URIs: http://deb.debian.org/debian' 'Suites: testing testing-updates' \
		'Components: main non-free-firmware' 'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg' '' \
		'Types: deb' 'URIs: http://security.debian.org/debian-security' 'Suites: testing-security' \
		'Components: main non-free-firmware' 'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg') "$debian_sources"
	[[ $(<"$root/fs/etc/apt/sources.list") == 'deb cdrom:[Debian]/ forky main' && $(stat -c %a "$debian_sources") == 644 ]]
	[[ ! -e $root/fs/etc/apt/preferences.d/tare-disc.pref ]]
	# With a debian.sources there already, it stays as it is.
	echo theirs >"$debian_sources"
	late_script
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" TARE_COUNTRY=PT sh "$root/late.sh"
	[[ $(<"$debian_sources") == theirs ]]
	rm "$debian_sources"
	# From Debian's own image the installer has written sources.list, with testing's codename of that day: forky here,
	# and then the next one, where Tare's packages are installed all the same. The three names become testing's, in Debian's
	# entries alone, and the rest of the file stays as it is, to its blank last line: the comments, the disc's line,
	# another maker's entry.
	local list="$root/fs/etc/apt/sources.list" name_file="$root/fs/etc/os-release" codename bad
	# installer_list CODENAME: that file, with the codename in place of each @.
	installer_list() {
		sed "s/@/$1/" <<'EOF'
#deb cdrom:[Debian GNU/Linux @ - NETINST]/ @ main

deb http://deb.debian.org/debian/ @ main non-free-firmware
deb-src http://deb.debian.org/debian/ @ main non-free-firmware

deb [arch=amd64] https://security.debian.org/debian-security @-security main non-free-firmware
# @-updates, to get updates before a point release is made
	deb http://deb.debian.org/debian @-updates main non-free-firmware
deb [trusted=yes] cdrom:[Debian]/ forky main
deb https://example.org/apt stable main

EOF
	}
	for codename in forky duke; do
		echo "VERSION_CODENAME=$codename" >"$name_file"
		installer_list "$codename" >"$list"
		late_script
		code=0
		PATH="$root/bin:$PATH" MOCK_LOG="$root/log" TARE_COUNTRY=PT sh "$root/late.sh" 2>"$root/err" || code=$?
		[[ ! -e $debian_sources && $(ls "$root/fs/etc/apt"/sources.list*) != *sources.list.tare* ]]
		diff -u <(installer_list "$codename" | sed -E "/^\s*deb.*debian\.org/ s/ $codename/ testing/") "$list"
		[[ $(grep -c ' testing' "$list") == 4 ]]
		((code == 0))
		[[ ! -s $root/err ]]
		grep -q '^apt-get install .*/tare-release\.deb' "$root/log"
	done
	# Once they name testing, a second run changes nothing. All of them change, or none: with one that names something
	# else, or a mirror of Debian's that is not one of the two addresses, the file stays as it is, and the script ends
	# with an error that names the entry. The system would follow two Debians.
	echo 'VERSION_CODENAME=forky' >"$name_file"
	installer_list testing >"$list"
	cp "$list" "$root/list"
	late_script
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" TARE_COUNTRY=PT sh "$root/late.sh"
	cmp "$root/list" "$list"
	for bad in 'deb http://deb.debian.org/debian/ trixie-backports main' 'deb-src http://deb.debian.org/debian sid main' \
		'deb http://mirror.example.org/debian/ forky main'; do
		{ installer_list forky && echo "$bad"; } >"$list"
		cp "$list" "$root/list"
		late_script
		code=0
		PATH="$root/bin:$PATH" MOCK_LOG="$root/log" TARE_COUNTRY=PT sh "$root/late.sh" 2>"$root/err" || code=$?
		((code == 1))
		cmp "$root/list" "$list"
		[[ $(<"$root/err") == "debian-late: Debian's sources do not all name testing: $list is left as it was, for this entry: $bad" ]]
		grep -Fqx install.sh "$root/log"
	done
	# The setup's exit code is the script's, and the sources are written all the same.
	rm "$root/fs/etc/apt/sources.list"
	late_script
	code=0
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_FAIL=1 TARE_COUNTRY=PT sh "$root/late.sh" || code=$?
	((code == 1))
	[[ $(grep -c '^Signed-By: ' "$debian_sources") == 2 && ! -e $root/fs/etc/apt/sources.list ]]
	rm "$debian_sources"
	# The desktop's settings are the package tare-desktop-settings's: the script writes none of GNOME's defaults, for
	# every user or for the login screen, and makes no database of them.
	if grep -q 'numlock\|no_ac_suspend\|95-tare\|/usr/local/share/tare' installers/debian-late.sh; then return 1; fi
	[[ ! -e $root/fs/etc/dconf && ! -e $root/fs/usr/share/gdm ]]
	if grep -q '^dconf ' "$root/log"; then return 1; fi
	# VS Code is offered, not installed: Microsoft's key, checked against its fingerprint, its apt source, and an entry
	# in the catalogue of Tare Store.
	[[ $(<"$root/fs/etc/apt/keyrings/packages.microsoft.asc") == 'key from https://packages.microsoft.com/keys/microsoft.asc' ]]
	[[ $(stat -c %a "$root/fs/etc/apt/keyrings/packages.microsoft.asc") == 644 ]]
	diff -u <(printf '%s\n' 'Types: deb' 'URIs: https://packages.microsoft.com/repos/code' 'Suites: stable' 'Components: main' \
		'Architectures: amd64' "Signed-By: $root/fs/etc/apt/keyrings/packages.microsoft.asc") "$root/fs/etc/apt/sources.list.d/vscode.sources"
	# So is Claude, with Anthropic's. Nothing else is.
	[[ $(<"$root/fs/etc/apt/keyrings/downloads.claude.ai.asc") == 'key from https://downloads.claude.ai/claude-desktop/key.asc' ]]
	[[ $(stat -c %a "$root/fs/etc/apt/keyrings/downloads.claude.ai.asc") == 644 ]]
	diff -u <(printf '%s\n' 'Types: deb' 'URIs: https://downloads.claude.ai/claude-desktop/apt/stable' 'Suites: stable' 'Components: main' \
		'Architectures: amd64' "Signed-By: $root/fs/etc/apt/keyrings/downloads.claude.ai.asc") "$root/fs/etc/apt/sources.list.d/claude-desktop.sources"
	diff -u <(printf '%s\n' downloads.claude.ai.asc packages.microsoft.asc) <(LC_ALL=C ls "$root/fs/etc/apt/keyrings")
	diff -u <(printf '%s\n' claude-desktop.sources vscode.sources) <(LC_ALL=C ls "$root/fs/etc/apt/sources.list.d")
	grep -Fqx 'code code/add-microsoft-repo boolean false' "$root/log"
	if grep -Eq '^apt-get .*install.* (code|claude-desktop)( |$)' "$root/log"; then
		return 1
	fi
	# A catalogue whose origin, the repository's address, is the source the store names, with the package's icon where
	# the store looks for that origin's icons. Both are among the system's own catalogues, in /usr/share: AppStream
	# empties the icons of /var/lib/swcatalog whenever apt brings a newer catalogue, so nothing of it is there.
	catalogs="$root/fs/usr/share/swcatalog"
	[[ ! -e $root/fs/var/lib/swcatalog ]]
	catalog="$catalogs/xml/packages.microsoft.com.xml"
	diff -u <(printf '%s\n' downloads.claude.ai.xml packages.microsoft.com.xml) <(LC_ALL=C ls "$catalogs/xml")
	grep -Fq '<components version="1.0" origin="packages.microsoft.com">' "$catalog"
	grep -Fq '<pkgname>code</pkgname>' "$catalog"
	[[ $(head -c 8 "$catalogs/icons/packages.microsoft.com/128x128/com.microsoft.VSCode.png" | od -An -tx1 | tr -d ' \n') == 89504e470d0a1a0a ]]
	if command -v appstreamcli >/dev/null; then
		appstreamcli validate --no-net "$catalog" "$catalogs/xml/downloads.claude.ai.xml" >/dev/null
	fi
	# Claude's has the ID of the package's launcher, by which Tare Store knows that the Flatpak is the same app.
	catalog="$catalogs/xml/downloads.claude.ai.xml"
	grep -Fq '<components version="1.0" origin="downloads.claude.ai">' "$catalog"
	grep -Fq '<id>com.anthropic.Claude.desktop</id>' "$catalog"
	grep -Fq '<pkgname>claude-desktop</pkgname>' "$catalog"
	# A PNG gives its width and height in its bytes 17 to 24.
	[[ $(od -An -tx1 -N8 "$catalogs/icons/downloads.claude.ai/128x128/com.anthropic.Claude.png" | tr -d ' \n') == 89504e470d0a1a0a ]]
	[[ $(od -An -tu1 -j16 -N8 "$catalogs/icons/downloads.claude.ai/128x128/com.anthropic.Claude.png" | tr -s ' ') == ' 0 0 0 128 0 0 0 128' ]]
	# Without one maker's key, only that maker's app is left out.
	rm -rf "$root/fs/etc/apt/keyrings" "$root/fs/etc/apt/sources.list.d"/* "$catalogs"
	late_script
	output=$(PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED='' MOCK_NO_KEY=claude sh "$root/late.sh" 2>&1 >/dev/null)
	[[ $output == 'debian-late: Claude is not offered in Tare Store: its key, source or catalogue could not be written' ]]
	[[ $(ls "$root/fs/etc/apt/keyrings") == packages.microsoft.asc ]]
	[[ -s $root/fs/etc/apt/sources.list.d/vscode.sources && ! -e $root/fs/etc/apt/sources.list.d/claude-desktop.sources ]]
	[[ $(ls "$catalogs/xml") == packages.microsoft.com.xml && $(ls "$catalogs/icons") == packages.microsoft.com ]]
	catalog="$catalogs/xml/packages.microsoft.com.xml"
	# A key that is not its maker's, or none at all, leaves both out, with nothing of them written, and the install goes
	# on to the setup.
	for given in MOCK_FINGERPRINT=0000 MOCK_NO_KEY=https; do
		rm -rf "$root/fs/etc/apt/keyrings" "$root/fs/etc/apt/sources.list.d"/* "$catalogs"
		late_script
		output=$(env "$given" PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED='' sh "$root/late.sh" 2>&1 >/dev/null)
		diff -u <(printf 'debian-late: %s is not offered in Tare Store: its key, source or catalogue could not be written\n' \
			'VS Code' Claude) <(printf '%s\n' "$output")
		[[ ! -e $root/fs/etc/apt/keyrings ]]
		[[ ! -e $root/fs/etc/apt/sources.list.d/vscode.sources && ! -e $root/fs/etc/apt/sources.list.d/claude-desktop.sources ]]
		[[ ! -e $catalogs ]]
		grep -Fqx install.sh "$root/log"
	done
	# From the installer image, the keys are among its downloads (each under the SHA-256 of its address): no network.
	mkdir -p "$root/fs/tmp/tare-downloads"
	echo 'key from the image' >"$root/fs/tmp/tare-downloads/$(printf '%s' https://packages.microsoft.com/keys/microsoft.asc | sha256sum | cut -d' ' -f1)"
	echo "claude's key from the image" >"$root/fs/tmp/tare-downloads/$(printf '%s' https://downloads.claude.ai/claude-desktop/key.asc | sha256sum | cut -d' ' -f1)"
	late_script
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED='' MOCK_NO_KEY=https sh "$root/late.sh" 2>/dev/null
	[[ $(<"$root/fs/etc/apt/keyrings/downloads.claude.ai.asc") == "claude's key from the image" ]]
	[[ -s $root/fs/etc/apt/sources.list.d/claude-desktop.sources && -s $catalogs/xml/downloads.claude.ai.xml ]]
	[[ -s $root/fs/etc/apt/sources.list.d/vscode.sources && $(grep -c '<component ' "$catalog") == 1 ]]
	[[ $(<"$root/fs/etc/apt/keyrings/packages.microsoft.asc") == 'key from the image' ]]
	# Git Accounts depends on gh, which the image brings as GitHub's own, with GitHub's list. apt knows a list by its
	# source alone, and the setup writes that one later. So GitHub's source is there for the run of apt that installs
	# Tare's packages, with its key from the image's downloads, and gone again after it: the setup makes its own.
	local github="$root/fs/etc/apt/sources.list.d/github-cli.sources" lists="$root/fs/var/lib/apt/lists" github_key
	github_key=$(printf '%s' https://cli.github.com/packages/githubcli-archive-keyring.gpg | sha256sum | cut -d' ' -f1)
	github_key=$root/fs/tmp/tare-downloads/$github_key
	mkdir -p "$lists"
	: >"$lists/cli.github.com_packages_dists_stable_main_binary-amd64_Packages"
	echo 'github key from the image' >"$github_key"
	late_script
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED='' MOCK_NO_KEY=https sh "$root/late.sh" 2>/dev/null
	grep -Fqx "apt-get: GitHub's source is there, with downloads.claude.ai.asc github-cli.gpg packages.microsoft.asc " "$root/log"
	[[ ! -e $github && ! -e $root/fs/etc/apt/keyrings/github-cli.gpg ]]
	# A key that is not GitHub's is not taken, and no source is written: apt then has no gh, and says so itself.
	late_script
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED='' MOCK_NO_KEY=https MOCK_FINGERPRINT=0000 sh "$root/late.sh" 2>/dev/null
	if grep -q "GitHub's source is there" "$root/log"; then return 1; fi
	[[ ! -e $github && ! -e $root/fs/etc/apt/keyrings/github-cli.gpg ]]
	# A source that is there already, the setup's own on a system that came from the system image, stays as it is.
	echo "the setup's own" >"$github"
	late_script
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED='' MOCK_NO_KEY=https sh "$root/late.sh" 2>/dev/null
	[[ $(<"$github") == "the setup's own" && ! -e $root/fs/etc/apt/keyrings/github-cli.gpg ]]
	# Without GitHub's list, which is an install without the image, nothing is written: Debian's own gh is taken.
	rm -r "$github" "$lists"/cli.github.com_*
	late_script
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED='' MOCK_NO_KEY=https sh "$root/late.sh" 2>/dev/null
	if grep -q "GitHub's source is there" "$root/log"; then return 1; fi
	[[ ! -e $github && ! -e $root/fs/etc/apt/keyrings/github-cli.gpg ]]
	rm "$github_key"
	# Firefox, which the setup installs from Mozilla's repository, has a catalogue as VS Code has, so that it stays
	# in the store when it is removed: Mozilla's repository has none either. Only where the setup added that
	# repository: the stand-in for the setup adds none, and so far there is no such catalogue.
	[[ ! -e $catalogs/xml/packages.mozilla.org.xml ]]
	late_script
	echo 'URIs: https://packages.mozilla.org/apt' >"$root/fs/etc/apt/sources.list.d/mozilla.sources"
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED='' MOCK_NO_KEY=https sh "$root/late.sh" 2>/dev/null
	catalog="$catalogs/xml/packages.mozilla.org.xml"
	grep -Fq '<components version="1.0" origin="packages.mozilla.org">' "$catalog"
	grep -Fq '<id>firefox.desktop</id>' "$catalog"
	grep -Fq '<pkgname>firefox</pkgname>' "$catalog"
	grep -Fq '<icon type="cached" width="128" height="128">firefox.png</icon>' "$catalog"
	[[ $(grep -c '<component ' "$catalog") == 1 ]]
	# A PNG gives its width and height in its bytes 17 to 24.
	[[ $(od -An -tx1 -N8 "$catalogs/icons/packages.mozilla.org/128x128/firefox.png" | tr -d ' \n') == 89504e470d0a1a0a ]]
	[[ $(od -An -tu1 -j16 -N8 "$catalogs/icons/packages.mozilla.org/128x128/firefox.png" | tr -s ' ') == ' 0 0 0 128 0 0 0 128' ]]
	if command -v appstreamcli >/dev/null; then
		# Its one warning: the ID is the launcher's name, the one Mozilla's package gives the app.
		output=$(appstreamcli validate --no-net --no-color "$catalog" || true)
		[[ $(grep -c '^ *[EW]: ' <<<"$output") == 1 ]]
		grep -Eq 'W: firefox\.desktop:[0-9]+: cid-desktopapp-is-not-rdns' <<<"$output"
	fi
	rm -rf "$root/fs/tmp/tare-downloads" "$root/fs/etc/apt/keyrings" "$root/fs/etc/apt/sources.list.d"/* "$catalogs"
	rm -rf "$root/fs/var/lib/tare"
	# No copy of the setup stays behind: the package tare-desktop-settings has one, /usr/share/tare/install.sh.
	[[ ! -e $root/fs/tmp/tare-install.sh && ! -e $root/fs/usr/local ]]
	[[ ! -e $root/fs/etc/xdg && ! -e $root/fs/usr/local/libexec/tare/first-login ]]
	# Nothing is left for the first start: no service, and no script of one.
	[[ ! -e $root/fs/etc/systemd/system/tare-first-boot.service && ! -e $root/fs/usr/local/libexec/tare ]]
	if grep -q '^systemctl enable' "$root/log"; then
		return 1
	fi
	# It deletes itself from the new system.
	[[ ! -e $root/late.sh ]]
	# A country with several languages gives its main one, and one named by another language's code its own; a
	# locale that is there is not made again. The language's own country, or no country, leaves the formats alone.
	for country in BE:nl_BE.UTF-8 ES:es_ES.UTF-8 IN:hi_IN US: :; do
		late_script
		PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED='' MOCK_LOCALES='nl_BE.utf8 es_ES.utf8 hi_IN' \
			TARE_COUNTRY="${country%%:*}" sh "$root/late.sh"
		if [[ -n ${country#*:} ]]; then
			grep -q "^update-locale LC_NUMERIC=${country#*:} .* LC_TELEPHONE=${country#*:}\$" "$root/log"
		elif grep -q '^update-locale' "$root/log"; then
			return 1
		fi
		if grep -q '^locale-gen' "$root/log"; then
			return 1
		fi
	done
	# Tare's packages are left out, all of them, where one is missing, as with no folder of them at all, and where one
	# is damaged, be it at its start or at its end. The setup still runs, and the script ends with an error, one line
	# that names what was wrong.
	left_out() {
		late_script
		if PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED='' sh "$root/late.sh" 2>"$root/err"; then
			return 1
		fi
		[[ $(<"$root/err") == "debian-late: Tare's packages are left out: $1" ]]
		grep -Fqx install.sh "$root/log"
		if grep -q '^apt-get install .*tare-' "$root/log"; then
			return 1
		fi
	}
	mv "$packages/tare-branding.deb" "$root/tare-branding.deb"
	left_out 'tare-branding.deb is missing'
	: >"$packages/tare-branding.deb"
	left_out 'tare-branding.deb is missing'
	head -c 1000 "$root/tare-branding.deb" >"$packages/tare-branding.deb"
	left_out 'tare-branding.deb is damaged'
	head -c -100 "$root/tare-branding.deb" >"$packages/tare-branding.deb"
	left_out 'tare-branding.deb is damaged'
	mv "$packages" "$root/tare-packages"
	left_out 'tare-archive-keyring.deb is missing'
	mv "$root/tare-packages" "$packages"
	mv "$root/tare-branding.deb" "$packages/tare-branding.deb"
	mv "$packages/tare-desktop-settings.deb" "$root/tare-desktop-settings.deb"
	left_out 'tare-desktop-settings.deb is missing'
	mv "$root/tare-desktop-settings.deb" "$packages/tare-desktop-settings.deb"
	unset -f left_out
	# So does it where apt does not install them: the error names the ones that are not installed.
	late_script
	code=0
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED="${tare_package_names[*]/tare-release/}" MOCK_APT_FAIL=tare-release \
		sh "$root/late.sh" 2>"$root/err" || code=$?
	((code == 1))
	[[ $(<"$root/err") == "debian-late: Tare's packages did not install: tare-release" ]]
	grep -q '^apt-get install .*/tare-release\.deb ' "$root/log"
	grep -Fqx install.sh "$root/log"
	# A setup that fails too keeps its own exit code, and the packages are still named last.
	late_script
	code=0
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED='' MOCK_APT_FAIL=tare-release MOCK_FAIL=7 \
		sh "$root/late.sh" 2>"$root/err" || code=$?
	((code == 7))
	[[ $(tail -n 1 "$root/err") == "debian-late: Tare's packages did not install: ${tare_package_names[*]}" ]]
	# A system copied from the system image has everything installed, and a file that hides the other sources from
	# apt. The installer's software step comes after the script is asked for the packages, so the file is still
	# there then. The full run takes it away before the setup, checks Tare's fourteen packages in place of installing
	# them, and has the setup leave apt's lists alone. The country's formats are set as ever.
	local install_conf="$root/fs/etc/apt/apt.conf.d/00tare-install" cert_fail setup_code
	mkdir -p "${install_conf%/*}" "$root/fs/sys/firmware/efi" "$root/fs/boot/efi/EFI" "$root/fs/usr/libexec/tare"
	# shellcheck disable=SC2016
	printf '%s\n' '#!/bin/sh' 'echo "grub-name $*" >>"$MOCK_LOG"' 'exit "${MOCK_GRUB_FAIL:-0}"' \
		>"$root/fs/usr/libexec/tare/grub-name"
	chmod +x "$root/fs/usr/libexec/tare/grub-name"
	echo 'Dir::Etc::SourceParts "/dev/null";' >"$install_conf"
	late_script
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" sh "$root/late.sh" packages >/dev/null
	[[ -e $install_conf ]]
	rm -f "$root/fs/etc/apt/sources.list.d/"{vscode,claude-desktop}.sources
	late_script
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED="${tare_package_names[*]}" TARE_COUNTRY=PT \
		sh "$root/late.sh" 2>"$root/err"
	[[ ! -e $install_conf && ! -s $root/err ]]
	if grep '^apt-get install\|^sources hidden' "$root/log"; then return 1; fi
	grep -Fqx install.sh "$root/log"
	grep -Fqx 'TARE_NO_UPDATE=1' "$root/log"
	grep -q '^update-locale .*LC_TIME=pt_PT.UTF-8' "$root/log"
	# This run wrote VS Code's and Claude's sources again, and the setup its own. tare-sources then brings them all up
	# to date. Where it cannot, one line says so, and the setup's exit code stays the script's.
	[[ $(grep '^tare-sources\|^install.sh$' "$root/log") == $'install.sh\ntare-sources refresh with claude-desktop.sources vscode.sources' ]]
	for setup_code in 0 7; do
		: >"$install_conf"
		late_script
		code=0
		PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED="${tare_package_names[*]}" MOCK_REFRESH_FAIL=1 \
			MOCK_FAIL=$setup_code sh "$root/late.sh" 2>"$root/err" || code=$?
		((code == setup_code))
		[[ $(<"$root/err") == "tare-sources: not all of Tare's package sources could be brought up to date" ]]
		grep -Fqx install.sh "$root/log"
	done
	# With no EFI/debian there is no folder of GRUB's to move. With one it moves after the setup, as tare-release was
	# set up on another computer than this. A move that fails is said in one line and is no error.
	if grep '^grub-name' "$root/log"; then return 1; fi
	mkdir "$root/fs/boot/efi/EFI/debian"
	for code in 0 1; do
		: >"$install_conf"
		late_script
		PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED="${tare_package_names[*]}" MOCK_GRUB_FAIL=$code \
			sh "$root/late.sh" 2>"$root/err"
		output=
		((code == 0)) || output='debian-late: grub-name failed, so GRUB keeps the name it had in the firmware'
		[[ $(<"$root/err") == "$output" ]]
		[[ $(grep -x 'install.sh\|grub-name move' "$root/log") == $'install.sh\ngrub-name move' ]]
	done
	# Started without UEFI, it is left alone.
	rm -r "$root/fs/sys"
	: >"$install_conf"
	late_script
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED="${tare_package_names[*]}" sh "$root/late.sh"
	if grep '^grub-name' "$root/log"; then return 1; fi
	mkdir -p "$root/fs/sys/firmware/efi"
	# One of the fourteen that the image does not have is an error, named last, and the setup still runs.
	: >"$install_conf"
	late_script
	code=0
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED="${tare_package_names[*]/tare-store/}" \
		sh "$root/late.sh" 2>"$root/err" || code=$?
	((code == 1))
	[[ $(<"$root/err") == "debian-late: Tare's packages are missing from the system image: tare-store" ]]
	grep -Fqx install.sh "$root/log"
	# The image has no key and certificate of ssl-cert's, which would be the same on every computer: they are made
	# here. Not where there is a key, and not where there is nothing to make them with, of which nothing is said. Where
	# they cannot be made, one line says so, and the setup's exit code stays the script's.
	# The real command asks debconf, and fails with what the installer's shell passes down of its own debconf, and
	# where it reads from the script's input: so does the stand-in. It runs after GRUB's folder has moved.
	mkdir -p "$root/fs/usr/sbin" "$root/fs/etc/ssl/private"
	for given in made there gone fails; do
		# shellcheck disable=SC2016
		printf '%s\n' '#!/bin/sh' 'echo "make-ssl-cert $*" >>"$MOCK_LOG"' \
			'[ -z "${DEBIAN_HAS_FRONTEND+set}${DEBCONF_REDIR+set}${DEBCONF_USE_CDEBCONF+set}" ] || exit 1' \
			'[ -z "$(cat)" ] || exit 1' 'exit "${MOCK_CERT_FAIL:-0}"' \
			>"$root/fs/usr/sbin/make-ssl-cert"
		chmod +x "$root/fs/usr/sbin/make-ssl-cert"
		rm -f "$root/fs/etc/ssl/private/ssl-cert-snakeoil.key"
		[[ $given != there ]] || echo key >"$root/fs/etc/ssl/private/ssl-cert-snakeoil.key"
		[[ $given != gone ]] || rm "$root/fs/usr/sbin/make-ssl-cert"
		cert_fail=0 output=
		[[ $given != fails ]] || cert_fail=1 output="debian-late: the computer's own certificate could not be made (make-ssl-cert)"
		for setup_code in 0 7; do
			: >"$install_conf"
			late_script
			code=0
			PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED="${tare_package_names[*]}" MOCK_CERT_FAIL=$cert_fail \
				MOCK_FAIL=$setup_code DEBIAN_HAS_FRONTEND=1 DEBCONF_REDIR=1 DEBCONF_USE_CDEBCONF=1 \
				sh "$root/late.sh" 2>"$root/err" <<<'not for the command' || code=$?
			((code == setup_code))
			[[ $(<"$root/err") == "$output" ]]
			case $given in
			made | fails)
				[[ $(grep '^grub-name\|^make-ssl-cert' "$root/log") == $'grub-name move\nmake-ssl-cert generate-default-snakeoil' ]]
				;;
			*) if grep '^make-ssl-cert' "$root/log"; then return 1; fi ;;
			esac
		done
	done
	# Without that file, also with UEFI and EFI/debian there and no key, none of it happens: the packages are
	# installed, and their own scripts move GRUB's folder and make the key. The sources are brought up to date here
	# too: the setup adds NVIDIA's after the package was set up, and the store lists the driver only from then on.
	late_script
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED="${tare_package_names[*]}" sh "$root/late.sh"
	grep -q '^apt-get install -y -q .*/tare-release\.deb ' "$root/log"
	if grep '^grub-name\|^TARE_NO_UPDATE\|^make-ssl-cert' "$root/log"; then return 1; fi
	# All that it runs there, in order, but for its questions about which of GNOME's packages are installed: what only a
	# system from the image needs would show here, whatever it is.
	diff -u <(printf '%s\n' 'apt-cache depends gnome-core' 'dpkg --print-architecture' 'debconf-set-selections ' \
		'code code/add-microsoft-repo boolean false' 'dpkg --print-architecture' \
		"apt-get install -y -q $(printf "$packages/%s.deb " "${tare_package_names[@]}" | sed 's/ $//')" \
		install.sh "setup: bash $root/fs/tmp/tare-install.sh" \
		'tare-sources refresh with claude-desktop.sources vscode.sources') <(sed '/^dpkg-query /{/tare-/!d}' "$root/log")
	rm -r "$root/fs/sys" "$root/fs/boot" "$root/fs/usr/libexec" "$root/fs/usr/sbin" "$root/fs/etc/ssl" "${install_conf%/*}"
	# With no network, and the real apt in place of the stand-in, as far as downloading. Its settings are a folder
	# of the test's: an empty system, and as its sources the disc, a folder with what the image's list names for
	# Tare's packages (stand-ins), and one on the network with no list yet, as VS Code's is by then. Every address
	# on the network is one that cannot be reached. apt takes all that the fourteen packages depend on from the disc,
	# the packages from their files, and asks for nothing else. This computer's own apt settings play no part: apt
	# would read /etc/apt/apt.conf and apt.conf.d after the test's file, and run the programs they name.
	mkdir -p "$root/disc" "$root/apt/lists/partial" "$root/apt/cache/archives/partial"
	for name in plymouth plymouth-themes dconf-gsettings-backend dconf-cli libglib2.0-bin gnome-themes-extra gnome-shell \
		packagekit flatpak fwupd libcairo2 librsvg2-2 gh git \
		apt debconf gpg gpgconf pkexec; do
		mkdir -p "$root/disc/$name/DEBIAN"
		printf '%s\n' "Package: $name" 'Version: 51' 'Architecture: all' 'Maintainer: Nobody <nobody@tare.test>' \
			"Description: stands in for $name" >"$root/disc/$name/DEBIAN/control"
		dpkg-deb --root-owner-group -b "$root/disc/$name" "$root/disc/${name}_51_all.deb" >/dev/null
		rm -r "$root/disc/$name"
		dpkg-deb -f "$root/disc/${name}_51_all.deb"
		printf 'Filename: ./%s\nSize: %s\nSHA256: %s\n\n' "${name}_51_all.deb" "$(stat -c %s "$root/disc/${name}_51_all.deb")" \
			"$(sha256sum <"$root/disc/${name}_51_all.deb" | cut -d' ' -f1)"
	done >"$root/disc/Packages"
	: >"$root/apt/status"
	echo "deb [trusted=yes] copy:$root/disc ./" >"$root/apt/sources.list"
	printf '%s\n' 'Dir::Etc::parts "/dev/null";' 'Dir::Etc::main "/dev/null";' \
		"Dir::Etc::SourceList \"$root/apt/sources.list\";" 'Dir::Etc::SourceParts "/dev/null";' \
		'Dir::Etc::Preferences "/dev/null";' 'Dir::Etc::PreferencesParts "/dev/null";' \
		"Dir::State::Lists \"$root/apt/lists\";" "Dir::State::status \"$root/apt/status\";" \
		"Dir::Cache \"$root/apt/cache\";" 'APT::Architecture "amd64";' 'APT::Architectures { "amd64"; };' \
		'APT::Sandbox::User "root";' 'Acquire::Languages "none";' 'Debug::NoLocking "true";' \
		'Acquire::http::Proxy "http://127.0.0.1:9/";' 'Acquire::https::Proxy "http://127.0.0.1:9/";' >"$root/apt/apt.conf"
	# As apt reads them: neither settings file is this computer's, no program is run before or after apt's work
	# (Pre-Invoke, Post-Invoke and the like), and the proxies are the test's.
	output=$(APT_CONFIG="$root/apt/apt.conf" apt-config dump)
	grep -Fqx 'Dir::Etc::parts "/dev/null";' <<<"$output"
	grep -Fqx 'Dir::Etc::main "/dev/null";' <<<"$output"
	grep -Fqx 'Acquire::http::Proxy "http://127.0.0.1:9/";' <<<"$output"
	grep -Fqx 'Acquire::https::Proxy "http://127.0.0.1:9/";' <<<"$output"
	if grep -Eiq 'invoke|/etc/apt/apt\.conf' <<<"$output"; then
		return 1
	fi
	APT_CONFIG="$root/apt/apt.conf" apt-get update -qq
	echo 'deb https://packages.invalid/repos/code stable main' >>"$root/apt/sources.list"
	late_script
	PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_INSTALLED='' MOCK_APT="$(command -v apt-get)" MOCK_APT_SAID="$root/apt.log" \
		env APT_CONFIG="$root/apt/apt.conf" LC_ALL=C sh "$root/late.sh" 2>"$root/err"
	[[ ! -s $root/err ]]
	diff -u <(printf '%s_51_all.deb\n' apt dconf-cli dconf-gsettings-backend debconf flatpak fwupd gh git gnome-shell \
		gnome-themes-extra gpg gpgconf libcairo2 libglib2.0-bin librsvg2-2 packagekit pkexec plymouth-themes plymouth) \
		<(find "$root/apt/cache/archives" -name '*.deb' -printf '%f\n' | LC_ALL=C sort)
	[[ $(grep -c "^Get:[0-9]* copy:$root/disc " "$root/apt.log") == 19 ]]
	[[ $(grep -c "^Get:[0-9]* $packages/[a-z-]*tare-" "$root/apt.log") == 13 ]]
	[[ $(grep -c '^Get:' "$root/apt.log") == 33 ]]
	if grep -Eq '^(Ign|Err|Hit|[EW]):|https?:' "$root/apt.log"; then
		return 1
	fi
	grep -Fqx install.sh "$root/log"
	# The boot screen is the package tare-branding's: none of the three scripts makes a theme, or carries the mark.
	if grep -q 'tare.plymouth\|tare-boot.png' installers/debian-late.sh installers/debian-hooks.sh installers/build-debian-iso.sh; then
		return 1
	fi
	unset -f late_script
	pass "Debian install: answers, installer hooks, GNOME apps left out and kept, formats, VS Code and Claude offered, Tare's packages, setup"
}

# The installer image: Debian's netinst, checked against its signed checksums, with the answers and the three
# scripts in both initrds, the menus naming the setup, and md5sum.txt up to date. curl serves a fake
# cdimage.debian.org, gpgv reports the signature MOCK_SIG asks for, and xorriso reads and writes a folder.
# iso_stand_ins: what the tests of the image's build, the ones named test_debian_iso, each have of their own in the
# folder root: the stand-ins in bin, Debian's image in iso and the command that builds from them in build. These
# and the names beside them are the test's own variables.
iso_stand_ins() {
	local file sum
	kernel=6.12.117+deb13-amd64
	iso="$root/netinst"
	out=$root/out
	mkdir -p "$root/bin" "$root/cd" "$iso/install.amd/gtk" "$iso/boot/grub/theme" "$iso/isolinux" "$iso/.disk"
	cat >"$root/bin/mock" <<'EOF'
#!/usr/bin/env bash
case ${0##*/} in
curl)
	case ${!#} in
	# GitHub's word on a project's latest release: the file of the project's name. The call is in the log, with the
	# header it was given on its input.
	https://api.github.com/repos/*/releases/latest)
		project=${!#}
		project=${project#https://api.github.com/repos/}
		project=${project%/releases/latest}
		printf 'curl %s\n' "$*" >>"$MOCK_LOG"
		[[ " $* " != *' -H @- '* ]] || sed 's/^/curl header: /' >>"$MOCK_LOG"
		cp "$MOCK_CD/${project//\//_}.json" "${@: -2:1}" 2>/dev/null
		;;
	*) cp "$MOCK_CD/${!###*/}" "${@: -2:1}" 2>/dev/null ;;
	esac
	;;
gpg)
	# The build of tare-sources reads its stand-in keys with the real one; the image's build never says --no-options.
	[[ " $* " != *' --no-options '* ]] || exec "$MOCK_GPG" "$@"
	case $* in
	*--import*) ;;
	# What packages/build.sh asks of Tare's key: that it is one public key.
	*--show-keys*) echo pub: ;;
	# The key with the fingerprint asked for, unless MOCK_NO_KEY names it.
	*--export*) [[ ${!#} == "${MOCK_NO_KEY:-none}" ]] || echo "key ${!#}" ;;
	*) cat ;;
	esac
	;;
# apt with the settings APT_CONFIG names: lists, addresses and packages for Debian testing (forky, or the codename
# MOCK_CODENAME), Mozilla and GitHub, and every call in the log.
apt-get | apt-cache)
	printf '%s %s\n' "${0##*/}" "$*" >>"$MOCK_LOG"
	lists=$(sed -n 's/^Dir::State::Lists "\(.*\)";$/\1/p' "$APT_CONFIG")
	archives=$(sed -n 's/^Dir::Cache "\(.*\)";$/\1/p' "$APT_CONFIG")/archives
	# Debian testing does not have the packages MOCK_GONE names: apt does not know them, and stops at an install
	# that names one.
	if [[ " $* " == *' install '* ]]; then
		for package in ${MOCK_GONE:-}; do
			[[ " $* " == *" $package "* ]] || continue
			echo "E: Unable to locate package $package" >&2
			exit 100
		done
	fi
	# A second apt, whose settings are in a folder named elsewhere, reads one other place of Debian's at a time:
	# unstable, or testing as it was so many days ago, from Debian's snapshots. MOCK_ELSEWHERE says what each has, a
	# word for each: PLACE:PACKAGE:VERSION, where PLACE is unstable or the number of days. Its source is in the log.
	if [[ $APT_CONFIG == */elsewhere/* ]]; then
		sources=$(sed -n 's/^Dir::Etc::SourceParts "\(.*\)";$/\1/p' "$APT_CONFIG")
		case $* in
		update*)
			sed 's/^/elsewhere: /' "$sources"/*.sources >>"$MOCK_LOG"
			place=$(sed -n 's/^Suites: unstable$/unstable/p; s#^URIs: https://snapshot.debian.org/archive/debian/##p' "$sources"/*.sources)
			for days in 7 30 90 180; do
				[[ $(date -u -d "-$days days" +%Y%m%dT000000Z) != "$place" ]] || place=$days
			done
			echo "$place" >"$lists/place"
			;;
		policy* | download*)
			version=$(tr ' ' '\n' <<<"${MOCK_ELSEWHERE:-}" | sed -n "s/^$(<"$lists/place"):${!#}://p")
			[[ -n $version ]] || exit 0
			if [[ $1 == policy ]]; then
				printf '%s\n' "${!#}:" '  Installed: (none)' "  Candidate: $version"
			else
				echo "package ${!#}_${version}_amd64.deb" >"${!#}_${version}_amd64.deb"
			fi
			;;
		esac
		exit 0
	fi
	# A third apt, whose settings are in a folder named installer-apt, reads the components of the stable release's
	# installer: it has live-installer, unless MOCK_NO_LIVE says no. Its source is in the log.
	if [[ $APT_CONFIG == */installer-apt/* ]]; then
		case $* in
		update*) sed 's/^/installer-apt: /' "$(sed -n 's/^Dir::Etc::SourceParts "\(.*\)";$/\1/p' "$APT_CONFIG")"/*.sources >>"$MOCK_LOG" ;;
		'download -qq live-installer')
			[[ -z ${MOCK_NO_LIVE:-} ]] || exit 100
			echo 'component live-installer' >live-installer_58_amd64.udeb
			;;
		'show live-installer')
			printf '%s\n' 'Package: live-installer' 'Version: 58' 'Architecture: amd64' \
				'Filename: pool/elsewhere/live-installer_58_amd64.udeb' 'Size: 25' ''
			;;
		esac
		exit 0
	fi
	case $* in
	# A trial install of a package's file on an empty system with testing's packages: what it depends on is there,
	# but for the files MOCK_UNFIT names.
	'-s -qq -y install '*)
		[[ " ${MOCK_UNFIT:-} " != *" ${!###*/} "* ]] || exit 100
		;;
	update*)
		# The build's settings for apt, kept for the test to read as apt does.
		cp "$APT_CONFIG" "$MOCK_OUT.apt.conf"
		echo "Codename: ${MOCK_CODENAME:-forky}" >"$lists/deb.debian.org_debian_dists_testing_InRelease"
		# Each list gives a package's file with the checksum of what the download below gives.
		sum() {
			sha256sum | cut -d' ' -f1
		}
		printf '%s\n' 'Package: grub-pc' 'Priority: optional' 'Section: admin' \
			'Filename: pool/main/g/grub2/grub-pc_2.14-5_amd64.deb' "SHA256: $(echo package | sum)" '' \
			'Package: gnome-shell' 'Version: 51.0-4+b1' 'Priority: standard' 'Section: gnome' \
			'Filename: pool/main/g/gnome-shell/gnome-shell_51.0-4+b1_amd64.deb' \
			"SHA256: $(echo 'package gnome-shell_51.0-4+b1_amd64.deb' | sum)" '' 'Package: libreoffice-core' \
			'Filename: pool/main/l/libreoffice/libreoffice-core_26.8-1_amd64.deb' \
			"SHA256: $(echo 'package libreoffice-core_4%3a26.8-1_amd64.deb' | sum)" '' \
			>"$lists/deb.debian.org_debian_dists_testing_main_binary-amd64_Packages"
		for package in firmware-amd-graphics firmware-realtek; do
			printf '%s\n' "Package: $package" 'Priority: optional' 'Section: non-free-firmware/kernel' \
				"Filename: pool/non-free-firmware/f/firmware-nonfree/${package}_20261019-1_all.deb" \
				"SHA256: $(echo "package $package" | sum)" ''
		done >"$lists/deb.debian.org_debian_dists_testing_non-free-firmware_binary-amd64_Packages"
		for list in packages.mozilla.org_apt_dists_mozilla_InRelease packages.mozilla.org_apt_dists_mozilla_main_binary-amd64_Packages \
			cli.github.com_packages_dists_stable_InRelease; do
			[[ $list == *"${MOCK_NO_LIST:-none}"* ]] || echo list >"$lists/$list"
		done
		[[ ! -e $lists/packages.mozilla.org_apt_dists_mozilla_main_binary-amd64_Packages ]] ||
			printf '%s\n' 'Package: firefox' 'Filename: pool/main/f/firefox/firefox_162.0_amd64.deb' \
				"SHA256: $(echo 'package firefox_162.0_amd64.deb' | sum)" \
				>"$lists/packages.mozilla.org_apt_dists_mozilla_main_binary-amd64_Packages"
		printf '%s\n' 'Package: gh' 'Filename: pool/main/g/gh/gh_2.1_amd64.deb' "SHA256: $(echo 'package gh_2.1_amd64.deb' | sum)" \
			>"$lists/cli.github.com_packages_dists_stable_main_binary-amd64_Packages"
		;;
	# Into the folder it runs in.
	'download --print-uris -qq gnome gnome-core')
		printf '%s\n' "'http://deb.debian.org/debian/pool/main/m/meta-gnome3/gnome_51+1_amd64.deb' gnome_1%3a51+1_amd64.deb 10 SHA256:0" \
			"'http://deb.debian.org/debian/pool/main/m/meta-gnome3/gnome-core_51+1_amd64.deb' gnome-core_1%3a51+1_amd64.deb 10 SHA256:0"
		;;
	'download -qq gnome gnome-core')
		# The installer's pin keeps the two out, as in the install: apt finds no version to take.
		[[ $PWD == "$archives" && ! -e $(sed -n 's/^Dir::Etc::PreferencesParts "\(.*\)";$/\1/p' "$APT_CONFIG")/installer.pref ]] || exit 100
		echo package >gnome_1%3a51+1_amd64.deb && echo package >gnome-core_1%3a51+1_amd64.deb
		;;
	*--print-uris*grub-pc*) echo "'http://deb.debian.org/debian/pool/main/g/grub2/grub-pc_2.14-5_amd64.deb' grub-pc_2.14-5_amd64.deb 10 MD5Sum:0" ;;
	# The firmware, each package asked for, from the component that Debian has most of it in.
	*--print-uris*' install firmware-'*)
		for package in "${@:5}"; do
			echo "'http://deb.debian.org/debian/pool/non-free-firmware/f/firmware-nonfree/${package}_20261019-1_all.deb' ${package}_20261019-1_all.deb 10 MD5Sum:0"
		done
		;;
	*--print-uris*)
		# What the build leaves out of the languages is among apt's settings by now.
		sed 's/^/languages.pref: /' "$(sed -n 's/^Dir::Etc::PreferencesParts "\(.*\)";$/\1/p' "$APT_CONFIG")/languages.pref" >>"$MOCK_LOG"
		printf '%s\n' "'http://deb.debian.org/debian/pool/main/g/gnome-shell/gnome-shell_51.0-4%2bb1_amd64.deb' gnome-shell_51.0-4+b1_amd64.deb 10 MD5Sum:0" \
			"'http://deb.debian.org/debian/pool/main/l/libreoffice/libreoffice-core_26.8-1_amd64.deb' libreoffice-core_4%3a26.8-1_amd64.deb 10 MD5Sum:0" \
			"'https://packages.mozilla.org/apt/pool/main/f/firefox/firefox_162.0_amd64.deb' firefox_162.0_amd64.deb 10 MD5Sum:0" \
			"'https://cli.github.com/packages/pool/main/g/gh/gh_2.1_amd64.deb' gh_2.1_amd64.deb 10 MD5Sum:0"
		# More of Debian's packages, the ones MOCK_POOL names, each alone or as NAME_VERSION_ARCHITECTURE.
		for package in ${MOCK_POOL:-}; do
			[[ $package == *_* ]] || package+=_1.0-1_amd64
			echo "'http://deb.debian.org/debian/pool/main/${package:0:1}/${package%%_*}/$package.deb' $package.deb 10 MD5Sum:0"
		done
		;;
	policy\ firmware-*)
		[[ " ${MOCK_GONE:-} " == *" ${!#} "* ]] || printf '%s\n' "${!#}:" '  Installed: (none)' '  Candidate: 20261019-1'
		;;
	'policy firefox') [[ -n ${MOCK_NO_FIREFOX:-} ]] || printf '%s\n' firefox: '  Installed: (none)' '  Candidate: 162.0~build1' ;;
	# The tools the setup can do without. Of one that it does not know, apt says nothing.
	'policy jq' | 'policy ripgrep' | 'policy shellcheck' | 'policy shfmt' | 'policy starship' | 'policy rustup' | \
		'policy fastfetch' | 'policy simple-scan' | 'policy gnome-boxes' | 'policy amberol' | 'policy libpam-fprintd')
		[[ " ${MOCK_GONE:-} " == *" ${!#} "* ]] || printf '%s\n' "${!#}:" '  Installed: (none)' '  Candidate: 1.0-1'
		;;
	# The two packages that are left out with Boxes: apt knows each by its name, with no version to install here.
	'policy libvirt-daemon-driver-storage-'*)
		[[ " ${MOCK_GONE:-} " == *" ${!#} "* ]] || printf '%s\n' "${!#}:" '  Installed: (none)' '  Candidate: (none)'
		;;
	# Its progress on the status descriptor it is given.
	# A package that is there already is not downloaded again.
	*--download-only*grub-pc*)
		echo 'dlstatus:1:100.0000:Retrieving file 1 of 1' >&3
		if [[ ! -e $archives/grub-pc_2.14-5_amd64.deb ]]; then
			echo 'fetched grub-pc_2.14-5_amd64.deb' >>"$MOCK_LOG"
			echo package >"$archives/grub-pc_2.14-5_amd64.deb"
		fi
		;;
	*--download-only*' install firmware-'*)
		echo 'dlstatus:1:100.0000:Retrieving file 1 of 1' >&3
		for package in "${@:7}"; do
			[[ ! -e $archives/${package}_20261019-1_all.deb ]] || continue
			echo "fetched ${package}_20261019-1_all.deb" >>"$MOCK_LOG"
			echo "package $package" >"$archives/${package}_20261019-1_all.deb"
		done
		;;
	*--download-only*)
		for file in gnome-shell_51.0-4+b1_amd64.deb libreoffice-core_4%3a26.8-1_amd64.deb firefox_162.0_amd64.deb gh_2.1_amd64.deb; do
			[[ ! -e $archives/$file ]] || continue
			echo "fetched $file" >>"$MOCK_LOG"
			echo "package $file" >"$archives/$file"
		done
		for package in ${MOCK_POOL:-}; do
			[[ $package == *_* ]] || package+=_1.0-1_amd64
			echo "package $package" >"$archives/$package.deb"
		done
		# The installer's list of tasks, which the build reads the languages from: in apt's cache with the rest.
		[[ -n ${MOCK_NO_TASKS:-} ]] || echo package >"$archives/tasksel-data_3.90_all.deb"
		;;
	# debian-late.sh's list of GNOME's packages.
	'depends gnome gnome-core') printf '%s\n' gnome '  Depends: gnome-core' '  Depends: nautilus' gnome-core '  Depends: gnome-shell' ;;
	esac
	;;
# tasksel-data's files, as a tar archive: the installer's tasks. A language has a task, one for its desktop and,
# some, one for its GNOME; the tasks of the desktops the image does not have ask for one of those desktops. Every
# other package is read, and built, by the real dpkg-deb.
dpkg-deb)
	[[ $* == *tasksel-data_* ]] || exec "$MOCK_DPKG_DEB" "$@"
	tasks=$(mktemp -d)
	mkdir -p "$tasks/usr/share/tasksel/descs"
	printf '%s\n' 'Task: desktop' 'Section: user' '' 'Task: gnome-desktop' 'Enhances: desktop' 'Section: user' '' \
		'Task: kde-desktop' 'Enhances: desktop' 'Section: user' '' 'Task: portuguese' 'Key: ' '  task-portuguese' \
		'Section: l10n' 'Test-lang: pt_PT' '' 'Task: portuguese-desktop' 'Enhances: portuguese, desktop' 'Section: l10n' '' \
		'Task: portuguese-kde-desktop' 'Enhances: kde-desktop, portuguese-desktop' 'Section: l10n' '' \
		'Task: japanese' 'Section: l10n' '' 'Task: japanese-desktop' 'Enhances: japanese, desktop' 'Section: l10n' '' \
		'Task: japanese-gnome-desktop' 'Enhances: japanese-desktop, gnome-desktop' 'Section: l10n' \
		>"$tasks/usr/share/tasksel/descs/debian-tasks.desc"
	tar -C "$tasks" -c ./usr/share/tasksel/descs/debian-tasks.desc
	rm -r "$tasks"
	;;
# The index of a pool: each package by its file's name; the Release file: the settings it was given, and the checksum of
# every file of the folder, an old Release file among them, as the real one does. Every call is in the log.
apt-ftparchive)
	printf 'apt-ftparchive %s\n' "$*" >>"$MOCK_LOG"
	if [[ $* == *packages* ]]; then
		find pool -name '*.deb' | LC_ALL=C sort | while read -r file; do
			name=${file##*/}
			version=$(cut -d_ -f2 <<<"$name")
			# A version's epoch is in the package and not in the name of its file.
			[[ $name != perl_* ]] || version=5:$version
			arch=${name##*_}
			printf 'Package: %s\nVersion: %s\nArchitecture: %s\nFilename: %s\n' "${name%%_*}" "$version" "${arch%.deb}" "$file"
			# The priority from the override file, as the archive has it.
			awk -v name="${name%%_*}" '$1 == name {print "Priority: " $2}' "${!#}"
			# What two of them ask for, as their own files say it.
			[[ $name != gnome-core_* ]] || echo 'Depends: gnome-shell (>= 51), nautilus | nemo'
			[[ $name != gnome_* ]] || printf '%s\n' 'Depends: gnome-core (= 1:51+1)' 'Recommends: gnome-shell, libreoffice-core:any'
			echo
		done
	else
		printf '%s\n' "$@" | sed -n 's/^APT::FTPArchive::Release::\(.*\)=\(.*\)$/\1: \2/p'
		find "${!#}" -type f -exec md5sum {} +
	fi
	;;
gpgv)
	[[ $MOCK_SIG != bad ]] || exit 1
	fingerprint=DF9B9C49EAA9298432589D76DA87E80D6294BE9B
	[[ $MOCK_SIG != other ]] || fingerprint=0000000000000000000000000000000000000000
	echo "[GNUPG:] VALIDSIG AEE99CA70C3EC4B31C7528430C5470136BD05CFB 2026-12-14 1 0 4 0 1 8 00 $fingerprint"
	;;
# Written down only while its folder is still there: the real one needs it.
gpgconf)
	if [[ $1 == --homedir && -d $2 ]]; then printf 'gpgconf %s\n' "$*" >>"$MOCK_LOG"; fi
	;;
xorriso)
	printf '%s\n' "$*" >>"$MOCK_LOG"
	while (($#)); do
		case $1 in
		-indev) indev=$2 && shift ;;
		-outdev) outdev=$2 && shift ;;
		-extract) cp -r "$MOCK_ISO$2" "$3" && shift 2 ;;
		-rm | -rm_r) while [[ ${2:-} == /* ]]; do shift; done ;;
		-map) mkdir -p "$MOCK_OUT$(dirname "$3")" && cp -r "$2" "$MOCK_OUT$3" && shift 2 ;;
		esac
		shift
	done
	[[ -z ${outdev:-} ]] || echo "image from $indev" >"$outdev"
	;;
esac
EOF
	chmod +x "$root/bin/mock"
	# The last three are what the system image is made with, by a script that is a stand-in here.
	for file in curl gpg gpgconf gpgv xorriso apt-get apt-cache apt-ftparchive dpkg-deb mmdebstrap tar2sqfs newuidmap; do
		ln -s mock "$root/bin/$file"
	done
	echo keyring >"$root/debian-archive-keyring.gpg"
	# Each initrd has the folder of its kernel's modules, in /lib or in /usr/lib; the graphical one has the
	# installer's gtkrc too, which names its theme and font, Debian's banner and its two icons.
	mkdir -p "$root/etc/gtk-2.0" "$root/lib/modules/$kernel" "$root/usr/lib/modules/$kernel" "$root/usr/share/graphics"
	echo "Debian's banner" >"$root/usr/share/graphics/logo_debian.png"
	echo "Debian's icon" | tee "$root/usr/share/graphics/note_icon.png" >"$root/usr/share/graphics/warning_icon.png"
	echo init >"$root/init"
	printf '%s\n' 'gtk-theme-name = "Clearlooks"' 'gtk-font-name="DejaVu Sans 9"' >"$root/etc/gtk-2.0/gtkrc"
	(cd "$root" && printf '%s\n' init lib lib/modules "lib/modules/$kernel" | cpio --quiet -o -H newc | gzip >"$iso/install.amd/initrd.gz")
	(cd "$root" && printf '%s\n' init etc etc/gtk-2.0 etc/gtk-2.0/gtkrc usr usr/lib usr/lib/modules "usr/lib/modules/$kernel" \
		usr/share usr/share/graphics usr/share/graphics/logo_debian.png usr/share/graphics/note_icon.png \
		usr/share/graphics/warning_icon.png |
		cpio --quiet -o -H newc | gzip >"$iso/install.amd/gtk/initrd.gz")
	# The menus, with Debian's resolution: 800 by 600 in GRUB, which the installer keeps, and in the kernel's
	# options with a BIOS. Its high-contrast menu has no picture.
	# After the two installs come Debian's other entries, in submenus and after them.
	grub_menu() {
		printf '%s\n' '  set gfxmode=800x600' '  set gfxpayload=keep' 'set theme=/boot/grub/theme/1' \
			"menuentry --hotkey=g 'Graphical install' {" '    set background_color=black' \
			'    linux    /install.amd/vmlinuz vga=788 --- quiet ' '    initrd   /install.amd/gtk/initrd.gz' '}' \
			"menuentry --hotkey=i 'Install' {" '    set background_color=black' \
			'    linux    /install.amd/vmlinuz vga=788 --- quiet ' '    initrd   /install.amd/initrd.gz' '}' \
			"submenu --hotkey=a 'Advanced options ...' {" '    set theme=/boot/grub/theme/1-1' \
			"    menuentry '... Expert install' {" '        linux    /install.amd/vmlinuz priority=low vga=788 --- ' '    }' '}' \
			"menuentry --hotkey=s 'Install with speech synthesis' {" \
			'    linux    /install.amd/vmlinuz vga=788 speakup.synth=soft --- quiet ' '}'
	}
	grub_menu >"$iso/boot/grub/grub.cfg"
	subtitle='    + label {text = "Debian GNU/Linux UEFI Installer menu" font = "Sans 10"}'
	printf '%s\n' 'title-text: "Debian GNU/Linux 13.8.0"' 'desktop-image: "/isolinux/splash.png"' "$subtitle" >"$iso/boot/grub/theme/1"
	printf '%s\n' 'title-text: "Debian GNU/Linux 13.8.0"' "$subtitle" >"$iso/boot/grub/theme/dark-1"
	printf '%s\n' 'label installgui' '	menu label ^Graphical install' \
		'	append vga=788 initrd=/install.amd/gtk/initrd.gz --- quiet ' >"$iso/isolinux/gtk.cfg"
	printf '%s\n' 'label install' '	menu label ^Install' '	kernel /install.amd/vmlinuz' \
		'	append vga=788 initrd=/install.amd/initrd.gz --- quiet ' >"$iso/isolinux/txt.cfg"
	# The menu's title starts with the character that makes the BIOS beep.
	printf 'menu title \aDebian GNU/Linux installer menu (BIOS mode)\n' >"$iso/isolinux/menu.cfg"
	printf '%s\n' 'include stdmenu.cfg' 'include gtk.cfg' 'include txt.cfg' 'menu begin advanced' '	include adtxt.cfg' \
		'menu end' 'include spk.cfg' >>"$iso/isolinux/menu.cfg"
	# The look of the menus: the background of both, the chosen entry's in GRUB, and its colours in the BIOS menu.
	echo "Debian's background" >"$iso/isolinux/splash.png"
	echo "Debian's highlight" >"$iso/boot/grub/theme/hl_c.png"
	printf 'menu color sel\t\t* #ffffffff #76a1d0ff *\nmenu color hotsel\t1;7;37;40 #ffffffff #76a1d0ff *\n' >"$iso/isolinux/stdmenu.cfg"
	echo 'Debian GNU/Linux 13.8.0 "Trixie" - Official amd64 NETINST with firmware 20261121-09:46' >"$iso/.disk/info"
	# The installer's list of its firmware: each file, the package it is in and that package's component.
	mkdir "$iso/firmware"
	printf '%s\n' '/usr/lib/firmware/rtl_nic/rtl8168h-2.fw     firmware-realtek_20250410-2_all.deb non-free-firmware' \
		'/usr/lib/firmware/amdgpu/green_sardine_asd.bin firmware-amd-graphics_20250410-2_all.deb non-free-firmware' \
		'/usr/lib/firmware/amdgpu/green_sardine_ce.bin  firmware-amd-graphics_20250410-2_all.deb non-free-firmware' \
		>"$iso/firmware/Contents-firmware"
	# The stable release's folder, with the index of the installer's own components.
	mkdir -p "$iso/dists/trixie/main/debian-installer/binary-amd64"
	echo 'udeb index' >"$iso/dists/trixie/main/debian-installer/binary-amd64/Packages.gz"
	# md5sum.txt lists files that change, ones that do not (the kernel's module packages among them) and the
	# file that says the base system is on the image.
	printf '%s  ./%s\n' d41d8cd98f00b204e9800998ecf8427e .disk/base_installable \
		0123456789abcdef0123456789abcdef install.amd/initrd.gz 0123456789abcdef0123456789abcdef \
		install.amd/gtk/initrd.gz 0123456789abcdef0123456789abcdef install.amd/xen/initrd.gz \
		0123456789abcdef0123456789abcdef boot/grub/grub.cfg \
		0123456789abcdef0123456789abcdef "pool/main/l/linux-signed-amd64/kernel-image-$kernel-di_6.12.117-1_amd64.udeb" \
		0123456789abcdef0123456789abcdef "pool/main/l/linux-signed-amd64/nic-modules-$kernel-di_6.12.117-1_amd64.udeb" \
		0123456789abcdef0123456789abcdef "pool/main/l/linux-signed-amd64/scsi-core-modules-$kernel-di_6.12.117-1_amd64.udeb" \
		0123456789abcdef0123456789abcdef pool/main/b/base-files/base-files_13.8_amd64.deb \
		0123456789abcdef0123456789abcdef pool/contrib/f/foo/foo_1_amd64.deb \
		0123456789abcdef0123456789abcdef pool/non-free-firmware/f/firmware/firmware-misc_1_all.deb \
		0123456789abcdef0123456789abcdef dists/trixie/Release \
		0123456789abcdef0123456789abcdef dists/trixie/main/debian-installer/binary-amd64/Packages.gz \
		>"$iso/md5sum.txt"
	cp "$iso/md5sum.txt" "$root/md5sum.txt"
	echo netinst >"$root/netinst.iso"
	echo sig >"$root/cd/SHA256SUMS.sign"
	# The checksums list the image by its version, among Debian Edu's and the Mac's.
	sum=$(sha256sum <"$root/netinst.iso" | cut -d' ' -f1)
	printf '%s  %s\n' "$sum" debian-13.8.0-amd64-netinst.iso "${sum//[0-9]/a}" debian-edu-13.8.0-amd64-netinst.iso \
		"${sum//[0-9]/b}" debian-mac-13.8.0-amd64-netinst.iso >"$root/cd/SHA256SUMS"
	# The setup's own downloads: the keys and the Flatpak remotes.
	for file in repo-signing-key.gpg githubcli-archive-keyring.gpg microsoft.asc key.asc 8793F200.pub gpg flathub.flatpakrepo \
		flatpark.flatpakrepo; do
		echo "the file $file" >"$root/cd/$file"
	done
	# Tare's own packages are given to it, built: all fourteen. The build is of a copy of this tree, whose packages are
	# made from the stand-ins, as those are.
	build_packages
	mkdir "$root/tree"
	cp -R installers logos "$root/tree/"
	packages_tree "$root/tree/packages"
	build=(env PATH="$root/bin:$PATH" MOCK_CD="$root/cd" MOCK_ISO="$iso" MOCK_OUT="$root/out" MOCK_LOG="$root/log"
		MOCK_DPKG_DEB="$(command -v dpkg-deb)" MOCK_GPG="$(command -v gpg)" TARE_NETINST="$root/netinst.iso"
		TARE_DEBIAN_KEYRING="$root/debian-archive-keyring.gpg" TARE_PACKAGES="$test_dir/packages"
		KEYS_DIR="$test_dir/source-keys/keys" bash "$root/tree/installers/build-debian-iso.sh" "$root/out.iso")
}

test_debian_iso() {
	local root="$test_dir/debian-iso" iso build out kernel subtitle output file name asked settings
	iso_stand_ins
	output=$(MOCK_SIG=good "${build[@]}" 2>"$root/notices")
	# Each stage as it starts.
	diff -u <(printf 'build-debian-iso: %s\n' "Taking Tare's packages from $test_dir/packages..." \
		"Checking Debian's signed checksums of its stable images..." \
		"Checking $root/netinst.iso against them..." "Adding the answers and Tare's look to the installer..." \
		"Downloading the setup's files: keys and Flatpak remotes..." \
		'Reading the package lists of Debian testing, Mozilla and GitHub...' \
		'Downloading the packages of Debian testing for the image, about 1.2 GB...' \
		'Downloading the packages of every language, about 0.5 GB...' \
		'Downloading the firmware that the installer knows, about 0.3 GB...' 'Indexing the packages...' \
		"Writing $root/out.iso...") "$root/notices"
	# At the end the agent that gpg started for the build's own keys is stopped, and its sockets' folder taken away.
	[[ $(grep -c '^gpgconf ' "$root/log") == 2 ]]
	grep -Eqx 'gpgconf --homedir /[^ ]+/gnupg --kill all' "$root/log"
	grep -Eqx 'gpgconf --homedir /[^ ]+/gnupg --remove-socketdir' "$root/log"
	[[ $(head -n 1 <<<"$output") == "build-debian-iso: $root/out.iso, from Debian GNU/Linux 13.8.0 \"Trixie\" - Official amd64 NETINST with firmware 20261121-09:46, with 7 packages of Debian testing (forky)" ]]
	# Then what takes the image's room, which is beside the image too: its parts, and its largest packages, each
	# with the packages on the image that depend on it or recommend it.
	diff -u <(tail -n +2 <<<"$output") "$root/out.sizes.txt"
	diff -u <(printf '%s\n' 'The image' "Debian testing's packages" \
		"Mozilla's and GitHub's packages, with their lists" "The setup's downloads" \
		"Debian's installer, its components and the firmware") <(sed -n '1,5s/^ *-\{0,1\}[0-9.]* MiB  //p' "$root/out.sizes.txt")
	grep -Fqx 'The 9 largest packages, and the packages on the image that ask for each:' "$root/out.sizes.txt"
	[[ $(grep -c '^ *0\.0 MiB  ' "$root/out.sizes.txt") -ge 9 ]]
	grep -Eqx ' +0\.0 MiB  gnome-shell  \(gnome-core, gnome\)' "$root/out.sizes.txt"
	grep -Eqx ' +0\.0 MiB  libreoffice-core  \(gnome\)' "$root/out.sizes.txt"
	grep -Eqx ' +0\.0 MiB  gnome-core  \(gnome\)' "$root/out.sizes.txt"
	grep -Eqx ' +0\.0 MiB  firefox' "$root/out.sizes.txt"
	# The largest first.
	[[ $(sed -n '8s/^ *[0-9.]* MiB  //p' "$root/out.sizes.txt") == 'libreoffice-core  (gnome)' ]]
	[[ $(<"$root/out.iso") == "image from $root/netinst.iso" ]]
	# apt's settings of the build, as apt reads them: neither settings file is this computer's, so no program that
	# those name is run before or after apt's work (Pre-Invoke, Post-Invoke and the like).
	settings=$(APT_CONFIG="$root/out.apt.conf" apt-config dump)
	grep -Fqx 'Dir::Etc::parts "/dev/null";' <<<"$settings"
	grep -Fqx 'Dir::Etc::main "/dev/null";' <<<"$settings"
	if grep -Eiq 'invoke|/etc/apt/apt\.conf' <<<"$settings"; then
		return 1
	fi
	# The package pool: apt asked for the installer's lists of packages (the base system, the standard utilities,
	# the desktop and GNOME without the apps left out, English), the kernel and the boot loader, the installer's
	# and the setup's own, and GRUB for BIOS apart, with the setup's pin among its settings.
	grep -q '^apt-get --print-uris -qq -y install ?priority(required) ?priority(important) ?priority(standard) task-desktop task-gnome-desktop task-english nautilus gnome-shell fonts-noto-color-emoji geoclue-2.0 malcontent linux-image-amd64 initramfs-tools grub-efi-amd64 .* installation-report .* git gh make firefox .*dconf-cli dconf-gsettings-backend libglib2.0-bin apt debconf flatpak fwupd gh git gpg gpgconf libcairo2 librsvg2-2 packagekit pkexec jq ripgrep shellcheck shfmt starship rustup fastfetch simple-scan gnome-boxes amberol libpam-fprintd libvirt-daemon-driver-storage-logical- libvirt-daemon-driver-storage-iscsi-$' "$root/log"
	# Then the same again with every language of the installer's list of tasks: each language's task, its
	# desktop's and its GNOME's, not its KDE's, and Mozilla's language packs for the Firefox on the image, its
	# version read sign for sign. Left out of them: the Noto fonts' extra weights, GIMP's manual and LibreOffice's
	# help in other languages than English.
	grep -q '^apt-get --print-uris -qq -y install ?priority(required) .* firefox .*libglib2.0-bin apt debconf flatpak fwupd gh git gpg gpgconf libcairo2 librsvg2-2 packagekit pkexec jq ripgrep shellcheck shfmt starship rustup fastfetch simple-scan gnome-boxes amberol libpam-fprintd libvirt-daemon-driver-storage-logical- libvirt-daemon-driver-storage-iscsi- task-japanese task-japanese-desktop task-japanese-gnome-desktop task-portuguese task-portuguese-desktop ?and(?name(^firefox-l10n-),?version(^162\[\.\]0\[~\]build1\$))$' "$root/log"
	# systemd-coredump is among the setup's own, for a system that has it from the start with crash dumps off.
	[[ $(grep -c '^apt-get --print-uris -qq -y install ?priority(required) .* gnome-shell-extension-manager systemd-coredump gnome-themes-extra ' "$root/log") == 2 ]]
	diff -u <(printf 'languages.pref: %s\n' 'Package: libreoffice-help-common libreoffice-help-en-us' 'Pin: release *' \
		'Pin-Priority: 500' '' 'Package: fonts-noto-cjk-extra fonts-noto-extra fonts-noto-ui-extra /^gimp-help-/ /^libreoffice-help-/' \
		'Pin: release *' 'Pin-Priority: -1') <(grep '^languages.pref: ' "$root/log" | sed -n '1,7p')
	grep -Fqx 'apt-get --print-uris -qq -y install grub-pc' "$root/log"
	grep -Fqx 'apt-get --download-only -qq -y -o APT::Status-Fd=3 install grub-pc' "$root/log"
	# The firmware: the installer finds what a computer needs among the packages of its own disc, which are Debian
	# stable's, and an install takes testing's of those names from the pool. The names are those of the installer's
	# list of its firmware, each once.
	grep -q -- "^-osirrox on -indev $root/netinst.iso -extract /firmware/Contents-firmware /.*/Contents-firmware\$" "$root/log"
	diff -u <(printf '%s\n' 'apt-cache policy firmware-amd-graphics' 'apt-cache policy firmware-realtek') \
		<(grep '^apt-cache policy firmware-' "$root/log")
	grep -Fqx 'apt-get --print-uris -qq -y install firmware-amd-graphics firmware-realtek' "$root/log"
	grep -Fqx 'apt-get --download-only -qq -y -o APT::Status-Fd=3 install firmware-amd-graphics firmware-realtek' "$root/log"
	for name in firmware-amd-graphics firmware-realtek; do
		file=pool/non-free-firmware/f/firmware-nonfree/${name}_20261019-1_all.deb
		[[ $(<"$out/$file") == "package $name" ]]
		grep -Fqx "Filename: $file" "$out/dists/forky/main/binary-amd64/Packages"
		grep -Fqx "$(md5sum <"$out/$file" | cut -d' ' -f1)  ./$file" "$out/md5sum.txt"
	done
	# gnome and gnome-core alone, for debian-late.sh's list from them.
	grep -Fqx 'apt-get download -qq gnome gnome-core' "$root/log"
	# Debian's packages are in the pool at their path on the mirror; Mozilla's and GitHub's beside their lists, under
	# the names apt gives them.
	[[ $(<"$out/pool/main/g/gnome-shell/gnome-shell_51.0-4+b1_amd64.deb") == 'package gnome-shell_51.0-4+b1_amd64.deb' ]]
	[[ $(<"$out/pool/main/l/libreoffice/libreoffice-core_26.8-1_amd64.deb") == 'package libreoffice-core_4%3a26.8-1_amd64.deb' ]]
	[[ -s $out/pool/main/g/grub2/grub-pc_2.14-5_amd64.deb ]]
	[[ -s $out/pool/main/m/meta-gnome3/gnome_51+1_amd64.deb && -s $out/pool/main/m/meta-gnome3/gnome-core_51+1_amd64.deb ]]
	[[ -s $out/tare/apt/archives/firefox_162.0_amd64.deb && -s $out/tare/apt/archives/gh_2.1_amd64.deb ]]
	[[ ! -e $out/pool/main/f || ! -e $out/pool/firefox_162.0_amd64.deb ]]
	diff -u <(printf '%s\n' cli.github.com_packages_dists_stable_InRelease cli.github.com_packages_dists_stable_main_binary-amd64_Packages packages.mozilla.org_apt_dists_mozilla_InRelease \
		packages.mozilla.org_apt_dists_mozilla_main_binary-amd64_Packages) <(ls "$out/tare/apt/lists")
	# Its index, for the codename of testing, under the image's own label, with the installer's components beside it.
	grep -Fqx 'Filename: pool/main/g/gnome-shell/gnome-shell_51.0-4+b1_amd64.deb' "$out/dists/forky/main/binary-amd64/Packages"
	# Each package with the priority Debian's own lists give it.
	grep -Fqx 'Priority: standard' <(grep -A1 -Fx 'Filename: pool/main/g/gnome-shell/gnome-shell_51.0-4+b1_amd64.deb' \
		"$out/dists/forky/main/binary-amd64/Packages")
	[[ $(gzip -dc "$out/dists/forky/main/binary-amd64/Packages.gz") == $(<"$out/dists/forky/main/binary-amd64/Packages") ]]
	grep -Fqx 'Label: tare-disc' "$out/dists/forky/Release"
	grep -Fqx 'Suite: testing' "$out/dists/forky/Release"
	grep -Fqx 'Codename: forky' "$out/dists/forky/Release"
	[[ $(<"$out/dists/forky/main/debian-installer/binary-amd64/Packages.gz") == 'udeb index' ]]
	diff -u <(printf '%s\n' 'gnome-shell 51.0-4+b1' 'grub-pc 2.14-5' 'libreoffice-core 26.8-1' 'gnome-core 51+1' 'gnome 51+1' \
		'firmware-amd-graphics 20261019-1' 'firmware-realtek 20261019-1') "$out/tare/pool"
	# The stable release's packages and folder go, the installer's components and the firmware stay, and so does
	# the file that says the base system is on the image: md5sum.txt follows.
	grep -q -- "-outdev $root/out.iso -rm_r /dists/trixie /dists/stable -- -rm /pool/main/b/base-files/base-files_13.8_amd64.deb /pool/contrib/f/foo/foo_1_amd64.deb -- .* -boot_image any replay$" "$root/log"
	if grep -Eq 'base-files|foo_1|dists/trixie' "$out/md5sum.txt" || grep -q -- '-rm /.disk' "$root/log"; then
		return 1
	fi
	grep -q '  \./\.disk/base_installable$' "$out/md5sum.txt"
	grep -q '  \./pool/non-free-firmware/f/firmware/firmware-misc_1_all.deb$' "$out/md5sum.txt"
	grep -q '  \./pool/main/l/linux-signed-amd64/nic-modules-.*\.udeb$' "$out/md5sum.txt"
	for file in pool/main/g/gnome-shell/gnome-shell_51.0-4+b1_amd64.deb dists/forky/Release tare/pool \
		tare/apt/archives/firefox_162.0_amd64.deb; do
		grep -Fqx "$(md5sum <"$out/$file" | cut -d' ' -f1)  ./$file" "$out/md5sum.txt"
	done
	# Without TARE_SYSTEM_IMAGE nothing of the system image is on it, and nothing was asked for it.
	[[ ! -e $out/live && ! -e $out/tare/system.packages && ! -e $out/pool/main/l/live-installer ]]
	[[ ! -e $out/dists/forky/main/debian-installer/binary-amd64/Packages ]]
	if grep -Eq '/live|live-installer|system-image|system\.packages|installer-apt' "$root/log" "$out/md5sum.txt" ||
		grep -Fq 'The system, as one file' "$root/out.sizes.txt"; then
		return 1
	fi
	# An empty TARE_SYSTEM_IMAGE, which a workflow passes for no, is as none: the same calls, words and files. Only the
	# name of the build's own folder is another each time.
	mv "$root/log" "$root/log.unset"
	mv "$out" "$root/out.unset"
	MOCK_SIG=good TARE_SYSTEM_IMAGE='' "${build[@]}" >/dev/null 2>"$root/notices.empty"
	diff -u "$root/notices" "$root/notices.empty"
	# Firmware that Debian testing does not have stays the installer's own file's, which is said, and the image is
	# built with the rest.
	local firmware_build=("${build[@]/#MOCK_LOG=*/MOCK_LOG=$root/log.firmware}")
	rm -r "$out"
	: >"$root/log.firmware"
	MOCK_SIG=good MOCK_GONE=firmware-realtek "${firmware_build[@]}" >/dev/null 2>"$root/notices.firmware"
	grep -Fqx "build-debian-iso: Debian testing has no firmware-realtek: an install takes the installer's own file of it" "$root/notices.firmware"
	grep -Fqx 'apt-get --print-uris -qq -y install firmware-amd-graphics' "$root/log.firmware"
	diff -u <(printf '%s\n' 'gnome-shell 51.0-4+b1' 'grub-pc 2.14-5' 'libreoffice-core 26.8-1' 'gnome-core 51+1' 'gnome 51+1' \
		'firmware-amd-graphics 20261019-1') "$out/tare/pool"
	# An installer with no list of its firmware finds none: the image is built without firmware in its pool, and says so.
	mv "$iso/firmware" "$root/firmware.aside"
	rm -r "$out"
	: >"$root/log.firmware"
	MOCK_SIG=good "${firmware_build[@]}" >/dev/null 2>"$root/notices.firmware"
	grep -Fqx "build-debian-iso: $root/netinst.iso has no list of its firmware (/firmware/Contents-firmware): the pool gets none" "$root/notices.firmware"
	if grep -q 'firmware-' "$root/log.firmware" "$out/tare/pool"; then
		return 1
	fi
	mv "$root/firmware.aside" "$iso/firmware"
	rm -r "$out"
	: >"$root/log.firmware"
	MOCK_SIG=good "${firmware_build[@]}" >/dev/null 2>&1
	diff -u <(sed -E 's#/tmp\.[A-Za-z0-9]{10}#/WORK#g' "$root/log.unset") <(sed -E 's#/tmp\.[A-Za-z0-9]{10}#/WORK#g' "$root/log")
	diff -u <(cd "$root/out.unset" && find . | LC_ALL=C sort) <(cd "$out" && find . | LC_ALL=C sort)
	rm -r "$root/out.unset"
	# The setup's downloads are on it, each under the SHA-256 of its address, with a list of them, and md5sum.txt
	# lists them all: keys and Flatpak remotes. No extension and no icons are among them, which are packages.
	diff -u - <(sed 's/^[0-9a-f]\{64\}  //' "$root/out/tare/downloads/index.txt" | LC_ALL=C sort) <<'EOF'
https://cli.github.com/packages/githubcli-archive-keyring.gpg
https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/8793F200.pub
https://dl.flathub.org/repo/flathub.flatpakrepo
https://dl.flatpark.org/flatpark.flatpakrepo
https://download.docker.com/linux/debian/gpg
https://downloads.claude.ai/claude-desktop/key.asc
https://packages.microsoft.com/keys/microsoft.asc
https://packages.mozilla.org/apt/repo-signing-key.gpg
EOF
	[[ $(find "$root/out/tare/downloads" -type f | wc -l) == 9 ]]
	[[ $(grep -c '  \./tare/downloads/' "$root/out/md5sum.txt") == 9 ]]
	for file in https://cli.github.com/packages/githubcli-archive-keyring.gpg https://dl.flatpark.org/flatpark.flatpakrepo \
		https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/8793F200.pub \
		https://downloads.claude.ai/claude-desktop/key.asc https://download.docker.com/linux/debian/gpg; do
		name=$(printf '%s' "$file" | sha256sum | cut -d' ' -f1)
		grep -Fqx "$name  $file" "$root/out/tare/downloads/index.txt"
		cmp -s "$root/cd/${file##*/}" "$root/out/tare/downloads/$name"
		grep -Fqx "$(md5sum <"$root/out/tare/downloads/$name" | cut -d' ' -f1)  ./tare/downloads/$name" "$root/out/md5sum.txt"
	done
	# Tare's own packages are on it, each under its name alone, and md5sum.txt lists them.
	diff -u <(printf '%s.deb\n' "${tare_package_names[@]}" | LC_ALL=C sort) <(LC_ALL=C ls "$out/tare/packages")
	for name in "${tare_package_names[@]}"; do
		cmp -s "$test_dir/packages/${name}"_*.deb "$out/tare/packages/$name.deb"
		grep -Fqx "$(md5sum <"$out/tare/packages/$name.deb" | cut -d' ' -f1)  ./tare/packages/$name.deb" "$out/md5sum.txt"
		# What each depends on is asked of apt by name with the system's set, of a choice the first: an install
		# takes it from the disc.
		for asked in $(dpkg-deb -f "$out/tare/packages/$name.deb" Depends | tr ',' '\n' | sed 's/^ *//; s/[ |(].*//'); do
			grep -q "^apt-get --print-uris -qq -y install ?priority(required) .* $asked\( .*\)\{0,1\}\$" "$root/log"
		done
	done
	# The suite the answers name, which the disc's own packages are of.
	grep -Fqx 'd-i mirror/suite string testing' installers/debian-preseed.cfg
	# Each initrd keeps what it had, with the answers and the three scripts added; md5sum.txt has its new sum.
	for file in install.amd/initrd.gz install.amd/gtk/initrd.gz; do
		rm -rf "$root/initrd"
		mkdir "$root/initrd"
		# -u: as the kernel does, a file that comes twice is the later one.
		(cd "$root/initrd" && gzip -dc "$root/out/$file" | cpio --quiet -idu)
		[[ $(<"$root/initrd/init") == init ]]
		cmp -s installers/debian-preseed.cfg "$root/initrd/preseed.cfg"
		cmp -s installers/debian-hooks.sh "$root/initrd/tare/debian-hooks.sh"
		cmp -s installers/debian-late.sh "$root/initrd/tare/debian-late.sh"
		cmp -s "$root/tree/installers/install.sh" "$root/initrd/tare/install.sh"
		[[ $(ls "$root/initrd/tare") == $'debian-hooks.sh\ndebian-late.sh\ninstall.sh' ]]
		grep -Fqx "$(md5sum <"$root/out/$file" | cut -d' ' -f1)  ./$file" "$root/out/md5sum.txt"
		# The graphical one alone has the look: Adwaita Sans, the rule that puts it in front of the installer's own
		# font, and the dark colours after the lines its gtkrc had.
		if [[ $file == */gtk/* ]]; then
			cmp -s installers/AdwaitaSans-Regular.ttf "$root/initrd/usr/share/fonts/truetype/adwaita/AdwaitaSans-Regular.ttf"
			cmp -s installers/debian-installer-fonts.conf "$root/initrd/etc/fonts/conf.d/30-tare.conf"
			diff -u <(cat "$root/etc/gtk-2.0/gtkrc" installers/debian-installer-gtkrc) "$root/initrd/etc/gtk-2.0/gtkrc"
		else
			[[ ! -e $root/initrd/usr && ! -e $root/initrd/etc ]]
		fi
	done
	# The font is the one the fontconfig rule names, and comes with its licence.
	if command -v fc-scan >/dev/null; then
		[[ $(fc-scan --format '%{family}' installers/AdwaitaSans-Regular.ttf) == 'Adwaita Sans'* ]]
	fi
	grep -Fq '<string>Adwaita Sans</string>' installers/debian-installer-fonts.conf
	grep -Fq 'SIL OPEN FONT LICENSE Version 1.1' installers/AdwaitaSans-LICENSE
	grep -Fqx "$(md5sum <"$root/out/boot/grub/grub.cfg" | cut -d' ' -f1)  ./boot/grub/grub.cfg" "$root/out/md5sum.txt"
	grep -Fqx '0123456789abcdef0123456789abcdef  ./install.amd/xen/initrd.gz' "$root/out/md5sum.txt"
	# The menu and the installer after it take full HD where the screen has it, and else the screen's own
	# resolution; with a BIOS, the kernel gets 1024 by 768. GRUB's background is a full-HD one, cut to the screen
	# from the corner with the mark and not stretched; the high-contrast menu keeps its plain ground.
	# Two entries in each menu: the install and the rescue mode, which is Debian's text install with
	# rescue/enable=true. Debian's other entries are gone, the one with speech that starts by itself among them.
	diff -u <(printf '%s\n' '  set gfxmode=1920x1080,auto' '  set gfxpayload=keep' 'set theme=/boot/grub/theme/1' \
		"menuentry --hotkey=g 'Install Tare' {" '    set background_color=black' \
		'    linux    /install.amd/vmlinuz vga=788 --- quiet ' '    initrd   /install.amd/gtk/initrd.gz' '}' \
		"menuentry --hotkey=r 'Rescue mode' {" '    set background_color=black' \
		'    linux    /install.amd/vmlinuz vga=788 rescue/enable=true --- quiet ' '    initrd   /install.amd/initrd.gz' '}') \
		"$root/out/boot/grub/grub.cfg"
	diff -u <(printf '%s\n' 'label rescue' '	menu label ^Rescue mode' '	kernel /install.amd/vmlinuz' \
		'	append vga=791 initrd=/install.amd/initrd.gz rescue/enable=true --- quiet ') \
		"$root/out/isolinux/txt.cfg"
	diff -u <(printf '%s\n' 'menu title Tare installer, based on Debian' 'include stdmenu.cfg' 'include gtk.cfg' \
		'include txt.cfg') "$root/out/isolinux/menu.cfg"
	diff -u <(printf '%s\n' 'title-text: "Tare, based on Debian testing"' 'desktop-image: "/tare/tare-menu.png"' \
		'desktop-image-scale-method: "crop"' 'desktop-image-h-align: "right"' 'desktop-image-v-align: "bottom"' \
		'terminal-height: "60%"' '    + label {text = "Installer menu (UEFI mode)" font = "Sans 10"}') "$root/out/boot/grub/theme/1"
	cmp -s logos/tare-menu.png "$root/out/tare/tare-menu.png"
	grep -Fqx "$(md5sum <logos/tare-menu.png | cut -d' ' -f1)  ./tare/tare-menu.png" "$root/out/md5sum.txt"
	diff -u <(printf '%s\n' 'title-text: "Tare, based on Debian testing"' '    + label {text = "Installer menu (UEFI mode)" font = "Sans 10"}') \
		"$root/out/boot/grub/theme/dark-1"
	grep -Fqx '	menu label ^Install Tare' "$root/out/isolinux/gtk.cfg"
	grep -Fqx '	append vga=791 initrd=/install.amd/gtk/initrd.gz --- quiet ' "$root/out/isolinux/gtk.cfg"
	# Tare's look: its banner and icons in the graphical installer alone, its background and brass in both menus.
	# The pictures are 8-bit PNGs, the icons with transparency. All but the banner are of the sizes of Debian's; the
	# installer takes a banner's height as it is and centres it, so one wider than 1024 would not fit with a BIOS.
	cmp -s logos/tare-banner.png "$root/initrd/usr/share/graphics/logo_debian.png"
	cmp -s logos/tare-banner.png "$root/initrd/usr/share/graphics/logo_debian_dark.png"
	cmp -s logos/tare-note.png "$root/initrd/usr/share/graphics/note_icon.png"
	cmp -s logos/tare-warning.png "$root/initrd/usr/share/graphics/warning_icon.png"
	cmp -s logos/tare-splash.png "$root/out/isolinux/splash.png"
	cmp -s logos/tare-highlight.png "$root/out/boot/grub/theme/hl_c.png"
	diff -u <(printf 'menu color sel\t\t* #ff1e1e1e #ffe5a50a *\nmenu color hotsel\t1;7;37;40 #ff1e1e1e #ffe5a50a *\n') \
		"$root/out/isolinux/stdmenu.cfg"
	[[ $(od -An -tu1 -j16 -N10 logos/tare-banner.png | tr -s ' ') == ' 0 0 4 0 0 0 0 120 8 2' ]]
	for file in note warning; do
		[[ $(od -An -tu1 -j16 -N10 "logos/tare-$file.png" | tr -s ' ') == ' 0 0 0 49 0 0 0 49 8 6' ]]
	done
	[[ $(od -An -tu1 -j16 -N10 logos/tare-splash.png | tr -s ' ') == ' 0 0 2 128 0 0 1 224 8 2' ]]
	[[ $(od -An -tu1 -j16 -N10 logos/tare-highlight.png | tr -s ' ') == ' 0 0 0 20 0 0 0 20 8 2' ]]
	pass 'Debian installer image: signed stable netinst, kernel and its modules, answers in both initrds, look, menus, package pool'
}

# Tare's own packages on the image: those of a folder, those the build makes itself, and the ones it refuses.
test_debian_iso_packages() {
	local root="$test_dir/debian-iso-packages" iso build out kernel subtitle output file building
	iso_stand_ins
	# It stops where the folder given does not have one of them.
	mkdir "$root/few"
	cp "$test_dir/packages"/tare-{archive-keyring,release}_*.deb "$root/few/"
	if output=$(MOCK_SIG=good "${build[@]/#TARE_PACKAGES=*/TARE_PACKAGES=$root/few}" 2>&1) ||
		[[ $output != *"$root/few does not have one package tare-branding"* ]]; then
		return 1
	fi
	# Without a folder of them it builds them itself, before anything else, with the version TARE_VERSION, or 0~dev.
	# The copy of the tree is no git clone, so the date of the packages is given.
	building=("${build[@]/#TARE_PACKAGES=*/SOURCE_DATE_EPOCH=1798000000}")
	MOCK_SIG=good "${building[@]}" >/dev/null 2>"$root/notices"
	[[ $(head -n 1 "$root/notices") == "build-debian-iso: Building Tare's packages..." ]]
	diff -u <(printf '%s.deb\n' "${tare_package_names[@]}" | LC_ALL=C sort) <(LC_ALL=C ls "$out/tare/packages")
	[[ $(dpkg-deb -f "$out/tare/packages/tare-release.deb" Package Version | xargs) == 'Package: tare-release Version: 0~dev' ]]
	[[ $(dpkg-deb -f "$out/tare/packages/tare-theme.deb" Version) == [0-9]*+tare0~dev ]]
	rm -r "$out"
	# Here Debian's testing has another codename, as after a release of Debian's: the image is built as before, with its
	# index of packages under that.
	MOCK_SIG=good MOCK_CODENAME=duke TARE_VERSION=0.1.0~rc.1 "${building[@]}" >/dev/null 2>&1
	[[ $(ls "$out/dists") == duke ]]
	grep -Fqx 'Codename: duke' "$out/dists/duke/Release"
	[[ $(dpkg-deb -f "$out/tare/packages/tare-branding.deb" Package Version | xargs) == 'Package: tare-branding Version: 0.1.0~rc.1' ]]
	# What that needs is asked for as packages/build.sh asks, and before anything is downloaded. Here the tools are
	# the stand-ins and what the script itself runs first.
	mkdir "$root/tools"
	for file in env bash dirname mktemp rm cpio gzip md5sum sha256sum tar jq; do
		ln -s "$(type -P "$file")" "$root/tools/$file"
	done
	if output=$(MOCK_SIG=good "${building[@]/#PATH=*/PATH=$root/bin:$root/tools}" 2>&1); then
		return 1
	fi
	diff -u <(printf '%s\n' "build-debian-iso: Building Tare's packages..." 'build: debhelper is required: make setup') - <<<"$output"
	# It stops at a repository key that is not the one the scripts check for, and at a list apt could not get.
	if output=$(MOCK_SIG=good MOCK_NO_KEY=7F38BBB59D064DBCB3D84D725612B36462313325 "${build[@]}" 2>&1) ||
		[[ $output != *'does not have the fingerprint 7F38BBB59D064DBCB3D84D725612B36462313325.'* ]]; then
		return 1
	fi
	# Without the installer's list of tasks among the packages, or a Firefox in Mozilla's lists, the languages
	# cannot be worked out.
	if output=$(MOCK_SIG=good MOCK_NO_TASKS=1 "${build[@]}" 2>&1) || [[ $output != *"Unable to read the installer's languages from tasksel-data"* ]]; then
		return 1
	fi
	if output=$(MOCK_SIG=good MOCK_NO_FIREFOX=1 "${build[@]}" 2>&1) || [[ $output != *"Mozilla's package lists have no Firefox."* ]]; then
		return 1
	fi
	if output=$(MOCK_SIG=good MOCK_NO_LIST=mozilla_InRelease "${build[@]}" 2>&1) ||
		[[ $output != *'The package list packages.mozilla.org did not download'* ]]; then
		return 1
	fi
	# So it does where the GNOME Shell of Debian testing, 51 here, is not one that an extension's package lists: GNOME
	# would switch it off. The top bar of these packages is for 46 and 47 alone.
	packages_for_shells '["46", "47"]' "$root/older-packages"
	if output=$(MOCK_SIG=good "${build[@]/#TARE_PACKAGES=*/TARE_PACKAGES=$root/older-packages}" 2>&1) ||
		[[ $output != *'tare-topbar@tare-os is not for GNOME Shell 51, which Debian testing has: it lists 46 47. The image is not built without it.'* ]]; then
		return 1
	fi
	# True USB Write Progress is another project's, which GNOME updates in each account: where it does not list that GNOME
	# Shell, the image is built, and the build says so. It says nothing where it does.
	packages_for_shells '["46", "51"]' "$root/older-usb" '["49", "50"]'
	MOCK_SIG=good "${build[@]/#TARE_PACKAGES=*/TARE_PACKAGES=$root/older-usb}" >/dev/null 2>"$root/notices"
	grep -Fqx "build-debian-iso: true-usb-progress@ktauchathuranga.github.io is not for GNOME Shell 51, which Debian testing has: it lists 49 50. It stays off until GNOME finds an update of it." "$root/notices"
	[[ $(grep -Fc 'is not for GNOME Shell' "$root/notices") == 1 ]]
	pass "Debian installer image: Tare's packages from a folder or built, and no image without one, a key, a list or an extension's GNOME Shell"
}

# The packages that Debian testing does not have, from their makers or from another place of Debian's.
test_debian_iso_tools() {
	local root="$test_dir/debian-iso-tools" iso build out kernel subtitle output name deb version
	iso_stand_ins
	# The setup installs the same eleven where apt has them (install.sh), and both leave the same two packages out with
	# Boxes.
	diff -u <(sed -n 's/^readonly \(system\|office\)_tools=(\(.*\))$/\2/p' installers/install.sh | xargs -n 1 | LC_ALL=C sort) \
		<(sed -n 's/^readonly optional_packages=(\(.*\))$/\1/p' installers/build-debian-iso.sh | xargs -n 1 | LC_ALL=C sort)
	[[ $(sed -n 's/^readonly optional_packages=(\(.*\))$/\1/p' installers/build-debian-iso.sh | wc -w) == 11 ]]
	for name in installers/install.sh installers/build-debian-iso.sh; do
		[[ $(grep -c '^readonly boxes_without=(libvirt-daemon-driver-storage-logical libvirt-daemon-driver-storage-iscsi)$' "$name") == 1 ]]
	done
	# The tools the setup can do without, where Debian testing does not have them, three of them here. Two have a
	# release of their maker's on GitHub, which says what the latest is and gives the SHA-256 of its file: shfmt's
	# file is the program, Starship's an archive with the program in it, beside a file that is not. The image gets
	# each as a package of Debian's name. rustup has no such release and is left out. So are Boxes, the fourth here,
	# and fingerprint sign-in, the fifth, which have no stand-in at all; with Boxes apt is told nothing of the two
	# packages it would leave out. The build names each as it finds out and again at its end, asks apt for the other
	# packages alone, and writes the image.
	echo 'shfmt, the program' >"$root/cd/shfmt_v3.15.0_linux_amd64"
	mkdir -p "$root/starship/doc"
	echo 'starship, the program' >"$root/starship/starship"
	chmod +x "$root/starship/starship"
	echo 'starship, its manual' >"$root/starship/doc/starship"
	tar -C "$root/starship" -czf "$root/cd/starship-x86_64-unknown-linux-musl.tar.gz" starship doc
	# maker_release PROJECT TAG FILE: GitHub's word on that release, with the file among others.
	maker_release() {
		jq -n --arg tag "$2" --arg file "$3" --arg sum "sha256:$(sha256sum <"$root/cd/$3" | cut -d' ' -f1)" \
			--arg address "https://github.com/$1/releases/download/$2/$3" '{tag_name: $tag, assets: [
				{name: "source.zip", browser_download_url: ($address + ".zip"), digest: "sha256:0"},
				{name: $file, browser_download_url: $address, digest: $sum},
				{name: ($file + ".sha256"), browser_download_url: ($address + ".sha256"), digest: "sha256:1"}]}' \
			>"$root/cd/${1//\//_}.json"
	}
	maker_release mvdan/sh v3.15.0 shfmt_v3.15.0_linux_amd64
	maker_release starship/starship v1.28.1 starship-x86_64-unknown-linux-musl.tar.gz
	: >"$root/log"
	MOCK_SIG=good MOCK_GONE='shfmt starship rustup gnome-boxes libpam-fprintd' GH_TOKEN='' "${build[@]}" >/dev/null 2>"$root/notices"
	diff -u <(for _ in 1 2; do
		printf 'build-debian-iso: Debian testing does not have %s now: %s\n' \
			shfmt "the image has its maker's release, 3.15.0, in its place." \
			starship "the image has its maker's release, 1.28.1, in its place." \
			rustup 'the image is built without it.' \
			gnome-boxes 'the image is built without it.' \
			libpam-fprintd 'the image is built without it.'
	done) <(grep -F 'does not have' "$root/notices")
	diff -u <(grep -F 'does not have' "$root/notices" | tail -n 5) <(tail -n 5 "$root/notices")
	if grep -F 'is not for GNOME Shell' "$root/notices"; then return 1; fi
	grep -q '^apt-get --print-uris -qq -y install ?priority(required) .* git gh make firefox .* libglib2.0-bin apt debconf flatpak fwupd gh git gpg gpgconf libcairo2 librsvg2-2 packagekit pkexec jq ripgrep shellcheck fastfetch simple-scan amberol$' "$root/log"
	if grep -Eq '^apt-get .* install .* (starship|shfmt|rustup|gnome-boxes|libpam-fprintd|libvirt-[a-z-]+)( |$)' "$root/log"; then return 1; fi
	[[ -s $root/out.iso ]]
	# Each of the two is a package of Debian's name, with the program in /usr/bin and nothing else of the release, in
	# the pool, its list and md5sum.txt. Its version is below any that Debian gives: once Debian testing has the
	# tool again, an upgrade puts Debian's package in its place.
	for name in shfmt starship; do
		deb=$(find "$out/pool/main/s/$name" -name '*.deb')
		version=$(dpkg-deb -f "$deb" Version)
		[[ $deb == "$out/pool/main/s/$name/${name}_${version}_amd64.deb" ]]
		[[ $(dpkg-deb -f "$deb" Package Architecture | xargs) == "Package: $name Architecture: amd64" ]]
		dpkg --compare-versions "$version" lt 0.0.1-1
		[[ $(dpkg-deb --fsys-tarfile "$deb" | tar -xO "./usr/bin/$name") == "$name, the program" ]]
		diff -u <(printf '%s\n' "-rwxr-xr-x root/root ./usr/bin/$name") \
			<(dpkg-deb --fsys-tarfile "$deb" | tar -tv | awk '$1 !~ /^d/ {print $1, $2, $NF}')
		grep -Fqx "$name $version" "$out/tare/pool"
		grep -Fqx "$(md5sum <"$deb" | cut -d' ' -f1)  ./${deb#"$out/"}" "$out/md5sum.txt"
	done
	[[ $(dpkg-deb -f "$out/pool/main/s/shfmt/shfmt_0~tare3.15.0_amd64.deb" Version) == '0~tare3.15.0' ]]
	[[ -s $out/pool/main/s/starship/starship_0~tare1.28.1_amd64.deb && ! -e $out/pool/main/r/rustup ]]
	# GitHub is asked without a token where the build has none, as above, where GH_TOKEN was empty, and with GH_TOKEN
	# where it has: on curl's input, since an argument is for every user of the computer to read. The download of the
	# file itself gets none.
	diff -u <(printf 'curl -fsS --proto =https --retry 3 --retry-all-errors -H Accept: application/vnd.github+json -o %s https://api.github.com/repos/%s/releases/latest\n' \
		RELEASE mvdan/sh RELEASE starship/starship) <(grep '^curl ' "$root/log" | sed 's# -o [^ ]* # -o RELEASE #')
	: >"$root/log"
	MOCK_SIG=good MOCK_GONE='shfmt libvirt-daemon-driver-storage-iscsi' GH_TOKEN=the-token "${build[@]}" >/dev/null 2>&1
	# Of the two packages left out with Boxes, one that apt does not know by name any more is not named to it: apt
	# gives nothing for a set that names a package it does not know, with the mark too.
	grep -q '^apt-get --print-uris -qq -y install ?priority(required) .* simple-scan gnome-boxes amberol libpam-fprintd libvirt-daemon-driver-storage-logical-$' "$root/log"
	grep -Fqx 'curl header: Authorization: Bearer the-token' "$root/log"
	[[ $(grep -c 'the-token' "$root/log") == 1 && $(grep -c '^curl .* -H @- ' "$root/log") == 1 ]]
	# It stops, and writes no image, where the file is not the one GitHub gives the SHA-256 of, where the release's
	# tag is no version, and where GitHub does not answer for the project.
	rm "$root/out.iso"
	echo 'another program' >"$root/cd/shfmt_v3.15.0_linux_amd64"
	if output=$(MOCK_SIG=good MOCK_GONE=shfmt "${build[@]}" 2>&1) ||
		[[ $output != *'shfmt_v3.15.0_linux_amd64 of mvdan/sh does not have the SHA-256 that GitHub gives for it.'* ]]; then
		return 1
	fi
	maker_release mvdan/sh latest shfmt_v3.15.0_linux_amd64
	if output=$(MOCK_SIG=good MOCK_GONE=shfmt "${build[@]}" 2>&1) ||
		[[ $output != *"The latest release of mvdan/sh has the tag 'latest', which is not a version."* ]]; then
		return 1
	fi
	rm "$root/cd/mvdan_sh.json"
	if output=$(MOCK_SIG=good MOCK_GONE=shfmt "${build[@]}" 2>&1) ||
		[[ $output != *'Unable to read the latest release of mvdan/sh, for shfmt, which Debian testing does not have now.'* ]]; then
		return 1
	fi
	[[ ! -e $root/out.iso ]]
	unset -f maker_release
	# rustup, Document Scanner and Amberol have no such release. Where Debian testing has none of them, the image gets
	# Debian's own package of each from another place of Debian's, the first that has one which installs on testing:
	# unstable, then testing as it was 7, 30, 90 and 180 days ago, from Debian's snapshots. Here unstable has all
	# three, and its rustup asks for what testing does not have; testing had a rustup that does not 30 days ago, and
	# not 7.
	rm -r "$out"
	: >"$root/log"
	MOCK_SIG=good MOCK_GONE='rustup simple-scan amberol' MOCK_UNFIT=rustup_1.28.0-1_amd64.deb \
		MOCK_ELSEWHERE='unstable:simple-scan:50.0-3 unstable:rustup:1.28.0-1 30:rustup:1.27.1-7 unstable:amberol:2026.1-1' \
		"${build[@]}" >/dev/null 2>"$root/notices"
	diff -u <(for _ in 1 2; do
		printf 'build-debian-iso: Debian testing does not have %s now: %s\n' \
			rustup "the image has Debian's 1.27.1-7 in its place, from testing as it was 30 days ago." \
			simple-scan "the image has Debian's 50.0-3 in its place, from unstable." \
			amberol "the image has Debian's 2026.1-1 in its place, from unstable."
	done) <(grep -F 'does not have' "$root/notices")
	# Each place is a source of the second apt alone, signed by Debian's keyring: for rustup unstable and then two
	# snapshots, which are older than their signatures are valid for, and for Document Scanner and Amberol unstable.
	diff -u <(printf 'elsewhere: %s\n' unstable SNAPSHOT SNAPSHOT unstable unstable) \
		<(sed -n -E 's#^(elsewhere: )Suites: (unstable)$#\1\2#p; s#^(elsewhere: )URIs: https://snapshot\.debian\.org/archive/debian/[0-9]{8}T000000Z$#\1SNAPSHOT#p' "$root/log")
	[[ $(grep -c '^elsewhere: Check-Valid-Until: no$' "$root/log") == 2 ]]
	[[ $(grep -c "^elsewhere: Signed-By: $root/debian-archive-keyring.gpg\$" "$root/log") == 5 ]]
	[[ $(grep -c '^elsewhere: Suites: testing$' "$root/log") == 2 ]]
	# Each package found is tried on testing, and the system's set names the three that fit by their files, so that
	# what they depend on comes with the set.
	diff -u <(printf 'apt-get -s -qq -y install FOLDER/%s\n' rustup_1.28.0-1_amd64.deb rustup_1.27.1-7_amd64.deb \
		simple-scan_50.0-3_amd64.deb amberol_2026.1-1_amd64.deb) <(grep '^apt-get -s -qq ' "$root/log" | sed 's# /[^ ]*/# FOLDER/#')
	grep -Eq '^apt-get --print-uris -qq -y install \?priority\(required\) .* jq ripgrep shellcheck shfmt starship /[^ ]+/rustup_1\.27\.1-7_amd64\.deb fastfetch /[^ ]+/simple-scan_50\.0-3_amd64\.deb gnome-boxes /[^ ]+/amberol_2026\.1-1_amd64\.deb libpam-fprintd libvirt-daemon-driver-storage-logical- libvirt-daemon-driver-storage-iscsi-$' "$root/log"
	# They are in the pool where Debian's mirror has them, in its list and in md5sum.txt; the rustup that did not fit
	# is nowhere on the image.
	[[ $(<"$out/pool/main/r/rustup/rustup_1.27.1-7_amd64.deb") == 'package rustup_1.27.1-7_amd64.deb' ]]
	[[ $(<"$out/pool/main/s/simple-scan/simple-scan_50.0-3_amd64.deb") == 'package simple-scan_50.0-3_amd64.deb' ]]
	[[ -z $(find "$out" -name 'rustup_1.28.0*') ]]
	grep -Fqx 'rustup 1.27.1-7' "$out/tare/pool"
	grep -Fqx 'simple-scan 50.0-3' "$out/tare/pool"
	[[ $(<"$out/pool/main/a/amberol/amberol_2026.1-1_amd64.deb") == 'package amberol_2026.1-1_amd64.deb' ]]
	grep -Fqx 'amberol 2026.1-1' "$out/tare/pool"
	grep -Fqx "$(md5sum <"$out/pool/main/s/simple-scan/simple-scan_50.0-3_amd64.deb" | cut -d' ' -f1)  ./pool/main/s/simple-scan/simple-scan_50.0-3_amd64.deb" "$out/md5sum.txt"
	# Where no place has one that fits, rustup is left out, as above. Not Document Scanner: the build stops, and
	# writes no image without it.
	rm "$root/out.iso"
	if output=$(MOCK_SIG=good MOCK_GONE=simple-scan MOCK_ELSEWHERE=unstable:simple-scan:50.0-3 \
		MOCK_UNFIT=simple-scan_50.0-3_amd64.deb "${build[@]}" 2>&1) ||
		[[ $output != *'Debian testing does not have simple-scan now, and neither unstable nor testing as it was 7, 30, 90 or 180 days ago has one that installs on it. The image is not built without it.'* ]]; then
		return 1
	fi
	[[ ! -e $root/out.iso ]]
	pass "Debian installer image: what Debian testing does not have, from its maker's release, unstable or a snapshot, or left out"
}

# The system on the image, as one file.
test_debian_iso_system() {
	local root="$test_dir/debian-iso-system" iso build out kernel subtitle output file
	iso_stand_ins
	# With TARE_SYSTEM_IMAGE=1 the image also has the system as one file, which installers/build-system-image.sh makes
	# from the disc's folder as it is by then: the pool with its index and Release file, Tare's packages and the
	# setup's downloads. The script is a stand-in here, which notes what it finds and whether apt's settings of the
	# build, which are not the new system's, reach it.
	cat >"$root/tree/installers/build-system-image.sh" <<'EOF'
#!/usr/bin/env bash
printf 'build-system-image %s\n' "$*" >>"$MOCK_LOG"
for file in "dists/$2/main/binary-amd64/Packages" "dists/$2/Release" tare/pool tare/packages/tare-release.deb tare/downloads/index.txt; do
	[[ -s $1/$file ]] || echo "build-system-image: no $file" >>"$MOCK_LOG"
done
components=dists/$2/main/debian-installer/binary-amd64/Packages
grep -Fqx "$(cd "$1" && md5sum "$components")" "$1/dists/$2/Release" ||
	echo "build-system-image: the Release file is older than the installer's index" >>"$MOCK_LOG"
[[ -z ${APT_CONFIG:-} ]] || echo "build-system-image: APT_CONFIG is set" >>"$MOCK_LOG"
if [[ -n ${MOCK_NO_SYSTEM:-} ]]; then
	echo 'build-system-image: the setup failed' >&2
	exit 1
fi
truncate -s 8M "$3"
printf '%s\n' 'base-files 14' 'fonts-cantarell 0.311-1' 'gnome 51+1' 'gnome-core 51+1' 'gnome-shell 51.0-4+b1' 'libcap2 1.0-1' \
	'lvm2 1.0-2' 'perl 5:1.0-1' \
	${MOCK_SYSTEM_HAS:+"$MOCK_SYSTEM_HAS"} >"$3.packages"
EOF
	chmod +x "$root/tree/installers/build-system-image.sh"
	# live-installer needs three of the installer's components, which the netinst must have: the build stops without
	# one of them, before it downloads anything of the pool.
	if output=$(MOCK_SIG=good TARE_SYSTEM_IMAGE=1 "${build[@]}" 2>&1) || [[ $output != *'has no squashfs-modules'* ]] ||
		grep -q '^apt-get ' "$root/log"; then
		return 1
	fi
	echo "0123456789abcdef0123456789abcdef  ./pool/main/l/linux-signed-amd64/squashfs-modules-$kernel-di_6.12.117-1_amd64.udeb" >>"$iso/md5sum.txt"
	if output=$(MOCK_SIG=good TARE_SYSTEM_IMAGE=1 "${build[@]}" 2>&1) || [[ $output != *'has no loop-modules'* ]]; then
		return 1
	fi
	echo "0123456789abcdef0123456789abcdef  ./pool/main/l/linux-signed-amd64/loop-modules-$kernel-di_6.12.117-1_amd64.udeb" >>"$iso/md5sum.txt"
	if output=$(MOCK_SIG=good TARE_SYSTEM_IMAGE=1 "${build[@]}" 2>&1) || [[ $output != *'has no attr-udeb'* ]]; then
		return 1
	fi
	echo '0123456789abcdef0123456789abcdef  ./pool/main/a/attr/attr-udeb_2.5.2-3_amd64.udeb' >>"$iso/md5sum.txt"
	# The index of the installer's components is a real one here, compressed: live-installer's stanza goes after it.
	printf '%s\n' 'Package: attr-udeb' 'Version: 1:2.5.2-3' '' | gzip >"$iso/dists/trixie/main/debian-installer/binary-amd64/Packages.gz"
	# The pool then has what an install takes from it for the computer it finds, and three packages more: one of them in
	# two versions, and one for every architecture.
	export MOCK_POOL='grub-efi-amd64 grub-efi-amd64-bin grub-efi-amd64-signed grub-pc-bin shim-signed efibootmgr intel-microcode amd64-microcode lvm2
		cryptsetup cryptsetup-initramfs mdadm btrfs-progs xfsprogs qemu-guest-agent spice-vdagent open-vm-tools perl
		libcap2_1.0-1_amd64 libcap2_2.0-1_amd64 fonts-cantarell_0.311-1_all'
	MOCK_SIG=good TARE_SYSTEM_IMAGE=1 "${build[@]}" >/dev/null 2>&1
	grep -q "^build-system-image /.*/disc forky /.*/disc/live/filesystem.squashfs$" "$root/log"
	if grep '^build-system-image: ' "$root/log"; then return 1; fi
	grep -q -- '-map [^ ]*/disc/live /live ' "$root/log"
	[[ $(stat -c %s "$out/live/filesystem.squashfs") == 8388608 && $(ls "$out/live") == filesystem.squashfs ]]
	diff -u <(printf '%s\n' 'base-files 14' 'fonts-cantarell 0.311-1' 'gnome 51+1' 'gnome-core 51+1' 'gnome-shell 51.0-4+b1' \
		'libcap2 1.0-1' 'lvm2 1.0-2' 'perl 5:1.0-1') \
		"$out/tare/system.packages"
	# What the system image has, at that version, is not in the pool a second time: not GNOME Shell and not perl, whose
	# version the name of its file does not have in full. LVM's tools are there, since the pool's are of another version,
	# and so are gnome and gnome-core, which debian-late.sh reads. The index, its Release file and the image's list are
	# of the pool as it then is.
	[[ ! -e $out/pool/main/g/gnome-shell && ! -e $out/pool/main/p/perl ]]
	[[ -s $out/pool/main/l/lvm2/lvm2_1.0-1_amd64.deb && -s $out/pool/main/m/meta-gnome3/gnome_51+1_amd64.deb ]]
	# Of a package that the pool has in two versions, only the one that the system image has goes. One for every
	# architecture goes as any other.
	[[ $(ls "$out/pool/main/l/libcap2") == libcap2_2.0-1_amd64.deb && ! -e $out/pool/main/f/fonts-cantarell ]]
	diff -u <(cd "$out" && find pool -name '*.deb' | LC_ALL=C sort) \
		<(sed -n 's/^Filename: //p' "$out/dists/forky/main/binary-amd64/Packages" | LC_ALL=C sort)
	[[ $(gzip -dc "$out/dists/forky/main/binary-amd64/Packages.gz") == $(<"$out/dists/forky/main/binary-amd64/Packages") ]]
	diff -u <(printf '%s\n' 'amd64-microcode 1.0-1' 'btrfs-progs 1.0-1' 'cryptsetup 1.0-1' 'cryptsetup-initramfs 1.0-1' 'efibootmgr 1.0-1' \
		'firmware-amd-graphics 20261019-1' 'firmware-realtek 20261019-1' \
		'gnome 51+1' 'gnome-core 51+1' 'grub-efi-amd64 1.0-1' 'grub-efi-amd64-bin 1.0-1' 'grub-efi-amd64-signed 1.0-1' \
		'grub-pc 2.14-5' 'grub-pc-bin 1.0-1' 'intel-microcode 1.0-1' 'libcap2 2.0-1' 'libreoffice-core 26.8-1' 'lvm2 1.0-1' 'mdadm 1.0-1' \
		'open-vm-tools 1.0-1' 'qemu-guest-agent 1.0-1' 'shim-signed 1.0-1' 'spice-vdagent 1.0-1' 'xfsprogs 1.0-1') \
		<(LC_ALL=C sort "$out/tare/pool")
	grep -A 4 -Fx 'Package: grub-pc' "$out/dists/forky/main/binary-amd64/Packages" | grep_all -Fx 'Priority: optional'
	diff -u <(cd "$out" && find dists/forky -type f ! -path dists/forky/Release -exec md5sum {} + | LC_ALL=C sort) \
		<(grep -E '^[0-9a-f]{32}  ' "$out/dists/forky/Release" | LC_ALL=C sort)
	grep -Fqx "$(md5sum <"$out/dists/forky/Release" | cut -d' ' -f1)  ./dists/forky/Release" "$out/md5sum.txt"
	if grep -Eq '/(gnome-shell|perl|fonts-cantarell)_|/libcap2_1' "$out/md5sum.txt"; then return 1; fi
	# The Release file is written after live-installer is in the index, for the system image to be built from, and again
	# after the pool has lost what that one has. The pool itself is read once.
	diff -u <(printf '%s\n' packages live-installer release system release) <(sed -n -E 's/^installer-apt: .*/live-installer/p
		s/^apt-ftparchive .* packages .*/packages/p; s/^apt-ftparchive .* release .*/release/p
		s/^build-system-image .*/system/p' "$root/log" | uniq)
	for file in live/filesystem.squashfs tare/system.packages pool/main/l/live-installer/live-installer_58_amd64.udeb \
		dists/forky/main/debian-installer/binary-amd64/Packages dists/forky/main/debian-installer/binary-amd64/Packages.gz; do
		grep -Fqx "$(md5sum <"$out/$file" | cut -d' ' -f1)  ./$file" "$out/md5sum.txt"
	done
	# The component is of the stable release, the one the installer is of, and signed by Debian's keyring. In the
	# index it is where the disc has it; the list of the new system's packages does not have it.
	diff -u <(printf 'installer-apt: %s\n' 'Types: deb' 'URIs: http://deb.debian.org/debian' 'Suites: trixie' \
		'Components: main/debian-installer' "Signed-By: $root/debian-archive-keyring.gpg") <(grep '^installer-apt: ' "$root/log")
	diff -u <(printf '%s\n' 'Package: attr-udeb' 'Version: 1:2.5.2-3' '' 'Package: live-installer' 'Version: 58' \
		'Architecture: amd64' 'Filename: pool/main/l/live-installer/live-installer_58_amd64.udeb' 'Size: 25' '') \
		"$out/dists/forky/main/debian-installer/binary-amd64/Packages"
	gzip -dc "$out/dists/forky/main/debian-installer/binary-amd64/Packages.gz" |
		cmp - "$out/dists/forky/main/debian-installer/binary-amd64/Packages"
	[[ $(<"$out/pool/main/l/live-installer/live-installer_58_amd64.udeb") == 'component live-installer' ]]
	if grep -q live-installer "$out/tare/pool" "$out/dists/forky/main/binary-amd64/Packages"; then return 1; fi
	# Its room is a line of the report, and not counted again in the last one, what is left of the image.
	diff -u <(printf '%s\n' 'The image' "Debian testing's packages" \
		"Mozilla's and GitHub's packages, with their lists" "The setup's downloads" 'The system, as one file' \
		"Debian's installer, its components and the firmware") <(sed -n '1,6s/^ *-\{0,1\}[0-9.]* MiB  //p' "$root/out.sizes.txt")
	grep -Eqx ' +8\.0 MiB  The system, as one file' "$root/out.sizes.txt"
	awk 'NR == 1 {left = $1} NR > 1 && NR <= 6 {left -= $1} END {exit !(left > -0.4 && left < 0.4)}' "$root/out.sizes.txt"
	# No image is written where the system image cannot be made, whose script says why, or where Debian's mirror does
	# not give live-installer. The switch is 1 or nothing.
	rm "$root/out.iso"
	if output=$(MOCK_SIG=good MOCK_NO_SYSTEM=1 TARE_SYSTEM_IMAGE=1 "${build[@]}" 2>&1) ||
		[[ $(tail -n 1 <<<"$output") != 'build-system-image: the setup failed' ]]; then
		return 1
	fi
	if output=$(MOCK_SIG=good MOCK_NO_LIVE=1 TARE_SYSTEM_IMAGE=1 "${build[@]}" 2>&1) ||
		[[ $output != *'Unable to download live-installer'* ]]; then
		return 1
	fi
	# Nor where the pool would be without what an install takes from it for the computer it finds. A system image that has
	# it is not one for every computer: the installer's GRUB step fails where the system has parts of the GRUB for the
	# other kind of firmware.
	if output=$(MOCK_SIG=good TARE_SYSTEM_IMAGE=1 \
		MOCK_SYSTEM_HAS=$'grub-pc-bin 1.0-1\ngrub-efi-amd64-bin 1.0-1\ngrub-efi-amd64-signed 1.0-1\nshim-signed 1.0-1\nefibootmgr 1.0-1' \
		"${build[@]}" 2>&1) ||
		[[ $output != *'The pool does not have grub-efi-amd64-bin, grub-efi-amd64-signed, shim-signed, efibootmgr, grub-pc-bin, which an install takes from there'* ]]; then
		return 1
	fi
	# The same for one that the pool never had.
	if output=$(MOCK_SIG=good MOCK_POOL=${MOCK_POOL/ shim-signed/} TARE_SYSTEM_IMAGE=1 "${build[@]}" 2>&1) ||
		[[ $output != *'The pool does not have shim-signed, which an install takes from there'* ]]; then
		return 1
	fi
	# And every one of them is asked for, but for the three that this pool always has.
	if output=$(MOCK_SIG=good MOCK_POOL=perl TARE_SYSTEM_IMAGE=1 "${build[@]}" 2>&1) ||
		[[ $output != *"The pool does not have grub-efi-amd64, grub-efi-amd64-bin, grub-efi-amd64-signed, shim-signed, efibootmgr, grub-pc-bin, intel-microcode, amd64-microcode, lvm2, cryptsetup, cryptsetup-initramfs, mdadm, btrfs-progs, xfsprogs, qemu-guest-agent, spice-vdagent, open-vm-tools, which an install takes from there"* ]]; then
		return 1
	fi
	if output=$(MOCK_SIG=good MOCK_SYSTEM_HAS=$'grub-pc 2.14-5\nxfsprogs 1.0-1' TARE_SYSTEM_IMAGE=1 "${build[@]}" 2>&1) ||
		[[ $output != *'The pool does not have grub-pc, xfsprogs, which an install takes from there'* ]]; then
		return 1
	fi
	# The firmware is the computer's too: a system image that came to have one of its packages is not built.
	if output=$(MOCK_SIG=good MOCK_SYSTEM_HAS='firmware-realtek 20261019-1' TARE_SYSTEM_IMAGE=1 "${build[@]}" 2>&1) ||
		[[ $output != *'The pool does not have firmware-realtek, which an install takes from there'* ]]; then
		return 1
	fi
	if output=$(MOCK_SIG=good TARE_SYSTEM_IMAGE=yes "${build[@]}" 2>&1) || [[ $output != *'TARE_SYSTEM_IMAGE is 1 or nothing'* ]]; then
		return 1
	fi
	[[ ! -e $root/out.iso ]]
	pass 'Debian installer image: the system on it as one file, the pool without what that has, live-installer, refusals'
}

# The folder kept between builds, what stops a build, and what makes the image: the workflows and the Makefile.
test_debian_iso_refusals() {
	local root="$test_dir/debian-iso-refusals" iso build out kernel subtitle cached output file
	iso_stand_ins
	# With a folder kept between builds (TARE_CACHE), the first build downloads the netinst image and the
	# packages into it. The sets after the first already find theirs there.
	cp "$root/netinst.iso" "$root/cd/debian-13.8.0-amd64-netinst.iso"
	cached=("${build[@]/#TARE_NETINST=*/TARE_CACHE=$root/cache}")
	# Not every sort and comm agree on a language's order, and by what they say packages are taken out of the folder.
	# These two agree on the order of the bytes alone: in any other, sort turns it round and comm finds nothing in use.
	# shellcheck disable=SC2016 # the stand-ins' own variables
	printf '%s\n' '#!/bin/sh' '[ "${LC_ALL:-}" = C ] || set -- -r "$@"' "exec $(command -v sort) \"\$@\"" >"$root/bin/sort"
	# shellcheck disable=SC2016
	printf '%s\n' '#!/bin/sh' "[ \"\${LC_ALL:-}\" != C ] || exec $(command -v comm) \"\$@\"" 'exec cat' >"$root/bin/comm"
	chmod +x "$root/bin/sort" "$root/bin/comm"
	: >"$root/log"
	MOCK_SIG=good "${cached[@]}" >/dev/null 2>"$root/notices"
	grep -Fqx 'build-debian-iso: Downloading debian-13.8.0-amd64-netinst.iso...' "$root/notices"
	diff -u <(printf "build-debian-iso: %s packages are in $root/cache/packages\n" '0 of these 4' '4 of these 4' '0 of these 1' \
		'0 of these 2') <(grep ' packages are in ' "$root/notices")
	[[ $(grep -c '^fetched ' "$root/log") == 7 && $(<"$root/out.iso") == "image from $root/cache/debian-13.8.0-amd64-netinst.iso" ]]
	diff -u <(printf '%s\n' firefox_162.0_amd64.deb firmware-amd-graphics_20261019-1_all.deb firmware-realtek_20261019-1_all.deb \
		gh_2.1_amd64.deb gnome-shell_51.0-4+b1_amd64.deb grub-pc_2.14-5_amd64.deb \
		libreoffice-core_4%3a26.8-1_amd64.deb) <(ls "$root/cache/packages")
	# The next build takes from the folder what still matches the signed checksums, the image and each package,
	# downloads again the one package that does not, and drops the one it has no use for.
	echo broken >"$root/cache/packages/gh_2.1_amd64.deb"
	echo old >"$root/cache/packages/gh_2.0_amd64.deb"
	rm "$root/cd/debian-13.8.0-amd64-netinst.iso" "$root/out.iso"
	: >"$root/log"
	MOCK_SIG=good "${cached[@]}" >/dev/null 2>"$root/notices"
	grep -Fqx "build-debian-iso: Taking debian-13.8.0-amd64-netinst.iso from $root/cache..." "$root/notices"
	diff -u <(printf "build-debian-iso: %s packages are in $root/cache/packages\n" '3 of these 4' '4 of these 4' '1 of these 1' \
		'2 of these 2') <(grep ' packages are in ' "$root/notices")
	[[ $(grep '^fetched ' "$root/log") == 'fetched gh_2.1_amd64.deb' ]]
	[[ $(<"$root/cache/packages/gh_2.1_amd64.deb") == 'package gh_2.1_amd64.deb' && ! -e $root/cache/packages/gh_2.0_amd64.deb ]]
	[[ $(<"$root/out/tare/apt/archives/gh_2.1_amd64.deb") == 'package gh_2.1_amd64.deb' ]]
	rm "$root/bin/sort" "$root/bin/comm"
	# An image in the folder that is not the one the checksums list is downloaded again.
	echo changed >"$root/cache/debian-13.8.0-amd64-netinst.iso"
	if output=$(MOCK_SIG=good "${cached[@]}" 2>&1) || [[ $output != *'Unable to download'*'debian-13.8.0-amd64-netinst.iso'* ]]; then
		return 1
	fi
	rm -r "$root/cache"
	# It stops at a bad signature, another key, an image that is not the one the checksums list, checksums with no
	# such image, kernel modules of another version than the installer's kernel, and a menu that changed.
	rm "$root/out.iso"
	if output=$(MOCK_SIG=bad "${build[@]}" 2>&1) || [[ $output != *'do not have a good signature'* ]]; then
		return 1
	fi
	if output=$(MOCK_SIG=other "${build[@]}" 2>&1) || [[ $output != *'are not signed by the key DF9B9C49'* ]]; then
		return 1
	fi
	echo changed >"$root/netinst.iso"
	if output=$(MOCK_SIG=good "${build[@]}" 2>&1) || [[ $output != *"does not match Debian's signed checksum"* ]]; then
		return 1
	fi
	echo netinst >"$root/netinst.iso"
	cp "$root/cd/SHA256SUMS" "$root/SHA256SUMS"
	sed -i '/  debian-13/d' "$root/cd/SHA256SUMS"
	if output=$(MOCK_SIG=good "${build[@]}" 2>&1) ||
		[[ $output != *"Debian's checksums do not list one debian-VERSION-amd64-netinst.iso."* ]]; then
		return 1
	fi
	cp "$root/SHA256SUMS" "$root/cd/SHA256SUMS"
	sed -i "s#nic-modules-$kernel-di#nic-modules-6.12.118+deb13-amd64-di#" "$iso/md5sum.txt"
	if output=$(MOCK_SIG=good "${build[@]}" 2>&1) || [[ $output != *"debian-13.8.0-amd64-netinst.iso does not fit together: the installer in /install.amd/initrd.gz has the kernel $kernel, and the image's kernel modules are for 6.12.117+deb13-amd64, 6.12.118+deb13-amd64."* ]]; then
		return 1
	fi
	[[ ! -e $root/out.iso ]]
	cp "$root/md5sum.txt" "$iso/md5sum.txt"
	echo "menuentry 'Graphical install' {" >"$iso/boot/grub/grub.cfg"
	if output=$(MOCK_SIG=good "${build[@]}" 2>&1) ||
		[[ $output != *"/boot/grub/grub.cfg no longer has: menuentry --hotkey=g 'Graphical install'"* ]]; then
		return 1
	fi
	[[ ! -e $root/out.iso ]]
	grub_menu | sed 1d >"$iso/boot/grub/grub.cfg"
	echo 'title-text: "Debian"' >"$iso/boot/grub/theme/1"
	if output=$(MOCK_SIG=good "${build[@]}" 2>&1) ||
		[[ $output != *'/boot/grub/theme/1 no longer has a line like: title-text: "Debian GNU/Linux '* ]]; then
		return 1
	fi
	printf '%s\n' 'title-text: "Debian GNU/Linux 13.8.0"' "$subtitle" >"$iso/boot/grub/theme/1"
	# So does a menu whose resolution is no longer set where it was.
	if output=$(MOCK_SIG=good "${build[@]}" 2>&1) ||
		[[ $output != *'/boot/grub/grub.cfg no longer has: set gfxmode=800x600'* ]]; then
		return 1
	fi
	[[ ! -e $root/out.iso ]]
	(cd "$root" && printf '%s\n' init usr usr/lib usr/lib/modules "usr/lib/modules/$kernel" |
		cpio --quiet -o -H newc | gzip >"$iso/install.amd/gtk/initrd.gz")
	if output=$(MOCK_SIG=good "${build[@]}" 2>&1) ||
		[[ $output != *'/install.amd/gtk/initrd.gz no longer has /etc/gtk-2.0/gtkrc with its theme and font.'* ]]; then
		return 1
	fi
	# So does an installer that has its icons under other names.
	(cd "$root" && printf '%s\n' init etc etc/gtk-2.0 etc/gtk-2.0/gtkrc usr usr/lib usr/lib/modules \
		"usr/lib/modules/$kernel" usr/share usr/share/graphics usr/share/graphics/logo_debian.png |
		cpio --quiet -o -H newc | gzip >"$iso/install.amd/gtk/initrd.gz")
	if output=$(MOCK_SIG=good "${build[@]}" 2>&1) ||
		[[ $output != *'/install.amd/gtk/initrd.gz no longer has its picture /usr/share/graphics/note_icon.png.'* ]]; then
		return 1
	fi
	[[ ! -e $root/out.iso ]]
	unset -f grub_menu
	# The two workflows that build the image give that step the job's token, for GitHub's API.
	for file in release image; do
		grep -A 2 -Fx '      - name: Build the image' ".github/workflows/$file.yml" |
			grep_all -Fx "          GH_TOKEN: \${{ github.token }}"
	done
	# A release's image has the system as one file, and is too large to be a file of the release: it goes to the
	# bucket before the release is made, whose notes say where it is. A prerelease's is not put at the top.
	grep -Fqx '          TARE_SYSTEM_IMAGE=1 TARE_PACKAGES=dist/packages installers/build-debian-iso.sh dist/tare-amd64.iso' \
		.github/workflows/release.yml
	if sed -n '/^      - name: Publish release$/,$p' .github/workflows/release.yml | grep -E 'dist/tare-amd64\.iso( |\)|$)'; then
		return 1
	fi
	diff -u <(printf '      - name: Publish %s\n' 'the image' release) \
		<(grep -E '^      - name: Publish (the image|release)$' .github/workflows/release.yml)
	grep -Fq "https://download.tareos.dev/\$RELEASE_TAG/tare-amd64.iso" .github/workflows/release.yml
	grep -Fq 'https://download.tareos.dev/tare-amd64.iso' README.md
	sed -n '/^      - name: Publish the image$/,/^      - name: Publish release$/p' .github/workflows/release.yml |
		sed -n '/^        run: |$/,$p' | sed '1d;$d; s/^          //' >"$root/publish-image"
	mkdir "$root/aws"
	# shellcheck disable=SC2016 # the stand-in expands its own arguments
	printf '#!/bin/bash\necho "${@: -1}" >>"%s/sent"\n' "$root" >"$root/aws/aws"
	chmod +x "$root/aws/aws"
	(cd "$root" && PATH=$root/aws:$PATH RELEASE_TAG=v1.2.0-rc.1 R2_ACCOUNT_ID=account bash -e publish-image)
	(cd "$root" && PATH=$root/aws:$PATH RELEASE_TAG=v1.2.0 R2_ACCOUNT_ID=account bash -e publish-image)
	diff -u <(printf 's3://tare-download/%s\n' v1.2.0-rc.1/tare-amd64.iso v1.2.0/tare-amd64.iso tare-amd64.iso) "$root/sent"
	# make iso builds Tare's packages first, and gives the image those. The cache is the Makefile's own folder here,
	# also under make iso CACHE=DIR, which runs these tests with CACHE in their environment: test takes it out.
	# SYSTEM_IMAGE is taken out for the same reason, and given it passes the switch on.
	unset SYSTEM_IMAGE
	make -n iso SYSTEM_IMAGE=1 |
		grep_all -Fx 'TARE_CACHE=dist/cache TARE_SYSTEM_IMAGE=1 TARE_PACKAGES=dist/packages installers/build-debian-iso.sh dist/tare-amd64.iso'
	make -n iso-system |
		grep_all -Fx 'TARE_CACHE=dist/cache TARE_SYSTEM_IMAGE=1 TARE_PACKAGES=dist/packages installers/build-debian-iso.sh dist/tare-amd64.iso'
	# Both run the tests first. make iso-untested and make iso-system-untested build the same images without them,
	# for a computer where the tests do not pass: still after the lint and the packages.
	for name in iso iso-system; do
		make -n "$name" | grep_all -Fx 'bash test'
		output=$(make -n "$name-untested")
		if grep -Fx 'bash test' <<<"$output"; then return 1; fi
		grep -q '^dist/cache/lint-tools/shellcheck -- ' <<<"$output"
		diff -u <(make -n "$name" | grep -E '^(packages/|TARE_|cd dist )') <(grep -E '^(packages/|TARE_|cd dist )' <<<"$output")
	done
	make -n iso-system-untested | grep_all -F ' TARE_SYSTEM_IMAGE=1 '
	if make -n iso-untested | grep_all -F TARE_SYSTEM_IMAGE; then return 1; fi
	output=$(make -n iso DEBIAN_FOLDER=)
	grep -Fqx "TARE_SOURCES=dist/cache/sources packages/build.sh '0~dev' dist/packages" <<<"$output"
	grep -Fqx 'TARE_CACHE=dist/cache TARE_PACKAGES=dist/packages installers/build-debian-iso.sh dist/tare-amd64.iso' <<<"$output"
	[[ $(grep -E '^(TARE_SOURCES=|TARE_CACHE=)' <<<"$output" | head -n 1) == TARE_SOURCES=* ]]
	# The releases that three of the packages are made from are kept in the cache too, and with no cache not at all.
	make -n packages CACHE= DEBIAN_FOLDER= | grep_all -Fx "packages/build.sh '0~dev' dist/packages"
	# make clean takes away what the targets build, and leaves the cache and what else is in dist.
	mkdir -p "$root/clean/dist/"{cache,packages,boot-test,install-test,other}
	touch "$root/clean/dist/tare-amd64."{iso,iso.sha256,sizes.txt}
	make -C "$root/clean" -f "$PWD/Makefile" clean >/dev/null
	[[ $(ls "$root/clean/dist") == $'cache\nother' ]]
	pass 'Debian installer image: the folder kept between builds, refusals, the workflows, make iso and make clean'
}

# The system as one file: build-system-image.sh makes a root folder with mmdebstrap, installs in it as the installer
# does, runs the late hook in it and packs it. mmdebstrap is a stand-in that makes a small folder, runs each hook on it
# and gives it as a tar; what the hooks run in the folder (chroot) writes down its call and does what is checked here.
test_system_image() {
	local root="$test_dir/system-image" output name late extra
	local -a build
	mkdir -p "$root/bin" "$root/image" "$root/disc/pool/main/g" "$root/disc/dists/forky" "$root/disc/tare/"{packages,downloads} \
		"$root/disc/tare/apt/"{lists,archives}
	cat >"$root/bin/mock" <<'EOF'
#!/usr/bin/env bash
name=${0##*/}
printf '%s %s\n' "$name" "$*" >>"$MOCK_LOG"
case $name in
mmdebstrap)
	# None of the caller's settings reach the build.
	printf 'settings: %s\n' "${APT_CONFIG-}${TARE_DOWNLOADS-}" >>"$MOCK_LOG"
	folder=$(mktemp -d)
	mkdir -p "$folder"/{etc/apt/{apt.conf.d,preferences.d,sources.list.d},tmp,var/{tmp,cache/apt/archives,log,lib/{dbus,systemd,apt/lists/partial}}}
	echo 'Apt::Install-Recommends false;' >"$folder/etc/apt/apt.conf.d/00mmdebstrap"
	echo 0123456789abcdef >"$folder/etc/machine-id"
	echo 'nameserver 192.0.2.1' >"$folder/etc/resolv.conf"
	echo builder >"$folder/etc/hostname"
	echo 'deb copy://elsewhere forky main' >"$folder/etc/apt/sources.list"
	touch "$folder/var/lib/dbus/machine-id" "$folder/var/lib/systemd/random-seed" "$folder/var/tmp/left"
	# mmdebstrap's own settings for apt, which it still needs once the hooks have run.
	touch "$folder/tmp/mmdebstrap.apt.conf.abc"
	# What the package ssl-cert makes as it is installed: a key, its certificate and the link by the certificate's hash.
	mkdir -p "$folder"/etc/ssl/{private,certs}
	echo key >"$folder/etc/ssl/private/ssl-cert-snakeoil.key"
	echo certificate | tee "$folder/etc/ssl/certs/ssl-cert-snakeoil.pem" >"$folder/etc/ssl/certs/other.pem"
	ln -s ssl-cert-snakeoil.pem "$folder/etc/ssl/certs/0a1b2c3d.0"
	ln -s other.pem "$folder/etc/ssl/certs/4e5f6a7b.0"
	# The disc as the namespace's root sees it: only what every user may read.
	for argument; do
		[[ $argument != *copy://* ]] || disc=$(sed 's#.*copy://\([^ ]*\) .*#\1#' <<<"$argument")
	done
	[[ -z $(find "$disc" ! -perm -o=r) && $(stat -c %a "${disc%/*}") == 755 ]] || echo 'the disc is not readable' >>"$MOCK_LOG"
	# As /proc is in the namespace while a hook runs: with a folder that its root cannot read.
	mkdir -p "$folder/proc/1/fd"
	for argument; do
		case $argument in
		--customize-hook=download\ *)
			read -r _ inside outside <<<"$argument"
			cp "$folder$inside" "$outside" || exit 1
			;;
		--customize-hook=*)
			chmod 000 "$folder/proc/1/fd"
			env -u APT_CONFIG "${argument#*=}" "$folder" || code=$?
			chmod 755 "$folder/proc/1/fd"
			[[ -z ${code:-} ]] || { rm -r "$folder"; exit 1; }
			;;
		esac
	done
	(cd "$folder/tmp" && find . -mindepth 1 | sed 's/^/tmp: /') >>"$MOCK_LOG"
	if [[ ! -e $folder/tmp/mmdebstrap.apt.conf.abc ]]; then
		echo 'E: Could not open lock file /var/cache/apt/archives/lock' >&2
		rm -r "$folder"
		exit 1
	fi
	find "$folder/tmp" -mindepth 1 -delete
	tar -C "$folder" -c .
	rm -r "$folder"
	;;
mmtarfilter) cat ;;
tar2sqfs)
	if [[ -n $MOCK_PACK ]]; then
		head -c 100 >"${!#}"
		echo "$MOCK_PACK" >&2
		exit 1
	fi
	cat >"${!#}"
	# It names each file as it packs it, and ends with a summary.
	[[ " $* " == *' --quiet '* ]] || { tar -tf "${!#}" | sed 's/^/Packing /' && echo 'Data bytes read: 1.0M'; }
	;;
unshare)
	[[ $1 != --net ]] || "${@:2}"
	;;
chroot)
	folder=$1
	case "$*" in
	*' sh /tmp/debian-late.sh packages')
		cmp -s "$folder/tmp/debian-late.sh" "$MOCK_HERE/debian-late.sh" || exit 1
		[[ -n $MOCK_LIST ]] || exit 1
		echo "$MOCK_LIST"
		;;
	*' sh /tmp/debian-late.sh')
		# What the late hook finds, and what it leaves.
		(cd "$folder" && find tmp var/lib/apt/lists var/cache/apt etc/apt -type f | LC_ALL=C sort | sed 's/^/late: /') >>"$MOCK_LOG"
		sed 's/^/pin: /' "$folder/etc/apt/preferences.d/tare-disc.pref" >>"$MOCK_LOG"
		cmp "$folder/tmp/tare-install.sh" "$MOCK_HERE/install.sh" || exit 1
		mkdir -p "$folder/var/log/tare"
		if [[ $* == *' APT_CONFIG=/tmp/tare-apt.conf '* ]]; then
			# An install that stands still for a while, as apt's settings have it seen, and then a step without one.
			grep -Fqx 'APT::Status-Fd "3";' "$folder/tmp/tare-apt.conf" || exit 1
			printf ' [ INFO ] %s\n' '1/5 System packages' 'Installing curl...' >"$folder/var/log/tare/system.log"
			touch "$folder/tmp/installing"
			echo 'pmstatus:curl:28.5714:Unpacking curl (amd64)' >&3
			sleep 1.2
			rm "$folder/tmp/installing"
			printf ' [ INFO ] %s\n' '4/5 Tare Store' >>"$folder/var/log/tare/system.log"
			sleep 1.2
		fi
		echo "${MOCK_LATE:-the setup is done}" >"$folder/var/log/tare/system.log"
		# The real one takes itself away too. Here it stays, to see that the build does not count on it.
		rm "$folder/etc/apt/preferences.d/tare-disc.pref"
		echo 'Types: deb' >"$folder/etc/apt/sources.list.d/debian.sources"
		[[ -z $MOCK_LATE ]] || exit 1
		;;
	*' apt-get '*update*) sed 's/^/sources.list: /' "$folder/etc/apt/sources.list" >>"$MOCK_LOG" ;;
	*' apt-get '*' install '*)
		# What mmdebstrap's own setting would leave out.
		! grep -qs 'Recommends false' "$folder/etc/apt/apt.conf.d/"* || echo 'no recommends' >>"$MOCK_LOG"
		[[ -z $MOCK_APT || $* != *"$MOCK_APT"* ]] || { echo "E: no $MOCK_APT"; exit 100; }
		# How far apt is, for who asks for it: the download's lines are no part of the bar.
		[[ $* != *' APT::Status-Fd=3 '* ]] || printf '%s\n' 'dlstatus:1:77.0000:Retrieving file 1 of 1' \
			'pmstatus:zstd:0.0000:Preparing zstd (amd64)' 'pmstatus:zstd:42.8571:Unpacking zstd (amd64)' \
			'pmstatus:zstd:95.2381:Installed zstd (amd64)' >&3
		;;
	*dpkg-query*) printf '%s\n' 'zstd 1.5.7-1' 'apt 3.1.12' $MOCK_EXTRA ;;
	esac
	;;
esac
EOF
	chmod +x "$root/bin/mock"
	for name in mmdebstrap mmtarfilter tar2sqfs newuidmap hostname chroot mount umount unshare apt-get; do
		ln -s mock "$root/bin/$name"
	done
	echo 'Codename: forky' >"$root/disc/dists/forky/Release"
	echo deb >"$root/disc/pool/main/g/gnome-shell_51_amd64.deb"
	echo deb >"$root/disc/tare/packages/tare-release.deb"
	echo key >"$root/disc/tare/downloads/index.txt"
	echo deb >"$root/disc/tare/apt/archives/firefox_162.0_amd64.deb"
	for name in packages.mozilla.org_apt_dists_mozilla_InRelease cli.github.com_packages_dists_stable_InRelease other_InRelease; do
		echo list >"$root/disc/tare/apt/lists/$name"
	done
	# The work folder of the image's build is closed to every other user, as mktemp makes it.
	chmod 700 "$root/disc"
	# One file is closed too: the build reads it all the same, and leaves the disc's own as it is.
	chmod 600 "$root/disc/tare/downloads/index.txt"
	build=(env PATH="$root/bin:$PATH" TMPDIR="$root" MOCK_LOG="$root/log" MOCK_HERE="$PWD/installers" APT_CONFIG=/caller
		TARE_DOWNLOADS=/caller MOCK_LIST='gnome-shell fonts-noto-color-emoji' MOCK_LATE='' MOCK_APT='' MOCK_EXTRA='' MOCK_PACK=''
		bash installers/build-system-image.sh "$root/disc" forky "$root/out.squashfs")
	export MOCK_LOG="$root/log"
	: >"$MOCK_LOG"
	"${build[@]}" 2>"$root/err" || {
		cat "$root/err" >&2
		return 1
	}
	# mmdebstrap's own call: rootless, from the disc alone, and apt's lists kept, which hold Mozilla's and GitHub's.
	grep -q '^mmdebstrap --mode=unshare --variant=important --format=tar --skip=cleanup/apt/lists .* forky - deb \[trusted=yes\] copy://[^ ]* forky main$' "$MOCK_LOG"
	grep -Fqx 'settings: ' "$MOCK_LOG"
	if grep -Eq '^(the disc is not readable|no recommends)$' "$MOCK_LOG"; then return 1; fi
	grep -q '^mount .*--bind .*/media/cdrom$' "$MOCK_LOG"
	grep -Fqx 'sources.list: deb [trusted=yes] file:///media/cdrom forky main' "$MOCK_LOG"
	# The order of apt's runs is the installer's.
	grep 'apt-get .*install' "$MOCK_LOG" >"$root/runs"
	[[ $(wc -l <"$root/runs") == 5 ]]
	sed -n 1p "$root/runs" | grep_all 'locales busybox zstd initramfs-tools linux-image-amd64 pciutils dosfstools keyboard-configuration console-setup laptop-detect tasksel$'
	sed -n 2p "$root/runs" | grep_all -- '--no-install-recommends.* installation-report$'
	sed -n 3p "$root/runs" | grep_all 'task-desktop task-gnome-desktop task-english .*?priority(standard)'
	sed -n 4p "$root/runs" | grep_all 'gnome-shell fonts-noto-color-emoji$'
	sed -n 5p "$root/runs" | grep_all ' install grub-common grub2-common os-prober eject$'
	# GNOME's list is asked for after the base and before the task.
	awk '/chroot .* sh \/tmp\/debian-late.sh packages$/ {asked = NR} / installation-report$/ {base = NR} /task-gnome-desktop/ {task = NR}
		END {exit !(base && base < asked && asked < task)}' "$MOCK_LOG"
	# Nothing that depends on the computer is asked for, nor any GRUB package of one kind of firmware, which
	# would stop the installer's own GRUB step. The standard packages have the microcode among them, which the run
	# leaves out.
	if tr -s ' ' '\n' <"$root/runs" | grep_all -Ex 'grub-efi-amd64(-bin|-signed|-unsigned)?|grub-pc(-bin)?|shim-signed|efibootmgr|mokutil|lvm2|cryptsetup|cryptsetup-initramfs|mdadm|btrfs-progs|xfsprogs|qemu-guest-agent|spice-vdagent|open-vm-tools|open-vm-tools-desktop|(intel|amd64)-microcode'; then
		return 1
	fi
	sed -n 3p "$root/runs" | grep_all -F '?not(?name(-microcode$))'
	# The late hook runs in the folder without a network, with all that an install from the disc has ready for it. The
	# setup is told to leave apt's lists as they are: an update would reach no source.
	grep -q '^unshare --net .*chroot .* env DEBIAN_FRONTEND=noninteractive TARE_NO_UPDATE=1 sh /tmp/debian-late.sh$' "$MOCK_LOG"
	late=$(sed -n 's/^late: //p' "$MOCK_LOG")
	for name in tmp/debian-late.sh tmp/tare-install.sh tmp/tare-packages/tare-release.deb tmp/tare-downloads/index.txt \
		var/lib/apt/lists/cli.github.com_packages_dists_stable_InRelease var/cache/apt/archives/firefox_162.0_amd64.deb; do
		grep -Fqx "$name" <<<"$late"
	done
	[[ $(sed -n 's/^pin: //p' "$MOCK_LOG") == $'Package: *\nPin: release l=tare-disc\nPin-Priority: 990' ]]
	# The disc is away before the folder is cleaned and packed.
	awk '/^umount / {away = NR} /apt-get clean$/ {clean = NR} END {exit !(away && away < clean)}' "$MOCK_LOG"
	# No package's script records the name of the computer that builds.
	awk '/^hostname localhost$/ {named = NR} / apt-get / && !first {first = NR} END {exit !(named && named < first)}' "$MOCK_LOG"
	# Of /tmp, only the build's own files are taken away by it: the rest is mmdebstrap's.
	# The number of files is there for mmdebstrap to bring out: counted on the root folder's own file system, as they are
	# packed, and a folder that cannot be read, as /proc has them, does not stop the build.
	# shellcheck disable=SC2016 # the script's own variable
	grep -Fq '{ find "$root" -xdev ' installers/build-system-image.sh
	[[ $(sed -n 's/^tmp: //p' "$MOCK_LOG" | LC_ALL=C sort) == $'./entries\n./mmdebstrap.apt.conf.abc' ]]
	# The image as it is packed. squashfs has no ACLs, and tar2sqfs stops at one.
	grep -Fqx 'mmtarfilter --pax-exclude=SCHILY.xattr.system.*' "$MOCK_LOG"
	grep -Eq '^tar2sqfs --no-skip --force --exportable -c zstd -X level=19 -b 1048576 ' "$MOCK_LOG"
	tar -xf "$root/out.squashfs" -C "$root/image"
	[[ -e $root/image/etc/machine-id && ! -s $root/image/etc/machine-id ]]
	for name in etc/resolv.conf etc/hostname etc/apt/sources.list var/lib/dbus/machine-id var/lib/systemd/random-seed media/cdrom \
		etc/ssl/private/ssl-cert-snakeoil.key etc/ssl/certs/ssl-cert-snakeoil.pem etc/ssl/certs/0a1b2c3d.0; do
		[[ ! -e $root/image/$name && ! -L $root/image/$name ]]
	done
	[[ -L $root/image/etc/ssl/certs/4e5f6a7b.0 && -s $root/image/etc/ssl/certs/other.pem ]]
	[[ $(<"$root/image/etc/apt/apt.conf.d/00tare-install") == 'Dir::Etc::SourceParts "/nonexistent";' ]]
	[[ -s $root/image/etc/apt/sources.list.d/debian.sources ]]
	[[ -z $(ls -A "$root/image/tmp") && -z $(ls -A "$root/image/var/tmp") ]]
	[[ $(find "$root/image/var/lib/apt/lists" -type f -printf '%f\n' | LC_ALL=C sort) == $'cli.github.com_packages_dists_stable_InRelease\npackages.mozilla.org_apt_dists_mozilla_InRelease' ]]
	[[ $(<"$root/out.squashfs.packages") == $'apt 3.1.12\nzstd 1.5.7-1' ]]
	# Nothing of the build is left behind, and the disc is as it was.
	[[ -z $(find "$root" -maxdepth 1 -name 'tmp.*') && -s $root/disc/pool/main/g/gnome-shell_51_amd64.deb ]]
	[[ $(stat -c %a "$root/disc/tare/downloads/index.txt") == 600 && $(stat -c %a "$root/disc") == 700 ]]
	# A log gets neither the progress bars nor what tar2sqfs says of each file, and apt is not asked how far it is.
	if grep -E 'Installing:|Packing|Data bytes|%|'$'\033' "$root/err"; then return 1; fi
	if grep -E 'Status-Fd|APT_CONFIG=' "$MOCK_LOG"; then return 1; fi
	# On a terminal each of apt's five installs has a bar, which is taken away at its end. The one for the packing goes up
	# to 100%, never back, and is taken away too.
	output=$(script -qec "$(printf '%q ' "${build[@]}")" /dev/null </dev/null)
	if grep_all -E 'Packing [.]|Data bytes' <<<"$output"; then return 1; fi
	[[ $(grep -o 'Installing:  42% \[=* *\] Unpacking zstd' <<<"$output" | wc -l) == 5 ]]
	[[ $output == *'Installing:  95% ['*$'\r\033[K'*'Installing GNOME'* && $output != *'Installing:  77%'* ]]
	# So have the installs of the setup. The step's name is there only once apt is done, and is drawn once.
	[[ $output == *'Setting up the desktop'*'Installing:  28% ['*'] Unpacking curl'*'Setting up: 4/5 Tare Store'*$'\r\033[K'*'Packing: '* ]]
	[[ $(grep -o 'Setting up: [0-9]' <<<"$output") == 'Setting up: 4' ]]
	if grep -E '^tmp: ./(tare-apt.conf|installing)$' "$MOCK_LOG"; then return 1; fi
	# On a terminal too, the setup leaves apt's lists as they are.
	if grep ' sh /tmp/debian-late.sh$' "$MOCK_LOG" | grep -v ' TARE_NO_UPDATE=1 '; then return 1; fi
	grep -o 'Packing: *[0-9]*%' <<<"$output" | tr -dc '0-9\n' >"$root/percents"
	sort -nuc "$root/percents"
	[[ $(wc -l <"$root/percents") -gt 5 && $(tail -n 1 "$root/percents") == 100 ]]
	[[ $output == *'100% ['*$'\r\033[K'*'build-system-image: '*' packages of forky in '* ]]

	# refused SETTING TEXT: with that setting the build ends with 1, says TEXT, and leaves none of its files, nor one of
	# an earlier build.
	refused() {
		local code=0
		echo earlier | tee "$root/out.squashfs" >"$root/out.squashfs.packages"
		output=$(env "${build[@]:1:$((${#build[@]} - 6))}" "$1" "${build[@]: -5}" 2>&1) || code=$?
		[[ $code == 1 && $output == *"build-system-image: $2"* ]] || {
			printf '%s: %s\n' "$code" "$output" >&2
			return 1
		}
		[[ ! -e $root/out.squashfs && ! -e $root/out.squashfs.packages ]]
	}
	refused MOCK_LIST= "GNOME's packages without the apps Tare leaves out could not be worked out."
	refused MOCK_LATE='FAILED Not finished: Firefox' 'The setup of the desktop ended with an error'
	[[ $output == *'FAILED Not finished: Firefox'* ]]
	refused MOCK_APT=task-gnome-desktop 'apt could not install'
	[[ $output == *'E: no task-gnome-desktop'* ]]
	# On a terminal too, where apt's status lines go through the bar.
	output=$(script -qec "$(printf '%q ' env "${build[@]:1:$((${#build[@]} - 6))}" MOCK_APT=task-gnome-desktop "${build[@]: -5}")" \
		/dev/null </dev/null) && return 1
	[[ $output == *'E: no task-gnome-desktop'*'apt could not install'* ]]
	output=$(script -qec "$(printf '%q ' env "${build[@]:1:$((${#build[@]} - 6))}" MOCK_LATE='FAILED Not finished: Firefox' \
		"${build[@]: -5}")" /dev/null </dev/null) && return 1
	[[ $output == *'FAILED Not finished: Firefox'*'The setup of the desktop ended with an error'* ]]
	refused MOCK_PACK='ERROR: disk full' 'The system could not be made, or not be packed'
	[[ $output == *'ERROR: disk full'* ]]
	for extra in grub-pc amd64-microcode grub-efi-amd64-bin grub-efi-amd64-signed grub-efi-amd64-unsigned grub-pc-bin \
		shim-signed efibootmgr mokutil grub-efi-amd64 intel-microcode lvm2 cryptsetup cryptsetup-initramfs mdadm btrfs-progs \
		xfsprogs qemu-guest-agent spice-vdagent open-vm-tools open-vm-tools-desktop; do
		refused MOCK_EXTRA="$extra" "The image has packages that depend on the computer: $extra"
	done
	mv "$root/disc/dists/forky/Release" "$root/Release"
	refused MOCK_LIST=x "$root/disc has no package index for forky"
	mv "$root/Release" "$root/disc/dists/forky/Release"
	mv "$root/disc/pool" "$root/pool"
	refused MOCK_LIST=x "$root/disc has no package pool"
	mv "$root/pool" "$root/disc/pool"
	unset -f refused
	unset MOCK_LOG
	pass "System image: the installer's order of packages, nothing of one computer, the late hook without a network, a clean image, refusals"
}

# The boot test of the image: QEMU is a stand-in that draws what the image would show, as the pictures its monitor
# is asked for: the menu, then the installer, each at the resolution of its firmware, with nothing in between
# unless MOCK_BLANK says how many pictures of nothing, as a slow machine shows while the kernel starts.
# MOCK_MENU=debian draws Debian's menu, with no brass; MOCK_INSTALLER is the installer's width.
test_debian_boot() {
	local root="$test_dir/debian-boot" output run firmware
	mkdir -p "$root/bin"
	cat >"$root/bin/qemu-system-x86_64" <<'EOF'
#!/usr/bin/env bash
printf 'qemu %s\n' "$*" >>"$MOCK_LOG"
# frame WIDTH HEIGHT BRASS LIGHT [DOWN]: a picture of that size, with so many pixels of brass and of white on
# dark. The brass is at the top, as the installer's banner has it, or DOWN pixels from there, as the menu's is.
frame() {
	printf 'P6\n%d %d\n255\n' "$1" "$2"
	head -c $((${5:-0} * 3)) /dev/zero | LC_ALL=C tr '\0' '\030'
	head -c $(($3 * 3)) /dev/zero | LC_ALL=C sed 's/\x00\x00\x00/\xe5\xa5\x0a/g'
	head -c $(($4 * 3)) /dev/zero | LC_ALL=C tr '\0' '\377'
	head -c $((($1 * $2 - $3 - $4 - ${5:-0}) * 3)) /dev/zero | LC_ALL=C tr '\0' '\030'
}
uefi=
[[ $* != *pflash* ]] || uefi=1
started='' blank=0
while read -r command file; do
	echo "monitor $command" >>"$MOCK_LOG"
	case $command in
	sendkey) started=1 ;;
	quit) exit 0 ;;
	screendump)
		if [[ -z $started ]]; then
			brass=40000
			[[ ${MOCK_MENU:-} != debian ]] || brass=0
			if [[ -n $uefi ]]; then frame 1920 1080 "$brass" 8000 400000; else frame 640 480 $((brass / 8)) 1000 60000; fi
		elif ((blank++ < ${MOCK_BLANK:-0})); then
			frame 640 480 0 0
		elif [[ -n $uefi ]]; then
			frame "${MOCK_INSTALLER:-1920}" 1080 50000 30000
		else
			frame "${MOCK_INSTALLER:-1024}" 768 20000 10000
		fi >"$file"
		;;
	esac
done
EOF
	# Its waits are short ones: the stand-in for sleep is first on the PATH, so it gets the real one by its path.
	printf '%s\n' '#!/bin/sh' "exec $(command -v sleep) 0.02" >"$root/bin/sleep"
	chmod +x "$root/bin/qemu-system-x86_64" "$root/bin/sleep"
	echo image >"$root/tare.iso"
	echo code >"$root/code.fd"
	echo vars >"$root/vars.fd"
	run=(env PATH="$root/bin:$PATH" MOCK_LOG="$root/log" TARE_OVMF_CODE="$root/code.fd"
		TARE_OVMF_VARS="$root/vars.fd" TARE_BOOT_PATIENCE=3)
	# Both firmwares: the menu, Enter on its first entry, and the installer, each kept as a picture.
	output=$("${run[@]}" bash installers/boot-test.sh "$root/tare.iso" "$root/out")
	grep -Eqx 'boot-test: uefi: the menu is 1920x1080, with 1\.[0-9]% brass and [0-9]+% dark' <<<"$output"
	grep -Eqx 'boot-test: uefi: the installer is 1920x1080, with 2\.[0-9]% brass and 9[0-9]% dark' <<<"$output"
	grep -Eqx 'boot-test: bios: the menu is 640x480, with 1\.[0-9]% brass and [0-9]+% dark' <<<"$output"
	grep -Eqx 'boot-test: bios: the installer is 1024x768, with 2\.[0-9]% brass and 9[0-9]% dark' <<<"$output"
	[[ $(tail -n 1 <<<"$output") == "boot-test: $root/tare.iso shows Tare's menu and installer with uefi bios" ]]
	for firmware in uefi bios; do
		[[ $(head -n 2 "$root/out/$firmware-menu.ppm" | tail -n 1) == @(1920 1080|640 480) ]]
		[[ $(head -n 2 "$root/out/$firmware-installer.ppm" | tail -n 1) == @(1920 1080|1024 768) ]]
	done
	# The image is the machine's disc, the one thing it has; UEFI is OVMF's firmware, with a copy of its settings.
	[[ $(grep -c "^qemu .* -nic none .* -cdrom $root/tare.iso -boot d -monitor stdio" "$root/log") == 2 ]]
	[[ $(grep -c "^qemu .*if=pflash,format=raw,readonly=on,file=$root/code.fd -drive if=pflash,format=raw,file=" "$root/log") == 1 ]]
	[[ $(<"$root/vars.fd") == vars && $(grep -c '^monitor sendkey$' "$root/log") == 2 && $(grep -c '^monitor quit$' "$root/log") == 2 ]]
	# It fails on Debian's menu, which has no brass, and on an installer at Debian's 800 pixels across, and keeps
	# the picture of what it saw.
	rm -r "$root/out"
	if output=$("${run[@]}" TARE_BOOT_PATIENCE=1 MOCK_MENU=debian bash installers/boot-test.sh "$root/tare.iso" "$root/out" bios 2>&1) ||
		[[ $output != *"boot-test: bios: no menu after 2 seconds; the screen then, if any (640 480 0 "* ]]; then
		return 1
	fi
	[[ -s $root/out/bios-menu.ppm ]]
	if output=$("${run[@]}" TARE_BOOT_PATIENCE=2 MOCK_INSTALLER=800 bash installers/boot-test.sh "$root/tare.iso" "$root/out" uefi 2>&1) ||
		[[ $output != *'boot-test: uefi: no installer after 6 seconds; the screen then, if any (800 1080 '* ]]; then
		return 1
	fi
	# And on a firmware it does not know, or with no image.
	if output=$("${run[@]}" bash installers/boot-test.sh "$root/tare.iso" "$root/out" coreboot 2>&1) ||
		[[ $output != *'No firmware named coreboot: uefi or bios.'* ]]; then
		return 1
	fi
	if output=$("${run[@]}" bash installers/boot-test.sh "$root/none.iso" "$root/out" 2>&1) ||
		[[ $output != *"$root/none.iso is missing or empty."* ]]; then
		return 1
	fi
	pass 'Debian installer image, started: menu and installer seen with UEFI and BIOS, resolution, brass, refusals'
}

# The trial install: QEMU is a stand-in that writes what the installer would to its serial port (a stage of the
# installer, then each step of debian-hooks.sh as the test's own script in the installer names it), does what
# its monitor is asked, and, started from the disk, answers as the new system's guest agent. MOCK_FAIL names a
# step that fails, MOCK_STUCK one that never ends, MOCK_CRASH one the machine ends after, and MOCK_PAUSE one the
# installer waits before; MOCK_ACTIVE is what the new system says of its login screen, and MOCK_FAILED its failed
# units. Asked to restart, the new system is another start of itself at once; MOCK_INSECURE is an installer whose
# kernel says that Secure Boot is off, MOCK_SECURE is what the new system's firmware has for Secure Boot, MOCK_EFI
# the folders of its EFI partition, and MOCK_FROM the start from which the firmware's entry it started from is
# not Tare's. What was installed is Tare's, but for MOCK_NAME, a name that is another's, MOCK_LOGOS, a folder
# of logos that is, and MOCK_SAID, a line in the installer's log. MOCK_NO_PLACE is an installer that cannot put
# the tree's packages in the place of the image's. MOCK_UNFINISHED is a system from the image that still has the apt
# setting of its build, MOCK_SSL a folder with what it has of ssl-cert's files, MOCK_LANG the locale of the new system
# where it is not the one asked for, MOCK_NO_CAPS one without getcap, MOCK_LISTED one whose lists of packages are empty
# (none) or break off (part), and MOCK_SETUP a file that is the setup's log where the test looks for downloads in it.
# MOCK_UNSAID is a step whose end the installer's log does not have, and MOCK_CLOCK a file that makes the computer's
# clock a stand-in, 61 seconds later each time it is read. MOCK_LOCALE is what the new system's locale file has where
# its formats are looked for, MOCK_KEY what the installer made of NVIDIA's driver's key: nothing, without a card, which
# is what it says with none of this; off, with a card and no Secure Boot; or the code it asked the firmware with, which
# it shows until Enter, and which shim's blue screen then waits for as the new system starts. MOCK_NO_SHIM is a start
# without that screen, MOCK_UNKNOWN_KEY a firmware that does not know the key after it. MOCK_ID is its machine ID, MOCK_ID_MOUNT what mountpoint says of that file, MOCK_NAMED the name it says it has once it is asked whether it is
# its own, and MOCK_LACKS the language's packages that it does not have. qemu-img keeps a disk's saved machines in a
# file beside it, and xorriso reads and writes folders.
# trial_stand_ins: what the tests of the install test, the ones named test_debian_trial, each have of their own in the
# folder root: the stand-ins in bin, the image in iso, its files in out and the command that installs it in run. These
# and the names beside them are the test's own variables.
trial_stand_ins() {
	iso="$root/image"
	mkdir -p "$root/bin" "$iso/install.amd/gtk" "$root/initrd/tare" "$root/initrd/lib/debian-installer-startup.d"
	cat >"$root/bin/qemu-system-x86_64" <<'EOF'
#!/usr/bin/env bash
printf 'qemu %s\n' "$*" >>"$MOCK_LOG"
serial='' agent='' disk='' boot='' loadvm=''
while (($#)); do
	case $1 in
	-serial) serial=${2#file:} ;;
	-chardev) agent=${2##*path=} ;;
	-drive) [[ $2 != if=virtio,* ]] || disk=${2##*file=} ;;
	-boot) boot=1 ;;
	-loadvm) loadvm=$2 ;;
	esac
	shift
done
line() {
	printf '%s\r\n' "$1" >>"$serial"
}
# The installer's last step of ours, as its log has it. The code is on its screen until Enter.
key() {
	case ${MOCK_KEY:-} in
	'') line "Dec 31 08:22:03 tare: No graphics card of NVIDIA's: the firmware is not asked to take a driver's key" ;;
	off) line "Dec 31 08:22:03 tare: Secure Boot is not on: NVIDIA's driver needs no key enrolled on this computer" ;;
	*)
		line "Dec 31 08:22:03 tare: The firmware was asked to take the key of NVIDIA's driver at the next start: the code is shown"
		until [[ -e $serial.enter ]]; do sleep 0.02; done
		line "install-test: key code $MOCK_KEY"
		line 'install-test: key ended 0'
		;;
	esac
}
# The installer's steps from the one given, to the end of the install, which ends the machine.
steps() {
	local step code go=''
	for step in early connect network packages late; do
		[[ $step != "$1" ]] || go=1
		[[ -n $go ]] || continue
		if [[ $step == "${MOCK_PAUSE:-}" && $step != "$loadvm" ]]; then
			line "install-test: waiting before $step"
			return 0
		fi
		line "install-test: $step"
		[[ $step != "${MOCK_STUCK:-}" ]] || return 0
		code=0
		[[ $step != "${MOCK_FAIL:-}" ]] || code=1
		if [[ $step == late && -n ${MOCK_NO_PLACE:-} ]]; then
			line "install-test: no place for the tree's packages"
			code=1
		fi
		[[ $step != late || -z ${MOCK_SAID:-} ]] || line "$MOCK_SAID"
		[[ $step == "${MOCK_UNSAID:-}" ]] || line "install-test: $step ended $code"
		[[ $step != late || $code != 0 ]] || key
		# The installer shows an error and waits.
		((code == 0)) || return 0
		[[ $step != "${MOCK_CRASH:-}" ]] || break
	done
	kill $$
}
helper=
trap '[[ -z $helper ]] || kill "$helper" 2>/dev/null; exit 0' TERM
if [[ -n $boot ]]; then
	(
		exec 3<>"$agent.in" 4<>"$agent.out"
		pid=0 commands=() starts=1
		while IFS= read -r question <&3; do
			case $(jq -r .execute <<<"$question") in
			guest-sync) [[ -n ${MOCK_NO_AGENT:-} ]] || jq -c '{return: .arguments.id}' <<<"$question" >&4 ;;
			guest-shutdown) echo "guest restart $((starts++))" >>"$MOCK_LOG" ;;
			guest-exec)
				commands[++pid]=$(jq -r '.arguments.arg[1]' <<<"$question")
				echo "{\"return\":{\"pid\":$pid}}" >&4
				;;
			guest-exec-status)
				command=${commands[$(jq -r .arguments.pid <<<"$question")]}
				echo "guest $command" >>"$MOCK_LOG"
				code=0 said=''
				case $command in
				# The lists that two installs are compared by: the command itself, with the new system's own programs.
				'listed=$('*) said=$(PATH="${0%/*}/../new:$PATH" sh -c "$command") || code=$? ;;
				*'getcap -r /usr '*) [[ -z ${MOCK_NO_CAPS:-} ]] && said='/usr/bin/ping cap_net_raw=ep' || code=127 ;;
				'[ ! -e /etc/apt/apt.conf.d/00tare-install ]') [[ -z ${MOCK_UNFINISHED:-} ]] || code=1 ;;
				# The command itself, on the log given.
				*Get:*/var/log/tare/system.log*)
					[[ -z ${MOCK_SETUP:-} ]] || said=$(sh -c "${command//'/var/log/tare/system.log'/"$MOCK_SETUP"}") || code=$?
					;;
				*'ls -l /etc/apt/apt.conf.d'*) said=${MOCK_UNFINISHED:-70debconf} ;;
				# And here on the folder given.
				*ssl-cert-snakeoil*)
					if [[ -n ${MOCK_SSL:-} ]]; then
						command=${command//'/usr/sbin/'/"$MOCK_SSL/"}
						said=$(LC_ALL=C sh -c "${command//'/etc/ssl/'/"$MOCK_SSL/"}") || code=$?
					fi
					;;
				*X-Tare-Name*)
					[[ -z ${MOCK_SOURCES:-} ]] || said=$(LC_ALL=C sh -c "${command//'/etc/apt/'/"$MOCK_SOURCES/"}") || code=$?
					;;
				# These four are the command itself too, on the text given in the place of the file, with the name given, or
				# with the new system's own dpkg-query.
				*LC_TIME*/etc/default/locale*)
					said=$(sh -c "${command//'/etc/default/locale'/-}" <<<"${MOCK_LOCALE:-LC_TIME=pt_PT.UTF-8}") || code=$?
					;;
				*/etc/machine-id*)
					said=$(sh -c "mountpoint() { return ${MOCK_ID_MOUNT:-32}; }; ${command//'/etc/machine-id'/-}" \
						<<<"${MOCK_ID:-0123456789abcdef0123456789abcdef}") || code=$?
					;;
				'[ "$(hostname)" = '* | '{ hostname; }'*)
					said=$(sh -c "hostname() { echo '${MOCK_NAMED:-tare-test}'; }; $command") || code=$?
					;;
				*task-portuguese*) said=$(PATH="${0%/*}/../new:$PATH" sh -c "$command") || code=$? ;;
				# The firmware the test had the installer find: in the pool's version, or in MOCK_FIRMWARE's.
				*'${Version}'"' firmware-"*' = '*) [[ $command == *" = '${MOCK_FIRMWARE:-1.9.9-690-0.3}' ]" ]] || code=1 ;;
				'{ dpkg-query -W firmware-'*) said="firmware-carl9170	${MOCK_FIRMWARE:-1.9.9-690-0.3}" ;;
				# Boxes, where the image has it: installed without the two drivers, or with MOCK_NO_BOXES not at all.
				*"= 'gnome-boxes install ok installed' ]") [[ -z ${MOCK_NO_BOXES:-} ]] || code=1 ;;
				'{ dpkg-query -W -f='*' gnome-boxes '*)
					[[ -z ${MOCK_NO_BOXES:-} ]] || said='dpkg-query: no packages found matching gnome-boxes'
					;;
				# Crash dumps: systemd-coredump with Tare's file that keeps them off, or with MOCK_DUMPS_ON without the file.
				*'systemd-coredump)" = '*) [[ -z ${MOCK_DUMPS_ON:-} ]] || code=1 ;;
				'{ dpkg-query -W -f='*' systemd-coredump; '*)
					said='systemd-coredump install ok installed'
					[[ -z ${MOCK_DUMPS_ON:-} ]] || said+=$'\n'"cat: /etc/systemd/coredump.conf.d/tare-coredump-off.conf: No such file or directory"
					;;
				# Fingerprint sign-in, where the image has it: installed and not for sudo, or with MOCK_SUDO_FINGER for sudo too.
				*'! grep -q pam_fprintd /etc/pam.d/common-auth') [[ -z ${MOCK_SUDO_FINGER:-} ]] || code=1 ;;
				'{ dpkg-query -W -f='*' fprintd libpam-fprintd; '*)
					said=$'fprintd install ok installed\nlibpam-fprintd install ok installed'
					[[ -z ${MOCK_SUDO_FINGER:-} ]] || said+=$'\n'"auth [success=2 default=ignore] pam_fprintd.so max-tries=1 timeout=10"
					;;
				# Music, where the image has Amberol: opens in it, or with MOCK_NO_AMBEROL in Firefox.
				*"grep -c ': io.bassi.Amberol.desktop\$')\" = 3 ]") [[ -z ${MOCK_NO_AMBEROL:-} ]] || code=1 ;;
				'{ for type in audio/flac '*)
					[[ -z ${MOCK_NO_AMBEROL:-} ]] || said='Default application for “audio/flac”: firefox.desktop'
					;;
				*'LANG="?pt_PT'*) [[ -z ${MOCK_LANG:-} ]] || code=1 ;;
				*'cat /etc/default/locale'*) said=${MOCK_LANG:-LANG=pt_PT.UTF-8} ;;
				*'mokutil --test-key '*) [[ -z ${MOCK_UNKNOWN_KEY:-} ]] || code=1 ;;
				*list-jobs*) said='gdm.service start running' ;;
				*is-active*) code=${MOCK_ACTIVE:-0} ;;
				*hostname*) said=${MOCK_HOST:-tare-test} ;;
				# Its name: checked, said where it is not Tare's, and asked for.
				*'[ "$PRETTY_NAME" = Tare ]'*) [[ -z ${MOCK_NAME:-} ]] || code=1 ;;
				*'with the ID'*) said="${MOCK_NAME:-Tare}, with the ID debian" ;;
				*PRETTY_NAME*) said=${MOCK_NAME:-Tare} ;;
				*'vendor-logos)" ='*) [[ -z ${MOCK_LOGOS:-} ]] || code=1 ;;
				*vendor-logos*) said=${MOCK_LOGOS:-/usr/share/tare/logos} ;;
				*system.log*) said="the setup's log" ;;
				*--failed*) said=${MOCK_FAILED:-} ;;
				*boot_id*) said="start $starts" ;;
				*SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c*) said=${MOCK_SECURE:-   6   0   0   0   1} ;;
				*'ls /boot/efi/EFI |'*) said=${MOCK_EFI:-BOOT tare} ;;
				*'entries=$(efibootmgr)'*) ((starts < ${MOCK_FROM:-9})) || code=1 ;;
				'{ efibootmgr; } 2>&1') said='BootCurrent: 0002' ;;
				esac
				jq -cn --arg said "$(printf '%s\n' "$said" | base64 -w0)" --argjson code "$code" \
					'{return: {exited: true, exitcode: $code, "out-data": $said}}' >&4
				;;
			esac
		done
	) &
	helper=$!
elif [[ -n $loadvm ]]; then
	: >"$serial"
else
	: >"$serial"
	[[ -z ${MOCK_INSECURE:-} ]] || line '[    0.000000] secureboot: Secure boot disabled'
	line "Dec 21 18:51:30 main-menu[2278]: INFO: Menu item 'netcfg' selected"
	steps early &
fi
# shim's screen, where the installer asked the firmware to take a key: blue, another picture after each key but the
# code's, and gone once the keys were the right ones.
shim='' keys=''
[[ -z $boot || ${MOCK_KEY:-off} == off || -n ${MOCK_NO_SHIM:-} ]] || shim=1
while read -r command first rest; do
	echo "monitor $command${first:+ $first}${rest:+ $rest}" >>"$MOCK_LOG"
	case $command in
	screendump)
		if [[ -n $shim ]]; then
			printf 'P6\n2 2\n255\n\001\001\252%09d' "$(wc -w <<<"${keys//[1-9]/}")" >"$first"
		else
			printf 'P6\n2 2\n255\n%s' 'aaabbbcccddd' >"$first"
		fi
		;;
	sendkey)
		[[ -n $boot ]] || : >"$serial.enter"
		keys+="$first "
		[[ -z $shim || $keys != "down ret down ret down ret ${MOCK_KEY:0:1} ${MOCK_KEY:1:1} ${MOCK_KEY:2:1} ${MOCK_KEY:3:1} ret ret " ]] || shim=''
		;;
	savevm) echo "1 $first 0 B 2026-12-21 18:00:00 00:01:00.000 --" >>"$disk.saved" ;;
	# The disc of files is in: the installer takes it and goes on, and the disc comes out.
	change) line "install-test: going on with $loadvm" ;;
	eject) steps "$loadvm" & ;;
	quit)
		[[ -z $helper ]] || kill "$helper"
		exit 0
		;;
	esac
done
EOF
	cat >"$root/bin/qemu-img" <<'EOF'
#!/usr/bin/env bash
printf 'qemu-img %s\n' "$*" >>"$MOCK_LOG"
case $1 in
create) echo disk >"${@: -2:1}" && rm -f "${@: -2:1}.saved" ;;
convert) cp "${@: -2:1}" "${!#}" ;;
snapshot)
	printf '%s\n' 'Snapshot list:' 'ID      TAG               VM_SIZE                DATE        VM_CLOCK     ICOUNT'
	cat "${!#}.saved" 2>/dev/null
	;;
esac
EOF
	cat >"$root/bin/xorriso" <<'EOF'
#!/usr/bin/env bash
printf 'xorriso %s\n' "$*" >>"$MOCK_LOG"
if [[ $1 == -as ]]; then
	while (($# > 1)); do
		[[ $1 != -o ]] || disc=$2
		shift
	done
	rm -rf "$disc.files"
	cp -r "$1" "$disc.files"
	echo disc >"$disc"
	exit 0
fi
while (($#)); do
	case $1 in
	-indev) [[ -d $2 ]] || exit 1 ;;
	-extract) cp "$MOCK_ISO$2" "$3" && shift 2 ;;
	# As the real one: the path in quotes, and an error where the image has none.
	-find) [[ -e $MOCK_ISO$2 ]] && echo "'$2'" || exit 5 ;;
	esac
	shift
done
EOF
	# Its waits are short ones: the stand-in for sleep is first on the PATH, so it gets the real one by its path.
	printf '%s\n' '#!/bin/sh' "exec $(command -v sleep) 0.02" >"$root/bin/sleep"
	# The new system's dpkg-query, apt-mark, dpkg and find, in a folder of their own: a build of the packages here has the real
	# ones. Asked for the state of packages, by name, dpkg-query has each but those MOCK_LACKS names.
	mkdir "$root/new"
	cat >"$root/new/dpkg-query" <<'EOF'
#!/bin/sh
if [ "$1 $2" = '-W -f=${Package} ${Status}\n' ]; then
	shift 2
	for name; do
		case " ${MOCK_LACKS:-} " in
		*" $name "*) echo "dpkg-query: no packages found matching $name" >&2 ;;
		*) echo "$name install ok installed" ;;
		esac
	done
	exit 0
fi
case ${MOCK_LISTED:-}:${0##*/} in
none:*) ;;
part:*) echo bash && exit 2 ;;
*:dpkg-query) printf '%s\n' 'tare-release 0~dev' 'bash 5.3-1' ;;
*:dpkg) printf '%s\n' '??5?????? c /etc/second' '??5?????? c /etc/first' ;;
*:find) printf '%s\n' '11ab  /etc/second' '/usr/share/zoneinfo/UTC  /etc/localtime' '22cd  /etc/first' ;;
*) echo tare-release ;;
esac
EOF
	cp "$root/new/dpkg-query" "$root/new/apt-mark"
	cp "$root/new/dpkg-query" "$root/new/dpkg"
	cp "$root/new/dpkg-query" "$root/new/find"
	chmod +x "$root/new/"{dpkg-query,apt-mark,dpkg,find}
	# The image is a folder here, so its SHA-256 is a stand-in's word too, or none with MOCK_NO_SUM. What is asked for
	# without a file's name, as the packages' build asks for an archive's, is the real one's answer.
	# shellcheck disable=SC2016 # the stand-in's own variables
	printf '%s\n' '#!/bin/sh' "[ \$# != 0 ] || exec $(command -v sha256sum)" 'echo "sha256sum $*" >>"$MOCK_LOG"' \
		'[ -z "${MOCK_NO_SUM:-}" ] || exit 1' 'echo "5ca1ab1e0ddba11  $1"' >"$root/bin/sha256sum"
	# The clock, for the seconds alone and with MOCK_CLOCK alone.
	# shellcheck disable=SC2016
	printf '%s\n' '#!/bin/sh' "[ -n \"\${MOCK_CLOCK:-}\" ] && [ \"\$*\" = +%s ] || exec $(command -v date) \"\$@\"" \
		'now=$(($(cat "$MOCK_CLOCK") + 61))' 'echo "$now" | tee "$MOCK_CLOCK"' >"$root/bin/date"
	chmod +x "$root/bin/qemu-system-x86_64" "$root/bin/qemu-img" "$root/bin/xorriso" "$root/bin/sleep" \
		"$root/bin/sha256sum" "$root/bin/date"
	# The image: its kernel, and a graphical installer with the answers, debian-hooks.sh and the folder of what
	# it reads as it starts.
	echo kernel >"$iso/install.amd/vmlinuz"
	# Its pool, by name and version, and the installer's list of its own firmware: each file, its package's file and the
	# component. Three of the installer's packages are in the pool, one of them in the installer's version, and so is the
	# microcode of a processor, which is not firmware that the hooks install: the installer's last stage does.
	mkdir -p "$iso/tare" "$iso/firmware"
	printf '%s\n' 'amd64-microcode 3.20261118.1' 'bash 5.3-1' 'firmware-amd-graphics 20261019-1' 'firmware-carl9170 1.9.9-690-0.3' \
		'firmware-same 1' >"$iso/tare/pool"
	printf '%s\n' '/usr/lib/firmware/same.fw            firmware-same_1_all.deb non-free-firmware' \
		'/usr/lib/firmware/amd-ucode/m.bin    amd64-microcode_3.20250311.1_amd64.deb non-free-firmware' \
		'/usr/lib/firmware/amdgpu/a.bin       firmware-amd-graphics_20250410-2_all.deb non-free-firmware' \
		'/usr/lib/firmware/amdgpu/b.bin       firmware-amd-graphics_20250410-2_all.deb non-free-firmware' \
		'/usr/lib/firmware/carl9170-1.fw      firmware-carl9170_1.9.9-450-0.1_all.deb main' \
		'/usr/lib/firmware/rtl_nic/r.fw       firmware-realtek_20250410-2_all.deb non-free-firmware' >"$iso/firmware/Contents-firmware"
	echo 'd-i preseed/late_command string sh /tare/debian-hooks.sh late' >"$root/initrd/preseed.cfg"
	echo "echo the image's hooks" >"$root/initrd/tare/debian-hooks.sh"
	(cd "$root/initrd" && printf '%s\n' preseed.cfg tare tare/debian-hooks.sh lib lib/debian-installer-startup.d |
		cpio --quiet -o -H newc | gzip >"$iso/install.amd/gtk/initrd.gz")
	base=$(stat -c %s "$iso/install.amd/gtk/initrd.gz")
	echo code >"$root/code.fd"
	echo vars >"$root/vars.fd"
	out=$root/out
	# Where the install test builds the tree's packages itself, it builds them from the stand-ins too.
	build_packages
	export TARE_PACKAGES_DIR="$test_dir/tree" KEYS_DIR="$test_dir/source-keys/keys"
	run=(env PATH="$root/bin:$PATH" MOCK_LOG="$root/log" MOCK_ISO="$iso" TARE_OVMF_CODE="$root/code.fd"
		TARE_OVMF_VARS="$root/vars.fd" TARE_BOOT_PATIENCE=1 bash installers/install-test.sh "$iso" "$out")
	# What the test added to the installer, unpacked: the archive after the installer's own.
	added() {
		rm -rf "$root/added"
		mkdir "$root/added"
		tail -c +$((base + 1)) "$out/initrd.gz" | gzip -dc | (cd "$root/added" && cpio --quiet -id)
	}
	# The installer's line on a build of the initramfs.
	built='Dec 31 13:06:11 in-target: update-initramfs: Generating /boot/initrd.img-7.3.11+deb14-amd64'
}

# system_on_image: the same image with the system on it, as one file, and the installer's line that it copied that.
system_on_image() {
	mkdir "$iso/live"
	echo system >"$iso/live/filesystem.squashfs"
	copied='Dec 31 08:22:01 base-installer: info: Using squashfs support for /cdrom/live/filesystem.squashfs'
}

test_debian_trial() {
	local root="$test_dir/debian-trial" iso run out base built output code
	trial_stand_ins
	# With a BIOS, from the image as it is: the install is followed to its end, and the new system started.
	output=$("${run[@]}")
	diff -u <(printf 'install-test: bios: %s\n' 'taking the kernel and the installer out of the image...' \
		"installing with X, the image's answers and scripts and the test's own answers..." \
		"the installer's netcfg, after 0:00" 'debian-hooks.sh early, after 0:00' 'debian-hooks.sh connect, after 0:00' \
		'debian-hooks.sh network, after 0:00' 'debian-hooks.sh packages, after 0:00' 'debian-hooks.sh late, after 0:00' \
		'installed, after 0:00' 'starting the new system from the disk...' \
		"the system it installed is Tare's all through: its name, its look, its packages, the setup's last step and the desktop's settings" \
		'Tare starts to its login screen after N seconds, with no unit that failed' &&
		echo "install-test: $iso installs Tare with bios in 0:00; the disk is $out/disk.qcow2") \
		<(sed -e 's/with \(kvm\|tcg\),/with X,/' -e 's/after [0-9]* seconds/after N seconds/' -e 's/0:[0-5][0-9]/0:00/' <<<"$output")
	# The machine starts the image's kernel and its installer with the test's files after it, has the image as
	# its disc, a disk that is written without waiting, and no network card; then it starts from that disk, and
	# what it writes there is thrown away.
	grep -q "^qemu .* -drive if=virtio,format=qcow2,cache=unsafe,file=$out/disk.qcow2 -drive if=none,id=image,media=cdrom,readonly=on,format=raw,file=$iso .* -nic none -kernel $out/vmlinuz -initrd $out/initrd.gz -append vga=791 --- quiet -serial file:$out/bios-install.log\$" "$root/log"
	grep -q "^qemu .*file=$out/disk.qcow2 .* -nic none -boot c -snapshot\$" "$root/log"
	[[ $(grep -c '^qemu ' "$root/log") == 2 && $(<"$out/vmlinuz") == kernel ]]
	if grep -q pflash "$root/log"; then return 1; fi
	grep -Fqx "qemu-img create -q -f qcow2 $out/disk.qcow2 24G" "$root/log"
	# In the installer: the image's answers with the test's after them, the test's script where debian-hooks.sh
	# was and the image's own beside it, no step to wait before, and the log on the serial port.
	added
	[[ $(head -n 1 "$root/added/preseed.cfg") == 'd-i preseed/late_command string sh /tare/debian-hooks.sh late' ]]
	grep -Fqx 'd-i passwd/username string tare' "$root/added/preseed.cfg"
	grep -Fqx 'd-i partman-auto/disk string /dev/vda' "$root/added/preseed.cfg"
	grep -Fqx 'd-i debian-installer/locale string en_US.UTF-8' "$root/added/preseed.cfg"
	# With no network card, the answer of "Go on without a network".
	grep -Fqx 'd-i netcfg/enable boolean false' "$root/added/preseed.cfg"
	# The installer's last screen, which waits for the installation media to come out: the test has nobody to
	# take it out, and answers that too.
	grep -Fqx 'd-i finish-install/reboot_in_progress note' "$root/added/preseed.cfg"
	[[ $(<"$root/added/install-test/debian-hooks.sh") == "echo the image's hooks" && -z $(<"$root/added/install-test/pause") ]]
	# The firmware: QEMU's machine needs none, so the test has the installer find one package, the way it keeps what it
	# finds: as the file of its own disc. Of those that the pool has too, the one with the fewest files, and in another
	# version there, so that the new system shows which of the two it got.
	[[ $(<"$root/added/install-test/firmware") == firmware-carl9170_1.9.9-450-0.1_all.deb ]]
	[[ -x $root/added/tare/debian-hooks.sh && ! -e $root/added/tare/debian-late.sh ]]
	grep -Fq 'tail -f /var/log/syslog >/dev/ttyS0' "$root/added/lib/debian-installer-startup.d/S99install-test"
	if grep -q dmesg "$root/added/lib/debian-installer-startup.d/S99install-test"; then return 1; fi
	# The new system was asked for its login screen, its user and name, the setup's log and its failed units.
	grep -Fqx 'guest systemctl is-active --quiet graphical.target display-manager.service' "$root/log"
	grep -Fqx 'guest id -u tare >/dev/null && hostname' "$root/log"
	[[ $(<"$out/bios-setup.log") == "the setup's log" && -s $out/bios-first-boot.ppm && ! -e $out/bios-install.ppm ]]
	[[ $(grep -c '^monitor quit$' "$root/log") == 1 ]]
	# And whether it is Tare's: its name, nothing half installed, Tare's logos, GRUB's menu, the boot screen, also in
	# the initramfs, with its font, whose switch is on again, the settings' package and the wallpaper; then the other two picture settings, each picture read by GNOME's image
	# library, all fourteen packages, the setup's log, apt's log, Debian's sources, and the desktop's settings as the
	# first account gets them. After each it is asked what is there, which is the line in braces. With a BIOS
	# nothing is asked of the firmware, and there is no log of GRUB's folders.
	diff -u - <(grep -v '^guest { ' "$root/log" | grep -A 10 '^guest \. /etc/os-release && \[') <<'EOF'
guest . /etc/os-release && [ "$PRETTY_NAME" = Tare ] && [ "$ID" = tare ]
guest [ -z "$(dpkg --audit)" ]
guest [ "$(readlink -f /usr/share/images/vendor-logos)" = /usr/share/tare/logos ]
guest grep -q "^menuentry 'Tare GNU/Linux'" /boot/grub/grub.cfg
guest [ "$(plymouth-set-default-theme)" = tare ]
guest lsinitramfs "/boot/initrd.img-$(uname -r)" | grep -Fqx usr/share/plymouth/themes/tare/tare.plymouth
guest lsinitramfs "/boot/initrd.img-$(uname -r)" | grep -q "^usr/share/fonts/opentype/cantarell/."
guest grep -Fqx update_initramfs=yes /etc/initramfs-tools/update-initramfs.conf && [ -z "$(dpkg --verify initramfs-tools)" ]
guest [ "$(dpkg-query -W -f='${Version}' firmware-carl9170 2>/dev/null)" = '1.9.9-690-0.3' ]
guest [ "$(dpkg-query -W -f='${Status}' tare-desktop-settings)" = 'install ok installed' ]
guest GSETTINGS_BACKEND=memory gsettings get org.gnome.desktop.background picture-uri-dark | grep -Fq /usr/share/backgrounds/tare/
EOF
	grep -Fqx 'guest GSETTINGS_BACKEND=memory gsettings get org.gnome.desktop.background picture-uri | grep -Fq /usr/share/backgrounds/tare/' "$root/log"
	grep -Fqx 'guest GSETTINGS_BACKEND=memory gsettings get org.gnome.desktop.screensaver picture-uri | grep -Fq /usr/share/backgrounds/tare/' "$root/log"
	# shellcheck disable=SC2016 # the new system's own variables
	grep -Fqx 'guest uris=$(for key in "background picture-uri" "background picture-uri-dark" "screensaver picture-uri"; do GSETTINGS_BACKEND=memory gsettings get org.gnome.desktop.$key; done | tr -d "'"'"'" | sort -u) && [ -n "$uris" ] && for uri in $uris; do runuser -u tare -- gjs -c "const p = imports.gi.GdkPixbuf.Pixbuf.new_from_file(ARGV[0]); print(ARGV[0], p.get_width(), p.get_height())" "${uri#file://}" || exit 1; done' "$root/log"
	# shellcheck disable=SC2016
	grep -Fqx 'guest [ "$(dpkg-query -W -f='"'"'${Package} ${Status}\n'"'"' '"${tare_package_names[*]}"' | grep -c '"'"' install ok installed$'"'"')" = 14 ]' "$root/log"
	# shellcheck disable=SC2016
	grep -Fqx 'guest { dpkg-query -W -f='"'"'${Package} ${Version} ${Status}\n'"'"' '"${tare_package_names[*]}"'; } 2>&1' "$root/log"
	grep -Fqx "guest [ \"\$(grep '^ \[ INFO \] [0-9]*/[0-9]* ' /var/log/tare/system.log | tail -n 1)\" = ' [ INFO ] 5/5 Desktop settings' ] && [ \"\$(tail -n 1 /var/log/tare/system.log)\" = ' [  OK  ] Tare is set up' ] && ! grep -q 'desktop-settings: not done:' /var/log/tare/system.log" "$root/log"
	grep -q "^guest \[ -s /var/log/apt/term.log \] && ! grep -Eq '(grub-name|boot-theme|tare-boot-fonts|tare-release|tare-branding|tare-desktop-settings|desktop-settings|tare-theme|tare-sources): |.*' /var/log/apt/term.log\$" "$root/log"
	grep -Fqx "guest [ \"\$(runuser -u tare -- gsettings get org.gnome.shell favorite-apps)\" = \"['firefox.desktop', 'org.gnome.Nautilus.desktop', 'libreoffice-startcenter.desktop', 'org.gnome.Ptyxis.desktop', 'org.gnome.Software.desktop']\" ]" "$root/log"
	grep -Fqx "guest [ \"\$(runuser -u tare -- gsettings get org.gnome.desktop.interface icon-theme)\" = \"'Tare-yellow'\" ]" "$root/log"
	# The dock, the top bar, the task switcher and the window tiling, each from its package, and True USB Write Progress, of which the first account has its own copy, are
	# the extensions that are on, and the folders have Tare's icons, which Tare Theme's package made.
	grep -Fqx "guest [ \"\$(runuser -u tare -- gsettings get org.gnome.shell enabled-extensions)\" = \"['tare-dock@tare-os', 'tare-topbar@tare-os', 'tare-task-switcher@tare-os', 'tare-tiling@tare-os', 'true-usb-progress@ktauchathuranga.github.io']\" ]" "$root/log"
	grep -Fqx 'guest [ -s /usr/share/gnome-shell/extensions/tare-dock@tare-os/schemas/gschemas.compiled ] && [ -s /usr/share/gnome-shell/extensions/tare-topbar@tare-os/schemas/gschemas.compiled ] && [ -s /usr/share/gnome-shell/extensions/tare-task-switcher@tare-os/schemas/gschemas.compiled ] && [ -s /usr/share/gnome-shell/extensions/tare-tiling@tare-os/schemas/gschemas.compiled ] && [ ! -e /usr/local/share/gnome-shell/extensions ]' "$root/log"
	grep -Fq 'guest cd ~tare/.local/share/gnome-shell/extensions && [ -s true-usb-progress@ktauchathuranga.github.io/extension.js ] && ' "$root/log"
	grep -Fqx 'guest [ -s /usr/share/icons/Tare-yellow/scalable/places/folder.svg ]' "$root/log"
	grep -Fqx 'guest [ -s /var/lib/tare/gtk3-accent.css ] && [ -s /var/lib/tare/gtk3-accent-dark.css ]' "$root/log"
	grep -Fqx 'guest grep -Fqx Icon=tare-libreoffice /usr/local/share/applications/libreoffice-startcenter.desktop' "$root/log"
	# shellcheck disable=SC2016 # the new system's own variables
	grep -Fqx 'guest [ "$(systemctl --global is-enabled tare-gtk3-theme.service)" = enabled ]' "$root/log"
	# shellcheck disable=SC2016
	grep -Fqx 'guest [ "$(systemctl --global is-enabled tare-icons-sync.path tare-icons-sync.service | grep -cx enabled)" = 2 ]' "$root/log"
	# shellcheck disable=SC2016
	grep -Fqx 'guest said=$(tare-sources list --json) && echo "$said" | grep -Eq '"'"'"title" *: *"Debian"'"'"'' "$root/log"
	if grep -q 'efibootmgr\|debconf-show\|/boot/efi' "$root/log"; then return 1; fi
	[[ ! -e $out/bios-grub.log ]]
	# A run where all is well leaves what it asked and what was answered in a file. It starts with the image, by
	# the SHA-256 that was taken of it before anything else was done, and with whose scripts and packages they
	# were. Each of the thirty checks has its name, its command and what that ended with, and the command that
	# says what is there, with what it said: the installer's log, which is this computer's, has the one command.
	# It ends with the test's last three lines.
	[[ $(head -n 1 "$root/log") == "sha256sum $iso" ]]
	# shellcheck disable=SC2016 # the new system's own variables
	diff -u <(printf '%s\n' "# What install-test.sh asked of the system installed from $iso with bios, and what it answered." \
		'# SHA-256 of the image: 5ca1ab1e0ddba11' "# Its answers, scripts and packages were the image's." '' \
		'== its name' '$ . /etc/os-release && [ "$PRETTY_NAME" = Tare ] && [ "$ID" = tare ]' '(ended 0)' \
		'$ . /etc/os-release; echo "$PRETTY_NAME, with the ID $ID"' 'Tare, with the ID debian' '(ended 0)' '' \
		'== packages half installed') <(head -n 12 "$out/bios-checks.log")
	[[ $(grep -c '^== ' "$out/bios-checks.log") == 36 && $(grep -c '^\$ ' "$out/bios-checks.log") == 70 ]]
	grep -Fqx "== the first account's picture" "$out/bios-checks.log"
	[[ $(grep -c '^(ended 0)$' "$out/bios-checks.log") == 70 ]]
	grep -Fqx "== the country's formats" "$out/bios-checks.log"
	# The catalogues of VS Code, Claude, Firefox and NVIDIA's driver are among the system's own, each with its icon.
	grep -Fqx "guest [ -s /usr/share/swcatalog/xml/packages.microsoft.com.xml ] && [ -s /usr/share/swcatalog/icons/packages.microsoft.com/128x128/com.microsoft.VSCode.png ] && [ -s /usr/share/swcatalog/xml/downloads.claude.ai.xml ] && [ -s /usr/share/swcatalog/icons/downloads.claude.ai/128x128/com.anthropic.Claude.png ] && [ -s /usr/share/swcatalog/xml/packages.mozilla.org.xml ] && [ -s /usr/share/swcatalog/icons/packages.mozilla.org/128x128/firefox.png ] && [ -s /usr/share/swcatalog/xml/tare-nvidia-driver.xml ] && [ -s /usr/share/swcatalog/icons/tare/128x128/dev.tareos.NvidiaDriver.png ] && [ ! -e /var/lib/swcatalog/xml/packages.microsoft.com.xml ]" "$root/log"
	# Debian's sources are in apt's current format, with Debian's key, and there is no sources.list. They name testing,
	# where Tare's own source names tare, and apt has the setting that lets testing have a new codename. The system's own codename is the one Debian's file has.
	# shellcheck disable=SC2016
	grep -Fqx 'guest [ "$(sed -n "s/^Suites: //p" /etc/apt/sources.list.d/debian.sources | tr "\n" " ")" = "testing testing-updates testing-security " ] && [ "$(sed -n "s/^Suites: //p" /etc/apt/sources.list.d/tare.sources)" = tare ] && apt-config dump | grep -Fqx '"'"'Acquire::AllowReleaseInfoChange::Codename "true";'"'"' && grep -q ^VERSION_CODENAME= /etc/os-release && [ "$(grep ^VERSION_CODENAME= /etc/os-release)" = "$(grep ^VERSION_CODENAME= /usr/lib/os-release.debian)" ]' "$root/log"
	grep -Fqx "guest [ ! -e /etc/apt/sources.list ] && grep -Fqx 'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg' /etc/apt/sources.list.d/debian.sources" "$root/log"
	grep -Fqx "== the installer's log, which is this computer's $out/bios-install.log" "$out/bios-checks.log"
	grep -q "^\$ grep -aE '(grub-name|.*' $out/bios-install.log | head -n 3\$" "$out/bios-checks.log"
	diff -u <(tail -n 3 <<<"$output") <(tail -n 3 "$out/bios-checks.log")
	[[ -z $(tail -n 4 "$out/bios-checks.log" | head -n 1) ]]
	# Before those is how long the install took, also for an image without the system on it, as this one. And the
	# lists that two installs are compared by are there. Nothing is asked that only the other image has to answer.
	tail -n 5 "$out/bios-checks.log" | head -n 1 | grep_all -Ex 'install-test: [0-9]+ seconds from the end of partitioning to the restart'
	[[ $(<"$out/bios-packages.txt") == $'bash 5.3-1\ntare-release 0~dev' && $(<"$out/bios-manual.txt") == tare-release ]]
	[[ $(<"$out/bios-caps.txt") == '/usr/bin/ping cap_net_raw=ep' ]]
	[[ $(<"$out/bios-verify.txt") == $'??5?????? c /etc/first\n??5?????? c /etc/second' ]]
	# The files of /etc, by their names: what is in each, or where it leads.
	[[ $(<"$out/bios-etc.txt") == $'22cd  /etc/first\n/usr/share/zoneinfo/UTC  /etc/localtime\n11ab  /etc/second' ]]
	grep -Fq 'find /etc \( -type l -printf "%l  %p\n" \) -o \( -type f -exec sha256sum {} + \)' "$root/log"
	# shellcheck disable=SC2016 # dpkg-query's own fields
	grep -Fq 'dpkg-query -W -f='"'"'${Package} ${Version}\n'"'" "$root/log"
	if grep -q 'the copy of the system\|00tare-install\|nothing from the network\|the language' "$out/bios-checks.log"; then return 1; fi
	# An image that cannot be read for its SHA-256 is refused before anything starts.
	: >"$root/log"
	if output=$("${run[@]:0:7}" MOCK_NO_SUM=1 "${run[@]:7}" 2>&1) ||
		[[ $output != "install-test: Unable to read $iso for its SHA-256." ]]; then
		return 1
	fi
	[[ $(<"$root/log") == "sha256sum $iso" ]]

	# The test's script in the installer, in the installer's place: it names a step as it starts and ends, on the
	# serial port, and gives the step's exit code back; the network step's other uses go by unnamed. Before the
	# step it is told to wait before, it waits for the test's disc, and takes the scripts and the next step from it.
	mkdir -p "$root/guest/install-test" "$root/guest/tare" "$root/guest/disc" "$root/guest/bin"
	sed -e "s#/install-test/#$root/guest/install-test/#g" -e "s# /tare/# $root/guest/tare/#g" \
		-e "s#>/dev/ttyS0#>>$root/guest/serial#g" -e "s#/dev/sr\[0-9\]\*#$root/guest/sr[0-9]*#" -e 's/ -b / -e /' -e "s#/target/etc/#$root/guest/target/etc/#g" \
		-e "s#/cdrom/firmware/#$root/guest/cdrom/firmware/#g; s#/var/cache/firmware#$root/guest/cache/firmware#g" \
		"$root/added/tare/debian-hooks.sh" >"$root/guest/steps"
	# shellcheck disable=SC2016 # the stand-in's own variables
	printf '%s\n' 'echo "hooks $*" >>"$MOCK_SERIAL"' '[ "$1" != network ]' >"$root/guest/install-test/debian-hooks.sh"
	# mount gives the disc's folder once it is in, which is from the second time it is asked. One folder over
	# another is only written down, and fails where MOCK_BIND says so.
	# shellcheck disable=SC2016
	printf '%s\n' '#!/bin/sh' 'case ${0##*/}:$2 in' 'umount:*) [ "$1" = /cdrom/tare/packages ] && echo "umount $*" >>"$MOCK_GUEST/mounts" || rm -rf "$1" ;;' \
		'mount:bind) echo "mount $*" >>"$MOCK_GUEST/mounts"; exit "${MOCK_BIND:-0}" ;;' \
		'mount:*) [ -e "$MOCK_GUEST/asked" ] || { : >"$MOCK_GUEST/asked"; exit 1; }; rmdir "$6"; cp -r "$MOCK_GUEST/disc" "$6" ;;' \
		'esac' >"$root/guest/bin/mount"
	cp "$root/guest/bin/mount" "$root/guest/bin/umount"
	chmod +x "$root/guest/bin/mount" "$root/guest/bin/umount"
	: >"$root/guest/sr0"
	echo late >"$root/guest/install-test/pause"
	echo packages >"$root/guest/disc/install-test"
	echo 'echo the hooks of the tree' >"$root/guest/disc/debian-hooks.sh"
	echo "the tree's late" >"$root/guest/disc/debian-late.sh"
	mkdir "$root/guest/disc/packages"
	echo "the tree's release" >"$root/guest/disc/packages/tare-release.deb"
	run=(env PATH="$root/guest/bin:$root/bin:$PATH" MOCK_SERIAL="$root/guest/serial" MOCK_GUEST="$root/guest" sh "$root/guest/steps")
	"${run[@]}" early
	code=0
	"${run[@]}" network || code=$?
	"${run[@]}" connect write_loopback
	diff -u <(printf '%s\n' 'install-test: early' 'hooks early' 'install-test: early ended 0' 'install-test: network' \
		'hooks network' 'install-test: network ended 1' 'hooks connect write_loopback') "$root/guest/serial"
	[[ $code == 1 ]]
	: >"$root/guest/serial"
	output=$("${run[@]}" late)
	diff -u <(printf 'install-test: %s\n' 'waiting before late' 'going on with late' late 'late ended 0') "$root/guest/serial"
	[[ $output == 'the hooks of the tree' && $(<"$root/guest/install-test/pause") == packages ]]
	[[ $(<"$root/guest/tare/debian-late.sh") == "the tree's late" && ! -e $root/guest/tare/install.sh ]]
	# The tree's packages, which the disc brought, are in the place of the image's while that last step runs, and
	# only then: no other step has them there.
	[[ $(<"$root/guest/install-test/packages/tare-release.deb") == "the tree's release" ]]
	diff -u <(printf '%s\n' "mount -o bind $root/guest/install-test/packages /cdrom/tare/packages" \
		'umount /cdrom/tare/packages') "$root/guest/mounts"
	"${run[@]}" packages >/dev/null
	[[ $(wc -l <"$root/guest/mounts") == 2 ]]
	# The hook's own exit code is the step's, and they are taken away again.
	printf '%s\n' 'echo the hooks of the tree' 'exit 3' >"$root/guest/install-test/debian-hooks.sh"
	: >"$root/guest/serial"
	code=0
	output=$("${run[@]}" late) || code=$?
	[[ $code == 3 && $output == 'the hooks of the tree' && $(wc -l <"$root/guest/mounts") == 4 ]]
	diff -u <(printf 'install-test: %s\n' late 'late ended 3') "$root/guest/serial"
	# Not on a system from the image, which has its packages already: with a folder over a part of the disc, the hook
	# could not take the disc away for apt. The step runs all the same, and its exit code is given back.
	mkdir -p "$root/guest/target/etc/apt/apt.conf.d"
	: >"$root/guest/target/etc/apt/apt.conf.d/00tare-install"
	: >"$root/guest/serial"
	code=0
	output=$("${run[@]}" late) || code=$?
	[[ $code == 3 && $output == 'the hooks of the tree' && $(wc -l <"$root/guest/mounts") == 4 ]]
	diff -u <(printf 'install-test: %s\n' late 'late ended 3') "$root/guest/serial"
	echo 'echo the hooks of the tree' >"$root/guest/install-test/debian-hooks.sh"
	[[ $("${run[@]}" late) == 'the hooks of the tree' && $(wc -l <"$root/guest/mounts") == 4 ]]
	rm -r "$root/guest/target"
	# Where they cannot be put there, the step is not run, and ends with an error that says so.
	: >"$root/guest/serial"
	code=0
	output=$(MOCK_BIND=1 "${run[@]}" late) || code=$?
	[[ $code == 1 && -z $output ]]
	diff -u <(printf 'install-test: %s\n' late "no place for the tree's packages" 'late ended 1') "$root/guest/serial"
	# The firmware that the test has the installer find: the file of the installer's disc goes where the installer
	# keeps what it finds, before the first of the two steps that install from there, and once.
	rm -r "$root/guest/install-test/packages"
	: >"$root/guest/install-test/pause"
	[[ ! -e $root/guest/cache ]]
	mkdir -p "$root/guest/cdrom/firmware"
	echo "the installer's file" >"$root/guest/cdrom/firmware/firmware-carl9170_1.9.9-450-0.1_all.deb"
	cp "$root/added/install-test/firmware" "$root/guest/install-test/firmware"
	: >"$root/guest/serial"
	"${run[@]}" early >/dev/null
	[[ ! -e $root/guest/cache ]]
	"${run[@]}" packages >/dev/null
	[[ $(<"$root/guest/cache/firmware/firmware-carl9170_1.9.9-450-0.1_all.deb") == "the installer's file" ]]
	diff -u <(printf 'install-test: %s\n' early 'early ended 0' 'firmware found: firmware-carl9170_1.9.9-450-0.1_all.deb' packages \
		'packages ended 0') <(grep -v '^hooks ' "$root/guest/serial")
	rm "$root/guest/cache/firmware/firmware-carl9170_1.9.9-450-0.1_all.deb"
	"${run[@]}" late >/dev/null
	[[ -z $(ls "$root/guest/cache/firmware") ]]
	# On a system from the image the first such step is the last one. A file that the disc does not have is said.
	rm -r "$root/guest/cache" "$root/guest/install-test/firmware-found" "$root/guest/cdrom"
	: >"$root/guest/serial"
	"${run[@]}" late >/dev/null
	diff -u <(printf 'install-test: %s\n' 'no firmware to find: firmware-carl9170_1.9.9-450-0.1_all.deb' late 'late ended 0') \
		<(grep -v '^hooks ' "$root/guest/serial")
	pass "Debian installer image, installed: answers and steps in the installer, the new system and what it is asked, the test's script"
}

test_debian_trial_uefi() {
	local root="$test_dir/debian-trial-uefi" iso run out base built output name asks
	trial_stand_ins
	# With UEFI, a network card and this tree's files: OVMF's firmware with settings of the test's own, and in
	# the installer the tree's answers and scripts.
	: >"$root/log"
	output=$("${run[@]:0:7}" TARE_TEST_NIC=1 TARE_TEST_FILES=tree TARE_PACKAGES="$test_dir/packages" "${run[@]:7}" uefi)
	[[ $(tail -n 1 <<<"$output") == "install-test: $iso installs Tare with uefi in 0:"??"; the disk is $out/disk.qcow2" ]]
	grep -Fq "the tree's answers and scripts" <<<"$output"
	grep -q "^qemu .* -nic user,model=virtio-net-pci -drive if=pflash,format=raw,readonly=on,file=$root/code.fd -drive if=pflash,format=qcow2,file=$out/vars.qcow2 -kernel $out/vmlinuz -initrd $out/initrd.gz -append --- quiet -serial file:$out/uefi-install.log\$" "$root/log"
	grep -Fqx "qemu-img convert -f raw -O qcow2 $root/vars.fd $out/vars.qcow2" "$root/log"
	[[ $(<"$out/vars.qcow2") == vars && $(<"$root/vars.fd") == vars ]]
	added
	diff -u <(sed '/^### install-test.sh/,$d' "$root/added/preseed.cfg") <(cat installers/debian-preseed.cfg && echo)
	if grep -q netcfg/enable "$root/added/preseed.cfg"; then return 1; fi
	grep -Fqx 'd-i passwd/username string tare' "$root/added/preseed.cfg"
	cmp -s installers/debian-hooks.sh "$root/added/install-test/debian-hooks.sh"
	cmp -s installers/debian-late.sh "$root/added/tare/debian-late.sh"
	cmp -s installers/install.sh "$root/added/tare/install.sh"
	# And the tree's packages, the ones it was given, each under its name alone, where the test's script in the
	# installer finds them. Nothing else of the tree is added.
	for name in "${tare_package_names[@]}"; do
		cmp -s "$test_dir/packages/${name}"_*.deb "$root/added/install-test/packages/$name.deb"
	done
	[[ $(find "$root/added/tare" "$root/added/install-test/packages" -type f | wc -l) == 17 ]]
	if grep -Fq "building Tare's packages" <<<"$output"; then return 1; fi
	# With UEFI the new system is also asked where GRUB is: its folder under Tare's name without Debian's, the
	# firmware's entry it started from, and GRUB's answer on its copy for removable disks. What it found of the
	# firmware and the folders is in the log. It is not restarted, and nothing is asked of Secure Boot.
	grep -Fqx 'guest [ -s /boot/efi/EFI/tare/shimx64.efi ] && [ -s /boot/efi/EFI/tare/grubx64.efi ] && [ -s /boot/efi/EFI/tare/grub.cfg ] && [ ! -e /boot/efi/EFI/debian ]' "$root/log"
	# shellcheck disable=SC2016
	grep -Fqx 'guest entries=$(efibootmgr) && current=$(printf "%s\n" "$entries" | sed -n "s/^BootCurrent: //p") && [ -n "$current" ] && printf "%s\n" "$entries" | grep -q "^BootOrder: $current" && printf "%s\n" "$entries" | grep -q "^Boot$current\\* tare[[:space:]].*\\\\EFI\\\\tare\\\\shimx64\\.efi"' "$root/log"
	[[ $(grep -c '^guest entries=' "$root/log") == 1 ]]
	# What that command makes of what efibootmgr says, with a stand-in for it here: the entry the system started
	# from has to be the first of the firmware's order, be named tare, and start shim in Tare's folder.
	asks=$(sed -n "s/^readonly from_tare='\(.*\)'\$/\1/p" installers/install-test.sh)
	mkdir "$root/firmware"
	# shellcheck disable=SC2016 # the stand-in's own variables
	printf '%s\n' '#!/bin/sh' '[ -s "$MOCK_ENTRIES" ] && cat "$MOCK_ENTRIES"' >"$root/firmware/efibootmgr"
	chmod +x "$root/firmware/efibootmgr"
	# from_entry CURRENT ORDER ENTRY: the command's answer where the firmware says so of its entry 0003.
	from_entry() {
		printf '%s\n' "BootCurrent: $1" 'Timeout: 0 seconds' "BootOrder: $2" \
			$'Boot0000* BootManagerMenuApp\tFvVol(7cb8bdc9)/FvFile(eec25bdc)' \
			$'Boot0002* UEFI Misc Device\tPciRoot(0x0)/Pci(0x3,0x0){auto_created_boot_option}' \
			"Boot0003* $3" >"$root/entries"
		MOCK_ENTRIES="$root/entries" PATH="$root/firmware:$PATH" sh -c "$asks"
	}
	[[ -n $asks ]]
	from_entry 0003 0003,0000,0002 $'tare\tHD(1,GPT,08a26549,0x800,0x1e8000)/\\EFI\\tare\\shimx64.efi'
	if from_entry 0003 0003,0000,0002 $'debian\tHD(1,GPT,08a26549,0x800,0x1e8000)/\\EFI\\tare\\shimx64.efi'; then return 1; fi
	if from_entry 0003 0003,0000,0002 $'tare\tHD(1,GPT,08a26549,0x800,0x1e8000)/\\EFI\\debian\\shimx64.efi'; then return 1; fi
	if from_entry 0003 0003,0000,0002 $'tare\tHD(1,GPT,08a26549,0x800,0x1e8000)/\\EFI\\tare\\grubx64.efi'; then return 1; fi
	if from_entry 0003 0000,0003,0002 $'tare\tHD(1,GPT,08a26549,0x800,0x1e8000)/\\EFI\\tare\\shimx64.efi'; then return 1; fi
	if from_entry 0002 0003,0000,0002 $'tare\tHD(1,GPT,08a26549,0x800,0x1e8000)/\\EFI\\tare\\shimx64.efi'; then return 1; fi
	: >"$root/entries"
	if MOCK_ENTRIES="$root/entries" PATH="$root/firmware:$PATH" sh -c "$asks"; then return 1; fi
	# The file of the checks has the three of UEFI too, and says that the scripts and packages were the tree's.
	grep -Fqx "# Its answers, scripts and packages were the tree's." "$out/uefi-checks.log"
	# With a network card, two more: neither the setup's log nor the installer's has a download from the network.
	[[ $(grep -c '^== ' "$out/uefi-checks.log") == 41 ]]
	grep -Fqx "guest [ -s /var/log/tare/system.log ] && ! grep -Eq 'Get:[0-9]+ https?://' /var/log/tare/system.log" "$root/log"
	grep -Fqx "== nothing from the network, in the setup's log" "$out/uefi-checks.log"
	grep -Fqx "== nothing from the network, in the installer's log" "$out/uefi-checks.log"
	if grep -q history.log "$root/log"; then return 1; fi
	grep -Fqx "== the firmware's boot entries" "$out/uefi-checks.log"
	grep -Fqx "guest debconf-show grub-efi-amd64 | grep -q 'grub2/force_efi_extra_removable: true'" "$root/log"
	grep -Fq "its name, its look, its packages, the setup's last step and the desktop's settings, and GRUB under Tare's name" <<<"$output"
	grep -Fqx '$ cat /proc/sys/kernel/random/boot_id; efibootmgr; ls -l /boot/efi/EFI/*; cat /boot/efi/EFI/*/grub.cfg' "$out/uefi-grub.log"
	if grep -q 'SecureBoot\|^guest restart' "$root/log"; then return 1; fi
	# A folder of packages without one of the fourteen is refused, before anything starts.
	mkdir "$root/few"
	cp "$test_dir/packages"/tare-release_*.deb "$root/few/"
	: >"$root/log"
	if output=$("${run[@]:0:7}" TARE_TEST_FILES=tree TARE_PACKAGES="$root/few" "${run[@]:7}" 2>&1) ||
		[[ $output != *"$root/few does not have one package tare-archive-keyring: make packages builds them, in dist/packages."* ]]; then
		return 1
	fi
	if grep -q '^qemu ' "$root/log"; then return 1; fi

	pass "Debian installer image, installed with UEFI: the tree's files and packages, a network card, GRUB under Tare's name"
}

test_debian_trial_secureboot() {
	local root="$test_dir/debian-trial-secureboot" iso run out base built output secure state
	trial_stand_ins
	# With Secure Boot: OVMF's firmware that has it, which alone writes its settings, and the installer's kernel
	# started as it is, with its word on Secure Boot on the serial port. The new system, which restarts in its
	# machine, says that Secure Boot is on, and has GRUB under Tare's name, as the package left it: nothing is moved
	# by the test. It is restarted, GRUB's package is set up again and it is restarted once more, each time to its
	# login screen with Secure Boot on, started from Tare's entry, and Tare's folder without Debian's.
	: >"$root/log"
	output=$("${run[@]}" secureboot)
	diff -u <(printf 'install-test: secureboot: %s\n' 'starting the new system from the disk...' \
		"the system it installed is Tare's all through: its name, its look, its packages, the setup's last step and the desktop's settings, and GRUB under Tare's name" \
		"restarted with GRUB under Tare's name, after 0:00: at its login screen with Secure Boot on, started from Tare's entry; the EFI partition has BOOT, tare" \
		"setting up GRUB's package again, as an update of it does..." \
		"restarted after GRUB's package was set up again, after 0:00: at its login screen with Secure Boot on, started from Tare's entry; the EFI partition has BOOT, tare" \
		'Tare starts to its login screen after N seconds, with no unit that failed' &&
		echo "install-test: $iso installs Tare with secureboot in 0:00; the disk is $out/disk.qcow2") \
		<(sed -e 's/after [0-9]* seconds/after N seconds/' -e 's/0:[0-5][0-9]/0:00/' <<<"$output" | tail -n 7)
	secure='-machine q35,smm=on -global driver=cfi.pflash01,property=secure,value=on'
	grep -q "^qemu .* -drive if=pflash,format=raw,readonly=on,file=$root/code.fd -drive if=pflash,format=qcow2,file=$out/vars.qcow2 $secure -fw_cfg name=opt/org.tianocore/EnableLegacyLoader,string=yes -kernel $out/vmlinuz -initrd $out/initrd.gz -append --- quiet -serial file:$out/secureboot-install.log\$" "$root/log"
	grep -q "^qemu .*file=$out/vars.qcow2 $secure -boot c -snapshot -action reboot=reset\$" "$root/log"
	[[ $(grep -c '^qemu ' "$root/log") == 2 ]]
	added
	grep -Fqx "dmesg 2>/dev/null | grep 'secureboot: ' >/dev/ttyS0 2>/dev/null || true" "$root/added/lib/debian-installer-startup.d/S99install-test"
	# What the new system was asked of GRUB and the firmware, in order. At each of its three starts: the
	# firmware's entries and the loaders' folders, for the log, whether Secure Boot is on, and whether it started
	# from Tare's entry. Between them, the restart, and GRUB's package set up again before the second.
	state='guest { cat /proc/sys/kernel/random/boot_id; efibootmgr; ls -l /boot/efi/EFI/*; cat /boot/efi/EFI/*/grub.cfg; } 2>&1'
	secure='guest { od -An -tu1 /sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c; } 2>&1'
	diff -u <(printf '%s\n' "$state" "$secure" 'guest entries=' 'guest restart 1' "$state" "$secure" \
		'guest ls /boot/efi/EFI | LC_ALL=C sort | xargs' 'guest entries=' \
		'guest { dpkg-reconfigure -fnoninteractive grub-efi-amd64; } 2>&1' 'guest restart 2' "$state" "$secure" \
		'guest ls /boot/efi/EFI | LC_ALL=C sort | xargs' 'guest entries=') \
		<(grep '^guest \({ cat /proc\|{ od \|{ dpkg-reconfigure\|restart\|ls \|entries=\)' "$root/log" | sed 's/^guest entries=.*/guest entries=/')
	# The file of the checks ends with what the test said from then on: that all is Tare's, both restarts, and
	# its last two lines.
	diff -u <(tail -n 7 <<<"$output" | grep -v "starting the new system\|setting up GRUB's package") \
		<(tail -n 5 "$out/secureboot-checks.log")
	# Its screen after each start is kept, and what the check ran there with what that said: what the firmware
	# has for Secure Boot among it, each time.
	[[ -s $out/secureboot-first-boot.ppm && -s $out/secureboot-grub-moved.ppm && -s $out/secureboot-grub-again.ppm ]]
	grep -Fqx '$ dpkg-reconfigure -fnoninteractive grub-efi-amd64' "$out/secureboot-grub.log"
	[[ $(grep -c '^   6   0   0   0   1$' "$out/secureboot-grub.log") == 3 ]]
	# It fails on Secure Boot that is off, which is a firmware that has none: as soon as the installer's kernel
	# says so. In the new system it says what the firmware has for it, whatever the cause, before anything else is
	# asked of GRUB. It fails on a system that starts again with Debian's folder still there, and on one that
	# starts again from another entry of the firmware than Tare's.
	: >"$root/log"
	if output=$("${run[@]:0:7}" MOCK_INSECURE=1 MOCK_STUCK=early "${run[@]:7}" secureboot 2>&1) ||
		[[ $output != *"install-test: secureboot: Secure Boot is off in the installer: $root/code.fd and $root/vars.fd are not OVMF's firmware with Secure Boot and its settings with Microsoft's keys. The screen then is $out/secureboot-install.ppm."* ]]; then
		return 1
	fi
	[[ $(grep -c '^qemu ' "$root/log") == 1 ]]
	"${run[@]:0:7}" MOCK_INSECURE=1 "${run[@]:7}" uefi >/dev/null
	: >"$root/log"
	if output=$("${run[@]:0:7}" MOCK_SECURE='   6   0   0   0   0' "${run[@]:7}" secureboot 2>&1) ||
		[[ $output != *"install-test: secureboot: the new system does not say that Secure Boot is on: the firmware's SecureBoot variable, whose last byte is 1 when it is, has 6 0 0 0 0 there. See $out/secureboot-grub.log. The screen then is $out/secureboot-first-boot.ppm."* ]]; then
		return 1
	fi
	if grep -q 'dpkg-reconfigure\|^guest restart\|^guest entries=' "$root/log"; then return 1; fi
	if output=$("${run[@]:0:7}" MOCK_SECURE='od: SecureBoot: No such file or directory' "${run[@]:7}" secureboot 2>&1) ||
		[[ $output != *"has od: SecureBoot: No such file or directory there. See $out/secureboot-grub.log."* ]]; then
		return 1
	fi
	if output=$("${run[@]:0:7}" MOCK_EFI='BOOT debian tare' "${run[@]:7}" secureboot 2>&1) ||
		[[ $output != *"install-test: secureboot: the new system restarted with GRUB under Tare's name has not GRUB under Tare's name alone: the EFI partition's folders are BOOT debian tare. The screen then is $out/secureboot-grub-moved.ppm."* ]]; then
		return 1
	fi
	: >"$root/log"
	if output=$("${run[@]:0:7}" MOCK_FROM=3 "${run[@]:7}" secureboot 2>&1) ||
		[[ $output != *"install-test: secureboot: the new system restarted after GRUB's package was set up again did not start from GRUB under Tare's name as the firmware's first boot entry. See $out/secureboot-grub.log. The screen then is $out/secureboot-grub-again.ppm."* ]]; then
		return 1
	fi
	[[ $(grep -c '^guest restart' "$root/log") == 2 ]]
	pass "Debian installer image, installed with Secure Boot: GRUB under Tare's name through two restarts, refusals"
}

test_debian_trial_driver_key() {
	local root="$test_dir/debian-trial-driver-key" iso run out base built output
	trial_stand_ins
	# With a card of NVIDIA's, which an answer tells the installer of, and Secure Boot: the test goes on from the
	# installer's screen with the code, and types that code on shim's, which is the first that the new system shows.
	: >"$root/log"
	output=$("${run[@]:0:7}" TARE_TEST_NVIDIA=1 MOCK_KEY=4719 "${run[@]:7}" secureboot)
	grep -Eqx "install-test: secureboot: the installer shows the code for the key of NVIDIA's driver, after 0:[0-5][0-9]" <<<"$output"
	grep -Eqx "install-test: secureboot: shim's screen took the code for the key of NVIDIA's driver, after 0:[0-5][0-9]: the machine starts again" <<<"$output"
	added
	grep -Fqx 'd-i tare/nvidia-card boolean true' "$root/added/preseed.cfg"
	# The keys: Enter in the installer, as often as it took, and then those that take the key, in their order.
	diff -u <(printf 'monitor sendkey %s\n' down ret down ret down ret 4 7 1 9 ret ret) \
		<(grep '^monitor sendkey' "$root/log" | sed -n '/down$/,$p')
	[[ $(grep -m 1 '^monitor sendkey' "$root/log") == 'monitor sendkey ret' ]]
	[[ -s $out/secureboot-driver-key.ppm ]]
	grep -q "^guest LC_ALL=C mokutil --test-key /var/lib/dkms/mok.pub | grep -q ' is already enrolled\$'" "$root/log"
	grep -q "^guest grep -q 'DKMS module signing key' /proc/keys" "$root/log"
	# Neither the test's answers nor what it says has the code.
	if grep -q 4719 "$root/added/preseed.cfg" <<<"$output" || [[ $output == *4719* ]]; then return 1; fi
	# It fails where the installer did not ask the firmware, where shim's screen does not come up, and where the
	# firmware does not know the key in the end.
	if output=$("${run[@]:0:7}" TARE_TEST_NVIDIA=1 "${run[@]:7}" secureboot 2>&1) ||
		[[ $output != *"install-test: secureboot: the installer did not ask the firmware to take the key of NVIDIA's driver, or showed no code of four digits (the code it kept: none). What it says of the key: "*"tare: No graphics card of NVIDIA's"* ]]; then
		return 1
	fi
	if output=$("${run[@]:0:7}" TARE_TEST_NVIDIA=1 MOCK_KEY=4719 MOCK_NO_SHIM=1 "${run[@]:7}" secureboot 2>&1) ||
		[[ $output != *"install-test: secureboot: shim's screen, which takes the key of NVIDIA's driver, did not come up in 3 seconds of the new system's first start."* ]]; then
		return 1
	fi
	if output=$("${run[@]:0:7}" TARE_TEST_NVIDIA=1 MOCK_KEY=4719 MOCK_UNKNOWN_KEY=1 "${run[@]:7}" secureboot 2>&1) ||
		[[ $output != *"Not as it should be: the key of NVIDIA's driver, which the firmware knows"* ]]; then
		return 1
	fi
	# Without Secure Boot there is nothing to ask, which the installer has to have said; and there is a card or not.
	"${run[@]:0:7}" TARE_TEST_NVIDIA=1 MOCK_KEY=off "${run[@]:7}" uefi >/dev/null
	if output=$("${run[@]:0:7}" TARE_TEST_NVIDIA=1 "${run[@]:7}" uefi 2>&1) ||
		[[ $output != *'Not as it should be: no key asked of the firmware without Secure Boot'* ]]; then
		return 1
	fi
	if output=$("${run[@]:0:7}" TARE_TEST_NVIDIA=yes "${run[@]:7}" 2>&1) ||
		[[ $output != *'TARE_TEST_NVIDIA is 1, or empty.'* ]]; then
		return 1
	fi
	pass "Debian installer image, installed with a card of NVIDIA's: the code read, typed on shim's screen and the key enrolled, refusals"
}

test_debian_trial_checks() {
	local root="$test_dir/debian-trial-checks" iso run out base built output asked
	trial_stand_ins
	# It fails on a system that is not Tare's all through, with any firmware: everything is asked, and what is
	# not as it should be is named together, each with what was found. Here that is the name, the logos, a line
	# of a package's script in the installer's log, and with UEFI the firmware's entry the system started from.
	: >"$root/log"
	if output=$("${run[@]:0:7}" MOCK_NAME='Debian GNU/Linux forky/sid' MOCK_LOGOS=/usr/share/desktop-base/debian-logos "${run[@]:7}" 2>&1) ||
		[[ $output != *"install-test: bios: the system it installed is not Tare's all through. Not as it should be: its name (found: Debian GNU/Linux forky/sid, with the ID debian); the vendor's logos (found: /usr/share/desktop-base/debian-logos). Its screen is $out/bios-first-boot.ppm."* ]]; then
		return 1
	fi
	# shellcheck disable=SC2016
	grep -Fqx 'guest [ "$(systemctl --global is-enabled tare-gtk3-theme.service)" = enabled ]' "$root/log"
	# The file of the checks has what was found in the place of each, and ends with what the test said.
	# shellcheck disable=SC2016
	diff -u <(printf '%s\n' '== its name' '$ . /etc/os-release && [ "$PRETTY_NAME" = Tare ] && [ "$ID" = tare ]' '(ended 1)' \
		'$ . /etc/os-release; echo "$PRETTY_NAME, with the ID $ID"' 'Debian GNU/Linux forky/sid, with the ID debian' '(ended 0)') \
		<(grep -A 5 '^== its name$' "$out/bios-checks.log")
	[[ $(grep -c '^(ended 1)$' "$out/bios-checks.log") == 2 && $(grep -c '^== ' "$out/bios-checks.log") == 36 ]]
	[[ $(tail -n 1 "$out/bios-checks.log") == "$(tail -n 1 <<<"$output")" ]]
	if output=$("${run[@]:0:7}" MOCK_FROM=1 MOCK_SAID="Dec 22 20:01:02 tare: grub-name: GRUB keeps its folder EFI/debian and the firmware's entry for it: grub-install failed (no)." "${run[@]:7}" uefi 2>&1) ||
		[[ $output != *"install-test: uefi: the system it installed is not Tare's all through. Not as it should be: the installer's log (found: Dec 22 20:01:02 tare: grub-name: GRUB keeps its folder EFI/debian and the firmware's entry for it: grub-install failed (no).); the firmware's boot entries (found: BootCurrent: 0002). Its screen is $out/uefi-first-boot.ppm."* ]]; then
		return 1
	fi
	# The firmware the test had the installer find has to be the pool's: the installer's own older file of it is what
	# an install without Tare's step for it leaves, or with that step failing.
	if output=$("${run[@]:0:7}" MOCK_FIRMWARE=1.9.9-450-0.1 "${run[@]:7}" 2>&1) ||
		[[ $output != *"Not as it should be: the computer's firmware, from the image's packages (found: firmware-carl9170 1.9.9-450-0.1). Its screen is"* ]]; then
		return 1
	fi
	# The test's script in the installer says when it has given the installer that file, and the test says it on; where
	# the installer's disc has no such file, the install is stopped for it.
	output=$("${run[@]:0:7}" MOCK_SAID='install-test: firmware found: firmware-carl9170_1.9.9-450-0.1_all.deb' "${run[@]:7}" 2>&1)
	grep -Eqx 'install-test: bios: the installer has firmware-carl9170_1\.9\.9-450-0\.1_all\.deb as firmware that the computer needs, after [0-9:]+' <<<"$output"
	if output=$("${run[@]:0:7}" MOCK_SAID='install-test: no firmware to find: firmware-carl9170_1.9.9-450-0.1_all.deb' "${run[@]:7}" 2>&1) ||
		[[ $output != *"the installer's disc has no /firmware/firmware-carl9170_1.9.9-450-0.1_all.deb, which its list of firmware names"* ]]; then
		return 1
	fi
	# An image with none of the installer's firmware in its pool has none to try: nothing is found for it, and
	# nothing asked of the new system.
	echo 'bash 5.3-1' >"$iso/tare/pool"
	: >"$root/log"
	"${run[@]}" >/dev/null
	added
	[[ ! -e $root/added/install-test/firmware ]]
	if grep -q '^guest .*firmware-' "$root/log"; then
		return 1
	fi
	# Boxes is asked for only where the image has it, in the pool's list or in the system's as one file: an image that
	# was built while Debian testing did not have Boxes is without it, and that is no fault of the install. Where it is
	# asked for, it has to be installed, and neither of the two storage drivers that the setup leaves out with it.
	if grep -q '^guest .*gnome-boxes' "$root/log"; then return 1; fi
	asked=$(grep -c '^== ' "$out/bios-checks.log")
	echo 'gnome-boxes 50.2-1' >>"$iso/tare/pool"
	: >"$root/log"
	"${run[@]}" >/dev/null
	# shellcheck disable=SC2016
	grep -Fqx 'guest [ "$(dpkg-query -W -f='"'"'${Package} ${Status}\n'"'"' gnome-boxes libvirt-daemon-driver-storage-logical libvirt-daemon-driver-storage-iscsi 2>/dev/null | grep '"'"' install ok installed$'"'"')" = '"'"'gnome-boxes install ok installed'"'"' ]' "$root/log"
	[[ $(grep -c '^== ' "$out/bios-checks.log") == $((asked + 1)) ]]
	grep -Fqx '== Boxes, without the two storage drivers' "$out/bios-checks.log"
	echo 'bash 5.3-1' >"$iso/tare/pool"
	echo 'gnome-boxes 50.2-1' >"$iso/tare/system.packages"
	: >"$root/log"
	"${run[@]}" >/dev/null
	grep -q '^guest \[ .*gnome-boxes install ok installed' "$root/log"
	if output=$("${run[@]:0:7}" MOCK_NO_BOXES=1 "${run[@]:7}" 2>&1) ||
		[[ $output != *'Not as it should be: Boxes, without the two storage drivers (found: dpkg-query: no packages found matching gnome-boxes). Its screen is'* ]]; then
		return 1
	fi
	# Amberol is asked for in the same way: where the image has it, FLAC, Ogg and MP3 have to open in it, the first
	# two by Tare's own list of defaults.
	echo 'bash 5.3-1' >"$iso/tare/system.packages"
	: >"$root/log"
	"${run[@]}" >/dev/null
	if grep -q '^guest .*Amberol' "$root/log"; then return 1; fi
	[[ $(grep -c '^== ' "$out/bios-checks.log") == "$asked" ]]
	echo 'amberol 2026.1-1' >>"$iso/tare/pool"
	: >"$root/log"
	"${run[@]}" >/dev/null
	# shellcheck disable=SC2016
	grep -Fqx 'guest [ "$(for type in audio/flac audio/ogg audio/mpeg; do LC_ALL=C XDG_CURRENT_DESKTOP=GNOME gio mime $type | head -n 1; done | grep -c '"'"': io.bassi.Amberol.desktop$'"'"')" = 3 ]' "$root/log"
	[[ $(grep -c '^== ' "$out/bios-checks.log") == $((asked + 1)) ]]
	grep -Fqx '== music, in Amberol' "$out/bios-checks.log"
	if output=$("${run[@]:0:7}" MOCK_NO_AMBEROL=1 "${run[@]:7}" 2>&1) ||
		[[ $output != *'Not as it should be: music, in Amberol (found: Default application for “audio/flac”: firefox.desktop). Its screen is'* ]]; then
		return 1
	fi
	# And so is fingerprint sign-in: where the image has it, its two packages have to be installed, and sudo has to ask
	# for the password still, as Debian leaves it.
	echo 'bash 5.3-1' >"$iso/tare/pool"
	: >"$root/log"
	"${run[@]}" >/dev/null
	if grep -q '^guest .*fprintd' "$root/log"; then return 1; fi
	echo 'libpam-fprintd 1.94.5-4' >>"$iso/tare/pool"
	: >"$root/log"
	"${run[@]}" >/dev/null
	# shellcheck disable=SC2016
	grep -Fqx 'guest [ "$(dpkg-query -W -f='"'"'${Package} ${Status}\n'"'"' fprintd libpam-fprintd 2>/dev/null | grep -c '"'"' install ok installed$'"'"')" = 2 ] && ! grep -q pam_fprintd /etc/pam.d/common-auth' "$root/log"
	[[ $(grep -c '^== ' "$out/bios-checks.log") == $((asked + 1)) ]]
	grep -Fqx '== fingerprint sign-in, and not for sudo' "$out/bios-checks.log"
	if output=$("${run[@]:0:7}" MOCK_SUDO_FINGER=1 "${run[@]:7}" 2>&1) ||
		[[ $output != *'Not as it should be: fingerprint sign-in, and not for sudo (found: fprintd install ok installed libpam-fprintd install ok installed auth [success=2 default=ignore] pam_fprintd.so max-tries=1 timeout=10). Its screen is'* ]]; then
		return 1
	fi
	echo 'bash 5.3-1' >"$iso/tare/pool"
	# Crash dumps are asked for on every image: systemd-coredump is installed, and Tare's file that keeps them off is
	# there with its two settings.
	"${run[@]}" >/dev/null
	# shellcheck disable=SC2016
	grep -Fqx 'guest [ "$(dpkg-query -W -f='"'"'${Status}'"'"' systemd-coredump)" = '"'"'install ok installed'"'"' ] && grep -qx Storage=none /etc/systemd/coredump.conf.d/tare-coredump-off.conf && grep -qx ProcessSizeMax=0 /etc/systemd/coredump.conf.d/tare-coredump-off.conf' "$root/log"
	grep -Fqx '== crash dumps, off' "$out/bios-checks.log"
	if output=$("${run[@]:0:7}" MOCK_DUMPS_ON=1 "${run[@]:7}" 2>&1) ||
		[[ $output != *'Not as it should be: crash dumps, off (found: systemd-coredump install ok installed cat: /etc/systemd/coredump.conf.d/tare-coredump-off.conf: No such file or directory). Its screen is'* ]]; then
		return 1
	fi
	pass "Debian installer image, installed: a system that is not Tare's all through, the computer's firmware, Boxes, Amberol, fingerprint sign-in and crash dumps"
}

test_debian_trial_log() {
	local root="$test_dir/debian-trial-log" iso run out base built output name
	trial_stand_ins
	# No word in the installer's log that a part of the setup failed.
	for name in "tare-release: grub-name failed, so GRUB keeps the name it had in the firmware." \
		"tare-branding: Tare's boot screen could not be made" 'desktop-settings: not done: dock' \
		'boot-theme: update-initramfs failed, so the computer starts with the boot screen it had.' \
		'tare-boot-fonts: Cantarell is not installed, so the boot screen shows its text as boxes.' \
		'tare-desktop-settings: the settings of this computer could not be made' \
		"tare-sources: not all of Tare's package sources could be brought up to date" \
		"debian-late: Tare's packages did not install: tare-release" \
		'debian-late: grub-name failed, so GRUB keeps the name it had in the firmware.' \
		"debian-late: the computer's own certificate could not be made" \
		"The language's packages are not installed: tasksel ended with an error" \
		'The installation disc could not be mounted again: the setup goes on without what is on it' \
		'dpkg: error processing package tare-branding (--configure):'; do
		if output=$("${run[@]:0:7}" MOCK_SAID="Dec 22 20:01:02 tare: $name" "${run[@]:7}" 2>&1) ||
			[[ $output != *"Not as it should be: the installer's log (found: Dec 22 20:01:02 tare: $name). Its screen"* ]]; then
			return 1
		fi
	done
	# What apt says of a package as it sets it up is no such line, tasksel's own package among them.
	"${run[@]:0:7}" MOCK_SAID='Dec 22 20:01:02 in-target: Setting up tasksel (3.86) ...' "${run[@]:7}" >/dev/null
	"${run[@]:0:7}" MOCK_SAID='Dec 22 20:01:02 tare: Setting up tare-release (0~dev) ...' "${run[@]:7}" >/dev/null
	# Nor may a part that the installer runs once the base system is there fail, from any image: 50install-firmware
	# finds the computer's firmware and microcode. The part for Debian's mirror fails in every install without a
	# network, which is as it should be.
	name='Dec 31 12:01:02 base-installer: warning: /usr/lib/post-base-installer.d/50install-firmware returned error code 1'
	if output=$("${run[@]:0:7}" MOCK_SAID="$name" "${run[@]:7}" 2>&1) ||
		[[ $output != *"Not as it should be: the installer's log (found: $name). Its screen"* ]]; then
		return 1
	fi
	"${run[@]:0:7}" MOCK_SAID='Dec 31 12:01:09 apt-setup: warning: /usr/lib/apt-setup/generators/50mirror returned error code 1; discarding output' "${run[@]:7}" >/dev/null

	# English in Portugal: the formats are Portugal's, with the quotes that some tools put around a value or without. The
	# language's own formats are not, nor is a file that names none, as a system is left with that lost the link to it.
	"${run[@]:0:7}" MOCK_LOCALE=$'LANG="en_US.UTF-8"\nLC_TIME="pt_PT.UTF-8"' "${run[@]:7}" >/dev/null
	for name in LANG=en_US.UTF-8 $'LANG=en_US.UTF-8\nLC_TIME=en_US.UTF-8'; do
		if output=$("${run[@]:0:7}" MOCK_LOCALE="$name" "${run[@]:7}" 2>&1) ||
			[[ $output != *"Not as it should be: the country's formats (found: ${name//$'\n'/ }). Its screen"* ]]; then
			return 1
		fi
	done

	# An install the old way builds the initramfs twice, with the kernel and at the end, and is not asked about it.
	"${run[@]:0:7}" MOCK_SAID="$built"$'\r\n'"$built" "${run[@]:7}" >/dev/null
	pass "Debian installer image, installed: what failed by the installer's log, and the country's formats"
}

test_debian_trial_system() {
	local root="$test_dir/debian-trial-system" iso run out base built output name copied
	trial_stand_ins
	# An image with the system on it, as one file. The installer's log has to say that it was copied, and no word of
	# the base system made from packages; the new system has to have an ID and a name of its own, and no longer the apt
	# setting of the image's build. The two times are 61 seconds apart by the stand-in clock.
	system_on_image
	echo 1000 >"$root/clock"
	# It has to have built the initramfs once, at its end: twice is time lost, and never is an old one.
	if output=$("${run[@]:0:7}" MOCK_SAID="$copied"$'\r\n'"$built"$'\r\n'"$built" "${run[@]:7}" 2>&1) ||
		[[ $output != *"Not as it should be: the initramfs built once (found: 2 such lines in $out/bios-install.log: $built $built). Its screen"* ]]; then
		return 1
	fi
	if output=$("${run[@]:0:7}" MOCK_SAID="$copied" "${run[@]:7}" 2>&1) ||
		[[ $output != *"Not as it should be: the initramfs built once (found: no such line in $out/bios-install.log). Its screen"* ]]; then
		return 1
	fi
	copied+=$'\r\n'$built
	# With the tree's files, the packages are the image's all the same: they are on the system already. None is built, nor
	# looked for in the folder given, and none goes to the installer, at the start or on the disc for a saved machine.
	mkdir "$root/few"
	for name in '' "$root/few"; do
		output=$("${run[@]:0:7}" TARE_TEST_FILES=tree TARE_PACKAGES="$name" MOCK_SAID="$copied" "${run[@]:7}")
		if grep -Fq "building Tare's packages" <<<"$output"; then return 1; fi
		grep -Fqx "# Its answers and scripts were the tree's, and its packages the image's." "$out/bios-checks.log"
		added
		cmp -s installers/debian-late.sh "$root/added/tare/debian-late.sh"
		[[ ! -e $root/added/install-test/packages ]]
	done
	"${run[@]:0:7}" TARE_TEST_SAVE=late MOCK_PAUSE=late "${run[@]:7}" >/dev/null
	output=$("${run[@]:0:7}" TARE_TEST_FROM=late TARE_TEST_FILES=tree "${run[@]:7}")
	if grep -Fq "building Tare's packages" <<<"$output"; then return 1; fi
	grep -Fqx "# Its answers and scripts were the tree's, and its packages the image's." "$out/bios-checks.log"
	cmp -s installers/debian-late.sh "$out/files.iso.files/debian-late.sh"
	[[ ! -e $out/files.iso.files/packages ]]
	: >"$root/log"
	output=$("${run[@]:0:7}" MOCK_CLOCK="$root/clock" MOCK_SAID="$copied" "${run[@]:7}")
	grep -Fqx 'install-test: bios: the image has the system on it, as one file' <<<"$output"
	grep -Fqx "xorriso -indev $iso -find /live/filesystem.squashfs" "$root/log"
	grep -Fqx 'install-test: 61 seconds from the end of partitioning to the restart' "$out/bios-checks.log"
	diff -u <(printf '== %s\n' 'the copy of the system' 'no package run for the base system' 'the initramfs built once' "the image's apt setting" \
		"the computer's own ID" "the computer's own name" "the computer's own certificate" \
		"Tare's sources brought up to date") <(grep '^== ' "$out/bios-checks.log" | tail -n 8)
	grep -Fqx 'guest [ ! -x /usr/sbin/make-ssl-cert ] || { [ -s /etc/ssl/private/ssl-cert-snakeoil.key ] && [ -s /etc/ssl/certs/ssl-cert-snakeoil.pem ]; }' "$root/log"
	grep -Fqx 'guest [ ! -e /etc/apt/apt.conf.d/00tare-install ]' "$root/log"
	grep -Fqx "guest grep -Eqx '[0-9a-f]{32}' /etc/machine-id && ! mountpoint -q /etc/machine-id" "$root/log"
	# shellcheck disable=SC2016 # the new system's own variables
	grep -Fqx 'guest [ "$(hostname)" = tare-test ]' "$root/log"
	# An ID that is not made yet, or not there, is none, and the name has to be the one the answers give.
	for name in uninitialized 0123456789abcdef; do
		if output=$("${run[@]:0:7}" MOCK_ID="$name" MOCK_SAID="$copied" "${run[@]:7}" 2>&1) ||
			[[ $output != *"Not as it should be: the computer's own ID (found: $name). Its screen"* ]]; then
			return 1
		fi
	done
	# Nor is one that systemd made for this start alone, which it mounts over the file while it cannot write there.
	if output=$("${run[@]:0:7}" MOCK_ID_MOUNT=0 MOCK_SAID="$copied" "${run[@]:7}" 2>&1) ||
		[[ $output != *"Not as it should be: the computer's own ID (found: 0123456789abcdef0123456789abcdef, for this start alone). Its screen"* ]]; then
		return 1
	fi
	if output=$("${run[@]:0:7}" MOCK_NAMED=localhost MOCK_SAID="$copied" "${run[@]:7}" 2>&1) ||
		[[ $output != *"Not as it should be: the computer's own name (found: localhost). Its screen"* ]]; then
		return 1
	fi
	pass "Debian installer image with the system on it, installed: the copy, one initramfs, the tree's files, an ID and a name of its own"
}

test_debian_trial_system_files() {
	local root="$test_dir/debian-trial-system-files" iso run out base built output name copied
	trial_stand_ins
	system_on_image
	copied+=$'\r\n'$built
	# The certificate, by the command itself on a folder: a system without ssl-cert needs none, and one with it has to
	# have both the key and the certificate. Either alone fails, and the one that is missing is said.
	mkdir -p "$root/ssl/private" "$root/ssl/certs"
	"${run[@]:0:7}" MOCK_SSL="$root/ssl" MOCK_SAID="$copied" "${run[@]:7}" >/dev/null
	printf '#!/bin/sh\n' >"$root/ssl/make-ssl-cert"
	chmod +x "$root/ssl/make-ssl-cert"
	for name in certs/ssl-cert-snakeoil.pem private/ssl-cert-snakeoil.key; do
		echo made >"$root/ssl/private/ssl-cert-snakeoil.key"
		echo made >"$root/ssl/certs/ssl-cert-snakeoil.pem"
		"${run[@]:0:7}" MOCK_SSL="$root/ssl" MOCK_SAID="$copied" "${run[@]:7}" >/dev/null
		rm "$root/ssl/$name"
		if output=$("${run[@]:0:7}" MOCK_SSL="$root/ssl" MOCK_SAID="$copied" "${run[@]:7}" 2>&1) ||
			[[ $output != *"Not as it should be: the computer's own certificate (found: "*"$root/ssl/$name"*"No such file or directory"*"). Its screen"* ]]; then
			return 1
		fi
	done
	# The sources, by the command itself on a folder: with neither source there is nothing to bring up to date, and
	# with both each has its name, and no key file is left. One without its name, or a key file, fails and is said.
	mkdir -p "$root/sources/sources.list.d" "$root/sources/keyrings"
	"${run[@]:0:7}" MOCK_SOURCES="$root/sources" MOCK_SAID="$copied" "${run[@]:7}" >/dev/null
	for name in sources.list.d/vscode.sources sources.list.d/claude-desktop.sources \
		keyrings/packages.microsoft.asc keyrings/downloads.claude.ai.asc; do
		rm -f "$root/sources/keyrings/"*
		printf '%s\n' 'X-Tare-Name: VS Code' 'Types: deb' >"$root/sources/sources.list.d/vscode.sources"
		printf '%s\n' 'X-Tare-Name: Claude' 'Types: deb' >"$root/sources/sources.list.d/claude-desktop.sources"
		"${run[@]:0:7}" MOCK_SOURCES="$root/sources" MOCK_SAID="$copied" "${run[@]:7}" >/dev/null
		echo 'Signed-By: a key file' >"$root/sources/$name"
		if output=$("${run[@]:0:7}" MOCK_SOURCES="$root/sources" MOCK_SAID="$copied" "${run[@]:7}" 2>&1) ||
			[[ $output != *"Not as it should be: Tare's sources brought up to date (found: "*"${name##*/}"*"). Its screen"* ]]; then
			return 1
		fi
	done
	pass "Debian installer image with the system on it, installed: the computer's own certificate and Tare's sources"
}

test_debian_trial_system_log() {
	local root="$test_dir/debian-trial-system-log" iso run out base built output name copied
	trial_stand_ins
	system_on_image
	copied+=$'\r\n'$built
	# A whole run whose log never had the end of the step network fails, and still asks for the copy.
	if output=$("${run[@]:0:7}" MOCK_UNSAID=network MOCK_SAID="$copied" "${run[@]:7}" 2>&1) ||
		[[ $output != *"Not as it should be: the time the install took (found: the end of debian-hooks.sh's step network was not seen in $out/bios-install.log). Its screen"* ]]; then
		return 1
	fi
	grep -Fqx '== the copy of the system' "$out/bios-checks.log"
	# It fails where the installer did not copy it, where it made the base system from packages all the same, and
	# where the apt setting is still there.
	if output=$("${run[@]:0:7}" MOCK_SAID="$built" "${run[@]:7}" 2>&1) ||
		[[ $output != *"Not as it should be: the copy of the system (found: no such line in $out/bios-install.log). Its screen"* ]]; then
		return 1
	fi
	if output=$("${run[@]:0:7}" MOCK_UNFINISHED=00tare-install \
		MOCK_SAID="$copied"$'\r\nDec 31 08:22:09 debootstrap: Unpacking bash' "${run[@]:7}" 2>&1) ||
		[[ $output != *"Not as it should be: no package run for the base system (found: Dec 31 08:22:09 debootstrap: Unpacking bash); the image's apt setting (found: 00tare-install). Its screen"* ]]; then
		return 1
	fi
	# A download from the network, by apt in the installer's log. One from the disc is none, whatever its name.
	if output=$("${run[@]:0:7}" TARE_TEST_NIC=1 MOCK_SAID="$copied"$'\r\nDec 31 08:23:09 in-target: Get:1 http://deb.debian.org/debian testing InRelease' "${run[@]:7}" 2>&1) ||
		[[ $output != *"Not as it should be: nothing from the network, in the installer's log (found: Dec 31 08:23:09 in-target: Get:1 http://deb.debian.org/debian testing InRelease). Its screen"* ]]; then
		return 1
	fi
	"${run[@]:0:7}" TARE_TEST_NIC=1 MOCK_SAID="$copied"$'\r\nDec 31 08:23:09 in-target: Get:1 cdrom://[Tare] testing/main amd64 libnghttp2-14' "${run[@]:7}" >/dev/null
	# The installer's own last refresh of apt's lists is under its tag finish-install, and is no fault. It is the tag
	# that counts: a line under another one that has the word further on is a download as any other.
	"${run[@]:0:7}" TARE_TEST_NIC=1 MOCK_SAID="$copied"$'\r\nDec 31 13:01:33 finish-install: Get:1 http://deb.debian.org/debian forky InRelease [151 kB]\r\nDec 31 13:01:33 finish-install: Hit:2 https://cli.github.com/packages stable InRelease\r\nDec 31 13:01:33 finish-install: Get:3 http://security.debian.org/debian-security forky-security InRelease [48.0 kB]' "${run[@]:7}" >/dev/null
	name='Dec 31 13:01:30 tare: Get:1 http://deb.debian.org/debian forky InRelease, said before Dec 31 13:01:33 finish-install: Get:1'
	if output=$("${run[@]:0:7}" TARE_TEST_NIC=1 MOCK_SAID="$copied"$'\r\n'"$name" "${run[@]:7}" 2>&1) ||
		[[ $output != *"Not as it should be: nothing from the network, in the installer's log (found: $name). Its screen"* ]]; then
		return 1
	fi
	# The same in the setup's log, where its own runs of apt are: a download with http or https, and none but the disc's.
	for name in http https; do
		printf '%s\n' 'Get:1 cdrom://[Tare] testing/main amd64 git' "Get:2 $name://packages.mozilla.org/apt mozilla/main amd64 firefox" >"$root/setup.log"
		if output=$("${run[@]:0:7}" TARE_TEST_NIC=1 MOCK_SETUP="$root/setup.log" MOCK_SAID="$copied" "${run[@]:7}" 2>&1) ||
			[[ $output != *"Not as it should be: nothing from the network, in the setup's log (found: Get:2 $name://packages.mozilla.org/apt mozilla/main amd64 firefox"*"). Its screen"* ]]; then
			return 1
		fi
	done
	printf '%s\n' 'Get:1 cdrom://[Tare] testing/main amd64 git' 'Get:2 cdrom://[Tare] testing/main amd64 libnghttp2-14' >"$root/setup.log"
	"${run[@]:0:7}" TARE_TEST_NIC=1 MOCK_SETUP="$root/setup.log" MOCK_SAID="$copied" "${run[@]:7}" >/dev/null
	grep -A 2 "^== nothing from the network, in the setup's log\$" "$out/bios-checks.log" | grep_all -Fx '(ended 0)'
	# A machine saved after the copy has neither the copy nor the end of partitioning in its log: nothing is said of
	# them, and the rest is checked.
	"${run[@]:0:7}" TARE_TEST_SAVE=late MOCK_PAUSE=late "${run[@]:7}" >/dev/null
	"${run[@]:0:7}" TARE_TEST_FROM=late "${run[@]:7}" >/dev/null
	if grep -q 'the copy of the system\|the base system\|the initramfs built once\|seconds from the end of partitioning' "$out/bios-checks.log"; then return 1; fi
	grep -Fqx "== the image's apt setting" "$out/bios-checks.log"
	pass 'Debian installer image with the system on it, installed: no packages for the base system, nothing from the network'
}

test_debian_trial_saved() {
	local root="$test_dir/debian-trial-saved" iso run out base built output name asks
	trial_stand_ins
	# In Portuguese: the installer is answered so, and the new system has to have the locale and the language's packages.
	: >"$root/log"
	"${run[@]:0:7}" TARE_TEST_LANGUAGE=pt "${run[@]:7}" >/dev/null
	added
	grep -Fqx 'd-i debian-installer/language string pt' "$root/added/preseed.cfg"
	grep -Fqx 'd-i debian-installer/locale string pt_PT.UTF-8' "$root/added/preseed.cfg"
	[[ $(grep -c 'debian-installer/l' "$root/added/preseed.cfg") == 2 ]]
	diff -u <(printf '== %s\n' 'the language' "the language's packages") <(grep '^== ' "$out/bios-checks.log" | tail -n 2)
	if output=$("${run[@]:0:7}" TARE_TEST_LANGUAGE=pt MOCK_LANG=LANG=en_US.UTF-8 "${run[@]:7}" 2>&1) ||
		[[ $output != *'Not as it should be: the language (found: LANG=en_US.UTF-8). Its screen'* ]]; then
		return 1
	fi
	# The language's own locale has the country's formats, which are then not asked about.
	if grep -Fq "the country's formats" "$out/bios-checks.log"; then return 1; fi
	# Each of the language's packages has to be there. Mozilla's is there under one name or the other.
	"${run[@]:0:7}" TARE_TEST_LANGUAGE=pt MOCK_LACKS=firefox-l10n-pt-pt "${run[@]:7}" >/dev/null
	if output=$("${run[@]:0:7}" TARE_TEST_LANGUAGE=pt MOCK_LACKS=libreoffice-l10n-pt "${run[@]:7}" 2>&1) ||
		[[ $output != *"Not as it should be: the language's packages (found: task-portuguese install ok installed dpkg-query: no packages found matching libreoffice-l10n-pt firefox-l10n-pt-pt install ok installed firefox-l10n-pt install ok installed). Its screen"* ]]; then
		return 1
	fi
	# A list that the new system cannot give is said and not written, and the install is not at fault.
	output=$("${run[@]:0:7}" MOCK_NO_CAPS=1 "${run[@]:7}")
	grep -Fqx "install-test: bios: the new system did not give its list for $out/bios-caps.txt: the command ended with 127" <<<"$output"
	[[ ! -e $out/bios-caps.txt && -s $out/bios-packages.txt ]]
	# So is a list of packages that is empty, or that breaks off with an error: sorted, either would pass for a whole one.
	for name in none:1 part:2; do
		output=$("${run[@]:0:7}" MOCK_LISTED="${name%:*}" "${run[@]:7}")
		for asks in packages manual etc; do
			grep -Fqx "install-test: bios: the new system did not give its list for $out/bios-$asks.txt: the command ended with ${name#*:}" <<<"$output"
			[[ ! -e $out/bios-$asks.txt ]]
		done
		# What dpkg finds changed may be nothing, which is a list as any other. One that breaks off is none.
		[[ $name == none:1 && -e $out/bios-verify.txt && ! -s $out/bios-verify.txt ]] ||
			[[ $name == part:2 && ! -e $out/bios-verify.txt ]]
	done

	# Saved before a step: the installer is told which, the machine is saved once the installer waits there,
	# and the test ends without starting the new system.
	: >"$root/log"
	output=$("${run[@]:0:7}" TARE_TEST_SAVE=late MOCK_PAUSE=late "${run[@]:7}")
	[[ $(tail -n 1 <<<"$output") == "install-test: bios: the machine as it was before late is saved in $out: TARE_TEST_FROM=late goes on from there" ]]
	added
	[[ $(<"$root/added/install-test/pause") == late && $(grep -c '^qemu ' "$root/log") == 1 ]]
	diff -u <(printf 'monitor %s\n' stop 'savevm late' quit) <(grep '^monitor [^s]\|^monitor s[^c]' "$root/log")
	# And started from there: the saved machine, the disc of files with no further step to wait before, and on
	# to the end and the new system. With the tree's files the disc has the tree's scripts.
	: >"$root/log"
	output=$("${run[@]:0:7}" TARE_TEST_FROM=late TARE_TEST_FILES=tree "${run[@]:7}")
	diff -u <(printf 'install-test: bios: %s\n' "building Tare's packages from this tree..." \
		'starting the machine saved before late, with X...' 'going on with late' \
		'debian-hooks.sh late, after 0:00' 'installed, after 0:00') <(sed -e 's/with \(kvm\|tcg\)\./with X./' -e 's/[0-9]*:[0-5][0-9]/0:00/' <<<"$output" | head -n 5)
	# Those times have the build of the packages in them, which draws the wallpapers and can take more than a minute
	# beside other tests.
	# That time has it too.
	[[ $(tail -n 1 <<<"$output") == "install-test: $iso installs Tare with bios in "[0-9]*":"??"; the disk is $out/disk.qcow2" ]]
	grep -q "^qemu .* -kernel $out/vmlinuz -initrd $out/initrd.gz -append vga=791 --- quiet -serial file:$out/bios-install.log -loadvm late\$" "$root/log"
	grep -Fqx "monitor change files $out/files.iso raw" "$root/log"
	grep -Fqx 'monitor eject files' "$root/log"
	[[ -z $(<"$out/files.iso.files/install-test") ]]
	if grep -q '^qemu-img create' "$root/log"; then return 1; fi
	cmp -s installers/debian-hooks.sh "$out/files.iso.files/debian-hooks.sh"
	cmp -s installers/debian-late.sh "$out/files.iso.files/debian-late.sh"
	cmp -s installers/install.sh "$out/files.iso.files/install.sh"
	# The tree's packages are on the disc too: given none, the test built them itself, as the image's build does.
	diff -u <(printf '%s.deb\n' "${tare_package_names[@]}" | LC_ALL=C sort) <(LC_ALL=C ls "$out/files.iso.files/packages")
	[[ $(dpkg-deb -f "$out/files.iso.files/packages/tare-release.deb" Package Version | xargs) == 'Package: tare-release Version: 0~dev' ]]
	# An installer that cannot put them in the place of the image's ends the test.
	if output=$("${run[@]:0:7}" MOCK_NO_PLACE=1 "${run[@]:7}" 2>&1) ||
		[[ $output != *"install-test: bios: the installer could not put the tree's packages in the place of the image's, after 0:"??": $iso has no /tare/packages, or nothing could be mounted over it. Its log is $out/bios-install.log. The screen then is $out/bios-install.ppm."* ]]; then
		return 1
	fi
	# Not from a step that was not saved, nor with another firmware than the one saved with.
	if output=$("${run[@]:0:7}" TARE_TEST_FROM=network "${run[@]:7}" 2>&1) ||
		[[ $output != *"$out/disk.qcow2 has no machine saved before network: run with TARE_TEST_SAVE=network first."* ]]; then
		return 1
	fi
	if output=$("${run[@]:0:7}" TARE_TEST_FROM=late "${run[@]:7}" uefi 2>&1) ||
		[[ $output != *"$out has no machine saved from $iso with uefi"* ]]; then
		return 1
	fi
	# Nor in another language than the one saved with, which the installer has read: it is refused in one line, before
	# anything starts. A saved machine of before the language was written down goes on.
	"${run[@]:0:7}" TARE_TEST_SAVE=late MOCK_PAUSE=late "${run[@]:7}" >/dev/null
	: >"$root/log"
	if output=$("${run[@]:0:7}" TARE_TEST_FROM=late TARE_TEST_LANGUAGE=pt "${run[@]:7}" 2>&1) ||
		[[ $output != "install-test: $out has a machine saved with the language en, and not pt: give TARE_TEST_LANGUAGE as in the run that saved it." ]]; then
		return 1
	fi
	if grep -q '^qemu ' "$root/log"; then return 1; fi
	sed -i 2d "$out/install-test.state"
	"${run[@]:0:7}" TARE_TEST_FROM=late "${run[@]:7}" >/dev/null
	"${run[@]:0:7}" TARE_TEST_LANGUAGE=pt TARE_TEST_SAVE=late MOCK_PAUSE=late "${run[@]:7}" >/dev/null
	"${run[@]:0:7}" TARE_TEST_LANGUAGE=pt TARE_TEST_FROM=late "${run[@]:7}" >/dev/null
	if output=$("${run[@]:0:7}" TARE_TEST_FROM=late "${run[@]:7}" 2>&1) ||
		[[ $output != *'saved with the language pt, and not en: '* ]]; then
		return 1
	fi
	pass "Debian installer image, installed: in Portuguese, the lists of two installs, and from a saved machine"
}

test_debian_trial_refusals() {
	local root="$test_dir/debian-trial-refusals" iso run out base built output
	trial_stand_ins
	# It fails on a step of debian-hooks.sh that fails, on an installer with nothing new for too long, and on a
	# machine that ends before the install does; the screen as it was is kept.
	if output=$("${run[@]:0:7}" MOCK_FAIL=network "${run[@]:7}" 2>&1) ||
		[[ $output != *"install-test: bios: debian-hooks.sh network failed with 1 after 0:"??": see $out/bios-install.log. The screen then is $out/bios-install.ppm."* ]]; then
		return 1
	fi
	[[ -s $out/bios-install.ppm && ! -e $out/bios-first-boot.ppm && ! -e $out/bios-setup.log ]]
	if output=$("${run[@]:0:7}" MOCK_STUCK=packages "${run[@]:7}" 2>&1) ||
		[[ $output != *"install-test: bios: nothing new in the installer's log or on its screen for 3 seconds, after 0:"??": it asks what the answers do not have, or it has stopped."* ]]; then
		return 1
	fi
	if output=$("${run[@]:0:7}" MOCK_CRASH=packages "${run[@]:7}" 2>&1) ||
		[[ $output != *'install-test: bios: the machine ended after 0:'??' before the install did: '* ]]; then
		return 1
	fi
	# And on a new system that does not come up to its login screen, that is not the one asked for, or that has
	# units that failed.
	if output=$("${run[@]:0:7}" MOCK_ACTIVE=3 "${run[@]:7}" 2>&1) ||
		[[ $output != *'install-test: bios: the new system did not reach its login screen in 3 seconds. Its jobs and failed units: gdm.service start running'* ]]; then
		return 1
	fi
	[[ -s $out/bios-first-boot.ppm ]]
	if output=$("${run[@]:0:7}" MOCK_NO_AGENT=1 "${run[@]:7}" 2>&1) ||
		[[ $output != *"install-test: bios: the new system's guest agent did not answer in 3 seconds"* ]]; then
		return 1
	fi
	if output=$("${run[@]:0:7}" MOCK_HOST=debian "${run[@]:7}" 2>&1) ||
		[[ $output != *'install-test: bios: the new system is not the one the answers ask for: no user tare on tare-test (debian).'* ]]; then
		return 1
	fi
	if output=$("${run[@]:0:7}" MOCK_FAILED=$'cups.service\nfwupd.service' "${run[@]:7}" 2>&1) ||
		[[ $output != *'install-test: bios: Tare starts to its login screen, with units that failed: cups.service fwupd.service.'* ]]; then
		return 1
	fi
	# And on what it is given: a firmware or a step it does not know, Secure Boot with no firmware of OVMF's that
	# has it, no image, or an image that is not Tare's.
	echo image >"$root/image.iso"
	if installers/install-test.sh "$root/image.iso" "$root/out" nonsense 2>"$root/err"; then return 1; fi
	grep -Fq 'No firmware named nonsense: uefi, secureboot or bios.' "$root/err"
	if TARE_OVMF_CODE="$root/none.fd" PATH="$root/bin:$PATH" installers/install-test.sh "$root/image.iso" "$root/out" secureboot 2>"$root/err"; then return 1; fi
	grep -Fq "OVMF's Secure Boot firmware is required" "$root/err"
	if output=$("${run[@]:0:7}" TARE_TEST_LANGUAGE=fr "${run[@]:7}" 2>&1) ||
		[[ $output != 'install-test: TARE_TEST_LANGUAGE is pt, or empty for English.' ]]; then
		return 1
	fi
	if output=$("${run[@]:0:7}" TARE_TEST_SAVE=early "${run[@]:7}" 2>&1) ||
		[[ $output != *'No step named early to save the machine before: connect, network, packages, late.'* ]]; then
		return 1
	fi
	if output=$("${run[@]:0:7}" bash installers/install-test.sh "$root/none.iso" "$out" 2>&1) ||
		[[ $output != *"$root/none.iso is missing or empty."* ]]; then
		return 1
	fi
	(cd "$root/initrd" && printf '%s\n' lib lib/debian-installer-startup.d | cpio --quiet -o -H newc | gzip >"$iso/install.amd/gtk/initrd.gz")
	if output=$("${run[@]}" 2>&1) || [[ $output != *"$iso is not Tare's image: its installer has no answers and no debian-hooks.sh."* ]]; then
		return 1
	fi
	pass 'Debian installer image, installed: what stops the test, in the installer, in the new system and in what it is given'
}
