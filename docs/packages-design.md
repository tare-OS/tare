# Tare's own packages: design

Status: approved by the owner on 2026-12-22.

A second design, [the dock, the top bar and the theme as packages](packages-extensions-design.md), added three packages to the four of this one, and took the extensions and the theme out of the desktop setup.

`apt.example.org` stands for the package address everywhere below. The domain was bought afterwards: the address is `apt.tareos.dev`.

## Why

Tare's name and look are copied onto a computer once, by the install scripts, and stop at the boot screen. After that the system calls itself Debian, shows Debian's logos and wallpaper, and gets no update from Tare: a new logo or a fix reaches only new installs. The same holds for the desktop's settings, which `install.sh` writes once. Tare needs packages of its own, as Fedora has, and an address that installed computers update them from.

## Goals

- An installed system calls itself Tare: in its system name file, at the console login, on the login screen and in Settings > About.
- `apt upgrade` brings Tare's own changes to computers that already have it.
- A change to Tare's settings (the dock, the prompt, GNOME's defaults) reaches them the same way.
- GRUB's menu says Tare. So do the folder on the EFI partition and the firmware's boot menu, where a test with Secure Boot allows it (see `tare-release`).
- An update of Debian's packages never puts Debian's name or logos back.
- An install from the image still needs no network.
- One pull request can change a logo, build the packages and test them in the image.

## Not in this work

- Rebuilding or replacing any Debian package. Debian's packages keep coming from Debian's mirror.
- Making the programs dependencies of a package. `install.sh` goes on installing them, the extensions and the Flatpak remotes (see the approaches).
- The repositories of Mozilla and GitHub with their keys, VS Code's and Claude's sources and catalogues, and Firefox's catalogue. They are downloaded and checked during the install, and stay in the scripts.
- Moving a computer that the scripts alone set up. There is none: no release is out.
- A website, a second architecture or a testing channel.
- A boot loader signed by Tare, dropped by the owner. Debian's signed loader stays. One of Tare's own needs either Microsoft's review of Tare as a registered organization, and Tare signing every kernel update, or a password screen at the first restart of every computer.

## It has failed if

- A computer does not start after an install or an update, with Secure Boot on or off.
- An address or a key ships that later has to be changed by hand on people's computers.
- The secret signing key can be read by a pull request, or is ever in the repository.

## Today

As of branch `dev/v0.1.0` at `af7e7f8`. `main` is older and does not have the boot theme or the `logos` folder.

- `installers/build-debian-iso.sh` puts the three scripts and `logos/tare-boot.png` in the installer (lines 153-159), and downloads on the disc in `/tare/downloads`.
- `installers/debian-hooks.sh late` copies them into the new system's `/tmp` and runs `debian-late.sh` there. The image is mounted for apt meanwhile.
- `installers/debian-late.sh` makes the boot theme `tare` (lines 392-478), runs `install.sh`, and reads `VERSION_CODENAME` from `/etc/os-release` for Debian's sources (line 494).
- `installers/install.sh` chooses the boot theme `tare` where it exists (`step_boot`).
- An install from Debian's own image fetches the three scripts from beside `debian-preseed.cfg` in the latest release.
- `.github/workflows/release.yml` publishes when a `dev/vX.Y.Z` pull request is merged.
- `installers/install.sh` writes the desktop's settings in six of its eight steps (shell, LibreOffice, software, extensions, look, boot), and `debian-late.sh` writes NumLock, power and the login screen's (lines 366-390). `debian-late.sh` leaves a copy of `install.sh` in `/usr/local/share/tare`.
- There is no release yet, and `v0.1.0` waits for this work: it is the first release, and has the packages.
- The image is 1990.6 MiB of the 2048 MiB a GitHub release takes, so the packages and the wallpaper have about 57 MiB between them.

## Approaches

**How Tare gets its identity**

