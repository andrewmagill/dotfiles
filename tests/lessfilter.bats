#!/usr/bin/env bats
# Unit tests for common/.config/less/lessfilter.sh.  Run:  bats tests/
#
# Hermetic: every test runs the filter with a throwaway XDG_DATA_HOME and a PATH
# holding only fakes (plus the two real tools the script shells out to), so the
# real Rich virtualenv, the real jq and the real bat are never involved.

setup() {
  filter="${BATS_TEST_DIRNAME}/../common/.config/less/lessfilter.sh"
  work="$(mktemp -d)"
  mkdir -p "$work/bin" "$work/data/rich-venv/bin"
  # The only real programs the filter needs from PATH.
  ln -s "$(command -v stty)" "$work/bin/stty"
  ln -s "$(command -v cut)" "$work/bin/cut"
  printf '# Title\n' > "$work/notes.md"
  printf 'echo hi\n' > "$work/script.sh"
  printf '{"a":1}\n' > "$work/data.json"
}

teardown() {
  rm -rf "$work"
}

# A fake program at "$1" that prints "$2 <its arguments>".
_fake() {
  printf '#!/bin/sh\necho "%s $*"\n' "$2" > "$1"
  chmod +x "$1"
}

# The same, but it then repeats whatever it is sent on stdin — for a fake at the
# end of a pipe, to show what reached it.
_fake_reading_stdin() {
  printf '#!/bin/sh\necho "%s $*"\nwhile IFS= read -r line; do echo "$line"; done\n' "$2" > "$1"
  chmod +x "$1"
}

# A fake program at "$1" that runs the shell commands "$2".
_fake_script() {
  printf '#!/bin/sh\n%s\n' "$2" > "$1"
  chmod +x "$1"
}

_filter() {
  XDG_DATA_HOME="$work/data" PATH="$work/bin" COLUMNS=72 run "$filter" "$@"
}

@test "Markdown is rendered by Rich from the bootstrap virtualenv" {
  _fake "$work/data/rich-venv/bin/python" RICH
  _fake "$work/bin/bat" BAT
  _filter "$work/notes.md"
  [ "$status" -eq 0 ]
  # Forced colour, links, an explicit numeric width, then the file. (The width
  # itself depends on whether the tests run inside a terminal.)
  [[ "$output" =~ ^RICH\ -m\ rich\.markdown\ -c\ -y\ -w\ [0-9]+\ .*/notes\.md$ ]]
}

@test "the .markdown and .MD extensions are rendered too" {
  _fake "$work/data/rich-venv/bin/python" RICH
  cp "$work/notes.md" "$work/a.markdown"; cp "$work/notes.md" "$work/B.MD"
  _filter "$work/a.markdown"
  [[ "$output" == RICH* ]]
  _filter "$work/B.MD"
  [[ "$output" == RICH* ]]
}

@test "without a terminal the width falls back to COLUMNS" {
  # Only meaningful where there is no controlling terminal (CI, scripts); in a
  # real terminal the filter rightly uses the terminal's own width instead.
  if { : </dev/tty; } 2>/dev/null; then skip "running inside a terminal"; fi
  _fake "$work/data/rich-venv/bin/python" RICH
  _filter "$work/notes.md"
  [[ "$output" == *" -w 72 "* ]]
}

@test "other files go to bat, not Rich" {
  _fake "$work/data/rich-venv/bin/python" RICH
  _fake "$work/bin/bat" BAT
  _filter "$work/script.sh"
  [ "$status" -eq 0 ]
  [ "$output" = "BAT --color=always --paging=never --style=plain -- $work/script.sh" ]
}

@test "Markdown falls back to bat when the virtualenv is missing" {
  _fake "$work/bin/bat" BAT
  _filter "$work/notes.md"
  [ "$status" -eq 0 ]
  [[ "$output" == BAT* ]]
}

@test "Markdown falls back to bat when Rich fails" {
  printf '#!/bin/sh\necho boom >&2\nexit 1\n' > "$work/data/rich-venv/bin/python"
  chmod +x "$work/data/rich-venv/bin/python"
  _fake "$work/bin/bat" BAT
  _filter "$work/notes.md"
  [ "$status" -eq 0 ]
  [[ "$output" == BAT* ]]
}

@test "JSON is re-indented by jq, then coloured by bat" {
  _fake "$work/bin/jq" JQ
  _fake_reading_stdin "$work/bin/bat" BAT
  _filter "$work/data.json"
  [ "$status" -eq 0 ]
  # bat is told the language: it is reading a pipe, with no file name to go by.
  [ "${lines[0]}" = "BAT --color=always --paging=never --style=plain --language=json" ]
  [ "${lines[1]}" = "JQ . $work/data.json" ]
  [ "${#lines[@]}" -eq 2 ]
}

@test "the .JSON extension is re-indented too" {
  _fake "$work/bin/jq" JQ
  _fake_reading_stdin "$work/bin/bat" BAT
  cp "$work/data.json" "$work/DATA.JSON"
  _filter "$work/DATA.JSON"
  [ "${lines[1]}" = "JQ . $work/DATA.JSON" ]
}

@test "JSON that jq rejects is shown as source, with nothing half-printed" {
  # What jq does with a file that goes wrong part-way: print the values it has
  # parsed, then fail.
  _fake_script "$work/bin/jq" 'echo "{ parsed before the error }"; exit 5'
  _fake "$work/bin/bat" BAT
  _filter "$work/data.json"
  [ "$status" -eq 0 ]
  [ "$output" = "BAT --color=always --paging=never --style=plain -- $work/data.json" ]
}

@test "a JSON file holding no value goes to bat as it is" {
  _fake_script "$work/bin/jq" 'exit 0'
  _fake "$work/bin/bat" BAT
  _filter "$work/data.json"
  [ "$status" -eq 0 ]
  [ "$output" = "BAT --color=always --paging=never --style=plain -- $work/data.json" ]
}

@test "JSON is shown as source when jq is missing" {
  _fake "$work/bin/bat" BAT
  _filter "$work/data.json"
  [ "$status" -eq 0 ]
  [ "$output" = "BAT --color=always --paging=never --style=plain -- $work/data.json" ]
}

@test "JSON without bat prints nothing, so less shows the raw file" {
  _fake "$work/bin/jq" JQ
  _filter "$work/data.json"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "batcat is used where bat is installed under that name" {
  _fake "$work/bin/batcat" BATCAT
  _filter "$work/script.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == BATCAT* ]]
}

@test "with no renderer at all it prints nothing, so less shows the raw file" {
  _filter "$work/notes.md"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
