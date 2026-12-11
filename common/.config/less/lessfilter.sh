#!/bin/sh
# lessfilter.sh — the LESSOPEN preprocessor (wired up in zsh/conf.d/25-pager.zsh).
#
# less runs this for every FILE argument and displays what it prints instead of
# the file: Markdown is rendered, everything else is syntax-highlighted by bat.
# If it prints nothing, less shows the file as it is — so a machine missing a
# renderer just gets plainer output, never an error.
#
# Only file arguments come through here; piped input (`cmd | less`, git, man)
# does not. `less -L FILE` skips this filter and shows the source.
#
# POSIX sh, not zsh: less starts it with the system shell on every machine.

file=$1

case $file in
  *.md|*.MD|*.markdown)
    # Rich — the renderer `l3` uses — lives in a small virtualenv that
    # bootstrap.sh creates (install_rich). No venv yet: fall through to bat.
    py=${XDG_DATA_HOME:-$HOME/.local/share}/rich-venv/bin/python
    if [ -x "$py" ]; then
      # Rich's output goes down a pipe to less, not to the terminal, so it can
      # neither see that colour is wanted nor measure the screen. Tell it both:
      # the width comes from the controlling terminal. (The text is wrapped
      # once, here; resizing the window later does not re-wrap it.)
      cols=$({ stty size </dev/tty; } 2>/dev/null | cut -d' ' -f2)
      [ -n "$cols" ] || cols=${COLUMNS:-80}
      # -c force colour   -w wrap to the screen
      # -y links become clickable text; drop it to print the URL beside the
      #    text instead, for a terminal that cannot open links.
      "$py" -m rich.markdown -c -y -w "$cols" "$file" 2>/dev/null && exit 0
    fi
    ;;
esac

# Everything else, and Markdown where Rich is unavailable. Debian/Ubuntu install
# bat as `batcat`.
for bat in bat batcat; do
  if command -v "$bat" >/dev/null 2>&1; then
    exec "$bat" --color=always --paging=never --style=plain -- "$file"
  fi
done
exit 0
