# The theme service

GNOME lets you choose an accent colour and a light or dark style in **Settings › Appearance**. Most of GNOME's own apps follow both by themselves. Two things do not: apps made with GTK 3, and icons. Tare has a small service that carries your choice to them. It starts when you log in and works in the background, for each user separately.

## What it does

- **Icons.** Tare's icons are nine themes, one for each accent (`Tare-blue` to `Tare-yellow`). When you choose another accent, the service changes to its theme. The folders change with them. `Tare` alone is the mouse pointer, not an icon theme. The icons of apps that Tare does not draw are [the icon service](icon-service.md)'s.
- **GTK 3 apps.** It gives them the light or dark version of GTK 3's theme, Adwaita, and your accent in place of Adwaita's blue.

It never chooses the accent or the style: you do.

## What it leaves alone

- **Another icon theme.** If you use one that is not Tare's, Adwaita included, the service does not change it. Choose one of Tare's again and it follows the accent again.
- **Another GTK 3 theme.** If you choose one that is not Adwaita, the service does not change it and takes its own colour away from it. Adwaita and Adwaita-dark count as one theme, whose version follows GNOME's style. If you choose Adwaita-dark by hand while the style is light, the service changes it back.
- **The rest of your `gtk.css`.** It adds one line at the top of the one for GTK 3, and keeps what you have there.

## What changes when

This is the same for apps that run on Wayland and on X11.

| | Tare's icons and folders | Buttons, check boxes and bars |
|---|---|---|
| GTK 4 apps with libadwaita (Files, Settings and most of GNOME) | At once | At once. The app does this itself |
| GTK 3 apps | At once | When you open the app again |
| GTK 4 apps without libadwaita | At once | Never: they stay blue |

GTK 3 apps from Flatpak stay blue too, because they cannot read the files below.

## The files it writes

Both are in your home folder, in `~/.config/gtk-3.0`:

| File | What the service does with it |
|---|---|
| `tare-accent.css` | Writes it whole: your accent colour, and which of Tare's rules to use. Do not edit it, as your change would be lost |
| `gtk.css` | Adds the line `@import url("tare-accent.css");` at the top, once |

Neither is written until you have an accent other than blue. A new Tare account starts on yellow, so it has them from the first login.

The service also sets two of GNOME's settings, `icon-theme` and `gtk-theme`, both in `org.gnome.desktop.interface`.

## Check it, turn it off, undo it

See whether it is running:

```sh
systemctl --user status tare-gtk3-theme.service
```

Turn it off for your account. Your icons and GTK 3 apps then stay as they are:

```sh
systemctl --user mask --now tare-gtk3-theme.service
```

Take away what it wrote, once it is off. GTK 3 apps are then light, with Adwaita's blue:

```sh
rm ~/.config/gtk-3.0/tare-accent.css
sed -i '/tare-accent.css/d' ~/.config/gtk-3.0/gtk.css
gsettings reset org.gnome.desktop.interface gtk-theme
```

Turn it on again:

```sh
systemctl --user unmask tare-gtk3-theme.service
systemctl --user start tare-gtk3-theme.service
```

To turn it off for every user of the computer, from their next login. It stays off when Tare's packages are updated:

```sh
sudo systemctl --global disable tare-gtk3-theme.service
```

And to turn it on again for every user:

```sh
sudo systemctl --global enable tare-gtk3-theme.service
```

Before Tare 0.2.1 the service was named `gtk3-theme-auto.service`. An update carries over a service that was turned off for every user. If you turned it off for your own account alone, turn the one of the new name off again.

## For developers

### Where it is

The program and the service are files of the package `tare-desktop-settings`, in [`packages/settings`](../packages/settings). The package's script makes the rules. The icon themes are another package's, `tare-theme`, which is a release of [Tare Theme](https://github.com/tare-OS/tare-theme). [The icon service](icon-service.md) is a package too, `tare-icons`, made from the same release.

| In this repository | On the computer |
|---|---|
| `packages/settings/gtk3-theme-auto` | `/usr/libexec/tare/gtk3-theme-auto`, the program: a POSIX shell script |
| `packages/settings/tare-gtk3-theme.service` | `/usr/lib/systemd/user/tare-gtk3-theme.service`, enabled for every user but the login screen's when the package is installed |
| `do_accent` in `packages/settings/desktop-settings`, with `accent-rules.awk` | `/var/lib/tare/gtk3-accent.css` and `gtk3-accent-dark.css`, the rules |
| The package `tare-theme`, built by `packages/build.sh` | `/usr/share/icons/Tare-*`, the icon themes |

Before the package, `install.sh` wrote the first three itself, as `theme_program`, `theme_service` and `write_accent_rules`, under `/usr/local` and `/etc`.

### How it works

The program does its work once as the session starts. It then waits for changes with `gsettings monitor`: `apply` runs when the style, the accent or the GTK 3 theme changes, and `apply_icons` when the accent does.

Adwaita for GTK 3 has its blue written out in each rule, so one colour cannot simply be replaced. The package's script reads Adwaita's style sheets from the GTK 3 library on the computer and keeps the rules that have the blue, with the name `@tare_accent` in its place. The service only has to give that name a colour. The rules belong to the GTK 3 that is installed: dpkg runs the script again whenever that library changes, which makes them again.

The colours in `apply` are the ones GNOME's GTK 4 apps use. If GNOME adds an accent, it needs a colour there, and in `apply_icons` the name of its icon theme. Until then GTK 3 apps are blue with it and the icons stay as they were.

### Test it

`bash test test_packages_settings_theme` runs the program against stand-ins for GNOME's settings. `bash test test_packages_theme` checks how the icons are installed. Neither needs a GNOME session.

### Take a new release of Tare Theme

The icons are in their own repository, [tare-OS/tare-theme](https://github.com/tare-OS/tare-theme), and the package `tare-theme` is made from one of its releases, which [`packages/sources.conf`](../packages/sources.conf) pins. `make pins` writes the latest one there: see [the dock, the top bar, the task switcher, the window tiling and the theme](development.md#the-dock-the-top-bar-the-task-switcher-the-window-tiling-and-the-theme).
