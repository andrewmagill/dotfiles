#!/usr/bin/env bash
# Bootstrap dotfiles on a new machine: install packages + tools, then link configs.
#
#   ./bootstrap.sh
#
# Detects the OS (and, on Linux, the package manager and whether it's under WSL),
# installs packages from packages/, installs pinned prebuilt tools that aren't
# packaged (Neovim, Starship, mise, git-delta, AWS CLI, sqlcmd, ripsecrets,
# gitleaks, uv, Rich, SQLFluff, Claude Code; on WSL also the Azure CLI) and the
# Sono font, then stows the right layers into $HOME
# and checks Neovim's plugins out at the commits pinned in lazy-lock.json.
#
# Re-run it after every `git pull` — that is what applies new layer files and
# new plugin pins to this machine.
#
# Structure note: strict mode and all side effects live in main(); the top level
# only defines constants + functions, so the script can be *sourced* (e.g. by the
# Bats tests in tests/) without doing anything.

DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly DOTFILES

readonly ANTIDOTE_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/antidote"
readonly FONTS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/fonts"
readonly SONO_BASE="https://raw.githubusercontent.com/sursly/sono/master/fonts/ttf"
# Pinned to 0.11.x on purpose: nvim-treesitter's (now-frozen) master branch is
# incompatible with 0.12's treesitter core (breaks query directives → markdown
# errors). Revisit when migrating to the nvim-treesitter main branch.
readonly NVIM_VERSION="v0.11.7"
readonly NVIM_PREFIX="$HOME/.local/nvim"   # user-space install prefix (no sudo needed)
readonly DELTA_VERSION="0.19.2"            # git-delta: not packaged for Rocky/EPEL
readonly SQLCMD_VERSION="v1.10.0"          # go-sqlcmd: modern single-binary sqlcmd
readonly RIPSECRETS_VERSION="0.1.11"       # pre-commit secret scanner (see .githooks/)
readonly GITLEAKS_VERSION="8.30.1"         # on-demand full-history secret audits
readonly RICH_VERSION="15.0.0"             # Markdown renderer behind `less` (lessfilter.sh)
# The path is also spelled out in common/.config/less/lessfilter.sh — keep them in step.
readonly RICH_VENV="${XDG_DATA_HOME:-$HOME/.local/share}/rich-venv"
readonly UV_VERSION="0.12.9"               # installs the Python tools below (Rich, SQLFluff, Azure CLI)
readonly SQLFLUFF_VERSION="4.3.0"          # SQL linter + formatter, for the shell and Neovim
readonly AZURE_CLI_VERSION="2.90.0"        # az: work tooling, WSL only
# Gems installed into the mise-managed Ruby (see install_ruby_gems).
readonly RUBY_GEMS=(rubocop ruby-lsp)

