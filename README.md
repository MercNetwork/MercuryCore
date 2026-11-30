# MercuryCore

mercury's desktop without Nix: **one Ubuntu Core 26 image with a lean KDE
Plasma**, for the machines MisguidedFramework called Midra (Ryzen + Intel
Arc) and Romina (i7-11500H + RTX 3050 Ti). The image is the same on every
machine.

It's built on GitHub Actions with Canonical's
[Ubuntu Core Desktop](https://github.com/canonical/ubuntu-core-desktop) KDE
tooling (branch `desktop/26`). The dev environment runs in an LXD container
on top, set up with apt, dotfiles and [mise](https://mise.jdx.dev).

> **Status: testing only.** Ubuntu Core Desktop is a developer preview. The
> model is `grade: dangerous` and the session, Plasma, base, gadget and snapd
> snaps are locally built, so those don't get store refreshes. You update
> them by reflashing a newer image.

## What's on it

| | |
|---|---|
| Desktop | KDE Plasma 6 (Wayland), SDDM |
| KDE apps | Dolphin, Konsole, **Kate**, **Ark**, System Settings, System Monitor, Info Center, Plasma Vault, the usual applets (network, audio, Bluetooth, power) |
| Removed from Canonical's Plasma set | Plasma Welcome, DrKonqi (crash reporter) |
| Never there | KMail, PIM, games, Discover |
| Snaps (full image only) | Firefox, Discord, Steam (+ gaming Mesa), Tailscale, LXD |
| GPU | Mesa for Intel (Arc and Iris Xe); NVIDIA 595 driver components for the RTX |

The KDE changes are in [`image/plasma-packages.txt`](image/plasma-packages.txt):
`+package` adds one, `-package` removes one. CI rebuilds Canonical's Plasma
content snap with them.

### Test image vs full image

An image has to be signed with a key registered to a Snap Store account.

- **Without your key** (the default right now), CI signs with Canonical's
  pre-signed KDE dev model. You get the same desktop and KDE apps, but
  **no Firefox, Steam, Discord, Tailscale or LXD and no NVIDIA driver**,
  because those are listed in MercuryCore's own model. You can still install
  them afterwards with `sudo snap install …`.
- **With your key** in the repo secrets, CI builds MercuryCore's model
  (`image/mercury-core-26-amd64.json`) with all of it preinstalled. Setup
  steps are under [Add your signing key](#add-your-signing-key).

## Install

1. **Get the image.** Go to Actions → the latest green **build-image** run →
   Artifacts → **mercury-core-image**, download it and unzip it. You get
   `mercury-core.img.zst` and `SHA256SUMS`.
2. **Optional: try it in a VM first** on any Linux machine with QEMU:
   ```bash
   zstd -d mercury-core.img.zst -o out/mercury-core.img
   ./scripts/run-qemu.sh
   ```
3. **Prepare the machine.** In the firmware, turn on **Secure Boot** and the
   **TPM** (Intel PTT / AMD fTPM). Core encrypts the disk with the TPM only
   when both are on; otherwise it installs unencrypted.
4. **Write the image to the internal disk.** This **erases the disk**
   (NixOS included). Boot any live USB (Ubuntu or NixOS ISO), put the image
   on a second USB stick or download it in the live session, then:
   ```bash
   lsblk                                   # find the internal disk, e.g. nvme0n1
   sha256sum -c SHA256SUMS
   zstd -dc mercury-core.img.zst | sudo dd of=/dev/nvme0n1 bs=32M status=progress conv=fsync
   ```
5. **Reboot** without the USB sticks. The first boot partitions the rest of
   the disk, encrypts it, installs the snaps and reboots once (allow ~10
   minutes). Then KDE's setup wizard creates your account. If the image was
   built with a `MERCURY_PASSWORD` secret, it skips the wizard and you log in
   as `mercury`.
6. **Run the setup script once.** Open Konsole. On a test image, get
   Firefox first with `sudo snap install firefox`. In Firefox, open this repo
   and save [`scripts/mercury-setup.sh`](scripts/mercury-setup.sh)
   (Raw → Save), then:
   ```bash
   bash ~/Downloads/mercury-setup.sh
   ```
   On a test image it also installs Discord, Steam, Tailscale and LXD.
   If `sudo` is refused in Konsole (the Plasma session is a confined snap),
   press Ctrl+Alt+F3, log in, run it there, and come back with Ctrl+Alt+F1.
7. `sudo tailscale up` to rejoin the tailnet.

`mercury-setup.sh`:
- connects Firefox, Discord and Steam to the Plasma session
- checks the NVIDIA components
- creates the **`mercury-dev`** container (Ubuntu 26.04), which clones this
  repo into `~/Projects/MercuryCore` and runs [`dev/bootstrap.sh`](dev/bootstrap.sh)
- adds `ssh dev`, points Kate's language servers at the container, and
  copies the wallpapers and the Nerd Font Konsole needs for the prompt

## GPUs

- **Intel Arc / Iris Xe:** Mesa from `mesa-2604`, on the `xe`/`i915` drivers
  in pc-kernel 26. Plasma runs here.
- **RTX 3050 Ti (Romina):** the full image seeds `pc-kernel+nvidia-595-uda-ko`
  and `-user`; on a machine without NVIDIA they're installed but never load.
  On a laptop whose built-in screen is wired to the Intel GPU (most
  i7-11500H + 3050 Ti designs), the RTX renders through PRIME offload. The
  only ways around offload are a BIOS MUX ("discrete only") mode or an
  external monitor wired to the RTX. Send the exact laptop model and I'll check.
  Offload for a Steam game (Properties → Launch options):
  ```
  __NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia __VK_LAYER_NV_optimus=NVIDIA_only %command%
  ```
  This is the least-tested part: Canonical documents these components for
  CUDA, not desktops, and the 595 components have had
  [a version mismatch](https://github.com/canonical/ubuntu-core-docs/issues/417).
  `NVIDIA=0` builds leave them out.

## Day to day

| What | How |
|---|---|
| Edit code | **Kate** on the desktop, projects in `~/Projects` |
| Language servers in Kate | run in the container over `ssh dev` (bash, C/C++, Python, Rust, Lua, Markdown, TOML, YAML, JS/TS, HTML/CSS/JSON, Dockerfile, SQL) |
| Dev shell (zsh, starship, all the CLI tools) | `ssh dev` in Konsole or Kate's terminal panel |
| Update the dev environment | `update` in the container (git pull, bootstrap, apt upgrade, mise upgrade) |
| Add a CLI tool or language server | `dev/packages.txt` (apt) or `dev/dotfiles/.config/mise/config.toml`, commit, then `update` |
| Add or remove a KDE app | `image/plasma-packages.txt`, push, reflash |
| Host apps (Firefox, Steam…) | refresh by themselves; `snap refresh` to do it now |
| Containers | `podman` (also `docker`), `distrobox`, `lazydocker` in the container |

## Add your signing key

You only need this for the full image. On any machine with snapcraft:

```bash
snapcraft login
snapcraft create-key mercury        # leave the passphrase EMPTY so CI can use it
snapcraft register-key mercury
snapcraft whoami                     # note the "id:" value
gpg --homedir ~/.snap/gnupg --armor --export-secret-keys mercury > mercury-key.asc
```

In the repo: Settings → Secrets and variables → Actions:
- secret `SNAP_SIGNING_KEY` = contents of `mercury-key.asc` (then delete the file)
- variable `BRAND_ID` = the id from `snapcraft whoami`
- optional secret `MERCURY_PASSWORD` = bake a `mercury` account into the image instead of using the wizard

The next push or manual run (Actions → build-image → Run workflow) builds
the full image.

## Build locally (optional)

On an Ubuntu amd64 machine with ~40 GB free:

```bash
sudo snap install lxd snapcraft --classic && sudo snap install ubuntu-image --classic
sudo lxd init --auto && sudo usermod -aG lxd "$USER"   # log out/in
sudo apt install git gh jq squashfs-tools dosfstools mtools fakeroot crudini zstd gdisk dpkg-dev qemu-system-x86 ovmf
gh auth login
MODEL=upstream MERCURY_USER= ./image/build-image.sh    # test image
./image/build-image.sh                                  # full image (needs your key)
```

## From MisguidedFramework

| MisguidedFramework (Nix) | MercuryCore |
|---|---|
| hosts Midra + Romina | one image |
| `misguided.desktop` + `misguided.cosmic` | lean KDE Plasma (COSMIC has no Core session) |
| `misguided.disk`, `misguided.impermanence` | built in: read-only system, snapd lays out the disk |
| LUKS | Core full-disk encryption sealed to the TPM |
| `misguided.tailscale`, `misguided.gaming`, Firefox, Discord | snaps |
| `misguided.zed` | Kate (part of the Plasma snap) |
| `misguided.shell`, `.cli`, `.git`, `.langs.*`, `.podman` | the `mercury-dev` container: `dev/packages.txt`, `dev/dotfiles`, mise |
| `mcli switch` / `update` | `update` in the container; reflash for the image |

Left behind: Nix and its tools, Flutter, Zed, devbox, Sidra (use
music.apple.com), Fragments (use Metyr's Transmission web UI), passage,
rustscan.

## Layout

```
image/
  mercury-core-26-amd64.json   MercuryCore's model: every snap on the device
  plasma-packages.txt          KDE apps added to / removed from the Plasma snap
  build-plasma.sh, patch-plasma.py   rebuild Canonical's Plasma snap with those changes
  build-image.sh               wraps upstream build.sh --desktop kde
  authorized_keys              SSH keys baked into the image
host/kate/                     Kate settings copied to the host (LSP over ssh dev)
scripts/
  mercury-setup.sh             run once after install
  run-qemu.sh                  test the image in a VM
dev/                           the mercury-dev container
  bootstrap.sh, packages.txt, dotfiles/, bin/
Wallpapers/
.github/workflows/build-image.yml   build + QEMU boot gate + artifact
```
