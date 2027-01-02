# Tare's extensions in the store: design

Status: proposed on 2027-01-02. The owner chose the approach and the icons. The files of `tare-dock` and `tare-topbar` were added the same day, on their `dev/v1.6.0` and `dev/v1.4.0` branches. The work in `tare` was done that day too, for `v0.4.0`, and for all four of Tare's extensions: Tare Task Switcher and Tare Tiling had a package by then. The releases that it needs, and [the checks in a virtual machine](#tests), are still to come.

The page below was written for the dock and the top bar. What it says of the two holds for [the other two](#later-extensions) as well.

It adds to [the dock, the top bar and the theme as packages](packages-extensions-design.md) and changes nothing that page decided: both extensions stay packages, for every user of the computer, updated by apt.

## Why

GNOME removes an extension only from an account's home. Tare Dock and Tare Topbar are in `/usr/share/gnome-shell/extensions`, so Extension Manager can switch them off but has no way to remove them. Today that takes a terminal:

```sh
sudo apt remove gnome-shell-extension-tare-dock
```

Tare Store could do it, but shows neither, because nothing describes them to it.

## Goals

1. Both are in Tare Store, in its search and on its Installed page, where a person can remove them.
2. One that was removed is still in the store, to install again.
3. What the store says of an extension is in that extension's own repository, and is released with it.
4. Each has an icon of its own that is plainly Tare's.

## Not in this work

- A remove button in Extension Manager. GNOME allows none for these.
- Removing one for a single account. Each account can switch it off instead.
- True USB Write Progress. It is in each account's home, and Extension Manager removes it.
- Tare Theme, the icon service and the other packages with no window.
- A change to Tare Store, or a catalogue in Tare's apt repository. Neither is needed.

## Approaches

| How the store shows them | Files | |
|---|---|---|
| Not at all, as now | 0 | The switch in Extension Manager and `apt remove` stay the only ways |
| As add-ons of Extension Manager | About 8 | The store never lists an add-on by itself: not on the Installed page, and a search for one leads to Extension Manager |
| **As apps** | About 12 if all in `tare` | The owner's choice. They are found by name. GSConnect, another extension, is in Debian's catalogue this way |

| Where the description and the icon are kept | Repositories | |
|---|---|---|
| In `tare` | 1 | One release. A change to an extension and to what is said of it are then in two places |
| **In each extension's repository** | 3 | The owner's choice. About 22 files in all, and both extensions are released before Tare. Git Accounts already works this way |

## The design

### In `tare-dock` and `tare-topbar`

About seven files in each, with the same layout in both:

| File | What it is |
|---|---|
| `data/dev.tareos.Dock.metainfo.xml` | What the store says: the name, a summary, a description, the licence and the links |
| `data/dev.tareos.Dock.desktop` | A launcher that opens the extension's settings |
| `icons/logo.svg` | The new icon, in place of the file that is there |
| `media/screenshot.png` | The picture on the store's page. Tare Dock has a second one, of a window preview. They are not in the zip |
| `Makefile` | `data` joins `SHIPPED`, so that it is in the zip, and the checks read both files |
| `.github/scripts/install-build-tools.sh` | `appstream` and `desktop-file-utils`, which the checks need |
| `README.md` | Where the description and the icon are |

Tare Topbar's two files are `dev.tareos.Topbar.metainfo.xml` and `dev.tareos.Topbar.desktop`.

- **The type is `desktop-application`.** AppStream's check refuses one with no launcher, so each has one. It runs `gnome-extensions prefs tare-dock@tare-os`, a command of the `gnome-shell` package, which both packages depend on already. It has `NoDisplay=true`, so the app grid does not show it.
- **The description says what removal does:** it is for every account of the computer, and the extension stays on screen until you log out.
- **The icon has one file.** The About page of each extension's settings shows `icons/logo.svg` already, so it gets the new icon by itself.
- **Tare Dock's present `icons/logo.svg` is the logo of Dhruva,** the project it is a fork of. The new icon also replaces it on the App Grid button, for those who turn off the grid of dots that is the default. The code mirrored the old logo where that button is at the start of the dock, which would turn the "t" around, so that goes too. The credit to Dhruva on the About page stays.
- **The pictures are downloaded.** The store takes each one from the extension's `main` branch on GitHub, so it shows once the branch that has it is merged, and only with a network. They are of Tare's desktop in a GNOME Shell of its own, with sample files, at 1600 by 900.
- **No list of releases** in the metainfo file. The version of a release comes from its branch, and a list would have to be kept by hand.

### In `tare`

About ten files: `packages/build.sh`, the packaging in `packages/debian`, `packages/sources.conf`, the tests and the docs.

- `packages/build.sh` takes `data` out of each unpacked zip, so that it is not also in the extension's folder, and stops at a zip without it.
- Each extension's package gets its own three files:

| From the zip | On the computer |
|---|---|
| `data/dev.tareos.Dock.metainfo.xml` | `/usr/share/metainfo/` |
| `data/dev.tareos.Dock.desktop` | `/usr/share/applications/` |
| `icons/logo.svg` | `/usr/share/icons/hicolor/scalable/apps/dev.tareos.Dock.svg` |

- `tare-desktop-settings` gets a catalogue of them, `/usr/share/swcatalog/xml/tare-extensions.xml`, and their icons at 128 by 128 in `/usr/share/swcatalog/icons`. It is what keeps a removed extension in the store: the package's own files are gone by then. The setup does the same for VS Code, which it offers without installing.
- The build makes the catalogue from the metainfo files and adds only the names of the packages and of the icons, so that no text is written twice. Its origin is the address in `packages/repository.conf`.

### What a person sees

1. They open Tare Store, and find Tare Dock under Installed or by its name.
2. They choose Uninstall and give an administrator's password, as for any Debian package.
3. The dock goes at the next login. GNOME's own dash and overview are back.
4. Tare Dock is still in the store. Installed again, it is on at the next login, unless that account had switched it off.

Updates of Tare do not bring back one that was removed: apt installs a recommended package again only when the recommendation is new.

### What it opens

It adds no service and no new permission. The store asks GNOME's review server for the ratings of every app it shows, by its ID. That will include these two, so people can rate and review them. It also downloads their pictures from GitHub when someone opens their pages.

## The icons

Both are drawn as Tare Theme's are: graphite, one part in gold, and the same shadow. They are a pair, so that each helps to tell the other.

| Pair | Tare Dock | Tare Topbar |
|---|---|---|
| **1. Tare's mark and the bar** (the owner's choice) | The brass mark stands on a bar | It hangs from a bar |
| 2. What sits on the bar | Three apps, the middle one raised | Three items, the middle one a battery |
| 3. Where the bar is on screen | A screen with a gold dock | A screen with a gold top bar |
| 4. A scale, after Tare's name | A shop scale with three apps on it | A dial under a bar |

