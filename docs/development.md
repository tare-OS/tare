# Development

`make help` lists every target. The usual order is:

| Command | What it does | Needs |
|---|---|---|
| `make check` | Checks syntax and style | ShellCheck, shfmt, actionlint |
| `make test` | Runs the tests | `make setup`. No network and no virtual machine |
| `make packages` | Builds [Tare's packages](#tares-packages) | `make setup` |
| `make iso` | Runs the three above and builds the installer image | `make setup`, the tools of `make check`, a network |
| `make boot-test` | Starts the image and checks its first screens | `make setup`, an image |
| `make install-test` | Installs the image and starts the new system | `make setup`, an image |

`make setup` installs with apt what all but `make check` need: debhelper and the other tools that build the packages, xorriso, and QEMU. `make test` needs debhelper because it builds the packages to test them. For `make check`, `tests/install-lint-tools.sh ~/.local/bin` installs the versions the Check workflow uses.

To run one test, name it: `bash test test_debian_iso`.

The two virtual machine tests are quick only with `/dev/kvm`. Without it, QEMU emulates the processor.

## Tare's packages

Four Debian packages hold what makes an installed system Tare's. They are built from one source, [`packages`](../packages), with debhelper, and always have the same version.

| Package | What it holds |
|---|---|
| `tare-archive-keyring` | The apt source of Tare's own repository, `/etc/apt/sources.list.d/tare.sources`, and its key. Until the repository has an address and a key, the source is turned off and the package has no key |
| `tare-release` | The system's name: `/usr/lib/os-release`, the text at the console's login, dpkg's vendor and GRUB's name. With UEFI it moves GRUB to the folder `tare` of the EFI partition, once, when it is first installed |
| `tare-branding` | Tare's logos in the place of Debian's, the icon `tare-logo`, the wallpaper, and the boot screen: a Plymouth theme, `tare`, which is made on the computer |
| `tare-desktop-settings` | GNOME's defaults, also at the login screen, Bash's history and prompt, GRUB's hidden menu, [the theme service](theme-service.md), and [the desktop setup](desktop-setup.md), `/usr/share/tare/install.sh`. Its script makes the settings that depend on what is installed: the dock, the icons, the accent rules for GTK 3 apps and LibreOffice's launcher |

`make packages` builds them in `dist/packages`, with the version `0~dev`. `make packages TARE_VERSION=0.1.0` gives them another. [`packages/build.sh`](../packages/build.sh) does the work.

The repository's address and Debian's codename are written in one file, [`packages/repository.conf`](../packages/repository.conf).

The image has the four in `/tare/packages`, each under its name alone, such as `tare-release.deb`. An install from the network fetches them under those names from beside the answers.

Their tests install them in a folder made for the test, never in your system: `bash test test_packages_release`, and the other tests named `test_packages_`.

## Build the image

`make iso` builds the packages and then the image, as a release does. It leaves in `dist`:

- `tare-amd64.iso` and its checksum, `tare-amd64.iso.sha256`.
- `tare-amd64.sizes.txt`, a report of what takes the image's room: its parts, and its 30 largest packages, each with the packages on the image that depend on it or recommend it.

It downloads Debian's stable netinst image, testing's packages (about 1.5 GB, with apt's own checks against Debian's signed index), and the desktop setup's own downloads (some 3 MB).

The netinst image and the packages are kept in `dist/cache` for the next build. A build uses what still matches Debian's signed checksums and downloads the rest, so the image is the same as one built without the cache.

| | |
|---|---|
| `make iso CACHE=` | Downloads everything again |
| `TARE_NETINST=FILE make iso` | Uses a netinst image you already have. It must still match Debian's signed checksums |
| `TARE_DEBIAN_KEYRING=FILE make iso` | Uses another Debian archive keyring than the one from `debian-archive-keyring` |
| `TARE_CACHE=DIR` | Names the cache when you run `installers/build-debian-iso.sh` on its own. A release's build has no cache |

## Test that it starts

`make boot-test` ([`boot-test.sh`](../installers/boot-test.sh)) starts the image in a virtual machine with no disk and no network, once with UEFI and once with a BIOS. It waits for the boot menu, presses Enter on **Install Tare**, and waits for the installer's first screen. It checks both screens for the resolution the image asks for, Tare's brass and the dark ground.

The pictures of the four screens go to `dist/boot-test`. With `/dev/kvm` it takes a minute or two. `make boot-test FIRMWARE=bios` tries only the BIOS, the quicker of the two. It installs nothing.

## Test the install

`make install-test` ([`install-test.sh`](../installers/install-test.sh)) installs the image in a virtual machine with nobody at it, starts the system it made, and checks that it is Tare's. With `/dev/kvm` it takes some five and a half minutes: about two and a half for Debian's packages, and under one for Tare's packages and the desktop setup.

Its files go to `dist/install-test`: the disk, the installer's log, the desktop setup's log from the new system, and the pictures. `bios-checks.log` (or `uefi-` or `secureboot-`) starts with the image's SHA-256 and has every command the test asked of the new system with its answer, and the test's last lines. With UEFI there is also a log of where the test found GRUB.

### Options

| | |
|---|---|
| `FIRMWARE=uefi` | Installs with UEFI. The default is a BIOS |
| `FIRMWARE=secureboot` | Installs with UEFI and Secure Boot on, and [tries GRUB under Tare's name](#secure-boot) |
| `FILES=tree` | Uses this tree's `debian-preseed.cfg`, `debian-hooks.sh`, `debian-late.sh` and `install.sh`, and Tare's packages built from this tree, instead of the image's |
| `SAVE=STEP` | Stops just before a step of `debian-hooks.sh`, saves the machine and ends. The steps are `connect`, `network`, `packages` and `late` |
| `FROM=STEP` | Starts from the machine saved before that step, in seconds, and goes on to the end |
| `TARE_TEST_NIC=1` | Gives the machine a network card. It has none otherwise, as the image needs none |

With `FILES=tree` you can try a change to those four files or to Tare's packages without building the image again. `make iso` is then only for a change to the rest of the image, such as Debian's packages.

To try a change to `debian-late.sh` or `install.sh` without waiting for the packages each time, save the machine once and start from there:

```bash
make install-test SAVE=late
make install-test FROM=late FILES=tree
```

A saved machine keeps the answers it was saved with, because the installer has read them by then.

### How it works

The machine starts the image's own kernel and graphical installer, with a few files added for the test alone:

- Answers to what the installer still asks: English in Portugal, a user `tare` with that password, and the whole disk.
- The installer's log on the machine's serial port, which names each step of `debian-hooks.sh` as it starts and ends.

The test follows that log instead of waiting on the clock. It names each stage as it starts, and ends when the installer restarts the machine. It stops early, with a picture of the screen, when a step fails, or when the log and the screen have had nothing new for five minutes. That means the installer asked something the answers do not have.

It then starts the new system from the disk. Through QEMU's guest agent, which the installer puts in a system installed in QEMU, it checks that the system came up to its login screen, with the test's user and no failed unit.

The disk is written without waiting for it to reach the real one, which is faster and safe only for a test.

### What it checks

The test asks the new system whether it is Tare's:

- Its name, the logos, GRUB's menu and the boot screen.
- The wallpaper in both styles and the lock screen's picture. GNOME's image library has to read each file.
- Tare's four packages, all set up, with none half installed.
- The desktop setup's log: the last of its seven steps ran, and it ended well.
- The desktop's settings as the first account gets them: the dock, the icons, the accent rules for GTK 3 apps, LibreOffice's launcher and the theme service.

A script of Tare's packages ends without an error when a part of it fails, and says one line. So the test also looks for those lines in the installer's log and in apt's.

With UEFI, GRUB has to be in the folder `tare` of the EFI partition, with Debian's folder gone, and the firmware has to have started the system from Tare's entry, the first in its order.

The test asks everything, and then names all that is wrong, each with what it found.

### Secure Boot

`make install-test FIRMWARE=secureboot` installs with Secure Boot on. It needs OVMF's firmware that has Secure Boot, with Microsoft's keys, which `make setup` installs. `TARE_OVMF_CODE` and `TARE_OVMF_VARS` name its two files when they are elsewhere.

The new system has to say that Secure Boot is on. The test then restarts it, sets up GRUB's package again, as an update of it does, and restarts it once more. Each time the system has to reach its login screen with Secure Boot on, started from Tare's entry, with no folder of Debian's on the EFI partition.

This shows that Debian's signed boot loader works from Tare's folder. `secureboot-grub.log` has what the test ran and found, and two more pictures show the screens after the restarts.

QEMU starts the installer's kernel itself, and not through Debian's signed loader. For the installer alone, the firmware is told to start it as it is. The new system starts from its disk, where every part is checked.

## Test on GitHub

The **Image** workflow builds the image of a branch and checks that it starts, as `make boot-test` does. It does not run `make install-test`. Run it by hand from the Actions tab. It keeps the pictures, the report and the image as the run's artifacts.

## Releases

Releases use [gh-release-flow](https://github.com/mordilloSan/gh-release-flow). `gh release-flow setup-make` installs its `make` targets for your user. Release branches are named `dev/v*`.

1. Start the release branch. This shows the latest tag and asks for the version, or takes it as `VERSION=v1.7.0`:

   ```bash
   make start-dev
   ```

2. Commit your changes, then open the pull request:

   ```bash
   make open-pr
   ```

3. Run the **Image** workflow on the branch and look at the pictures. Every build takes that day's Debian testing, so an image can fail, or outgrow the 2 GiB GitHub takes, with no change here.

4. Merge the pull request:

   ```bash
   make merge-release
   ```

`make rf-version` shows the installed gh-release-flow, and `make rf-upgrade` upgrades it.

### What merging does

Merging creates the tag and publishes six files:

- `tare-amd64.iso` and `tare-amd64.iso.sha256`.
- For an install from the network: `debian-preseed.cfg`, `debian-hooks.sh`, `debian-late.sh` and `install.sh`.

A release is published only when the pull request's Check workflow passed, and the image was built and showed its menu and installer.

When the image fails after the merge, nothing is published. If the cause was a passing one, such as a mirror, run the failed job again. Otherwise fix it on a new release branch.
