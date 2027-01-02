# Tare's dock, top bar and theme as packages: design

Status: approved by the owner on 2026-12-25.

This follows [the design of Tare's own packages](packages-design.md) and changes nothing it decided. It is for `v0.1.0`. One decision has changed since: [Tiling Assistant](tiling-assistant-design.md), which is another project's, was installed too, until `v0.4.0`. Since then Tare Task Switcher, `tare-task-switcher@tare-os`, and Tare Tiling, `tare-tiling@tare-os`, which took its place, are packaged in the same way.

## Why

Three parts of Tare's desktop are still copied onto a computer once, by `install.sh`, and never updated: the dock, the top bar's extensions and Tare Theme. apt knows nothing of their files. A fix to any of them reaches only new installs.

Two things have changed since the first design. Tare has a dock and a top bar of its own, both released: Tare Dock takes Dhruva's place, and Tare Topbar takes the place of AppIndicator, Bluetooth Battery Meter and Hide Top Bar. And both start with Tare's settings as their defaults, so the settings Tare wrote for the four old extensions are no longer needed.

## Goals

1. Tare Dock, Tare Topbar and Tare Theme are Debian packages, built here with Tare's other four, carried on the image and served from Tare's apt repository.
2. `install.sh` no longer downloads or installs an extension or the theme. Its steps for them go, with their tests.
3. No extension by anyone else is installed. Dhruva, AppIndicator, Bluetooth Battery Meter, Hide Top Bar and No overview go, with the fixes Tare made to two of them.
4. Tare's default settings for extensions shrink to one line: the list of extensions that are switched on, which names Tare Dock and Tare Topbar and no other.

## Not in this work

- A package for the third-party sources (Mozilla's and GitHub's repositories, the Flatpak remotes). It ships other parties' keys and gets a design of its own.
- Packaging inside the repositories of the dock, the top bar or the theme. See Approaches.
- Moving computers that have the old extensions. None exists outside the owner's tests.
- Any change to the dock, the top bar or the theme themselves. The switch that keeps the overview closed at login is made in Tare Dock by the owner, apart from this work.

## It has failed if

- an install from the image with no network ends without the dock, the top bar or the theme;
- a build takes an archive that is not the one pinned by its checksum, or builds without saying so when the archive's own name or version is not the pinned one;
- an extension is installed but cannot start, because its settings schema is not compiled or it does not fit the image's GNOME Shell;
- removing one of the three packages leaves files of its own making behind, or takes the desktop's settings package with it;
- `make test` needs the network.

## Today

`install.sh` step 5 downloads five extensions from extensions.gnome.org, unpacks them for every user in `/usr/local/share/gnome-shell/extensions`, and patches two of them. Step 6 downloads a release of `tare-OS/tare-theme`, checks its SHA-256, puts ten icon themes in `/usr/share/icons` and runs the release's `folders` script, which makes folder icons in each accent colour from the computer's Adwaita. The image carries all of these downloads in `/tare/downloads`. `tare-desktop-settings` switches the five extensions on and holds about 60 lines of settings for four of them.

## Approaches

- **A. Keep them as downloads**, with the new zips in place of the old. No packaging. Updates only with a new image or a new run of the setup. Rejected: it leaves the fault this work is for.
- **B. Packages built in each project's own repository.** Each gets Debian packaging and a release that makes a `.deb`. Nothing reaches apt until Tare's repository workflow runs, because the signing key is only there; to do that by itself, a workflow in one repository has to start one in another, with a token to guard. Not now.
- **C. Packages built here, from each project's released archive.** Chosen by the owner on 2026-12-25. It uses the build, the checks, the tests, the release check and the signing that exist. An update of the dock, the top bar or the theme reaches people with a release of Tare. A later move to B changes where a package is built and nothing an installed computer sees: the package names stay.

## The packages

Three more binary packages of the source `tare`, all `Architecture: all`.

| Package | Made from | Puts on the computer |
| --- | --- | --- |
| `gnome-shell-extension-tare-dock` | `tare-dock@tare-os.zip` of a `tare-OS/tare-dock` release | `/usr/share/gnome-shell/extensions/tare-dock@tare-os/` |
| `gnome-shell-extension-tare-topbar` | `tare-topbar@tare-os.zip` of a `tare-OS/tare-topbar` release | `/usr/share/gnome-shell/extensions/tare-topbar@tare-os/` |
| `tare-theme` | `tare-theme-VERSION.tar.gz` of a `tare-OS/tare-theme` release | `/usr/share/icons/Tare` and `Tare-<accent>` (ten themes), and `folders` with `shades` in `/usr/share/tare/icons/` |

### The pinned archives

One file, `packages/sources.conf`, read by `sh` as `repository.conf` is, names for each of the three its version and the SHA-256 of its archive. The address is made from the version: `https://github.com/tare-OS/NAME/releases/download/vVERSION/FILE`. To take a newer dock, top bar or theme, the owner changes two lines there; since Tare 0.1.1, `make pins` writes them.

Pinned as this is written: Tare Dock 1.1.2 (`da3e4f0f…c801`), the first release with the overview switch; Tare Topbar 1.1.1 (`9091d2e5…26cf`); Tare Theme 1.1.0 (`7d4214f0…aa64`, the one `install.sh` pins today).

`packages/build.sh` downloads each archive over HTTPS only, and stops unless its SHA-256 is the pinned one. `TARE_SOURCES=DIR` names a folder to take the archives from and to keep them in, so that a build can run with no network and `make packages` downloads each only once. A file is kept there under a name with its version (`tare-dock-1.1.1.zip`), so a newer pin never finds the older release in its place: an archive that is missing is downloaded, and one that is there with another checksum stops the build, which names the file and neither uses nor replaces it. For an extension the build also stops unless the zip's `metadata.json` has the expected `uuid` and a `version-name` equal to the pinned version.

### Versions

Each of the three carries its own version and Tare's: `1.1.1+tare0.1.0`, and `1.1.1+tare0~dev` in a build with no release. A newer archive or a newer Tare both give a higher version, so apt updates.

### The two extensions

- The zip's files go in as they are, owned by root and readable by all. The zips have no compiled settings schema, so the build compiles the zip's `schemas` folder (`glib-compile-schemas --strict`) and the package holds the result. That folder also has the file with Tare's defaults (`10_tare-dock.gschema.override` in the dock's), which count only once compiled in. A schema or a defaults file that does not compile stops the build.
- `Depends` on GNOME Shell from the oldest version in the zip's `shell-version` list, and with no upper bound: for versions 45 to 51, `gnome-shell (>= 45~)`. Debian's own extension packages also have the upper bound (`gnome-shell (<< 52~)`), and Debian keeps a GNOME Shell out of testing while it would break them. Nothing does that for Tare's packages. With the bound, a newer GNOME Shell in testing would make `debian-late.sh` leave out all seven packages, Tare's name with them, and `apt full-upgrade` could remove the dock for good. Without it, GNOME itself switches off an extension that does not list its version, and switches it on again when Tare's update arrives.
- The image is the place where a mismatch is caught: its build stops when the GNOME Shell in its package pool is not in the `shell-version` list of either zip, and says which. An image whose desktop has no dock is not built.
- Each package has its archive's `LICENSE`, and `NOTICE` where there is one, in `/usr/share/doc`, and a part in `debian/copyright` written from them. Both are under the GNU GPL, version 3 or later, with parts by other authors that the files name.