# Temp dirs are registered here and removed by cleanup() on EXIT, so a failed
# curl/tar mid-install never leaves a stray directory behind.
TMPDIRS=()
cleanup() {
  [[ ${#TMPDIRS[@]} -gt 0 ]] && rm -rf "${TMPDIRS[@]}"
  return 0
}

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

# Strip comments and blank lines from a package list.
pkglist() { grep -vE '^\s*(#|$)' "$1"; }

# True when running under WSL. Reads $WSL_VERSION_FILE (default /proc/version) so
# it's unit-testable.
is_wsl() { grep -qiE 'microsoft|wsl' "${WSL_VERSION_FILE:-/proc/version}" 2>/dev/null; }

install_linux_packages() {
  if command -v apt-get >/dev/null 2>&1; then
    log "Installing packages via apt"
    sudo apt-get update
    # shellcheck disable=SC2046  # intentional word-splitting of the package list
    sudo apt-get install -y $(pkglist packages/apt.txt)
  elif command -v dnf >/dev/null 2>&1; then
    log "Installing packages via dnf"
    sudo dnf install -y epel-release || true   # some packages need EPEL
    # shellcheck disable=SC2046  # intentional word-splitting of the package list
    sudo dnf install -y $(pkglist packages/dnf.txt)
  else
    log "No supported package manager (apt/dnf) found; skipping package install"
  fi
}

install_macos_packages() {
  if ! command -v brew >/dev/null 2>&1; then
    log "Installing Homebrew"
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
  fi
  log "Installing packages via Homebrew bundle"
  brew bundle --file=packages/Brewfile
}

# starship: in the Brewfile on macOS; installed to ~/.local/bin on Linux (it
# isn't reliably packaged in apt/dnf).
install_starship() {
  command -v starship >/dev/null 2>&1 && return
  # Also check the install path explicitly: bootstrap runs under bash and does
  # NOT source ~/.zshenv, so ~/.local/bin may be absent from PATH on a re-run.
  [[ -x "$HOME/.local/bin/starship" ]] && return
  [[ "$(uname -s)" == "Darwin" ]] && return   # provided by the Brewfile
  log "Installing starship to ~/.local/bin"
  mkdir -p "$HOME/.local/bin"
  curl -sS https://starship.rs/install.sh | sh -s -- -y -b "$HOME/.local/bin"
}

# Neovim: install the pinned official prebuilt release into ~/.local (user-space,
# no sudo) on BOTH Linux and macOS, so every machine runs the exact same version.
install_neovim() {
  if [[ "$("$NVIM_PREFIX/bin/nvim" --version 2>/dev/null | head -1)" == "NVIM ${NVIM_VERSION}" ]]; then
    return  # already at the pinned version
  fi
  local os arch
  case "$(uname -s)" in
    Linux)  os="linux" ;;
    Darwin) os="macos" ;;
    *) log "Unsupported OS for Neovim install"; return ;;
  esac
  case "$(uname -m)" in
    x86_64)        arch="x86_64" ;;
    aarch64|arm64) arch="arm64" ;;
    *) log "Unknown arch $(uname -m); skipping Neovim install"; return ;;
  esac
  local tarball="nvim-${os}-${arch}.tar.gz"
  log "Installing Neovim ${NVIM_VERSION} (${os}-${arch}) to ${NVIM_PREFIX}"
  local tmp; tmp="$(mktemp -d)"; TMPDIRS+=("$tmp")
  if curl -fsSL -o "$tmp/$tarball" \
      "https://github.com/neovim/neovim/releases/download/${NVIM_VERSION}/${tarball}"; then
    rm -rf "$NVIM_PREFIX"; mkdir -p "$NVIM_PREFIX"
    tar -xzf "$tmp/$tarball" -C "$NVIM_PREFIX" --strip-components=1
    if [[ "$os" == "macos" ]]; then
      # Clear the Gatekeeper quarantine flag on the freshly-downloaded binary.
      xattr -r -d com.apple.quarantine "$NVIM_PREFIX" 2>/dev/null || true
    fi
    mkdir -p "$HOME/.local/bin"
    ln -sf "$NVIM_PREFIX/bin/nvim" "$HOME/.local/bin/nvim"
  else
    log "Neovim download failed; skipping"
  fi
}

# mise: polyglot runtime version manager (node, python, terraform, …). Installed
# user-space to ~/.local/bin; macOS gets it from the Brewfile instead.
install_mise() {
  command -v mise >/dev/null 2>&1 && return
  [[ -x "$HOME/.local/bin/mise" ]] && return
  [[ "$(uname -s)" == "Darwin" ]] && return   # provided by the Brewfile
  log "Installing mise to ~/.local/bin"
  curl -fsSL https://mise.run | sh
}

# Claude Code — native installer (self-contained binary in ~/.local/bin, no Node
# dependency, self-updating). Belongs on every box including WSL.
install_claude_code() {
  command -v claude >/dev/null 2>&1 && return
  [[ -x "$HOME/.local/bin/claude" ]] && return
  log "Installing Claude Code"
  curl -fsSL https://claude.ai/install.sh | bash
}

# Sono monospace font. Not on Homebrew or in distro repos, so fetch the static
# weights from the source repo. macOS → ~/Library/Fonts; Linux desktop → XDG
# fonts dir. (WSL is skipped — its terminal and fonts live on Windows.)
install_fonts() {
  local dest
  case "$(uname -s)" in
    Darwin) dest="$HOME/Library/Fonts" ;;
    Linux)
      command -v fc-cache >/dev/null 2>&1 || { log "fontconfig missing; skipping fonts"; return; }
      dest="$FONTS_DIR/Sono" ;;
    *) return ;;
  esac
  [[ -e "$dest/Sono-Regular.ttf" ]] && return   # already installed
  log "Installing Sono font to $dest"
  mkdir -p "$dest"
  local w
  for w in ExtraLight Light Regular Medium SemiBold Bold ExtraBold; do
    curl -fsSL -o "$dest/Sono-$w.ttf" "$SONO_BASE/Sono-$w.ttf" || log "  (failed: Sono-$w)"
  done
  [[ "$(uname -s)" == "Linux" ]] && fc-cache -f "$FONTS_DIR" >/dev/null 2>&1
}

