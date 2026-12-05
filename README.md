# Omarchy for the Raspberry Pi CM5

`build-cm5-image.sh` builds a disk image of [Omarchy](https://omarchy.org) for the Raspberry Pi Compute Module 5. It boots with the Pi's own firmware and Arch Linux ARM's `linux-rpi` kernel, not UEFI.

On first boot the image:
- grows its root partition to fill the disk,
- creates the machine's own pacman keyring,
- runs Omarchy's language, keyboard and account setup.

## Tested on

One CM5 Lite (8 GB, Wi-Fi, no eMMC) in an Argon40 ONE UP laptop:
- **Works:** booting straight from the NVMe, the desktop (Hyprland at 1920×1200), the keyboard and trackpad, Wi-Fi, and the screen's brightness keys.
- **Fails:** booting from the microSD slot. See [Known issues](#known-issues).

Other CM5 carriers and the Raspberry Pi 5 board use the same chip, so they should work, but nobody has tried them yet. Reports are welcome.

## Building

You need an **aarch64 machine running Omarchy**, for example a Snapdragon laptop. Packages come from the build host's own `/etc/pacman.conf`, so a host on Omarchy's RC channel builds an RC image.

```
sudo pacman -S --needed arch-install-scripts
sudo ./build-cm5-image.sh                  # omarchy-cm5.img, 16 GiB
sudo ./build-cm5-image.sh my.img 8G        # another name or size
KERNEL=linux-rpi-16k sudo ./build-cm5-image.sh   # 16K-page kernel: faster, a few apps break
```

The image holds about 6 GiB of data. Any size from 8G up works, because root grows to fill the disk on first boot.

## Writing it to the NVMe

This erases everything on the NVMe. Write it either:
- from another machine, with the SSD in a USB enclosure, or
- from a system booted on the CM5 from another disk.

```
lsblk                                      # find the NVMe; check it twice
sudo dd if=omarchy-cm5.img of=/dev/nvme0n1 bs=4M status=progress conv=fsync
```

Disconnect any other disk holding this same image before booting. Both carry the same root filesystem UUID.

The CM5's bootloader must try NVMe in its `BOOT_ORDER`, as `rpi-eeprom-config` shows it. Raspberry Pi OS's default for the CM5 includes it. To boot faster, put NVMe first, so the bootloader doesn't wait for USB and SD to time out. `BOOT_ORDER` is read right to left, so `0xf416` tries NVMe, then SD, then USB:

```
sudo rpi-eeprom-config --edit             # set BOOT_ORDER=0xf416, then reboot
```

### Trying it without erasing anything

If Raspberry Pi OS boots from the NVMe, you can try the image for one boot, without touching Raspberry Pi OS:

1. Write the image to a USB drive. It holds the root filesystem for this test.
2. Boot Raspberry Pi OS with the USB drive plugged in.
3. Copy the USB drive's boot partition into a subfolder of Raspberry Pi OS's boot partition:
   ```
   S=/media/$USER/BOOT F=/boot/firmware
   sudo mkdir -p $F/omarchy && sudo cp -r $S/. $F/omarchy/
   { echo 'os_prefix=omarchy/'; cat $F/omarchy/config.txt; } | sudo tee $F/tryboot.txt
   sudo reboot '0 tryboot'
   ```

The next reboot after that goes back to Raspberry Pi OS.

## Known issues

- **The microSD slot doesn't boot** on the tested ONE UP. The screen shows stripes, then goes black, and the ONE UP powers itself off after about 90 seconds. This happened with any kernel, including Raspberry Pi OS's full boot files copied onto the card. The cause is unknown.
- **The bootloader may not start some USB flash drives.** Linux can still read them once it's running.
- **From a slow USB drive, the first desktop may stay black, showing only the mouse cursor, until you click.** From the NVMe it comes up normally.
- **Wi-Fi can drop for a few seconds** when the access point steers clients between its radios (802.11v BSS transition). The Wi-Fi driver can't answer those requests. After each drop, the log shows harmless `brcmfmac: brcmf_set_channel … reason -52` lines.
- **Omarchy's boot backend is "none" on this image.** So there's no Limine snapshot boot menu. Kernel updates install straight into `/boot`, the FAT partition the firmware reads.

## Why not UEFI?

Omarchy's own Pi support is for the Pi 4, through UEFI and Limine, and there's upstream work on doing the same for the Pi 5. This image uses the Pi's own firmware and `linux-rpi` instead. That route needs no firmware changes, and it works on a CM5 today.

## Licence

MIT. See [LICENSE](LICENSE).
