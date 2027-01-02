# Tiling Assistant in each account: design

Status: approved by the owner on 2026-12-29. On 2027-01-02 the owner had [Coverflow Alt-Tab](#coverflow-alt-tab) replaced by Tare Task Switcher, and then Tiling Assistant by Tare Tiling: forks of them that Tare packages as it does [the dock and the top bar](packages-extensions-design.md). True USB Write Progress is the one extension that is still in each account as this page describes.

It is for `v0.2.0`. It changes one decision of [the dock, the top bar and the theme as packages](packages-extensions-design.md), that no extension by anyone else is installed: Tiling Assistant now is.

## Why

[Tiling Assistant](https://github.com/ubuntu/Tiling-Assistant) tiles windows in halves and quarters and offers the other windows for the space that is left. The owner uses it and wants every account of Tare to have it from the first login.

It is another project's, with releases of its own. Tare should not stand between a release and the people who use it.

## Goals

1. Each account has Tiling Assistant, switched on, at its first login, also with no network.
2. GNOME keeps it up to date, with no release of Tare and no password.
3. Someone who removes it or switches it off keeps it so, and no other account notices.

## Not in this work

- Settings for it. The owner uses its defaults.
- The dock and the top bar. They stay packages: Tare makes them, and releases them.
- Adding it by itself to accounts of a Tare that is installed already.

## Approaches

GNOME Shell updates the extensions in an account's home from extensions.gnome.org: it looks at login and every 24 hours, and puts the update in place at the next login. It never updates those in `/usr/share`.

| | Updates | |
|---|---|---|
| Debian's package | With Debian testing, which had 55 when 56 was the latest | The least work |
| A package of Tare's | With each release of Tare | Tried by Tare first |
| **A copy in each account** | By GNOME | The owner's choice. An update reaches people without Tare having tried it |

## The design

- `packages/sources.conf` pins the project's release, as it pins Tare's own, and `make pins` moves it. The pin is only what an account starts with.
- `packages/build.sh` takes the zip from the project's release on GitHub, checks its SHA-256, its name and its version, and compiles its settings schema. Its `metadata.json` has no `version-name`, so the version is its `version`, and the zip has no licence file: `packages/debian/copyright` names the licence, GPL 2 or later.
- `tare-desktop-settings` has the extension in `/etc/skel/.local/share/gnome-shell/extensions`, from which a new account's home is copied, and its name in the default of `enabled-extensions`.
- `install.sh` copies it from there into the home of each person's account that is there already and does not have it. It does so as that account and not as root, so that the files are the account's and a link in its home leads root nowhere. A copy that stops halfway is taken away again.
- The package's script does not do this: root runs it at every update, and it would put back what someone removed.
- The image is built also when the extension does not list Debian testing's GNOME Shell, and the build says so. GNOME leaves the extension off until its project has an update, which it looks for before it starts the extensions of a new GNOME.

Files in `/etc/skel` are settings files to dpkg. One that a later release of the extension no longer has stays there until the package is purged. The extension does not read it.

## Tests

- The package: the extension's files in `/etc/skel`, its compiled schema, the default list, and an update, removal and purge of the package.
- The build: another archive, extension or version stops it.
- The pins: Tiling Assistant's is moved and checked with the others.
- The setup: an account without it gets it, one with it keeps its own, and nobody gets it where it was taken from `/etc/skel`.
- The image: an unlisted GNOME Shell gives a notice.
- The install test: the three extensions that are on, and the first account's own copy.

## Coverflow Alt-Tab

Added on 2026-12-29, when the owner asked for it in the same way. [Coverflow Alt-Tab](https://github.com/dsheeler/CoverflowAltTab) takes the place of GNOME's window switcher. All of the above is so for it too, with three differences:

- Its project releases it on extensions.gnome.org alone: on GitHub the latest release is 77, with no file, when the latest version is 93. So the build takes it from there. That site gives no checksum, so `make pins` downloads a newer version once and pins the SHA-256 of what it got.
- Each of its versions can be for one GNOME alone, as 93 is for 51. `packages/sources.conf` names the GNOME Shell that the pin is for, `shell_version`, so that a version for a newer GNOME than Debian testing's is not taken. After Debian testing moves to a new GNOME, Alt+Tab is GNOME's own until the project has a version for it.
- It has one setting of Tare's, the owner's choice: past the last window it goes round in a loop, `switcher-looping-method='Carousel'`, where its own default is a stack. It is in Tare's dconf defaults, so what a user chooses wins.