# git-delta: syntax-highlighting pager for git diffs. apt/brew provide it; not in
# Rocky/EPEL, so there we drop a pinned prebuilt binary into ~/.local/bin.
install_delta() {
  command -v delta >/dev/null 2>&1 && return
  [[ -x "$HOME/.local/bin/delta" ]] && return
  [[ "$(uname -s)" == "Darwin" ]] && return   # Brewfile provides it
  local arch
  case "$(uname -m)" in
    x86_64)        arch="x86_64-unknown-linux-gnu" ;;
    aarch64|arm64) arch="aarch64-unknown-linux-gnu" ;;
    *) log "Unknown arch $(uname -m); skipping delta"; return ;;
  esac
  local pkg="delta-${DELTA_VERSION}-${arch}"
  log "Installing git-delta ${DELTA_VERSION} to ~/.local/bin"
  local tmp; tmp="$(mktemp -d)"; TMPDIRS+=("$tmp")
  if curl -fsSL -o "$tmp/delta.tar.gz" \
      "https://github.com/dandavison/delta/releases/download/${DELTA_VERSION}/${pkg}.tar.gz"; then
    tar -xzf "$tmp/delta.tar.gz" -C "$tmp"
    mkdir -p "$HOME/.local/bin"
    install -m 0755 "$tmp/$pkg/delta" "$HOME/.local/bin/delta"
  else
    log "delta download failed; skipping"
  fi
}

# sqlcmd (go-sqlcmd): Microsoft's modern single-binary SQL Server CLI — no ODBC
# stack, no MS repo, no EULA gate (MIT-licensed). Chosen over classic
# mssql-tools18 because we don't need bcp or AD-integrated (Kerberos) auth; the
# two can coexist later if that changes (classic lives in /opt/mssql-tools18).
# macOS gets it from the Brewfile; Linux drops the pinned release binary into
# ~/.local/bin (same pattern as delta).
install_sqlcmd() {
  command -v sqlcmd >/dev/null 2>&1 && return
  [[ -x "$HOME/.local/bin/sqlcmd" ]] && return
  [[ "$(uname -s)" == "Darwin" ]] && return   # Brewfile provides it
  local arch
  case "$(uname -m)" in
    x86_64)        arch="amd64" ;;   # release assets use Go arch names
    aarch64|arm64) arch="arm64" ;;
    *) log "Unknown arch $(uname -m); skipping sqlcmd"; return ;;
  esac
  command -v bzip2 >/dev/null 2>&1 || { log "bzip2 missing; skipping sqlcmd"; return; }
  log "Installing sqlcmd (go-sqlcmd) ${SQLCMD_VERSION} to ~/.local/bin"
  local tmp; tmp="$(mktemp -d)"; TMPDIRS+=("$tmp")
  if curl -fsSL -o "$tmp/sqlcmd.tar.bz2" \
      "https://github.com/microsoft/go-sqlcmd/releases/download/${SQLCMD_VERSION}/sqlcmd-linux-${arch}.tar.bz2"; then
    tar -xjf "$tmp/sqlcmd.tar.bz2" -C "$tmp"
    if [[ -f "$tmp/sqlcmd" ]]; then
      mkdir -p "$HOME/.local/bin"
      install -m 0755 "$tmp/sqlcmd" "$HOME/.local/bin/sqlcmd"
    else
      log "sqlcmd binary not found in the archive; skipping"
    fi
  else
    log "sqlcmd download failed; skipping"
  fi
}

# AWS CLI v2: installed user-space via AWS's official bundled installer on Linux
# (macOS gets it from the Brewfile). Tracks latest v2 — same as `brew "awscli"` —
# so both platforms stay on the current major version rather than the distro v1.
install_awscli() {
  command -v aws >/dev/null 2>&1 && return
  [[ -x "$HOME/.local/bin/aws" ]] && return
  [[ "$(uname -s)" == "Darwin" ]] && return   # provided by the Brewfile
  local arch
  case "$(uname -m)" in
    x86_64)        arch="x86_64" ;;
    aarch64|arm64) arch="aarch64" ;;
    *) log "Unknown arch $(uname -m); skipping AWS CLI"; return ;;
  esac
  command -v unzip >/dev/null 2>&1 || { log "unzip missing; skipping AWS CLI"; return; }
  log "Installing AWS CLI v2 (${arch}) to ~/.local/aws-cli"
  local tmp; tmp="$(mktemp -d)"; TMPDIRS+=("$tmp")
  if curl -fsSL -o "$tmp/awscliv2.zip" \
      "https://awscli.amazonaws.com/awscli-exe-linux-${arch}.zip"; then
    unzip -q "$tmp/awscliv2.zip" -d "$tmp"
    mkdir -p "$HOME/.local/bin"
    # --update lets a re-run replace a prior install instead of erroring; the
    # early returns above already short-circuit the normal "already installed"
    # case, so this only matters for a partial/corrupted prior install.
    if [[ -d "$HOME/.local/aws-cli" ]]; then
      "$tmp/aws/install" --update --install-dir "$HOME/.local/aws-cli" --bin-dir "$HOME/.local/bin"
    else
      "$tmp/aws/install" --install-dir "$HOME/.local/aws-cli" --bin-dir "$HOME/.local/bin"
    fi
  else
    log "AWS CLI download failed; skipping"
  fi
}

