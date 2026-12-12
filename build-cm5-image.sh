#!/bin/bash
# Build an Omarchy image for the Raspberry Pi CM5: Pi firmware -> linux-rpi, btrfs root.
# The first boot asks for language, keyboard and account (Omarchy's deferred provisioning),
# grows the root to fill the SD card/disk, and makes the machine's own pacman keyring.
#
# Run as root on an aarch64 Omarchy machine (packages come from this host's pacman.conf):
#   sudo ./build-cm5-image.sh [omarchy-cm5.img] [size, default 16G]
#   KERNEL=linux-rpi-16k sudo ./build-cm5-image.sh   # 16K pages: faster, a few apps break
#   ONEUP=1 sudo ./build-cm5-image.sh   # Argon40 ONE UP support (battery, case Wi-Fi antenna); ONEUP=0 for none (else it asks, default no)
set -euo pipefail

IMG=${1:-omarchy-cm5.img}
SIZE=${2:-16G}
KERNEL=${KERNEL:-linux-rpi}
ONEUP=${ONEUP:-}
# The ONE UP battery driver (JeffCurless/argon-oneup), pinned to the commit tested on a ONE UP.
ONEUP_REPO=https://github.com/JeffCurless/argon-oneup.git
ONEUP_COMMIT=eb490f3
ONEUP_SRC=""
MNT=$(mktemp -d /tmp/omarchy-cm5.XXXXXX)
LOOP=""

die() { echo "error: $*" >&2; exit 1; }

(( EUID == 0 )) || die "run as root"
[[ $(uname -m) == aarch64 ]] || die "build on an aarch64 machine (no qemu path here)"
for cmd in pacstrap arch-chroot sfdisk mkfs.fat mkfs.btrfs losetup omarchy-pkg-defaults; do
  command -v "$cmd" >/dev/null || die "missing $cmd (pacstrap/arch-chroot: pacman -S arch-install-scripts)"
done
[[ -e $IMG ]] && die "$IMG already exists; remove it first"

# Argon40 ONE UP: battery driver, I2C bus, a delayed attach and the case antenna (see docs/battery-driver.pdf).
if [[ -z $ONEUP && -t 0 ]]; then
  read -r -p "Add Argon40 ONE UP support (battery, case Wi-Fi antenna)? [y/N] " answer
  [[ $answer =~ ^[Yy] ]] && ONEUP=1 || ONEUP=0
fi
ONEUP=${ONEUP:-0}
[[ $ONEUP == [01] ]] || die "ONEUP must be 1 or 0"
if [[ $ONEUP == 1 ]]; then
  command -v git >/dev/null || die "missing git (needed for the ONE UP battery driver)"
  # Fetch it before anything else, so a network failure stops the build early.
  ONEUP_SRC=$(mktemp -d)
  git clone -q "$ONEUP_REPO" "$ONEUP_SRC"
  git -C "$ONEUP_SRC" -c advice.detachedHead=false checkout -q "$ONEUP_COMMIT"
fi

cleanup() {
  # gpg-agents from pacstrap (host side) or the chroot keep the image busy, and umount would fail.
  pkill -f "gpg-agent --homedir $MNT/" 2>/dev/null || true
  for p in /proc/[0-9]*; do [[ $p/root -ef $MNT ]] && kill "${p#/proc/}" 2>/dev/null || true; done
  sleep 1
  umount -R "$MNT" 2>/dev/null || echo "warning: $MNT is still mounted; the image is not cleanly unmounted" >&2
  [[ -n $LOOP ]] && losetup -d "$LOOP" 2>/dev/null || true
  rmdir "$MNT" 2>/dev/null || true
  [[ -n $ONEUP_SRC ]] && rm -rf "$ONEUP_SRC" || true
}
trap cleanup EXIT

