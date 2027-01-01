# System image install: findings of the real installs

The four finding files of the first session, copied on 2026-12-31 for the move to another computer. Each says what a real install in QEMU showed, the cause, and the ruling that the fix follows. All four fixes are in the tree. The log and folder names in them belong to the first computer.

---

## Finding of the first real install (BIOS, in QEMU) from an image with the system inside

live-installer took over and copied the system. Then the installer's GRUB step failed, and the install stopped there.

Cause, read in the stable installer's /usr/bin/grub-installer (1.212, `set -e`): before it installs the computer's GRUB
package it purges the other kind's packages:

    case "$grub_package" in
        grub-pc)   dpkg -P grub grub-legacy grub-efi grub-efi-amd64-bin grub-efi-amd64-signed grub-efi-amd64 grub-efi-ia32-bin grub-efi-ia32 ;;
        grub-efi*) dpkg -P grub grub-legacy grub-pc-bin grub-pc ;;
    esac

The system image holds grub-efi-amd64-bin, grub-efi-amd64-signed and shim-signed (the plan's design asked for them).
With a BIOS the purge fails, and the step with it:

    dpkg: dependency problems prevent removal of grub-efi-amd64-bin:
     shim-signed:amd64 depends on grub-efi-amd64-bin | systemd-boot
    dpkg: error processing package grub-efi-amd64-signed (--purge):
     this is a protected package; it should not be removed
    main-menu: WARNING **: Configuring 'grub-installer' failed with error code 1

A system installed the old way, with a BIOS, has of these only: grub2-common, grub-pc, grub-pc-bin, os-prober. It has
no grub-efi-*, no shim-*, no efibootmgr, no mokutil.

### Ruling (replaces the plan's design point on boot packages)
The system image holds nothing of GRUB that belongs to one kind of firmware. The installer's GRUB step installs the
computer's kind from the image's package pool, as it does without the system image.

- Boot packages asked for in the image: `grub-common grub2-common os-prober eject` and nothing else.
- Never in the image, in addition to those already forbidden: `grub-efi-amd64-bin grub-efi-amd64-signed
  grub-efi-amd64-unsigned grub-pc-bin shim-signed efibootmgr mokutil`. The build fails if one of them comes in with
  another package, as it already does for the others.
- The image's pool must still have, after the trimming, in addition to those already required: `grub-pc-bin
  grub-efi-amd64-bin grub-efi-amd64-signed shim-signed efibootmgr`.

---

## Finding of the first complete real install (BIOS, in QEMU) from an image with the system inside

The install passed every check of the install test, in 86 seconds. But the new system lacks one package that a system
installed the old way has on the same machine: `amd64-microcode`. The cause is worse than one package.

After the system is copied, the installer runs its own /usr/lib/post-base-installer.d/50install-firmware (`set -e`).
That script first copies the loose files of the installer's own /usr/lib/firmware into the new system:

    if [ -d /usr/lib/firmware ]; then
        for f in /usr/lib/firmware/*; do
            if [ -e "$f" ]; then
                mkdir -p /target/usr/lib/firmware/
                cp -a "$f" /target/usr/lib/firmware/
            fi
        done
    fi

The installer has /usr/lib/firmware/regulatory.db and regulatory.db.p7s as plain files. The system image already has
the package wireless-regdb, where both names are symbolic links (to /etc/alternatives/regulatory.db and
/etc/alternatives/regulatory.db.p7s). BusyBox cp follows the link, which leads nowhere in the installer's own root:

    base-installer: cp: can't create '/target/usr/lib/firmware/regulatory.db': No such file or directory
    base-installer: warning: /usr/lib/post-base-installer.d/50install-firmware returned error code 1

The script stops there, and so never reaches its next parts: finding the firmware packages the computer's hardware
needs (by modalias, from /cdrom/firmware), queuing the processor's microcode package, and turning on the
non-free-firmware component. On a real computer the new system would have no firmware packages and no microcode.
With an install the old way the copy works, because wireless-regdb is not installed yet at that point.

### Ruling
When the system comes from the image, the hooks add a part to the installer, /usr/lib/post-base-installer.d/, that
runs before 50install-firmware (the parts run in the order of their names) and removes from the installer's own
/usr/lib/firmware each loose entry whose name is a symbolic link in /target/usr/lib/firmware: the new system has that
file from its own package, and the installer's copy would have nothing to add. Everything else is left for the
installer's script to copy as before. The part must never fail the install: whatever it cannot do, it says in the log
and goes on.

The install test must fail on an install whose log has a part of /usr/lib/post-base-installer.d that "returned error
code", whatever the image: the classic install's log has none (it does have one such line for
/usr/lib/apt-setup/generators/50mirror, which is normal without a network and must not be caught).

---

## Finding of the real install that proved the firmware fix (BIOS, in QEMU)

The firmware fix works in the real installer: 50install-firmware runs to its end, the microcode package is installed,
and the new system has the same packages and the same files with capabilities as one installed the old way. The
install took 95 seconds from the end of partitioning to the restart.

But the initramfs is now built twice during the install, some 10 seconds each:

    13:05:52 in-target: update-initramfs: Generating /boot/initrd.img-7.3.11+deb14-amd64   (08hw-detect: the microcode's trigger)
    13:06:11 in-target: update-initramfs: Generating /boot/initrd.img-7.3.11+deb14-amd64   (10update-initramfs)
    install-test: initramfs
    install-test: initramfs ended 0                                                        (12initramfs: nothing to do)

debian-hooks.sh already has the cure for this, for an install the old way: "packages" turns the new system's switch
off (update_initramfs=no in /etc/initramfs-tools/update-initramfs.conf) and notes that it did, and "initramfs" (the
finish-install.d part 12initramfs) turns it on again and builds the one initramfs. "packages" is a pre-pkgsel.d hook,
and with the system copied from the image the installer never runs pkgsel: so the switch is never turned off.

### Ruling
When the system comes from the image, the part that the hooks run once the system is copied (today's mode
"firmware", the post-base-installer.d part) also turns the initramfs switch off, exactly as "packages" does: the same
code, the same note, the same log line. "initramfs" then builds the one initramfs at the end, as it does today. An
install from the image then builds the initramfs once during the install, not twice. The image's own initramfs, built
with the image, is there meanwhile.

The install test, for an image with the system on it and a full run: the installer's log has exactly one
`update-initramfs: Generating` line. (A classic install's log has two: the kernel's own and the last one. That is not
checked.)

---

## Finding of the Portuguese install from the system image (BIOS, in QEMU, build 4)

The install passed every check but one: "the language's packages". Not installed: task-portuguese, libreoffice-l10n-pt,
firefox-l10n-pt-pt (or firefox-l10n-pt). The locale itself is right at first start (LANG="pt_PT.UTF-8").
Two causes, both confirmed in a second install with a late hook that printed what it saw (dist/install-diag-pt).

### Cause 1: Debian's tasksel never runs
In an install the old way, the installer's pkgsel runs `tasksel --new-install` in the new system, and tasksel picks the
tasks of the chosen language by $LANG (its tests/lang): task-portuguese and task-portuguese-desktop, with what they
recommend (aspell-pt-pt, iportuguese, wportuguese, util-linux-locales, hunspell-pt-pt, libreoffice-l10n-pt, ...).
pkgsel's own `isinstallable` script ends with 1 when live-installer/enable is true: with the system copied from the
image, pkgsel is never a menu item, so tasksel never runs. This is how pkgsel calls it (pkgsel 0.85, postinst):

    DEBIAN_TASKS_ONLY=1 in-target sh -c "tasksel --new-install --debconf-apt-progress='--from $tasksel_start --to $tasksel_end --logstderr'" || aptfailed

in-target gives the command the installer's debconf (the answers file's `tasksel/first`) and LANG from
debian-installer/locale. Asked in the new system what it would do (`tasksel --new-install -t`), tasksel answered,
with LANG=pt_PT.UTF-8:

    apt-get -q -y -o APT::Install-Recommends=true -o APT::Get::AutomaticRemove=true -o Acquire::Retries=3 install task-desktop task-gnome-desktop task-portuguese task-portuguese-desktop

and with LANG=en_US.UTF-8 the same with task-english in place of the two Portuguese tasks (all three installed
already). Every package the Portuguese tasks need is on the disc's pool (apt's simulation found a candidate for each).
Both test runs together took 1 second.

### Cause 2: /etc/default/locale is not there while the late hook runs
live-installer's postinst drops it from the copied system, on purpose (`FILES_TO_DROP="/etc/default/locale"`, removed
with `rm -f` after the copy). In today's Debian that path is a symbolic link to ../locale.conf, which the locales
package makes and which systemd puts back at every start (/usr/lib/tmpfiles.d/debian.conf:
`L+ /etc/default/locale - - - - ../locale.conf`). localechooser then writes the chosen locale to /etc/locale.conf.
So from the copy to the first start the link is missing, and the two scripts that read /etc/default/locale during the
install read nothing:
- install.sh `language_pack` (line 176): no Firefox and no LibreOffice language pack, although apt has a candidate
  for both (firefox-l10n-pt-pt from Mozilla's list with its file in apt's cache, libreoffice-l10n-pt from the pool);
- debian-late.sh (line 164): the formats of the chosen country (English in Portugal: pt_PT dates, numbers, paper)
  are never set. This one also hits an English install in any country but the USA.

### Ruling
Both fixes are in debian-hooks.sh, and only for a system copied from the image.
1. `copied` (the post-base-installer.d part 40copied-system): when /target/etc/default/locale is neither a file nor
   a link, it makes the link /etc/default/locale -> ../locale.conf, the one Debian's own locales package and systemd
   make. When that fails: one `log` line, and the install goes on.
2. `late`, before debian-late.sh runs and while the sources of sources.list.d are still hidden from apt
   (00tare-install is there): Debian's tasksel, called the way pkgsel calls it:
   `DEBIAN_TASKS_ONLY=1 in-target sh -c "tasksel --new-install"`. When it fails, the log line
   `The language's packages are not installed: tasksel ended with an error` and the install goes on (pkgsel stops the
   install there; a system without its dictionaries is better than no system). An install the old way is unchanged.
