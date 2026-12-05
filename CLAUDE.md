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
- **The screen:** the ONE UP's panel (BOE) is on `HDMI-A-2`, and there's no `/sys/class/backlight`. Brightness goes over DDC/CI on `/dev/i2c-14`, through Omarchy's `omarchy-brightness-display-ddc`. That needs `/etc/udev/rules.d/70-raspberry-pi-5-ddc.rules` (written by the build script), because Omarchy ships the equivalent rule for the Pi 4 only.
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

- **`brcmfmac` noise and Wi-Fi drops:** `brcmf_set_channel … reason -52` in the log. The messages are harmless: the chip refuses 5 GHz channels 34, 38, 42 and 46 (chanspecs `0xd022`, `0xd026`, `0xd02a`, `0xd02e`) during a full rescan. They only appear after the Wi-Fi has dropped, though. The access point (multi-radio, 802.11v steering) sends BSS transition requests, `brcmfmac` can't answer them (`brcmf_p2p_send_action_frame: Unknown Frame: category 0xa, action 0x8`), and the connection drops for a few seconds. That's the real problem, and it's still open. **Test in progress (2026-12-04): setting the chip's country.** See below.
- **Battery status:** use Jeff Curless's driver, https://github.com/JeffCurless/argon-oneup (`battery/`). It's a kernel module, `oneUpPower.ko`, that reports the battery and AC power through `/sys/class/power_supply/` and shuts down cleanly when the battery runs low. Its installer only knows Debian- and Fedora-style systems. On this Arch install, build it against `linux-rpi-headers`, preferably through DKMS so it's rebuilt on every kernel update; the repo's battery README covers DKMS. Its `config/` snippets assume `/boot/firmware/config.txt`; here that file is `/boot/config.txt`.
- **The SD boot failure,** if booting from SD ever matters.

## In progress: the Wi-Fi chip's country

Linux's regulatory country is `US`, but the CYW43455's firmware never learns it: the CM5's NVRAM file has no `ccode`, and the device tree has no `brcm,ccode-map`. So the firmware uses its default (`iw reg get` shows `phy#0` as `country 99`) and offers channels 34 to 46.

The change being tested is an NVRAM copy with `ccode=US` and `regrev=0` appended, at:

`/usr/lib/firmware/updates/brcm/brcmfmac43455-sdio.raspberrypi,5-compute-module.txt`

The kernel checks `/usr/lib/firmware/updates/` before the normal folder, and no package owns the file. The original is `/usr/lib/firmware/brcm/brcmfmac43455-sdio.raspberrypi,5-compute-module.txt` (a symlink into `linux-firmware`'s Pi 4 file), and it is unchanged.

**If the Wi-Fi breaks, revert it** at the laptop's own keyboard:

```
sudo rm '/usr/lib/firmware/updates/brcm/brcmfmac43455-sdio.raspberrypi,5-compute-module.txt'
sudo reboot
```

That only affects Wi-Fi, never booting. To check whether the change worked: Wi-Fi connects, `iw phy phy0 info` no longer lists 5170 to 5230 MHz (channels 34 to 46) as usable, and `journalctl -k | grep 'reason -52'` stays empty even after the Wi-Fi drops. It's not expected to stop the drops caused by the access point's steering. If it works, move it into the build script and drop this section.

## Rules

- Writing to a disk (`dd`, `sfdisk`, `mkfs`) needs the device confirmed with `lsblk` and the user's go-ahead first.
- Commits go out under the user's GitHub no-reply address, not a personal email.
