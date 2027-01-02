<div align="center">

<img src="media/tare-logo.svg" alt="Tare logo" width="160">

<h1>Tare</h1>

<p>A GNOME desktop distribution built on Debian testing.</p>

<a href="https://github.com/tare-OS/tare/releases/latest"><img src="https://img.shields.io/github/v/release/tare-OS/tare?style=flat-square" alt="Latest release"></a>
<a href="https://github.com/tare-OS/tare/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/tare-OS/tare/ci.yml?branch=main&style=flat-square&label=CI" alt="CI status"></a>
<a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg?style=flat-square" alt="MIT license"></a>

<p>
<a href="#install"><b>Install</b></a> &nbsp;·&nbsp;
<a href="#after-the-install"><b>After the install</b></a> &nbsp;·&nbsp;
<a href="#documentation"><b>Documentation</b></a> &nbsp;·&nbsp;
<a href="https://github.com/tare-OS/tare/releases"><b>Releases</b></a>
</p>

</div>

> Tare was developed with the help of generative AI. See [Use of AI](#use-of-ai).

Tare is a GNOME desktop distribution built on Debian testing. Its installer asks only what is yours to answer, works without a network, and leaves a desktop that is ready at the first login.

- **Debian underneath.** The packages are Debian's own, with Firefox from Mozilla and the GitHub CLI from GitHub. apt and Tare Store update all of them. CUDA and NVIDIA's driver are [an `apt install` away](docs/desktop-setup.md#cuda-and-nvidias-driver), from NVIDIA's own repository.
- **Always Debian testing.** New versions of GNOME and everything else come as ordinary updates. When Debian makes a release, Tare [goes on with the next testing](docs/installer.md#always-testing) by itself, with no upgrade to run and nothing to reinstall.
- **Rust and Docker from their makers.** [rustup](docs/desktop-setup.md#rust-and-docker-from-their-makers) installs Rust's own current release, and Docker's own packages are an `apt install` away.
- **GNOME's own apps.** Calendar, Contacts, Clocks, Weather and Maps are there. A few, such as Evolution and Tweaks, are left out. You can install any of them later.
- **Set up for you.** A dock, tray icons, Flatpak apps from Flathub, LibreOffice, Boxes for virtual machines, Amberol for music, and icons that follow your accent colour.
- **In your language.** Fonts, input methods, spelling dictionaries and translations are on the image, for every language the installer has.
- **Secure Boot stays on.** Debian's signed boot loader and kernel are left as they are.

## Install

1. Download [`tare-amd64.iso`](https://download.tareos.dev/tare-amd64.iso), and `tare-amd64.iso.sha256` from the [latest release](https://github.com/tare-OS/tare/releases/latest).
2. Check the download, in the folder that has both files:

   ```bash
   sha256sum -c tare-amd64.iso.sha256
   ```

3. Write the image to a USB stick. In GNOME Disks, select the stick and choose **Restore Disk Image**. This erases the stick.
4. Start the computer from the stick and choose **Install Tare**.

The installer asks for your language, country, keyboard, host name, name, user name and password, and how to partition the disk. It also asks for the time zone where the country has several, and whether to set up a network where there is a network card but no cable connected. When the install is complete, it waits for you to take the stick out and choose **Continue**, and then restarts.

The boot menu also has **Rescue mode**, which installs nothing and opens a shell in a system already on the disks.

If the graphical installer does not work on your screen, you can install in text mode: at **Rescue mode**, press `e` (UEFI) or `Tab` (BIOS), delete `rescue/enable=true` from the kernel line, and start it with `Ctrl+X` (UEFI) or `Enter` (BIOS).

### Install from the network

You can also install Tare with Debian's own netinst image for testing. At **Graphical install**, press `e` (UEFI) or `Tab` (BIOS) and add this to the kernel line:

```text
auto=true priority=high domain=lan url=https://github.com/tare-OS/tare/releases/latest/download/debian-preseed.cfg
```

Use the testing image: Debian's stable image would first install the stable base system from itself.

## After the install

Any setting you change is yours and wins over Tare's defaults. To put back what is missing from the desktop setup, run it again:

```bash
sudo bash /usr/share/tare/install.sh
```

GRUB's menu is hidden: press `Esc` while the computer starts to see it.

## Documentation

- [The installer](docs/installer.md): what it answers for you, which apps it leaves out, and what is on the image.
- [The desktop setup](docs/desktop-setup.md): what Tare adds to GNOME, and where each part is in the system.
- [The theme service](docs/theme-service.md): how icons and GTK 3 apps follow your accent and style.
- [The icon service](docs/icon-service.md): how the icons of the apps you install get Tare's colours.
- [Development](docs/development.md): how to build and test the image, and how to make a release.

## Reporting problems

Please report a problem in the [issue tracker](https://github.com/tare-OS/tare/issues). Say what you did, what happened and what you expected, and which version you have: the image you installed from, or what `dpkg-query -W tare-desktop-settings` prints. A problem with the dock, the store or another part with its own repository can go there.

Please don't report a security problem in a public issue. Use GitHub's [private vulnerability reporting](https://github.com/tare-OS/tare/security/advisories/new), as the [security policy](https://github.com/tare-OS/.github/blob/main/SECURITY.md) says.

## Use of AI

AI tools are used to develop Tare. They help write its code, tests and documentation.

## Maintainers

Tare is maintained by [@mordilloSan](https://github.com/mordilloSan). It is not part of Debian or GNOME.

## License

Tare is under the [MIT License](LICENSE). The installer's font, Adwaita Sans, is GNOME's, under the [SIL Open Font License 1.1](installers/AdwaitaSans-LICENSE).