| Way | Trade-off |
|---|---|
| A. The scripts write the files | Cheapest, about 5 files, nothing to host. Installed computers get no updates, and a Debian update can put its own files back. |
| **B. A few small packages and a signed apt repository on GitHub Pages** | About 70 files with the settings package, many of them only a few lines. Adds a public address and a signing key to look after. |
| C. Fedora's whole setup: a repository per package, Tare's own copies of `base-files` and `desktop-base` | Most control. Several repositories, and a rebuild each time Debian updates those packages. |

Chosen: B, with Fedora's split between logos, identity and key.

**Where the package code lives**

| Place | Trade-off |
|---|---|
| **This repository, in `packages/`** | The logos stay in one place, and the image is tested with the packages of the same commit. A package fix goes out with a full release, which also builds an image. |
| `tare-OS/packages` | Packages can be released on their own, and fewer changes happen near the signing key. A logo change takes two pull requests and has to be published before the image can use it, and there are about 6-8 more files of workflows and setup. |

Recommended: this repository. It can be split later without installed computers noticing, because they know only `apt.example.org`.

**How far the settings package goes**

| Way | Trade-off |
|---|---|
| **The settings, and the setup script itself.** The package has every file `install.sh` writes, and `install.sh`. The script still installs the programs, the extensions and the Flatpak remotes | About 25 of the 65 files. A new program or a fix to an extension reaches a computer only when someone runs the setup again, though every computer then has the current setup to run. |
| Also the programs, as dependencies of a package | A new program reaches every computer. It changes how GNOME is installed without the apps Tare leaves out, the most delicate part of the install. |
| Everything, the extensions as packages too | Tare would have to build each extension again for every release of GNOME Shell. |

Chosen by the owner: the settings package is part of this work. Where it stops (the first row) is proposed here.

## The packages

All four are `Architecture: all`, built from one source, `packages/debian/`, with debhelper. They always have the same version.

### `tare-archive-keyring`

- `/usr/share/keyrings/tare-archive-keyring.gpg`: the public key.
- `/etc/apt/sources.list.d/tare.sources`: `https://apt.example.org`, suite `tare`, component `main`, architecture `amd64`, `Signed-By` that key.

### `tare-release`

- `/usr/lib/os-release`, in place of Debian's. `/etc/os-release` is a link to it and stays as it is.

  ```
  PRETTY_NAME="Tare"
  NAME="Tare"
  ID=tare
  ID_LIKE=debian
  VERSION_CODENAME=forky
  LOGO=tare-logo
  HOME_URL="https://github.com/tare-OS/tare"
  SUPPORT_URL="https://github.com/tare-OS/tare"
  BUG_REPORT_URL="https://github.com/tare-OS/tare/issues"
  ```

- `/etc/issue` and `/etc/issue.net`, the console's login text, as links to files in `/usr/share/tare`. As plain files in `/etc` they would be conffiles, stay behind when the package is removed, and stop Debian's from coming back.
- `/etc/dpkg/origins/tare` (`Vendor: Tare`, `Parent: Debian`), with `/etc/dpkg/origins/default` pointing to it, and back to `debian` on removal.
- `/etc/default/grub.d/tare-release.cfg`, the name GRUB goes by (below). It is a link to a file in `/usr/share/tare`, as the login text is, and not a plain file in `/etc`. dpkg puts a plain one in place only when it configures the package, after the new system name is already live, and never puts back one that was deleted. As a link it arrives with the name, and every update restores it.

- `/etc/skel/.face`, the picture of new accounts, in the place of the Debian swirl of `desktop-base`. It is a copy of `/usr/share/tare/tare-face.svg` that `postinst` makes, writes again at every update, and `postrm` removes. It is not a link, as the login text is: `adduser` makes no account while a link in `/etc/skel` leads out of the home, and the installer makes its first account with `adduser`. It is not a file of the package either: as a conffile it would stay behind when the package is removed and keep Debian's from coming back. So an account has its own copy, as it has of Debian's picture, and keeps it when the package is removed. The installer makes the first account before the package is there, so `debian-late.sh` gives it the copy where its picture is still Debian's. Accounts on a system that is already installed keep theirs.