Why tasksel and not a list of Tare's own: which tasks go with a language, and with a laptop, is Debian's decision and
changes with Debian; tasksel is in the image, and the pool was filled for exactly its answer. Why not pkgsel whole:
it also upgrades, installs pkgsel/include, runs fc-cache over everything and cleans apt's cache: several seconds of
work that the image has done already.
Cost if wrong: an English install pays tasksel's run with nothing to install (to be measured in the proof run), and
tasksel's own AutomaticRemove=true may remove a package that the image has and an install the old way keeps: the
parity diff of the package lists (image against classic) is the check.

---

## Finding of the owner's install from a USB stick (a laptop, UEFI, Secure Boot on)

The image on the stick was one with the system inside, from `4a2e438`. The install ran to its end and the laptop did
not start afterwards. Its disk was formatted again before anyone read the logs, so the cause below is from the
installer's scripts and from a second install of the same image in QEMU, not from the laptop's own log.

The laptop (HP Laptop 15s-eq2xxx, AMD graphics, `amdgpu`) needs three firmware packages and the microcode: Debian's
own installer, run on it afterwards, installed firmware-amd-graphics, firmware-realtek, firmware-sof-signed and
amd64-microcode. Without the first, `amdgpu` has nothing to load and the screen most likely stays dark.

