#!/usr/bin/env bash
#
# bootstrap.sh: set up mercury's dev environment INSIDE the mercury-dev
# container (Ubuntu 26.04). This is what Home Manager used to do, minus Nix:
#
#   apt packages      dev/packages.txt
#   dotfiles          dev/dotfiles/  -> symlinked into ~
#   helper commands   dev/bin/       -> ~/.local/bin
#   tools + LSPs      ~/.config/mise/config.toml (mise install)
#   oh-my-zsh, you-should-use, Zed, JetBrains Mono Nerd Font
#
# Idempotent: `mercury-update` (alias `update`) runs it again after a git pull.
# Run as mercury, not root.

set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
dev="${repo}/dev"
say() { printf '\n==> %s\n' "$*"; }

[[ $(id -u) -ne 0 ]] || { echo "run as mercury, not root" >&2; exit 1; }
mkdir -p "${HOME}/.local/bin"
export PATH="${HOME}/.local/bin:${PATH}"

# --- apt -------------------------------------------------------------------
say "apt packages"
mapfile -t pkgs < <(sed -e 's/#.*//' -e 's/[[:space:]]//g' -e '/^$/d' "${dev}/packages.txt")
sudo apt-get update -qq
if ! sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${pkgs[@]}"; then
    # One missing name shouldn't sink the rest: retry one by one and report.
    missing=()
    for p in "${pkgs[@]}"; do
        sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$p" >/dev/null 2>&1 || missing+=("$p")
    done
    ((${#missing[@]})) && echo "   not installed (not in this Ubuntu release?): ${missing[*]}" >&2
fi
# Ubuntu renames these two
command -v bat >/dev/null || { command -v batcat >/dev/null && ln -sfn "$(command -v batcat)" "${HOME}/.local/bin/bat"; }
command -v fd >/dev/null || { command -v fdfind >/dev/null && ln -sfn "$(command -v fdfind)" "${HOME}/.local/bin/fd"; }

# --- dotfiles + helpers ----------------------------------------------------
say "linking dotfiles"
link() { # source target
    local src=$1 dst=$2
    mkdir -p "$(dirname "${dst}")"
    if [[ -e ${dst} && ! -L ${dst} ]]; then
        mv "${dst}" "${dst}.backup"
        echo "   kept your old $(basename "${dst}") as ${dst}.backup"
    fi
    ln -sfn "${src}" "${dst}"
}
while IFS= read -r -d '' f; do
    link "${f}" "${HOME}/${f#"${dev}/dotfiles/"}"
done < <(find "${dev}/dotfiles" -type f -print0)
for f in "${dev}"/bin/*; do link "${f}" "${HOME}/.local/bin/$(basename "${f}")"; done

# --- oh-my-zsh -------------------------------------------------------------
say "oh-my-zsh"
omz="${HOME}/.oh-my-zsh"
[[ -d ${omz}/.git ]] || git clone -q --depth 1 https://github.com/ohmyzsh/ohmyzsh "${omz}"
git -C "${omz}" pull -q --ff-only || true
ysu="${omz}/custom/plugins/you-should-use"
[[ -d ${ysu}/.git ]] || git clone -q --depth 1 https://github.com/MichaelAquilina/zsh-you-should-use "${ysu}"
git -C "${ysu}" pull -q --ff-only || true
[[ $(getent passwd "$(id -un)" | cut -d: -f7) == */zsh ]] || sudo chsh -s "$(command -v zsh)" "$(id -un)"

# --- mise: tools and language servers --------------------------------------
say "mise tools (first run downloads a lot)"
command -v mise >/dev/null || curl -fsSL https://mise.run | sh
mise install --yes

# --- Zed -------------------------------------------------------------------
say "Zed"
command -v zed >/dev/null || curl -fsSL https://zed.dev/install.sh | sh

# --- fonts -----------------------------------------------------------------
# JetBrains Mono Nerd Font: Zed uses it here, and mercury-setup.sh copies
# it from ~/Projects/.fonts to the host for Konsole (starship and eza icons).
fonts="${HOME}/.local/share/fonts/JetBrainsMonoNerd"
if [[ ! -d ${fonts} ]]; then
    say "JetBrains Mono Nerd Font"
    tmp="$(mktemp -d)"
    curl -fsSL -o "${tmp}/f.tar.xz" \
        https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.tar.xz
    mkdir -p "${fonts}" && tar -xJf "${tmp}/f.tar.xz" -C "${fonts}" --wildcards '*.ttf'
    rm -rf "${tmp}"
    fc-cache -f >/dev/null 2>&1 || true
fi
if [[ -d ${HOME}/Projects ]]; then
    mkdir -p "${HOME}/Projects/.fonts" && cp -u "${fonts}"/*.ttf "${HOME}/Projects/.fonts/"
fi

# --- podman's Docker-compatible socket (DOCKER_HOST in .zshrc) -------------
sudo loginctl enable-linger "$(id -un)" 2>/dev/null || true
XDG_RUNTIME_DIR="/run/user/$(id -u)" systemctl --user enable --now podman.socket 2>/dev/null ||
    echo "   podman.socket: enable it later with 'systemctl --user enable --now podman.socket'"

say "done. Open a new shell (or: exec zsh)"
