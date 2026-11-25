# Linux-only interactive config (Rocky desktop AND WSL). Stowed from the linux/
# layer; loads after the shared fragments (00–50) and before the machine-local
# hook (90). WSL layers conf.d/70-wsl.zsh on top of this.

alias o='xdg-open'           # open files/URLs with the desktop handler
alias ls='ls --color=auto'   # GNU ls: --color (BSD/macOS ls uses -G)