The first is the only one with Tare's mark, and it stays clear at 16 pixels. The third says best what each extension does, but could be any desktop's.

### Later extensions

The mark stays the same size and keeps its gold in every icon. Only the graphite part says which extension it is, so another one of Tare's can join them. Two are drawn already:

| Extension | In place of | The graphite part |
|---|---|---|
| Tare Task Switcher, a fork that has a package since `v0.4.0` | Coverflow Alt-Tab | Two windows turned towards the mark |
| Tare Tiling, a fork that has a package since `v0.4.0` | Tiling Assistant | Tiles of a split screen, with the mark in the last one |

Both have the layout above: their description, launcher, icon and pictures in their own repositories, each on its `dev/v1.0.0` branch, their files in their packages and a place in the catalogue. Another project's extension stays as it is, in each account's home.

## Order of work

1. `tare-dock` and `tare-topbar`: the files above, and a release of each.
2. `tare`: the packaging, the catalogue, the tests and the docs, and `make pins`, which takes the releases.
3. The checks in a virtual machine, below, before Tare's release.

Step 1 can be released by itself: in a zip, the new files change nothing. Step 2 was written first, but its packages cannot be built before the releases are there: the build stops at a zip without the files.

## Tests

- **Each extension:** `appstreamcli validate --no-net` and `desktop-file-validate` pass, and the zip has the files.
- **The packages:** each has its three files, and none is left in the extension's folder. `tare-desktop-settings` has the catalogue and both icons. Removing an extension's package leaves the catalogue.
- **The build:** it stops at a zip with no metainfo file, launcher or icon.
- **The catalogue:** it is valid, and names the two packages.
- **In a virtual machine:** both are on the Installed page with their icons. Each is removed from there, is gone after a new login, is still found by a search, and is installed again.

## What is known, and what is not

Tried on 2027-01-02 with the command-line tool of Tare Store 1.2.0 and a catalogue made for the purpose, without installing or removing anything:

- An app whose package is installed is listed as installed, and one whose package is not as available.
- An add-on and a generic package are not listed.
- AppStream's check refuses an app with no launcher.

Read in the store's source, not tried: the Installed page lists what has a metainfo file on the computer, not what is only in a catalogue.

Tried later the same day, with the packages built from the four `dev` branches, in a sandbox: AppStream finds each of the four by its name and in a search, with its package, both with the packages' files there and with the catalogue alone, as after a removal.

Not tried yet:

- The store's window: its Uninstall and Open buttons, and how it shows an app whose launcher has `NoDisplay=true`.
- What the icon service does with the icons. It recolours the icons of apps that Tare Theme has no drawing for, so their gold may follow the accent colour. That would suit them, but should be seen.
