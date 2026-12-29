# The icon service

Tare Theme draws the icons of some apps. Every other app you install brings its own icon, in its own colours. A small service gives those icons Tare's look, in all nine accents. It is a package, `tare-icons`, and works in the background, for each user separately.

## What it does

The largest part of an app's icon becomes graphite, one smaller part takes your accent, and the rest becomes greys. An icon of one colour becomes a sign in your accent on a graphite tile.

It runs a few seconds after you log in, and again when an app is installed or removed, also one from Flatpak. It makes each icon in all nine accents, so changing the accent needs nothing made: [the theme service](theme-service.md) changes to another theme, and the icons are there.

It runs as you, without root's rights, and uses no network.

## What it leaves alone

- **Apps the theme draws.** Their icons are Tare's own drawings.
- **A picture of your own.** If you put an icon in the folder below yourself, the service does not touch it.
- **Apps you have not installed.** Tare Store shows them with the pictures of its catalogue.
- **An app that names its icon by a file.** No icon theme can change that one.

## The files it writes

| Folder | What is in it |
|---|---|
| `~/.local/share/icons/Tare-ACCENT/scalable/apps` | The icons, as PNG, in a folder for each of the nine accents |
| `~/.local/state/tare-icons` | The list of the icons it made, which is how it knows its own |

When you remove an app, its icons go too.

## Check it, turn it off, undo it

See how its last run went:

```sh
systemctl --user status tare-icons-sync.service
```

Make the icons now:

```sh
systemctl --user start tare-icons-sync.service
```

Turn it off for your account. The icons it made stay:

```sh
systemctl --user mask --now tare-icons-sync.path tare-icons-sync.service
```

Take away every icon it made, and nothing else. Apps then show their own icons:

```sh
/usr/libexec/tare/tare-icons --remove
```

Turn it on again:

```sh
systemctl --user unmask tare-icons-sync.path tare-icons-sync.service
systemctl --user start tare-icons-sync.path tare-icons-sync.service
```

To take it off the computer, run `sudo apt remove tare-icons`. The icons it made stay in each user's home, so each user who does not want them runs the `--remove` line first.

## For developers

### Where it is

The program is Tare Theme's: its source is the folder [`service`](https://github.com/tare-OS/tare-theme/tree/main/service) of that repository, and is in each release's archive since 1.3.0. The package is made here.

| In this repository | On the computer |
|---|---|
| `packages/icons.sh`, which builds the package | |
| `packages/tare-icons/debian`, its Debian packaging | `/usr/libexec/tare/tare-icons`, the program, and in `/usr/lib/systemd/user` its two units, enabled for every user |

`tare-icons-sync.service` makes the icons once and ends. `tare-icons-sync.path` starts it when a folder of launchers changes. The login screen's user has neither.

### How the package is built

It is compiled as [Tare Store](development.md#tare-store) is, on Debian testing alone and again for every release of Tare, by the same workflow, [`store.yml`](../.github/workflows/store.yml). It differs in three things:

- **The archive is the theme's**, the one `tare-theme` is made from, with the same pin in `packages/sources.conf`. So `make pins` moves both, and the version is the theme's and then Tare's, as in `1.3.0+tare0.2.0`. The build stops at an archive with no folder `service`.
- **The packaging is Tare's**, as it is for the theme, the dock and the top bar. The archive has none.
- **Its own tests run in the build**, and a test that fails stops it.

The package only recommends `tare-theme`. Without the theme the service finds nothing to do and ends well. A dependency would also stop the image's build, which asks Debian for all that the compiled packages depend on.

### Test it

`bash test test_packages_icons` builds the package from a stand-in with nothing to compile, and checks its files, that both units are enabled, and what stops a build. `make install-test` checks that the units are enabled on an installed system.
