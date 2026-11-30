# zsh for mercury (was misguided.shell): oh-my-zsh + git plugin,
# autosuggestions, syntax highlighting, you-should-use, starship, eza, bat,
# fzf (fd + bat preview), zoxide, direnv, pay-respects, mise.
# Linked from ~/Projects/MercuryCore/dev/dotfiles; edit it there.

export PATH="$HOME/.local/bin:$PATH"

# --- history ---
HISTFILE="${XDG_DATA_HOME:-$HOME/.local/share}/zsh/history"
HISTSIZE=10000
SAVEHIST=10000
mkdir -p "${HISTFILE:h}"
setopt HIST_IGNORE_DUPS SHARE_HISTORY

# --- oh-my-zsh ---
export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME=""            # starship draws the prompt
plugins=(git you-should-use)
[[ -r $ZSH/oh-my-zsh.sh ]] && source "$ZSH/oh-my-zsh.sh"

# --- tools: mise first, so everything below finds what it installed ---
command -v mise >/dev/null && eval "$(mise activate zsh)"
command -v starship >/dev/null && eval "$(starship init zsh)"
command -v zoxide >/dev/null && eval "$(zoxide init zsh)"
command -v direnv >/dev/null && eval "$(direnv hook zsh)"
command -v pay-respects >/dev/null && eval "$(pay-respects zsh --alias)"

# fzf: fd for files/dirs, bat preview
export FZF_DEFAULT_COMMAND='fd --type f --strip-cwd-prefix --hidden --exclude .git'
export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"
export FZF_CTRL_T_OPTS="--preview 'bat --color=always --line-range :500 {}'"
export FZF_ALT_C_COMMAND='fd --type d --strip-cwd-prefix --hidden --exclude .git'
export FZF_CTRL_R_OPTS='--sort --exact'
export _ZO_FZF_OPTS='--exact --no-sort'
command -v fzf >/dev/null && source <(fzf --zsh)

# Quiet direnv: hide the per-variable load log
export DIRENV_LOG_FORMAT=""

export EDITOR=nano          # Kate is on the host; edit there
export MANPAGER="sh -c 'col -bx | bat -l man -p'"
export DOCKER_HOST="unix:///run/user/$(id -u)/podman/podman.sock"

# --- plugins from apt ---
for f in /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh \
         /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh; do
  [[ -r $f ]] && source "$f"
done

# --- aliases ---
alias ls='eza --icons=auto --git --group-directories-first --header'
alias ll='ls -l'
alias la='ls -a'
alias lt='ls --tree'
alias cat='bat'
alias docker='podman'
alias update='mercury-update'      # was `mcli switch`
alias garbage='mise prune --yes && sudo apt-get autoremove -y && podman system prune -f'
alias gs='git status'
alias ga='git add .'
alias gc='git commit -m'
alias gp='git push'
