-- Module path from the nearest go.mod above dir, or nil.
local function go_module(dir)
	local gomod = vim.fs.find("go.mod", { upward = true, path = dir })[1]
	if not gomod then
		return nil
	end
	for _, line in ipairs(vim.fn.readfile(gomod, "", 20)) do
		local module = line:match("^module%s+(%S+)")
		if module then
			return module
		end
	end
end

return {
	{ -- Autoformat
		"stevearc/conform.nvim",
		event = { "BufWritePre" },
		cmd = { "ConformInfo" },
		keys = {
			{
				"<leader>fd",
				function()
					require("conform").format({ async = true, lsp_fallback = true })
				end,
				mode = "",
				desc = "[F]ormat [D]ocument",
			},
		},
		opts = {
			notify_on_error = false,
			formatters_by_ft = {
				lua = { "stylua" },
				typescript = { "prettier", "prettierd", stop_after_first = true },
				typescriptreact = { "prettier", "prettierd", stop_after_first = true },
				javascript = { "prettier", "prettierd", stop_after_first = true },
				javascriptreact = { "prettier", "prettierd", stop_after_first = true },
				json = { "prettier", "prettierd", stop_after_first = true },
				html = { "prettier", "prettierd", stop_after_first = true },
				css = { "prettier", "prettierd", stop_after_first = true },
				go = { "goimports", "gofumpt", "golines" },
				sql = { "pg_format" },
				markdown = { "prettier", "prettierd", stop_after_first = true },
				dockerfile = { "dockerfmt" },
				nginx = { "nginxfmt" },
				kotlin = { "ktlint" },
				yaml = { "prettierd", "prettier", stop_after_first = true },
				toml = { "taplo" },
				sh = { "shfmt" },
				bash = { "shfmt" },
				zsh = { "shfmt" },
				-- XML has no entry: <leader>fd falls back to lemminx (LSP)
			},
			formatters = {
				-- A module path without a dot (e.g. `undertone/server`) looks like a
				-- standard-library import. Tell goimports and gofumpt the real module path
				-- from go.mod so our own packages get their own import group.
				goimports = {
					prepend_args = function(_, ctx)
						local module = go_module(ctx.dirname)
						return module and { "-local", module } or {}
					end,
				},
				gofumpt = {
					prepend_args = function(_, ctx)
						local module = go_module(ctx.dirname)
						return module and { "-modpath", module } or {}
					end,
				},
				pg_format = {
					command = "pg_format",
					args = {
						"-s",
						"4", -- 4 spaces indentation
						"-u",
						"2", -- Uppercase keywords
						"-U",
						"2", -- Uppercase types
						"-",
					},
					stdin = true,
				},
			},
		},
	},
	{ -- Linting
		"mfussenegger/nvim-lint",
		event = { "BufReadPost", "BufWritePost", "InsertLeave" },
		config = function()
			local lint = require("lint")
			lint.linters_by_ft = {
				dockerfile = { "hadolint" },
				go = { "golangcilint" },
				kotlin = { "ktlint" },
			}

			-- nvim-lint decides once, from Neovim's cwd, whether golangci-lint gets the
			-- package directory or only the single file. In a monorepo (go.mod in a
			-- subfolder) it picks the single file, so symbols from sibling files show
			-- as "undefined". Decide per buffer instead, and run from the module root.
			local golangci = lint.linters.golangcilint
			golangci.args[#golangci.args] = function()
				local file = vim.api.nvim_buf_get_name(0)
				if vim.fs.root(file, { "go.mod", "go.work" }) then
					return vim.fn.fnamemodify(file, ":h")
				end
				return file
			end

			local function try_lint()
				local opts = nil
				if vim.bo.filetype == "go" then
					local root = vim.fs.root(0, "go.mod")
					if root then
						opts = { cwd = root }
					end
				end
				lint.try_lint(nil, opts)
			end

			vim.api.nvim_create_autocmd({ "BufReadPost", "BufWritePost", "InsertLeave" }, {
				group = vim.api.nvim_create_augroup("nvim-lint", { clear = true }),
				callback = function()
					if vim.bo.modifiable then
						try_lint()
					end
				end,
			})

			-- Lint the buffer that triggered lazy-loading
			try_lint()
		end,
	},
}