# ripsecrets: the pre-commit secret scanner (see .githooks/pre-commit). brew has
# it; apt/dnf don't, so Linux gets the pinned prebuilt release binary. Releases
# only ship x86_64 for Linux — other arches skip (the hook warns, not blocks).
install_ripsecrets() {
  command -v ripsecrets >/dev/null 2>&1 && return
  [[ -x "$HOME/.local/bin/ripsecrets" ]] && return
  [[ "$(uname -s)" == "Darwin" ]] && return   # Brewfile provides it
  if [[ "$(uname -m)" != "x86_64" ]]; then
    log "No ripsecrets release binary for $(uname -m); skipping (the hook will warn)"
    return
  fi
  local pkg="ripsecrets-${RIPSECRETS_VERSION}-x86_64-unknown-linux-gnu"
  log "Installing ripsecrets ${RIPSECRETS_VERSION} to ~/.local/bin"
  local tmp; tmp="$(mktemp -d)"; TMPDIRS+=("$tmp")
  if curl -fsSL -o "$tmp/ripsecrets.tar.gz" \
      "https://github.com/sirwart/ripsecrets/releases/download/v${RIPSECRETS_VERSION}/${pkg}.tar.gz"; then
    tar -xzf "$tmp/ripsecrets.tar.gz" -C "$tmp"
    local bin
    bin="$(find "$tmp" -name ripsecrets -type f | head -1)"
    if [[ -n "$bin" ]]; then
      mkdir -p "$HOME/.local/bin"
      install -m 0755 "$bin" "$HOME/.local/bin/ripsecrets"
    else
      log "ripsecrets binary not found in the archive; skipping"
    fi
  else
    log "ripsecrets download failed; skipping"
  fi
}

# gitleaks: on-demand full-history secret audits (`gitleaks git .`) — the
# complement to ripsecrets' staged-diff hook scan (which can't see already-
# committed history). brew has it; Linux gets the pinned release binary.
install_gitleaks() {
  command -v gitleaks >/dev/null 2>&1 && return
  [[ -x "$HOME/.local/bin/gitleaks" ]] && return
  [[ "$(uname -s)" == "Darwin" ]] && return   # Brewfile provides it
  local arch
  case "$(uname -m)" in
    x86_64)        arch="x64" ;;
    aarch64|arm64) arch="arm64" ;;
    *) log "Unknown arch $(uname -m); skipping gitleaks"; return ;;
  esac
  log "Installing gitleaks ${GITLEAKS_VERSION} to ~/.local/bin"
  local tmp; tmp="$(mktemp -d)"; TMPDIRS+=("$tmp")
  if curl -fsSL -o "$tmp/gitleaks.tar.gz" \
      "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_${arch}.tar.gz"; then
    tar -xzf "$tmp/gitleaks.tar.gz" -C "$tmp" gitleaks
    mkdir -p "$HOME/.local/bin"
    install -m 0755 "$tmp/gitleaks" "$HOME/.local/bin/gitleaks"
  else
    log "gitleaks download failed; skipping"
  fi
}

# uv: installs Python command-line tools, each into its own environment with an
# interpreter uv fetches for it, so nothing depends on which python3 the OS
# ships (see install_sqlfluff). brew has it; Linux gets the pinned release
# binary together with its companion `uvx`.
install_uv() {
  command -v uv >/dev/null 2>&1 && return
  [[ -x "$HOME/.local/bin/uv" ]] && return
  [[ "$(uname -s)" == "Darwin" ]] && return   # Brewfile provides it
  local arch
  case "$(uname -m)" in
    x86_64)        arch="x86_64-unknown-linux-gnu" ;;
    aarch64|arm64) arch="aarch64-unknown-linux-gnu" ;;
    *) log "Unknown arch $(uname -m); skipping uv"; return ;;
  esac
  local pkg="uv-${arch}"
  log "Installing uv ${UV_VERSION} to ~/.local/bin"
  local tmp; tmp="$(mktemp -d)"; TMPDIRS+=("$tmp")
  if curl -fsSL -o "$tmp/uv.tar.gz" \
      "https://github.com/astral-sh/uv/releases/download/${UV_VERSION}/${pkg}.tar.gz"; then
    tar -xzf "$tmp/uv.tar.gz" -C "$tmp"
    mkdir -p "$HOME/.local/bin"
    install -m 0755 "$tmp/$pkg/uv" "$tmp/$pkg/uvx" "$HOME/.local/bin/"
  else
    log "uv download failed; skipping"
  fi
}

