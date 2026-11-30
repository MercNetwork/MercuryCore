#!/usr/bin/env bash
#
# mercury-setup.sh: one-time setup ON the device, after the first boot of
# the MercuryCore image. Safe to run again.
#
#   bash mercury-setup.sh midra          on the desktop
#   bash mercury-setup.sh romina         on the laptop
#   bash mercury-setup.sh romina --gui   also share the Plasma Wayland
#                                        socket with the dev container
#                                        (Zed, Flutter apps; experimental)
#
# What it does:
#   1. names the machine (the image is the same on both, so it boots as "ubuntu")
#   2. connects Firefox, Discord and Steam to the Plasma session
#   3. NVIDIA (Romina): installs the driver components if the image didn't seed them
#   4. sets up LXD and the "mercury-dev" container: Ubuntu 26.04 set up by
#      dev/bootstrap.sh (apt packages, dotfiles, mise tools: zsh, starship,
#      CLI tools, language servers, Zed, Flutter, podman/docker)
#   5. adds `ssh dev` (Konsole -> the container), copies the wallpapers and
#      the Nerd Font Konsole needs for the prompt icons
#
# Run it as mercury. It uses sudo. If sudo is refused inside Konsole
# (the Plasma session is a confined snap), switch to a text console with
# Ctrl+Alt+F3, log in as mercury and run it there.

set -euo pipefail

host="${1:-}"
gui=0
[[ ${2:-} == --gui || ${1:-} == --gui ]] && gui=1
[[ ${host} == --gui ]] && host=""

REPO_URL="https://github.com/MercNetwork/MercuryCore"
CONTAINER="mercury-dev"
SESSION="plasma-desktop-session"
NVIDIA_BRANCH="${NVIDIA_BRANCH:-595}"

say() { printf '\n==> %s\n' "$*"; }

[[ $(id -u) -ne 0 ]] || { echo "run this as your user (mercury), not root" >&2; exit 1; }
sudo -v

# --- 1. Hostname -----------------------------------------------------------
if [[ -n ${host} ]]; then
    say "hostname: ${host}"
    sudo snap set system system.hostname="${host}"
fi

# --- 2. GUI apps -> Plasma -------------------------------------------------
# The Plasma session snap provides the desktop, wayland and x11 (x11-server)
# slots; store apps don't auto-connect to an app snap's slots.
say "connecting desktop apps to the Plasma session"
connect() { # app plug slot
    local line
    line="$(snap connections "$1" 2>/dev/null | awk -v p="$1:$2" '$2 == p {print $3}')"
    [[ -n ${line} ]] || return 0 # the app has no such plug
    if [[ ${line} == "-" ]]; then
        sudo snap connect "$1:$2" "${SESSION}:$3" && echo "   $1:$2 -> ${SESSION}:$3"
    fi
}
for app in firefox discord steam; do
    snap list "${app}" >/dev/null 2>&1 || continue
    connect "${app}" desktop desktop
    connect "${app}" wayland wayland
    connect "${app}" x11 x11-server
done