Debian's four files are moved aside with `dpkg-divert` in `preinst` and brought back in `postrm`. The picture goes to `/etc/skel-face.debian`: beside its old name it would be copied to every new home. It is in this package and not in `tare-branding` because of `postrm`: dpkg remembers a removed package that has one, and `tare-branding`, installed again, would not choose its boot screen as on a first install.

#### GRUB's name

GRUB uses one setting, `GRUB_DISTRIBUTOR`, for two things: the text of its menu, and the name of its folder on the EFI partition, which is also its name in the firmware's boot menu. Debian sets it from the system's `NAME`, so it changes the moment `tare-release` is unpacked. Debian's signed loader has the folder `/EFI/debian` built in.

**Wanted: Tare in both.** `GRUB_DISTRIBUTOR=Tare`. The menu's entries read "Tare GNU/Linux" (GRUB adds the last part itself), the folder is `/EFI/tare`, and the firmware's boot menu says "tare". The loader is still Debian's signed one.

- This works only if the signed loader reads its menu file from the folder it was started from, and not only from the one built in. Debian's lists say GRUB 2.12 and later do, and `grub-install` writes that file into the folder it is given. This was tested before anything else was built: see Decisions.
- The installer installs GRUB before `tare-release` is there, as `/EFI/debian`. With UEFI, `tare-release` therefore installs GRUB again under the new name when it is first installed, the way Debian's own package script does. It checks that the new folder has the loader and its menu file and that the firmware's new entry is first, and only then takes away the old entry and the old folder. If any of that fails, the old ones stay, and the computer starts as before. GRUB that was told not to change the firmware's entries (`grub2/update_nvram`) is left where it is, and takes Tare's name at its own next update.
- With a BIOS there is no folder, and only the menu changes.
- Known limit: where the firmware has lost its entries and falls back on the loader's own list, the entry it makes is again called "debian". It starts the same loader.

**The test that decides, first of all the work.** In a virtual machine with UEFI and Secure Boot on, an install is moved as above, with the old folder gone, and started. Then GRUB's package is installed again, as an update of it does, and the machine is started once more. Both times it has to reach the login screen with Secure Boot reported as on. The install test gets a Secure Boot mode for this, which needs OVMF's firmware with Secure Boot and Microsoft's keys.

**If the test fails: the menu only.** The setting is `Tare` for the program that writes the menu, and `Debian` for everything else. The file can tell: `grub-mkconfig` sets a variable of its own, `grub_mkconfig_dir`, before it reads the settings. GRUB then stays in `/EFI/debian` and nothing is moved. In this case the setting has to say `Debian` from the moment the package is unpacked.

### `tare-branding`

- **Logos**, in `/usr/share/tare/logos`, under the file names of `/usr/share/desktop-base/debian-logos` and with the twelve emblem links that `desktop-base.postinst` registers. They are registered for the `vendor-logos` alternative at a priority above Debian's 50. The login screen reads `logo-text-version-64.png` from there, and Settings > About reads `emblem-vendor.svg`. `logos/tare-boot.png` is already the right picture for the first.
  Every name has a file from the start, made from what `logos/` has: the mark for the `logo` names; `tare-boot.png` for `logo-text-version-64.png`; the mark alone for the other names with text, until the logo with the name exists as an SVG; and for the emblems the mark as it is, and in one colour and in white, drawn from `tare-logo.svg`. None of them points to Debian's.
