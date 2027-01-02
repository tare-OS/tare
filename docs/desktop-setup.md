# The desktop setup

The desktop setup, [`install.sh`](../installers/install.sh), adds to Debian's GNOME the programs that make it Tare's. The installer runs it at the end of the install, as root and for every account, so the first login finds the desktop ready and has nothing to run.

The desktop's settings are not the setup's. They come with a package, `tare-desktop-settings`, which the installer installs just before the setup runs, with [Tare's other packages](development.md#tares-packages). The dock, the top bar, the task switcher, the window tiling, Tare Theme and Tare Store are six of those.

## What it sets up

It has five steps:

| | |
|---|---|
| System packages | git, the GitHub CLI, make, jq, ripgrep, ShellCheck and shfmt, for a terminal, Starship, the prompt, rustup, which installs [Rust's own release](#rust-and-docker-from-their-makers), fastfetch, which shows the system beside Tare's mark, Extension Manager, to manage GNOME's extensions, [Boxes](#boxes), for virtual machines, [Amberol](#amberol), the music player, [fingerprint sign-in](#fingerprint-sign-in), and systemd-coredump, with [crash dumps off](#crash-dumps) |
| Firefox | Mozilla's own, in the system's language, in place of Debian's Firefox ESR |
| LibreOffice | Writer, Calc and Impress, in the system's language, with GNOME's Document Scanner |
| Tare Store | Flatpak, with the apps of Flathub and FlatPark for [Tare Store](https://github.com/tare-OS/tare-store) to offer. The store is Tare's package `tare-store`, which is installed before the setup and takes the place of Debian's GNOME Software |
| Desktop settings | The settings that depend on what the steps before installed, which the package's script makes, and the spacing of the window buttons and True USB Write Progress for the accounts that are there |

What the first four steps install comes in one run of apt, in the first of them, once every repository is there. One run for each step took several times as long: each reads apt's lists anew and ends with its own round of what follows an install, such as the index of the manual. When apt cannot make that run, because of one package, it installs nothing of it, and each step installs its own: the step with that package then fails, and the others do not.

The system works without eleven of these packages: jq, ripgrep, ShellCheck, shfmt, Starship, rustup, fastfetch, Boxes (`gnome-boxes`), Amberol (`amberol`), fingerprint sign-in (`libpam-fprintd`) and Document Scanner (`simple-scan`). Debian takes a package out of testing while it has a serious bug, and puts it back once the bug is fixed. While testing does not have one of the eleven, the setup installs the rest and names the one it left out. Without Starship the shell keeps its plain prompt. Once the package is back, `sudo apt install` with its name adds it. Boxes is the exception: [run the setup again](#run-it-again), since apt alone also brings [the two packages the setup leaves out](#boxes). Tare's image has all but Boxes and fingerprint sign-in either way: where testing does not have one, [the image has its maker's release, or Debian's package from another place](installer.md#a-tool-that-testing-does-not-have), which the setup installs as it would testing's package. Four can still be missing from an image: rustup and Amberol, each when Debian has it nowhere, and Boxes and fingerprint sign-in, each when the image was built while testing did not have it.

## The dock, the top bar, the task switcher, the window tiling and the theme

Each is a package of its own, made from a release of its project. The theme's release makes two:

| | |
|---|---|
| `gnome-shell-extension-tare-dock` | [Tare Dock](https://github.com/tare-OS/tare-dock), the dock, which also keeps GNOME's overview closed when you log in |
| `gnome-shell-extension-tare-topbar` | [Tare Topbar](https://github.com/tare-OS/tare-topbar): tray icons, the battery of Bluetooth devices, and a top bar that hides |
| `gnome-shell-extension-tare-task-switcher` | [Tare Task Switcher](https://github.com/tare-OS/tare-task-switcher), which takes the place of GNOME's window switcher: Alt+Tab goes through the open windows as large pictures, one behind the other |
| `gnome-shell-extension-tare-tiling` | [Tare Tiling](https://github.com/tare-OS/tare-tiling), which tiles windows in halves and quarters: drag one to an edge or a corner of the screen, or press Super with an arrow key, and it offers the other windows for the space that is left |
| `tare-theme` | [Tare Theme](https://github.com/tare-OS/tare-theme): Tare's icons and pointer, with folders in each accent's colour |
| `tare-icons` | [The icon service](icon-service.md) of Tare Theme, which gives the icons of other apps Tare's colours |

Each extension starts with Tare's settings as its own defaults. `tare-desktop-settings` adds two for the top bar: its background is solid (Opacity at 100%) and takes the main colour of the window or wallpaper behind it (Match What Is Behind). What you choose in the top bar's settings wins. The package recommends the six, so they come with it, and you can remove any of them, as with `sudo apt remove gnome-shell-extension-tare-topbar`. Without the task switcher, Alt+Tab is GNOME's own again, and without the window tiling, GNOME tiles windows itself, in halves only.

The task switcher took the place of Coverflow Alt-Tab, which it is made from, in Tare 0.4.0. An account that had Coverflow Alt-Tab keeps its copy, switched off, and Extension Manager removes it. If you changed which extensions are on, your own list wins: Coverflow Alt-Tab stays on, and you switch it off and Tare Task Switcher on in Extension Manager. Have only one of the two on, for both take Alt+Tab.

The window tiling took the place of Tiling Assistant in the same way, also in Tare 0.4.0. It starts with its own defaults, and your settings and layouts of Tiling Assistant stay with Tiling Assistant. Have only one of the two on, for both take the same shortcuts.

## True USB Write Progress

[True USB Write Progress](https://github.com/ktauchathuranga/true-usb-progress) shows in the top bar what is still being written to a USB drive, so you know when it is safe to take out. It is another project's, so it is no package of its own. Each account has its own copy, in `~/.local/share/gnome-shell/extensions`, because GNOME updates only the extensions it finds there: it looks on extensions.gnome.org when you log in and once a day, and an update is in place at the next login. Those updates do not come from Tare, which has not tried them.

It is switched on, and has no settings. Extension Manager switches it off or removes it, for your account alone. Tare does not put back what you remove, unless you [run the setup again](#run-it-again).

After Debian moves to a new GNOME, it can be off for a while, until its project has a version for it.

An account made before Tare had it does not get it from an update of Tare. Running the setup again adds it, and Extension Manager can install it too. If you changed which extensions are on, your own list wins: switch it on in Extension Manager.

## What the package sets

`tare-desktop-settings` has the settings that are the same on every computer, as files:

| | |
|---|---|
| GNOME's defaults | NumLock on, the screen and suspend, the dock, the top bar, the task switcher, the window tiling and True USB Write Progress switched on, the top bar's background, the window buttons, Super+D for the desktop, Super+E for the default file manager, Super+R for the default terminal, the dark style, and the yellow accent, also at the login screen |
| Shell and prompt | Bash's history settings, the Starship prompt, and `neofetch` as a name for fastfetch, unless you installed neofetch yourself |
| GRUB | Its menu hidden, with the boot screen in place of the kernel's messages: press `Esc` while the computer starts to see the menu |
| Music files | FLAC and Ogg files open in [Amberol](#amberol), as the other music files do |
| Crash dumps | [Off](#crash-dumps): nothing of a program that crashes is kept |
| Theme service | GTK 3 apps in GNOME's light or dark style. The icons, the folders and GTK 3 apps follow the accent you choose |
| App catalogue | Its icons made PNG after each update of apt's lists, because GTK does not draw JPEG XL |

Its script, `/usr/libexec/tare/desktop-settings`, makes the settings that depend on what is installed:

| | |
|---|---|
| The dock | Firefox, Files, LibreOffice, Terminal and Tare Store, where they are installed |
| Icons and pointer | Tare's, as GNOME's defaults, while their package is installed |
| Accent rules | The rules that give GTK 3 apps the accent, read from the GTK 3 that is installed |
| LibreOffice's launcher | One launcher for all of LibreOffice, with Tare's icon |

dpkg runs the script when the package is set up or updated, and whenever a launcher in `/usr/share/applications` or GTK 3's library changes, or Tare Theme is installed or removed. So an update of LibreOffice or GTK 3 makes its part again. The setup runs it once more as its last step.

The boot screen itself, the logos and the wallpaper come with another package, `tare-branding`. So does Tare's mark as text, with the defaults that make fastfetch show it, `/etc/xdg/fastfetch/config.jsonc`. A configuration of your own, in `~/.config/fastfetch`, is read in their place.

## Where it comes from

Every program is a package: Debian's, except for Firefox and the GitHub CLI, which come from Mozilla's and GitHub's own apt repositories. So apt updates all of them, with Tare Store's updates. NVIDIA's and Docker's apt repositories are sources as well, with nothing installed from them ([CUDA and NVIDIA's driver](#cuda-and-nvidias-driver), [Docker](#rust-and-docker-from-their-makers)).

The dock, the top bar, the task switcher, the theme and the store are packages too, Tare's own, so apt updates them with the rest once [Tare's apt source](development.md#tares-packages) is turned on. The installer image has all of it, so an install from the image downloads nothing.

## Rust and Docker from their makers

Debian testing has Rust and Docker in an older release than their makers'. For Rust, the setup installs rustup, which downloads Rust's own release for you, into your home folder. For Docker, it adds Docker's apt repository:

```sh
rustup default stable              # Rust: the compiler and cargo
sudo apt install docker-ce         # Docker's own engine, with its command-line tool
```

- **rustup** is Debian's package. The Rust it downloads is Rust's own current release, and `rustup update` keeps it current. It needs a network the first time: it comes with no Rust. It cannot be installed beside Debian's `rustc` and `cargo`.
- **Docker's repository is a source with nothing installed from it.** It is the one for Debian's stable release, the newest Docker has, and its packages install on testing today. After Debian's next release it goes on naming this one until an update of Tare changes it. It gives only what Debian does not have: a package that both have stays Debian's (`/etc/apt/preferences.d/docker.pref`). `docker-ce` cannot be installed beside Debian's `docker.io`.

To do without the repository, run `sudo tare-sources remove docker`. It removes the source, its key and `docker.pref`. Running the setup again puts them back.

## Boxes

[Boxes](https://apps.gnome.org/Boxes/) is GNOME's app for virtual machines. It is Debian's package, `gnome-boxes`, and what runs the machines comes with it:

- **libvirt's daemons**, which run as root.
- **A default virtual network**, libvirt's own.
- **The `iptables` package.**

Of what libvirt recommends, two packages are left out: its storage drivers for LVM and iSCSI, `libvirt-daemon-driver-storage-logical` and `libvirt-daemon-driver-storage-iscsi`. They bring `lvm2` and `open-iscsi`, the tools of disks that most computers do not have: the installer adds `lvm2` only where the disks use it. Boxes needs neither, since it keeps its machines as files in your home folder. To add the two:

```sh
sudo apt install libvirt-daemon-driver-storage-logical libvirt-daemon-driver-storage-iscsi
```

The setup never removes one that is installed.

To remove Boxes and what came with it:

```sh
sudo apt remove gnome-boxes
sudo apt autoremove
```

To have it back, [run the setup again](#run-it-again). `sudo apt install gnome-boxes` alone also installs the two drivers, with `lvm2` and `open-iscsi`.

A computer that was installed before Tare had Boxes gets it when you [run the setup again](#run-it-again), and not from an update.

## Amberol

[Amberol](https://apps.gnome.org/Amberol/) is a small music player. It is Debian's package, `amberol`. It plays the files and folders you give it, and keeps no library: open a music file in Files and it plays.

Amberol's launcher names the types it plays, MP3, M4A, AAC, WAV, Opus and Vorbis among them, and GNOME opens those in it. Two it would not: FLAC (`audio/flac`) and Ogg (`audio/ogg`) open in Firefox, which names them too. So `tare-desktop-settings` has a list of defaults with those two, `/etc/xdg/gnome-mimeapps.list`, which GNOME reads before its own.

A choice of your own wins: in Files, "Open With" and then "Always use for this file type". It is kept in `~/.config/mimeapps.list`.

Amberol is not in the dock. To remove it:

```sh
sudo apt remove amberol
```

The two types then open in Firefox again: a default that names an app which is not installed is passed over.

A computer that was installed before Tare had Amberol gets it when you [run the setup again](#run-it-again), and not from an update.

## Fingerprint sign-in

On a computer with a fingerprint reader, you can sign in with a finger. The setup installs Debian's `libpam-fprintd`, which brings `fprintd`, the service that reads the finger.

To use it, open Settings, then System, then Users, and choose "Fingerprint Login". The login screen and the lock screen then take a finger or the password.

- **Not every reader works.** `fprintd` uses libfprint, which has [a list of the readers it supports](https://fprint.freedesktop.org/supported-devices.html). With no reader that it knows, Settings does not show the choice, and nothing runs.
- **Your saved passwords still need the password.** After a sign-in with a finger, GNOME asks for your password the first time an app needs the keyring.
- **`sudo` asks for the password.** Debian has the fingerprint off there, and the setup leaves it so. To have it there too, run `sudo pam-auth-update` and choose "Fingerprint authentication".

To remove it:

```sh
sudo apt remove libpam-fprintd fprintd
```

A computer that was installed before Tare had this gets it when you [run the setup again](#run-it-again), and not from an update.

## Crash dumps

When a program crashes, Linux can save what it had in memory at that moment: a crash dump, or core dump. A developer reads it to find the fault. `systemd-coredump` is the program that takes the dumps, and Tare installs it switched off.

While it is off, nothing of a program that crashes is kept, and nothing of it is read. The journal gets one line that says which program crashed. A dump has everything the program had in memory, which can be a password or a document, so Tare does not keep them unless you ask.

What keeps it off is one file of `tare-desktop-settings`, `/etc/systemd/coredump.conf.d/tare-coredump-off.conf`, with two settings:

```ini
[Coredump]
Storage=none
ProcessSizeMax=0
```

To switch crash dumps on, delete the file:

```sh
sudo rm /etc/systemd/coredump.conf.d/tare-coredump-off.conf
```

It holds from the next crash on, with no restart. The file stays deleted through updates, and the setup does not put it back.

With crash dumps on:

- **Each dump is a file** in `/var/lib/systemd/coredump`, compressed. The user whose program it was can read it, and so can root.
- **The journal gets a stack trace** of each crash.
- **`coredumpctl` lists them**, and `coredumpctl info` shows one. `coredumpctl debug` opens one in `gdb`, which is not installed: `sudo apt install gdb`.
- **They take at most a tenth of the disk**, and never more than 4 GiB. systemd deletes each after two weeks.

To switch them off again, write the file back:

```sh
printf '[Coredump]\nStorage=none\nProcessSizeMax=0\n' | sudo tee /etc/systemd/coredump.conf.d/tare-coredump-off.conf
```

The dumps already kept stay until systemd deletes them. To delete them now: `sudo rm -f /var/lib/systemd/coredump/*`.

The setup installs `systemd-coredump` only while that file is there, so it never switches crash dumps on. A computer that was installed before Tare had this gets the file from an update, and the program when you [run the setup again](#run-it-again).

## CUDA and NVIDIA's driver

Debian testing has no CUDA toolkit and only an old NVIDIA driver, in a section Tare does not turn on. So the setup adds NVIDIA's own apt repository as a source, on x86-64, and installs nothing from it:

```sh
sudo apt install cuda-toolkit                        # CUDA: the compiler and the libraries
sudo apt install tare-nvidia-driver                  # the driver, built for the running kernel
sudo apt install nvidia-container-toolkit            # NVIDIA cards in containers
```

- **`tare-nvidia-driver` is Tare's own package**, and **NVIDIA Graphics Driver** in Tare Store. It installs NVIDIA's `nvidia-open`, for the GTX 16 and RTX 20 series and newer, and the kernel's headers, which the driver needs and does not ask for itself: without `linux-headers-amd64` it installs and its module is never built.
- **Do not install it for an older card**, such as those of the GTX 900 and 10 series. It does not work with them, and it turns off the open driver that they use.
- **A restart is needed** before the driver starts: until then the kernel has the screen on another driver.
- **With Secure Boot on**, the module that is built here is signed with a key of this computer, which the firmware has to be told about once, by someone at the computer. On a computer with an NVIDIA card, [the installer has asked for that already](installer.md#the-key-of-nvidias-driver), and the first start after the install took the key. Where it did not, the package says so when it is installed, and `sudo dpkg-reconfigure tare-nvidia-driver` asks, in a terminal. Tare Store asks from the driver's page, with **Enable**. Either shows a code of four digits. The next start then stops at a blue screen, **Perform MOK management**, in English, and waits. Choose **Enroll MOK**, **Continue** and **Yes** there, type the code and press Enter, and choose **Reboot**. Until then the driver does not start and the screen is slow and plain. **Continue boot**, the first line of that screen, leaves the key out, and the same command or the store asks again.
- **The repository is the one for Debian's stable release**, the newest NVIDIA has: it has none for testing. Its packages install on testing today, and may stop doing so when testing's libraries move ahead of stable's. After Debian's next release, an update of Tare moves the source to the new one, once NVIDIA has it. Nobody has tried the driver on Tare with an NVIDIA card.
- **Debian's `dkms` stays** the one apt installs, though NVIDIA's repository has a newer one (`/etc/apt/preferences.d/nvidia.pref`). `firmware-nvidia-gsp`, where Debian's is installed, is updated to NVIDIA's: the driver asks for its own version of it.

To do without the repository, run `sudo tare-sources remove nvidia`. It removes the source, its key and `nvidia.pref`. Running the setup again puts them back.

For AMD cards nothing is added: Debian testing has ROCm's parts as packages of its own, `hipcc`, `libamdhip64-dev`, `librocblas-dev` and `rocminfo` among them.

## Where it goes

Settings and files are made once, for every account. The package's own files are in `/usr`, with links to them in `/etc` where a program reads them from there.

| | | From |
|---|---|---|
| The dock, the top bar and the task switcher | `/usr/share/gnome-shell/extensions`, where GNOME looks for the system's extensions. Extension Manager shows them and switches them on and off | Their packages |
| Tare's icons and pointer | `/usr/share/icons`, the one system folder where X11 programs look for a pointer and Flatpak apps for icons. The folder icons are the installed Adwaita's, in each accent's colour: the package makes them when it is set up, and again after each update of Adwaita | Their package |
| GNOME settings | `/etc/dconf/db/tare.d`, a dconf database of Tare's own, which `/etc/dconf/profile/user` names after your own. A setting you change is yours and wins; `dconf reset` gives the default back | The package. Its script writes the dock (`45-dock`) and the icons and pointer (`46-icons`) |
| LibreOffice's launcher | `/usr/local/share/applications`, where GNOME looks before `/usr/share`, with its icon in `/usr/local/share/icons` | The package's script |
| Theme service | `/usr/lib/systemd/user`, enabled for every user and not for the login screen. It makes icons and GTK 3 apps follow the accent, and GTK 3 apps the light or dark style. [The theme service](theme-service.md) says what follows when, and how to turn it off | The package. Its script writes the accent rules, in `/var/lib/tare` |
| Icon service | `/usr/lib/systemd/user`, enabled for every user and not for the login screen. It writes icons in each user's `~/.local/share/icons`. [The icon service](icon-service.md) says which, and how to turn it off | Its package |
| Shell and prompt | `/usr/share/tare/bashrc`, which every interactive Bash reads through one line in `/etc/bash.bashrc`, with Starship's settings beside it. Your `~/.bashrc` is read after it and wins: Debian's own sets a shorter history | The package. Its script adds the line |
| GRUB | `/etc/default/grub.d/tare-boot.cfg`. To see GRUB's menu at every start, delete the file and run `sudo update-grub`. That also brings back GRUB's lines "Loading Linux ..." and "Loading initial ramdisk ...", which the file has GRUB leave out of a normal start, with `/usr/share/tare/grub/grub-mkconfig_lib`. The advanced options always show them | The package |
| Music files | `/etc/xdg/gnome-mimeapps.list`, a link to `/usr/share/tare/mimeapps.list`: the apps that open FLAC and Ogg files, which GNOME reads before its own list and after your `~/.config/mimeapps.list` | The package |
| Crash dumps | `/etc/systemd/coredump.conf.d/tare-coredump-off.conf`, which keeps them off. To have them, [delete the file](#crash-dumps) | The package |

The setup writes two things to home folders: `~/.config/gtk-4.0/gtk.css`, for the spacing of the window buttons, which GTK 4 reads only from there, and [True USB Write Progress](#true-usb-write-progress). New accounts get them from `/etc/skel`, where the package has them. Each account already there gets from the setup the ones it does not have. The theme service writes its own files later, when you log in.

## Run it again

The package has the setup, to run again by hand:

```bash
sudo bash /usr/share/tare/install.sh
```

This puts back what is missing of the programs, and leaves the rest as it is. Its last step runs the package's script, which makes again what it finds missing or changed: the dock, the icons as GNOME's default, the accent rules, LibreOffice's launcher, and its lines in `/etc/dconf/profile/user` and `/etc/bash.bashrc`. An account without one of these two extensions gets it, also where its owner had removed it.

It does not put back a file of the package itself. Those come back when apt updates the package or installs it again. Some do not, once you have deleted them: `/etc/default/grub.d/tare-boot.cfg`, `/etc/systemd/coredump.conf.d/tare-coredump-off.conf`, and the `gtk.css` and the two extensions of `/etc/skel`, which dpkg leaves deleted as your choice.

## When a step fails

A step that fails does not stop the ones after it. The setup then ends with an error that names the step, which the installer shows. The log is `/var/log/tare/system.log`.

During the install, the text under the progress bar names each step, such as "Setting up the desktop: Firefox (2 of 5)...". The installer's last stage has one bar for all its parts, so while the desktop setup runs the bar is the setup's, from nothing to full, and the installer gets its own back after.

The texts "Setting up the desktop...", "Preparing to install the desktop..." and "Removing the installer's sources.list..." are Tare's own, given to the installer by `debian-hooks.sh` as it starts. An installer that does not take them shows "Running the desktop setup: Firefox (2 of 5)...", "Running desktop-packages..." and "Running apt-sources..." instead.
