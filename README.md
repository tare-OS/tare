# Tare

A GNOME desktop distribution built on Debian testing: an installer image that asks only what is yours to answer.

The answers also work without the image, from the network, with Debian's own netinst image for testing. Press `e` (UEFI) or `Tab` (BIOS) at **Graphical install** and add to the kernel line:

```text
auto=true priority=high domain=lan url=https://github.com/mordilloSan/linux-toolbox/releases/latest/download/debian-preseed.cfg
```