# --- 3. NVIDIA -------------------------------------------------------------
if grep -qs 0x10de /sys/bus/pci/devices/*/vendor; then
    say "NVIDIA GPU found"
    for comp in "nvidia-${NVIDIA_BRANCH}-uda-ko" "nvidia-${NVIDIA_BRANCH}-uda-user"; do
        if snap components pc-kernel 2>/dev/null | grep -q "pc-kernel+${comp} .*installed"; then
            echo "   pc-kernel+${comp}: installed"
        else
            sudo snap install "pc-kernel+${comp}"
        fi
    done
    cat <<'EOF'
   Plasma runs on the Intel iGPU; the RTX GPU is for PRIME offload.
   Check it:   nvidia-smi-uc   (sudo snap install nvidia-smi-uc)
   Steam game → Properties → Launch options:
     __NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia __VK_LAYER_NV_optimus=NVIDIA_only %command%
   A reboot may be needed after the first install.
EOF
fi

# --- 4. LXD + the dev container --------------------------------------------
say "LXD"
if [[ -z $(sudo lxc storage list --format csv 2>/dev/null) ]]; then
    sudo lxd init --auto
fi

key="${HOME}/.ssh/id_ed25519"
if command -v ssh-keygen >/dev/null && [[ ! -f ${key} ]]; then
    mkdir -p "${HOME}/.ssh" && chmod 700 "${HOME}/.ssh"
    ssh-keygen -q -t ed25519 -N '' -C "mercury@${host:-mercurycore}" -f "${key}"
fi
pubkey="$(cat "${key}.pub" 2>/dev/null || true)"
# Same uid inside the container as on the host, so files in the shared
# ~/Projects have the same owner on both sides.
uid="$(id -u)"

user_data() {
    cat <<EOF
#cloud-config
users:
  - name: mercury
    uid: "${uid}"
    shell: /usr/bin/zsh
    groups: [sudo]
    sudo: "ALL=(ALL) NOPASSWD:ALL"
    lock_passwd: true
    ssh_authorized_keys:
      - "${pubkey}"
package_update: true
packages: [git, curl, zsh, openssh-server]
write_files:
  - path: /etc/ssh/sshd_config.d/10-mercury.conf
    content: |
      PasswordAuthentication no
runcmd:
  - [su, -l, mercury, -s, /bin/bash, -c, "test -d ~/Projects/MercuryCore/.git || git clone ${REPO_URL} ~/Projects/MercuryCore"]
  - [su, -l, mercury, -s, /bin/bash, -c, "~/Projects/MercuryCore/dev/bootstrap.sh"]
  - [systemctl, enable, --now, ssh]
EOF
}

if ! sudo lxc info "${CONTAINER}" >/dev/null 2>&1; then
    say "creating ${CONTAINER} (Ubuntu 26.04 + dev/bootstrap.sh)"
    mkdir -p "${HOME}/Projects"
    sudo lxc init ubuntu:26.04 "${CONTAINER}" \
        -c security.nesting=true \
        -c cloud-init.user-data="$(user_data)"
    # /dev/dri for Mesa (Intel Arc on Midra, Iris Xe on Romina)
    sudo lxc config device add "${CONTAINER}" gpu gpu
    # ~/Projects is shared: edit in the container, see it in Dolphin
    sudo lxc config device add "${CONTAINER}" projects disk \
        source="${HOME}/Projects" path=/home/mercury/Projects shift=true
    # A fixed address so `ssh dev` keeps working
    bridge="$(sudo lxc network get lxdbr0 ipv4.address)" # e.g. 10.20.30.1/24
    ip="${bridge%.*}.10"
    sudo lxc config device override "${CONTAINER}" eth0 ipv4.address="${ip}"
    sudo lxc start "${CONTAINER}"
fi

say "waiting for ${CONTAINER} to finish its first boot (bootstrap.sh downloads a lot; 10-20 min)"
sudo lxc exec "${CONTAINER}" -- cloud-init status --wait || {
    echo "cloud-init reported a problem; see: sudo lxc exec ${CONTAINER} -- cat /var/log/cloud-init-output.log" >&2
}

if [[ ${gui} == 1 ]] && ! sudo lxc config device get "${CONTAINER}" wayland type >/dev/null 2>&1; then
    say "sharing the Wayland socket with ${CONTAINER} (experimental)"
    sudo lxc config device add "${CONTAINER}" wayland proxy bind=container \
        connect="unix:${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/wayland-0" \
        listen=unix:/mnt/wayland-0 uid="$(id -u)" gid="$(id -u)" mode=0700 \
        security.uid="$(id -u)" security.gid="$(id -g)"
    # bash reads /etc/profile.d, zsh reads /etc/zsh/zshenv
    sudo lxc exec "${CONTAINER}" -- sh -c '
        env="export WAYLAND_DISPLAY=/mnt/wayland-0 XDG_SESSION_TYPE=wayland"
        echo "$env" > /etc/profile.d/90-wayland.sh
        grep -qs WAYLAND_DISPLAY /etc/zsh/zshenv || echo "$env" >> /etc/zsh/zshenv'
fi

# --- 5. ssh dev + wallpapers -----------------------------------------------
ip="$(sudo lxc config device get "${CONTAINER}" eth0 ipv4.address 2>/dev/null || true)"
if [[ -n ${pubkey} && -n ${ip} ]] && ! grep -qs '^Host dev$' "${HOME}/.ssh/config"; then
    cat >> "${HOME}/.ssh/config" <<EOF

Host dev
  HostName ${ip}
  User mercury
  IdentityFile ${key}
  StrictHostKeyChecking accept-new
EOF
    chmod 600 "${HOME}/.ssh/config"
fi

if [[ -d ${HOME}/Projects/.fonts ]]; then
    mkdir -p "${HOME}/.local/share/fonts"
    cp -u "${HOME}/Projects/.fonts/"*.ttf "${HOME}/.local/share/fonts/" 2>/dev/null || true
    echo "   JetBrainsMono Nerd Font copied; pick it in Konsole → Settings → Edit Current Profile → Appearance"
fi

if [[ -d ${HOME}/Projects/MercuryCore/Wallpapers ]]; then
    mkdir -p "${HOME}/Pictures/Wallpapers"
    cp -u "${HOME}/Projects/MercuryCore/Wallpapers/"* "${HOME}/Pictures/Wallpapers/" 2>/dev/null || true
fi

say "done"
cat <<EOF
   Dev shell:   ssh dev          (from Konsole)  or  sudo lxc shell ${CONTAINER}
   Update:      ssh dev update      (git pull + bootstrap + apt upgrade + mise upgrade)
   Tailscale:   sudo tailscale up
   Wallpapers:  ~/Pictures/Wallpapers (right-click the desktop → Configure Desktop and Wallpaper)
EOF
