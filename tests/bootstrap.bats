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

# --- uv and the tools it installs: Rich, SQLFluff, the Azure CLI --------------
# `uv` is always a fake here. Each installer runs in a child bash whose HOME,
# XDG_DATA_HOME and PATH sit inside a throwaway directory (RICH_VENV is fixed
# when bootstrap.sh is sourced, hence the fresh copy), so the real uv, its
# tools, the real Rich virtualenv and ~/.local/bin are never touched.

# Value of a constant from bootstrap.sh.
_const() {
  bash -c "source '${BATS_TEST_DIRNAME}/../bootstrap.sh' && echo \"\$$1\""
}

_uv_fixture() {
  work="$(mktemp -d)"
  mkdir -p "$work/bin" "$work/data" "$work/home"
  calls="$work/calls"
  local tool
  for tool in dirname mkdir chmod grep; do ln -s "$(command -v "$tool")" "$work/bin/$tool"; done
}

# A fake uv that logs every call to $calls.
#   $1  what `uv tool list` prints (the tools already installed)
#   $2  exit status of `uv tool install` and of `uv pip install`
#   $3  directory to put it in (default: $work/bin, which is on PATH)
# Like the real one, `uv venv DIR` leaves a DIR/bin/python behind (a stub).
_fake_uv() {
  local dir="${3:-$work/bin}"
  mkdir -p "$dir"
  cat > "$dir/uv" <<EOF
#!/bin/sh
echo "uv \$*" >> "$calls"
if [ "\$1 \$2" = "tool list" ]; then printf '%s\n' "$1"; exit 0; fi
if [ "\$1 \$2" = "tool install" ] || [ "\$1 \$2" = "pip install" ]; then exit $2; fi
if [ "\$1" = venv ]; then
  for dir; do :; done
  mkdir -p "\$dir/bin"
  printf '#!/bin/sh\n' > "\$dir/bin/python"
  chmod +x "\$dir/bin/python"
fi
exit 0
EOF
  chmod +x "$dir/uv"
}

# Run one installer from a fresh copy of bootstrap.sh inside the fixture.
_run_installer() {
  XDG_DATA_HOME="$work/data" HOME="$work/home" PATH="$work/bin" \
    run "$BASH" -c "source '${BATS_TEST_DIRNAME}/../bootstrap.sh' && $1"
}

@test "install_uv is a no-op when uv is already on PATH (mocked)" {
  local bin; bin="$(mktemp -d)"
  printf '#!/bin/sh\n' > "$bin/uv"; chmod +x "$bin/uv"
  PATH="$bin:$PATH" run install_uv
  rm -rf "$bin"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "uv_path finds uv in ~/.local/bin when it is not on PATH (mocked)" {
  # bootstrap runs under bash without ~/.zshenv, so ~/.local/bin may be missing from PATH.
  _uv_fixture
  _fake_uv "" 0 "$work/home/.local/bin"
  _run_installer uv_path
  local expected="$work/home/.local/bin/uv"
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [ "$output" = "$expected" ]
}

@test "uv_path fails and prints nothing when uv is not installed (mocked)" {
  _uv_fixture
  _run_installer uv_path
  rm -rf "$work"
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

# install_rich

@test "install_rich has uv build the virtualenv and install the pinned version (mocked)" {
  _uv_fixture
  _fake_uv "" 0
  local venv="$work/data/rich-venv" pinned; pinned="$(_const RICH_VERSION)"
  _run_installer install_rich
  local log; log="$(cat "$calls")"
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [[ "$log" == *"uv venv --quiet --clear $venv"* ]]
  [[ "$log" == *"uv pip install --quiet --python $venv/bin/python rich==$pinned"* ]]
}

@test "install_rich is a no-op when the pinned version is already there (mocked)" {
  _uv_fixture
  _fake_uv "" 0
  local venv="$work/data/rich-venv" pinned; pinned="$(_const RICH_VERSION)"
  mkdir -p "$venv/bin"
  printf '#!/bin/sh\necho "%s"\n' "$pinned" > "$venv/bin/python"; chmod +x "$venv/bin/python"
  _run_installer install_rich
  local touched=no; [ -e "$calls" ] && touched=yes
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$touched" = no ]
}

@test "install_rich rebuilds a virtualenv holding a different version (mocked)" {
  _uv_fixture
  _fake_uv "" 0
  local venv="$work/data/rich-venv" pinned; pinned="$(_const RICH_VERSION)"
  mkdir -p "$venv/bin"
  printf '#!/bin/sh\necho "0.0.1"\n' > "$venv/bin/python"; chmod +x "$venv/bin/python"
  _run_installer install_rich
  local log; log="$(cat "$calls")"
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [[ "$log" == *"uv venv --quiet --clear $venv"* ]]
  [[ "$log" == *"rich==$pinned"* ]]
}

@test "install_rich skips with a message when uv is missing (mocked)" {
  _uv_fixture
  _run_installer install_rich
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [[ "$output" == *"uv missing; skipping Rich"* ]]
}

@test "install_rich survives a failing install (mocked)" {
  # main() runs under set -e, so a failed download must log, not abort bootstrap.
  _uv_fixture
  _fake_uv "" 1
  _run_installer install_rich
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Rich install failed"* ]]
}

# install_sqlfluff

@test "install_sqlfluff installs the pinned version, with diff-quality, when uv has none (mocked)" {
  _uv_fixture
  _fake_uv "" 0
  local pinned; pinned="$(_const SQLFLUFF_VERSION)"
  _run_installer install_sqlfluff
  local log; log="$(cat "$calls")"
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [[ "$log" == *"uv tool install --quiet --force sqlfluff==$pinned --with-executables-from diff-cover"* ]]
}

@test "install_sqlfluff is a no-op when uv already has the pinned version (mocked)" {
  _uv_fixture
  local pinned; pinned="$(_const SQLFLUFF_VERSION)"
  _fake_uv "sqlfluff v$pinned" 0
  _run_installer install_sqlfluff
  local log; log="$(cat "$calls")"
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ "$log" != *"tool install"* ]]
}

