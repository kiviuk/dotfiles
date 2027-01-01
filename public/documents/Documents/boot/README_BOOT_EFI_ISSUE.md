# Arch Thunderbolt Boot Helper

## Why this helper exists

This laptop has Arch Linux on an external WD_BLACK SN850X 2000GB NVMe SSD in an ACASIS TUB405PRO Thunderbolt 4 enclosure.

The firmware does not enumerate the Thunderbolt NVMe at cold boot. Without a USB stick attached, the firmware does not see the external disk and falls back to Windows. A USB stick only acted as a POST delay during diagnosis.

Thunderbolt security is set to `user`. The `TBU405` enclosure must be authorized before Linux can access the external NVMe root disk.

The external ESP is on the Thunderbolt disk. The firmware cannot read it at cold boot without USB, so the boot helper must live on the internal Windows ESP, UUID `AA3D-DEAD`.

## What the helper does

The internal ESP contains:

- `\EFI\Arch\bootx64.efi` - systemd-boot
- `\Arch\vmlinuz-linux` - copied kernel
- `\Arch\intel-ucode.img` - filtered Intel microcode for the running CPU
- `\Arch\initramfs-linux-helper.img` - custom initramfs
- `\loader\loader.conf` and `\loader\entries\arch-helper.conf`

The custom initramfs includes the `thunderbolt` and `nvme` modules and the `tb-auth` hook. The hook waits for the Thunderbolt device and writes `1` to its `authorized` attribute before the root filesystem is mounted. Root is mounted by UUID `b5d0c8b2-c769-4ab6-ad81-1cdb86d308bf`.

The boot entry loads the filtered CPU microcode first, then the helper initramfs. The microcode image is about 338 KB and is built for this CPU from `/boot/intel-ucode.img` with `iucode_tool`.

The UEFI boot entry `Arch Linux` points to `\EFI\Arch\bootx64.efi` and is first in the boot order. Windows Boot Manager remains available through `F12`.

Only new files were added to the internal ESP. Windows boot files were not changed. The original internal ESP backup is at `/root/internal-esp-backup-20261224-001513.tar`.

The firmware-generated `EFI Hard Drive` and USB entries can change numbers. The boot order uses the persistent `Arch Linux` entry on the internal ESP and `Windows Boot Manager`.

The USB stick is not needed for normal boot.

## Graphics and desktop

The laptop exposes one NVIDIA GeForce RTX 3060 GPU. The open NVIDIA driver is installed:

- `nvidia-open`, `nvidia-utils`, `nvidia-prime`, `mesa-utils`
- `nouveau` is blacklisted by `/usr/lib/modprobe.d/nvidia-utils.conf`
- Kernel options: `nvidia_drm.modeset=1 nvidia_drm.fbdev=1`
- The helper script puts these options in the internal loader entry

Desktop stack:

- Hyprland on Wayland
- SDDM display manager
- Waybar, Wofi, Mako, Hyprlock, Hypridle, Hyprpaper
- Kitty, Firefox, Thunar
- PipeWire, PipeWire Pulse, WirePlumber
- NetworkManager, Blueman, Pavucontrol
- BlueZ and `power-profiles-daemon`
- `brightnessctl`, `grim`, `slurp`, `wl-clipboard`, `playerctl`

Enabled services: `NetworkManager`, `bluetooth`, `power-profiles-daemon`, `sddm`.

Hyprland 0.57 uses a Lua config:

- `/home/mobe/.config/hypr/hyprland.lua` - active config
- `/home/mobe/.config/hypr/hyprland.conf` - unused note file
- `/home/mobe/.config/waybar/config.jsonc` and `style.css`
- `/home/mobe/.config/hypr/hyprlock.conf` and `hypridle.conf`

The active display configuration is auto-detected. At setup time it showed:

- `HDMI-A-1`: 1920x1080 @ 60 Hz
- `eDP-1`: 1920x1080 @ 165 Hz

Log in through SDDM as `mobe` and select the `Hyprland` session.

The keyboard layout in the Hyprland config is `us`. Change `kb_layout` in `hyprland.lua` if needed.

## Updating after a kernel update

The helper kernel, microcode, and initramfs on the internal ESP are copies. They do not update automatically when the kernel or `intel-ucode` package updates.

Run the combined script after a kernel update, before you reboot:

```bash
sudo bash /root/update-arch-boot.sh
```

The combined script runs `mkinitcpio -P` and then `/root/update-arch-boot-helper.sh`. The helper script also saves a rollback backup when no complete backup for the old helper kernel exists.

The script does this:

1. Finds the installed kernel that matches `/boot/vmlinuz-linux`.
2. Rebuilds `/boot/initramfs-linux-helper-xz.img` for that kernel.
3. Checks that the `tb-auth` hook and `thunderbolt` module are in the image.
4. If `/boot/intel-ucode.img` exists, extracts the microcode for the running CPU with `iucode_tool` and creates `/boot/intel-ucode-helper.img`.
5. Mounts the internal ESP by UUID `AA3D-DEAD`.
6. Copies the kernel, microcode, helper initramfs, and systemd-boot to the internal ESP.
7. Rewrites the loader config, including the NVIDIA kernel options.
8. Verifies the copies with `cmp`.
9. Unmounts the internal ESP.

The script is not executable. Use `sudo bash` as shown.

A real kernel upgrade has not been tested yet.

## Rollback

The internal ESP is only 96 MB with about 13 MB free. Two full helper sets do not fit. The rollback therefore stores the previous helper and its kernel modules on the external root filesystem.

A pacman pre-transaction hook `/etc/pacman.d/hooks/10-arch-boot-backup.hook` saves the current ESP helper and `/usr/lib/modules/<version>` before `linux`, `nvidia-open`, or `intel-ucode` upgrades:

- `/root/arch-boot-backup.sh` creates timestamped backups under `/root/arch-boot-backups/`.
- Each backup contains `esp-helper.tar.zst`, `modules-<version>.tar.zst`, `esp.sha256`, and `manifest.txt`.
- The first backup is `/root/arch-boot-backups/20261224-063552-7.3.10-arch1-1`.

List, verify, and restore backups:

```bash
sudo bash /root/arch-boot-rollback.sh --list
sudo bash /root/arch-boot-rollback.sh --verify-only --latest
sudo bash /root/arch-boot-rollback.sh --latest
```

The restore script saves the current ESP helper again first, restores the saved helper files to the internal ESP, verifies them with SHA-256, and restores the matching module tree to `/usr/lib/modules/`. Reboot after restore.

The restore script does not downgrade pacman packages. It restores the boot helper and its kernel modules.

A rollback script needs a running system to execute. With 13 MB free, a second full helper boot entry does not fit on the internal ESP.

## FAQ

/etc/pacman.d/hooks/10-arch-boot-backup.hook is a pacman hook. It runs the backup script automatically before a kernel-related upgrade changes files.

Why the hook is needed

Pacman removes the old kernel module tree during a kernel upgrade. The combined update script runs after the upgrade. At that point, the old module tree is gone. A rollback copy must exist before pacman starts the upgrade. The hook makes that backup automatic, so you do not need to run a separate command before pacman -Syu.

What it triggers

The hook contains:

```ini
[Trigger]
Operation = Upgrade
Type = Package
Target = linux
Target = nvidia-open
Target = intel-ucode
```

This means:

- Operation = Upgrade — it runs only when an installed package is upgraded.
- Type = Package — the targets are package names.
- Target = linux, nvidia-open, or intel-ucode — any normal upgrade that includes one of these packages matches.
- It does not trigger for unrelated package updates.

When it runs

```ini
[Action]
When = PreTransaction
```

PreTransaction means pacman runs the action before it starts installing or removing packages. At that moment, the old ESP helper files and the old /usr/lib/modules/<oldversion> tree still exist.

What it does

```ini
Exec = /usr/bin/bash /root/arch-boot-backup.sh
```

The script:

1. Finds the internal ESP by UUID AA3D-DEAD.
2. Mounts it read-only.
3. Reads the kernel version from the ESP helper.
4. Saves the helper files from Arch, EFI/Arch, and loader.
5. Saves esp.sha256.
6. Saves /usr/lib/modules/<version>.
7. Writes manifest.txt.
8. Unmounts the ESP.

The result is a timestamped directory under /root/arch-boot-backups/.

```ini
AbortOnFail
```

This stops the pacman transaction if the backup fails. The upgrade does not continue without a rollback copy.

The hook only saves the previous state. It does not build or install the new helper.

Bottom line: the hook captures the old ESP helper and its kernel modules automatically before pacman can remove or replace them.

## Related files

- `/etc/mkinitcpio-helper-xz.conf`
- `/etc/initcpio/install/tb-auth`
- `/etc/initcpio/hooks/tb-auth`
- `/root/update-arch-boot-helper.sh`
- `/root/update-arch-boot.sh`
- `/root/arch-boot-backup.sh`
- `/root/arch-boot-rollback.sh`
- `/root/arch-boot-backups/`
- `/etc/pacman.d/hooks/10-arch-boot-backup.hook`
- `/home/mobe/.config/hypr/hyprland.lua`
- `/home/mobe/.config/waybar/config.jsonc`

The helper script needs `cpio` and `iucode_tool` when `intel-ucode` is installed.
