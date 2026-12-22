# Pager: rendered Markdown, indented JSON and syntax highlighting in `less`, and
# bat for man pages.

# less: file ARGUMENTS (not piped input like `cmd | less`) go through
# ~/.config/less/lessfilter.sh, which renders Markdown with Rich, re-indents
# JSON with jq, and has bat highlight everything else. -R lets the colour codes
# through. `less -L FILE` skips the filter and shows the source.
_lessfilter="${XDG_CONFIG_HOME:-$HOME/.config}/less/lessfilter.sh"
if [[ -x "$_lessfilter" ]]; then
  export LESSOPEN="|$_lessfilter %s"
  export LESS="-R"
fi
unset _lessfilter

# On Debian/Ubuntu the bat binary is `batcat`; detect whichever exists.
if command -v bat >/dev/null 2>&1; then
  BAT=bat
elif command -v batcat >/dev/null 2>&1; then
  BAT=batcat
  alias bat=batcat            # so interactive `bat` works on Debian/Ubuntu too
fi

if [[ -n "${BAT:-}" ]]; then
  # man pages: bat is the pager here, so let it page.
  export MANPAGER="sh -c 'col -bx | ${BAT} -l man -p'"
  export MANROFFOPT="-c"
fi
unset BAT
