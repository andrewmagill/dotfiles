# Aliases shared by every machine. Kept minimal for now — a fuller pass comes later.
#
# Anything that differs per OS lives in that target's layer, not here: `o` (the
# "open with the OS handler" command) and the `ls` color flag are set in
# conf.d/60-linux.zsh, 60-macos.zsh and 70-wsl.zsh.

alias ll='ls -lah'
alias la='ls -A'
alias grep='grep --color=auto'
