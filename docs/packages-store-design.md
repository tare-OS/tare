# Tare Store as a package: design

Status: approved by the owner on 2026-12-28.

This follows [the design of Tare's own packages](packages-design.md) and [that of the dock, the top bar and the theme](packages-extensions-design.md), and changes nothing they decided. It is for `v0.1.1`.

## Why

Tare ships Debian's GNOME Software. [Tare Store](https://github.com/tare-OS/tare-store), Tare's own store, has been released, so Debian's is no longer needed, and the store has to reach computers as the rest of Tare does: on the image, and updated by apt.

## Goals

1. Tare Store is a Debian package, `tare-store`, built here, carried on the image, published with a release and served from Tare's apt repository.
2. Debian's GNOME Software is not on the image and is not installed.
3. A release of Tare takes the latest release of the store, as it takes the latest dock, top bar and theme.

## Not in this work

- Any change to the store itself, beyond its packaging.
- A build of the store between two releases of Tare. See Decisions.
- A second architecture.
- Moving computers that have GNOME Software. The owner is the only user, and apt makes the move by itself: `tare-store` replaces the five packages.

## It has failed if

- an install from the image with no network ends without the store;
- a build takes an archive that is not the one pinned by its checksum, or builds without saying so when the archive is not the pinned version or makes another package;
- the package is linked to other libraries than those of the Debian testing it is installed on;
- `make test` needs the network, or compiles the store.

## Today

`install.sh` step 4 installs `gnome-software` and `gnome-software-plugin-flatpak` from Debian, and the image's package pool has them. The store's release has its source alone, `tare-store-VERSION.tar.xz`, with a Debian packaging in `build-aux/debian` that made five packages under the names of Debian's GNOME Software.

Tare's seven packages are all `Architecture: all`: files that any system packs. The workflows build them on GitHub's Ubuntu runners. The store is a program in C, linked to libadwaita 1.8, GTK 4.17 and others, which Debian testing has and those runners do not.

## Approaches

Where the store is compiled:

- **A. In Tare's build**, from the pinned source archive. Chosen by the owner on 2026-12-28. It is what Debian does: the distribution compiles source in the suite it ships, and a build against newer libraries is a new version. Every release of Tare builds the store again. It costs a job in a container of Debian testing in the workflows.
- **B. In the store's release**, which would attach the `.deb` files for Tare to pin and copy. Less work here and no compiling. Rejected: the files would be linked to the testing of the store's release day, a release of Tare would not build them again, and Tare would publish and sign files compiled elsewhere.

How the package is named:

- **One package, `tare-store`.** Chosen by the owner on 2026-12-28. It holds the app and its three plugins, and conflicts with, replaces and provides Debian's five names. Tare installs all three plugins and has one architecture, so the split served nothing.
- **Debian's five names kept**, as the store's packaging first had them, with a version that apt prefers to Debian's. Rejected by the owner.

## The package

The packaging is the store's, in its own repository: Tare has none for it. What the package holds, depends on and replaces is decided there. The store's release 1.0.2 is the first that makes `tare-store`.

[`packages/store.sh`](../packages/store.sh) builds it, apart from `packages/build.sh`, which stays the build of the seven that any system can make:

- It takes the archive that `packages/sources.conf` pins, by its SHA-256, as `packages/build.sh` takes the other three, and keeps it in `TARE_SOURCES`.
- It stops unless the archive is one folder named for the pinned version, has that version in `meson.build`, and has a packaging that makes one package, `tare-store`.
- It writes the changelog, so the version is `EPOCH:STORE+tareTARE`, such as `1:1.0.2+tare0.1.1`. The epoch is the one of the archive's own changelog.
- It asks dpkg whether what the build needs is installed, and names what is not.
- It makes no package of debugging symbols.

`packages/store.sh unpack DIR` leaves the source as a build takes it and builds nothing. `apt-get build-dep DIR` then installs what the build needs. `make setup` and the workflow do that, so no list of the store's build dependencies is kept in Tare.

`make pins` and its check cover the store as a fourth release.

## The workflows

One workflow, `store.yml`, compiles the store in a container of Debian testing and keeps the package as the run's artifact. It can only read. Three workflows call it:

- **Check**, for every pull request, where lintian also checks the package.
- **Image** and **Release**, whose image job takes the package from the run and builds the other seven itself, as before.

The Repository workflow downloads eight packages from a release where it downloaded seven.

## The setup and the image

- `install.sh` step 4 is named Tare Store. It asks apt for `tare-store`, `flatpak` and `libjxl-tools`, and adds the Flatpak remotes as before. During an install the package is there already, from the files.
- `debian-late.sh` installs eight packages, all or none, and leaves Debian's GNOME Software and its plugins out of GNOME, as it leaves out the other apps.
- The image carries `tare-store.deb` in `/tare/packages`. Its build reads what the store depends on from the package, and puts those packages in the pool: the libraries are the build's to name, and no list here could follow them.

## Tests

- **The store's build**, with a stand-in archive that has nothing to compile: the package, its version and what it provides; and each thing that stops the build, with its message: another checksum, kept or downloaded, another folder, another version, another package, a build dependency that is not installed, no pin.
- **The image and the install**, with the stand-in package among the eight: the lists agree in every place that names them, and what the store depends on is asked of apt for the pool and taken from the disc.
- **The pins**, with the store as a fourth release.

## Decisions

Made by the owner, on 2026-12-28: one package named `tare-store`; compiled in Tare's own build.

Made while building this, for the owner to overrule:

- A script of its own, `packages/store.sh`, and not a part of `packages/build.sh`: the seven still build on any system, and the Repository workflow still builds its key package on Ubuntu.
- The version, `EPOCH:STORE+tareTARE`, with the epoch read from the store's changelog and the rest written here.
- No list of the store's build dependencies in Tare: apt reads the packaging's.
- The image's pool takes the store's dependencies from the package.
- GNOME Software left out of the install, and not only replaced. When Tare's packages cannot be installed, the system then has no store at all.
- Flatpak and fwupd are dependencies of `tare-store`, as they were of the plugins' packages.

## Known limits

- Between two releases of Tare nothing builds the store again. When testing moves to a library the installed store was not built against, apt holds that library back, or offers to remove the store, until Tare's next release. Debian builds its own packages again at that moment; a release of Tare, or later a workflow run by hand, is what would do it here.
- The store is compiled as root in the workflow's container, and on a developer's computer as that user.

## Checked while building this

- The store's source, with the one-package packaging, builds on Debian testing in about 35 seconds and makes `tare-store_1.0.2+tare0.1.1_amd64.deb`, about 1.9 MB, which lintian passes.
- That package has the same files as the five it replaces.
- apt, asked to install it on a system with Debian's GNOME Software 51.1, removes those five and installs it, in one step.
- Nothing in Debian testing depends on `gnome-software` but its own plugins and `gnome-core`, which Tare does not install.
- `apt-get build-dep` reads a folder with `debian/control`.