# Print the path to uv; fail, printing nothing, when it is not installed.
# Checks ~/.local/bin as well as PATH, because bootstrap may be running without
# ~/.local/bin on PATH (see install_starship).
uv_path() {
  command -v uv 2>/dev/null && return
  [[ -x "$HOME/.local/bin/uv" ]] || return 1
  printf '%s\n' "$HOME/.local/bin/uv"
}

# Rich: renders Markdown for `less` (see common/.config/less/lessfilter.sh). It
# is a Python library, not a binary, so it gets its own small virtualenv: user-
# space, the same pinned version on every machine, and independent of what each
# OS happens to package (apt has python3-rich; macOS has nothing). uv builds the
# virtualenv and picks its interpreter, so the OS's python3 is not involved. It
# cannot be a `uv tool` like SQLFluff below: those must ship a command, and
# Rich ships none. Without it `less notes.md` simply shows highlighted source.
# To move the pin, change RICH_VERSION and re-run bootstrap.
install_rich() {
  local py="$RICH_VENV/bin/python"
  if [[ "$("$py" -c 'import importlib.metadata as m; print(m.version("rich"))' 2>/dev/null)" == "$RICH_VERSION" ]]; then
    return  # already at the pinned version
  fi
  local uv_bin
  uv_bin="$(uv_path)" || { log "uv missing; skipping Rich"; return; }
  log "Installing Rich ${RICH_VERSION} to ${RICH_VENV}"
  # --clear rebuilds from scratch, so a virtualenv left pointing at a Python
  # that has since been replaced is repaired rather than reused.
  "$uv_bin" venv --quiet --clear "$RICH_VENV" || { log "uv venv failed; skipping Rich"; return; }
  "$uv_bin" pip install --quiet --python "$py" "rich==${RICH_VERSION}" \
    || log "Rich install failed; skipping"
}

# SQLFluff: SQL linter and formatter, the same pinned version for the shell and
# for Neovim (conform.nvim formats the changed lines of a SQL file with it on
# save — see conform.lua). uv installs it into its own environment and links
# `sqlfluff` into ~/.local/bin, along with `diff-quality` (the changed-lines-only
# lint report) from the diff-cover package SQLFluff depends on. Unlike Rich it
# can be a uv tool because it ships a command; Rich is only a library.
#
# Which SQL dialect a machine defaults to is config, not install: PostgreSQL in
# common/.config/sqlfluff/.sqlfluff, overridden to T-SQL on WSL by the
# pyproject.toml the wsl/ layer links beside it.
# To move the pin, change SQLFLUFF_VERSION and re-run bootstrap.
install_sqlfluff() {
  local uv_bin
  uv_bin="$(uv_path)" || { log "uv missing; skipping SQLFluff"; return; }
  # `uv tool list` names each tool as "<name> v<version>".
  "$uv_bin" tool list 2>/dev/null | grep -qxF "sqlfluff v${SQLFLUFF_VERSION}" && return
  log "Installing SQLFluff ${SQLFLUFF_VERSION} with uv"
  # --force replaces another version, and a `sqlfluff` that reached ~/.local/bin
  # some other way.
  "$uv_bin" tool install --quiet --force "sqlfluff==${SQLFLUFF_VERSION}" \
      --with-executables-from diff-cover \
    || log "SQLFluff install failed; skipping"
}

# Azure CLI (`az`): for the Azure DevOps work on the WSL machine, so main() calls
# this there and nowhere else. Installed from PyPI with uv, like SQLFluff, in
# place of Microsoft's apt repository: user-space, pinned, no sudo.
# To move the pin, change AZURE_CLI_VERSION and re-run bootstrap.
install_azure_cli() {
  local uv_bin
  uv_bin="$(uv_path)" || { log "uv missing; skipping the Azure CLI"; return; }
  "$uv_bin" tool list 2>/dev/null | grep -qxF "azure-cli v${AZURE_CLI_VERSION}" && return
  log "Installing the Azure CLI ${AZURE_CLI_VERSION} with uv"
  "$uv_bin" tool install --quiet --force "azure-cli==${AZURE_CLI_VERSION}" \
    || log "Azure CLI install failed; skipping"
}

