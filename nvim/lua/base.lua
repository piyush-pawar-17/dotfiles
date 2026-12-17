--  NOTE: Must happen before plugins are loaded (otherwise wrong leader will be used)
vim.g.mapleader = " "
vim.g.maplocalleader = " "
vim.g.have_nerd_font = true
vim.opt.termguicolors = true
vim.cmd("syntax on")
vim.cmd("filetype plugin indent on")

-- Compose files get their own filetype so docker_compose_language_service attaches
vim.filetype.add({
	pattern = {
		["docker%-compose[%w%.%-]*%.ya?ml"] = "yaml.docker-compose",
		["compose[%w%.%-]*%.ya?ml"] = "yaml.docker-compose",
		-- Neovim doesn't detect Caddyfiles on its own
		[".*%.caddyfile"] = "caddy",
		["Caddyfile%..*"] = "caddy",
	},
	filename = { Caddyfile = "caddy" },
})

-- Java .properties files (gradle.properties, local.properties) use the properties parser
vim.treesitter.language.register("properties", "jproperties")

-- Disable swap files
vim.opt.swapfile = false

-- Enable line numbers
vim.opt.number = true
vim.opt.relativenumber = true

-- Editor config
vim.opt.tabstop = 4
vim.opt.shiftwidth = 4
vim.opt.expandtab = true
vim.opt.wrap = false
vim.opt.autoindent = true
vim.opt.smartindent = true
vim.opt.background = "dark"

-- Enable mouse mode, can be useful for resizing splits for example!
vim.opt.mouse = "a"

-- Don't show the mode, since it's already in the status line
vim.opt.showmode = false

-- Enable break indent
vim.opt.breakindent = true

-- Save undo history
vim.opt.undofile = true

-- Reload files changed by the external OpenCode terminal session.
vim.opt.autoread = true

-- Case-insensitive searching UNLESS \C or one or more capital letters in the search term
vim.opt.ignorecase = true
vim.opt.smartcase = true

-- Keep signcolumn on by default
vim.opt.signcolumn = "yes"

-- Decrease update time
vim.opt.updatetime = 1000

-- Configure how new splits should be opened
vim.opt.splitright = true
vim.opt.splitbelow = true

-- Sets how neovim will display certain whitespace characters in the editor.
vim.opt.list = true
vim.opt.listchars = { tab = " ", space = " ", trail = "·", nbsp = "␣" }

-- Preview substitutions live, as you type!
vim.opt.inccommand = "split"

-- Show which line your cursor is on
vim.opt.cursorline = true
vim.opt.guicursor = "n-v-c-i:block"

-- Minimal number of screen lines to keep above and below the cursor.
vim.opt.scrolloff = 3