- **`tare-logo`**, the icon that `LOGO` names, in the `hicolor` icon theme.
- **The boot theme.** The package depends on `plymouth` and `plymouth-themes`, which `install.sh` installs today. The code of `debian-late.sh` lines 392-478 moves into a script of the package, run by `postinst`. It still builds the theme `tare` on the computer from Plymouth's own spinner pictures, because it depends on whether the firmware has a logo. It chooses the theme on a first install only, so a theme the user picked later stays. An update rebuilds the initramfs only when the theme is in use and has changed. Removing the package removes the theme and goes back to Debian's default.
- **The wallpaper**, light and dark, in `/usr/share/backgrounds/tare`, made the default by a GSettings override that sorts after `10_desktop-base`. It sets the desktop's light and dark pictures and the lock screen's. A wallpaper the user chose stays. It has to fit in the image's 57 MiB. Since this was written both have come, `logos/tare-wallpaper-dark.svg` and `logos/tare-wallpaper.svg` (10 kB each): the light one is the picture of the desktop's light style, and the lock screen has the dark one. The pictures GNOME shows are PNGs that `build.sh` draws from the SVGs, about 5 MiB each: GNOME draws an SVG again at every login and waits for it before it shows the desktop, which took the dark one about 3 seconds of a 5-second login on the laptop it was measured on (2026-12-30). The dark SVG stays in the package beside it, for whoever chose it in GNOME's settings while it was the picture. `tare.xml` in `/usr/share/gnome-background-properties` lists the wallpaper among the backgrounds in GNOME's settings, so a person who chose another can go back to it there.

### `tare-desktop-settings`

One rule decides what goes where. A file that is the same on every computer is in the package. What depends on the computer is made there, by one script of the package. What is downloaded or installed stays in `install.sh`.

**In the package**, taken out of `install.sh` and `debian-late.sh` as they are:

- GNOME's defaults (`/etc/dconf/db/tare.d`): NumLock, power, the extensions' list and settings, the window buttons, Super+D, Super+E and Super+R. The login screen's (NumLock, power and the yellow accent), in `/usr/share/gdm/dconf/95-tare`.
- The shell's settings and the prompt's (today `/etc/tare/bashrc` and `/etc/tare/starship.toml`).
- The program that makes the app catalogue's icons PNG, and the apt setting that runs it.
- The program and the user service with which GTK 3 apps follow GNOME's style and accent colour. The service is in systemd's folder for packages, and is switched on for every user.
- The window buttons of GTK 4 apps, for new accounts (`/etc/skel/.config/gtk-4.0/gtk.css`), as a plain file: see below.
- `/etc/default/grub.d/tare-boot.cfg`, the hidden GRUB menu and the boot screen's kernel options. It also turns on GRUB's `quiet_boot`, which leaves "Loading Linux ..." and "Loading initial ramdisk ..." out of the normal entry. Ubuntu builds its GRUB with it, Debian without, and no setting of GRUB's changes it. So the file points `pkgdatadir`, the folder where the scripts of `/etc/grub.d` read `grub-mkconfig_lib`, at `/usr/share/tare/grub`: the file of that name there reads GRUB's own and then sets `quiet_boot`. `pkgdatadir` is internal to GRUB. A GRUB that no longer uses it shows the lines again. The setting is skipped where the package's file is gone, so that `update-grub` still works after the package is removed.
- `install.sh` itself, as `/usr/share/tare/install.sh`, in place of the copy in `/usr/local/share/tare`. Every computer then has the current setup, to run again by hand.

**Where its files are.** In `/usr`: the files in `/usr/share/tare`, the programs in `/usr/libexec/tare`. A package may not have files in `/usr/local`. A plain file in `/etc` is a conffile: it stays when the package is removed, and stops getting updates once someone has edited it. So where a program reads only `/etc` (GNOME's defaults, apt's setting), the package has a link there to its file, as `tare-release` does. Bash and Starship are pointed at `/usr/share/tare` itself.

Two files are plain on purpose. `tare-boot.cfg`: its own text says to delete it to undo it, and dpkg leaves a deleted conffile deleted. It stays after the package is removed, until it is purged. And `gtk.css` in `/etc/skel`, the folder a new account's home is copied from: a link there would be copied as a link, and the new account would have a `gtk.css` it cannot edit, pointing into `/usr/share/tare`. As a plain file each new account gets a file of its own, as the first account does from `install.sh`. The owner chose this on 2026-12-22.

**Made on the computer**, by one script of the package that can run any number of times:

- the dock's apps, which depend on what is installed, as one more file of GNOME's defaults;
- Tare's icons and pointer as GNOME's defaults, where they are installed, as another such file;
- the GTK 3 accent rules, read from the GTK 3 that is installed, in `/var/lib/tare`;
- LibreOffice's launcher with Tare's icon, a copy of LibreOffice's own, and beside it a copy of that icon from Tare's icon theme, for an icon theme that has none of the name. Both are made only where Tare's icons are installed. They stay in `/usr/local/share`, the one place still written to there, knowingly: no other folder's launchers win over a package's own for every user;
- the catalogue's icons as PNG, once, without waiting for apt's next update;
- Tare's line in `/etc/dconf/profile/user` and in `/etc/bash.bashrc`, and the database of GNOME's defaults (`dconf update`);
- `update-grub`, when the boot settings changed.

Not `gtk.css` in the homes of the accounts that are there: that stays in `install.sh`, which runs once, when the only account is the new one. Run as root at every update, it would follow links that an account controls, and put back a file someone deleted.

The script runs when the package is installed or updated, when the launchers in `/usr/share/applications` or GTK 3's library change (dpkg triggers), and at the end of `install.sh`. So the package can go in before the programs do, and an update of GTK 3 or of LibreOffice no longer leaves old rules or an old launcher behind, as it does today.

Under dpkg it never fails the package: a part that fails is reported and the others go on. A package whose script fails stays half installed, and every later run of apt ends in an error, the one that brings the fix included. Called by `install.sh` it is strict, and a part that fails there fails the setup's last step by name. So does `install.sh` when the package is not installed.

It never runs apt: dpkg holds its lock while a package's scripts run. That is why the programs stay with `install.sh`.

The package depends on `dconf-cli`, `libglib2.0-bin` and `gnome-themes-extra`, and on no other program: the settings of a program that is not installed do nothing.

Removing it takes away what the script made and the two lines; the links go with the package. Files in people's homes stay.

**What is left of `install.sh`:** its steps for the packages, Firefox, LibreOffice, GNOME Software and the extensions, which now only install and download; a step for Tare's icons and pointer, a download from a release of their own repository, which also colours Adwaita's folders; `gtk.css` for the accounts that are there; and a last step that calls the package's script. Mozilla's and GitHub's repositories stay in the first step with their keys, and so does the pin that puts Mozilla's Firefox first, which is of no use without its repository. The steps for the shell, the look and the boot screen go. The installer's progress bar reads the number of steps from the script, so it follows.

## Versions and the suite

A later design, [Always Debian testing](always-testing-design.md), takes the place of what this section says of the suite and the codename: the suite has a fixed name, `tare`, nothing compares codenames any more, and `tare-release` takes `VERSION_CODENAME` from Debian's own name file.

- Release `v0.1.0` gives version `0.1.0`, and `v0.1.0-rc.1` gives `0.1.0~rc.1`, which apt sorts before it. The build writes `debian/changelog` from the version it is given. The date is the commit's, so that a build can be repeated.
- The suite is Debian's codename, `forky`, and not a fixed word. `VERSION_CODENAME` has to match the Debian that a computer follows, and once Debian starts its next testing, old and new installs will differ. The codename is written in one place, and the image's build stops when Debian's testing no longer has it. Serving two suites is designed when that happens.
- An install from Debian's own image takes whatever testing is on that day. `debian-late.sh` compares the new system's codename with the packages' before it installs them. When they differ it leaves them out, and the install ends with an error that names it: the system is then Debian's next release, which these packages would label wrongly.

## How they reach a computer

