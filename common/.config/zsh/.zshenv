# ~/.config/zsh/.zshenv — environment for ALL zsh invocations (scripts, cron,
# interactive, login). Sourced from the ~/.zshenv stub. Keep it fast and
# side-effect-light: no output, no slow subshells.

# --- XDG base directories --------------------------------------------------
export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
export XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
export XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"

# --- Default programs ------------------------------------------------------
export EDITOR="nvim"
export VISUAL="nvim"
export PAGER="less"

# --- Relocate non-XDG-aware tools out of $HOME -----------------------------
# HISTFILE is ALSO re-asserted in conf.d/10-history.zsh, because the system
# /etc/zshrc (macOS, Debian/Ubuntu) overrides it after this file runs.
export HISTFILE="$XDG_STATE_HOME/zsh/history"
export LESSHISTFILE="$XDG_STATE_HOME/less/history"
[[ -d "$XDG_STATE_HOME/zsh" ]] || mkdir -p "$XDG_STATE_HOME/zsh"
# Bundler (Ruby) keeps its per-user config, download cache and plugins in
# ~/.bundle unless each is pointed elsewhere. (irb's history is moved by
# ~/.config/irb/irbrc; RubyGems and RuboCop already follow XDG.)
export BUNDLE_USER_CONFIG="$XDG_CONFIG_HOME/bundle/config"
export BUNDLE_USER_CACHE="$XDG_CACHE_HOME/bundle"
export BUNDLE_USER_PLUGIN="$XDG_DATA_HOME/bundle"

# --- Installers that edit shell startup files ------------------------------
# uv's installer (and `uv self update`) appends a PATH line to $ZDOTDIR/.zshrc —
# a symlink into this repo — unless told not to. ~/.local/bin is already on PATH
# (below), so that line is never needed.
export UV_NO_MODIFY_PATH=1

# --- Machine-local secrets -------------------------------------------------
# $ZSH_LOCAL_DIR holds untracked machine-local config. It defaults to
# ~/.config/zsh.local — a sibling of $ZDOTDIR that Stow never links, so git
# genuinely cannot reach it. ($ZDOTDIR itself is Stow-managed: its entries are
# symlinks back INTO the repo, and any subdirectory only one layer fills is
# folded into a single symlink, so a file dropped there lands in the working
# tree. That is why locals don't live there. See conf.d/90-local.zsh and the
# README's Secrets section.)
#
# Filename picks the load site, so put each file where its purpose needs it:
#   *.secrets.zsh   secret env vars — loaded HERE, so non-interactive shells
#                   and anything they spawn (MCP servers, cron, ssh 'cmd',
#                   editors, scripts) see the values too.
#   *.local.zsh     interactive overrides — loaded from conf.d/90-local.zsh,
#                   which runs last so it can override the prompt, aliases, etc.
# Keep *.secrets.zsh to plain `export` literals: this file runs for EVERY zsh,
# so a subshell in here is a cost paid by every script on the machine.
: "${ZSH_LOCAL_DIR:=${XDG_CONFIG_HOME:-$HOME/.config}/zsh.local}"
export ZSH_LOCAL_DIR
for _secret in "$ZSH_LOCAL_DIR"/*.secrets.zsh(N); do
  source "$_secret"
done
unset _secret

# --- PATH ------------------------------------------------------------------
typeset -U path PATH                        # keep PATH entries unique
# Target-specific environment. env.d/ holds fragments stowed by the per-OS
# layers (macos/ sets up Homebrew there); common/ ships none, so on a target
# with no fragments the glob matches nothing. They run HERE, before ~/.local/bin
# is prepended, so whatever a target adds to PATH, our pinned prebuilt tools
# (nvim, mise, delta, …) still take precedence.
for _env in "$ZDOTDIR"/env.d/*.zsh(N); do
  source "$_env"
done
unset _env
[[ -d "$HOME/.local/bin" ]] && path=("$HOME/.local/bin" $path)
export PATH
