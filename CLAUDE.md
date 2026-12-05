# Notes for Claude

These notes are for working on this repo, or on the CM5 running the image it builds. Read README.md first. This file covers what the README doesn't.

## The machine

- **Hardware:** a CM5 Lite (8 GB, Wi-Fi, no eMMC, BCM2712 D0) in an Argon40 ONE UP laptop.
- **What it runs:** Omarchy from this image, installed on the NVMe. It boots straight from there.
- **EEPROM `BOOT_ORDER`:** `0xf416`, which tries NVMe, then SD, then USB. It was `0xf614` (USB, SD, NVMe) until 2026-12-04, when every boot waited for USB and SD to time out first. The bootloader is the 2026-11-29 release.
- **No serial adapter.** Diagnose from the journal, and from `vclog -m` (Raspberry Pi's bootloader log), if it's installed.

## How it boots

- **No UEFI, no Limine.** The Pi firmware reads the FAT partition mounted at `/boot`: `config.txt`, `cmdline.txt`, `kernel8.img` from `linux-rpi`, the device trees and overlays. `omarchy-boot-backend` reports `none`.
- **`linux-rpi` owns `config.txt` and `cmdline.txt`** and lists them in its backup array. After an update, look for `.pacnew` files rather than assuming your edits were overwritten.
- **The screen:** the ONE UP's panel (BOE) is on `HDMI-A-2`, and there's no `/sys/class/backlight`. Brightness goes over DDC/CI on `/dev/i2c-14`, through Omarchy's `omarchy-brightness-display-ddc`. That needs `/etc/udev/rules.d/70-raspberry-pi-5-ddc.rules` (written by the build script), because Omarchy ships the equivalent rule for the Pi 4 only. Sent upstream as omacom/omarchy#21736 (branch `pi5-ddc-access` on the user's fork, cloned at `~/Projects/omarchy`); once it merges, the build script can drop its copy.
- **Root:** Btrfs, mounted by UUID with `rootflags=subvol=@`. The subvolumes are `@`, `@home`, `@log` and `@pkg`.

## Testing boot changes safely

There's no boot menu, so a bad `config.txt`, kernel or device tree can leave the machine unbootable. Test with `tryboot` instead:

1. Put the new files in a subfolder of `/boot`.
2. Write `/boot/tryboot.txt` with `os_prefix=<subfolder>/` followed by the config to test.
3. Run `sudo reboot '0 tryboot'`.

The next boot after that uses the normal config again. This worked from Raspberry Pi OS. It hasn't been tried from Omarchy yet.

Don't put comments after values in `config.txt` (`key=value  # note`). Put comments on their own line.

## What we learned getting it to boot

- **Every boot from the SD slot failed.** The screen showed stripes or went black, then the ONE UP powered itself off after about 90 s, without ever mounting root. This happened with ALARM's kernel, with Raspberry Pi's, and even with Raspberry Pi OS's complete boot files copied onto the card. The same files boot from the NVMe. The cause is unknown.
- **The bootloader couldn't start a 14.6 GB USB flash drive** on either USB-A port. Linux reads it fine.
- **The bootloader misread a 128 GB SD card at 50 MHz** (it read a partition type wrong), but read a 32 GB card fine.

## Open items

- **Wi-Fi drops:** the access point (multi-radio, 802.11v steering) sends BSS transition requests, `brcmfmac` can't answer them (`brcmf_p2p_send_action_frame: Unknown Frame: category 0xa, action 0x8`), and the connection drops for a few seconds, several times in the first minutes after boot. It happens about 30 s after each connection to the AP's 2.4 GHz radio: the AP steers to its 5 GHz radio (channel 100), and the roam times out after exactly 10 s. The network is UniFi (UDM Pro, two UAP-AC-SHD). Reported upstream in raspberrypi/linux#7758 (our comment adds the BTM trigger and the unsent BTM response). To try: turn off **BSS Transition** for the network in the UniFi controller, or turn off the chip's own roaming (`brcmfmac` `roamoff=1`).
  - The `brcmf_set_channel … reason -52` lines are tracked in raspberrypi/linux#6049; a fix to brcmfmac's regulatory notifier was under review there on 2026-12-04. They're harmless: during the rescan the chip refuses 5 GHz channels 34, 38, 42 and 46 (chanspecs `0xd022` to `0xd02e`). The kernel offers them because the chip's firmware never learns the country (`iw reg get` shows `phy#0` as `country 99`).
  - **Setting `ccode=US` in the chip's NVRAM file doesn't work** (tried 2026-12-04). The Raspberry Pi kernel logs `brcmfmac: intercepting ccode=US`, and the channels and messages stay. The only route left is a device-tree overlay with `brcm,ccode-map-trivial`, which is a boot change, for log noise only. Not worth it.
  - The NVRAM file the driver loads is `/usr/lib/firmware/updates/brcm/brcmfmac43455-sdio.raspberrypi,5-compute-module.txt`, a symlink owned by `firmware-raspberrypi`. Don't replace it; check any firmware file with `pacman -Qo` before changing it.
- **Battery status:** use Jeff Curless's driver, https://github.com/JeffCurless/argon-oneup (`battery/`). It's a kernel module, `oneUpPower.ko`, that reports the battery and AC power through `/sys/class/power_supply/` and shuts down cleanly when the battery runs low. Its installer only knows Debian- and Fedora-style systems. On this Arch install, build it against `linux-rpi-headers`, preferably through DKMS so it's rebuilt on every kernel update; the repo's battery README covers DKMS. Its `config/` snippets assume `/boot/firmware/config.txt`; here that file is `/boot/config.txt`.
- **The SD boot failure,** if booting from SD ever matters.

## Rules

- Writing to a disk (`dd`, `sfdisk`, `mkfs`) needs the device confirmed with `lsblk` and the user's go-ahead first.
- Commits go out under the user's GitHub no-reply address, not a personal email.
