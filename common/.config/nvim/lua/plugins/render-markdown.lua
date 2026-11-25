-- render-markdown.nvim: renders markdown (headings, tables, checkboxes, code
-- fences) as styled text directly in the buffer instead of plain markup.
--
-- Defaults lean on Nerd Font glyphs (heading icons/signs, checkboxes, link
-- icons) this config doesn't install (icon-free, Sono font — see
-- lualine.lua / dadbod.lua). The upstream "lazy" preset (LazyVim's bundled
-- config, unrelated to our lazy.nvim) happens to turn off exactly the
-- Nerd-Font heading icon/sign and checkbox fields while keeping background
-- highlights, tables, and bullets. It doesn't touch link icons, so those are
-- overridden below to plain ASCII tags.
return {
  "MeanderingProgrammer/render-markdown.nvim",
  ft = { "markdown" },
  cmd = { "RenderMarkdown" },
  dependencies = { "nvim-treesitter/nvim-treesitter" }, -- markdown/markdown_inline parsers (treesitter.lua)
  opts = {
    preset = "lazy",
    link = {
      footnote = { icon = "[^] " },
      image = "[img] ",
      email = "[email] ",
      hyperlink = "[link] ",
      wiki = { icon = "[wiki] " },
    },
  },
}
