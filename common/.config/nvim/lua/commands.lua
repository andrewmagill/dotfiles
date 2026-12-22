-- User commands, and the keys that run them. (Commands that belong to a plugin
-- live with its spec.)

-- :JsonPretty — a read-only, pretty-printed view of the JSON in this buffer.
--
-- The view takes the buffer's place in the window; neither the buffer nor its
-- file is changed. Run the command again, or press q, to go back. It reads the
-- buffer, not the file, so unsaved edits are included. Given a range
-- (:'<,'>JsonPretty) it shows only those lines — a JSON value sitting in a log,
-- say.
--
-- This is the editor's counterpart to `less FILE.json` (less/lessfilter.sh):
-- jq lays the text out the same way for both. To reformat the file itself, use
-- <leader>f instead (prettier — see plugins/conform.lua).
local function json_pretty(opts)
  local buf = vim.api.nvim_get_current_buf()

  -- Already looking at a view: go back to the buffer it was made from.
  local source = vim.b[buf].json_pretty_source
  if source then
    if vim.api.nvim_buf_is_valid(source) then
      vim.api.nvim_set_current_buf(source)
    else
      vim.cmd.bwipeout()
    end
    return
  end

  if vim.fn.executable("jq") == 0 then
    vim.notify("JsonPretty: jq is not installed", vim.log.levels.ERROR)
    return
  end
  local lines = vim.api.nvim_buf_get_lines(buf, opts.line1 - 1, opts.line2, false)
  local result = vim.system({ "jq", "." }, { stdin = lines, text = true }):wait()
  if result.code ~= 0 then
    -- jq names the line and column where it stopped.
    vim.notify("JsonPretty: " .. vim.trim(result.stderr), vim.log.levels.ERROR)
    return
  end
  local pretty = vim.trim(result.stdout)
  if pretty == "" then
    vim.notify("JsonPretty: no JSON here", vim.log.levels.WARN)
    return
  end

  -- A scratch buffer: no file behind it, nothing to save, and wiped as soon as
  -- it leaves the window.
  local view = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(view, 0, -1, false, vim.split(pretty, "\n"))
  vim.bo[view].modifiable = false
  vim.bo[view].bufhidden = "wipe"
  vim.b[view].json_pretty_source = buf
  -- The name is only a label for the statusline. Setting it fails when another
  -- window already shows a view of the same buffer; that view keeps the name.
  local name = vim.api.nvim_buf_get_name(buf)
  pcall(vim.api.nvim_buf_set_name, view, (name ~= "" and name .. " " or "") .. "[pretty]")

  vim.api.nvim_set_current_buf(view)
  vim.bo[view].filetype = "json" -- highlighting, once the view is on screen
  vim.keymap.set("n", "q", "<Cmd>JsonPretty<CR>", { buffer = view, desc = "Back to the JSON source" })
end

vim.api.nvim_create_user_command("JsonPretty", json_pretty, {
  range = "%", -- the whole buffer unless a range is given
  desc = "Toggle a read-only, pretty-printed view of this buffer's JSON",
})

-- ":" rather than "<Cmd>", so that from visual mode the selection goes along as
-- the range.
vim.keymap.set({ "n", "x" }, "<leader>tj", ":JsonPretty<CR>", { silent = true, desc = "Toggle pretty JSON view" })
