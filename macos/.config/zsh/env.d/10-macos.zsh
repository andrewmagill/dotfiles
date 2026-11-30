# macOS-only environment. Stowed from the macos/ layer and sourced by
# $ZDOTDIR/.zshenv for EVERY zsh (scripts, cron, interactive), so the same rules
# apply as there: fast, quiet, no slow subshells beyond the one below.
#
# .zshenv sources this BEFORE it prepends ~/.local/bin, so our pinned prebuilt
# tools (nvim, mise, delta, …) still take precedence over brew's.

# Homebrew on Apple Silicon.
[[ -x /opt/homebrew/bin/brew ]] && eval "$(/opt/homebrew/bin/brew shellenv)"
# postgresql@16 is keg-only (brew doesn't link versioned formulas), so psql &
# friends need an explicit PATH entry. No-op on a pg-less Mac.
[[ -d /opt/homebrew/opt/postgresql@16/bin ]] && path=("/opt/homebrew/opt/postgresql@16/bin" $path)

# Terminal.app saves shell sessions into $ZDOTDIR/.zsh_sessions. Disable that so
# they stay out of the Stow-managed config dir.
export SHELL_SESSIONS_DISABLE=1
