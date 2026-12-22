# dotfiles

Personal, cross-platform dotfiles managed with **[GNU Stow](https://www.gnu.org/software/stow/)**
and organized around the **[XDG Base Directory](https://specifications.freedesktop.org/basedir-spec/latest/)**
specification. One repository for three environments:

- **Rocky Linux** — desktop
- **macOS** (Apple Silicon) — laptop
- **Ubuntu on WSL2** — Windows work machine

## Goals

- **Simple and transparent.** Files symlinked into place by Stow — no
  framework, everything is easily greppable and inspectable.
- **One repo, per-OS layers.** Shared config in `common/`; OS-specific in `linux/`, 
  `macos/`, and `wsl/`. You link the layers your machine needs.
- **XDG-clean `$HOME`.** Config under `~/.config`, data under `~/.local/share`,
  state under `~/.local/state`, cache under `~/.cache`.
- **No secrets in the repo.** Anything secret or machine-specific lives in 
  untracked local files that never get committed (see [Secrets](#secrets)).
- **Reproducible bootstrap.** One script installs packages and links configs on
  a fresh machine.

## Layout

```
dotfiles/
├── bootstrap.sh          # detect OS/distro/WSL → install packages → stow layers
├── packages/             # what to install, per package manager
│   ├── Brewfile          #   macOS        (brew bundle)
│   ├── apt.txt           #   Debian/Ubuntu (apt — used by WSL)
│   └── dnf.txt           #   Rocky Linux  (dnf)
├── common/               # Stow layer: config shared by every machine
├── linux/                # Stow layer: all Linux (Rocky desktop + WSL)
├── macos/                # Stow layer: macOS only
└── wsl/                  # Stow layer: WSL-only extras
```

Each Stow *layer* mirrors the structure of `$HOME`. For example,
`common/.config/zsh/.zshrc` becomes a symlink at `~/.config/zsh/.zshrc`.

## Install

```bash
git clone <this-repo> ~/dotfiles
cd ~/dotfiles
./bootstrap.sh
```

`bootstrap.sh` detects the OS (and, on Linux, the package manager and whether
it's running under WSL), installs the listed packages **plus pinned prebuilt
tools** (Neovim, Starship, mise, git-delta) and the Nerd Font, then symlinks the
right layers with Stow and checks Neovim's plugins out at the commits pinned in
`lazy-lock.json`. It's re-runnable — each step is guarded, and Stow uses
`--restow`.

**Re-run it after every `git pull`.** That is what applies the changes to the
machine: Stow links any files a layer gained, and the plugin restore moves
Neovim's plugins to the new pins (see [Neovim plugin pins](#neovim-plugin-pins)).

To link by hand instead:

| Machine              | Command                          |
| -------------------- | -------------------------------- |
| Rocky Linux desktop  | `stow -t ~ common linux`         |
| macOS                | `stow -t ~ common macos`         |
| Ubuntu on WSL2       | `stow -t ~ common linux wsl`     |

## What's configured

| Area | Tools | Highlights |
| ---- | ----- | ---------- |
| **Shell** | zsh, Starship, antidote | XDG-relocated `ZDOTDIR`, numbered `conf.d/` fragments, plugins (autosuggestions, syntax-highlighting, completions) |
| **Editor** | Neovim (pinned **0.11.7**) | lazy.nvim; LSP via mason + lspconfig (lua_ls, TypeScript) and ruby-lsp; blink.cmp completion; Treesitter; Telescope; kanagawa colorscheme |
| **Runtimes** | mise | tool versions declared in `~/.config/mise/config.toml` (Node and Ruby today); also the per-project version manager |
| **Terminals** | Alacritty, kitty, WezTerm, Windows Terminal | all themed with the **SeaShells** palette |
| **Pager / diff** | bat, git-delta, Rich, jq | `less FILE.md` shows rendered Markdown and `less FILE.json` indented JSON; syntax highlighting in `less`, `man`, and `git diff/show` — kanagawa theme matching Neovim |
| **SQL** | SQLFluff (pinned) | lint and format from the shell; Neovim formats changed lines on save; PostgreSQL by default, T-SQL on WSL |
| **Font** | OpenDyslexic Nerd Font | installed per-OS, selected in each terminal |

**How things get installed.** Packaged tools come from each OS's list under
`packages/`. Tools that aren't reliably packaged — **Neovim, Starship, mise,
git-delta** — are installed as **pinned prebuilt binaries** into `~/.local/bin`
(user-space, no sudo), so every machine runs the same version. The **AWS CLI
(v2)** follows the same user-space approach — Homebrew on macOS, AWS's official
v2 installer into `~/.local/bin` on Linux — so no machine falls back to the
distro's older v1.

**Markdown in `less`.** `less notes.md` shows the document rendered — headings,
lists, tables, highlighted code — instead of its source. `less` itself can't
render anything; it runs every file argument through
`~/.config/less/lessfilter.sh` first (the `LESSOPEN` hook), which sends Markdown
to [Rich](https://github.com/Textualize/rich) and everything else to bat. Rich is
a Python library, so bootstrap has [uv](https://docs.astral.sh/uv/) build it a
virtualenv of its own (`~/.local/share/rich-venv`) with a pinned copy — the same
version on every machine, whatever Python and packages the OS has. Worth knowing:

- Only file arguments are rendered. Piped input (`cmd | less`, `git`, `man`) is
  left alone.
- `less -L notes.md` skips the filter and shows the source.
- The text is wrapped to the terminal's width when the file is opened; resizing
  the window afterwards does not re-wrap it.
- On a machine where the virtualenv is missing, Markdown falls back to bat's
  highlighted source.

**JSON in `less` and Neovim.** `less data.json` shows the document indented and
coloured however the file lays it out, so a minified API response is readable.
The same filter does it: [jq](https://github.com/jqlang/jq) re-indents, bat
colours. In Neovim, `<leader>tj` (`:JsonPretty`) swaps the buffer for a
read-only view laid out the same way; press it again, or `q`, to go back.
Neither changes the file — to reformat the file itself, use `<leader>f` in
Neovim (prettier). Worth knowing:

- What you see is jq's reading of the document, not its bytes: an escape such
  as `\u00e9` appears as the character, a number may be respelled (`1e3` as
  `1E+3`), and where a key is repeated only its last value is shown. `less -L`
  shows the source.
- A file jq cannot parse — JSON with comments, such as `tsconfig.json`, or one
  with a syntax error — appears in `less` as highlighted source. In Neovim the
  command reports where jq stopped.
- `less` does this for `.json` files. The Neovim command works in any buffer,
  and on a selection: select the lines holding a JSON value — in a log, say —
  and press `<leader>tj`.
- A large file opens quickly — an 18 MB one in under a second — but reaches
  its end slowly: bat takes about twelve seconds to colour a file that size,
  and that is how long `G` waits.

**Ruby.** mise installs a pinned Ruby (the version is in
`~/.config/mise/config.toml`) as a prebuilt, signature-checked binary — no
compiler or `-dev` packages needed — and it brings RubyGems, Bundler, irb and
rake with it. mise is the version manager too, so there is no rbenv or rvm:

```sh
mise use ruby@3.4        # pin this project (writes mise.toml); installs if needed
mise ls ruby             # what is installed, and which one is active here
mise ls-remote ruby      # what could be installed
```

Bootstrap then adds two gems to that Ruby for the editor: **rubocop** (lint and
format; Neovim formats changed lines on save) and **ruby-lsp** (the language
server). They are gems rather than mason packages because each must run on the
Ruby it was installed into. Worth knowing:

- A Ruby pinned by a project starts without those two gems. Run
  `gem install rubocop ruby-lsp` once in that project to get the editor support.
- In a project whose `Gemfile.lock` lists rubocop, Neovim formats with
  `bundle exec rubocop`, so the project's version and plugins apply.
- Start Neovim from a shell where mise is active; that is how it finds
  `ruby-lsp`.
- Nothing lands in `$HOME`: Bundler's files go to the XDG directories (set in
  `.zshenv`) and irb's history to `~/.local/state/irb/` (set in
  `~/.config/irb/irbrc`).
- Gems with C extensions compile with the `gcc` and `make` from the package
  lists (Xcode's tools on macOS).

**Python tools.** Bootstrap installs these with uv, each pinned and in an
environment of its own with an interpreter uv picks, so none of them depends on
the OS's Python: Rich (above), SQLFluff, and — on WSL only — the Azure CLI. uv
itself is a pinned binary on Linux and comes from Homebrew on macOS. SQLFluff
and the Azure CLI are `uv tool`s, with their commands linked into
`~/.local/bin`; Rich ships no command, so uv builds it a plain virtualenv.

**SQL.** SQLFluff is on `PATH` as `sqlfluff`, with `diff-quality` beside it,
and Neovim runs that same copy to format the changed lines of a SQL file on
save. Worth knowing:

- The dialect is config, not install. `~/.config/sqlfluff/.sqlfluff` (from
  `common/`) sets PostgreSQL and switches off the rules that rewrite code rather
  than layout. On WSL a `pyproject.toml` beside it (from `wsl/`) overrides the
  dialect to T-SQL: SQLFluff reads every config file in that folder, and
  `pyproject.toml` takes precedence.
- A project in another dialect needs its own `.sqlfluff` holding one setting,
  `dialect = ...`. Where the team does not use SQLFluff, list that file in the
  project's `.git/info/exclude` rather than committing it.
- `diff-quality --violations sqlfluff --compare-branch origin/main` reports
  problems only on the lines a branch changed.
- SQLFluff is slow on large files: a second or two for a small one, tens of
  seconds past 20 KB. On save it gets ten seconds per changed hunk, after which
  the file is written as it stands. `<leader>f` formats SQL in the background
  instead and applies the result when it arrives.

> **Why Neovim is pinned to 0.11.7:** nvim-treesitter's frozen `master` branch is
> incompatible with Neovim 0.12's treesitter core (it breaks markdown
> highlighting). We'll un-pin once we migrate to nvim-treesitter's `main` branch.

## Organization

### Stow layers

Stow "packages" (aka *layers*) are directories whose contents get symlinked into `$HOME`,
package specific configs are symlinked only in their target environments.

**The rule: `common/` holds only what every machine uses unchanged.** Anything
that applies to one target goes in that target's layer — not behind an
`$OSTYPE` test in a shared file. Layers overlay one another, so a target adds
files to the same directories `common/` fills:

| Layer    | Stowed on           | Holds (today) |
| -------- | ------------------- | ------------- |
| `common/` | every machine      | everything shared |
| `linux/` | Rocky desktop, WSL  | `zsh/conf.d/60-linux.zsh` — `xdg-open`, GNU `ls` color flag |
| `macos/` | macOS               | `zsh/env.d/10-macos.zsh` — Homebrew, keg-only PostgreSQL on `PATH`; `zsh/conf.d/60-macos.zsh` — `open`, BSD `ls` color flag; `git/identity` |
| `wsl/`   | WSL (on top of `linux/`) | `zsh/conf.d/70-wsl.zsh` — an `open` that hands paths to Windows; `git/identity`; `sqlfluff/pyproject.toml` — T-SQL as the SQLFluff dialect |

Shared files stay free of per-OS branches by exposing a *drop-in directory*
instead: `.zshrc` sources `conf.d/*.zsh`, `.zshenv` sources `env.d/*.zsh`, and
git's config includes `identity`. A target layer contributes by stowing a file
there. (Checks for whether a *tool* is installed — `command -v bat` — are fine
in `common/`; they describe the machine, not the OS.)

Where two layers fill one directory, Stow links it entry by entry; a directory
only one layer fills is folded into a single symlink. All of a machine's layers
are passed to one `stow` call so it can plan that overlay as a whole.

### Package lists

Installation is separate from linking. Each package manager has its own list:

- **macOS** → `packages/Brewfile` (`brew bundle`)
- **Ubuntu/Debian (WSL)** → `packages/apt.txt`
- **Rocky** → `packages/dnf.txt`

### Neovim plugin pins

`common/.config/nvim/lazy-lock.json` pins every plugin to a commit, but
lazy.nvim does not *enforce* it. It reads the lockfile only when installing a
missing plugin or on an explicit `:Lazy restore`, and after any install or
update it **rewrites** the lockfile from whatever is checked out. A machine that
pulls newer pins without restoring keeps its old plugins — and the next time it
installs a plugin, writes those old commits back over the new pins.

So the routine is:

- **To update plugins:** `:Lazy update` on **one** machine, then commit
  `lazy-lock.json`.
- **Everywhere else:** `git pull`, then `./bootstrap.sh`.

Bootstrap's restore step is more than `nvim --headless "+Lazy! restore" +qa`,
because that one-liner fails in the common case: if the pull *added* a plugin,
nvim installs it during startup and rewrites the lockfile from the stale
plugins before the restore command ever reads it. So bootstrap saves the
lockfile, starts nvim once to install what's missing, puts the real pins back,
and only then restores. It never leaves `lazy-lock.json` changed.

If `git pull` refuses because `lazy-lock.json` has local changes you didn't make
on purpose, nvim was opened on that machine before bootstrap ran: `git restore`
the file, pull, and run bootstrap.

## Zsh configuration

Zsh reads up to **five** startup files, along two axes — *login vs. not* and
*interactive vs. not*:

| File          | Read for…                                            | When              |
| ------------- | ---------------------------------------------------- | ----------------- |
| `.zshenv`     | **every** invocation (scripts, cron, interactive…)   | 1st, always       |
| `.zprofile`   | **login** shells only                                | before `.zshrc`   |
| `.zshrc`      | **interactive** shells only                          | 3rd               |
| `.zlogin`     | **login** shells only                                | after `.zshrc`    |
| `.zlogout`    | **login** shells only                                | at logout         |

**Rules of thumb for what goes where:**

- **`.zshenv`** — *environment* that every shell (including scripts and
  GUI-launched programs) must see: `PATH`, the XDG variables, `ZDOTDIR`, and tool
  env like `EDITOR`. Keep it fast and side-effect-free.
- **`.zshrc`** — *interactive* experience: prompt, aliases, keybindings,
  completion, functions.
- **`.zprofile` / `.zlogin` / `.zlogout`** — login-only hooks; most setups don't
  need them. Reach for `.zprofile` only for "once per login" tasks (e.g. starting
  an agent).

Because zsh reads `.zshenv` from `$HOME` *before* `ZDOTDIR` is known, a tiny
`~/.zshenv` stub sets `ZDOTDIR="$XDG_CONFIG_HOME/zsh"` so every *other* zsh file
lives under `~/.config/zsh/` and `$HOME` stays clean.

### The `conf.d` pattern

Rather than one giant `.zshrc`, interactive config is split into numbered
fragments that are sourced in order:

```
~/.config/zsh/
├── .zshenv           # environment (XDG paths, PATH, tool env); sources env.d/
├── .zshrc            # sources everything in conf.d/
├── env.d/            # per-OS environment, only where a target layer stows one
│   └── 10-macos.zsh   #   macos/: Homebrew, keg-only PostgreSQL
├── conf.d/
│   ├── 00-options.zsh
│   ├── 10-history.zsh
│   ├── 20-prompt.zsh
│   ├── 30-completion.zsh
│   ├── 40-keybindings.zsh
│   ├── 50-aliases.zsh
│   ├── 60-linux.zsh   # linux/  — or 60-macos.zsh from macos/
│   ├── 70-wsl.zsh     # wsl/    — WSL only, overrides 60-linux.zsh
│   └── 90-local.zsh   # machine-local hook (loads last; secrets wiring lives here)
└── functions/         # autoloaded functions, one per file
```

The fragments come from more than one Stow layer, and the number sets
precedence: shared (`00`–`50`) → one OS (`60`) → WSL extras (`70`) →
machine-local (`90`). `env.d/` works the same way for `.zshenv`: it runs for
*every* zsh, before `~/.local/bin` is prepended to `PATH`, so nothing a target
adds can shadow the pinned prebuilt tools.

`.zshrc` is essentially just:

```zsh
for f in "$ZDOTDIR"/conf.d/*.zsh; do source "$f"; done
```

The numeric prefixes set load order without any plugin framework.

> **The `.d` convention:** the trailing `.d` in `conf.d` means **"directory"** —
> a directory of drop-in fragments that together make up one logical config.
> It's the same idea as `/etc/cron.d`, `/etc/profile.d`, and
> `/etc/systemd/system/*.d`. Add a file to add config; delete it to remove it.
> (It is *not* short for "daemon" — that's the trailing `d` in program names like
> `sshd`.)

### Zsh concepts used here

A few zsh-specific mechanisms appear throughout the config:

- **`$fpath`** — zsh's *function* search path (the analog of `$PATH` for
  executables). Autoloadable functions and completion definitions are found here;
  the `zsh-completions` plugin simply prepends to it.
- **`autoload -Uz name`** — lazily load a function from `$fpath` on first use.
  `-U` suppresses alias expansion in its body, `-z` forces zsh-style — the safe,
  standard flags. Used for `compinit`.
- **`compinit`** — initializes the completion system by scanning `$fpath`, and
  caches an index under `$XDG_CACHE_HOME`. It must run *after* anything that
  extends `$fpath`, which is why `.zshrc` loads antidote before
  `conf.d/30-completion.zsh`.
- **`zle` / widgets** — the Zsh Line Editor and its key-bound commands.
  `bindkey -e` selects emacs-style widgets; `zsh-syntax-highlighting` hooks zle
  and so must load last.
- **`setopt`** — toggles named shell options (`AUTO_CD`, `SHARE_HISTORY`, …).
- **`zstyle`** — zsh's hierarchical config database, used to tune completion
  (e.g. `zstyle ':completion:*' menu select`).
- **Glob qualifiers / flags** — `*.zsh(N)` expands to nothing if there's no match
  (nullglob); `${(s.:.)VAR}` splits a value on `:`; `${(P)var}` is indirect
  (value-as-name).
- **Parameter modifiers** — `${file:h}` is the directory part (like `dirname`),
  `:t` the basename, `:r` strips the extension.
- **`typeset -U path PATH`** — keeps `$PATH` unique; zsh ties the `$path` array to
  the `$PATH` string, so you can edit either.

## Secrets

This repo is public, so **nothing secret ever lives in it**. Three mechanisms:

1. **Untracked local files.** Tracked config sources machine-local files from
   `~/.config/zsh.local/` (`$ZSH_LOCAL_DIR`) — a directory *outside* the stowed
   tree that Stow never links, so `git` genuinely can't reach it. This matters:
   `~/.config/zsh` is Stow-managed — its entries are symlinks back **into** this
   repo, and any subdirectory only one layer fills (`functions/`, `env.d/`) is
   folded into a single symlink — so a file dropped in the wrong spot there
   would land in the repo's working tree, caught only by `.gitignore`. Keeping
   locals in a sibling `zsh.local/` dir removes that trap. `.gitignore` still
   blocks secret-shaped filenames as a backstop.

   **The filename picks the load site**, so name files by what they hold:

   | Name | Loaded by | Seen by | For |
   | ---- | --------- | ------- | --- |
   | `*.secrets.zsh` | `.zshenv` | **every** zsh | secret env vars |
   | `*.local.zsh` | `conf.d/90-local.zsh` | interactive only | prompt, aliases, per-host overrides |

   **Rule: anything holding a credential is named `*.secrets.zsh`.** Two reasons.
   It loads from `.zshenv`, so non-interactive shells — and anything they spawn,
   like MCP servers, `cron`, `ssh host 'cmd'`, or a GUI-launched editor — also see
   the value; a credential in `*.local.zsh` is invisible to all of those, and
   fails *silently*. And it matches the `*.secrets.zsh` pattern in `.gitignore`,
   so the backstop still works if the file is ever copied into the repo. Keep
   these files to plain `export` literals with no subshells: `.zshenv` runs for
   every zsh invocation on the machine, including every script.

   Neither glob matches a bare name like `ado.zsh`, and `(N)` makes a
   no-match expand to nothing — so a misnamed file is skipped in silence.
2. **Lazy secret fetching.** For values kept in a password manager, a small
   wrapper fetches the secret from the vault the first time a tool needs it and
   caches it for the session — nothing on disk, nothing committable, no shell
   startup cost. Only the *reference* (not the value) ever appears in tracked
   files, and anything work-identifying stays in an untracked `*.local.zsh`.
3. **Pre-commit secret scan.** The `.githooks/pre-commit` hook runs
   [`ripsecrets`](https://github.com/sirwart/ripsecrets) over the staged diff and
   aborts the commit if anything key/token-shaped shows up. Unlike the filename
   rules above, this catches a credential pasted into an *otherwise-tracked* file
   — the failure mode the `.gitignore` backstop can't see. The hook skips
   gracefully if `ripsecrets` isn't installed (macOS gets it via `Brewfile`; on
   Linux install it with `cargo install ripsecrets` or a release binary).

   > **Why ripsecrets, not gitleaks:** ripsecrets is purpose-built for the staged
   > pre-commit case — fast, low-false-positive, near-zero config. gitleaks' edge
   > is scanning full git *history* with a much larger ruleset; worth revisiting
   > if we ever want a one-off history audit or move secret scanning into CI.

## Roadmap

- [ ] More languages via mise + LSP: C# (.NET), Python, SQL (PostgreSQL / SQL Server), Terraform
- [ ] Neovim: formatting (conform.nvim), git signs, statusline (lualine), a DAP debugger
- [ ] Migrate nvim-treesitter to the `main` branch (would let us un-pin Neovim from 0.11)
- [ ] Custom login flavor (motd / `profile.d`)
- [ ] Thin Windows-native layer (Windows Terminal, PowerShell profile)
- [ ] Nix / Home Manager — declarative, fully-pinned reproducibility (the eventual endgame)
- [ ] Tiling Wayland compositor (Sway / Hyprland) — someday
