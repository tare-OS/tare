# The desktop setup

The desktop setup, [`install.sh`](../installers/install.sh), adds to Debian's GNOME everything that makes it Tare's. The installer runs it at the end of the install, as root and for every account, so the first login finds the desktop ready and has nothing to run.

## What it sets up

It has eight steps:

| | |
|---|---|
| System packages | git, the GitHub CLI, make, jq, ripgrep, ShellCheck and shfmt, for a terminal |
| Shell and prompt | Bash's history settings and the Starship prompt |
| Firefox | Mozilla's own, in the system's language, in place of Debian's Firefox ESR |
| LibreOffice | Writer, Calc and Impress, in the system's language, with GNOME's Document Scanner and one launcher in the dock |
| GNOME Software | Flatpak apps from Flathub and FlatPark. The app catalogue's icons are PNG, because GTK does not draw JPEG XL |
| GNOME extensions | Dhruva (the dock), AppIndicator (tray icons), Bluetooth Battery Meter, Hide Top Bar and No overview at start-up, with their settings, and Extension Manager to manage them |
| GNOME look | The dock's apps, window buttons, Super+D for the desktop, [Tare's icons and pointer](https://github.com/tare-OS/tare-theme), the yellow accent, and GTK 3 apps in GNOME's light or dark style. The icons, the folders and GTK 3 apps follow the accent you choose |
| Boot screen | Tare's mark, with GRUB's menu hidden: press `Esc` while the computer starts to see it |

## Where it comes from

Every program is a package: Debian's, except for Firefox and the GitHub CLI, which come from Mozilla's and GitHub's own apt repositories. So apt updates all of them, with GNOME Software's updates.

The extensions come from extensions.gnome.org. Tare's icons come from a release of their own repository, which `install.sh` names with its SHA-256 checksum. The installer image has all of it, so an install from the image downloads nothing.

## Where it goes

Settings and files are made once, for every account:

| | |
|---|---|
| GNOME extensions, launchers | `/usr/local/share`, where GNOME looks before `/usr/share`. Extension Manager updates an extension by installing a newer copy in your home folder |
| Tare's icons and pointer | `/usr/share/icons`, the one system folder where X11 programs look for a pointer and Flatpak apps for icons. The folder icons are the installed Adwaita's, in each accent's colour. After an update of Adwaita, run the setup again to make them again |
| GNOME settings | System dconf databases, which `/etc/dconf/profile/user` names after your own: the dock, the enabled extensions and their settings, the window buttons, Super+D, the accent, the icons and the pointer. A setting you change is yours and wins; `dconf reset` gives the default back |
| Theme service | `/etc/systemd/user`, enabled for every user and not for the login screen. It makes icons and GTK 3 apps follow the accent, and GTK 3 apps the light or dark style. [The theme service](theme-service.md) says what follows when, and how to turn it off |
| Shell and prompt | `/etc/bash.bashrc`, which every interactive Bash reads, with Starship's settings. Your `~/.bashrc` is read after it and wins: Debian's own sets a shorter history |

The one file the setup writes to home folders is `~/.config/gtk-4.0/gtk.css`, for the spacing of the window buttons, which GTK 4 reads only from there. New accounts get it from `/etc/skel`. Each account already there gets it if it has no `gtk.css` of its own. The theme service writes its own files later, when you log in.

## Run it again

```bash
sudo bash /usr/local/share/tare/install.sh
```

This puts back what is missing and leaves the rest as it is.

## When a step fails

A step that fails does not stop the ones after it. The setup then ends with an error that names the step, which the installer shows. The log is `/var/log/tare/system.log`.

During the install, the text under the progress bar names each step, such as "Setting up the desktop: Firefox (3 of 8)...". The installer's last stage has one bar for all its parts, so while the desktop setup runs the bar is the setup's, from nothing to full, and the installer gets its own back after.

The texts "Setting up the desktop..." and "Choosing the desktop's packages..." are Tare's own, given to the installer by `debian-hooks.sh` as it starts. An installer that does not take them shows "Running the desktop setup: Firefox (3 of 8)..." and "Running desktop-packages..." instead.