1. `packages/build.sh VERSION OUT_DIR` copies `packages/` and what it needs of `logos/` to a temporary folder and builds the four `.deb` files there. `make packages` runs it, and `make iso` runs it first.
2. **From the image:** the files are on the disc in `/tare/packages`. `debian-hooks.sh` copies them to the new system's `/tmp`, as it does the downloads.
   **From Debian's own image:** a release also has `tare-release.deb`, `tare-branding.deb`, `tare-desktop-settings.deb` and `tare-archive-keyring.deb`, without a version in the name. `debian-hooks.sh late` fetches them from beside `debian-preseed.cfg` when the disc has none. They do not join the loop of `debian-preseed.cfg` that fetches the three scripts: the image runs that loop too, and a file it cannot fetch stops the install.
3. `debian-late.sh` installs them with apt before it runs `install.sh`, in place of making the boot theme and writing NumLock and power. It runs the `install.sh` that the installer brought, and no longer leaves a copy of it: the package has one. If they are missing or do not install, the install goes on and ends with an error that names it, as a failed step of the setup does today.
4. From then on they update from `apt.example.org`, with everything else.

## Publishing

- A new job in `release.yml` runs after the release is published. It takes the same `.deb` files, writes the index with `apt-ftparchive`, signs it (`InRelease` and `Release.gpg`) and publishes the folder with GitHub Pages' own action. If it fails, it can be run again on its own.
- The site has only the newest version of each package. Older ones stay with their GitHub releases.
- A prerelease (`v0.1.0-rc.1`) is not published to the repository, or every computer would get it. A computer installed from one gets the release when it comes, which apt sorts after it.
- **The repository exists before any image names it.** apt treats an address with no index as an error, and `install.sh` stops its first step on it, so every install with a network would fail. Setting the repository up (below) therefore publishes a signed index with no packages, and each release keeps it valid.
- Before a release publishes anything, it downloads the repository's index and checks its signature with the public key in the package it has just built. That needs no secret, and it proves that the address answers and that the key computers will trust is the one that signs. The publishing job checks its own new signature the same way before it replaces the site.
- The signed index has no expiry date, because nothing signs it again between releases. The cost: someone who can tamper with the connection could hold updates back, though never change them.

### The key

- The main key is made and kept offline by the owner, and is used only to certify. A signing subkey, valid for two years, is the only secret GitHub has.
- The subkey is a secret of the `github-pages` environment, which only `main` may use. A pull request's run is not one of `main`, merged or open: the first release showed that. So the release starts the publishing workflow on `main` and waits for it, and does not call it.
- The release stops when the valid signing subkey that ends last, read from the package's public key alone, has less than 90 days left, and it takes a live index signed by any valid signing subkey of that key. Renewing moves the subkey's end date, as [the page on the signing key](signing-key.md) describes, and the renewed key has to reach computers through `tare-archive-keyring` before the old date.
- Whoever gets the subkey can run code as root on every Tare computer. [The package signing key](signing-key.md) says how to revoke it.

### The placeholder

The address is written in one file. While it is `apt.example.org`:

- packages still build and install, with the apt source turned off (`Enabled: no`), so that updates of the rest do not report errors;
- the release workflow stops before it publishes anything. This check comes with the step that puts the packages in the image, not with the repository: no release may ever go out with the source turned off, because those computers could never be sent the package that turns it on.

## Tests

- **Without a machine** (`make test`, new `tests/packages.sh`):
  - the four packages build, and hold the files listed above;
  - in a throwaway dpkg folder, Tare's name survives an update of a stand-in `base-files`, and removing the package brings Debian's back;
  - an index signed with a test key passes `gpgv`, and apt sees a newer version in it as an update;
  - the release check refuses the placeholder address, an index that is missing or signed by another key, and a key about to expire;
  - read the way GRUB's installer reads it and the way `grub-mkconfig` does, the setting gives each the name the chosen way says, also for a package that is unpacked and not yet configured;
  - `debian-late.sh` leaves the packages out when the codenames differ, and when they are missing;
  - the settings package's script, run twice, changes nothing the second time, and removing the package takes away what it made;
  - in a throwaway dpkg folder, installing and updating a stand-in for LibreOffice makes its launcher anew;
  - under dpkg that script ends without an error when one of its parts fails, and with one when `install.sh` calls it;
  - the settings package has two plain files in `/etc`, `tare-boot.cfg` and the `gtk.css` of `/etc/skel`.
