# pi-panel-image

Builds the pi-panel OS image for the Raspberry Pi 5 with
[rpi-image-gen](https://github.com/raspberrypi/rpi-image-gen): Debian trixie
minbase, the `image-rota` GPT A/B layout with a read-only erofs root, and
pi-panel (core plus the apps in `release.toml`) built in place under
`/opt/pi-panel`. Updates (RAUC bundles, tryboot) come in plan 5.

## Layout of a device

| Partition | Size | What |
|---|---|---|
| `bootconfig` | 32M | `/bootfs` (FAT, rw): `autoboot.txt`, the optional `pi-panel/` provisioning folder |
| `boot_a`, `boot_b` | 256M each | kernel, initramfs, DTBs (one slot each) |
| `system_a`, `system_b` | 4G each | the read-only root (erofs) |
| `persistent` | the rest | `/persistent`: `pi-panel/{config,state,home}`, `/home`, the journal, each slot's `/var` |

The raw image is about 9.5 GiB, so **16 GB is the smallest drive**. On the
smallest 16 GB cards (about 14.4 GiB) `persistent` grows to about 5.9 GiB on
first boot.

Slots can't be resized by an update. A release that outgrows them needs a
re-flash: back up `/persistent/pi-panel/config` (`pi-panel-ctl config
export`), flash, and restore it through the provisioning folder. The build
warns when a slot is above 70% full and fails above 85%.

### Boot media

The image boots from an SD card, NVMe or a USB drive. The bootloader reads
`autoboot.txt` from any of them, so A/B slot selection and tryboot work the
same on all three.

Linux finds the slots through the `/dev/disk/by-slot/*` links. rpi-image-gen
creates them only for SD/eMMC (`mmcblk0`) and NVMe (`nvme0n1`). For USB
(`sd*`), the `pi-panel` layer adds its own: a helper
(`/usr/libexec/pi-panel/usb-bootdev`), a rule (`99-rpi-03-pi-panel-usbboot.rules`)
and the dracut module `pi-panel-usbboot`. `scripts/test-usb-bootdev.sh` tests
the helper.

The boot disk is the USB disk whose booted partition is `boot_a` or `boot_b`
and which has a `bootconfig` partition. **Keep only one pi-panel drive
attached**: with two, the kernel log warns and the links are ambiguous.

These files only add to rpi-image-gen's own rules and don't replace them. Once
rpi-image-gen supports USB itself, delete them.

## Building

On starscream (Pi 4, trixie, arm64), as `matt` for manual builds:

```bash
scripts/build.sh                 # release image of release.toml's version
scripts/build.sh --version 2026.11.0-dev.1
```

It writes to `/srv/build/rig-out`:
- `pi-panel-<version>-rpi5.img.xz`: flash with Raspberry Pi Imager ("Use custom") or `xzcat … | dd`
- `….manifest.txt`: the release file, the kernel and every package version
- `….release`: `/etc/pi-panel-release` of the image
- `….SHA256SUMS`

**In CI:** Forgejo → pi-panel-image → Actions → `image` → Run workflow, on
any branch or main (`.forgejo/workflows/image.yml`; manual only). It runs
`scripts/build.sh` as `forgejo-runner` on starscream, with work in
`/srv/build/rig-ci`. The outputs land in `/srv/build/rig-out/ci/`, which
netboot-img-http serves as `http://192.168.4.252:8765/ci/`.

### Measured (2026.11.0, 2026-11-17, starscream)

| | |
|---|---|
| build (`rpi-image-gen build`) | 20 min, with rpi-image-gen's own tools already built (about 3 min more on a fresh work dir) |
| `xz -T2 -6` of the 9.5 GiB image | about 9 min |
| memory | at most 53 MB of swap used; 1.8 GiB RAM is enough |
| root filesystem | 1.5 GB as files, 631 MB as erofs: 15% of the 4G slot |
| boot files | 55 MB: 21% of the 256M slot (one kernel, `kernel_2712`, 6.18.60) |
| packages | 602 (`….manifest.txt`); no build tools left after the purge |
| `.img.xz` | 1.19 GB |

`release.toml` pins everything: rpi-image-gen's commit, uv, and each
component's tag. Component tags are pushed before a build; the build fetches
them from Forgejo.

## The layers

- `layer/pi-panel-build.yaml`: installs the build tools, builds the core in
  place (compositor, three venvs), installs the apps into the image registry
  with `pi-panel-pkg install --image`, then purges the build tools.
- `layer/pi-panel.yaml`: runtime packages (the core's PACKAGES.md plus every
  app's `[system]`), the `pi-panel` service user (UID/GID 900, also in
  `sysusers.d`), pi-panel-core's `deploy/install.sh`, `/etc/pi-panel-release`,
  the journal cap, first boot and USB boot (see Boot media). It also adds
  `iproute2` (the welcome screen lists addresses with `ip`; minbase lacks it)
  and `ClientIdentifier=mac` drop-ins for rpi-image-gen's `01-eth0.network`
  and `02-wlan0.network`. networkd's default DUID comes from the machine-id,
  which is new on every flash, so the panel's DHCP address would change; the
  MAC keeps it, as on Raspberry Pi OS.

## First boot and provisioning

`pi-panel-firstboot.service` grows `persistent` to fill the drive and imports
`/bootfs/pi-panel/` if it is there, then deletes it (it holds secrets). Put
the folder on the card's boot partition (the FAT one a PC shows) before the
first boot, or any time later:

```
pi-panel/
  panel.toml            # pi-panel-ctl's config
  compositor.env        # optional
  apps/<name>/…         # app config
  authorized_keys       # for the login user (pi)
  password-hash         # e.g. `openssl passwd -6`; replaces the default password
  hostname
  wifi/<SSID>.psk       # iwd profiles: [Security] Passphrase=…
```

The login user is `pi` (`device.user1` in `config/pi-panel.yaml`), with
sudo by password.

- **Default password:** on a fresh flash it is **`PiPanel1!`**
  (`device.user1pass`). It is public, so the image ships it expired: the
  first login, over SSH or on the console, must set a new one. The new
  password persists on `/persistent` across reboots and updates.
- **`password-hash`** replaces the default password, and isn't expired.
- **`authorized_keys`** on its own lets the key log in. The first such login
  still asks for the default password once, to replace it.

Raspberry Pi Imager's
OS customisation writes cloud-init/firstrun files that this minbase image
does not run, so the folder is the way to provision.

Accounts, the hostname, ssh host keys and wifi profiles survive updates
(rpi-image-gen's `slot-shared.d`, see `layer/pi-panel.d/`).
