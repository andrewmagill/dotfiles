#!/usr/bin/env bats
# Unit tests for bootstrap.sh.  Run:  bats tests/
#
# bootstrap.sh guards main() behind a "sourced vs executed" check, so sourcing it
# here loads the functions WITHOUT running any installs — that's what makes the
# pure functions unit-testable in isolation.

setup() {
  source "${BATS_TEST_DIRNAME}/../bootstrap.sh"
}

@test "pkglist strips comments and blank lines" {
  local f; f="$(mktemp)"
  printf '# a comment\n\nzsh\n   # indented comment\ngit\n' > "$f"
  run pkglist "$f"
  rm -f "$f"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "zsh" ]
  [ "${lines[1]}" = "git" ]
  [ "${#lines[@]}" -eq 2 ]
}

@test "is_wsl detects a WSL kernel string" {
  local f; f="$(mktemp)"
  printf 'Linux version 5.15.0-microsoft-standard-WSL2\n' > "$f"
  WSL_VERSION_FILE="$f" run is_wsl
  rm -f "$f"
  [ "$status" -eq 0 ]
}

@test "is_wsl is false on a normal kernel string" {
  local f; f="$(mktemp)"
  printf 'Linux version 6.12.0-el10.x86_64\n' > "$f"
  WSL_VERSION_FILE="$f" run is_wsl
  rm -f "$f"
  [ "$status" -ne 0 ]
}