- **In a virtual machine** (`make install-test`, BIOS and UEFI):
  - the system says it is Tare, `dpkg --audit` is clean, and `vendor-logos` points to Tare's;
  - GRUB's menu names Tare;
  - with UEFI and Secure Boot on, the test that decides GRUB's name (see `tare-release`), kept as a test of every release: GRUB is in the folder the chosen way says and in no other, and the machine starts again after GRUB is installed anew.
- `tests/iso.sh` has the checks of the boot theme today, and `tests/setup.sh` those of the shell, the theme, the icons and the settings `install.sh` writes (some 260 of its lines); they move with the code. What is left of `install.sh` keeps its tests.
- The CI workflow builds the packages and runs `lintian` on them. The packages' own shell scripts get ShellCheck and shfmt like the others.

## Order of work

1. The Secure Boot test that decides GRUB's name. Then `tare-archive-keyring`, `tare-release` and `tare-branding`, built and tested on their own.
2. `tare-desktop-settings`, built with its tests beside the code it will replace, so the install keeps working meanwhile.
3. The image and the install use the packages; the code and the tests they replace go from `install.sh` and `debian-late.sh`.
4. The signed repository and the release job.

Steps 1 to 3 can be built and tested with neither the domain nor the key. `v0.1.0` is released when step 4 is done. Before step 4 can publish, the owner has to:

- buy the domain, and point `apt` at `tare-os.github.io` with a CNAME record;
- verify the domain in the `tare-OS` organization, turn on Pages for this repository (source: GitHub Actions) and set the custom domain with HTTPS enforced;
- make the key offline, and put the subkey in the `github-pages` environment, limited to `main`;
- run the publishing workflow once by hand, which puts the signed index with no packages at the address.

## Decisions

Made by the owner: packages with Fedora's split (B); a domain of Tare's own, with a placeholder for now; all of it in `v0.1.0`, which waits for the domain and the key; the settings package as part of it; Tare's name in GRUB, everywhere if the Secure Boot test passes and in the menu alone if not; no boot loader signed by Tare.

Decided by the Secure Boot test, on 2026-12-22:

GRUB's name: everywhere

The install test's Secure Boot mode (`installers/install-test.sh ISO OUT_DIR secureboot`) installed this branch's image in a virtual machine with OVMF 2026.11's Secure Boot firmware and Microsoft's keys, moved GRUB by hand as `tare-release` will, and passed three times out of three. It answers what "GRUB's name" above calls not tested, for GRUB 2.14-5 with Debian's signed loader (`grub-efi-amd64-signed` 1+2.14+5) and `shim-signed` 1.51+16.1-2:

- With `GRUB_DISTRIBUTOR=Tare` in `/etc/default/grub.d`, `dpkg-reconfigure -fnoninteractive grub-efi-amd64` writes `/EFI/tare` with shim, the loader and its menu file, and makes the firmware's entry `tare`, first in its order. Debian's entry and `/EFI/debian` stay until they are taken away.
- With both taken away, the machine starts from the entry `tare` (the firmware's `BootCurrent`) to the login screen, with Secure Boot on. The only menu file on the EFI partition is then `/EFI/tare/grub.cfg`: the signed loader reads the one of the folder it was started from.
- After GRUB's package is set up again, as an update of it does, there is still no `/EFI/debian`, and the machine starts the same way.
- The installer also fills the removable path, `/EFI/BOOT`, with shim and the loader and no menu file. It stays, and the machine did not start from it.
- A computer that has lost its entries starts from `/EFI/BOOT`. That works, with Secure Boot on too: shim's fallback there reads `/EFI/tare/BOOTX64.CSV`, makes an entry that points into `/EFI/tare`, puts it first and starts Tare from it. The entry it makes is named `debian`, because that file is Debian's and `grub-install` writes it again at every run. This is accepted (the owner, 2026-12-22): on that one path the firmware's menu says `debian`, and everything else says Tare. The next update of GRUB adds the entry `tare` again, and the one named `debian` stays beside it.

Proposed here, to correct if wrong:

- The package code lives in this repository.
- The system calls itself `Tare`, with no version number, as Debian testing does: it keeps changing after the install.
- The links in the system name file go to GitHub until there is a website. Unlike the apt address, an update can change them.
- `/etc/motd`, Debian's licence notice, stays.
- The settings package stops at files: the programs, the extensions and the Flatpak remotes stay with `install.sh`, which the package has.
- `v0.1.0` was tested in a virtual machine as it is now. After this work those tests are run again, with BIOS and with UEFI.
- While this was being built, the branch gained Tare's icons and pointer, a download in `install.sh`'s look step, and LibreOffice's icon moved into them. The download stays a step of `install.sh`. The settings package's script names the icons and the pointer as GNOME's defaults and makes LibreOffice's launcher, both only where the icons are installed, and the package has no icon of its own.

Settled after a reviewer read the draft, also to correct if wrong: the repository is set up with an empty signed index before any image names it; the release checks that index with the package's public key; GRUB's setting is a link that arrives with the system's name; an install whose Debian has another codename leaves the packages out; and the logo names without artwork are filled from the mark.

Settled after a second reviewer read the settings package: its files are in `/usr` with links in `/etc`; its script never fails a package; `gtk.css` in people's homes stays with `install.sh`; and the old code goes only when the install has switched over.

Open, and not in the way of steps 1 to 3:

- **The logos' licence.** The MIT licence covers them today, so anyone may use Tare's mark. Fedora keeps its logos under a licence of their own. Decide before the first release.
- **The artwork:** the logo with the name as an SVG (today only a 194x64 PNG, `logos/tare-boot.png`). The owner approves how it looks.

## Left to the builder

Names and layout inside `packages/`, how the maintainer scripts are split up, the debhelper level, the wording of messages, and how the tests stand in for `base-files` and the key.

## Checked while writing this

On Debian testing, with GRUB 2.14-5, base-files 14.2 and desktop-base 14.0.0~pre3:

- The system name file, the login text (as a link) and the vendor link, handled as described, stay Tare's through an update of a stand-in for `base-files` and through an update of `tare-release`. Removing the package gives back the updated Debian files, and leaves nothing of Tare's after a purge. This ran in a throwaway dpkg folder, not on a real system.
- `/EFI/debian` is in Debian's signed `grubx64.efi`.
- GRUB's package scripts and `grub-mkconfig` read `/etc/default/grub.d/*.cfg`, and so does `grub-install`, through Debian's patch `default-grub-d.patch`.
- `python3-apt` falls back on `ID_LIKE`, so an unknown `ID` does not stop it.
- `grub-mkconfig` sets `grub_mkconfig_dir` (its line 40) before it reads the settings (line 160), and `10_linux` adds " GNU/Linux" to any name that does not end with it.
- Debian builds its signed loader with the folder `/EFI/` and the vendor's name built in (`debian/build-efi-images`), and its `grub-install` writes the loader's menu file into the folder of the name it is given (`install-signed.patch`).
- debhelper makes conffiles of plain files in `/etc` only (`find -type f` in `dh_installdeb`), so the links are not conffiles. Read the way GRUB's package scripts read their settings, a linked file in `grub.d` gives the folder name `debian`, and `tare` without it.
- In a throwaway dpkg folder, a package with a trigger on another package's launcher made its copy anew when that package was installed, updated and removed, whichever of the two was installed first.
- GNOME's defaults database is made anew from a settings file that is a link when the link's target changes, and apt reads a settings file that is a link.
- The reviewer ran apt against an address with no index: it ends with an error (exit 100), where an address that cannot be reached at all only warns.

Checked since, in virtual machines: a real install under the new name, and the signed loader of GRUB 2.14 starting from `/EFI/tare` (see Decisions). Some third-party install scripts look only at `ID` and may refuse `tare`.
