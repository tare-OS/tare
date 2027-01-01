# System image install: hand-over

Written on 2026-12-31, when the work moved to a faster computer and the session that did it could not move with it. This file is for whoever picks the work up: it says where things stand, what is proven and what is not, and what to do next, in order.

**Update of the same day, from the second computer.** Steps 1 to 5 of "Next steps" are done, and Task 8, the parallel copy, was measured there and dropped by the owner: it saved about 5 seconds of 80. What this file says of Task 8 as chosen no longer holds; the plan's Task 8 has the numbers. The language fix is proven: the Portuguese install passes. The final image installs in 82 seconds against 167 the old way on that computer, with the same packages, capabilities and `dpkg --verify` list. Two things about that computer, for whoever builds on it: Ubuntu 26.04 cannot build Tare Store and its debhelper writes other install scripts, so Tare's packages were built in a rootless Debian testing folder made with `mmdebstrap`, and the image by running `installers/build-debian-iso.sh` directly, as the Image workflow does; and two tests, `test_packages_icons` and `test_packages_settings_files`, fail there for that debhelper alone, and pass in such a folder.

Read this file first, then the plan, [2026-12-31-system-image-install.md](2026-12-31-system-image-install.md). Two more files travel with it:

- [2026-12-31-system-image-install-ledger.md](2026-12-31-system-image-install-ledger.md): the first session's ledger, an exact copy. Every ruling, review verdict and deferred item is in it.
- [2026-12-31-system-image-install-findings.md](2026-12-31-system-image-install-findings.md): what the real installs found, with cause and ruling for each.

## Where things stand

The goal is an install of about one minute. The way there is the plan's: the installer image carries the whole system as one file (`/live/filesystem.squashfs`), and Debian's own `live-installer` copies it to the disk in place of installing 1464 packages one by one.

All eight tasks of the plan are written and reviewed, and the code is in commit `4a2e438` on `dev/v0.3.0`, which is pushed. An install from the image works in QEMU and passes every check of `installers/install-test.sh` with a BIOS in English. It takes about 90 seconds, against about 208 for an install the old way on the same computer.

Three things are not done:

1. **The language fix is not proven for a language other than English.** The Portuguese install of the last image has not been run. See "Next steps", step 2.
2. **The copy is no faster than before.** The parallel copy (Task 8) works and copies faithfully, but shows no gain in QEMU. See "What the measurements say".
3. **The close of the plan:** the remaining installs, the documents, the final review of the whole change, and the owner's install from a USB stick.

Nothing here is released. A build without `SYSTEM_IMAGE=1` is the old image, unchanged.

## What is in the tree

| What | State |
|---|---|
| Commit `4a2e438` on `dev/v0.3.0` (pushed) | Tasks 1 to 6, 7a and 8, and both rounds of the language fix. Each was reviewed by a separate reviewer; no Critical or Important finding is open. |
| `docs/installer.md`, `docs/development.md` (committed with this file) | A draft from Task 7b. **Not reviewed**, and written before Task 8, the language fix and the measurements below. Its figures are build 4's (87 s). |
| This file, the ledger and the findings (committed together) | New. |

Commit `4a2e438` also added nine entries under `.claude/worktrees/`, the first session's helper worktrees, as embedded repositories. The commit after it takes them out of the index again, and `.gitignore` now keeps that folder out.

Test state of the committed code: `make check` passes. The full suite (27 tests) passed during the last image build. One small patch to `installers/install-test.sh` and `tests/iso.sh` went in after that build; with it, `make check` and `bash test test_debian_trial` passed, and the full suite has not been run again.

## What the owner has decided

These hold until the owner says otherwise.

- **Never commit, push or tag.** The owner commits. Releases go through `gh release-flow`. No `sudo`: what needs root (`make setup`) is the owner's to run.
- **Hosting is not a constraint.** The image is over GitHub's 2 GiB release limit (2314 MiB). The owner has a domain on Cloudflare and will host it there. Do not design around the limit or keep raising it.
- **The owner weighs a speed-up by how much of Debian's installer it replaces.** Before proposing a change that edits, replaces or switches off part of the installer, show the lines it touches and what stays Debian's.
- **Chosen:** the parallel copy with the progress bar driven by bytes written (Task 8).
- **Offered and not chosen, so not built and not to be proposed again unasked:** a copy component of Tare's own, lz4 compression, writing a filesystem image straight to the partition, and switching off Debian's last `apt-get update` (`finish-install.d/10apt-cdrom-setup`, about 7 seconds).

## What the measurements say

All in QEMU on the first computer: 4 processors, 4 GiB of memory, a virtio disk, the image as an emulated IDE CD (`installers/install-test.sh`, the `machine=` line). Time is from the end of partitioning to the restart. Absolute figures will differ on another computer; measure the old way and the new way on the same one.

