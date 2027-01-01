# System Image Install Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** An installer image that copies a ready-made system to the disk in place of installing 1,474 packages one by one, so that the part of an install after partitioning takes about a minute instead of four.

**Architecture:** The image build installs the system once, into a folder, runs the desktop setup in it and packs it as `/live/filesystem.squashfs`. Debian's own installer component `live-installer` then copies that file to the new disk in place of the base system, kernel and desktop package runs. Everything else of the installer stays: the answers, `debian-hooks.sh`, partitioning, users, GRUB, the late hook and the one initramfs build at the end. The new image is behind a switch, off by default, so today's image and releases are untouched until the switch is flipped.

**Tech Stack:** Bash and BusyBox sh, `mmdebstrap` (rootless, `--mode=unshare`), `tar2sqfs` from squashfs-tools-ng (zstd), Debian's `live-installer` udeb, xorriso, QEMU for `install-test.sh`.

**Spec:** None separate. The design was settled in the session of 2026-12-31 and is recorded in "Design" and "Facts checked" below; an executor reads those two sections as the spec.

## Design

1. **One switch.** `TARE_SYSTEM_IMAGE=1` (make: `SYSTEM_IMAGE=1`) makes `build-debian-iso.sh` add the system image. Without it the build is byte-for-byte today's.
2. **The system image is built the way the installer installs.** A new script, `installers/build-system-image.sh`, makes the root folder with `mmdebstrap` from the image's own package pool, in the installer's own order of apt runs, then runs `debian-late.sh` (and so `install.sh`) in it exactly as an install without a network does. Nothing of the setup is rewritten.
3. **What depends on the computer is left out of the image** and still comes from the pool during the install: `grub-efi-amd64` or `grub-pc`, the microcode, firmware, a virtual machine's tools, and the tools of LVM, encryption, RAID, Btrfs and XFS. Language packages too: the image is English. The installer does not add a language's packages by itself here: Debian's `pkgsel`, which runs `tasksel` in an install the old way, declares itself not installable once `live-installer` is used, and `live-installer` drops `/etc/default/locale` from the copy. So the hooks put that link back once the system is copied and run Debian's `tasksel --new-install` themselves in the late step, the way `pkgsel` calls it (found by the Portuguese install of the final image).
4. **The image is "not finished" until the late hook has run.** It carries one file, `/etc/apt/apt.conf.d/00tare-install`, which hides `/etc/apt/sources.list.d` from apt so that no apt run during the install reaches for the network. That file is also the mark by which the scripts know the system came from the image. `debian-late.sh` removes it.
5. **The late hook runs the same script again.** `debian-late.sh` and `install.sh` already put back only what is missing. On a system from the image the second run is given two shortcuts: no `apt-get update`, and Tare's ten packages are checked instead of installed. What is left for it is what depends on the answers: the country's formats, the language's packs, the first account.
6. **The image is read ahead.** As soon as the disc is mounted, `debian-hooks.sh` starts reading the system image into the kernel's file cache, in the background, while the person is still answering questions. Only when the computer has the memory for it.
7. **Out of scope:** making this the default, and where a larger image is hosted. A GitHub release takes 2 GiB a file and this image will be about 3 GiB or more. Flipping the default waits for a hosting plan (Cloudflare R2 was discussed). Calamares and a bootable live session are not part of this.

## Facts checked (2026-12-31)

- Baseline on the owner's computer (Patriot P300 NVMe, SanDisk USB 3.2 Gen 1 stick, 15 GB RAM), from `/var/log/apt/history.log`: root filesystem made 08:21:28, installer's logs saved 08:25:33, **245 s**. The desktop package runs alone are 114 s.
- The installed system is about 6 GiB of packages.
- Tare's image has the **stable** release's installer (trixie, kernel 6.12). `live-installer` is version 58 in trixie and 60 in forky. Version 58 uses `chdir`, which trixie's BusyBox still has (Debian bug 1140062 is about BusyBox 1.38 in forky; version 60 fixes it). The build must take the udeb from the same release as the installer.
- Debian's trixie netinst already has `squashfs-modules`, `loop-modules`, `attr-udeb` and `base-installer` as udebs. It does **not** have `live-installer`.
- `live-installer/enable` defaults to `true`, and the udeb provides `installed-base` and `kernel-installer` at menu position 6490, before `base-installer`. Once it is loaded, the installer uses it.
- It looks for `/cdrom/live/filesystem.squashfs`, mounts it and copies it with `tar c . | (chdir /target && tar xv)`, then restores extended attributes with `getfattr`/`setfattr`. It keeps `/etc/fstab` and `/etc/crypttab`, drops `/etc/default/locale`, removes `/etc/hostname`, `/etc/hosts` and `/etc/network/interfaces`, then runs the installer's usual apt setup and queued package installs.
- Its `finish-install.d/14remove-live-packages` purges `live-boot`, `live-config` and the like and then rebuilds the initramfs. With none of those in the image it only runs `apt-get autoremove`.
- What the installer installs before the desktop, in order (from the baseline's apt history): `locales`, `busybox`, `zstd`, `initramfs-tools`, `linux-image-amd64` (with recommends), `pciutils`, `dosfstools`, `keyboard-configuration`, `console-setup`, `laptop-detect`, `installation-report` (without recommends), `tasksel`. Then one run with `task-desktop task-gnome-desktop task-english` and the standard-priority packages, then one run with the list from `debian-late.sh packages`.
- Rootless user namespaces work on the owner's computer; `newuidmap` (package `uidmap`), `mmdebstrap` and `squashfs-tools-ng` are not installed yet. Debian testing has `mmdebstrap` 1.7.0 and `squashfs-tools-ng` 1.3.2.
- Not checked, and so measured in Task 5: how long `live-installer`'s copy takes, how large the system image is, and whether `anna-install` works from `partman/early_command`.

## Global Constraints

- **Never commit, push or tag.** The owner commits. Each task ends with a suggested message. A task's work stays uncommitted in its worktree, and is handed on as a diff.
- Nothing is installed or run as root on the owner's desktop. The image build is rootless (`mmdebstrap --mode=unshare`); installs are tried in QEMU with `make install-test`.
- With `TARE_SYSTEM_IMAGE` unset, `build-debian-iso.sh` writes the same image as before this plan, and every existing test passes unchanged.
- `debian-hooks.sh` runs in BusyBox sh: no Bash syntax, no `set -u`. `debian-late.sh` is POSIX sh. `install.sh`, the build scripts and the tests are Bash.
- `make check` (shellcheck, shfmt, actionlint) and `make test` pass at the end of every task.
- New shell files go into `SHELL_FILES` by the Makefile's `installers/*.sh` wildcard; new tests go into `all_tests` in `test`.
- `tests/iso.sh:test_tare_names` forbids some whole words anywhere under `installers/` (see the test for the list). Read it before naming things.
- Comments in the repository's style: plain sentences that say why, above the code they are about.
- The path `/live/filesystem.squashfs` on the disc is `live-installer`'s own and cannot be renamed.
- An install from Debian's own image with the answers fetched from the network (the README's "install from the network") keeps working: every change to the hooks and the late script is conditional on the system image being there.

