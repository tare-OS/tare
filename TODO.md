# To do

Work that is decided and not yet built. Each entry says what is wanted, what it needs and where, and what was checked. Remove an entry with the commit that closes it.

## NVIDIA's driver from Tare Store

Someone with an NVIDIA card opens Tare Store, finds NVIDIA's driver and installs it as any app. With Secure Boot on, the store asks for a password once, and the next start asks for it again to enrol the key the driver is signed with. This is what Fedora does with GNOME Software.

Today the driver is [three commands and a key to enrol by hand](docs/desktop-setup.md#cuda-and-nvidias-driver), which only someone who reads the documentation finds.

### Decided

By the owner, on 2027-01-01:

- **The store offers the driver and the user chooses it.** The installer installs nothing and asks nothing about it.
- **No way back to the open driver is built.** When a new kernel breaks the driver's build, the computer starts with a basic, slow screen until NVIDIA fixes the driver, as on Fedora. The way back is the previous kernel, in the boot menu under Advanced options. The documentation says so.

### In Tare Store

Most of the work is in [Tare Store](https://github.com/tare-OS/tare-store), so it starts there.

- **The key's enrolment.** After the driver is installed with Secure Boot on, the store asks for a password, runs `mokutil --import /var/lib/dkms/mok.pub` with it as root, and offers to restart. GNOME Software has had this since Fedora 41: once the driver is installed its button says Enable, and a dialog leads to the restart. The store's source has none of it. Release 1.2.0 has no file and no build option for it, only one sentence in `ARCHITECTURE.md` that names a DKMS dialog.
- **Knowing which app needs a key.** The store has to tell the driver from a package that builds no kernel module.

Not checked: where this code is in GNOME Software 51.1, which the store comes from, and whether Software Next or Tare took it out. Not checked either: how GNOME Software marks an app as needing a key. NVIDIA describes what the user sees in its [driver installation guide](https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/615/gnome-software-integration.html).

### Here

- **An entry in the store for the driver.** NVIDIA's repository has no app catalogue, and the store lists no app without one. `tare-sources` gives VS Code, Firefox and Claude a catalogue of Tare's own (`packages/tare-sources/data/sources/vscode.catalog`), and the driver needs one the same way, `nvidia.catalog`, for the package `nvidia-open`.
- **The kernel's headers.** `nvidia-open` does not ask for `linux-headers-amd64`, and without it the driver installs and its module is never built. The store installs the one package its entry names. Either every install of Tare gets the headers, or a small package of Tare's own asks for both and the entry names that one. Not decided.
- **Cards the driver does not know.** The driver is for the GTX 16 and RTX 20 series and newer. NVIDIA's repository starts at release 590 and has no 580, the last for the GTX 900 and 10 series: `nvidia-open-580` and `nvidia-driver-pinning-580` are not in it. The entry has to say which cards it is for, and the store should keep it from a computer with no such card if it can. Not decided: where an older card's driver would come from. Debian's own is 550, in `non-free`, which Tare does not turn on.
- **The documentation.** [CUDA and NVIDIA's driver](docs/desktop-setup.md#cuda-and-nvidias-driver) names the cards, the store as the way to install, and what to do when a kernel's update breaks the build.

### Checked

On 2027-01-01, on a Tare computer with an AMD card. Nobody has tried the driver on Tare with an NVIDIA card.

- apt can install `nvidia-open` with `linux-headers-amd64`: 62 packages, a download of 385 MB, driver 620.70.10.
- `nvidia-kernel-support` turns the open drivers off, `nouveau` and `nova-core`, in `/etc/modprobe.d/nvidia.conf`. So a module that is not built or not enrolled leaves the card with no driver.
- DKMS signs what it builds with a key it makes itself, `/var/lib/dkms/mok.key`. It never enrols it. `mokutil` is on every install with UEFI, the only kind that has Secure Boot.
- NVIDIA's own chooser, `nvidia-driver-assistant`, is in its repository. It does not know Tare by name and needs `--distro debian:13`. Given a made-up RTX 3080 it names `nvidia-open`, which is right. Given a GTX 1080 it names `nvidia-open-580`, which the repository does not have.
- The boot menu has the advanced options, where an older kernel is. Not checked: that a kernel's update leaves the previous kernel installed, which the way back depends on. apt keeps it by its own rules, but the store removes the packages nothing needs after an update, and this computer has one kernel.
- Flathub has the driver's libraries for Flatpak apps (`org.freedesktop.Platform.GL.nvidia-620-70-10`), so Steam from Flathub needs nothing more.

The key's enrolment can be tried in a virtual machine, as [the install test does with Secure Boot](docs/development.md#secure-boot). The driver itself needs a real card: a desktop and a laptop with two cards at least.

### Not part of this

- Steam as a Debian package. It needs `contrib`, the `i386` architecture, and NVIDIA's 32-bit libraries, which `nvidia.sources` leaves out by naming `amd64` alone. Steam from Flathub needs none of that.
- A question in the installer, and a driver installed without one.

## The system image

What the work on [the system as one file](docs/installer.md#the-system-as-one-file) left open, from its final review on 2026-12-31. None of it stops an install. Each needs a decision or a run first.

### To decide

- **The packages marked as installed by hand.** An install from the system image marks 49 packages otherwise than one package by package: 46 libraries of the base system are automatic there and by hand in the other, and `dosfstools`, `libc-l10n` and `libpam-wtmpdb` are the other way round. The marks decide what `apt autoremove` offers to remove. On a laptop installed from the image on 2027-01-01 it offers nothing. Either that is enough, or the build of the image sets the marks.
- **The last step of the installer, run a second time.** `debian-late.sh` removes the file by which a copied system is known, `00tare-install`, as it starts. If that step is stopped after that and then chosen again in the installer's menu, it takes the system for one installed package by package. Not checked: what goes wrong then. To fix it, the system has to be known by something that stays until the step ends.

### To run

- **The Image workflow with the system on the image.** It has never run with `system_image` on. Releases build the same image in a workflow of their own, and v0.3.0's did.
- **An install package by package on a computer that needs firmware.** The firmware from the image's pool is proven on a laptop with the system image, and not the other way.
