# Development

`make help` lists every target. The usual order is:

| Command | What it does | Needs |
|---|---|---|
| `make check` | Checks syntax and style | ShellCheck, shfmt, actionlint |
| `make test` | Runs the tests | No network and no virtual machine |
| `make iso` | Runs the two above and builds the installer image | `make setup`, the tools of `make check`, a network |
| `make boot-test` | Starts the image and checks its first screens | `make setup`, an image |
| `make install-test` | Installs the image and starts the new system | `make setup`, an image |

`make setup` installs with apt what the last three need, QEMU and xorriso among them. For `make check`, `tests/install-lint-tools.sh ~/.local/bin` installs the versions the Check workflow uses.

To run one test, name it: `bash test test_debian_iso`.

The two virtual machine tests are quick only with `/dev/kvm`. Without it, QEMU emulates the processor.

## Build the image

`make iso` builds the image as a release does. It leaves in `dist`:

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

`make install-test` ([`install-test.sh`](../installers/install-test.sh)) installs the image in a virtual machine with nobody at it, and then starts the system it made. With `/dev/kvm` it takes some five minutes: two for the packages and one and a half for the desktop setup.

Its files go to `dist/install-test`: the disk, the installer's log, the desktop setup's log from the new system, and the pictures.

### Options

| | |
|---|---|
| `FIRMWARE=uefi` | Installs with UEFI. The default is a BIOS |
| `FILES=tree` | Uses this tree's `debian-preseed.cfg`, `debian-hooks.sh`, `debian-late.sh` and `install.sh` instead of the image's |
| `SAVE=STEP` | Stops just before a step of `debian-hooks.sh`, saves the machine and ends. The steps are `connect`, `network`, `packages` and `late` |
| `FROM=STEP` | Starts from the machine saved before that step, in seconds, and goes on to the end |
| `TARE_TEST_NIC=1` | Gives the machine a network card. It has none otherwise, as the image needs none |

With `FILES=tree` you can try a change to those four files without building the image again. `make iso` is then only for a change to what is on the image itself, such as its packages.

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