# Ruby's global gems: the tools an editor needs beside the language itself.
#   rubocop    linter + formatter (conform.nvim runs it on save)
#   ruby-lsp   language server (Neovim starts it from PATH — see lsp.lua)
# Ruby itself — with RubyGems, Bundler, irb and rake — comes from mise
# (common/.config/mise/config.toml). These gems have to be installed INTO that
# Ruby, by that Ruby, so they are neither mise tools nor mason packages. Like
# mason's tools they float to the latest release.
#
# Why here and not a mise hook: mise's default-gems file is deprecated, and a
# tool `postinstall` that fails is never retried, leaving Ruby without its gems.
# This step simply runs again on the next bootstrap.
#
#   $1  path to the mise binary
install_ruby_gems() {
  local mise_bin="$1"
  "$mise_bin" which ruby >/dev/null 2>&1 || return 0   # no mise-managed Ruby here
  # Already there? Then say nothing, like the other installers.
  # shellcheck disable=SC2016  # the single-quoted text is Ruby, not shell
  "$mise_bin" exec ruby -- ruby -e 'exit ARGV.all? { |g| Gem::Specification.find_all_by_name(g).any? }' \
    "${RUBY_GEMS[@]}" 2>/dev/null && return 0
  log "Installing Ruby gems: ${RUBY_GEMS[*]}"
  # mise's own directory must be on PATH for this: every Ruby it installs
  # carries a RubyGems plugin that calls `mise` BY NAME after a gem install, and
  # bootstrap may be running without ~/.local/bin on PATH (see install_starship).
  # Without it, `gem install` dies with "No such file or directory - mise".
  PATH="${mise_bin%/*}:$PATH" "$mise_bin" exec ruby -- \
    gem install --conservative --no-document "${RUBY_GEMS[@]}" \
    || log "Ruby gem install failed; re-run bootstrap to retry"
}

# Wait briefly for the local PostgreSQL server to accept connections — it may
# still be starting right after `systemctl enable --now` / `brew services start`.
pg_wait_ready() {
  local pg_isready="${1:-pg_isready}"
  for _ in 1 2 3 4 5; do
    "$pg_isready" -q 2>/dev/null && return 0
    sleep 1
  done
  return 1
}

# PostgreSQL local server. The PACKAGES come from the OS package lists; this
# handles the once-per-machine setup, idempotently:
#   Rocky:  postgresql-setup --initdb (guarded) + enable the systemd unit
#   Ubuntu: cluster/service handled by apt's postinst; nothing to do here
#   macOS:  brew services start (the formula initdb's on install)
# Then, everywhere: make a bare `psql` work for whoever ran bootstrap. psql's
# defaults are user=<you>, dbname=<you>, and the stock pg_hba.conf is
# peer/ident — so we create that role (with CREATEDB) and database on BOTH
# Linux distros. On macOS brew's initdb already made the login user the
# superuser, so only the database is missing.
setup_postgresql() {
  local pguser; pguser="$(id -un)"   # the user running bootstrap ($USER may be unset)
  case "$(uname -s)" in
    Darwin)
      command -v brew >/dev/null 2>&1 || return 0
      local pgbin; pgbin="$(brew --prefix)/opt/postgresql@16/bin"
      [[ -x "$pgbin/psql" ]] || return 0
      if ! brew services list 2>/dev/null | grep -qE '^postgresql@16\s+started'; then
        log "Starting postgresql@16 via brew services"
        brew services start postgresql@16 || true
      fi
      pg_wait_ready "$pgbin/pg_isready" \
        || { log "PostgreSQL not accepting connections yet; re-run bootstrap for the $pguser database"; return 0; }
      # A server answered — but is it OURS? brew's initdb uses trust auth for
      # local connections, so an auth failure here means psql reached some
      # OTHER cluster: typically Postgres.app / a container / a stale data dir
      # in $(brew --prefix)/var owning port 5432. Explain and continue rather
      # than let set -e kill the whole bootstrap.
      if ! "$pgbin/psql" -d postgres -tAc "SELECT 1" >/dev/null 2>&1; then
        log "Can't connect to the PostgreSQL answering on port 5432 as $pguser."
        log "A different install likely owns the port (Postgres.app? stale cluster"
        log "under \$(brew --prefix)/var?). Stop/remove it, then re-run bootstrap."
        return 0
      fi
      if ! "$pgbin/psql" -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname='$pguser'" | grep -q 1; then
        log "Creating database $pguser"
        "$pgbin/createdb" "$pguser"
      fi
      ;;
    Linux)
      # Cluster + service: only dnf boxes need this (postgresql-setup is a
      # dnf-world tool; Debian/Ubuntu's apt postinst already did both).
      if command -v postgresql-setup >/dev/null 2>&1; then
        # PG_VERSION lives in a 700 postgres-owned dir, so test it as root.
        if ! sudo test -f /var/lib/pgsql/data/PG_VERSION; then
          log "Initializing the PostgreSQL data directory"
          sudo postgresql-setup --initdb
        fi
        if ! systemctl is-enabled --quiet postgresql 2>/dev/null; then
          log "Enabling postgresql.service"
          sudo systemctl enable --now postgresql || true
        fi
      fi
      # Role + database: both distros. (This must NOT hide behind the
      # postgresql-setup check above — on Ubuntu that tool doesn't exist, but
      # the role/db still have to be created.)
      command -v psql >/dev/null 2>&1 || return 0   # postgres not installed
      pg_wait_ready \
        || { log "PostgreSQL not accepting connections yet; re-run bootstrap for the $pguser role/db"; return 0; }
      # Same defensive probe as on macOS: don't let a foreign/misconfigured
      # cluster on port 5432 abort the whole bootstrap via set -e.
      if ! sudo -u postgres psql -tAc "SELECT 1" >/dev/null 2>&1; then
        log "Can't connect to PostgreSQL as the postgres superuser; skipping role/db setup."
        return 0
      fi
      if ! sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname='$pguser'" | grep -q 1; then
        log "Creating PostgreSQL role $pguser (CREATEDB)"
        sudo -u postgres createuser --createdb "$pguser"
      fi
      if ! sudo -u postgres psql -tAc "SELECT 1 FROM pg_database WHERE datname='$pguser'" | grep -q 1; then
        log "Creating database $pguser"
        sudo -u postgres createdb -O "$pguser" "$pguser"
      fi
      ;;
  esac
}

