# Omarchy for the Raspberry Pi CM5

`build-cm5-image.sh` builds a disk image of [Omarchy](https://omarchy.org) for the Raspberry Pi Compute Module 5. It boots with the Pi's own firmware and Arch Linux ARM's `linux-rpi` kernel, not UEFI.

On first boot the image:
- grows its root partition to fill the disk,
- creates the machine's own pacman keyring,
- runs Omarchy's language, keyboard and account setup.

## Tested on

One CM5 Lite (8 GB, Wi-Fi, no eMMC) in an Argon40 ONE UP laptop:
- **Works:** booting straight from the NVMe, the desktop (Hyprland at 1920×1200), the keyboard and trackpad, Wi-Fi, the screen's brightness keys, and the battery status (see below).
- **Fails:** booting from the microSD slot. See [Known issues](#known-issues).

Other CM5 carriers and the Raspberry Pi 5 board use the same chip, so they should work, but nobody has tried them yet. Reports are welcome.

## Building

You need an **aarch64 machine running Omarchy**, for example a Snapdragon laptop. Packages come from the build host's own `/etc/pacman.conf`, so a host on Omarchy's RC channel builds an RC image.

```
sudo pacman -S --needed arch-install-scripts
sudo ./build-cm5-image.sh                  # omarchy-cm5.img, 16 GiB
sudo ./build-cm5-image.sh my.img 8G        # another name or size
KERNEL=linux-rpi-16k sudo ./build-cm5-image.sh   # 16K-page kernel: faster, a few apps break
ONEUP=1 sudo ./build-cm5-image.sh          # with Argon40 ONE UP support
```

The script asks whether to add **Argon40 ONE UP support** (default no); `ONEUP=1` or `ONEUP=0` answers in advance, and without a terminal to ask on it leaves it out. With it, the image:
- turns on the I2C bus the battery's fuel gauge sits on (`dtparam=i2c_arm=on`),
- builds [Jeff Curless's battery driver](https://github.com/JeffCurless/argon-oneup) with DKMS, so it's rebuilt on kernel updates,
- attaches the driver 90 seconds after boot, from a systemd timer. Attaching it early in boot froze the ONE UP, so nothing loads it at boot. [docs/battery-driver.pdf](docs/battery-driver.pdf) has the details.
- shuts down cleanly when the battery drops below 5 % while unplugged (`soc_shutdown` in `/etc/modprobe.d/oneUpPower.conf`),
- switches the Wi-Fi to the case's antenna (`dtparam=ant2`). The ONE UP's metal case blocks the CM5's own antenna.

The battery then appears in the top bar about 90 seconds after boot. Fetching the driver needs `git` on the build machine. Only say yes for a ONE UP: the I2C bus uses GPIO 2 and 3, which other carriers may use for something else.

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