# ── Disk: GPT (the Pi 5 bootloader reads it), FAT /boot for the firmware, btrfs root ──
truncate -s "$SIZE" "$IMG"
sfdisk -q "$IMG" <<'EOF'
label: gpt
size=1GiB, type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7, name=boot
type=B921B045-1DF0-41C3-AF44-4C6F280D3FAE, name=root
EOF
LOOP=$(losetup --find --partscan --show "$IMG")
mkfs.fat -F32 -n BOOT "${LOOP}p1" >/dev/null
mkfs.btrfs -q -L omarchy "${LOOP}p2"
# Read UUIDs only after formatting.
BOOT_UUID=$(blkid -s UUID -o value "${LOOP}p1")
ROOT_UUID=$(blkid -s UUID -o value "${LOOP}p2")

# Same subvolume layout as an Omarchy ISO (archinstall) install.
mount "${LOOP}p2" "$MNT"
for sv in @ @home @log @pkg; do btrfs -q subvolume create "$MNT/$sv"; done
umount "$MNT"

OPTS=compress=zstd,noatime
mount -o "$OPTS,subvol=@" "${LOOP}p2" "$MNT"
mkdir -p "$MNT"/{boot,home,var/log,var/cache/pacman/pkg}
mount -o "$OPTS,subvol=@home" "${LOOP}p2" "$MNT/home"
mount -o "$OPTS,subvol=@log" "${LOOP}p2" "$MNT/var/log"
mount -o "$OPTS,subvol=@pkg" "${LOOP}p2" "$MNT/var/cache/pacman/pkg"
mount "${LOOP}p1" "$MNT/boot"

# ── Image manifest first, so every Omarchy hook in the chroot sees the CM5, not this host ──
install -d -m 0755 "$MNT/var/lib/omarchy/image"
printf 'format=1\nplatform=aarch64\n' >"$MNT/var/lib/omarchy/image/target"
chmod 0644 "$MNT/var/lib/omarchy/image/target"

