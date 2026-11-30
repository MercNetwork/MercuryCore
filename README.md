# MercuryCore

mercury's desktop without Nix: **one Ubuntu Core 26 image with KDE Plasma**
for both **Midra** (Ryzen + Intel Arc desktop) and **Romina** (i7-11500H +
RTX 3050 Ti laptop). It replaces those two hosts from
[MisguidedFramework](https://github.com/MercNetwork/MisguidedFramework).

The image is assembled with Canonical's
[Ubuntu Core Desktop](https://github.com/canonical/ubuntu-core-desktop) KDE
tooling (pinned in `image/build-image.sh`). The dev environment runs in an
LXD container on top of it, set up with apt, dotfiles and
[mise](https://mise.jdx.dev).

> **Status: testing only.** Ubuntu Core Desktop is a developer preview. The
> model is `grade: dangerous` and the session, base, gadget and snapd snaps
> are locally built, so those don't get store refreshes. You update them by
> rebuilding and reflashing. Try it in QEMU first, and keep MisguidedFramework
> around so you can go back.

## One image, two machines

Nothing in the image is per-machine. Each GPU is handled like this:

| | Midra | Romina |
|---|---|---|
| Display / Plasma | Intel Arc (`xe` driver in pc-kernel 26, Mesa from `mesa-2604`) | Intel Iris Xe (same Mesa stack) |
| Discrete GPU | none | RTX 3050 Ti: `pc-kernel+nvidia-595-uda-ko` and `-user` are **seeded in the image**. On Midra they're installed but never load (no NVIDIA device). |
| Games | Steam snap with `gaming-graphics-core24` (Mesa) | Same. Use PRIME offload per game (see below). |

The NVIDIA part is the least tested. Canonical documents these components for
CUDA and containers, not for a Plasma desktop. pc-kernel 26's 595 components
have had [a kernel/userspace version mismatch](https://github.com/canonical/ubuntu-core-docs/issues/417).
It's also unknown whether Steam's graphics snap picks up the NVIDIA libraries.
If NVIDIA causes trouble, build with `NVIDIA=0`: Romina then runs entirely on
the Iris Xe, which is fine for the desktop.

Romina PRIME offload, in a Steam game's launch options:

```
__NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia __VK_LAYER_NV_optimus=NVIDIA_only %command%
```

## From MisguidedFramework to MercuryCore

| MisguidedFramework (Nix) | MercuryCore |
|---|---|
| `den.hosts` Midra + Romina | one model: `image/mercury-core-26-amd64.json` |
| `misguided.desktop` + `misguided.cosmic` | KDE Plasma session snaps (COSMIC has no Core session) |
| `misguided.disk`, `misguided.impermanence` | built in: the root filesystem is read-only, and snapd lays out the disk on first boot |
| LUKS (TPM on Midra, passphrase on Romina) | Core full-disk encryption, sealed to the TPM on both (`storage-safety: prefer-encrypted`; needs Secure Boot on) |
| `misguided.tailscale` | `tailscale` snap |
| `misguided.gaming` (Steam, GameMode, ProtonPlus) | `steam` snap (bundles MangoHud; Proton comes through Steam itself) |
| Firefox, Discord | `firefox`, `discord` snaps |
| `misguided.podman`, `devtools.containers` | podman + distrobox + lazydocker in the dev container |
| `misguided.shell`, `.cli`, `.git` (Home Manager) | `dev/dotfiles` + `dev/packages.txt` (apt) + mise |
| `misguided.langs.*` (mercury's + Romina's set) | language servers in `dev/dotfiles/.config/mise/config.toml`, clangd and shellcheck from apt |
| `misguided.zed`, `misguided.flutter` | Zed from zed.dev's installer, Flutter from mise, in the container |
| `mcli switch` / `update` | `update` in the container; `snap refresh` on the host; rebuild for the image |
| `Wallpapers/` | `Wallpapers/` → `~/Pictures/Wallpapers` |

Left behind on purpose: everything Nix (nixd, alejandra, statix, deadnix,
devbox, direnv's nix-direnv), Sidra (use music.apple.com in Firefox),
Fragments (use Metyr's Transmission web UI at `http://metyr:9091`), passage
and rustscan.

## Build the image

You need an **Ubuntu amd64 machine** (24.04 or 26.04, a VM is fine) with
about 30 GB free. You can also build on GitHub Actions instead (next section).

```bash
sudo snap install snapcraft --classic
sudo snap install ubuntu-image --classic
sudo snap install gh   # or: sudo apt install gh
sudo apt install git jq squashfs-tools dosfstools mtools fakeroot crudini zstd gdisk dpkg-dev openssl python3 qemu-system-x86 qemu-utils ovmf
gh auth login          # upstream downloads the Core Desktop snaps from GitHub releases
```

One-time: a Snap Store account and a signing key. Give the key an empty
passphrase if you want CI to use it.

```bash
snapcraft login
snapcraft create-key mercury
snapcraft register-key mercury
```

Build:

```bash
git clone https://github.com/MercNetwork/MercuryCore && cd MercuryCore
./image/build-image.sh                 # full image for QEMU → out/mercury-core.img
MINIMAL=1 ./image/build-image.sh       # smaller image for writing to a disk
NVIDIA=0 ./image/build-image.sh        # without the NVIDIA components
```

The script asks for mercury's password and bakes it into the image. The
account gets passwordless sudo, and the key in `image/authorized_keys`
(mercury@Romina) is authorized for SSH.

If ubuntu-image complains that the seed doesn't fit (the gadget's
`ubuntu-seed` partition is 7000M), drop a snap from the end of the model, for
example `discord`. You can install it after first boot instead.

### On GitHub Actions

`.github/workflows/build-image.yml` runs the same build and attaches
`mercury-core.img.zst` to the run. Setup steps are at the top of the file:
export your signing key into a secret, add the password as a secret and your
account id as a variable. Then go to **Actions → build-image → Run workflow**.

## Try it in QEMU

```bash
./scripts/run-qemu.sh          # boots a copy (out/vm.img); --fresh starts over
```

The first boot seeds the snaps and may reboot once. Then SDDM appears: log in
as `mercury`.

## Install on Midra or Romina

This **erases the internal disk** (NixOS included). Copy anything you need off
it first.

1. Enable Secure Boot and the TPM in the firmware (Intel PTT on Romina). Both
   are needed for encryption.
2. Boot any live USB (an Ubuntu or NixOS ISO), with the image on a second USB
   stick or downloaded there.
3. Find the internal disk with `lsblk` (`/dev/nvme0n1` on both, per
   MisguidedFramework), then write the image:
   ```bash
   zstd -dc mercury-core.img.zst | sudo dd of=/dev/nvme0n1 bs=32M status=progress conv=fsync
   # or an uncompressed MINIMAL=1 build:
   sudo dd if=out/mercury-core.img of=/dev/nvme0n1 bs=32M status=progress conv=fsync
   ```
4. Remove the USB sticks and reboot. The first boot creates the remaining
   partitions, encrypts them, seeds the snaps and reboots.

## First login: `mercury-setup.sh`

The image is the same on both machines, so the per-machine bits are done
once, after install. Open this page in Firefox and save
[`scripts/mercury-setup.sh`](scripts/mercury-setup.sh) (Raw → Save). Then, in
Konsole:

```bash
bash ~/Downloads/mercury-setup.sh midra      # or: romina
bash ~/Downloads/mercury-setup.sh romina --gui   # also lets Zed/Flutter windows from the container show up
```

If `sudo` is refused in Konsole (the Plasma session is a confined snap),
press Ctrl+Alt+F3, log in as mercury, run the same command there, then go back
with Ctrl+Alt+F1 or F2.

The script:

- sets the hostname
- connects Firefox, Discord and Steam to the Plasma session
- checks the NVIDIA components (and installs them on an `NVIDIA=0` build)
- sets up LXD and builds the **`mercury-dev`** container (Ubuntu 26.04), which
  clones this repo into `~/Projects/MercuryCore` and runs
  [`dev/bootstrap.sh`](dev/bootstrap.sh)
- adds `ssh dev` and copies the wallpapers and the Nerd Font Konsole needs

Then run `sudo tailscale up` to rejoin the tailnet.

## Day to day

| What | How |
|---|---|
| Dev shell (zsh, starship, all the tools) | `ssh dev` in Konsole |
| Projects | `~/Projects`, shared between the host (Dolphin) and the container |
| Update the dev environment | `update` in the container (git pull, bootstrap, apt upgrade, mise upgrade) |
| Add a tool | `dev/packages.txt` (apt) or `dev/dotfiles/.config/mise/config.toml`, commit, then `update` |
| Update host apps | automatic (`snap refresh` to do it now) |
| Update Plasma, base, gadget, snapd | rebuild the image and reflash (dangerous-grade limitation) |
| Containers | `podman` (also `docker`), `distrobox`, `lazydocker` in the container |

## Layout

```
image/
  mercury-core-26-amd64.json   the model: every snap on the device
  build-image.sh               wraps upstream build.sh --desktop kde
  authorized_keys              SSH keys baked into the image
scripts/
  mercury-setup.sh             run once on each machine after install
  run-qemu.sh                  test the image in a VM
dev/                           the mercury-dev container
  bootstrap.sh                 apt + dotfiles + oh-my-zsh + mise + Zed + fonts
  packages.txt                 apt packages
  dotfiles/                    linked into ~ (zsh, starship, git, bat, tmux, fastfetch, mise, Zed)
  bin/                         mercury-update, mercury-editor
Wallpapers/
.github/workflows/build-image.yml
```
