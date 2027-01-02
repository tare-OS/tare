# The installer

Tare's installer is Debian's, with most of its questions answered. This page says what those answers are, what is on the image, and how it differs from Debian's own. For the steps to install Tare, see the [README](../README.md#install).

## What it answers for you

[`debian-preseed.cfg`](../installers/debian-preseed.cfg) has the answers:

| | |
|---|---|
| Formats | The country's dates, numbers, currency, paper size and units. Where the language has no locale for the country, such as English in Portugal, the language's main locale (`en_US`) is used with the country's formats (`pt_PT`), and the installer does not ask which locale |
| Countries | In English, one list of every country. Debian's own has only the countries with an English locale, such as Botswana and Hong Kong, and the others behind **other** and a continent. The other languages keep Debian's short lists, where they have one |
| Keyboard | Still asked. In English, the one suggested is the chosen country's: Portuguese for Portugal, where Debian suggests the American one. It is the American one too for a country that Debian's installer has no keyboard for. Going back from that question to choose another country changes the suggestion. Later on, the installer does not ask again by itself: choose **Configure the keyboard** in its menu |
| Time | The country's time zone, with the clock set from the network |
| Package sources | During the install, the image alone. Afterwards, Debian's mirror (`deb.debian.org`), with security updates, updates and firmware. With Debian's own image, the mirror throughout. From Tare's image, the new system has them in apt's current format, in `/etc/apt/sources.list.d/debian.sources`, signed by Debian's key, and no `/etc/apt/sources.list`. Either way they name [`testing`](#always-testing), not its codename |
| Accounts | No root password: your user gets `sudo` |
| Software | GNOME without the apps below, and Debian's standard tools, upgraded during the install. No popularity contest |

For a country with several languages, the formats come from its main one (Dutch for Belgium).

The last screen has no answer. The installer says that the install is complete and waits for **Continue** before it restarts, so that the USB stick can come out first: a computer that starts from the stick before its disk would start the installer again. On a computer with a graphics card of NVIDIA's and Secure Boot on, one screen comes before it, with [a code to write down](#the-key-of-nvidias-driver).

### The network

With a cable connected, the installer sets up the network by itself and asks nothing. Where there is a network card but no cable with a link, it asks whether to **Set up a network** or **Go on without a network**, instead of going straight to its list of Wi-Fi networks.

An install from the network needs `domain=lan` in the boot line, because the installer asks for the network domain before it has downloaded the answers. The image's answers are read before the network starts, so they give the domain themselves.

## Apps it leaves out

Debian's GNOME comes with these apps, and Tare does not:

- Evolution, the mail app
- GNOME Tweaks
- Firefox ESR and GNOME Web, replaced by Mozilla's Firefox
- Alacritty, a second terminal beside GNOME's Ptyxis
- Parental Controls (`malcontent-gui`)
- GNOME Software and its plugins, replaced by [Tare Store](https://github.com/tare-OS/tare-store), one of [Tare's packages](#tares-packages)

You can install any of them once the system is running.

GNOME's own small apps stay: Calendar, Contacts, Clocks, Weather, Maps, Characters, Connections, Help with its documents, and Tour. So does the Orca screen reader, which the Screen Reader switch in Settings starts. Help and Tour are GNOME's own and describe GNOME as it comes, without Tare's dock. With Tour installed, GNOME greets each new account at its first login and offers the tour.

Tare left most of these out before. A computer that was installed then gets them with one command:

```sh
sudo apt install gnome-calendar gnome-contacts gnome-clocks gnome-weather gnome-maps gnome-characters yelp gnome-user-docs gnome-tour orca
```

GNOME's own wallpapers (`gnome-backgrounds`) are left out the same way: they are large, and Tare's wallpaper and Debian's are enough. `sudo apt install gnome-backgrounds` brings them back.

### How they are left out

The apps are parts of the `gnome-core` package, so the installer installs neither it nor `gnome`. Instead, it lists everything the two ask for on the day of the install, takes those apps out, and installs the rest. The color emoji font, Geoclue and `malcontent` are added to the list by name. Only apps bring them: Characters the font, Weather, Maps and Clocks Geoclue, and Parental Controls `malcontent`. Named, the first two stay when you remove those apps. Geoclue gives the location for the automatic time zone and Night Light. Without `malcontent`, the Apps page of Settings shows an error instead of the apps.

Until the end of the install, an apt pin (`/etc/apt/preferences.d/tare-installer.pref`) keeps the apps from coming back with another package. It also holds back every other terminal and graphical browser, which a package that recommends any one would otherwise bring before Ptyxis and Firefox are there.

apt can fail to install the list, for example when Debian has renamed a package or one now needs an app left out. The installer then installs all of GNOME, and `debian-late.sh` removes the apps at the end. It marks the rest of what `gnome-core` brought as installed on purpose, so that apt's autoremove keeps GNOME.

## Defaults it sets

These come with the package `tare-desktop-settings`, which [`debian-late.sh`](../installers/debian-late.sh) installs at the end of the install. A setting you change in Settings wins.

| | | Where |
|---|---|---|
| NumLock | On, for every user and at the login screen. GNOME starts with it off, and still remembers the state you leave it in. Text consoles and the prompt for a disk's password keep the state the computer starts with | `/etc/dconf/db/tare.d/10-numlock`, `/usr/share/gdm/dconf/95-tare` |
| Screen | Does not blank by itself, where GNOME's does after 5 minutes, so it does not lock by itself either. It still dims | `/etc/dconf/db/tare.d/20-power` |
| Suspend | Not by itself while plugged in, at the login screen too. On battery, after 15 minutes | `/etc/dconf/db/tare.d/20-power` |
| Accent | Yellow, at the login screen too, which stays yellow when you choose another for yourself | `/etc/dconf/db/tare.d/40-look`, `/usr/share/gdm/dconf/95-tare` |
| Style | Dark, where GNOME's is light | `/etc/dconf/db/tare.d/40-look` |

### Tare's packages

`debian-late.sh` installs [Tare's fourteen packages](development.md#tares-packages) with apt, and then runs [the desktop setup](desktop-setup.md). The packages give the system its name, its logos, boot screen and wallpaper, the desktop's settings, the dock, the top bar, the task switcher, the window tiling, Tare Theme, Tare Store and [Git Accounts](https://github.com/tare-OS/tare-git-accounts), the app that signs you in to GitHub and sets git up to use the account.

The image has them in `/tare/packages`. What they depend on comes from the image too, with a network and without one. An install from the network fetches the fourteen from beside the answers.

All fourteen are installed, or none. They are left out when one of the fourteen is missing, or is damaged and cannot be read to its end.

The install then goes on, and the system starts, with Debian's name and look and without the desktop's settings, the dock, the top bar, the task switcher, the window tiling, Tare Theme, Tare Store and Git Accounts. It then has no app store at all: Debian's GNOME Software is not installed either. The install ends with an error, and the installer's log, which is `/var/log/installer/syslog` in the new system, has a line with `debian-late:` that says which one it was. The same happens when apt cannot install them.

To add them later, download the `.deb` files of the [latest release](https://github.com/tare-OS/tare/releases/latest), all but `tare-nvidia-driver.deb`, which is [NVIDIA's driver](desktop-setup.md#cuda-and-nvidias-driver), into a folder of their own, run `sudo apt install ./*.deb` there, and then `sudo bash /usr/share/tare/install.sh`.

### VS Code

VS Code is offered in Tare Store and not installed. Install it from there, or with `sudo apt install code`.

For this, `debian-late.sh` adds three things before the desktop setup runs:

- Microsoft's signing key, checked against its fingerprint. When the key cannot be downloaded, VS Code is left out and the install goes on.
- Microsoft's apt source.
- An app catalogue (`/usr/share/swcatalog/xml/packages.microsoft.com.xml`). Microsoft's repository has none, and the store lists no app without one.

The catalogue's origin is the repository's address, which the store shows as the app's source. Its texts come from the package's description and AppStream file, and its icon, in `/usr/share/swcatalog/icons/packages.microsoft.com/128x128`, is the package's too. Reviews come from GNOME's review server (ODRS), by app ID, as for any app.

The package and VS Code's Flatpaks have different IDs. Tare Store knows that they are one app and shows them as one, with several sources: the list is the store's own, `tare-store-same-apps.xml`.

The catalogue is in `/usr/share/swcatalog`, among the system's own, and not in `/var/lib/swcatalog`: AppStream empties that folder's icons whenever apt brings a newer catalogue.

Firefox has a catalogue of the same kind (`packages.mozilla.org.xml`, with its icon), which `debian-late.sh` writes after the setup has added Mozilla's repository. That repository has none either: without it, the store shows Firefox only while it is installed, and not again once it is removed.

After the setup, `debian-late.sh` runs `tare-sources refresh`, which brings every source of Tare's on the computer up to date with the package `tare-sources`. NVIDIA's source gets the catalogue that lists [NVIDIA's driver](development.md#the-drivers-entry-in-tare-store) that way.

### Claude

Anthropic's desktop app for Claude is offered in the same way: it is in Tare Store and not installed. Install it from there, or with `sudo apt install claude-desktop`.

`debian-late.sh` adds Anthropic's signing key, checked against its fingerprint, Anthropic's apt source (`/etc/apt/sources.list.d/claude-desktop.sources`) and an app catalogue (`/usr/share/swcatalog/xml/downloads.claude.ai.xml`, with the package's icon). When the key cannot be downloaded, Claude is left out and the install goes on. FlatPark has a Flatpak of the app, made by its community from Anthropic's package. Tare Store shows the two as one app with two sources.

## The initramfs is built once

The initramfs is the small system that the computer starts Tare from. Whenever a package with something for it is installed, it is built anew: firmware, Plymouth, Tare's boot screen, the processor's microcode. An install had seven such builds, the later ones about 13 seconds each on the computer they were measured on: over a minute of an install of five, for an initramfs of which only the last was used.

So the install builds it twice: once with the kernel, as Debian's installer does, and once at the end, with all of it. In between, [`debian-hooks.sh`](../installers/debian-hooks.sh) has the new system's own switch for it turned off (`update_initramfs` in `/etc/initramfs-tools/update-initramfs.conf`), from the moment the installer starts to install the software. From [the system image](#the-system-as-one-file) the installer has no such step, and the system brings an initramfs of its own: the switch is turned off as soon as the system is copied, and the install builds the initramfs once. The last build comes after the installer's own last change to it, the microcode, and the switch is on again before it: the file is then as its package has it, and the system builds its initramfs as any Debian does.

Should the last build fail, the install goes on, and the installer's log has a line with `tare` that says so. The system then starts from the initramfs that was built with the kernel, without Tare's boot screen and the microcode until `sudo update-initramfs -u` builds it. From the system image, the one left is the image's own, made without what this computer needs: it has no microcode, and none of the tools that open an encrypted disk, LVM or RAID, so a system on one of those does not start with it.

Tare's own package for the boot screen, `tare-branding`, has the same care wherever it is installed: it chooses the boot screen and leaves the build to the end of apt's run, where Plymouth's own way to choose a theme builds at once and apt's run then builds again.

## The system as one file

Most of an install is apt installing packages one by one, some 1,500 of them, and they come out the same on every computer. On one computer, from a USB stick, such an install took 245 seconds from the creation of the root filesystem to its end, and 114 of them were the two runs of apt for the desktop. So the image can carry the installed system as one file, which the installer copies to the disk.

In QEMU with KVM and a BIOS, from the end of partitioning to the restart, the install takes 167 seconds package by package and 82 from the system image, on the same computer. On the computer they were first measured on, the two took 208 and 87. Of the 82, the copy takes about 34 and the one build of the initramfs about 10. The two installed systems have the same 1,464 packages at the same versions and the same files with capabilities, and `dpkg --verify` lists the same four files in both, each a configuration file that Tare's packages change on purpose. The image with the system in it is 2313.5 MiB, of which the system as one file is 1311.7 MiB and the packages left in the pool are 422.1 MiB. Without it the image is 1964.5 MiB, with 1379.0 MiB of packages. These sizes are from before the pool had [the firmware](#the-computers-firmware), which adds some 270 MiB to either image. From a USB stick, on the computer that took 245 seconds package by package, an install from the system image took 112, also from the creation of the root filesystem to its end. From the end of partitioning it took 106. Of the 106, copying the system and setting it up took 53, and the last steps, with Tare's setup, the firmware and the initramfs, took 40.

The copy is `live-installer`'s own: one `tar` from the mounted file to the disk, with a progress bar that moves by the file. A copy by several `tar` at once, put in the place of that part of Debian's script, was built and measured. It took about 5 seconds off the 82, and was taken out again: that is not worth a change to Debian's own script.

`TARE_SYSTEM_IMAGE=1` (`make iso-system`) makes such an image. Unset or empty, the image has none of what follows. The image also gets the system, `/live/filesystem.squashfs`, with the list of its packages in `/tare/system.packages`, and `live-installer`, the component of Debian's installer that copies such a file to the disk. The packages that the system has are left out of the pool, which keeps what an install still takes from there. The netinst does not have that component, so the build takes it from Debian's stable release, as the installer is. The path of the file is `live-installer`'s own.

[`build-system-image.sh`](../installers/build-system-image.sh) makes the system the way the installer does, so that no part of the setup is written twice. It takes the packages from the image's own pool, in the installer's order of apt runs, and then runs `debian-late.sh`, and so `install.sh`, as an install without a network does. What depends on the computer is left out, and the installer adds it from the pool: the processor's microcode, [the firmware the hardware asks for](#the-computers-firmware), a virtual machine's tools, the tools of LVM, encryption, RAID, Btrfs and XFS, and all of GRUB that is for one kind of firmware, BIOS or UEFI, with shim and `efibootmgr`. Of GRUB, the system has only what both kinds take: the installer's GRUB step first removes the other kind's packages, and fails where they are already installed. The system is in English: other languages' packages are not in it, and [the install adds the chosen one's](#another-language). What each computer has to have of its own is taken out too, such as the machine ID and the certificate's key that `ssl-cert` makes.

The installer has three things to be told once the system is copied, before it adds what the computer needs. So `debian-hooks.sh`, as it loads `live-installer`, also writes a part into the installer's `/usr/lib/post-base-installer.d`, `40copied-system`, which runs its step `copied`. The step turns the initramfs switch off, so that the initramfs is [built once](#the-initramfs-is-built-once). It also clears the way for the installer's firmware step, which copies the installer's own loose firmware files to the new system and stops at the first it cannot copy, before it gets to the computer's firmware and microcode. Where the new system already has a file's name as a link, from a package, the step removes the installer's file. And it puts back the link to the system's locale, for [another language](#another-language).

### Another language

Two things that an install package by package gets from Debian's installer are missing once the system is copied, and `debian-hooks.sh` puts both back.

`live-installer` leaves `/etc/default/locale` out of the copy. That file is a link to `/etc/locale.conf`, and systemd would make the link again only as the new system starts. The setup reads the language from it during the install. So the step `copied` makes the link again, as Debian's `locales` package has it. Without it the setup would find no language: it would add no language pack, and would not set the formats of a country other than the language's own, which also matters to an English install outside the United States.

The installer's software step, `pkgsel`, does not run after `live-installer`, and it is the one that installs a language's packages. So the step `late` runs Debian's `tasksel --new-install` itself, the way `pkgsel` calls it, before the setup. `tasksel` picks the tasks of the chosen language, `task-portuguese` and `task-portuguese-desktop` for Portuguese, and installs them from the pool. Where the installer has the disc mounted as a CD, it is unmounted for that run and mounted again after it, as the installer does for its own package installs, so that apt can mount it itself. The setup then adds Firefox's and LibreOffice's language packs as in any install. Should `tasksel` fail, the installer's log says that the language's packages are not installed, and the install goes on.

The copied system is not finished until `debian-late.sh` has run in it. Until then it has `/etc/apt/apt.conf.d/00tare-install`, which hides `/etc/apt/sources.list.d` from apt, so that no run of apt during the install reaches for the network. The file is also how the scripts know that the system came from the image. `debian-hooks.sh` keeps a copy of it in the installer's memory, and puts it back when the step `late` is run again from the installer's menu, so that the second run is like the first. `debian-late.sh` removes it and runs the same setup again, which already puts back only what is missing. Here it does not run `apt-get update`, and it checks that Tare's fourteen packages are there instead of installing them. What is left is what depends on the answers, such as the country's formats and the first account, and on the computer: with UEFI, GRUB's folder gets Tare's name, and the certificate is made.

Copying the system need not wait for the disc. From the installer's network step on, [`debian-hooks.sh`](../installers/debian-hooks.sh) reads the file into the kernel's file cache, in the background, while the questions are still being answered. It does so only when the memory that is available holds the whole file and 1 GiB more for the installer. With less, what was read first would be gone before it is used, and the installer's log says that the file is not read ahead. Should `live-installer` not load, the log says so and the step fails: the installer stops at its message that the command failed, before it partitions a disk. That install cannot be finished, as the pool no longer has the packages that the system has. The installer itself does go on to partition from that message when told to continue.

Releases publish the image with the system. It is larger than the 2 GiB a GitHub release takes for one file, so it is [published at `download.tareos.dev`](development.md#the-image), and the release has its checksum. To build one on GitHub without a release, run the [Image workflow](development.md#test-on-github) with `system_image` set.

## The computer's firmware

Debian's installer finds the firmware packages that a computer needs. It reads the kernel's log for the files that a driver asked for and did not get, and it compares the computer's devices with the lists that each firmware package has of the devices it is for. What it finds it takes from the image's `/firmware` folder and keeps in `/var/cache/firmware`, and its software step, `pkgsel`, installs those files in the new system. The processor's microcode it installs by itself, at the end.

The `/firmware` folder is the stable release's, as the installer is: its files are months older than the kernel and the drivers of testing, which ask for files that the older packages do not have. So the image's pool also has testing's package for each name in that folder, some 270 MiB of them, and [`debian-hooks.sh`](../installers/debian-hooks.sh) installs from the pool what the installer found. The installer still does the finding, so a computer gets only the firmware packages that it needs, and the install stays as quick: apt installs a few packages more. The installer's own file of a package that came from the pool is removed, so that the older one is not installed over it. Where the new system already has the package, the installer's file is removed too.

The installer's files stay the way out. A package that the pool does not have keeps its file, and so do all of them when apt fails, and those files are installed as Debian installs them. The installer's log says which packages came from the pool and what went wrong, in lines with `tare`.

In an install package by package, the step `packages` does this, and `pkgsel` then installs what is left. Once [the system is copied](#the-system-as-one-file), `pkgsel` does not run, so nothing would install the firmware that the installer found: the new system would have the microcode and no firmware package, and a laptop that was installed so did not start again. There the step `late` installs from the pool and then runs the installer's own firmware part, `/usr/lib/pre-pkgsel.d/50install-firmware`, for what is left.

The build takes the names from the installer's list, `/firmware/Contents-firmware`. For a name that testing does not have, the build says so, and an install takes the installer's file of it. The system as one file has no firmware package, since firmware depends on the computer: the build stops when the pool lacks one of them.

Afterwards the firmware is updated as any package, from Debian's mirror.

## The key of NVIDIA's driver

The install does not install [NVIDIA's driver](desktop-setup.md#cuda-and-nvidias-driver). On a computer that has a graphics card of NVIDIA's, with Secure Boot on, it does the one thing for it that needs a restart and someone at the computer, while both are there anyway.

With Secure Boot on, the kernel loads a driver only when the firmware knows the key it is signed with. NVIDIA's driver is built on the computer, by DKMS, and signed with a key that is made there. The firmware takes such a key only from someone at the computer: it is handed over with a code, and at the next start a blue screen of the boot loader asks for the same code. Someone who installs the driver later would have to restart twice, once for that screen.

So the installer's last stage, after the initramfs is built, runs the step `key` of [`debian-hooks.sh`](../installers/debian-hooks.sh):

1. It looks for a PCI device of NVIDIA's that drives a screen. Without one it does nothing, and neither does it where Secure Boot is off or the computer has no UEFI.
2. It makes the key in the new system, `/var/lib/dkms/mok.key` and `mok.pub`, with the command DKMS makes it with. DKMS makes a key only where there is none, so this is the one it signs the driver with later.
3. It makes a code of four digits, each 1 to 9. The blue screen reads every keyboard as an American one, and those keys are where they are on all of them.
4. It has `mokutil` hand the key to the firmware with the code, and tell the blue screen to wait for someone. Left alone, that screen goes after ten seconds, and the request with it.
5. It shows the code, with what to choose on the blue screen, and goes on to the installer's last screen once **Continue** is chosen.

After the restart, before Tare starts for the first time, the blue screen comes up: **Perform MOK management**, in English. Choose **Enroll MOK**, **Continue** and **Yes**, type the code and press Enter, and choose **Reboot**. **Continue boot**, its first line, leaves the key out: Tare starts as ever, and once the driver is installed, `sudo dpkg-reconfigure tare-nvidia-driver` asks again.

- **The code is lined up to be shown before the firmware is asked.** Where the installer would not show it, as with answers given beforehand that mark `tare/driver-key` as seen, the firmware is not asked: the blue screen would wait for a code that nobody has. An install with nobody at it that does ask has a computer that waits at that screen at its first start.
- **The installer does not keep the code.** It is in the installer's memory until the restart, for the step run again from the installer's menu, which shows it again. It is not in the installer's log, nor in the answers that the installer leaves in the new system.
- **Nothing of this stops the install.** Whatever happens, the installer's log has one line with `tare` that says what: no card, no Secure Boot, the key asked for, or what went wrong.
- **An answer can say that there is a card**: `d-i tare/nvidia-card boolean true`, for a computer that gets its card later. It is how [the install test](development.md#secure-boot) tries this step, in a virtual machine, which has no such card.

## What is on the image

The image is the netinst image of Debian's stable release, checked against Debian's signed checksums. [`build-debian-iso.sh`](../installers/build-debian-iso.sh) replaces its packages and adds Tare's files.

- **The installer** is the stable release's, which Debian releases as one tested piece. Its banner names that release.
- **The packages** are testing's, some 2,150 of them: the base system, GNOME, what the desktop setup installs, and what the installer adds for each of its languages. Firefox, its language packs and `gh` come from Mozilla's and GitHub's own repositories, with those repositories' package lists. Eleven packages that the system works without (jq, ripgrep, ShellCheck, shfmt, Starship, rustup, fastfetch, Document Scanner, Boxes, Amberol, fingerprint sign-in) may be missing from testing on the day of the build: see [a tool that testing does not have](#a-tool-that-testing-does-not-have).
- **Firmware**: testing's package for each that the installer's own `/firmware` folder has, in the pool with the other packages. An install takes from there [what the computer needs](#the-computers-firmware).
- **The desktop setup's downloads**, which are small: the signing keys of Mozilla's, GitHub's, Microsoft's, Anthropic's, NVIDIA's and Docker's repositories, and the files of the two Flatpak remotes. Anything not there is downloaded.
- **Tare's scripts**: the answers, `debian-hooks.sh`, which runs inside the installer, and `debian-late.sh` and `install.sh`, which run in the new system. An install from the network downloads them from beside the answers.
- **Tare's packages**, in `/tare/packages`: the fourteen that are [installed before the desktop setup](#tares-packages). The dock, the top bar, the task switcher and the window tiling are four of them, and the image is not built while the GNOME Shell of Debian testing is one that any of the four does not list as its own. True USB Write Progress, in `tare-desktop-settings`, does not stop the build: the build says when it does not list that GNOME Shell, and GNOME leaves it off until it finds an update of it.

To stay small, the image leaves out GNOME's own wallpapers, the extra weights of the Noto fonts, LibreOffice's help in languages other than English (its Help menu opens the help on the web), and GIMP's manual, which one language's packages recommend.

### A tool that testing does not have

Debian takes a package out of testing while it has a serious bug, and puts it back once the bug is fixed. Eleven packages that the setup installs can be missing on the day an image is built. The build names each one that is, as it finds out and again at its end.

| Tool | While testing does not have it |
|---|---|
| jq, ripgrep, ShellCheck, shfmt, Starship, fastfetch | The image has its maker's latest release in its place |
| rustup, Amberol | The image has Debian's own package from another place of Debian's, or is made without it when no place has one |
| Document Scanner | The image has Debian's own package from another place of Debian's. When no place has one, the build stops: no image is written without Document Scanner |
| Boxes, fingerprint sign-in | The image is built without it |

#### A maker's release

A maker's release comes from the tool's own project on GitHub. The build downloads the release's file for Linux, checks it against the SHA-256 that GitHub gives for that file, and makes a package of it that goes to the image's pool with Debian's packages. The build stops when the release cannot be taken or does not have that checksum, so that no image is written without the tool by mistake.

The package has Debian's name for the tool, so the setup installs it as it would Debian's. It holds the program alone, in `/usr/bin`: no manual page and no shell completions. Its version is `0~tare` followed by the maker's own, for example `0~tare1.28.1`, which is below any version that Debian gives. Once testing has the tool again, an ordinary upgrade installs Debian's package in its place, and nothing of the other is left. Until then the tool stays at the version the image had.

#### Debian's package from another place

rustup, Amberol and Document Scanner have no such release. The build looks for Debian's own package in these places, in this order, and takes the first one that installs on testing:

1. Debian unstable, which most often still has a package that testing lost.
2. Testing as it was 7, 30, 90 and 180 days ago, from [Debian's snapshots](https://snapshot.debian.org), which keep every package Debian ever had.

A second apt reads these places, with settings and lists of its own. It downloads the package and checks it against the place's list, which Debian's archive key signed. The image's apt then tries the package on an empty system with testing's packages. One that asks for a library testing does not have is passed over, and the next place is asked. The package that fits goes to the pool, and what it depends on comes from testing with the rest of the system.

Nothing else is taken from those places, and the new system does not have them among its sources. The package is Debian's, with Debian's version, so an upgrade replaces it once testing has a newer one.

#### What this does not cover

This is for installs from the image. An [install from the network](../README.md#install-from-the-network) takes its packages from Debian's mirror, and [leaves out](desktop-setup.md) a tool that testing does not have.

The build asks GitHub's API which release is the latest. GitHub answers 60 such questions an hour without a token, counted by network address. `GH_TOKEN`, where it is set, goes to the API with each question; the release and image workflows set it.

### Always testing

Debian testing has a codename, `forky` today, which stays behind with that Debian when it is released. So the new system's sources name `testing`, `testing-updates` and `testing-security`, and the system follows testing across Debian's releases.

- From Tare's image, `debian-late.sh` writes them so.
- From Debian's own image, its installer writes the codename to `/etc/apt/sources.list`, and `debian-late.sh` puts testing's names in its place. It changes all of Debian's entries or none. Where one of them names another suite, such as `forky-backports`, or a mirror of Debian's at another address, the file stays as it is. The install goes on and ends with an error, and the installer's log has a line with `debian-late:` that names the entry.

When testing gets a new codename, apt updates nothing from it until someone accepts that. The package `tare-release` has the setting that does, `/etc/apt/apt.conf.d/60tare-testing`. It is for every source on the computer, and for the codename alone: apt checks each source's signature as before. To be asked again, put this in a file of your own with a later name, such as `/etc/apt/apt.conf.d/90local`:

```
Acquire::AllowReleaseInfoChange::Codename "false";
```

The system's own codename, which `lsb_release -cs` gives, is Debian's too. `tare-release` takes it from Debian's name file, which it keeps as `/usr/lib/os-release.debian`, when it is set up and each time `base-files` updates that file. So `dpkg --verify` lists `/usr/lib/os-release` as changed.

Only Debian's packages follow testing. Tare's own fourteen come from Tare's repository, and their source, `/etc/apt/sources.list.d/tare.sources`, names `tare`. They change when Tare makes a release, whatever Debian does.

In the weeks after a Debian release, testing takes in the changes that Debian held back for it. Expect more and larger updates then, and sometimes a package that waits for another.

All of this is for a computer installed from the image of v0.4.0 or later. One installed from an older image keeps the codename in its sources, so it stays on that Debian once it is released, and its source of Tare's own updates no longer answers. Install it again, or [change its sources by hand](always-testing-design.md#computers-installed-before).

[The design](always-testing-design.md) says why, and what was tried.

### Installing from the image alone

The system is the same with a network and without one: Debian's mirror is not used during the install, so nothing comes in a newer version than the image's own. Once the system is running, it takes newer packages from the mirror, with Tare Store's updates.

The image's package index is not signed, because Debian's own for testing stops being valid a week after it is made. The new system trusts the image only during the install: at the end, the image's line in the package sources is turned off.

The Debian installer always writes `/etc/apt/sources.list`, in apt's older format, and apt offers to convert that file (`apt modernize-sources`) whatever is in it, the comments the installer leaves there too. Tare writes Debian's sources itself, in the current format, to `debian.sources`. Once the installer has changed `sources.list` for the last time and it names no source any more, Tare removes it. From Debian's own image the installer writes the mirror there itself, and the file stays, with [testing's names](#always-testing) in it: `apt modernize-sources` converts it on the new system.

The build stops if the installer's kernel and the kernel module packages on the image are of different versions. That fault makes an installer stop at "No kernel modules were found".

### Boot menu entries

Debian's other menu entries are left out. The expert, automated and high-contrast installs are not the install the answers are for. Neither is the one with speech synthesis, which is the text installer read aloud. So Tare has no install yet for someone who cannot see the screen; the installed system has the Orca screen reader.

## How it looks

- **Installer.** GNOME's font, [Adwaita Sans](../installers/AdwaitaSans-Regular.ttf) (from adwaita-fonts 51.0), and dark colours with a brass accent, under [Tare's banner](../logos/tare-banner.png): [its mark](../logos/tare-logo.svg) in the glow and over the dial of the [dark wallpaper](../logos/tare-wallpaper-dark.svg). The installer centres the banner and stretches its edges to the sides of the screen, so the art fades out to the page's own colour there. The icons beside [notes](../logos/tare-note.png) and [warnings](../logos/tare-warning.png) are brass too. A [fontconfig rule](../installers/debian-installer-fonts.conf) puts the font ahead of the installer's own, and the colours are added to its [GTK settings](../installers/debian-installer-gtkrc). Debian's own dark theme is not used: it is its high-contrast one, with large print, and it installs the MATE desktop.
- **Resolution.** With UEFI, the boot menu and the installer use full HD where the screen has it, 4K screens included, and otherwise the screen's own resolution. With a BIOS, the installer uses 1024 by 768. Debian's own use 800 by 600. The [menu's background](../logos/tare-menu.png) has the banner's glow round the mark, in its bottom right corner. It is cut to the screen and not stretched.
- **Boot screen.** The package `tare-branding` makes and sets a Plymouth theme, `tare`, when it is installed: Plymouth's spinner with [Tare's mark](../logos/tare-boot.png) in brass. The mark is at the foot of the screen, under the maker's logo, or in the middle where the firmware has no logo (a virtual machine, a BIOS). Its text, which shows while updates are installed, is in Cantarell. The package has a hook of its own, `tare-boot-fonts`, that puts the font in the initramfs: Debian's hook has it there only for its own themes, and without it each letter is a box.