# antidote: cloned to XDG_DATA_HOME on every OS for a uniform path.
install_antidote() {
  [[ -d "$ANTIDOTE_DIR" ]] && return
  log "Installing antidote (zsh plugin manager)"
  git clone --depth=1 https://github.com/mattmc3/antidote.git "$ANTIDOTE_DIR"
}

# Layers overlay one another: common/ holds what every machine shares, and each
# target layer (linux/, macos/, wsl/) adds files to the SAME directories — e.g.
# ~/.config/zsh/conf.d gets fragments from common/ plus the OS layers. Stow
# links such a shared directory entry by entry, and folds a directory that only
# one layer fills into a single symlink.
stow_layers() {
  if ! command -v stow >/dev/null 2>&1; then
    log "stow not installed; skipping linking (install it and re-run)"
    return
  fi
  # Two passes, each over ALL the layers at once so Stow plans the overlay as a
  # whole (and changes nothing if it finds a conflict).
  #
  #  1. Plain stow links whatever is new. It also UNFOLDS: when a layer starts
  #     adding files to a directory that Stow had folded into one symlink for
  #     another layer, it swaps the symlink for a real directory and links the
  #     entries individually.
  #  2. --restow (-R) then prunes links to files a layer no longer has, so
  #     re-runs converge on deletions, not just additions.
  #
  # --restow alone cannot do step 1. Stow (2.4.1) aborts on such a folded
  # directory with "unstow_contents() called with invalid target", before
  # changing anything: its unstow phase has already scheduled the symlink for
  # removal when the next layer's directory of the same name comes up.
  log "Stowing layers: $*"
  stow --verbose --target "$HOME" "$@"
  stow --restow --verbose --target "$HOME" "$@"
}