# ── Packages ──
# sudo drops OMARCHY_PATH, and without it the list comes back empty; a plain assignment lets set -e catch that.
pkg_list=$(OMARCHY_PATH=/usr/share/omarchy omarchy-pkg-defaults aarch64)
mapfile -t omarchy_pkgs <<<"$pkg_list"
(( ${#omarchy_pkgs[@]} > 100 )) || die "omarchy-pkg-defaults gave only ${#omarchy_pkgs[@]} packages"

# pacman applies the build host's /etc/pacman.d/hooks to the target, and this host's limine
# hooks run scripts the image doesn't have; point HookDir at an empty folder instead.
HOOKDIR=$(mktemp -d)
PACCONF=$(mktemp)
sed "/^\[options\]/a HookDir = $HOOKDIR/" /etc/pacman.conf >"$PACCONF"
oneup_pkgs=()
[[ $ONEUP == 1 ]] && oneup_pkgs=(dkms "$KERNEL-headers")
pacstrap -C "$PACCONF" -K -c "$MNT" base "$KERNEL" raspberrypi-bootloader firmware-raspberrypi rpi5-eeprom \
  archlinuxarm-keyring linux-firmware btrfs-progs snapper sudo omarchy "${omarchy_pkgs[@]}" "${oneup_pkgs[@]}"
rm -rf "$HOOKDIR" "$PACCONF"
# The stock pacman.conf lists repos pacstrap never synced (aur). Use this host's, as the ISO uses
# its own, until Omarchy's post-install/pacman.sh writes the target's real one.
cp /etc/pacman.conf "$MNT/etc/pacman.conf"

# ── System config ──
cat >"$MNT/etc/fstab" <<EOF
UUID=$ROOT_UUID  /                      btrfs  $OPTS,subvol=@     0 0
UUID=$ROOT_UUID  /home                  btrfs  $OPTS,subvol=@home 0 0
UUID=$ROOT_UUID  /var/log               btrfs  $OPTS,subvol=@log  0 0
UUID=$ROOT_UUID  /var/cache/pacman/pkg  btrfs  $OPTS,subvol=@pkg  0 0
UUID=$BOOT_UUID  /boot                  vfat   defaults,umask=0077 0 2
EOF
echo omarchy >"$MNT/etc/hostname"
echo "root=UUID=$ROOT_UUID rootflags=subvol=@ rw rootwait console=serial0,115200 console=tty1 quiet splash" \
  >"$MNT/boot/cmdline.txt"

# Omarchy's own system setup, user deferred to first boot.
arch-chroot "$MNT" omarchy-apply-system --defer-provisioning --first-install

# Arm first-boot account setup (what a deferred-provisioning ISO install leaves behind).
install -d -m 0755 "$MNT/var/lib/omarchy/provisioning"
touch "$MNT/var/lib/omarchy/provisioning/pending"
install -m 0644 "$MNT/usr/share/omarchy/install/provisioning/omarchy-provision-owner.service" \
  "$MNT/etc/systemd/system/omarchy-provision-owner.service"
arch-chroot "$MNT" systemctl enable omarchy-provision-owner.service

# Grow the root partition and btrfs to fill the SD card (or eMMC/NVMe) on first boot.
install -Dm755 /dev/stdin "$MNT/usr/local/sbin/cm5-grow-root" <<'EOF'
#!/bin/bash
set -euo pipefail
part=$(findmnt -no SOURCE / | sed 's/\[.*//')
disk=/dev/$(lsblk -no PKNAME "$part")
num=$(cat "/sys/class/block/${part#/dev/}/partition")
sfdisk --relocate gpt-bak-std "$disk"
echo ", +" | sfdisk --no-reread -N "$num" "$disk"
partx -u "$disk"
btrfs filesystem resize max /
rm -f /etc/cm5-grow-root.pending
EOF
cat >"$MNT/etc/systemd/system/cm5-grow-root.service" <<'EOF'
[Unit]
Description=Grow the root partition to fill the disk (first boot)
ConditionPathExists=/etc/cm5-grow-root.pending
After=local-fs.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/cm5-grow-root

[Install]
WantedBy=multi-user.target
EOF
touch "$MNT/etc/cm5-grow-root.pending"
arch-chroot "$MNT" systemctl enable cm5-grow-root.service

# The BCM2712's two HDMI DDC buses, for the active desktop user, so the brightness keys can set
# an external monitor's brightness over DDC/CI. Omarchy ships this rule for the Pi 4 only, and
# ddcutil's own rule only matches PCI display controllers, so ddcutil fails with EACCES.
install -Dm644 /dev/stdin "$MNT/etc/udev/rules.d/70-raspberry-pi-5-ddc.rules" <<'EOF'
# The BCM2712's (Pi 5, CM5) two HDMI DDC buses, for the active desktop user. Only these two.
SUBSYSTEM=="i2c-dev", KERNEL=="i2c-*", SUBSYSTEMS=="platform", DRIVERS=="brcmstb-i2c", KERNELS=="107d508200.i2c", TAG+="uaccess"
SUBSYSTEM=="i2c-dev", KERNEL=="i2c-*", SUBSYSTEMS=="platform", DRIVERS=="brcmstb-i2c", KERNELS=="107d508280.i2c", TAG+="uaccess"
EOF

# ── Argon40 ONE UP battery (optional; docs/battery-driver.pdf) ──
# The driver hard-freezes the machine if it binds early in boot, so nothing loads it at boot
# and there is no overlay: a timer declares the CW2217 fuel gauge on i2c-1 90 s after boot.
if [[ $ONEUP == 1 ]]; then
  # The I2C bus the gauge sits on. linux-rpi ships the line commented out.
  if grep -q '^#dtparam=i2c_arm=on$' "$MNT/boot/config.txt"; then
    sed -i 's/^#dtparam=i2c_arm=on$/dtparam=i2c_arm=on/' "$MNT/boot/config.txt"
  elif ! grep -q '^dtparam=i2c_arm=on$' "$MNT/boot/config.txt"; then
    printf '\n# Argon40 ONE UP: the battery fuel gauge'"'"'s I2C bus\ndtparam=i2c_arm=on\n' >>"$MNT/boot/config.txt"
  fi

  # The case is metal and blocks the CM5's own antenna; use the case antenna on the CM5's u.FL socket.
  grep -q '^dtparam=ant2$' "$MNT/boot/config.txt" ||
    printf '\n# Argon40 ONE UP: the case'"'"'s Wi-Fi antenna (the metal case blocks the CM5'"'"'s own)\ndtparam=ant2\n' >>"$MNT/boot/config.txt"

  # The DKMS tree upstream's setupdkms builds, for the image's kernel rather than this host's.
  dkms_dir="$MNT/usr/src/oneUpPower-1.0"
  install -Dm644 "$ONEUP_SRC/battery/dkms/dkms.conf" "$dkms_dir/dkms.conf"
  install -Dm755 "$ONEUP_SRC/battery/dkms/postinstall" "$dkms_dir/postinstall"
  install -Dm644 "$ONEUP_SRC/battery/lib.sh" "$dkms_dir/lib.sh"
  install -Dm644 "$ONEUP_SRC/battery/dkms/Makefile" "$dkms_dir/src/Makefile"
  install -Dm644 "$ONEUP_SRC/battery/kdir.sh" "$dkms_dir/src/kdir.sh"
  install -Dm644 "$ONEUP_SRC/battery/oneUpPower.c" "$dkms_dir/src/oneUpPower.c"
  # Shut down cleanly when unplugged below 5 %. Written first, so postinstall keeps it.
  echo 'options oneUpPower soc_shutdown=5' >"$MNT/etc/modprobe.d/oneUpPower.conf"

  kver=""
  for dir in "$MNT"/usr/lib/modules/*/; do
    [[ -e $dir/build ]] && kver=$(basename "$dir")
  done
  [[ -n $kver ]] || die "no kernel headers in the image for the ONE UP battery driver"
  arch-chroot "$MNT" dkms add -m oneUpPower -v 1.0
  arch-chroot "$MNT" dkms install -m oneUpPower -v 1.0 -k "$kver"
  # postinstall adds the module to /etc/modules for Debian; nothing reads it on Arch.
  rm -f "$MNT/etc/modules"

  install -Dm755 /dev/stdin "$MNT/usr/local/bin/oneup-battery-attach" <<'EOF'
#!/bin/sh
# Attach the ONE UP battery gauge. Skips itself if the last attempt crashed.
FLAG=/var/lib/oneup-battery.pending
[ -e /sys/bus/i2c/devices/1-0064 ] && exit 0
if [ -e "$FLAG" ]; then
    echo "Last attach did not finish; skipping. Delete $FLAG to retry."
    exit 0
fi
touch "$FLAG"; sync
echo oneup-battery 0x64 > /sys/bus/i2c/devices/i2c-1/new_device
sleep 60
rm -f "$FLAG"; sync
EOF
  cat >"$MNT/etc/systemd/system/oneup-battery.service" <<'EOF'
[Unit]
Description=Attach Argon ONE UP battery gauge

[Service]
Type=oneshot
ExecStart=/usr/local/bin/oneup-battery-attach
EOF
  cat >"$MNT/etc/systemd/system/oneup-battery.timer" <<'EOF'
[Unit]
Description=Attach Argon ONE UP battery gauge after boot settles

[Timer]
OnBootSec=90

[Install]
WantedBy=timers.target
EOF
  arch-chroot "$MNT" systemctl enable oneup-battery.timer
fi

arch-chroot "$MNT" mkinitcpio -P

# ── Per-machine state must not ship in the image ──
# post-install/pacman.sh already asked first boot for the pacman keyring; drop pacstrap's.
rm -rf "$MNT/etc/pacman.d/gnupg"
rm -f "$MNT/etc/machine-id"
arch-chroot "$MNT" systemctl mask systemd-firstboot.service  # Omarchy's own first boot asks instead
rm -rf "$MNT/var/cache/pacman/pkg/"*

sync
oneup_note=""
[[ $ONEUP == 1 ]] && oneup_note=", with Argon40 ONE UP battery support"
echo "Built $IMG ($KERNEL$oneup_note). Write it to the CM5's NVMe (or another disk), checking the device with lsblk first:"
echo "  dd if=$IMG of=/dev/sdX bs=4M status=progress conv=fsync"
echo "Booting from the SD slot failed on the one CM5 tested (see README)."