### The theme

- The ten themes are the package's files. The folder icons are not: `folders` makes them from the computer's Adwaita. The package runs it when it is set up, and again whenever Adwaita's icons change (a dpkg trigger on `/usr/share/icons/Adwaita`), without ever failing an install: where Adwaita cannot be read, folders keep their blue.
- What `folders` made is removed with the package.
- `tare-desktop-settings` goes on making Tare's icons the default only where they are installed. It does so whichever of the two packages is set up first.
- `debian/copyright` gets a part for the theme from the archive's `LICENSE`, `NOTICE` and `licenses/`.

### `tare-desktop-settings`

- Its settings for extensions become one line, the two that are on: `enabled-extensions=['tare-dock@tare-os', 'tare-topbar@tare-os']`. The parts for Dhruva, AppIndicator, Bluetooth Battery Meter and Hide Top Bar go.
- Nothing is set for the overview: Tare Dock 1.1.2 starts the session on the desktop as it comes (`show-overview-at-login`, off).
- It `Recommends` the three new packages. apt then installs them with it, and a person can remove the dock, the top bar or the theme and keep the rest of Tare's settings.

## The setup and the image

- `install.sh` loses its extensions step and its icons step, the fixes to Dhruva and to No overview, and the code only they used. Five steps are left: system packages, Firefox, LibreOffice, GNOME Software, desktop settings. Extension Manager stays, installed with the system packages: it opens the two extensions' settings and lets a person add others.
- The image carries seven packages in `/tare/packages` where it carried four, and no longer the extensions' zips or the theme's archive in `/tare/downloads`. `debian-late.sh` installs the seven, all or none, as it does the four.
- The release publishes seven `.deb` files, and the repository workflow indexes seven.
- Every list of Tare's packages (the image build, the installer's hooks, `debian-late.sh`, the install test, the two workflows) names the seven, and the test that ties those lists covers them all.