## Review Focus

1. **A language other than English.** The image is English; someone who picks Portuguese expects a Portuguese desktop with Firefox and LibreOffice in Portuguese, from the disc, with no network. Test: Task 5, the `TEST_LANGUAGE=pt` run.
2. **Two computers with one identity, or the build machine's details in the image.** A copied image must not carry a machine ID, the build machine's `/etc/resolv.conf` or its host name. Test: Task 1 (the image) and Task 5 (the installed system's machine ID).
3. **A computer whose needs are only in the pool.** BIOS needs `grub-pc`; an encrypted disk needs `cryptsetup-initramfs`; a virtual machine its tools. Once the pool is trimmed, each must still be there. Test: Task 6.
4. **A network cable plugged in.** The install must still take everything from the disc, upgrade nothing and wait on no mirror. Test: Task 5, the `TARE_TEST_NIC=1` run.
5. **A computer with little memory.** Reading the image ahead must not start where it would not fit; the install must go on without it. Test: Task 3.

## Execution order

The owner asked for as much of this as possible to run at once. Tasks 1 to 4, the code of Task 5 and the workflow of Task 7 touch different files, or different functions of `tests/iso.sh` and different lines of the `Makefile`, and meet only through the interfaces written in each task. Each runs in a git worktree of its own, from the same commit, and its changes are brought together afterwards.

| Wave | At the same time | Waits for |
|---|---|---|
| A | Task 1 · Task 2 · Task 3 · Task 4 · Task 5 Steps 1 to 4 · Task 7 Step 1 · the classic image of Task 5 Step 5, built from `main` as it is | nothing |
| B | Task 6, in Task 2's worktree · each task's review as it reports · bringing the worktrees together | Task 2 for Task 6 |
| C | The image with the system (Task 5 Step 5) · then the installs of Steps 6 and 8, three virtual machines at a time | wave B, and the owner's `sudo apt-get install mmdebstrap squashfs-tools-ng uidmap` |
| D | Task 6 Step 5 · Task 7 Step 2 · the review of the whole change | the gate of Task 5 Step 9 |
| E | Task 7 Step 3, the owner's own install | wave D |

One build of the image at a time: two would share `dist/cache` and each clears out what the other downloaded.

---

### Task 1: `build-system-image.sh`, the system as one file

**Files:**
- Create: `installers/build-system-image.sh`
- Modify: `tests/iso.sh` (new `test_system_image`), `test` (`all_tests`), `Makefile` (`SETUP_PACKAGES`)

**Interfaces:**
- Consumes: a disc folder as `build-debian-iso.sh` assembles it in `$work/disc`: `pool/`, `dists/CODENAME/` (label `tare-disc`), `tare/packages/NAME.deb`, `tare/downloads/`, `tare/apt/lists/`, `tare/apt/archives/`. `debian-late.sh` and `install.sh` beside the script.
- Produces:
  - `installers/build-system-image.sh DISC CODENAME OUTPUT` writes `OUTPUT` (the squashfs) and `OUTPUT.packages` (one `name version` a line, sorted, every package installed in the image). Exit 0 only with both written. Messages to stderr as `build-system-image: TEXT`.
  - It reads no environment of its own. What the setup installs (the tools, Firefox, LibreOffice, Tare's packages and what they depend on) comes with the late hook, as in an install.
  - The image holds `/etc/apt/apt.conf.d/00tare-install` with the one line `Dir::Etc::SourceParts "/nonexistent";`.

What the script does, in this order:

1. Checks for `mmdebstrap`, `tar2sqfs` and `newuidmap`, and that `DISC/pool` and `DISC/dists/CODENAME/Release` exist.
2. Runs `mmdebstrap --mode=unshare --variant=important --format=tar` with the one source `deb [trusted=yes] copy://DISC CODENAME main`, output `-`, piped to `tar2sqfs --quiet --no-skip --force --exportable -c zstd -X level=19 -b 1048576 OUTPUT`.
3. In a customize hook, with the disc bound at `/media/cdrom` in the root folder and `/etc/apt/sources.list` set to `deb [trusted=yes] file:///media/cdrom CODENAME main`, runs apt in the root folder in the installer's order (see "Facts checked"):
   1. the base extras, in two runs as the installer's options differ: `locales busybox zstd initramfs-tools linux-image-amd64 pciutils dosfstools keyboard-configuration console-setup laptop-detect tasksel` with recommends, then `installation-report` with `--no-install-recommends`;
   2. `chroot ROOT sh /tmp/debian-late.sh packages`, as the installer's hook runs it: it writes the pin `/etc/apt/preferences.d/tare-installer.pref` and prints GNOME's packages without the apps left out. No list stops the build: `build-system-image: GNOME's packages without the apps Tare leaves out could not be worked out.` An image is never built with all of GNOME;
   3. `task-desktop task-gnome-desktop task-english '?priority(standard)'`, with recommends, under that pin;
   4. the list of point 2;
   5. the boot packages below.
4. Boot packages in the image: `grub-common grub2-common os-prober eject`, and nothing of GRUB that belongs to one kind of firmware: the installer's GRUB step purges the other kind's packages before it installs the computer's, and fails with a BIOS where `grub-efi-amd64-signed` and `shim-signed` are already there (found by the first real install; the first version of this plan had them in the image). Never `grub-efi-amd64-bin`, `grub-efi-amd64-signed`, `grub-efi-amd64-unsigned`, `grub-pc-bin`, `shim-signed`, `efibootmgr`, `mokutil`, `grub-efi-amd64`, `grub-pc`, a microcode package, `lvm2`, `cryptsetup`, `cryptsetup-initramfs`, `mdadm`, `btrfs-progs`, `xfsprogs`, `qemu-guest-agent`, `spice-vdagent`, `open-vm-tools` or `open-vm-tools-desktop`.
5. Prepares the late hook as `debian-hooks.sh late` does for an install from the disc: the two scripts to `/tmp/debian-late.sh` and `/tmp/tare-install.sh`, `tare/packages` to `/tmp/tare-packages`, `tare/downloads` to `/tmp/tare-downloads`, `tare/apt/lists/*` to `/var/lib/apt/lists/`, `tare/apt/archives/*.deb` to `/var/cache/apt/archives/`, and the pin `Package: * / Pin: release l=tare-disc / Pin-Priority: 990` as `/etc/apt/preferences.d/tare-disc.pref`.
6. Runs `chroot ROOT env DEBIAN_FRONTEND=noninteractive sh /tmp/debian-late.sh` under `unshare --net`, so the setup behaves as in an install without a network. A non-zero exit stops the build with the last lines of `/var/log/tare/system.log`.
7. Writes `OUTPUT.packages` from the root folder's `dpkg-query -W -f '${Package} ${Version}\n'`.
8. Cleans the root folder: unmount `/media/cdrom`; `apt-get clean`; remove `/etc/apt/sources.list`, `/var/lib/apt/lists/*` except the `packages.mozilla.org_*` and `cli.github.com_*` lists, `/etc/resolv.conf`, `/etc/hostname`, `/var/lib/dbus/machine-id`, `/var/lib/systemd/random-seed`, everything in `/tmp` and `/var/tmp`; truncate `/etc/machine-id` to empty; write `00tare-install`.

- [ ] **Step 1: Write the failing test `test_system_image` in `tests/iso.sh`**, in the style of `test_debian_iso`: a `mock` in `$root/bin` linked as `mmdebstrap`, `tar2sqfs` and `newuidmap`, which logs its arguments to `$MOCK_LOG`. The `mmdebstrap` stand-in makes a folder, runs each `--customize-hook` with that folder as its argument (with `chroot`, `mount`, `umount`, `unshare` and `apt-get` as logging stand-ins on `PATH`, `chroot` also writing a fixed `dpkg-query` answer), and writes a tar of the folder to its output. `tar2sqfs` copies its input to the output file. Assertions:

```bash
# the order of apt's runs is the installer's
grep -n 'apt-get .*install' "$MOCK_LOG" | sed 's/^[0-9]*://' >"$root/runs"
sed -n 1p "$root/runs" | grep -q 'locales busybox zstd initramfs-tools linux-image-amd64'
sed -n 2p "$root/runs" | grep -q -- '--no-install-recommends.* installation-report'
sed -n 3p "$root/runs" | grep -q "task-desktop task-gnome-desktop task-english"
sed -n 4p "$root/runs" | grep -q 'gnome-shell fonts-noto-color-emoji'   # the list the stand-in chroot gave for "packages" (MOCK_LIST)
sed -n 5p "$root/runs" | grep -q 'grub-common grub2-common os-prober eject$'
grep -n 'chroot .* sh /tmp/debian-late.sh packages' "$MOCK_LOG"         # asked before the task run
# nothing that depends on the computer is asked for
! grep -Ewq 'grub-efi-amd64|grub-pc|lvm2|cryptsetup|cryptsetup-initramfs|mdadm|btrfs-progs|xfsprogs|qemu-guest-agent|spice-vdagent|open-vm-tools|intel-microcode|amd64-microcode' "$root/runs"
# the late hook ran in the folder, without a network
grep -q 'unshare --net .*chroot .* sh /tmp/debian-late.sh' "$MOCK_LOG"
# the image as it is packed
tar -xf "$root/out.squashfs" -C "$root/image"
[[ ! -s $root/image/etc/machine-id && -e $root/image/etc/machine-id ]]
[[ ! -e $root/image/etc/resolv.conf && ! -e $root/image/etc/hostname && ! -e $root/image/etc/apt/sources.list ]]
[[ $(<"$root/image/etc/apt/apt.conf.d/00tare-install") == 'Dir::Etc::SourceParts "/nonexistent";' ]]
[[ -z $(ls -A "$root/image/tmp") ]]
grep -q 'tar2sqfs .*-c zstd -X level=19' "$MOCK_LOG"
[[ -s $root/out.squashfs.packages ]]
# failures: no list from "packages" (MOCK_LIST empty), a late hook that fails, a missing pool: each exits 1, names it, writes no OUTPUT
```

The stand-in gives the image a non-empty `/etc/machine-id`, `/etc/resolv.conf` and `/etc/hostname` before the customize hooks run, so the assertions above fail unless the script cleans them.

- [ ] **Step 2: Add `test_system_image` to `all_tests` in `test`; run `bash test test_system_image`.** Expected: FAILED, `installers/build-system-image.sh` not found.
- [ ] **Step 3: Write `installers/build-system-image.sh`** to the interface and the eight points above. The customize hooks are small scripts the build writes to its work folder and names to `mmdebstrap`; `mmdebstrap` runs each with the root folder as `$1`.
- [ ] **Step 4: Run `bash test test_system_image`.** Expected: its `pass` lines, no FAILED.
- [ ] **Step 5: Add `mmdebstrap squashfs-tools-ng uidmap` to `SETUP_PACKAGES` in the `Makefile`,** and name them in the comment above it. Run `make check`. Expected: three OK lines.

Suggested commit: `feat(installer): build the system as one image file (build-system-image.sh)`

---

### Task 2: the image build, behind `TARE_SYSTEM_IMAGE=1`

**Files:**
- Modify: `installers/build-debian-iso.sh`, `Makefile` (`iso` target), `tests/iso.sh` (`test_debian_iso`)

**Interfaces:**
- Consumes: `build-system-image.sh DISC CODENAME OUTPUT` (Task 1).
- Produces: with `TARE_SYSTEM_IMAGE=1`, an image that has `/live/filesystem.squashfs`, `/tare/system.packages` (the `.packages` file) and the `live-installer` udeb in its pool and in `dists/CODENAME/main/debian-installer/binary-amd64/Packages{,.gz}`. `make iso SYSTEM_IMAGE=1` passes the switch.

Decisions:

- **The udeb** comes from Debian's mirror for the release the netinst is of (`$stable`, already read from `md5sum.txt`), component `main/debian-installer`, with a second apt as `debian_package` has one (settings and lists of its own in `$work/installer-apt`, `Signed-By` Debian's archive keyring). `apt-get download live-installer` checks it against the signed list. Its stanza for the index is `apt-cache show live-installer` from that same apt, with `Filename:` rewritten to where the file goes on the disc, `pool/main/l/live-installer/`. The stanza is appended to the udeb index before `apt-ftparchive release` runs, and the `.gz` is made anew.
- The build stops if the netinst's own list of files (`md5sum.txt`) has no `squashfs-modules-*-di`, `loop-modules-*-di` or `attr-udeb`: `live-installer` needs all three.
- **Order:** the pool is indexed first (the system image is built from it), then `build-system-image.sh "$disc" "$codename" "$disc/live/filesystem.squashfs"`, then `mv "$disc/live/filesystem.squashfs.packages" "$disc/tare/system.packages"`, then `Release` and `md5sum.txt` as now, with `-map "$disc/live" /live` added to xorriso's arguments.
- **The 2 GiB check.** With the switch on, an image over `release_file_limit` is not a failure: the build says one line, `build-debian-iso: IMAGE is N MiB, over the 2048 MiB a GitHub release takes: it needs another place to be published.`, at the end with `say_missing`. With the switch off the check fails the build as today.
- The sizes report gets one more line, `The system, as one file`, and the last line's remainder subtracts it.

- [ ] **Step 1: Extend `test_debian_iso`** with a second build of the stand-in netinst, `TARE_SYSTEM_IMAGE=1`, with `build-system-image.sh` replaced by a stand-in that logs its arguments and writes a 1 KiB output and a two-line `.packages`. Assertions:

```bash
grep -q "build-system-image $root/.*/disc forky .*/disc/live/filesystem.squashfs" "$MOCK_LOG"
grep -q -- '-map .*/disc/live /live' "$MOCK_LOG"                         # xorriso's arguments
grep -q '^Package: live-installer$' "$out/dists/forky/main/debian-installer/binary-amd64/Packages"
grep -q '^Filename: pool/main/l/live-installer/live-installer_58_amd64.udeb$' "$out/dists/forky/main/debian-installer/binary-amd64/Packages"
grep -q '  \./live/filesystem.squashfs$' "$out/md5sum.txt"
grep -q '  \./tare/system.packages$' "$out/md5sum.txt"
# over the limit: said, and not a failure (the stand-in's stat gives 3 GiB)
grep -q 'over the 2048 MiB a GitHub release takes' "$root/build.err"
# a netinst without squashfs-modules: exit 1, "has no squashfs-modules"
# the first build, without the switch: no /live, no live-installer in the index, and its log is the same as before this task
```

The stand-in `apt-get`/`apt-cache` answer for the installer's component with a `live-installer` stanza of version 58 and a file of that name.

- [ ] **Step 2: Run `bash test test_debian_iso`.** Expected: FAILED at the first new assertion.
- [ ] **Step 3: Implement in `build-debian-iso.sh`** per the decisions. Update the header comment (usage, `TARE_SYSTEM_IMAGE`, the tools it then needs).
- [ ] **Step 4: Add `SYSTEM_IMAGE ?=` and `TARE_SYSTEM_IMAGE=$(SYSTEM_IMAGE)` to the `iso` target** in the `Makefile`, with a comment line.
- [ ] **Step 5: Run `make check && bash test test_debian_iso`.** Expected: OK lines, every `pass` line, no FAILED.

Suggested commit: `feat(installer): put the system image and live-installer on the image, with TARE_SYSTEM_IMAGE=1`

---

### Task 3: `debian-hooks.sh` uses the system image

**Files:**
- Modify: `installers/debian-hooks.sh`, `tests/iso.sh` (`test_debian_hooks`)

**Interfaces:**
- Consumes: `$disc/live/filesystem.squashfs` on the disc (Task 2); `/target/etc/apt/apt.conf.d/00tare-install` in a system copied from the image (Task 1).
- Produces: nothing that later tasks call. Log lines (through `log`): `The system comes from the image: live-installer is loaded`, `The system image is being read ahead`, `The system image is not read ahead: SIZE MiB, and MEM MiB of memory are free`.

Decisions:

- New variables at the top: `system_image=$disc/live/filesystem.squashfs`, `read_mark=/tmp/tare.read-ahead`, `meminfo=/proc/meminfo`, `install_conf=/target/etc/apt/apt.conf.d/00tare-install`.
- `read_ahead()`: returns at once unless `$system_image` exists and `$read_mark` does not. Makes the mark. Reads `MemAvailable` (kB) from `$meminfo` and the file's size; where available memory is under the size plus 1 GiB, logs the "not read ahead" line and returns 0. Otherwise starts `cat "$system_image" >/dev/null 2>&1 </dev/null &` in a subshell of its own, so the hook does not wait for it, and logs. Never fails its caller.
- `connect()` calls `read_ahead || true` as its first line, before its own conditions: it is the first hook that runs with the disc mounted. `network()` calls it too, for an install where `connect` never ran.
- `network()`, after its mirror lines and only where `$system_image` exists: `anna-install live-installer`, then the "is loaded" log line. Where `anna-install` fails: `log 'live-installer could not be loaded: the install cannot go on, as the pool of this image does not have the packages of the system image'` and the hook ends with 1, at which the installer shows that its command failed and waits, before it partitions a disk (it goes on from that message when told to). (The first version went on with 0, written before Task 6 trimmed the pool: the owner changed it on 2026-12-31, after the final review.)
- `late()`: where `$install_conf` exists, Tare's packages are not copied to `/target/tmp/tare-packages` (the image has them installed). Everything else of `late` is as it is.
- `packages`, `sources` and `initramfs` are not changed.
- The header comment's list of steps says what `connect` and `network` now also do.

- [ ] **Step 1: Extend `test_debian_hooks`.** `anna-install` joins the linked stand-ins; the `sed` that rewrites the script for the test also maps `meminfo=/proc/meminfo` to `$root/meminfo` and `read_mark=/tmp/` to `$root/`. Assertions:

```bash
# an image with the system on it, and memory for it
mkdir -p "$root/cdrom/live"; head -c 1048576 /dev/zero >"$root/cdrom/live/filesystem.squashfs"
echo 'MemAvailable:    4194304 kB' >"$root/meminfo"
run connect; [[ $code == 0 ]]
grep -q 'logger -t tare The system image is being read ahead' "$MOCK_LOG"
run connect; [[ $(grep -c 'being read ahead' "$MOCK_LOG") == 1 ]]          # once, however often the step runs
run network; grep -q '^anna-install live-installer$' "$MOCK_LOG"
# little memory: 512 MiB free for a 1 MiB image plus 1 GiB
rm "$root/tare.read-ahead"; echo 'MemAvailable:    524288 kB' >"$root/meminfo"
run connect; [[ $code == 0 ]]; grep -q 'is not read ahead: 1 MiB, and 512 MiB of memory are free' "$MOCK_LOG"
# anna-install fails: said, and the step still ends with 0
MOCK_ANNA_CODE=1 run network; [[ $code == 1 ]]; grep -q 'could not be loaded' "$MOCK_LOG"
# no system image on the disc: no anna-install, no reading, as before
rm -r "$root/cdrom/live"; : >"$MOCK_LOG"; run network; ! grep -q 'anna-install\|read ahead' "$MOCK_LOG"
# late on a system from the image: the packages are not copied
mkdir -p "$root/target/etc/apt/apt.conf.d"; : >"$root/target/etc/apt/apt.conf.d/00tare-install"
run late; ! grep -q 'chroot: has tare-release.deb' "$MOCK_LOG"
```

(`run STEP` stands for the way `test_debian_hooks` already runs a step of the rewritten script and keeps its exit code in `code`; use that, not a new helper.)

- [ ] **Step 2: Run `bash test test_debian_hooks`.** Expected: FAILED at the first new assertion.
- [ ] **Step 3: Implement in `debian-hooks.sh`** per the decisions.
- [ ] **Step 4: Run `make check && bash test test_debian_hooks`.** Expected: OK lines, no FAILED.

Suggested commit: `feat(installer): load live-installer and read the system image ahead (debian-hooks.sh)`

---

### Task 4: the late hook's second run, on a system from the image

**Files:**
- Modify: `installers/debian-late.sh`, `installers/install.sh`, `tests/iso.sh` (`test_debian_install`), `tests/setup.sh` (`test_setup`)

**Interfaces:**
- Consumes: `/etc/apt/apt.conf.d/00tare-install` (Task 1), as the mark of a system from the image.
- Produces: `install.sh` reads `TARE_NO_UPDATE=1`: `apt_update` then returns 0 without running apt. Documented in its header beside `TARE_DOWNLOADS`.

Decisions for `debian-late.sh` (the full run, not `packages`):

- `install_conf=/etc/apt/apt.conf.d/00tare-install` is named near `disc_pin`, and read once, just after the `packages` branch has ended (after `rm -f "$pin"`): `from_image=1` where the file exists. The file is removed right there, so that apt sees every source for the rest of the full run. `debian-late.sh packages` never touches it: the installer's software step runs after that call and must still not see the other sources.
- Where `from_image` is set, `install_packages` is not called. Instead each of the ten names is checked with `installed`; a name that is not sets `packages_failed="Tare's packages are missing from the system image: NAMES"`.
- Where `from_image` is set, `install.sh` runs with `TARE_NO_UPDATE=1` in its environment.
- Where `from_image` is set and `/sys/firmware/efi` and `/boot/efi/EFI/debian` both exist, `/usr/libexec/tare/grub-name move` runs after the setup; its failure is one `debian-late:` line and not an error. (`tare-release` was set up when the image was built, so its own first-install call never ran on this computer.)
- Nothing else changes: the formats, the three catalogues, the sources and the pins run as they do, and find most of their work done.

- [ ] **Step 1: Extend `test_setup` in `tests/setup.sh`:** a run with `TARE_NO_UPDATE=1` has no `apt-get ... update` line in the stand-in's log and still ends with `Tare is set up`; the same run without it has one.
- [ ] **Step 2: Extend `test_debian_install` in `tests/iso.sh`** with a run where the stand-in root has `00tare-install`. Assertions:

```bash
[[ ! -e $root/etc/apt/apt.conf.d/00tare-install ]]                       # gone after the full run
# and still there after "debian-late.sh packages" on the same root, run before it
! grep -q 'apt-get install -y -q .*tare-release.deb' "$MOCK_LOG"         # the ten are not installed again
grep -q 'TARE_NO_UPDATE=1' "$MOCK_LOG"                                   # the setup's environment, as the stand-in bash logs it
grep -q 'LC_TIME=pt_PT.UTF-8' "$MOCK_LOG"                                # the country's formats are still set (TARE_COUNTRY=PT)
# one of the ten not installed: exit 1, "debian-late: Tare's packages are missing from the system image: tare-store"
# with EFI/debian there: "grub-name move" is in the log; without it: not
# without 00tare-install: the log is the same as before this task
```

- [ ] **Step 3: Run `bash test test_setup test_debian_install`.** Expected: FAILED at the first new assertion of each.
- [ ] **Step 4: Implement in `install.sh` and `debian-late.sh`** per the decisions.
- [ ] **Step 5: Run `make check && make test`.** Expected: every test passes.

Suggested commit: `feat(installer): a short late hook for a system that came from the image`

---

### Task 5: `install-test.sh` knows the system image, and the first real install is measured

**Files:**
- Modify: `installers/install-test.sh`, `Makefile` (`install-test` target and its comment), `tests/iso.sh` (`test_debian_trial`)
- Modify: this plan (the results table below)

**Interfaces:**
- Consumes: an image built with `make iso SYSTEM_IMAGE=1`.
- Produces: in `OUT_DIR`: `FIRMWARE-packages.txt` (the new system's `dpkg-query -W -f '${Package} ${Version}\n' | sort`), `FIRMWARE-manual.txt` (`apt-mark showmanual | sort`), `FIRMWARE-caps.txt` (`getcap -r /usr 2>/dev/null | sort`), and in `FIRMWARE-checks.log` a line `install-test: N seconds from the end of partitioning to the restart`. New environment: `TARE_TEST_LANGUAGE=pt` (make: `TEST_LANGUAGE=pt`; never `LANGUAGE`, which most desktops have set in the environment and make would read as its own).

Decisions:

- The test knows a system image by `/live/filesystem.squashfs` in the ISO (`xorriso -indev ISO -find /live/filesystem.squashfs`).
- **Duration:** the seconds between the end of the hook step `network` (which runs as partitioning starts; the test's answers leave partitioning nothing to ask) and the machine's restart, both of which `follow` already sees in the log.
- **New checks, for an image with the system on it** (`check WHAT TEST SHOW`):
  - `the copy of the system`: the installer's log has `Using squashfs support for /cdrom/live/filesystem.squashfs` (the line is `live-installer`'s, written through `base-installer`'s library, so its tag in the log is not `live-installer`).
  - `no package run for the base system`: the installer's log has no `debootstrap:` line.
  - `the image's apt setting`: `[ ! -e /etc/apt/apt.conf.d/00tare-install ]`.
  - `the computer's own ID`: `grep -Eqx '[0-9a-f]{32}' /etc/machine-id`.
  - `the computer's own name`: `[ "$(hostname)" = tare-test ]` (the build machine's name and `resolv.conf` are checked out of the image in Task 1).
- **For every image, with `TARE_TEST_NIC=1`:** `nothing from the network`: the new system's `/var/log/apt/history.log` and the installer's log have no `Get:` line with `http`.
- **`TARE_TEST_LANGUAGE=pt`:** `answers` gives `debian-installer/language string pt`, `debian-installer/locale string pt_PT.UTF-8`. Checks: `LANG` in `/etc/default/locale` is `pt_PT.UTF-8`; `task-portuguese`, `firefox-l10n-pt-pt` or `firefox-l10n-pt`, and `libreoffice-l10n-pt` are installed.

- [ ] **Step 1: Extend `test_debian_trial`** (the test of `install-test.sh` with a stand-in QEMU) with a stand-in ISO that has the system image and a log that has the two step lines 61 seconds apart by the stand-in clock: `checks.log` has `61 seconds from the end of partitioning to the restart`; a log without `Using squashfs support for /cdrom/live/filesystem.squashfs` fails with `the copy of the system`.
- [ ] **Step 2: Run `bash test test_debian_trial`.** Expected: FAILED at the new assertion.
- [ ] **Step 3: Implement in `install-test.sh`,** and `TEST_LANGUAGE` in the `Makefile`'s `install-test` target.
- [ ] **Step 4: Run `make check && make test`.** Expected: every test passes.
- [ ] **Step 5: Build both images.** `make setup` (the owner runs it: it asks for the password), then `make iso && mv dist/tare-amd64.iso dist/classic.iso`; then `make iso SYSTEM_IMAGE=1`. Expected: both end with the sizes report. Write the system image's size and the build's time in the table.
- [ ] **Step 6: Install both, with a BIOS.** `installers/install-test.sh dist/classic.iso dist/install-classic` and `make install-test`. Expected: both end with the first-boot checks passed. Write both durations in the table.
- [ ] **Step 7: Compare the two systems.** `diff dist/install-classic/bios-packages.txt dist/install-test/bios-packages.txt`, and the same for `-manual.txt` and `-caps.txt`. Expected: no difference in packages and capabilities. Every difference goes in the table; one that is not explained by a decision of this plan is fixed in `build-system-image.sh` before going on.
- [ ] **Step 8: The other runs, on the image with the system:** `make install-test FIRMWARE=uefi`, `make install-test FIRMWARE=secureboot`, `TARE_TEST_NIC=1 make install-test`, `make install-test TEST_LANGUAGE=pt`. Expected: each passes.
- [ ] **Step 9: The gate.** Stop and report to the owner, with the installer's log, if any of these holds: `live-installer` was not used; the duration with a BIOS is over 90 seconds; a run of Step 8 fails for a reason this plan did not foresee. Do not start Task 6 past a failed gate.

| Measured | Classic image | Image with the system |
|---|---|---|
| Image size (MiB) | 1964.5 | 2313.5 |
| System image size (MiB) | n/a | 1311.7 |
| Build time (min), with the downloads kept from an earlier build | 2 | 10 |
| Install, BIOS, seconds from partitioning to restart | 167 | 82 |
| Packages that differ | n/a | none of 1464; capabilities and `dpkg --verify` the same; 49 manual marks differ |

Measured on 2026-12-31 on the second computer (Ubuntu 26.04, 12 processors, 60 GB, NVMe), in QEMU with KVM, each install alone, with the final tree: Task 8 dropped. The first computer's figures were 208 and 87 seconds. The same image also passes with UEFI, with Secure Boot, with a network card and in Portuguese.

If the gate fails on time, the installer's log has a timestamp on every line; the places to look, in the order they are likely to matter: `live-installer`'s per-file progress loop and its `getfattr` pass, the three apt runs of the software step that now install nothing, the initramfs build, the setup's second run.

Suggested commit: `test(installer): install-test measures the install and checks a system that came from the image`

---

### Task 6: the pool without what the system image already has

**Files:**
- Modify: `installers/build-debian-iso.sh`, `tests/iso.sh` (`test_debian_iso`)

**Interfaces:**
- Consumes: `$disc/tare/system.packages` (Task 2).
- Produces: with `TARE_SYSTEM_IMAGE=1`, a pool that has no `.deb` whose name and version are in `system.packages`, and an index, a `/tare/pool` list and a sizes report made after that.

Decisions:

- After the system image is built, every `pool/**/*.deb` whose `Package` and `Version` (from the index just made, not from the file's name) are a line of `system.packages` is deleted; then the index, `Packages.gz` and `/tare/pool` are made again. `gnome` and `gnome-core` stay whatever the list says: `debian-late.sh packages` reads them.
- The build then stops, naming each one, if the pool has lost any of: `grub-efi-amd64`, `grub-pc`, `intel-microcode`, `amd64-microcode`, `lvm2`, `cryptsetup`, `cryptsetup-initramfs`, `mdadm`, `btrfs-progs`, `xfsprogs`, `qemu-guest-agent`, `spice-vdagent`, `open-vm-tools`, `gnome`, `gnome-core`. (`intel-microcode` and `amd64-microcode` are in the pool today only if apt's sets bring them: where the check finds one missing before any trimming, add both to `installer_packages`.)
- `/tare/apt/archives` is not trimmed: Firefox's language packs are there, and Firefox itself and `gh` are small beside the system image.

- [ ] **Step 1: Extend `test_debian_iso`:** the stand-in `build-system-image.sh` lists two of the stand-in pool's packages at their versions and one at another version. After the build: the two files are gone from the pool and the index, the third is still there, `gnome` and `gnome-core` are there, `/tare/pool` has no line of the two. A second build whose stand-in lists `grub-pc` at the pool's version: exit 1, `the pool has lost grub-pc`.
- [ ] **Step 2: Run `bash test test_debian_iso`.** Expected: FAILED at the new assertion.
- [ ] **Step 3: Implement in `build-debian-iso.sh`.**
- [ ] **Step 4: Run `make check && make test`.** Expected: every test passes.
- [ ] **Step 5: Build and install again.** `make iso SYSTEM_IMAGE=1`, then `make install-test`, `make install-test FIRMWARE=uefi` and `make install-test TEST_LANGUAGE=pt`. Expected: each passes, and `diff` of `bios-packages.txt` against Task 5's is empty. Add the new image size to the table in Task 5.

Suggested commit: `perf(installer): leave out of the pool what the system image has`

---

### Task 7: the workflow, the documents, and the owner's own computer

**Files:**
- Modify: `.github/workflows/image.yml`, `docs/installer.md`, `docs/development.md`, `README.md` (only where it describes `make iso`)

**Interfaces:**
- Consumes: everything above.
- Produces: the Image workflow can build either image. `release.yml` is not changed: releases keep the classic image.

Decisions:

- `image.yml` gets a `workflow_dispatch` input `system_image` (boolean, default false). Where it is true, the job, before the build: frees the runner's disk (`sudo rm -rf /usr/share/dotnet /opt/ghc /usr/local/lib/android /opt/hostedtoolcache/CodeQL`), runs `sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0`, adds `mmdebstrap squashfs-tools-ng uidmap` to the packages it installs, and builds with `TARE_SYSTEM_IMAGE=1`. `timeout-minutes` goes from 45 to 90 for that case.
- `docs/installer.md` gets a section, "The system as one file", after "The initramfs is built once": what the switch does, what is in the system image and what is left to the pool, the `00tare-install` file, the read-ahead and its memory rule, the measured times from Task 5's table and from Step 3 below, and that releases do not use it yet because of the 2 GiB limit. `docs/development.md` names `SYSTEM_IMAGE=1` and `TEST_LANGUAGE=pt` where it lists the make targets' options.

- [ ] **Step 1: Change `image.yml`; run `make check`.** Expected: the actionlint OK line.
- [ ] **Step 2: Write the documents.** Run `bash test test_tare_names`. Expected: pass.
- [ ] **Step 3: The owner installs from a USB stick** on the computer of the baseline, with the same stick, and reads the times as the baseline was read: the creation time of `/` (`stat -c %w /`) and the time of `/var/log/installer/syslog`. Expected: under 90 seconds, against 245. The number goes in `docs/installer.md`. (An agent cannot do this step: it ends here and says so.)

Suggested commit: `docs(installer): the system image, and a workflow input to build it`

---

### Task 8 (dropped): the system is copied by several `tar` at once, and the bar follows what is written

**Dropped by the owner on 2026-12-31, after it was built, reviewed and measured.** It worked and copied faithfully, but it saves about 5 seconds of 80, and that is not worth an edit of Debian's own script. Everything it added is out of the tree again: the edit of `live-installer`'s script and the mode `copy` of `debian-hooks.sh`, the size file of `build-system-image.sh` and `build-debian-iso.sh`, the install test's two checks for it, and their tests. The `dpkg --verify` list (`FIRMWARE-verify.txt`) stays. Debian's `live-installer` copies the system its own way.

The numbers, from the second computer (Ubuntu 26.04, 12 processors, 60 GB, NVMe), in QEMU with a BIOS, the same image with and without the edit, three runs each, alternating, one virtual machine at a time. "Without" is the tree's scripts with the edit switched off. The copy is the time from the image's mount to the first step after `live-installer`'s copy; the total is from the end of partitioning to the restart.

| Memory of the virtual machine | With the parallel copy | With Debian's own copy | Gain |
|---|---|---|---|
| 4 GiB, the copy | 29, 29, 29 s | 34, 33, 33 s | 4 to 5 s |
| 4 GiB, the total | 78, 76, 76 s | 82, 82, 81 s | 4 to 6 s |
| 8 GiB, the copy | 27, 27, 27 s | 32, 33, 32 s | 5 to 6 s |
| 8 GiB, the total | 76, 76, 76 s | 80, 81, 80 s | 4 to 5 s |

Runs of the same kind differ by 2 seconds at most on that computer. On the first computer the two were the same speed as far as its runs could tell (87 and 91 seconds, with a spread of 7). What follows is the task as it was written and built, kept as the record.

Decided by the owner on 2026-12-31, after the real installs: the install from the image takes 87 seconds with a BIOS,
and 35 of them are the copy. Outside the installer the same copy takes 15. Debian's `live-installer` (58) copies with
one BusyBox `tar c . | tar xv` and a shell loop that reads one line per file (117516 of them) to move the bar.

**Files:**
- Modify: `installers/build-system-image.sh`, `installers/build-debian-iso.sh`, `installers/debian-hooks.sh`, `installers/install-test.sh`, `tests/iso.sh` (`test_system_image`, `test_debian_iso`, `test_debian_hooks`, `test_debian_trial`)

**Interfaces:**
- Produces: `OUTPUT.size` beside the system image; `/tare/system.size` on the disc; mode `copy` of `debian-hooks.sh`; the log lines below; `FIRMWARE-verify.txt` of the install test.

Decisions:

1. **The size.** `build-system-image.sh DISC CODENAME OUTPUT` also writes `OUTPUT.size`: one line, one whole number, the KiB that the system takes on a disk once unpacked (as `du -sk` of the unpacked tree says, within 5%). It is removed with the other outputs when the build fails. `build-debian-iso.sh` puts it on the disc as `/tare/system.size`, beside `/tare/system.packages`, only with the switch on.
2. **The edit is applied only to the script Tare knows.** In `debian-hooks.sh`, in the step that loads `live-installer` and after it has loaded: if the SHA-256 of `/var/lib/dpkg/info/live-installer.postinst` is `1026c2bfcc20e6b7cb6558d6a3d1dfcb3f1e590aaa8394024cc9587219a6ce10` (live-installer 58), that file is rewritten so that the lines from `exec 4>&0` to `exec 0>&4`, both included (the pipeline and its loop), become:
   ```sh
   		if ! sh /tare/debian-hooks.sh copy; then
   			error "The copy of the live system failed."
   			chdir /
   			eval ${SUPPORT}_teardown
   			exit 1
   		fi
   ```
   (with the path the hooks already use for themselves). Everything else in the file stays byte for byte: the mount before, `getfattr`/`setfattr` and the teardown after. The rewrite is written to a new file and moved over the old one only when it has exactly the expected lines in place of the old ones; whatever goes wrong leaves Debian's file as it was. The log then has exactly one of: `The system is copied by several tar at once` (edit applied) or `live-installer is not the one Tare knows: it copies the system its own way` (any other checksum, a missing file, a rewrite that failed), each through the file's own `log`.
3. **Mode `copy`.** It runs with the mounted image as its current folder, as Debian's pipeline does, and copies it to `/target` with four BusyBox pipelines `tar c NAMES... | tar x -C /target` running at once:
   - `usr/lib/x86_64-linux-gnu`
   - `usr/share`
   - every entry of `usr/lib` but `x86_64-linux-gnu`
   - every entry of the top folder but `usr`, and every entry of `usr` but `lib` and `share`
   The names come from the folders as they are (hidden entries too); a group with no names is not run; a missing `usr/lib/x86_64-linux-gnu` or `usr/share` is not an error. It waits for all four and ends non-zero if either side of any pipeline failed. The folders that the split leaves to be made implicitly (`usr`, `usr/lib`) end with the mode, owner, group and modification time they have in the image.
4. **The bar.** While the pipelines run, once a second: the KiB used on every filesystem mounted at or under `/target`, less what was used when the copy started, as a share of `/cdrom/tare/system.size`, moves debconf's bar (`db_progress STEP`), which has 100 steps for the copy as Debian's loop gives it. It never steps past 99 before the pipelines end, and has stepped exactly 100 when the mode ends well. A size file that is missing, empty or not a number, or a `df` that fails, leaves the bar where it is: the copy never fails or waits for the bar's sake.
5. **The install test**, for an image with the system on it, in a full run: the installer's log has the line `The system is copied by several tar at once` (check `the copy by several at once`); the other line fails it. For every image: a fourth list, `FIRMWARE-verify.txt`, what `dpkg --verify` says in the new system, sorted, kept as the other three are; and a check `the folders the copy made` that `/usr` and `/usr/lib` are `755 0 0` (`stat -c '%a %u %g'`).

- [ ] **Step 1: Write the failing tests.** `test_system_image`: `OUTPUT.size` is one whole number, and gone when the build fails. `test_debian_iso`: `/tare/system.size` is on the disc with the switch on and absent with it off. `test_debian_hooks`: with a stand-in postinst that has Debian's block verbatim (copy those lines from the real file named in your dispatch) and the expected checksum rewritten to the stand-in's: the block is replaced by exactly the five lines above and every other line is unchanged (`diff` of the two files shows only that hunk), with the first log line; with one byte of the stand-in changed: the file is untouched, with the second log line; with no file: the second log line and exit 0. Mode `copy`, run in a stand-in image tree that has all four groups, a hidden top entry, a name with a space, a symbolic link, two names of one file in one folder, a folder with mode 700 and a file with mode 4755, `usr` with mode 751: the target tree is the same, entry by entry (type, mode, link target, size), `usr` is 751, the two names are still one file; a stand-in `tar` that fails for one group makes the mode end non-zero; without `usr/share` it ends 0; with a size of 1000 and a stand-in `df` that reports 0, 400, 2000 more KiB, the stand-in `db_progress` was asked for 40 steps, then up to 99, then 100 in all at the end; with no size file no step is asked for and the copy is whole. `test_debian_trial`: the new check passes with the first line, fails with the second and with neither; `FIRMWARE-verify.txt` is written; the folders check fails on `750 0 0`.
- [ ] **Step 2: Run them.** `bash test test_system_image test_debian_iso test_debian_install test_debian_trial`. Expected: each FAILED at its new assertion.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run `make check && make test`.** Expected: every test passes.
- [ ] **Step 5 (the controller's): build and install.** `make iso SYSTEM_IMAGE=1`, then the BIOS install on an idle machine, then UEFI, Secure Boot, the network card and Portuguese. Expected: each passes; `diff` of `bios-packages.txt`, `bios-caps.txt` and `bios-verify.txt` against the classic install's is empty; the BIOS duration is written in the table.

Suggested commit: `perf(installer): copy the system image with several tar at once`

---

## After this plan

Making the system image the default for releases is a separate, small change (`TARE_SYSTEM_IMAGE=1` in `release.yml`, and the classic path kept or removed). It goes together with publishing the image from Cloudflare in place of a GitHub release, which takes 2 GiB a file. The owner has settled that: the domain and its DNS are on Cloudflare and the move can be made at any time. What is left is the work itself (the bucket, the upload step of the release, its credentials), in a plan of its own.
