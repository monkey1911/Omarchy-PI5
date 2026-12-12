# Notes for Claude

These notes are for working on this repo, or on the CM5 running the image it builds. Read README.md first. This file covers what the README doesn't.

## The machine

- **Hardware:** a CM5 Lite (8 GB, Wi-Fi, no eMMC, BCM2712 D0) in an Argon40 ONE UP laptop.
- **What it runs:** Omarchy from this image, installed on the NVMe. It boots straight from there.
- **EEPROM `BOOT_ORDER`:** `0xf416`, which tries NVMe, then SD, then USB. It was `0xf614` (USB, SD, NVMe) until 2026-12-04, when every boot waited for USB and SD to time out first. The bootloader is the 2026-12-02 release (build `Wed Dec 2 07:14:07 UTC 2026`), applied 2026-12-04 by hand from raspberrypi/rpi-eeprom `firmware-2712/default/pieeprom-2026-12-02.bin` (git blob `fcde9c96…`) with this machine's config, through `rpi-eeprom-update -d -f`. It fixes the 2026-11-29 release's NVMe/USB boot hang (rpi-eeprom#931) and gives SD cards 1 s to power up. Arch Linux ARM's `rpi5-eeprom` was still `20261129-2` then, so `rpi-eeprom-update` reports the running bootloader as newer than its LATEST; that's expected, and it won't downgrade.
- **Wi-Fi antenna:** the ONE UP's metal case blocks the CM5's own antenna, so the Wi-Fi must use the case's antenna on the CM5's u.FL socket: `dtparam=ant2` in `/boot/config.txt`. Switching to it took the signal from -76 dBm to -54 dBm (`iw dev wlan0 link`, 2026-12-11). The build script adds it with `ONEUP=1`. `dtparam=ant1` (the default) selects the CM5's own antenna, and `noant` turns both off.
- **No serial adapter.** Diagnose from the journal, and from `vclog -m` (Raspberry Pi's bootloader log), if it's installed.

## How it boots

- **No UEFI, no Limine.** The Pi firmware reads the FAT partition mounted at `/boot`: `config.txt`, `cmdline.txt`, `kernel8.img` from `linux-rpi`, the device trees and overlays. `omarchy-boot-backend` reports `none`.
- **`linux-rpi` owns `config.txt` and `cmdline.txt`** and lists them in its backup array. After an update, look for `.pacnew` files rather than assuming your edits were overwritten.
- **The screen:** the ONE UP's panel (BOE) is on `HDMI-A-2`, and there's no `/sys/class/backlight`. Brightness goes over DDC/CI on `/dev/i2c-14`, through Omarchy's `omarchy-brightness-display-ddc`. That needs `/etc/udev/rules.d/70-raspberry-pi-5-ddc.rules` (written by the build script), because Omarchy ships the equivalent rule for the Pi 4 only. Sent upstream as omacom/omarchy#21736 (branch `pi5-ddc-access` on the user's fork, cloned at `~/Projects/omarchy`); once it merges, the build script can drop its copy.
- **The battery** (installed 2026-12-04, following `docs/battery-driver.pdf`): `dtparam=i2c_arm=on` in `/boot/config.txt` gives `/dev/i2c-1`. The driver is `oneUpPower` v1.0.9 from `~/Projects/argon-oneup`, built with DKMS as `oneUpPower/1.0`, with `soc_shutdown=5` in `/etc/modprobe.d/oneUpPower.conf` (a clean poweroff when unplugged and below 5 %; it was 0, off, until 2026-12-04; it can be changed live through `/sys/module/oneUpPower/parameters/soc_shutdown`, 0 or 1 to 20). `oneup-battery.timer` runs `/usr/local/bin/oneup-battery-attach` 90 s after boot, which declares the gauge on `i2c-1` at `0x64`; `BAT0` and `AC0` then appear in `/sys/class/power_supply/`. No overlay, and nothing loads the module at boot. `setupdkms` writes `/etc/modules`, which Arch doesn't read; it was deleted.
- **Root:** Btrfs, mounted by UUID with `rootflags=subvol=@`. The subvolumes are `@`, `@home`, `@log` and `@pkg`.

## Testing boot changes safely

There's no boot menu, so a bad `config.txt`, kernel or device tree can leave the machine unbootable. Test with `tryboot` instead:

1. Put the new files in a subfolder of `/boot`.
2. Write `/boot/tryboot.txt` with `os_prefix=<subfolder>/` followed by the config to test.
3. Run `sudo reboot '0 tryboot'`.

The next boot after that uses the normal config again. This works from Omarchy too (2026-12-04): `sudo systemctl reboot --reboot-argument='0 tryboot'`. `os_prefix` is only needed when testing other kernel or device-tree files; to test a `config.txt` change alone, `tryboot.txt` can be a full copy of `config.txt` with the change. `/sys/firmware/devicetree/base/chosen/bootloader/tryboot` reads `1` during a tryboot.

Don't put comments after values in `config.txt` (`key=value  # note`). Put comments on their own line.

## What we learned getting it to boot

- **Every boot from the SD slot failed.** The screen showed stripes or went black, then the ONE UP powered itself off after about 90 s, without ever mounting root. This happened with ALARM's kernel, with Raspberry Pi's, and even with Raspberry Pi OS's complete boot files copied onto the card. The same files boot from the NVMe. The cause is unknown.
  - **SD boot worked on this ONE UP in October 2026:** an earlier Omarchy Pi install booted from an SD card with kernel 6.18.53 (see `docs/battery-driver.pdf`). So something has changed since. It isn't the bootloader update: every failed SD attempt was with the 2026-09-25 bootloader, before the 2026-12-04 update. Unknown: whether the NVMe was installed in October.
  - **Linux reads the SD slot fine** (tested 2026-12-04 with the 128 GB card, a SanDisk `SL128` from 2017, hot-plugged into the running system): it starts in UHS-I SDR104 with command queueing, and an 8 GB `O_DIRECT` read ran at 92 MB/s with no errors, timeouts or retuning. So the failure is in the bootloader's SD loading or in something early in an SD boot, not in Linux's SD driver.
  - **Not a duplicate root UUID:** the 128 GB card holds this same image (btrfs UUID `c38d0d48-…`, the NVMe root's), but during the failed SD boots the NVMe held Raspberry Pi OS. Still, never boot with both attached. Hot-plugged, the kernel mounts the copy with a `temp-fsid`, and the desktop auto-mounts it under `/run/media/kara/`; unmount it (`udisksctl unmount -b /dev/mmcblk0p2`) before doing anything else with it.
  - **Next test, if SD boot matters:** on the card's `cmdline.txt`, remove `quiet splash` and add `systemd.show_status=1`; boot from SD (SD first in `BOOT_ORDER`, then back to `0xf416`); photograph where it stops, and the bootloader's diagnostic screen. Pulling the card recovers to NVMe. The 2026-12-02 bootloader also gives SD cards 1 s instead of about 330 ms to power up, which some cards need.
  - **The failure looks exactly like the battery driver's early-attach freeze** in that PDF: bands or a black screen, no Wi-Fi, a power-off one to three minutes later, and nothing in the journal. Both look like a hard kernel hang early in boot. Why an SD boot would trigger it is unknown.
- **The bootloader couldn't start a 14.6 GB USB flash drive** on either USB-A port. Linux reads it fine.
- **The bootloader misread a 128 GB SD card at 50 MHz** (it read a partition type wrong), but read a 32 GB card fine.

## Open items

- **Wi-Fi drops (worked around):** the access point (multi-radio, 802.11v steering) sends BSS transition requests, `brcmfmac` can't answer them (`brcmf_p2p_send_action_frame: Unknown Frame: category 0xa, action 0x8`), and the connection drops for a few seconds, several times in the first minutes after boot. It happens about 30 s after each connection to the AP's 2.4 GHz radio: the AP steers to its 5 GHz radio (channel 100), and the roam times out after exactly 10 s. The network is UniFi (UDM Pro, two UAP-AC-SHD). Reported upstream in raspberrypi/linux#7758 (our comment adds the BTM trigger and the unsent BTM response). **Worked around on 2026-12-04 by turning off Band Steering on the UniFi APs** (a per-AP radio setting). Turning off BSS Transition for the network alone didn't stop the requests. After the change, the laptop sat on the 2.4 GHz radio for 90 s with no steering request (they had come 30 s after every 2.4 GHz join). Without steering, nothing moved it to 5 GHz, so the `Snepnet` NetworkManager profile is now locked to 5 GHz (`802-11-wireless.band a`; undo with `nmcli connection modify Snepnet 802-11-wireless.band ''`). It can still roam between both APs' 5 GHz radios (channels 100 and 128), but won't connect where only 2.4 GHz reaches. The driver bug itself is still open upstream.
  - The `brcmf_set_channel … reason -52` lines are tracked in raspberrypi/linux#6049; a fix to brcmfmac's regulatory notifier was under review there on 2026-12-04. They're harmless: during the rescan the chip refuses 5 GHz channels 34, 38, 42 and 46 (chanspecs `0xd022` to `0xd02e`). The kernel offers them because the chip's firmware never learns the country (`iw reg get` shows `phy#0` as `country 99`).
  - **Setting `ccode=US` in the chip's NVRAM file doesn't work** (tried 2026-12-04). The Raspberry Pi kernel logs `brcmfmac: intercepting ccode=US`, and the channels and messages stay. The only route left is a device-tree overlay with `brcm,ccode-map-trivial`, which is a boot change, for log noise only. Not worth it.
  - The NVRAM file the driver loads is `/usr/lib/firmware/updates/brcm/brcmfmac43455-sdio.raspberrypi,5-compute-module.txt`, a symlink owned by `firmware-raspberrypi`. Don't replace it; check any firmware file with `pacman -Qo` before changing it.
- **Battery, follow-ups:** the driver works (see "The machine"). Still open:
  - Is the early-attach freeze still there with v1.0.9? The driver was rewritten since October's v1.0.5 (deferred work instead of a kernel thread), so a shorter delay may now be safe. Test only with a way to reach the NVMe from another computer: the PDF's last-resort fix (`module_blacklist=oneUpPower` in `cmdline.txt`) needs it in a USB enclosure.
  - Charger detection at 100 %: with the charger plugged in and the battery full, the attach logs `AC Power is not connected at boot` and `AC0/online` reads 0, as in the PDF. Unplugging and replugging corrects it (`AC Power is connected.`, `BAT0` Full, UPower fully-charged). The driver infers the charger from current into the battery, and a full battery draws none.
  - The low-battery shutdown (5 %) hasn't fired yet. When it does, the log shows `Performing system shutdown: unplugged and power at …%`.
  - The build script can now set up the battery (`ONEUP=1`, or answer `y` at its `[y/N]` prompt; driver pinned to argon-oneup `eb490f3`). Not yet tested by building an image: check that the module is built for the image's kernel, `dtparam=i2c_arm=on` in its `config.txt`, and `oneup-battery.timer` enabled.
- **`xdg-desktop-portal-hyprland` crashes at login** (SIGSEGV, UID 964 `greeter`): the login screen's own portal crashes inside `exit()` when its Hyprland shuts down at login, about 0.2 s before the user session opens. It happened at 4 of 5 logins on 2026-12-04. It's harmless (the user session's portal is a separate process), and the crash dumps are root-only. It matches hyprwm/xdg-desktop-portal-hyprland#453 (1.5.0's exit-time segfault; a tested fix is posted there but not merged). Wait for a release with the fix; nothing to report.
- **The SD boot failure,** if booting from SD ever matters.

## In progress: the Pi 5 UEFI firmware on the CM5 (2026-12-11)

Goal: boot Omarchy's own ARM ISO and kernel (`linux-omarchy`) through the UEFI firmware, to test omacom/omarchy#21736 on a D0 with mainline's D0 tree, as its reviewers asked. The NVMe install stays untouched: the firmware is started for one boot through `tryboot`.

- **The firmware:** NumberOneGit/rpi5-uefi, built natively on the SP11 in `~/Projects/rpi5-uefi` (`./build.sh`, about a minute), with `PcdSystemTableMode` set to `2` (Device Tree) in `edk2-platforms/Platform/RaspberryPi/RPi5/RPi5.dsc`, because the firmware can't save settings.
- **The tree:** mainline's `bcm2712-d-rpi-5-b.dtb`, built from the Linux 7.3.6 tag in `~/Projects/rpi5-uefi/linux-dts`. Its root compatible is `"raspberrypi,5-model-b-d0", "brcm,bcm2712-d0"`, with no plain `brcm,bcm2712`.
- **On the CM5:** `/boot/RPI_EFI.fd`, `/boot/mainline-bcm2712-d-rpi-5-b.dtb` and `/boot/tryboot.txt`. No package owns them, and the normal boot doesn't read them.
- **The probe stick:** the 16 GB stick, formatted as a single EFI partition `UEFIPROBE`. It holds the UEFI Shell as `EFI/BOOT/BOOTAA64.EFI` and a `startup.nsh` that writes `uefi-ran.txt` (ver, map, pci) onto the stick and then runs `reset -s`. No screen is needed: if the firmware runs, the laptop turns itself off and the file appears.

**What happened (no serial, no external monitor):**

1. **With `device_tree=mainline-bcm2712-d-rpi-5-b.dtb`, the bootloader refused it:** "does not match compatible string brcm,bcm2712" and "The installed operating system (OS) does not indicate support for Raspberry Pi 5". It then fell back to the other boot modes. `os_check=0` gets past that.
2. **With `os_check=0`:** a black screen, no power-off, and no file on the stick.
3. **With the bootloader's usual CM5 tree (no `device_tree=`):** the same.
4. **With the kernel also moved away from the firmware's memory (`kernel_address=0x10000000`):** the same.

So the bootloader hands over without an error screen, and the firmware never draws anything or boots the stick.

**Next to try:**
1. A clean boot location: put only the firmware and the CM5 tree in `/boot/uefi/`, with `os_prefix=uefi/`, so the bootloader finds no kernel, as in the official layout.
2. The project's prebuilt `RPI_EFI.fd` (release `test1`, July 2025), to rule out our native build.
3. If neither works: the firmware may not support this CM5 or the ONE UP, for example the panel on the second HDMI output. Report it to NumberOneGit/rpi5-uefi.

**Also seen:** the bootloader reports `SD: card detected` with the slot empty. The ONE UP's card-detect line claims a card is there, which may be related to the SD boot failure.

## Rules

- Writing to a disk (`dd`, `sfdisk`, `mkfs`) needs the device confirmed with `lsblk` and the user's go-ahead first.
- Commits go out under the user's GitHub no-reply address, not a personal email.