# Neovim plugins: check every plugin out at the commit pinned in lazy-lock.json.
#
# lazy.nvim reads the lockfile only when it installs a MISSING plugin or on an
# explicit restore — it never moves an already-installed plugin by itself — and
# after any install it REWRITES the lockfile from whatever is checked out. So a
# machine that pulls newer pins and skips this step keeps its old plugins, then
# overwrites the new pins with them the next time a plugin is added (a spurious
# lazy-lock.json diff that also blocks the next pull).
#
# A bare `nvim --headless "+Lazy! restore" +qa` is NOT enough, for the same
# reason: if any plugin is missing (one was added upstream; or lazy.nvim itself,
# which init.lua clones at its `stable` branch on a fresh machine), nvim installs
# it during startup and rewrites the lockfile from the stale plugins BEFORE the
# restore command reads it — so the restore sees the rolled-back pins and does
# nothing. Hence two runs, with the real pins put back in between. This function
# never changes lazy-lock.json: whatever nvim writes, the saved copy goes back.
#
# To CHANGE the pins, run :Lazy update on one machine and commit the lockfile;
# every other machine just pulls and re-runs bootstrap.
restore_nvim_plugins() {
  local nvim_bin
  nvim_bin="$(command -v nvim 2>/dev/null || true)"
  [[ -z "$nvim_bin" && -x "$HOME/.local/bin/nvim" ]] && nvim_bin="$HOME/.local/bin/nvim"
  [[ -n "$nvim_bin" ]] || return 0
  # The lockfile where nvim reads it — a Stow symlink into this repo.
  local lock="${XDG_CONFIG_HOME:-$HOME/.config}/nvim/lazy-lock.json"
  [[ -f "$lock" ]] || return 0   # config not linked (no stow?) — nothing to pin to

  # The pins are whatever is ON DISK. If that differs from what's committed, say
  # so rather than silently pinning to it — or discarding a deliberate update.
  local repo_lock="common/.config/nvim/lazy-lock.json"
  if [[ -n "$(git -C "$DOTFILES" status --porcelain -- "$repo_lock" 2>/dev/null)" ]]; then
    log "NOTE: $repo_lock has uncommitted changes; plugins will be restored to THAT version."
    log "  Not a deliberate :Lazy update? Run:  git restore $repo_lock  and re-run bootstrap."
  fi

  log "Restoring Neovim plugins to the commits pinned in lazy-lock.json"
  local tmp; tmp="$(mktemp -d)"; TMPDIRS+=("$tmp")
  local pins="$tmp/lazy-lock.json"
  cp "$lock" "$pins"
  # Run 1: just start nvim, which installs anything missing at its pinned commit
  # (and then clobbers the lockfile, as described above).
  "$nvim_bin" --headless +qa || true
  cp "$pins" "$lock"
  # Run 2: nothing is missing now, so lazy reads the real pins and moves every
  # already-installed plugin to them.
  "$nvim_bin" --headless "+Lazy! restore" +qa \
    || log "Lazy restore failed; open nvim and run :Lazy restore"
  # A plugin that could not be moved (offline, a failed fetch) gets its stale
  # commit written into the lockfile. Keep the pins; the machine is just behind.
  if ! cmp -s "$pins" "$lock"; then
    cp "$pins" "$lock"
    log "Some plugins are NOT at their pinned commits yet (offline?). lazy-lock.json"
    log "  was left untouched; re-run bootstrap to try again."
  fi
}

main() {
  set -euo pipefail
  cd "$DOTFILES"
  trap cleanup EXIT

  # Enable this repo's ShellCheck pre-commit hook (see .githooks/).
  git config core.hooksPath .githooks 2>/dev/null || true

  case "$(uname -s)" in
    Darwin)
      install_macos_packages
      install_neovim
      install_rich
      install_sqlfluff
      install_antidote
      install_fonts
      install_claude_code
      stow_layers common macos
      ;;
    Linux)
      install_linux_packages
      install_neovim
      install_starship
      install_antidote
      install_mise
      install_delta
      install_awscli
      install_sqlcmd
      install_ripsecrets
      install_gitleaks
      install_uv
      install_rich
      install_sqlfluff
      install_claude_code
      if is_wsl; then
        install_azure_cli           # work tooling: the WSL machine only
        stow_layers common linux wsl
      else
        install_fonts               # Linux desktop only (WSL fonts live on Windows)
        stow_layers common linux
        # Opt-in, machine-specific provisioning kept out of this unattended flow
        # (see scripts/): setup-nvidia-rocky.sh (proprietary GPU driver, reboots),
        # disable-iscsi-offload-rocky.sh (silence cnic/bnx2i driver warnings).
      fi
      ;;
    *)
      die "Unsupported OS: $(uname -s)"
      ;;
  esac

  # One-time local PostgreSQL server setup (packages came from the lists above).
  setup_postgresql

  # Install language runtimes declared in the (now-stowed) mise global config.
  local mise_bin
  mise_bin="$(command -v mise 2>/dev/null || true)"
  [[ -z "${mise_bin:-}" && -x "$HOME/.local/bin/mise" ]] && mise_bin="$HOME/.local/bin/mise"
  if [[ -n "${mise_bin:-}" ]]; then
    log "Installing language runtimes via mise (node, ruby, …)"
    "$mise_bin" install || true
    install_ruby_gems "$mise_bin"
  fi

  # Bring Neovim's plugins to the lockfile's pins (config is stowed by now).
  restore_nvim_plugins

  # Build bat's theme cache so the tracked kanagawa theme is available.
  local bat_bin
  bat_bin="$(command -v bat 2>/dev/null || command -v batcat 2>/dev/null || true)"
  [[ -n "${bat_bin:-}" ]] && "$bat_bin" cache --build >/dev/null 2>&1

  # Nudge to make zsh the login shell (skipped if already zsh).
  if command -v zsh >/dev/null 2>&1 && [[ "${SHELL:-}" != *zsh ]]; then
    log "To make zsh your login shell:  chsh -s \"\$(command -v zsh)\""
  fi

  log "Done. Open a new zsh shell to load the config."
}

# Run only when executed directly, not when sourced (e.g. by the Bats tests).
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main "$@"
fi
