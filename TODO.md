# To do

Work that is decided and not yet built. Each entry says what is wanted, what it needs and where, and what was checked. Remove an entry with the commit that closes it.

## NVIDIA's driver from Tare Store

Someone with an NVIDIA card opens Tare Store, finds NVIDIA's driver and installs it as any app. With Secure Boot on, the firmware has to know the key the driver is signed with: a code of four digits is shown once, and the next start asks for it on a blue screen. Fedora does this in GNOME Software.

Today the driver is [one command](docs/desktop-setup.md#cuda-and-nvidias-driver), `sudo apt install tare-nvidia-driver`, which only someone who reads the documentation finds. Two parts are built here: that package, and the installer's step for the key ([NVIDIA's driver](docs/development.md#nvidias-driver), [the key of NVIDIA's driver](docs/installer.md#the-key-of-nvidias-driver)). What is left is the store's entry for the driver, and the store's own part.

### Decided

By the owner, on 2027-01-01:

- **The store offers the driver and the user chooses it.** The installer does not install it.
- **No way back to the open driver is built.** When a new kernel breaks the driver's build, the computer starts with a basic, slow screen until NVIDIA fixes the driver, as on Fedora. The way back is the previous kernel, in the boot menu under Advanced options. The documentation says so.

By the owner, on 2027-01-02. These change two things decided the day before: that the installer asks nothing about the driver, and that a package of Tare's enrols the key with a password the user chooses.

- **The installer has the key enrolled, and nothing more.** Only on a computer with Secure Boot on and an NVIDIA card. It makes DKMS's key, asks the firmware to take it, and shows one message with the code and what to press. The install restarts the computer anyway, so the blue screen comes once, then, and the driver installed later needs none. The blue screen waits until a key is pressed, since an install is often left alone. "Continue boot" there is how someone who wants no driver says no.
- **The code is four digits the computer makes, as on Fedora.** Nobody chooses a password. The code is asked for once, at the computer itself, and protects nothing after that.
- **After the install, the store asks for the key in a window of its own.** It shows the code and the steps, and a small program of the store's runs `mokutil` as root, once. The store removed its code for this on 2026-12-26 (`eef60fef4`: 24 files, with a program that runs as root and its polkit actions) and builds a smaller one. Not taken: a question of the package's own shown by the store through PackageKit, whose text and window the store cannot shape.
- **The package does not ask when it is installed.** It says in one line what to do, for someone in a terminal, and asks only under `sudo dpkg-reconfigure tare-nvidia-driver`.

Not taken either day: the driver built and signed when Tare is released, which would still have every computer enrol a key and would need a build for each of Debian's kernels; and a boot loader signed by Tare.

### In Tare Store

The store's part is work in [its own repository](https://github.com/tare-OS/tare-store). What the two sides agree on:

- **Which app needs a key.** The app's entry in the catalogue carries `<custom><value key="GnomeSoftware::requires-dkms-key">True</value></custom>`.
- **Where the key is.** `/var/lib/dkms/mok.pub`, and nowhere else. Once `tare-nvidia-driver` is installed on a computer with Secure Boot on, the file is there: the package has DKMS make it where DKMS has not yet.
- **What the store reads, not as root.** `mokutil --sb-state`, and `mokutil --test-key /var/lib/dkms/mok.pub`. "is not enrolled" opens the window. "is already in the enrollment request" needs a restart only. With no key file there is nothing to do.
- **What the store's program runs as root.** `/usr/bin/mokutil --import /var/lib/dkms/mok.pub` with a code of four digits, each from 1 to 9, and then `/usr/bin/mokutil --timeout -1`.
- **The restart.** The package writes `/run/reboot-required` and its name in `/run/reboot-required.pkgs` on every install and update, whatever the key's state, for PackageKit to tell the store.

### Here

- **An entry in the store for the driver.** NVIDIA's repository has no app catalogue, and the store lists no app without one. `tare-sources` gives VS Code, Firefox and Claude a catalogue of Tare's own (`packages/tare-sources/data/sources/vscode.catalog`), and the driver needs one the same way, `nvidia.catalog`, for the package `tare-nvidia-driver`, with the line above that says it needs a key. It is not written, for three things the owner has to give: an icon, as every catalogue here has its vendor's own in 128 pixels and NVIDIA's mark is NVIDIA's; the words that say which cards the driver is for, with the point below; and the entry's id and kind. The other catalogues are named after the host of their apt source, and this package comes from Tare's own repository.
- **Cards the driver does not know.** The driver is for the GTX 16 and RTX 20 series and newer. NVIDIA's repository starts at release 590 and has no 580, the last for the GTX 900 and 10 series: `nvidia-open-580` and `nvidia-driver-pinning-580` are not in it. The entry has to say which cards it is for, and the store should keep it from a computer with no such card if it can. Not decided: where an older card's driver would come from. Debian's own is 550, in `non-free`, which Tare does not turn on. The installer's step looks for any NVIDIA card, old or new: on an old one it enrols a key no driver will use, which harms nothing.
- **The documentation.** [CUDA and NVIDIA's driver](docs/desktop-setup.md#cuda-and-nvidias-driver) names the cards and what to do when a kernel's update breaks the build. It says the store does not list the driver yet, which the commit that adds the entry changes.

### Checked

On 2027-01-01, on a Tare computer with an AMD card. Nobody has tried the driver on Tare with an NVIDIA card.

- apt can install `nvidia-open` with `linux-headers-amd64`: 62 packages, a download of 385 MB, driver 620.70.10.
- `nvidia-kernel-support` turns the open drivers off, `nouveau` and `nova-core`, in `/etc/modprobe.d/nvidia.conf`. So a module that is not built or not enrolled leaves the card with no driver.
- DKMS signs what it builds with a key it makes itself, `/var/lib/dkms/mok.key`. It never enrols it. `mokutil` is on every install with UEFI, the only kind that has Secure Boot.
- The same day, in a virtual machine with Secure Boot: the blue screen comes up at the first start after the install, waits once it is told to, and takes the key with the code; **Continue boot** drops the request and the system starts. The kernel then loads a module signed with that key, and refuses the same module unsigned. `tare-nvidia-driver`'s own scripts are tried with stand-ins for `mokutil`, `dkms` and debconf alone: not with the package installed by apt or by the store on a computer with Secure Boot.
- NVIDIA's own chooser, `nvidia-driver-assistant`, is in its repository. It does not know Tare by name and needs `--distro debian:13`. Given a made-up RTX 3080 it names `nvidia-open`, which is right. Given a GTX 1080 it names `nvidia-open-580`, which the repository does not have.
- The boot menu has the advanced options, where an older kernel is. Not checked: that a kernel's update leaves the previous kernel installed, which the way back depends on. apt keeps it by its own rules, but the store removes the packages nothing needs after an update, and this computer has one kernel.
- Flathub has the driver's libraries for Flatpak apps (`org.freedesktop.Platform.GL.nvidia-620-70-10`), so Steam from Flathub needs nothing more.

The key's enrolment can be tried in a virtual machine, as [the install test does with Secure Boot](docs/development.md#secure-boot). The driver itself needs a real card: a desktop and a laptop with two cards at least.

### Not part of this

- Steam as a Debian package. It needs `contrib`, the `i386` architecture, and NVIDIA's 32-bit libraries, which `nvidia.sources` leaves out by naming `amd64` alone. Steam from Flathub needs none of that.
- A driver that the installer installs.