### Cause: the firmware packages are found and never installed

The fix of the earlier firmware finding lets 50install-firmware (post-base-installer.d) run to its end. That part
only finds: it copies the packages the computer needs from /cdrom/firmware to /var/cache/firmware. What installs them
is another part of the same component, /usr/lib/pre-pkgsel.d/50install-firmware (`in-target dpkg --no-triggers -i` of
every file there). A pre-pkgsel.d part is run by pkgsel, and pkgsel declares itself not installable once
live-installer is used (its `isinstallable` ends with 1 when live-installer/enable is true): the same cause as the
language's packages. So nothing installs them. The microcode arrives all the same, by another way: finish-install's
08hw-detect installs it with apt-install.

The earlier finding was proven in QEMU by the microcode alone, and a virtual machine needs no firmware package. The
same image installed again in QEMU with Secure Boot on passes every check and starts to its login screen: the fault
shows only on a computer that needs firmware.

A second thing came out of the same look: the packages in /cdrom/firmware are the stable release's (36 packages,
dated 20250410), while the kernel is testing's. They lack files that testing's drivers ask for (of the 769 files that
this kernel's amdgpu names, they have 627, and testing's have 687). An install the old way has always installed
those older packages.

### Ruling (the owner's: "firmware from testing's pool")
Debian's installer keeps finding; what it found is installed from testing's packages.
1. build-debian-iso.sh puts testing's package of every name in /firmware/Contents-firmware in the image's pool, for
   either kind of image. A name that testing does not have is said, and an install takes the installer's file. The
   system image may not have any of them: the build stops where the pool lacks one.
