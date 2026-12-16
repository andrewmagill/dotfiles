-- conform.nvim — formatting.
--
-- Format-on-save is AIRTIGHT: it formats ONLY the lines changed since the last
-- commit (git hunks from gitsigns), applied bottom-to-top so formatting one
-- region can't shift a later region's line numbers. This keeps a one-line edit
-- to a teammate's file from reformatting the whole file (clean diffs + blame).
--
-- Manual `<leader>f` is the deliberate escape hatch: whole buffer in normal
-- mode, or just the selection in visual mode. `<leader>tf` / :FormatToggle
-- disables auto-format when a file is too messy to touch.
return {
  "stevearc/conform.nvim",
  event = { "BufReadPre", "BufNewFile" },   -- load before the first save
  cmd = { "ConformInfo" },
  dependencies = {
    "lewis6991/gitsigns.nvim",              -- source of changed-hunk ranges
    { "WhoIsSethDaniel/mason-tool-installer.nvim",
      dependencies = { "mason-org/mason.nvim" } },
  },
  config = function()
    -- Ensure the formatter binaries are installed (prettier supports range
    -- formatting, which the airtight save below relies on).
    require("mason-tool-installer").setup({
      ensure_installed = { "prettier", "stylua" },
    })

    local conform = require("conform")

    -- The directory of the nearest Gemfile.lock that lists rubocop, or nil.
    -- (In a lockfile, the gems a bundle resolves to sit at four spaces of indent.)
    local function bundled_rubocop_root(dirname)
      local lock = vim.fs.find("Gemfile.lock", { path = dirname, upward = true })[1]
      if not lock then return nil end
      for line in io.lines(lock) do
        if line:match("^    rubocop ") then return vim.fs.dirname(lock) end
      end
      return nil
    end

    -- prettier covers the web set; stylua for our Lua config. Grow this map as
    -- we add languages (black/ruff, csharpier, shfmt, …). rubocop is not a
    -- mason tool: it is a gem in the mise-managed Ruby (see bootstrap.sh). Nor
    -- is sqlfluff: bootstrap installs a pinned copy with uv.
    conform.setup({
      formatters_by_ft = {
        lua = { "stylua" },
        javascript = { "prettier" },
        javascriptreact = { "prettier" },
        typescript = { "prettier" },
        typescriptreact = { "prettier" },
        json = { "prettier" },
        jsonc = { "prettier" },
        css = { "prettier" },
        scss = { "prettier" },
        html = { "prettier" },
        yaml = { "prettier" },
        markdown = { "prettier" },
        graphql = { "prettier" },
        sql = { "sqlfluff" },
        ruby = { "rubocop" },
      },

      -- Prefer the project's own prettier (node_modules) so on-save formatting is
      -- byte-identical to the team's CI — including plugins like
      -- prettier-plugin-tailwindcss. Falls back to the mason-global prettier.
      formatters = {
        prettier = {
          command = function(_, ctx)
            local local_bin = vim.fs.find(
              "node_modules/.bin/prettier",
              { path = ctx.dirname, upward = true }
            )[1]
            return local_bin or "prettier"
          end,
        },

        -- sqlfluff: run the pinned copy bootstrap installs with uv, by its path
        -- in ~/.local/bin — not a mason one, which would come first on Neovim's
        -- PATH — so the editor and the shell format identically. Fall back to
        -- PATH where bootstrap has not run.
        --
        -- It needs a dialect (tsql / postgres / sqlite / …), and that comes
        -- from config: the project's .sqlfluff when one exists — run from its
        -- directory so stdin-mode config discovery finds it — otherwise the
        -- user config in $XDG_CONFIG_HOME/sqlfluff, which sqlfluff reads from
        -- anywhere. Do NOT pass --dialect in either case (the CLI flag would
        -- override the file). With neither, fall back to plain ANSI so
        -- formatting still works on stray SQL files.
        sqlfluff = {
          command = function()
            local pinned = vim.fn.expand("~/.local/bin/sqlfluff")
            return vim.uv.fs_stat(pinned) and pinned or "sqlfluff"
          end,
          args = function(_, ctx)
            local project_cfg = vim.fs.find(".sqlfluff", { path = ctx.dirname, upward = true })[1]
            local config_home = vim.env.XDG_CONFIG_HOME or vim.fn.expand("~/.config")
            local user_cfg = vim.uv.fs_stat(config_home .. "/sqlfluff/.sqlfluff")
            if project_cfg or user_cfg then return { "format", "-" } end
            return { "format", "--dialect=ansi", "-" }
          end,
          -- `sqlfluff format` exits 1 when violations remain that it cannot
          -- fix; the formatted text is still on stdout.
          exit_codes = { 0, 1 },
          cwd = function(_, ctx)
            local cfg = vim.fs.find(".sqlfluff", { path = ctx.dirname, upward = true })[1]
            return cfg and vim.fs.dirname(cfg) or ctx.dirname
          end,
        },

        -- Prefer the project's own rubocop, run through bundler from the
        -- project root, so formatting uses the version and plugins its
        -- .rubocop.yml expects — a bare global rubocop stops with an error when
        -- the config requires, say, rubocop-rails. Everywhere else, the global
        -- rubocop gem. (conform's stock arguments follow either command.)
        rubocop = {
          command = function(_, ctx)
            return bundled_rubocop_root(ctx.dirname) and "bundle" or "rubocop"
          end,
          prepend_args = function(_, ctx)
            return bundled_rubocop_root(ctx.dirname) and { "exec", "rubocop" } or {}
          end,
          cwd = function(_, ctx)
            return bundled_rubocop_root(ctx.dirname) or ctx.dirname
          end,
        },
      },
    })

    -- How long one formatter run may take on save before conform gives up and
    -- the file is written as it stands. conform's default, one second, suits
    -- everything here except sqlfluff: about 1.5 s for a 7 KB T-SQL file, up to
    -- 10 s for some procedures of that size, and tens of seconds past 20 KB.
    -- Ten seconds covers small files; for a large one use <leader>f, which
    -- formats SQL in the background. Each changed hunk is its own run.
    local save_timeout_ms = { sql = 10000 }
    local function save_timeout(bufnr)
      return save_timeout_ms[vim.bo[bufnr].filetype] or 1000
    end

    -- Format only the git-changed line ranges in `bufnr`, bottom-to-top.
    local function format_changed(bufnr)
      local ok, gs = pcall(require, "gitsigns")
      local hunks = ok and gs.get_hunks(bufnr) or nil

      -- No git baseline (untracked / not in a repo): the whole file is "yours".
      if hunks == nil then
        conform.format({ bufnr = bufnr, async = false, lsp_format = "never", timeout_ms = save_timeout(bufnr) })
        return
      end

      -- Collect the ranges of added/changed lines (skip pure deletions — no
      -- lines remain to format). Gather them ALL before formatting any.
      local ranges = {}
      for _, h in ipairs(hunks) do
        if h.type ~= "delete" and h.added and h.added.count > 0 then
          local s = h.added.start
          local e = s + h.added.count - 1
          local last = vim.api.nvim_buf_get_lines(bufnr, e - 1, e, false)[1] or ""
          ranges[#ranges + 1] = { start = { s, 0 }, ["end"] = { e, #last } }
        end
      end

      -- Bottom-to-top: format lower ranges first so their edits can't invalidate
      -- the (pre-format) line numbers of ranges above them.
      table.sort(ranges, function(a, b) return a.start[1] > b.start[1] end)
      for _, range in ipairs(ranges) do
        conform.format({
          bufnr = bufnr, async = false, lsp_format = "never", range = range, timeout_ms = save_timeout(bufnr),
        })
      end
    end

    -- Format-on-save (unless toggled off, globally or per-buffer).
    vim.api.nvim_create_autocmd("BufWritePre", {
      group = vim.api.nvim_create_augroup("user-conform", { clear = true }),
      callback = function(args)
        if vim.g.disable_autoformat or vim.b[args.buf].disable_autoformat then return end
        format_changed(args.buf)
      end,
    })

    -- Manual, deliberate format: whole buffer (normal) or selection (visual).
    -- SQL runs in the background, because sqlfluff can take a minute or more on
    -- a large file; the result is applied when it arrives, unless the buffer
    -- changed in the meantime.
    vim.keymap.set({ "n", "x" }, "<leader>f", function()
      local in_background = vim.bo.filetype == "sql"
      conform.format({ async = in_background, lsp_format = "never" }, function(err, did_edit)
        if in_background and not err then
          vim.notify(did_edit and "sqlfluff: formatted" or "sqlfluff: nothing to change")
        end
      end)
    end, { desc = "Format buffer / selection" })

    -- Toggle format-on-save.
    local function toggle()
      vim.g.disable_autoformat = not vim.g.disable_autoformat
      vim.notify("Format-on-save " .. (vim.g.disable_autoformat and "disabled" or "enabled"))
    end
    vim.api.nvim_create_user_command("FormatToggle", toggle, { desc = "Toggle format-on-save" })
    vim.keymap.set("n", "<leader>tf", toggle, { desc = "Toggle format-on-save" })
  end,
}
