# Always Debian testing: design

Status: approved by the owner on 2027-01-02. Built on 2027-01-02, all but one of the [tests](#tests): the change of codename with PackageKit was run by hand, and is not yet a mode of the install test. The release that brings it, v0.4.0, takes [three steps by hand](#tares-repository).

## Why

Tare follows Debian testing, and testing has a name that changes. Today it is `forky`. On the day Debian releases `forky` as its stable release, "testing" becomes a new codename, and `forky` stops moving.

The name `forky` is written in five places, four of them by Tare ([today](#today)). So on that day, with the code as it is:

- **Installed computers stay on `forky`.** Their sources name the codename, and apt accepts the change without a word ([checked](#checked-while-writing-this)). They become Debian stable: secure, and with no new GNOME from then on.
- **No new image can be built.** The build stops when testing is no longer `forky`.
- **An install from Debian's own image leaves Tare's packages out**, once that image's testing calls itself by the new name.

The owner decided on 2027-01-01 that Tare is always testing. [Tare's own packages: design](packages-design.md#versions-and-the-suite) left this open, with "Serving two suites is designed when that happens". This design answers it: there is one suite, and every computer follows testing.

## Goals

- A Tare computer follows Debian testing for good, across Debian's releases, with nothing for its owner to do.
- Tare Store and `apt` go on updating it on the day Debian releases, and after.
- Tare writes Debian's codename nowhere. Its name file takes the codename from Debian's own, so nothing has to be changed by hand when Debian releases, and no build stops.
- Tare's repository has a suite name of its own, `tare`, which no release of Debian changes.

## Not in this work

- A Tare that stays on a Debian release. Someone who wants that writes the codename in their sources themselves, once, and is on their own.
- Moving a computer that was installed before this work. There is one, the owner's, and it is installed again from the new image (see [Computers installed before](#computers-installed-before)).
- Keeping `forky` as a second name of Tare's repository for computers that still name it (see [Tare's repository](#tares-repository)).
- Shelter from testing's first weeks after a release, when Debian lets in everything it held back. A channel of Tare's own that lags behind testing would be that, and is a project of its own.
- How Tare Store applies an update that has to remove a package. It matters more in those weeks, and is not looked at here.
- The sources of other makers. Docker's names `trixie` and NVIDIA's names `debian13`, fixed words of their own that do not follow the system's codename ([`install.sh`](../installers/install.sh)).

## It has failed if

- A computer stops getting updates on the day Debian releases, or later, and its owner changed nothing.
- A computer follows two Debians at once: its packages from testing and its security updates from `forky`, or the other way round.
- An install, from the image or from the network, ends with a codename in Debian's sources.

## Today

This is how it was on 2027-01-01, before any of this was built.

| Where | What it has | Written by |
|---|---|---|
| `/etc/apt/sources.list.d/debian.sources`, after an install from the image | `Suites: forky forky-updates` and `Suites: forky-security` | [`debian-late.sh`](../installers/debian-late.sh), from `VERSION_CODENAME` |
| `/etc/apt/sources.list`, after an install from Debian's own image | `deb ... forky ...` lines | Debian's installer, which writes the codename even when it is asked for `testing` |
| `/usr/lib/os-release` | `VERSION_CODENAME=forky` | `tare-release`, from `suite` in [`packages/repository.conf`](../packages/repository.conf) |
| `/etc/apt/sources.list.d/tare.sources` | `Suites: forky` | `tare-archive-keyring`, from the same `suite` |
| Tare's repository | `dists/forky`, with `Suite` and `Codename` both `forky` | [`packages/repository.sh`](../packages/repository.sh), from the same `suite` |

Two checks compare codenames:

- [`build-debian-iso.sh`](../installers/build-debian-iso.sh) stops when testing's codename is not `suite`.
- `debian-late.sh` leaves all of Tare's packages out when the new system's codename is not the one in `tare-release`.

## What happens at a Debian release

Debian's mirror has `testing`, `testing-updates` and `testing-security` as names beside the codenames. Each answers with `Suite: testing...` and `Codename: forky...` today. On release day the three names point at the next codename, which starts as a copy of `forky`.

apt remembers what a repository said about itself. When the codename changes, `apt update` stops with an error until someone accepts the change:

```
E: Repository '... testing Release' changed its 'Codename' value from 'forky' to 'duke'
```

One setting accepts it: `Acquire::AllowReleaseInfoChange::Codename "true";`. Both the error and the setting were [tried with apt 3.3.9](#checked-while-writing-this). So a computer that names `testing` needs that setting before release day, or its updates stop.

## Approaches

**A. Name `testing` in Debian's sources, and ship the setting that accepts a new codename.** A computer then follows testing by itself, whether Tare releases anything that day or not.

- Size: small to medium. The installer's own sources and its rule for the network install; one settings file in a package; the name file's codename taken from Debian's, in `tare-release`; the two codename checks removed; tests in three files; five docs. About 12 files.
- New privileged surface: a few lines of `tare-release`'s script, which run as root when the package is set up and when `base-files` is updated, and set one line of Tare's name file. The installer already writes Debian's sources, and the settings file is read by apt.
- Cost: the setting is for every repository on the computer, not Debian's alone. A maker's repository that changes its codename is accepted too. Signatures are checked as before.

**B. Keep the codename, and move it with a package at each release.** A release of Tare rewrites `forky` to the next name on every computer.

- Size: a package script that rewrites Debian's sources as root, which A does not have, run again at every Debian release, for good. No apt setting.
- Cost: it works only if Tare releases on the day, and only for computers that take that update. A computer that is off for a month is Debian stable for that month, and then jumps. Between Debian's release and Tare's, every computer is.

**C. Leave it.** Computers become Debian stable. Size: nothing. It is the opposite of the decision, and is here for the comparison.

**Recommended: A.** Its [deciding test](#the-test-that-decided) passed. With A the promise holds without Tare doing anything on the day. B makes every Tare computer depend on a release that has to be on time, every two years.

### The test that decided

A is only right if Tare Store's updates honour the setting. Tare Store updates through PackageKit, which reads apt's settings by itself. So this was tried before anything else, on 2027-01-02, and **it passed: A stands.**

A small virtual machine with Debian testing, PackageKit 1.4.1 and apt 3.3.9 had one source, a signed repository of its own that names `testing`, `testing-updates` and `testing-security`. Its codename went from `forky` to `duke`, with a newer version of one package.

| | PackageKit's refresh after the change | The newer package |
|---|---|---|
| Without the setting | Fails, with apt's own error for each of the three suites | Not offered |
| With the setting | Ends well | Offered, and installed by PackageKit |
| With the setting taken away again, after that | Ends well: the new codename is the one it knows now | |

One thing to know: PackageKit reads apt's settings when it starts. A setting that arrived while it was running was not seen until it was started again. It ends by itself when it has nothing to do, so this does not matter for a file that is there from the install on.

## The design, for approach A

### New installs

The installer does this itself, for both kinds of install.

- **From the image:** `debian-late.sh` writes `debian.sources` with `testing testing-updates` and `testing-security`. It no longer reads the codename for this.
- **From Debian's own image:** Debian's installer has written `sources.list` with testing's codename of that day, whatever it is. `debian-late.sh` already reads that codename from the new system's own name file, before `tare-release` takes the file's place. It puts `testing`, `testing-updates` and `testing-security` where that codename, its `-updates` and its `-security` are, in the entries the installer wrote for `deb.debian.org/debian` and `security.debian.org/debian-security`. Nothing else in the file changes. It changes all of them or none: if one of those entries names something else, or an entry for another address names that codename, which is then a mirror of Debian's, the file stays as it is and the install ends with an error that says so, so that no computer starts out following two Debians.

Every install then ends with `testing` in Debian's sources, also after Debian's next release, and the install test asks the new system for that.

### The setting

One file in `/etc/apt/apt.conf.d`, `60tare-testing`, shipped by `tare-release`, so that it is there from the install on and an update can change it:

```
Acquire::AllowReleaseInfoChange::Codename "true";
```

Only the codename. apt lets a new version number through by itself, and the suite's name does not change for a source that names `testing`.

### Computers installed before

None is moved. The owner decided this on 2027-01-01: Tare has one user, the owner, who installs their computer again from the new image. So there is no package script that rewrites a computer's sources, and nothing to record or to test for one.

A computer that is not installed again keeps `forky` in Debian's sources, becomes Debian stable when Debian releases, and says nothing of it. Two commands move it by hand, the second for [Tare's own source](#tares-repository). The setting above comes with the update that follows:

```sh
sudo sed -i 's/\bforky\b/testing/g' /etc/apt/sources.list.d/debian.sources
sudo sed -i 's/^Suites: forky$/Suites: tare/' /etc/apt/sources.list.d/tare.sources
```

### Debian's codename in Tare

Tare stops writing it. The owner chose this on 2027-01-01 over a codename kept by hand, which would stop the image's build on the day Debian releases until someone changed it, and leave every computer with the old name until Tare's next release.

**The name file follows Debian's.** `tare-release` already moves Debian's name file aside, to `/usr/lib/os-release.debian`, and dpkg keeps `base-files`' own there through its updates. Tare's file is shipped without a `VERSION_CODENAME` line. The package's script copies that line from Debian's file:

- when the package is set up or updated, and
- whenever `base-files` updates its file, through a dpkg trigger on the name the file was moved to. A trigger on the file's own name does not fire; one on the moved name does ([checked](#checked-while-writing-this)).

So a computer's codename is Debian's own, from the update of `base-files` that brings the new one, with no release of Tare in between. Tare is as right about it as Debian testing is.

What follows from it:

- **`repository.conf` keeps its one value, `suite`**, which is now Tare's repository alone ([below](#tares-repository)). No second value is added, and no build script reads a codename.
- **The image's build stops comparing codenames.** It still reads testing's codename from Debian's index, for the folder of the disc's own package index.
- **`debian-late.sh` stops comparing them too.** It no longer leaves Tare's packages out of a system whose Debian has another codename: the packages have none of their own. It goes on reading the new system's codename, for the installer's sources ([above](#new-installs)).
- **Tare's name file stays a file of the package**, so that it is never missing, and differs from the packaged one by that line. `dpkg --verify` lists it, as it lists the files in `/etc` that Tare changes on purpose.
- **For a moment the line is not there:** between the unpack of `tare-release` and its setup, at an install and at each update of it. `lsb_release -cs` gives nothing in that moment. Nothing of a start or of an update reads it.
- **Where Debian's file has no such line**, Tare's gets none.

### Tare's repository

The suite of Tare's repository is renamed from `forky` to `tare`. It is a label, and nothing compares it with Debian's. With a name of its own it says nothing untrue after Debian's release, and never has to change again. `tare` cannot be taken for a suite of Debian's, and no apt pin on `stable` or `testing` matches it.

One change of `suite` in `repository.conf` carries the name to `tare.sources`, to the repository's index, where `Suite` and `Codename` are both `tare`, and to the packages' changelogs. The script that writes the index does not change.

**`forky` is dropped, and not kept beside the new name.** The owner decided this because Tare has one user today, the owner. The careful way is a second signed index under the old name, for good, for every computer that still names it. With one computer that is not worth a second file to sign at every release.

What that costs, and for whom:

- **The owner's computer is installed again** from the new image, as [above](#computers-installed-before).
- **An image of an earlier release installs a source that answers no more.** Its `tare.sources` names `forky`. Install from an image of this release or later.
- **Any other computer with Tare stops getting Tare's own updates** from the moment the repository has `tare` alone. Its `apt update` says at every run that Tare's source has no index, until the second command above is run there. The next update then brings the package whose file says the same, so dpkg asks nothing. Debian's updates go on.

**The release that brings the name** goes as the first release did ([development.md](development.md#before-the-first-release)):

1. Its merge brings `suite=tare` to `main`, and the release stops at its check of the live index, which is not there under the new name.
2. Run the Repository workflow by hand, on `main`, with no tag. It publishes a signed index with no packages under `tare`, and takes `forky` and its packages away.
3. Run the release's failed job again. The release goes out, and the repository gets its packages under `tare`.

Between steps 2 and 3 the repository has no packages, which only means that no computer is offered an update.

### When Debian releases

Nothing has to be done, on that day or after: installed computers go on updating, their name follows Debian's, and the image builds.

Two things are worth a look at the next release of Tare, and have a note in [development.md](development.md#when-debian-releases):

- **The installer is a new one.** The image is built on Debian's stable installer, which changes that day. The install test shows whether Tare's answers still fit it.
- **The makers' fixed names.** Docker's source names `trixie` because Docker has no `forky`; after the release it will. NVIDIA may get a `debian14`. Nothing breaks while they stay.

## Tests

- **The setting, with a real apt and no network:** a repository in the test's folder changes its codename. `apt-get update` fails without Tare's file and passes with it.
- **The install** ([`tests/iso.sh`](../tests/iso.sh)): from the image, `debian-late.sh` writes `testing` in all three places. From Debian's own image, it puts `testing` in the installer's `sources.list`, with its `deb-src` lines, once with `forky` as the system's codename and once with another; with one entry that names something else, it changes nothing and the install ends with its error. It installs Tare's packages on a system whose codename is not `forky`.
- **The image's build:** it builds an image when testing has another codename than `forky`, with the disc's index under that codename.
- **The packages** ([`tests/packages.sh`](../tests/packages.sh)): `tare.sources` names `tare`, the index has `tare` as `Suite` and `Codename`, and the changelogs have `tare`.
- **The name file** (the same file's test of the system's name): the packaged file has no `VERSION_CODENAME`; set up, it has the line of the stand-in for `base-files`; an update of that stand-in with another codename changes Tare's line in the same run of dpkg; an update of `tare-release` keeps it; with no such line in Debian's file there is none in Tare's; removing the package gives Debian's file back whole.
- **The install test:** the new system's Debian sources name `testing`, `testing-updates` and `testing-security`, and `apt-config dump` has the setting.
- **PackageKit through a codename change,** as [above](#the-test-that-decided), kept as a mode of the install test. Not built yet. It needs no network: the machine serves the repository to itself, and the whole run took some 20 seconds.

## Order of work

1. The test that decides, by hand, in a virtual machine. Done on 2027-01-02.
2. The setting, and new installs that name `testing`, with their tests and the install test's check. Built on 2027-01-02.
3. The name file's codename from Debian's, with the two comparisons taken out. Built on 2027-01-02.
4. The suite's new name. Built on 2027-01-02. The release that brings it, v0.4.0, still takes [three steps by hand](#tares-repository).
5. The docs: what Tare promises in the README, the installer's and the setup's pages, the note in development.md, and a line in [packages-design.md](packages-design.md) that points here. Written on 2027-01-02.

Step 2 has to be in the image that a computer is installed from before Debian releases. Debian has not given a date. Its last two releases were in June 2023 and August 2025.

## Decisions

Made by the owner, on 2027-01-01:

- Tare is always testing.
- The suite of Tare's repository is named `tare`. `forky` is dropped with no second index kept for it, because Tare has one user today.
- No computer is moved. The owner installs theirs again from the new image.
- Tare's name file takes Debian's codename from Debian's own file. Nothing is changed by hand when Debian releases.

Proposed here, and approved by the owner on 2027-01-02:

- Approach A. Its deciding test passed.
- The installer writes `testing` itself in both kinds of install. From Debian's own image it changes the installer's three entries or none.
- Tare's name file is shipped without the codename and gets the line when the package is set up, so `dpkg --verify` lists it.

## Left to the builder

How `tare-release`'s script writes the one line, the wording of messages, and how the tests stand in for Debian's mirror.

## Checked while writing this

On Tare, with apt 3.3.9 and PackageKit 1.4.1, on 2027-01-01:

- Debian's mirror answers for `testing`, `testing-updates` and `testing-security`, with `Codename: forky`, `forky-updates` and `forky-security`.
- **A source that names `testing`, and a codename that changes:** `apt-get update` ends with the error above and exit code 100. With `Acquire::AllowReleaseInfoChange::Codename=true` it ends well. Tried with a repository in a folder, with no signature.
- **A source that names the codename, whose suite goes from `testing` to `stable` and gets a version:** `apt-get update` ends well and says nothing. Tried the same way. This is what installed computers would see today.
- Debian's installer writes the codename to `sources.list`, not the suite it was asked for (`apt-setup`, `generators/50mirror`).
- **A trigger for a file that was moved aside,** with dpkg 1.23.12 in a throwaway dpkg folder: a package moved another's `/usr/lib/os-release` to `/usr/lib/os-release.debian` and shipped its own. When the other package was updated, a trigger on `/usr/lib/os-release` did not run the first package's script. A trigger on `/usr/lib/os-release.debian` ran it, with the new file already in place.
- Docker's repository has `trixie` and no `forky`.
- `unattended-upgrades`, which matches sources by codename, is not installed on Tare.

Not checked:

- Tare Store's own window through a codename change. The test used PackageKit's command line tool, `pkgcli`, which asks the same service.
- That `testing-updates` and `testing-security` move on the same day as `testing`. Past releases did; none can be tried ahead.
- The next codename. `duke` in the example is a stand-in.