2. debian-hooks.sh, `firmware_from_pool`: for each file in /var/cache/firmware whose package the pool has, one
   `apt-install --no-recommends` of all of them, and the installer's files of those are removed. A package the new
   system already has loses its file too. When apt fails, the files stay. Run from `packages` in an install the old
   way (pkgsel then installs what is left, as before) and from `late` once the system is copied.
3. debian-hooks.sh, `firmware_from_installer`, from `late` once the system is copied: runs
   /usr/lib/pre-pkgsel.d/50install-firmware itself for the files that are left. Debian's part is run as it is, not
   copied or changed.
4. install-test.sh has the installer "find" one small firmware package before that step, and asks the new system for
   it at the pool's version: a virtual machine would otherwise never try this path.
Cost: some 270 MiB more on either image, and on a computer that needs firmware one more run of apt in the install.
What it touches of Debian's installer: nothing is edited or replaced; one of its parts is run by our step where pkgsel
would have run it.

### Proof so far (QEMU, Secure Boot, 2027-01-01)
No image was built: the computer at hand was not set up for a build. The stick's image was given four of testing's
firmware packages in its pool by hand (firmware-amd-graphics, firmware-realtek, firmware-ath9k-htc,
firmware-carl9170, with the index, the Release file and /tare/pool written anew) and installed with this tree's
debian-hooks.sh and install-test.sh.
1. The test as it is: the installer "finds" firmware-carl9170 (its own file is 1.9.9-450), and the new system has
   1.9.9-690, the pool's. The installer's log: `tare: Firmware from the image's packages: firmware-carl9170`.
2. The laptop's case, by a change to the test for that run only: firmware-amd-graphics, firmware-realtek and
   firmware-sof-signed "found" too. The first two came from the pool (20261124-1, not the installer's 20250410-2) in
   one run of apt with firmware-carl9170; firmware-sof-signed, which that pool did not have, came from the installer's
   own file (2025.01-1) through Debian's part. amd64-microcode came as before, and the initramfs was built once.
Both systems start to their login screen with Secure Boot on. Both runs end with two checks failed that are the old
image's and not this change's: it has ten of Tare's packages, not eleven, and its debian-late.sh is the older one.

Not proven: a real build with all the firmware in its pool (the download, the pool's size, the build's guard), an
install the old way with firmware found, and the laptop itself.
