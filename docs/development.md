# Development

`make help` lists every target. The usual order is:

| Command | What it does | Needs |
|---|---|---|
| `make check` | Checks syntax and style | `curl`, and a network the first time |
| `make test` | Runs the tests | `make setup`. No network and no virtual machine |
| `make packages` | Builds [Tare's packages](#tares-packages) | `make setup` |
| `make iso` | Runs the three above and builds the installer image | `make setup`, a network |
| `make boot-test` | Starts the image and checks its first screens | `make setup`, an image |
| `make install-test` | Installs the image and starts the new system | `make setup`, an image |

`make setup` installs with apt what all but `make check` need: debhelper and the other tools that build the packages, xorriso, QEMU, and `mmdebstrap`, `squashfs-tools-ng` and `uidmap` for [the system image](installer.md#the-system-as-one-file), and then what the builds of [Tare Store](#tare-store), [the icon service](icon-service.md) and [`tare-sources`](#tare-sources) need, which Debian testing alone has. `make test` needs debhelper because it builds the packages to test them. `make check` downloads ShellCheck, shfmt and actionlint by itself to `dist/cache/lint-tools`, at the versions the Check workflow uses. It does not use installed ones, whose versions may differ. The versions and their checksums are in [`tests/install-lint-tools.sh`](../tests/install-lint-tools.sh), and `make check` downloads the tools again when that file changes.

### On a computer that is not Debian testing

`make packages`, and so `make iso` and `make iso-system`, also work on a computer that is not Debian testing, such as Ubuntu or Debian stable. There the packages are not built with the computer's own tools: [`packages/debian-testing.sh`](../packages/debian-testing.sh) has `mmdebstrap` make a folder of Debian testing, without root, puts this tree in it as it is, uncommitted changes too, and runs `make packages` there. Two things make that necessary. Tare Store and Git Accounts are compiled against libraries that only Debian testing has. And another system's debhelper writes other install scripts into every package: Ubuntu's, from 13.31, switches a package's user services on only where dpkg works on the running system, and Debian stable's makes each such package depend on `init-system-helpers`.

The folder is made anew each time, which takes about two minutes and needs a network. `make` takes a computer for Debian testing where `/etc/os-release` names Debian and no release number, which Debian stable has. `make packages DEBIAN_FOLDER=1` builds in the folder on Debian testing too, and `DEBIAN_FOLDER=` never does. `make setup` still installs what the folder needs: `mmdebstrap`, `uidmap` and Debian's archive keyring.

For the same reason of debhelper, two tests cannot see on such a computer what they ask of the packages' user services: `test_packages_icons` and `test_packages_settings_files` then leave those checks out and say so in one line. They run in full on Debian testing, and so in the Check workflow's container.

The tests run side by side, as many at a time as the computer has processors, and each says its line as it ends. `TARE_TEST_JOBS=4 make test` runs four at a time, and `TARE_TEST_JOBS=1` one after another. Tare's packages are built once for all of them, by the first test that needs them.

To run one test, name it: `bash test test_debian_iso`. The tests of the image's build are that one and those named `test_debian_iso_`, and those of `make install-test` are `test_debian_trial` and those named `test_debian_trial_`. Several names run several tests.

The two virtual machine tests are quick only with `/dev/kvm`. Without it, QEMU emulates the processor.

## Tare's packages

Fourteen Debian packages hold what makes an installed system Tare's. Ten are built from one source, [`packages`](../packages), with debhelper. The first four always have the same version, Tare's. Five of those ten are each a release of a project of its own, and have that release's version before Tare's, as in `1.1.3+tare0.1.0`. The tenth is [actionlint](#actionlint), which is another project's. The other four are compiled: [the icon service](icon-service.md), from Tare Theme's release, [`tare-sources`](#tare-sources), from its folder in `packages`, and [Tare Store](#tare-store) and [Git Accounts](#git-accounts), each a release of its own project too.

A fifteenth package, [`tare-nvidia-driver`](#nvidias-driver), is built from that one source as well. It is in Tare's repository and on no computer until someone installs it.

| Package | What it holds |
|---|---|
| `tare-archive-keyring` | The apt source of Tare's own repository, `/etc/apt/sources.list.d/tare.sources`, and its key. Built with a placeholder for the address, or with no key, the source is turned off and the package has no key |
| `tare-release` | The system's name: `/usr/lib/os-release`, the text at the console's login, dpkg's vendor and GRUB's name, and the picture of new accounts. With UEFI it moves GRUB to the folder `tare` of the EFI partition, once, when it is first installed |
| `tare-branding` | Tare's logos in the place of Debian's, the icon `tare-logo`, the mark as text for fastfetch, the wallpaper, and the boot screen: a Plymouth theme, `tare`, which is made on the computer, with a hook that puts its font in the initramfs |
| `tare-desktop-settings` | GNOME's defaults, also at the login screen, Bash's history and prompt, GRUB's hidden menu, [the theme service](theme-service.md), [True USB Write Progress](#true-usb-write-progress) for new accounts, and [the desktop setup](desktop-setup.md), `/usr/share/tare/install.sh`. Its script makes the settings that depend on what is installed: the dock, the icons, the accent rules for GTK 3 apps and LibreOffice's launcher. It recommends the six below, `tare-git-accounts` and `actionlint`, so that an upgrade brings them to a computer that does not have them yet |
| `gnome-shell-extension-tare-dock` | [Tare Dock](https://github.com/tare-OS/tare-dock), in `/usr/share/gnome-shell/extensions`, with its settings schema compiled |
| `gnome-shell-extension-tare-topbar` | [Tare Topbar](https://github.com/tare-OS/tare-topbar), in the same way |
| `gnome-shell-extension-tare-task-switcher` | [Tare Task Switcher](https://github.com/tare-OS/tare-task-switcher), in the same way |
| `gnome-shell-extension-tare-tiling` | [Tare Tiling](https://github.com/tare-OS/tare-tiling), in the same way |
| `tare-theme` | [Tare Theme](https://github.com/tare-OS/tare-theme), Tare's icons and pointer. It makes the folder icons from the Adwaita that is installed, in each accent's colour, and again whenever Adwaita changes |
| `tare-icons` | [The icon service](icon-service.md) of Tare Theme, which gives the icons of installed apps that the theme does not draw its colours |
| `tare-sources` | [The command that manages the computer's apt sources](#tare-sources), `tare-sources`, its polkit actions, and the sources that Tare predefines, with their makers' keys |
| `tare-store` | [Tare Store](https://github.com/tare-OS/tare-store), the app store, for Debian packages, Flatpak apps and firmware. It takes the place of Debian's GNOME Software, whose five packages it replaces and whose names it provides |
| `tare-git-accounts` | [Git Accounts](https://github.com/tare-OS/tare-git-accounts), the app that signs you in to GitHub and sets git and `gh` up to use the account, with its icon in the top bar. It depends on `git` and `gh` |
| `actionlint` | [actionlint](https://github.com/rhysd/actionlint), which checks the workflow files of GitHub Actions. Debian does not have it |
| `tare-nvidia-driver` | Nothing but a script: it depends on NVIDIA's driver and the kernel's headers, and has the firmware enrol the driver's key where [Secure Boot is on](#nvidias-driver). Not installed by the installer |

`make packages` builds them in `dist/packages`. On a release branch, such as `dev/v0.4.0`, their version is `0.4.0~dev`, which apt sorts after the last release and before 0.4.0: a system installed from such a build keeps its packages until 0.4.0 is out. On any other branch it is `0~dev`, older than every release, so the first update of such a system brings the last release's packages. `make packages TARE_VERSION=0.1.0` gives them another version. Two builds of one branch have the same version, so apt does not update from one to the other. [`packages/build.sh`](../packages/build.sh) builds the first nine, actionlint and `tare-nvidia-driver`, [`packages/icons.sh`](../packages/icons.sh) the icon service, [`packages/tare-sources.sh`](../packages/tare-sources.sh) `tare-sources`, [`packages/store.sh`](../packages/store.sh) the store, and [`packages/git-accounts.sh`](../packages/git-accounts.sh) Git Accounts.

The repository's address and the name of its suite are written in one file, [`packages/repository.conf`](../packages/repository.conf). Debian's codename is written nowhere: a computer has it [from Debian](installer.md#always-testing).

### The dock, the top bar, the task switcher, the window tiling and the theme

[`packages/sources.conf`](../packages/sources.conf) names the release each of the five is made from: its version, and the SHA-256 of its archive. A build downloads the five archives from their projects' releases on GitHub, over HTTPS, and stops at one with another checksum. `make packages` keeps them in `dist/cache/sources`, each under a name with its version, so it downloads each only once. `TARE_SOURCES=DIR` names another folder for `packages/build.sh`.

The build also checks that each zip is the extension and the version it is taken for, and compiles its settings schema, with the defaults that come beside it. Each package depends on the oldest GNOME Shell its extension lists, and on no newest one: GNOME switches an extension off by itself where it does not list the running version. So the image's build stops while Debian testing has a GNOME Shell that the dock, the top bar, the task switcher or the window tiling does not list.

To move to a newer dock, top bar, task switcher, window tiling or theme:

1. Release it in its own repository.
2. Run `make pins`. It writes, for each of the five, for True USB Write Progress, for the store, for Git Accounts and for actionlint, the version of its latest release and that archive's checksum in `packages/sources.conf`, and says what it changed. It needs a network.
3. Run `make test` and `make packages`, and try it with `make iso` and `make install-test`.

The checksum is the one GitHub gives for the release's archive, so [`packages/pins.sh`](../packages/pins.sh) downloads no archive but [that of True USB Write Progress](#true-usb-write-progress): the build does, and checks it. A prerelease is never taken. The script stops, and changes nothing, when the pinned version has another checksum at GitHub than the pinned one.

Every release of Tare takes the latest five, the latest True USB Write Progress, the latest store, the latest Git Accounts and the latest actionlint. On a pull request from a release branch, the Check workflow runs `packages/pins.sh check`, which fails while one of the pins is an older release. It runs when the branch is pushed: a dock, top bar, task switcher, window tiling, True USB Write Progress, theme or store released after the last push is not seen until the next one.

Each package has its project's `LICENSE` in its folder of `/usr/share/doc`, compressed where it is long, with its `NOTICE` where it has one, and [`packages/debian/copyright`](../packages/debian/copyright) has a part for each project and for the work of others in it. A release that brings in another project's work needs its part there too.

The tests make small stand-ins for the archives, so they download nothing.

### True USB Write Progress

[True USB Write Progress](https://github.com/ktauchathuranga/true-usb-progress) is another project's extension. `packages/sources.conf` pins its release with the others, and `packages/build.sh` downloads and checks its zip as it does the dock's. It has no package: `tare-desktop-settings` holds it in `/etc/skel/.local/share/gnome-shell/extensions`, so each new account gets a copy, and `install.sh` gives one to the accounts that are there. GNOME updates it there from extensions.gnome.org, so the pin is only the version an account starts with. [The design](tiling-assistant-design.md), made for Tiling Assistant, says why.

Tiling Assistant and Coverflow Alt-Tab were with it until Tare 0.4.0, when Tare Tiling and Tare Task Switcher took their places. dpkg keeps the files of `/etc` that a package no longer has, so [`tare-desktop-settings.conffiles`](../packages/debian/tare-desktop-settings.conffiles) lists those of both for it to remove: without that, a new account on an updated computer would still get them.

True USB Write Progress is taken from extensions.gnome.org, which gives no checksum. So `make pins` downloads a newer version of it once, over HTTPS, and pins the SHA-256 of what it got. `make pins` and the check take its latest version for the GNOME Shell that `shell_version` in `packages/sources.conf` names, since a version can be for one GNOME alone. When Debian testing has a new GNOME, the image's build says when it is not for it. Once True USB Write Progress has a version for that GNOME, set `shell_version` to it and run `make pins`.

### Tare Store

`tare-store` is made from the source archive of a [Tare Store](https://github.com/tare-OS/tare-store) release, `tare-store-VERSION.tar.xz`, which `packages/sources.conf` pins as it pins the others, and which `make pins` moves with them. [`packages/store.sh`](../packages/store.sh) builds it, with the Debian packaging that is in the archive, `build-aux/debian`. Tare has no packaging of its own for it: what the package holds, depends on and replaces is the store's to say.

The store is a program in C, so its package differs from the nine that are only packed:

- **It is built on Debian testing alone.** It is linked to the libraries of the system that builds it, and only testing has them in the versions it needs. `make setup` installs what the build needs: it unpacks the pinned source and has apt read the packaging's own list (`packages/store.sh unpack DIR`, then `apt-get build-dep DIR`), so no list of them is kept here. A build without one of them stops and names it.
- **It is for one architecture.** Its file is `tare-store_VERSION_amd64.deb`.
- **Every release of Tare builds it again**, against the libraries testing has that day. Its version is the store's and then Tare's, `1:1.0.2+tare0.1.1`, so apt takes the new build even when the store itself has not changed. The `1:` is the store's own: Debian's `gnome-core` asks for `gnome-software` 51 or newer, which `tare-store` provides with its version.

Between two releases of Tare nothing builds it again. When Debian testing moves to a library that the installed store was not built against, apt holds that library back, or offers to remove the store, until a release of Tare brings a new build.

The build stops unless the archive has the pinned checksum, is the pinned version by its own `meson.build`, and makes one package, `tare-store`.

On GitHub the store is compiled in a job of its own, [`store.yml`](../.github/workflows/store.yml), in a container of Debian testing: the runners are Ubuntu, which cannot build it. The job can only read. The Check workflow calls it for every pull request, and checks the package with lintian; the Image and Release workflows call it and hand its package to the job that builds the image. The same job compiles [Git Accounts](#git-accounts), [the icon service](icon-service.md#how-the-package-is-built) and [`tare-sources`](#tare-sources).

The image's build reads what the store, Git Accounts, the icon service and `tare-sources` depend on from the packages themselves, and puts those packages on the image.

The tests make a stand-in for the store's archive too, with nothing to compile: `bash test test_packages_store`.

### actionlint

`actionlint` is the program that [its project](https://github.com/rhysd/actionlint) releases for Linux on amd64, with its manual page and its licence. Nothing is compiled: `packages/build.sh` takes the archive that `packages/sources.conf` pins and stops at one with another checksum, and `make pins` moves the pin to the latest release. A newer actionlint comes to computers with the next release of Tare.

Its version is actionlint's and then Tare's, after a `~`: `1.7.12~tare0.3.0`. That is below `1.7.12-1`, so if Debian ever has the package, an upgrade installs Debian's in its place. The package recommends ShellCheck, which actionlint runs on the scripts in a workflow.

The program has the libraries it is made with in it, and `packages/debian/copyright` names their licences. A release that brings in another library needs it there too: `go version -m /usr/bin/actionlint` lists them.

`make check` does not use this package. It has a copy of its own, which `tests/install-lint-tools.sh` pins.

### NVIDIA's driver

`tare-nvidia-driver` is how NVIDIA's driver is installed on Tare: from [its page in Tare Store](#the-drivers-entry-in-tare-store), or with `sudo apt install tare-nvidia-driver`. It has no driver in it. It depends on `nvidia-open`, from [NVIDIA's repository](desktop-setup.md#cuda-and-nvidias-driver), on `linux-headers-amd64`, which the driver needs to be built and does not ask for itself, and on `openssl`, which DKMS makes its key with and does not ask for either. It is for amd64 alone, as that repository is.

Each time it is installed or updated, it writes `/run/reboot-required`, with its name in `/run/reboot-required.pkgs`. The driver starts only after a restart, and that file is what apt's PackageKit tells Tare Store from.

With Secure Boot on, the kernel loads the driver only when the firmware knows the key it is signed with. DKMS builds the driver on the computer and signs it with a key it makes there, `/var/lib/dkms/mok.pub`, and tells the firmware nothing. The firmware takes a key only from someone at the computer: `mokutil` hands it over with a code, and the next start shows a blue screen of the boot loader, which enrols the key once the same code is typed there. On Tare three things hand it over:

- **The installer**, on a computer with a graphics card of NVIDIA's, so that the restart at the end of the install is the one that enrols the key: [The key of NVIDIA's driver](installer.md#the-key-of-nvidias-driver).
- **Tare Store**, with **Enable** on the driver's page. That is [the store's own code](https://github.com/tare-OS/tare-store). It looks at `/var/lib/dkms/mok.pub` with `mokutil`, which is why the key is at that path and no other.
- **The package**, when it is set up again: `sudo dpkg-reconfigure tare-nvidia-driver`.

Each makes a code of four digits, 1 to 9, as Fedora's Software does: the blue screen reads every keyboard as an American one, and those keys are where they are on all of them. Each also tells that screen to wait for someone (`mokutil --timeout -1`). Left alone, it goes after ten seconds and the request goes with it, and so it does when **Continue boot**, its first line, is chosen.

The package's part is [`packages/nvidia/dkms-key`](../packages/nvidia/dkms-key):

- **Installing or updating asks nothing.** Where Secure Boot is on and the firmware does not know the key, one line says so, with the two ways to have it asked for. apt shows that line in a terminal. In Tare Store nobody sees it: the driver's page is where the store says it.
- **The key is made where it is missing**, with `dkms generate_mok`. DKMS makes it as it builds its first module, and builds none where the kernel's headers are another kernel's. A key that the installer made is the one DKMS signs with: it makes one only where there is none.
- **`dpkg-reconfigure` shows the code** as a note of debconf's, with what to choose on the blue screen, and debconf does not keep it. Where debconf shows nothing, as without a terminal, the firmware is not asked: nobody would have the code.
- **A key that waits for the next start already** is left waiting. One line says that its code is the one that was shown, and that **Continue boot** drops the request, after which the command asks anew.
- **The package is set up whatever happens to the key.** Without Secure Boot it looks no further.
- **Removing it** leaves the driver installed.

`bash test test_packages_nvidia_driver` tries the package with stand-ins for `mokutil`, `dkms` and debconf, and `bash test test_debian_install` the installer's step with stand-ins for the installer. [`make install-test FIRMWARE=secureboot NVIDIA=1`](#secure-boot) tries the installer's step for real, in a virtual machine, to the key enrolled in the new system. Not tried: the package installed by apt or by Tare Store on a computer with Secure Boot, and the driver itself, which needs an NVIDIA card.

#### The driver's entry in Tare Store

The store lists no app without a catalogue, and neither NVIDIA's repository nor Tare's has one. So `tare-sources` brings one, [`nvidia.catalog`](../packages/tare-sources/data/sources/nvidia.catalog), with NVIDIA's source. It is in `/usr/share/swcatalog` from the moment the source is, and `tare-sources remove nvidia` takes both away. What is its own:

- **Its origin is `tare`**, since the package comes from Tare's repository and not from NVIDIA's. It is no address, as the other catalogues have: [`packages/repository.conf`](../packages/repository.conf) is the one place with that, and the store takes the source it shows from the package.
- **The value `GnomeSoftware::requires-dkms-key`** is what has the store look at the driver's key and offer **Enable**.
- **The cards it is for** are in the summary, for people, and as `modalias`, for programs: NVIDIA's chips from number 1E00 on, which is where the GTX 16 and RTX 20 series begin. Tare Store does not read those yet, and shows the driver on every computer.
- **The icon is Tare's own drawing**, a graphics card: NVIDIA's logo is its trademark. The PNG is made from [`graphics-card.svg`](../packages/tare-sources/data/graphics-card.svg), which has the command in it.

### Git Accounts

`tare-git-accounts` is made as `tare-store` is, from the source archive of a [Git Accounts](https://github.com/tare-OS/tare-git-accounts) release, `tare-git-accounts-VERSION.tar.xz`, with the Debian packaging that is in the archive. `packages/sources.conf` pins it as `git_accounts`, and `make pins` moves it with the others. [`packages/git-accounts.sh`](../packages/git-accounts.sh) builds it: it runs `packages/store.sh` for this project, so the same checks stop a build.

What is said of [the store's package](#tare-store) holds for it: it is built on Debian testing alone, for one architecture, and again with every release of Tare. Its version is that of Git Accounts and then Tare's, `1.0.0+tare0.3.0`, with no epoch. Its build runs the app's own tests, which need no network.

The tests make a stand-in for its archive: `bash test test_packages_git_accounts`.

### tare-sources

`tare-sources` is a program in C. Its source is in [`packages/tare-sources`](../packages/tare-sources), with its own Debian packaging, and [`packages/tare-sources.sh`](../packages/tare-sources.sh) builds it. It has Tare's version. Like the store, it is built on Debian testing alone, for one architecture, and every release of Tare builds it again. `make setup` installs what the build needs.

The repository has no signing keys. [`packages/tare-sources/data/keys`](../packages/tare-sources/data/keys) names, for each predefined source, the fingerprint of its key and the address where its maker publishes it. When the package is built, [`make-definitions.sh OUT_DIR`](../packages/tare-sources/make-definitions.sh) downloads each key and keeps only the key with that fingerprint. So the package build needs a network, `curl` and `gpg`. It stops when a maker's file no longer holds that key.

To add a source that Tare predefines, here `NAME`:

1. Write `packages/tare-sources/data/sources/NAME.sources`, with the field `X-Tare-Name` and no `Signed-By`. Beside it, if the source needs them, put `NAME.pref` and a folder `NAME.catalog`.
2. Add the line `NAME FINGERPRINT ADDRESS` to `packages/tare-sources/data/keys`. `ADDRESS` is the `https` address of the maker's key file.
3. Name each new file in the lists of [`packages/tare-sources/meson.build`](../packages/tare-sources/meson.build): the `.sources` file, and the `.pref` and each file of the catalog if there are any.
4. Change the tests, which hold the list a second time on purpose:
   - in [`packages/tare-sources/tests/test-list.c`](../packages/tare-sources/tests/test-list.c), add a whole row to `predefined`, in the order of the names: `name`, `title`, `uri`, `host`, `suite`, `component`, `fingerprint` and `key_file`. `key_file` is the old key file, and `NULL` for a source that the old installers never wrote;
   - in [`packages/tare-sources/tests/test-commands.c`](../packages/tare-sources/tests/test-commands.c), change the number of sources in `/commands/enable-all`;
   - in [`tests/packages.sh`](../tests/packages.sh), add the names to `test_packages_sources`.

To run the C tests by hand, make the folder of definitions once, and give its full path to meson:

```sh
packages/tare-sources/make-definitions.sh "$PWD/dist/definitions"
meson setup dist/sources-build packages/tare-sources -Ddefinitions="$PWD/dist/definitions"
meson test -C dist/sources-build
```

The tests of the package make stand-ins for the keys, and compile nothing: `bash test test_packages_sources`.

#### Using tare-sources

`man tare-sources` describes every command, what it refuses and the files it uses. A source's `NAME` is the one that `list` shows.

| Command | What it does | Example |
|---|---|---|
| `list` | Shows the sources on the computer, and Tare's that are not on it | `tare-sources list` |
| `check` | Reads a maker's line, block or address from standard input, and prints the source in the form `add` takes. Changes nothing | `echo 'deb https://example.com/apt stable main' \| tare-sources check --key example.asc >example.sources` |
| `enable` | Turns the named sources on, first adding one of Tare's that is not on the computer, and updates the package lists. `--all` means all of Tare's | `sudo tare-sources enable docker` |
| `disable` | Turns sources off and keeps their files | `sudo tare-sources disable docker` |
| `add` | Adds a source from what `check` printed, once apt can download from it | `sudo tare-sources add example <example.sources` |
| `remove` | Deletes a source | `sudo tare-sources remove docker` |
| `refresh` | Brings Tare's sources on the computer up to date with the package, which runs it itself | `sudo tare-sources refresh` |

`list` and `check` need no password. The others need an administrator. With `pkexec`, in a session at the computer, one password is remembered for a few minutes for `enable`, `disable` and `remove`, and `add` asks every time.

Every command but `refresh` takes `--json`, which prints the result, or the failure with a code such as `unknown-name`, as one line on standard output.

The exit status is 0 when it is done, 1 when it failed and 2 when the command line was wrong.

### On the image

The image has the fourteen in `/tare/packages`, each under its name alone, such as `tare-release.deb`. An install from the network fetches them under those names from beside the answers.

Their tests install them in a folder made for the test, never in your system: `bash test test_packages_release`, and the other tests named `test_packages_`.

## Build the image

`make iso` builds the packages and then the image, as a release does. It leaves in `dist`:

- `tare-amd64.iso` and its checksum, `tare-amd64.iso.sha256`.
- `tare-amd64.sizes.txt`, a report of what takes the image's room: its parts, and its 30 largest packages, each with the packages on the image that depend on it or recommend it.

It downloads Debian's stable netinst image, testing's packages (about 1.5 GB, with apt's own checks against Debian's signed index), and the desktop setup's own downloads, which are small. The packages' build, which comes first, downloads the dock, the top bar, the task switcher, the window tiling, the theme and the store's source.

The netinst image and the packages are kept in `dist/cache` for the next build. A build uses what still matches Debian's signed checksums and downloads the rest, so the image is the same as one built without the cache.

| | |
|---|---|
| `make iso-system` | Also puts [the system on the image as one file](installer.md#the-system-as-one-file) |
| `make iso-untested`, `make iso-system-untested` | Build the same two images without `make test` first. For a computer where the tests do not pass, such as Debian stable: they ask for the debhelper of Debian testing. `make check` still runs, and the Check workflow runs the tests |
| `make iso CACHE=` | Downloads everything again |
| `TARE_NETINST=FILE make iso` | Uses a netinst image you already have. It must still match Debian's signed checksums |
| `TARE_DEBIAN_KEYRING=FILE make iso` | Uses another Debian archive keyring than the one from `debian-archive-keyring` |
| `TARE_CACHE=DIR` | Names the cache when you run `installers/build-debian-iso.sh` on its own. A release's build has no cache |

The system image takes longer to build, since a whole system is installed and compressed. It is made without root, by `mmdebstrap` in a user namespace, so your user needs a range of IDs in `/etc/subuid`. Its root folder takes several GiB in `TMPDIR`, or in `/var/tmp` without one. A `TMPDIR` of your own has to be open to every user, as `/tmp` is.

`make clean` removes the image, the packages and the files of the two tests below, with any machine state `make install-test` saved. It keeps `dist/cache`. To remove the downloads too, delete that folder.

## Test that it starts

`make boot-test` ([`boot-test.sh`](../installers/boot-test.sh)) starts the image in a virtual machine with no disk and no network, once with UEFI and once with a BIOS. It waits for the boot menu, presses Enter on **Install Tare**, and waits for the installer's first screen. It checks both screens for the resolution the image asks for, Tare's brass and the dark ground.

The pictures of the four screens go to `dist/boot-test`. With `/dev/kvm` it takes a minute or two. `make boot-test FIRMWARE=bios` tries only the BIOS, the quicker of the two. It installs nothing.

## Test the install

`make install-test` ([`install-test.sh`](../installers/install-test.sh)) installs the image in a virtual machine with nobody at it, starts the system it made, and checks that it is Tare's. With `/dev/kvm` it takes some five and a half minutes: about two and a half for Debian's packages, and under one for Tare's packages and the desktop setup.

Its files go to `dist/install-test`: the disk, the installer's log, the desktop setup's log from the new system, and the pictures. `bios-checks.log` (or `uefi-` or `secureboot-`) starts with the image's SHA-256 and has every command the test asked of the new system with its answer, how long the install took from the end of partitioning to the restart, and the test's last lines. Five more files, `bios-packages.txt`, `bios-manual.txt`, `bios-caps.txt`, `bios-verify.txt` and `bios-etc.txt`, list the new system's packages, those marked as installed by hand, the programs with capabilities, the installed files that `dpkg --verify` finds changed and the files of `/etc` with their checksums, so that two installs can be compared. Some files of `/etc` are each computer's own, such as its name and its keys, and always differ. With UEFI there is also a log of where the test found GRUB. The test also fails when the logs say that a script of Tare's packages, or a part of the installer's `/usr/lib/post-base-installer.d`, failed.

### Options

| | |
|---|---|
| `FIRMWARE=uefi` | Installs with UEFI. The default is a BIOS |
| `FIRMWARE=secureboot` | Installs with UEFI and Secure Boot on, and [tries GRUB under Tare's name](#secure-boot) |
| `FILES=tree` | Uses this tree's `debian-preseed.cfg`, `debian-hooks.sh`, `debian-late.sh` and `install.sh`, and Tare's packages built from this tree, instead of the image's. On an image with [the system on it](installer.md#the-system-as-one-file) the packages stay the image's, which that system has installed already |
| `SAVE=STEP` | Stops just before a step of `debian-hooks.sh`, saves the machine and ends. The steps are `connect`, `network`, `packages` and `late` |
| `FROM=STEP` | Starts from the machine saved before that step, in seconds, and goes on to the end |
| `NVIDIA=1` | Tells the installer that the computer has a graphics card of NVIDIA's, which a virtual machine has not. With `FIRMWARE=secureboot` the test then [enrols the key of NVIDIA's driver](#secure-boot) as someone at the computer would. The script's own name for it is `TARE_TEST_NVIDIA` |
| `TEST_LANGUAGE=pt` | Installs in Portuguese instead of English, and checks the new system's locale and the language's packages. The script's own name for it is `TARE_TEST_LANGUAGE`; make's is not `LANGUAGE`, which most desktops have in the environment |
| `TARE_TEST_NIC=1` | Gives the machine a network card, and checks that neither the setup's log nor the installer's shows apt downloading from the network. The installer's own last refresh of apt's lists is not counted. It has no card otherwise, as the image needs none |

An image with [the system on it](installer.md#the-system-as-one-file) has more to answer for. The installer's log has to show that it copied the system and built the initramfs exactly once (not from a machine saved after the copy, whose log has neither), and the new system has to have an ID, a name and a certificate of its own, with `00tare-install` gone and VS Code's and Claude's sources as `tare-sources` makes them. Its install has no `packages` step, so `SAVE=packages` does not apply to it.

With `FILES=tree` you can try a change to those four files or to Tare's packages without building the image again. `make iso` is then only for a change to the rest of the image, such as Debian's packages. An image with the system on it needs `make iso` for more: its install does not install Tare's packages, and `debian-late.sh` and `install.sh` run over the system as the image was built.

To try a change to `debian-late.sh` or `install.sh` without waiting for the packages each time, save the machine once and start from there:

```bash
make install-test SAVE=late
make install-test FROM=late FILES=tree
```

A saved machine keeps the answers it was saved with, because the installer has read them by then. Give `FROM` the same `FIRMWARE` and `TEST_LANGUAGE` as the run that saved. A machine saved after partitioning gives no time for the install.

### How it works

The machine starts the image's own kernel and graphical installer, with a few files added for the test alone:

- Answers to what the installer still asks: English in Portugal (Portuguese with `TEST_LANGUAGE=pt`), a user `tare` with that password, the whole disk, and the last screen, which waits for the installation media to come out.
- The installer's log on the machine's serial port, which names each step of `debian-hooks.sh` as it starts and ends.

The test follows that log instead of waiting on the clock. It names each stage as it starts, and ends when the installer restarts the machine. It stops early, with a picture of the screen, when a step fails, or when the log and the screen have had nothing new for five minutes. That means the installer asked something the answers do not have.

It then starts the new system from the disk. Through QEMU's guest agent, which the installer puts in a system installed in QEMU, it checks that the system came up to its login screen, with the test's user and no failed unit.

The disk is written without waiting for it to reach the real one, which is faster and safe only for a test.

### What it checks

The test asks the new system whether it is Tare's:

- Its name, the logos, GRUB's menu and the boot screen.
- The wallpaper in both styles and the lock screen's picture. GNOME's image library has to read each file.
- Tare's fourteen packages, all set up, with none half installed.
- Boxes, where the image has it: installed, and without [the two storage drivers](desktop-setup.md#boxes) that the setup leaves out. An image that was built while Debian testing did not have Boxes is not asked.
- Music, where the image has Amberol: FLAC, Ogg and MP3 files [open in it](desktop-setup.md#amberol). An image that was built without Amberol is not asked.
- Fingerprint sign-in, where the image has it: `fprintd` and `libpam-fprintd` are installed, and `sudo` still asks for the password. An image that was built without it is not asked.
- Crash dumps: `systemd-coredump` is installed, with [the file that keeps them off](desktop-setup.md#crash-dumps).
- The desktop setup's log: the last of its five steps ran, and it ended well.
- The dock, the top bar, the task switcher, the window tiling and True USB Write Progress: the five extensions that are switched on, each that has settings with its schema compiled, the last as the first account's own files, and the folder icons that Tare Theme's package makes.
- The desktop's settings as the first account gets them: the dock, the icons, the accent rules for GTK 3 apps, LibreOffice's launcher, the theme service and the icon service.
- The computer's apt sources: `tare-sources list` names Debian's. They name [`testing`](installer.md#always-testing) and not its codename, Tare's own names `tare`, and apt has the setting that accepts a new codename. The system's own codename is the one in Debian's name file.
- [The computer's firmware](installer.md#the-computers-firmware): the test has the installer find one small firmware package, as it does for a computer that needs it, and the new system has to have it at the pool's version, not at the version of the installer's own file. A virtual machine needs no firmware, so without this nothing would try that path. The test takes the package with the fewest files that both the installer's `/firmware` folder and the pool have, at two versions where it can, and never the microcode, which the installer installs by another way. An image with no firmware in its pool is not asked.
- The country's formats: dates in the way of Portugal on a system in English. With `TEST_LANGUAGE=pt` the language's own locale has them, and the test does not ask.
- [The key of NVIDIA's driver](installer.md#the-key-of-nvidias-driver): the installer's log has to say, once, that the computer has no card of NVIDIA's and that the firmware is not asked. With `NVIDIA=1` and without Secure Boot, it has to say that no key is needed.

A script of Tare's packages ends without an error when a part of it fails, and says one line. So the test also looks for those lines in the installer's log and in apt's.

With UEFI, GRUB has to be in the folder `tare` of the EFI partition, with Debian's folder gone, and the firmware has to have started the system from Tare's entry, the first in its order.

The test asks everything, and then names all that is wrong, each with what it found.

### Secure Boot

`make install-test FIRMWARE=secureboot` installs with Secure Boot on. It needs OVMF's firmware that has Secure Boot, with Microsoft's keys, which `make setup` installs. `TARE_OVMF_CODE` and `TARE_OVMF_VARS` name its two files when they are elsewhere.

The new system has to say that Secure Boot is on. The test then restarts it, sets up GRUB's package again, as an update of it does, and restarts it once more. Each time the system has to reach its login screen with Secure Boot on, started from Tare's entry, with no folder of Debian's on the EFI partition.

This shows that Debian's signed boot loader works from Tare's folder. `secureboot-grub.log` has what the test ran and found, and two more pictures show the screens after the restarts.

`make install-test FIRMWARE=secureboot NVIDIA=1` also tries [the key of NVIDIA's driver](installer.md#the-key-of-nvidias-driver), with an answer that tells the installer of a card the machine does not have:

- The installer's log has to say that the firmware was asked to take the key and that the code is shown. The test goes on from that screen with the Enter key, and takes the code from the installer's memory, where `debian-hooks.sh` keeps it: the installer shows it on its screen alone.
- The new system's first start has to stop at the boot loader's blue screen. The test knows it by its colour, keeps its picture (`secureboot-driver-key.ppm`), chooses **Enroll MOK**, **Continue** and **Yes**, types the code and chooses **Reboot**. After each key it waits for the screen to change.
- The new system has to say that the firmware knows the key (`mokutil --test-key`), and its kernel that it loaded it, which is what has it take a module signed with that key. The key's private half has to be root's alone, and neither the installer's log nor its answers, which it leaves in the new system, may have the code.

The rest of the run is as without `NVIDIA=1`. No module is built or loaded: that needs the driver, and a card.

QEMU starts the installer's kernel itself, and not through Debian's signed loader. For the installer alone, the firmware is told to start it as it is. The new system starts from its disk, where every part is checked.

## Test on GitHub

The **Image** workflow builds the image of a branch, with the store, the icon service and `tare-sources` compiled in a job of their own, and checks that it starts, as `make boot-test` does. It does not run `make install-test`. Run it by hand from the Actions tab, and set `system_image` to build the image with [the system on it](installer.md#the-system-as-one-file), as releases do. It keeps the pictures, the report and the image as the run's artifacts.

## Releases

Releases use [gh-release-flow](https://github.com/mordilloSan/gh-release-flow). `gh release-flow setup-make` installs its `make` targets for your user. Release branches are named `dev/v*`.

1. Start the release branch. This shows the latest tag and asks for the version, or takes it as `VERSION=v1.7.0`:

   ```bash
   make start-dev
   ```

2. Take the latest dock, top bar, task switcher, window tiling, True USB Write Progress, theme and store, and commit `packages/sources.conf` if it changed:

   ```bash
   make pins
   ```

3. Commit your changes, then open the pull request:

   ```bash
   make open-pr
   ```

4. Run the **Image** workflow on the branch, with `system_image` set, and look at the pictures. Every build takes that day's Debian testing, so an image can fail with no change here.

5. Merge the pull request:

   ```bash
   make merge-release
   ```

The first release needs [some things set up](#before-the-first-release).

`make rf-version` shows the installed gh-release-flow, and `make rf-upgrade` upgrades it.

### What merging does

Merging creates the tag, publishes [the image](#the-image) at `download.tareos.dev`, and publishes twenty files in the release:

- `tare-amd64.iso.sha256`, the image's checksum.
- For an install from the network: `debian-preseed.cfg`, `debian-hooks.sh`, `debian-late.sh` and `install.sh`, and Tare's fourteen packages: `tare-archive-keyring.deb`, `tare-release.deb`, `tare-branding.deb`, `tare-desktop-settings.deb`, `gnome-shell-extension-tare-dock.deb`, `gnome-shell-extension-tare-topbar.deb`, `gnome-shell-extension-tare-task-switcher.deb`, `gnome-shell-extension-tare-tiling.deb`, `tare-theme.deb`, `tare-icons.deb`, `tare-sources.deb`, `tare-store.deb`, `tare-git-accounts.deb` and `actionlint.deb`.
- `tare-nvidia-driver.deb`, [NVIDIA's driver](#nvidias-driver), for the repository. No install takes it.

The packages are built once, with the tag's version: `v0.1.0` gives `0.1.0`, and `v0.1.0-rc.1` gives `0.1.0~rc.1`. The image has the same ones. After a `-`, a tag can have only digits, small letters and dots.

A release is published only when:

- The pull request's Check workflow passed, which also means that `packages/sources.conf` pinned the latest dock, top bar, task switcher, window tiling, True USB Write Progress, theme and store, and that the store, the icon service and `tare-sources` compiled.
- The three compiled again after the merge. For that, the signing key of [each predefined source](#tare-sources) has to download again from its maker.
- `packages/repository.sh check` passed: the packages name a real address, their signing key has at least 90 days left, and the index at that address is signed by it.
- The image was built and showed its menu and installer.

When one of these fails after the merge, nothing is published. If the cause was a passing one, such as a mirror, run the failed job again. Otherwise fix it on a new release branch.

### The image

The image is larger than the 2 GiB a GitHub release takes for one file. The Release workflow sends it to a Cloudflare R2 bucket, `tare-download`, which `https://download.tareos.dev` serves. Downloads from R2 cost nothing.

- `https://download.tareos.dev/TAG/tare-amd64.iso` is the image of one release. The release's notes begin with this address.
- `https://download.tareos.dev/tare-amd64.iso` is the image of the newest release, which the README gives. A prerelease does not replace it.

The checksum stays in the release on GitHub, so the image and its checksum come from two places.

The image is sent before the release is made. When sending fails, nothing is published, and the failed job can be run again.

No workflow deletes an image. Each takes about 2.3 GiB, and R2 stores 10 GB without charge: delete the images of old releases in Cloudflare's dashboard when that matters.

Before the first release that sends it, set this up once. Without it every release stops before it is published.

1. In Cloudflare, create the R2 bucket `tare-download` and connect the custom domain `download.tareos.dev` to it, in the bucket's settings. Leave its `r2.dev` address off.
2. Create an R2 API token with the permission Object Read & Write, for that bucket alone. Cloudflare shows its access key ID and secret access key once.
3. Add three secrets to this repository: `R2_ACCOUNT_ID`, which is the Cloudflare account's ID, `R2_ACCESS_KEY_ID` and `R2_SECRET_ACCESS_KEY`.

### The apt repository

Installed systems update Tare's packages from an apt repository on GitHub Pages, `https://apt.tareos.dev`. It has the packages of the newest release alone, and an index signed with Tare's key.

After a release is published, the Release workflow starts the **Repository** workflow, [`repository.yml`](../.github/workflows/repository.yml), on `main`, and waits for it. It cannot call it: the Release run is the merged pull request's, and the signing key is for runs on `main` alone. The Repository run downloads the release's fifteen packages, writes and signs the index, checks it with the key in `tare-archive-keyring`, and publishes it. A tag with a `-` is a prerelease: its files are published, and the repository stays as it is.

When only this part fails, the release is out and the repository still has the one before. Run the failed job again, or run **Repository** by hand from the Actions tab, on `main`, with the newest release's tag. With no tag it publishes an index with no packages, which takes the packages out of the repository until it is run with a tag.

The repository signs the files of the release as they are on GitHub. So the setting for immutable releases has to stay on: without it, someone who can edit a release could change what gets signed. A run by hand with an older tag publishes that release's packages in place of the newer ones.

### When Debian releases

Nothing has to be done on that day. Installed computers go on with [the next testing](installer.md#always-testing), and no file here names testing's codename. Before the next release of Tare, look at two things:

- **The installer.** The image is built on the netinst image of Debian's stable release, which is then a new one. Build the image and run [`make install-test`](#test-the-install), which shows whether Tare's answers still fit it. If the build says that Debian's checksums are not signed by the key, Debian signs with another: compare it with [Debian's list](https://www.debian.org/CD/verify), then change `installers/debian-cd-key.asc` and `cd_key_fingerprint` in [`build-debian-iso.sh`](../installers/build-debian-iso.sh).
- **Docker's and NVIDIA's sources.** They name the stable release before, `trixie` and `debian13`, and go on working. Once Docker has the new codename, and NVIDIA the new number, change each in [`install.sh`](../installers/install.sh), in its file in [`packages/tare-sources/data/sources`](../packages/tare-sources/data/sources) and in the tests. NVIDIA's is also in `packages/tare-sources/data/keys` and `build-debian-iso.sh`, in the address of its key. Leave `legacy_entries` in [`ts-system.c`](../packages/tare-sources/src/ts-system.c) as it is: it is what older installs wrote, by which `tare-sources` knows them.

### Before the first release

Tare did these steps for `v0.1.0`. They are kept for a repository at a new address, or one made anew. Until the repository answers at its address with a signed index, every release, prereleases too, stops at `packages/repository.sh check`, before the image is built. A computer installed without a working source could never be sent one.

Until then, an image can only be tried without a network. apt takes a repository with no index for an error, so on a computer with a network the desktop setup stops at its first step. `make install-test` has no network unless `TARE_TEST_NIC=1` gives it one.

1. Point the domain's `apt` name at `tare-os.github.io` with a CNAME record, and verify the domain in the organization's settings.
2. In this repository's settings, create the environment `github-pages` and let only the branch `main` deploy to it. Do this before the workflows reach `main`: when a workflow names an environment that is missing, GitHub can make it with no such rule. If it is there already, check its rule.
3. Under Pages, choose GitHub Actions as the source, set the custom domain and enforce HTTPS.
4. Make the main key, which only certifies, and a signing subkey valid for two years. Make them on a computer that is kept offline, or in memory (`/dev/shm`) with swap off, and keep the main key off every computer, on USB sticks.
5. Add the secret `TARE_SIGNING_KEY` to the environment `github-pages`, and not to the repository, where any branch's workflow could read it. It holds [a copy of the signing subkey](#the-copy-of-the-signing-subkey) alone.
6. Put the public key in `packages/keyring/tare-archive-keyring.asc` and the address in `packages/repository.conf`. `tests/packages.sh` expects that address: change it there too. Merge it to `main`. This writes the public key. Without the fingerprint it would write every key gpg has, and `packages/build.sh` stops at a file with more than one:

   ```bash
   gpg --armor --export MAIN_KEY_FINGERPRINT >packages/keyring/tare-archive-keyring.asc
   ```

7. Run **Repository** by hand, on `main`, with no tag. It publishes the signed index with no packages.

Steps 6 and 7 can be part of the first release: its merge brings the key, the address and the workflow to `main`, and the release stops at the check. Run **Repository**, and then the release's failed job again.

A new name for the suite goes the same way, because the repository has no index under it yet. v0.4.0 is such a release: it changes the name from `forky` to `tare` ([why](always-testing-design.md#tares-repository)).

### The copy of the signing subkey

GitHub signs with nobody there to type a passphrase, and an exported key keeps the one it has. So make a copy of the subkey without one, on the computer with the main key. The copy stays in memory, but swap can write memory to the disk: turn swap off first, with `sudo swapoff -a`. Use a new terminal for all of this, and close it at the end:

```bash
export GPG_TTY=$(tty)
umask 077
copy=$(mktemp -d -p /dev/shm) &&
  gpg --export-secret-subkeys 'SUBKEY_FINGERPRINT!' | gpg --homedir "$copy" --import && {
    gpg --homedir "$copy" --passwd MAIN_KEY_FINGERPRINT
    gpg --homedir "$copy" --armor --export-secret-subkeys 'SUBKEY_FINGERPRINT!' >"$copy/tare-signing-key.asc"
  }
```

The `!` leaves other subkeys out. gpg asks for the passphrase three times: at the export, at the import and at `--passwd`. Then it asks for a new one: leave that empty. It asks once more whether the key is to have no protection: confirm that, or it asks for the new passphrase again. An export that says `No passphrase given - skipped` was given an empty passphrase, and has no key. When the import fails, the rest does not run. After an import that says `secret keys imported: 1`, `--passwd` says `error changing passphrase: No secret key` once. That is about the main key, whose secret is not in the copy, and does no harm.

Whatever gpg said, look at the file:

```bash
gpg --homedir "$copy" --list-packets "$copy/tare-signing-key.asc" | grep -E 'secret|gnu-dummy|skey'
```

A good copy shows this. The number can differ, and an RSA key has more `skey` lines:

```
:secret key packet:
	gnu-dummy, algo: 0, simple checksum, hash: 0
:secret sub key packet:
	skey[2]: [253 bits]
```

`gnu-dummy` stands for the main key's secret, which is not there. When there is nothing, when `gnu-dummy` is missing, or when a line says `protected`, which is a passphrase, do not use the file: clean up as below and start again.

Then sign with it as GitHub does: from a folder that has only this file's key, with nobody to ask for a passphrase. A copy that still has one fails here with `No pinentry`, as the **Repository** workflow would:

```bash
try=$(mktemp -d -p /dev/shm) &&
  gpg --homedir "$try" --batch --quiet --import "$copy/tare-signing-key.asc" &&
  echo test | gpg --homedir "$try" --batch --quiet --no-tty --pinentry-mode error --clearsign >/dev/null &&
  echo 'It signs with no passphrase.'
gpgconf --homedir "${try:?}" --kill all
gpgconf --homedir "${try:?}" --remove-socketdir
rm -r "$try"
```

Go on only when it says `It signs with no passphrase.`

Put it in the secret from the file, never as text in a command:

```bash
gh secret set TARE_SIGNING_KEY --repo tare-OS/tare --env github-pages <"$copy/tare-signing-key.asc"
```

If this computer has no network, carry the file on a USB stick, encrypted with a passphrase of its own. On the other computer, send it on without writing it anywhere, and then delete it from the stick. When gpg cannot decrypt the file, nothing is sent and the secret stays as it was:

```bash
gpg --output /PATH/TO/STICK/tare-signing-key.gpg --symmetric "$copy/tare-signing-key.asc"
# On the computer with a network:
key=$(gpg --decrypt /PATH/TO/STICK/tare-signing-key.gpg) &&
  printf '%s\n' "$key" | gh secret set TARE_SIGNING_KEY --repo tare-OS/tare --env github-pages
unset key
```

Then remove the copy. With swap off it was only ever in memory, in `/dev/shm`, so this is enough. From a disk, a deleted file can often be read back, and so can what swap wrote there, unless the swap is encrypted. Turn swap on again afterwards, with `sudo swapon -a`:

```bash
gpgconf --homedir "${copy:?}" --kill all
gpgconf --homedir "${copy:?}" --remove-socketdir
rm -r "$copy"
```

Whoever has the copy can sign the repository's index until the subkey is revoked. Its end date does not stop them, because renewing the subkey makes old copies good again. The copy cannot renew, add or revoke a key, which takes the main key. `packages/repository.sh` refuses a secret that has the main key's secret part.

[SECURITY.md](../SECURITY.md#the-package-signing-key) says how to renew the key, and what to do when it leaks.