@test "install_sqlfluff replaces a different version (mocked)" {
  _uv_fixture
  _fake_uv "sqlfluff v0.0.1" 0
  local pinned; pinned="$(_const SQLFLUFF_VERSION)"
  _run_installer install_sqlfluff
  local log; log="$(cat "$calls")"
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [[ "$log" == *"uv tool install --quiet --force sqlfluff==$pinned"* ]]
}

@test "install_sqlfluff skips with a message when uv is missing (mocked)" {
  _uv_fixture
  _run_installer install_sqlfluff
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [[ "$output" == *"uv missing; skipping SQLFluff"* ]]
}

@test "install_sqlfluff survives a failing install (mocked)" {
  _uv_fixture
  _fake_uv "" 1
  _run_installer install_sqlfluff
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [[ "$output" == *"SQLFluff install failed"* ]]
}

# install_azure_cli

@test "install_azure_cli installs the pinned version when uv has none (mocked)" {
  _uv_fixture
  _fake_uv "sqlfluff v1.2.3" 0
  local pinned; pinned="$(_const AZURE_CLI_VERSION)"
  _run_installer install_azure_cli
  local log; log="$(cat "$calls")"
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [[ "$log" == *"uv tool install --quiet --force azure-cli==$pinned"* ]]
}

@test "install_azure_cli is a no-op when uv already has the pinned version (mocked)" {
  _uv_fixture
  local pinned; pinned="$(_const AZURE_CLI_VERSION)"
  _fake_uv "azure-cli v$pinned" 0
  _run_installer install_azure_cli
  local log; log="$(cat "$calls")"
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ "$log" != *"tool install"* ]]
}

@test "install_azure_cli skips with a message when uv is missing (mocked)" {
  _uv_fixture
  _run_installer install_azure_cli
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [[ "$output" == *"uv missing; skipping the Azure CLI"* ]]
}

@test "install_azure_cli survives a failing install (mocked)" {
  _uv_fixture
  _fake_uv "" 1
  _run_installer install_azure_cli
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Azure CLI install failed"* ]]
}

# --- install_ruby_gems --------------------------------------------------------
# `mise` is always a fake here, so no real Ruby or gem is touched.

# A fake mise at $work/bin/mise that logs every call to $calls and exits with:
#   $1  for `mise which ruby`                    (0 = a mise-managed Ruby exists)
#   $2  for the "are the gems installed?" probe  (0 = yes)
#   $3  for `gem install`, after logging the PATH it was given
_fake_mise() {
  work="$(mktemp -d)"
  mkdir -p "$work/bin"
  calls="$work/calls"
  cat > "$work/bin/mise" <<EOF
#!/bin/sh
echo "mise \$*" >> "$calls"
[ "\$1" = which ] && exit $1
[ "\$1" = exec ] && [ "\$4" = ruby ] && exit $2
if [ "\$1" = exec ] && [ "\$4" = gem ]; then echo "PATH=\$PATH" >> "$calls"; exit $3; fi
exit 0
EOF
  chmod +x "$work/bin/mise"
}

@test "install_ruby_gems is a no-op without a mise-managed Ruby (mocked)" {
  _fake_mise 1 1 0
  run install_ruby_gems "$work/bin/mise"
  local log; log="$(cat "$calls")"
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$log" = "mise which ruby" ]
}

@test "install_ruby_gems is silent when the gems are already installed (mocked)" {
  _fake_mise 0 0 0
  run install_ruby_gems "$work/bin/mise"
  local log; log="$(cat "$calls")"
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ "$log" != *"gem install"* ]]
}

@test "install_ruby_gems installs missing gems with mise's directory on PATH (mocked)" {
  # PATH deliberately lacks the fake's directory: the RubyGems plugin mise puts
  # in each Ruby runs `mise` by name, so the function must add it itself.
  _fake_mise 0 1 0
  PATH="/usr/bin:/bin" run install_ruby_gems "$work/bin/mise"
  local log; log="$(cat "$calls")"
  local bindir="$work/bin"
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Installing Ruby gems: rubocop ruby-lsp"* ]]
  [[ "$log" == *"mise exec ruby -- gem install --conservative --no-document rubocop ruby-lsp"* ]]
  [[ "$log" == *"PATH=$bindir:/usr/bin:/bin"* ]]
}

@test "install_ruby_gems survives a failing gem install (mocked)" {
  # main() runs under set -e, so a failure must log, not abort bootstrap.
  _fake_mise 0 1 1
  run install_ruby_gems "$work/bin/mise"
  rm -rf "$work"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Ruby gem install failed"* ]]
}

@test "sourcing bootstrap.sh does not run main (the guard works)" {
  # If sourcing ran main it would emit logs / try to install. It must not.
  run bash -c "source '${BATS_TEST_DIRNAME}/../bootstrap.sh' && echo SOURCED_OK"
  [ "$status" -eq 0 ]
  [ "${lines[${#lines[@]}-1]}" = "SOURCED_OK" ]
}
