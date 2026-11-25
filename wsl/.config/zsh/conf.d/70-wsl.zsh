# WSL-only interactive config. Stowed from the wsl/ layer ON TOP of linux/, so
# this loads after conf.d/60-linux.zsh and overrides it.

# open — hand a file or directory to its Windows default handler.
#
# There is no desktop inside WSL, so no xdg-open (and Ubuntu ships no `open`).
# explorer.exe does the job once the path is in the \\wsl.localhost\… form that
# wslpath -w produces. Two quirks, both handled here:
#   - wslpath happily converts a path that doesn't exist, and explorer.exe then
#     opens some default folder without complaint — so check existence first.
#   - explorer.exe exits 1 even on success — so return 0 explicitly.
open() {
  local target="${1:-.}"
  if [[ ! -e "$target" ]]; then
    print -u2 "open: no such file or directory: $target"
    return 1
  fi
  explorer.exe "$(wslpath -w "$target")"
  return 0
}

alias o='open'               # replaces linux/'s xdg-open, which WSL doesn't have