| Install | Time |
|---|---|
| The old way, build 4's pool (`dist/classic.iso`) | 208 s |
| From the image, build 4 (Debian's own copy step) | 87 s |
| From the image, build 5 (parallel copy, language fix) | 91 s |
| Build 5 again, three more runs with a sampler added | 84, 85 and 90 s |

Runs of the same image differ by several seconds, so build 4 and build 5 are the same speed as far as these runs can tell.

Where build 5's 91 seconds go, roughly: from partitioning's end to the copy's start 13, the copy 33, the steps after it up to GRUB 14, Tare's late hook 5 (of which Debian's `tasksel` about 1), the virtual machine's guest tools 7, Debian's last `apt-get update` 8, the one initramfs build 10, the rest 1.

**Why the copy is still 33 seconds.** A run that logged the disc and the disk every second showed it:

- The read-ahead works. It reads the 1.3 GiB image into memory in about 2 seconds, long before the copy.
- For its first 3 seconds the copy writes 300 to 400 MiB/s and reads nothing from the disc.
- Then free memory runs out. The kernel keeps both the files read through squashfs and the files written in its cache, about 4.4 GiB each, and drops the read-ahead's pages first.
- From then on the image is read from the disc a second time at 30 to 55 MiB/s, and that sets the pace. With 4 GiB, 934 MiB of the 1311 were read twice.

Two variants were measured and neither is in the tree:

- **8 GiB of memory:** 90 s. Less is read twice (373 MiB), but while everything is still in memory the virtual disk takes only about 190 MiB/s, so the copy is no shorter.
- **The read-ahead reading the image twice** (so that the kernel treats the pages as in use): 85 s, with 565 MiB read twice. That is inside the spread of the other runs.

So in this virtual machine the copy waits for the disc and the disk, not for the processor. One `tar` or four makes no difference there. **What the parallel copy gives on a real computer is not measured.** A real computer has a faster disk and usually more memory, and reads the image from a USB stick. The owner's USB install is the measurement that decides whether Task 8 earns its place. If it does not, Task 8 can be taken out again: it is one guarded edit of Debian's script and one mode of `debian-hooks.sh`. That is the owner's call.

A faster computer does not by itself make the installed time shorter in a meaningful way: it makes the builds, the test suite and the QEMU runs faster, and it gives the virtual machine a faster disk.

## What the real installs found

Six defects, none of them visible to the unit tests. The first four are fixed and proven by a real install; the fifth is fixed and half proven; the sixth is fixed and half proven. Defect 2 was proven by the microcode alone: see defect 6. Details are in the findings file.

1. **A BIOS install failed at GRUB.** The image held the UEFI GRUB packages, which Debian's GRUB step purges. The image now holds no firmware-specific GRUB package; they come from the pool.
2. **No microcode and no firmware packages.** Debian's firmware step died copying a loose file onto a link the image already had. A part run after the copy clears the way (`debian-hooks.sh copied`).
3. **The initramfs was built twice.** The switch that prevents it hung on a step that does not run with the image. `copied` now sets it.
4. **No language packages.** Debian's `pkgsel` declares itself not installable once `live-installer` is used, so `tasksel` never ran. `debian-hooks.sh late` now runs `tasksel --new-install` the way `pkgsel` calls it, with the disc unmounted around it as Debian's `apt-install` does.
5. **`/etc/default/locale` is missing during the install.** `live-installer` deletes it from the copy and systemd only puts it back at first start. Tare's scripts read the language from it, so the language packs and the chosen country's formats were skipped. The formats part also affects an English install outside the USA. `copied` now puts the link back.
6. **No firmware packages on a real computer** (found on 2027-01-01, by the owner's install from a USB stick: the laptop did not start). The fix of defect 2 lets Debian's firmware step find the packages, but the part that installs them is one that `pkgsel` runs, and `pkgsel` does not run: the same cause as defect 4. Only the microcode arrived, by another way, and it was all that QEMU could show. `debian-hooks.sh late` now installs what the installer found, from testing's firmware packages, which the pool now has, and runs Debian's own part for the rest. The install test has the installer find one firmware package, so that QEMU tries this path. Fixed, covered by the unit tests, and proven in QEMU on the stick's image with four firmware packages added to its pool by hand (the findings file has the two runs); not yet proven by a real build or on the laptop.

Three of these came from Debian's installer skipping or undoing something because the system was copied. Expect more of the kind in configurations that were not tested.

## What is proven and what is not

Proven by real installs of build 4 or build 5 in QEMU:

- BIOS, UEFI, Secure Boot and an install with a network card pass every check (the last three on build 4 only).
- The installed packages are the same 1464 as an install the old way, and so are the files with capabilities (build 4 and build 5).
- `dpkg --verify` on build 5's system lists 4 files, all configuration files that Tare's packages change on purpose. The parallel copy lost or altered nothing.
- On an English install `tasksel` runs, adds nothing, removes nothing, and the disc is mounted again afterwards.

Not proven:

- A Portuguese install of build 5. Two earlier attempts stopped at apt's "insert the disc" question. The first was a real defect, since fixed. The second was caused by the test's own mount over `/cdrom/tare/packages` (with `FILES=tree`), also since fixed. No run has yet shown the Portuguese packages installed.
- UEFI, Secure Boot and the network card on build 5.
- Anything on a real computer: a USB stick, Wi-Fi, a laptop, low memory. The one install on a laptop, of the image from `4a2e438`, did not start afterwards (defect 6).
- A built image with testing's firmware in its pool: none was built. The hooks were proven in QEMU on an image changed by hand, not the build, and nothing on the laptop.
- Any language other than English, and disks with LVM, encryption, RAID, Btrfs or XFS.
- A `dpkg --verify` list of an install the old way, to compare with.

Known differences that have not been judged: the manual and automatic marks of 49 packages differ from an install the old way; `pkgsel`'s copy of the language, country, keymap and user name into the new system's debconf database does not happen.

## Next steps, in order

Run one virtual machine at a time on an otherwise idle computer when the time matters.

1. **Set the computer up.** `make setup` (the owner runs it; it needs root) installs what the builds and tests need, among it `mmdebstrap`, `squashfs-tools-ng`, `uidmap`, `xorriso`, QEMU and OVMF. `/dev/kvm` must be usable. Then `make check && make test`.
2. **Build and prove the language fix.** `make iso SYSTEM_IMAGE=1` (about 20 minutes on the first computer; the first build on a new one also downloads the packages into `dist/cache`). Then `make install-test TEST_LANGUAGE=pt`. It must pass "the language's packages". If it stops at "insert the disc", read finding 4's file first.
3. **The other installs of that image**, each into its own folder so that the lists can be compared:
   - `installers/install-test.sh dist/tare-amd64.iso dist/install-test` (BIOS, alone, for the time)
   - `installers/install-test.sh dist/tare-amd64.iso dist/install-test-uefi uefi`
   - `installers/install-test.sh dist/tare-amd64.iso dist/install-test-secureboot secureboot`
   - `TARE_TEST_NIC=1 installers/install-test.sh dist/tare-amd64.iso dist/install-test-nic`
4. **An install the old way, for comparison.** Keep the image aside (`mv dist/tare-amd64.iso dist/image.iso`), run `make iso`, move the result to `dist/classic.iso`, and install it into `dist/install-classic`. Then compare `bios-packages.txt`, `bios-caps.txt`, `bios-manual.txt` and `bios-verify.txt` between the two folders.
5. **Bring the documents up to date** (`docs/installer.md`, `docs/development.md`): the parallel copy and its guard, the fourth list (`bios-verify.txt`), how the language's packages get there, the measurements above, and that `FILES=tree` on an image system uses the image's packages. Then have them reviewed. The draft's author also suspected that the comment and log line of the `initramfs` step ("built with the kernel") are wrong for an install from the image; check that.
6. **The final review of the whole change**, by the most capable model, with the deferred items below in front of it. One round of fixes.
7. **The owner's install from a USB stick** on the computer that took 245 seconds the old way (the plan's Task 7c). This is the real measurement, and the one that covers a stick as the disc.

The plan's own "After this plan" section says what comes after.

## Deferred items for the final review

None blocks. The ledger has each with its file and line; search it for "Minor". The ones most worth a decision:

- The manual and automatic marks of 49 packages differ from an install the old way.
- `pkgsel`'s copy of four answers into the new system's debconf database is skipped.
- No test or real install covers the formats of a country other than the language's (finding 5).
- The parallel copy: a hard link between two of its four parts would become two files (the image has none such today, and nothing guards a later one); no trap stops the copies if the copying shell itself is killed; two test gaps.
- `task-laptop` is in neither pool, old way or new.
- The workflow's concurrency group cancels an old-way run when a system-image run starts on the same ref.
- A few tests that would still pass with their change removed, and a few over-long comment lines.

## What did not travel

- **The ledger's working folder** (`.superpowers/`, outside git). The copy here replaces it. To go on with the `superpowers:subagent-driven-development` skill, run its `scripts/sdd-workspace` on the plan file and copy the ledger copy into the folder it prints, as `progress.md`, before anything else. The skill then resumes and does not start the tasks again. Helper names in the ledger mean nothing on the new computer.
- **`dist/`**: the images, the package cache, the installed disks and logs. The next build makes them again. Copying `dist/cache` over saves the downloads.
- **The helper worktrees** under `.claude/worktrees/`. Everything of value in them is in the commit or in the two draft documents.
- **The installer's own BusyBox**, which the first session unpacked from the netinst's initrd to try shell code as the installer runs it. It matters only for experiments: `debian-hooks.sh` runs under BusyBox 1.37 `sh`, whose `tar` has no long options and which has no `stat`, `nproc` or `xargs`.
- **The session's memory notes.** Their content is the section "What the owner has decided".

## Housekeeping

- **On the first computer**, once the move is done: the worktrees and their branches (`worktree-agent-*`, `wip/system-image`), and under `dist/` the folders `bench/`, `install-diag-*`, `install-test-*`, `install-classic/`, `install-image-trial/` and the files `build4.iso` and `classic.iso`. All were made by the first session and none is needed again.