## Tests

- **The build**, with stand-in archives in `TARE_SOURCES` and no network: the three packages are made, with the versions above; an archive with another checksum, a zip with another `uuid` or `version-name`, and a schema that does not compile each stop the build with a message that names the cause, and the archive with another checksum is still there afterwards, unchanged.
- **Each package in a throwaway dpkg root**, as the four are tested: install, update, remove, install again, purge. The extension's folder has the zip's files and a compiled schema, in which the dock's defaults are Tare's (`active-preset` is `tare`, `show-overview-at-login` is off); `Depends` has the oldest version of `shell-version` and no upper bound. For the icons: the folder icons are made, made again after Adwaita changes, and gone with the package; an Adwaita that cannot be read fails nothing.
- **Together**: `tare-desktop-settings` with and without the theme package, set up in either order, ends with Tare's icons as the default only where they are. Removing one of the three leaves the settings package installed.
- **The setup**: five steps, and no address of extensions.gnome.org or of the theme's release among its downloads.
- **The image**: seven packages on it and installed, no extension zips, the size still under GitHub's limit for one file; a pool whose GNOME Shell one of the zips does not list stops the build.
- **A real install** (`make install-test`, BIOS, UEFI and Secure Boot): the seven packages are installed, and both extensions are in the list GNOME is told to switch on. Where the test can ask the running desktop, it also checks that both are active and that the overview is closed after login.

## Order of work

1. The three packages, built and tested on their own, beside the setup's steps they will replace.
2. `tare-desktop-settings`: the one line, and `Recommends`.
3. The setup, the image, the installer's scripts and the workflows use the seven; the steps, the downloads and the tests they replace go.
4. The pages: `docs/desktop-setup.md`, `docs/installer.md`, `docs/development.md` (a build now downloads three archives; how to move to a newer dock, top bar or theme), and a line in `docs/packages-design.md` that points here.
5. A new image, and the three installs.

## Decisions

Made by the owner, on 2026-12-25: packages built here from the released archives (C); Tare Dock and Tare Topbar in place of the five extensions; the overview kept closed at login by a switch in Tare Dock, which the owner makes, and not by an extension or a session of Tare's own.

Made while writing this, for the owner to overrule:

- The package names, after Debian's own for extensions and icon themes.
- The version, `OWN+tareTARE`.
- `Depends` on GNOME Shell with no upper bound, unlike Debian's extension packages, and an image build that stops at a GNOME Shell the dock or the top bar does not list.
- Archives kept under names with their version, and a build that stops at a kept archive with another checksum.
- `Recommends`, not `Depends`, from `tare-desktop-settings`.
- Extension Manager kept, with the system packages.
- The theme in this work too, in the same way, where the owner had earlier agreed to a package built in `tare-OS/tare-theme`.

## Left to the builder

- How what `folders` made is found and removed: a way that needs no change to `tare-theme` is preferred.
- How `tare-desktop-settings` learns that the theme package arrived after it (a trigger of its own, or the theme package's).
- Where in `packages/` the build keeps what it unpacks, and how `debian/rules` sets a version for one binary package.
- Whether the install test can ask the running desktop for an extension's state.

## Checked while writing this

- Tare Dock 1.1.2's zip: `uuid` `tare-dock@tare-os`, GNOME Shell 45 to 51, a `schemas` folder with no compiled file. Tare Topbar 1.1.1's zip: `uuid` `tare-topbar@tare-os`, GNOME Shell 46 to 51, the same.
- Debian testing has GNOME Shell 51.
- GNOME Shell 51 opens the overview in its own start-up animation, and a session can only have an overview or have none. Debian's Dash to Dock keeps it closed by answering "no overview" while GNOME starts. Tare Dock 1.1.2 closes it at once, with no animation, when GNOME enables the dock during its start-up: its author found that since GNOME 50 the overview is already opening by then. It does nothing when GNOME has finished starting before it enables the dock, the case Tare's fix to No overview was for; the repeated logins of the install test are where that would show.
- The three archives are about 1.3 MB each, close to what the image carries for them today.