@test "install_claude_code is a no-op when claude is already on PATH (mocked)" {
  # Put a fake 'claude' on PATH; the guard should short-circuit with no output.
  local bin; bin="$(mktemp -d)"
  printf '#!/bin/sh\n' > "$bin/claude"; chmod +x "$bin/claude"
  PATH="$bin:$PATH" run install_claude_code
  rm -rf "$bin"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "install_awscli is a no-op when aws is already on PATH (mocked)" {
  # A fake 'aws' on PATH should short-circuit before any arch/download work.
  local bin; bin="$(mktemp -d)"
  printf '#!/bin/sh\n' > "$bin/aws"; chmod +x "$bin/aws"
  PATH="$bin:$PATH" run install_awscli
  rm -rf "$bin"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "install_sqlcmd is a no-op when sqlcmd is already on PATH (mocked)" {
  local bin; bin="$(mktemp -d)"
  printf '#!/bin/sh\n' > "$bin/sqlcmd"; chmod +x "$bin/sqlcmd"
  PATH="$bin:$PATH" run install_sqlcmd
  rm -rf "$bin"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "install_ripsecrets is a no-op when ripsecrets is already on PATH (mocked)" {
  local bin; bin="$(mktemp -d)"
  printf '#!/bin/sh\n' > "$bin/ripsecrets"; chmod +x "$bin/ripsecrets"
  PATH="$bin:$PATH" run install_ripsecrets
  rm -rf "$bin"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "install_gitleaks is a no-op when gitleaks is already on PATH (mocked)" {
  local bin; bin="$(mktemp -d)"
  printf '#!/bin/sh\n' > "$bin/gitleaks"; chmod +x "$bin/gitleaks"
  PATH="$bin:$PATH" run install_gitleaks
  rm -rf "$bin"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "setup_postgresql is a no-op on Linux without postgres installed (mocked)" {
  # A minimal PATH with only fake `uname`/`id` (no postgresql-setup, no psql)
  # must make the function return 0 silently — no sudo, no service calls.
  local bin; bin="$(mktemp -d)"
  printf '#!/bin/sh\necho Linux\n' > "$bin/uname"; chmod +x "$bin/uname"
  printf '#!/bin/sh\necho testuser\n' > "$bin/id"; chmod +x "$bin/id"
  PATH="$bin" run setup_postgresql
  rm -rf "$bin"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# --- restore_nvim_plugins -----------------------------------------------------
# These tests are hermetic: HOME, XDG_CONFIG_HOME and TMPDIR all point into a
# throwaway directory, so neither the real lazy-lock.json nor real plugins are
# ever touched, and `nvim` is always a fake.

# Build the fixture in $work: a HOME holding a lockfile where nvim would read
# it, plus an empty bin/ for the fake nvim.
_nvim_fixture() {
  work="$(mktemp -d)"
  mkdir -p "$work/bin" "$work/tmp" "$work/home/.config/nvim"
  lock="$work/home/.config/nvim/lazy-lock.json"
  printf '{ "pins": "original" }\n' > "$lock"
}

# Install a fake nvim whose body is "$1" (a /bin/sh snippet).
_fake_nvim() {
  printf '#!/bin/sh\n%s\n' "$1" > "$work/bin/nvim"
  chmod +x "$work/bin/nvim"
}

# Run "$@" (default: the function itself) inside the fixture environment.
_in_fixture() {
  [ "$#" -gt 0 ] || set -- restore_nvim_plugins
  XDG_CONFIG_HOME="$work/home/.config" HOME="$work/home" TMPDIR="$work/tmp" \
    PATH="$work/bin:$PATH" run "$@"
}

@test "restore_nvim_plugins is a no-op when nvim is not installed (mocked)" {
  # Empty PATH and no ~/.local/bin/nvim: it must return 0 silently without
  # reaching for git or starting anything.
  _nvim_fixture
  XDG_CONFIG_HOME="$work/home/.config" HOME="$work/home" PATH="$work/bin" run restore_nvim_plugins
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "restore_nvim_plugins is a no-op when the nvim config isn't linked (mocked)" {
  # nvim exists but there is no lockfile to pin to (e.g. stow was skipped).
  _nvim_fixture
  rm "$lock"
  _fake_nvim "echo called >> '$work/calls'"
  _in_fixture
  local called=no; [ -e "$work/calls" ] && called=yes
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$called" = no ]
}

@test "restore_nvim_plugins starts nvim to install, then runs Lazy restore (mocked)" {
  # The fake nvim logs each invocation's arguments on one line.
  _nvim_fixture
  _fake_nvim "echo \"\$*\" >> '$work/calls'"
  _in_fixture
  local calls; calls="$(cat "$work/calls")"
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [ "$calls" = "$(printf '%s\n' '--headless +qa' '--headless +Lazy! restore +qa')" ]
}

@test "restore_nvim_plugins never changes lazy-lock.json (mocked)" {
  # This fake nvim does what lazy.nvim does with stale plugins: it rewrites the
  # lockfile on EVERY run. It also records the lockfile it found on entry.
  _nvim_fixture
  _fake_nvim "cat '$lock' >> '$work/seen'; echo '{ \"pins\": \"clobbered\" }' > '$lock'"
  _in_fixture
  local after seen; after="$(cat "$lock")"; seen="$(cat "$work/seen")"
  rm -rf "$work"
  [ "$status" -eq 0 ]
  # Both runs saw the real pins: the install run's clobbering was undone before
  # the restore run read the file...
  [ "$seen" = "$(printf '%s\n' '{ "pins": "original" }' '{ "pins": "original" }')" ]
  # ...and the restore run's clobbering was undone too, and reported.
  [ "$after" = '{ "pins": "original" }' ]
  [[ "$output" == *"NOT at their pinned commits"* ]]
}

@test "restore_nvim_plugins is quiet about pins when restore leaves them intact (mocked)" {
  _nvim_fixture
  _fake_nvim "exit 0"
  _in_fixture
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [[ "$output" != *"NOT at their pinned commits"* ]]
  [[ "$output" != *"Lazy restore failed"* ]]
}

@test "restore_nvim_plugins survives a failing nvim (mocked)" {
  # main() runs under set -e, so a failed restore must log, not abort bootstrap.
  _nvim_fixture
  _fake_nvim "exit 3"
  _in_fixture
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Lazy restore failed"* ]]
}

@test "restore_nvim_plugins flags a lockfile with uncommitted changes (mocked)" {
  # A throwaway repo shaped like this one, with its own copy of bootstrap.sh so
  # that $DOTFILES points at it rather than at the real checkout.
  _nvim_fixture
  _fake_nvim "exit 0"
  local repo="$work/repo"
  mkdir -p "$repo/common/.config/nvim"
  cp "${BATS_TEST_DIRNAME}/../bootstrap.sh" "$repo/"
  printf '{}\n' > "$repo/common/.config/nvim/lazy-lock.json"
  git -C "$repo" init -q
  git -C "$repo" add -A
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid \
    -c commit.gpgsign=false commit -q -m init

  _in_fixture bash -c "source '$repo/bootstrap.sh' && restore_nvim_plugins"
  local clean="$output"
  printf '{ "edited": true }\n' > "$repo/common/.config/nvim/lazy-lock.json"
  _in_fixture bash -c "source '$repo/bootstrap.sh' && restore_nvim_plugins"
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [[ "$clean" != *"uncommitted changes"* ]]
  [[ "$output" == *"uncommitted changes"* ]]
}

@test "sourcing bootstrap.sh does not run main (the guard works)" {
  # If sourcing ran main it would emit logs / try to install. It must not.
  run bash -c "source '${BATS_TEST_DIRNAME}/../bootstrap.sh' && echo SOURCED_OK"
  [ "$status" -eq 0 ]
  [ "${lines[${#lines[@]}-1]}" = "SOURCED_OK" ]
}
