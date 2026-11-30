#!/usr/bin/env bash
#
# mercury-setup.sh: one-time setup ON the device, after the first login.
# Safe to run again.
#
#   bash mercury-setup.sh
#
# What it does:
#   0. installs Firefox, Discord, Steam, Tailscale and LXD if missing
#      (a test image doesn't have them)
#   1. connects Firefox, Discord and Steam to the Plasma session
#   2. NVIDIA: makes sure the driver components are installed
#   3. sets up LXD and the "mercury-dev" container: Ubuntu 26.04 set up by
#      dev/bootstrap.sh (apt packages, dotfiles, mise: zsh, starship, CLI
#      tools, language servers, podman/docker)
#   4. adds `ssh dev` (Konsole -> the container), points Kate's language
#      servers at the container, copies the wallpapers and the Nerd Font
#
# Run it as your user. It uses sudo. If sudo is refused inside Konsole
# (the Plasma session is a confined snap), switch to a text console with
# Ctrl+Alt+F3, log in and run it there.

set -euo pipefail

REPO_URL="https://github.com/MercNetwork/MercuryCore"
CONTAINER="mercury-dev"
SESSION="plasma-desktop-session"
NVIDIA_BRANCH="${NVIDIA_BRANCH:-595}"

say() { printf '\n==> %s\n' "$*"; }

[[ $(id -u) -ne 0 ]] || { echo "run this as your user, not root" >&2; exit 1; }
sudo -v

# --- 0. Snaps from MercuryCore's model ------------------------------------
# A full image has these preinstalled; a test image (Canonical's dev model)
# doesn't, so install whatever is missing.
say "apps"
for spec in firefox discord steam tailscale:1/stable lxd:6/stable; do
    name="${spec%%:*}"
    snap list "${name}" >/dev/null 2>&1 && continue
    if [[ ${spec} == *:* ]]; then
        sudo snap install "${name}" --channel="${spec#*:}"
    else
        sudo snap install "${name}"
    fi
done

# --- 1. GUI apps -> Plasma -------------------------------------------------
# The Plasma session snap provides the desktop, wayland and x11 (x11-server)
# slots; store apps don't auto-connect to an app snap's slots.
say "connecting desktop apps to the Plasma session"
connect() { # app plug slot
    local slot
    slot="$(snap connections "$1" 2>/dev/null | awk -v p="$1:$2" '$2 == p {print $3}')"
    [[ -n ${slot} ]] || return 0 # the app has no such plug
    if [[ ${slot} == "-" ]]; then
        sudo snap connect "$1:$2" "${SESSION}:$3" && echo "   $1:$2 -> ${SESSION}:$3"
    fi
}
for app in firefox discord steam; do
    snap list "${app}" >/dev/null 2>&1 || continue
    connect "${app}" desktop desktop
    connect "${app}" wayland wayland
    connect "${app}" x11 x11-server
done

# --- 2. NVIDIA -------------------------------------------------------------
if grep -qs 0x10de /sys/bus/pci/devices/*/vendor; then
    say "NVIDIA GPU found"
    for comp in "nvidia-${NVIDIA_BRANCH}-uda-ko" "nvidia-${NVIDIA_BRANCH}-uda-user"; do
        if snap components pc-kernel 2>/dev/null | grep -q "pc-kernel+${comp} .*installed"; then
            echo "   pc-kernel+${comp}: installed"
        else
            sudo snap install "pc-kernel+${comp}"
        fi
    done
    echo "   Reboot once after the first install. Check with: sudo snap install nvidia-smi-uc && nvidia-smi-uc"
fi

# --- 3. LXD + the dev container --------------------------------------------
say "LXD"
if [[ -z $(sudo lxc storage list --format csv 2>/dev/null) ]]; then
    sudo lxd init --auto
fi

key="${HOME}/.ssh/id_ed25519"
if command -v ssh-keygen >/dev/null && [[ ! -f ${key} ]]; then
    mkdir -p "${HOME}/.ssh" && chmod 700 "${HOME}/.ssh"
    ssh-keygen -q -t ed25519 -N '' -C "$(id -un)@mercurycore" -f "${key}"
fi
pubkey="$(cat "${key}.pub" 2>/dev/null || true)"
# Same user and uid inside the container as on the host, so ~/Projects
# has the same owner and the same path on both sides (Kate's language
# servers rely on the paths matching).
me="$(id -un)"
uid="$(id -u)"

user_data() {
    cat <<EOF
#cloud-config
users:
  - name: ${me}
    uid: "${uid}"
    homedir: ${HOME}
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
  - [su, -l, ${me}, -s, /bin/bash, -c, "test -d ~/Projects/MercuryCore/.git || git clone ${REPO_URL} ~/Projects/MercuryCore"]
  - [su, -l, ${me}, -s, /bin/bash, -c, "~/Projects/MercuryCore/dev/bootstrap.sh"]
  - [systemctl, enable, --now, ssh]
EOF
}

if ! sudo lxc info "${CONTAINER}" >/dev/null 2>&1; then
    say "creating ${CONTAINER} (Ubuntu 26.04 + dev/bootstrap.sh)"
    mkdir -p "${HOME}/Projects"
    sudo lxc init ubuntu:26.04 "${CONTAINER}" \
        -c security.nesting=true \
        -c cloud-init.user-data="$(user_data)"
    # ~/Projects is shared: edit in Kate on the host, build in the container
    sudo lxc config device add "${CONTAINER}" projects disk \
        source="${HOME}/Projects" path="${HOME}/Projects" shift=true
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

# --- 4. ssh dev, Kate, fonts, wallpapers -----------------------------------
ip="$(sudo lxc config device get "${CONTAINER}" eth0 ipv4.address 2>/dev/null || true)"
if [[ -n ${pubkey} && -n ${ip} ]] && ! grep -qs '^Host dev$' "${HOME}/.ssh/config"; then
    cat >> "${HOME}/.ssh/config" <<EOF

Host dev
  HostName ${ip}
  IdentityFile ${key}
  StrictHostKeyChecking accept-new
EOF
    chmod 600 "${HOME}/.ssh/config"
fi

repo="${HOME}/Projects/MercuryCore"
if [[ -f ${repo}/host/kate/lspclient/settings.json ]]; then
    mkdir -p "${HOME}/.config/kate/lspclient"
    cp "${repo}/host/kate/lspclient/settings.json" "${HOME}/.config/kate/lspclient/settings.json"
    echo "   Kate: language servers run in ${CONTAINER} over ssh dev"
fi

if [[ -d ${HOME}/Projects/.fonts ]]; then
    mkdir -p "${HOME}/.local/share/fonts"
    cp -u "${HOME}/Projects/.fonts/"*.ttf "${HOME}/.local/share/fonts/" 2>/dev/null || true
    echo "   JetBrainsMono Nerd Font installed; pick it in Konsole and Kate settings"
fi

if [[ -d ${repo}/Wallpapers ]]; then
    mkdir -p "${HOME}/Pictures/Wallpapers"
    cp -u "${repo}/Wallpapers/"* "${HOME}/Pictures/Wallpapers/" 2>/dev/null || true
fi

say "done"
cat <<EOF
   Dev shell:   ssh dev          (Konsole, or Kate's terminal panel)
   Update:      ssh dev update   (git pull + bootstrap + apt upgrade + mise upgrade)
   Tailscale:   sudo tailscale up
EOF
