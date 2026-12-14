-- diff-review: 差分レビューツールの入口 (setup とコマンド登録)。
-- グローバルのキー割り当ては持たない。ユーザー側で :DiffReview を割り当てる。
local root_name = (...):match("^[^.]+")
local config = require(root_name .. ".config")

local M = {}

local subcommands = {
	toggle = function() require(root_name .. ".review").toggle() end,
	open = function() require(root_name .. ".review").open() end,
	close = function() require(root_name .. ".review").close() end,
	base = function() require(root_name .. ".review").select_base() end,
	pin = function() require(root_name .. ".review").pin() end,
	unpin = function() require(root_name .. ".review").unpin() end,
	toggleCheck = function() require(root_name .. ".tree").toggle_check_current() end,
	refresh = function() require(root_name .. ".review").refresh() end,
	comments = function() require(root_name .. ".comments").open_list() end,
	copy = function() require(root_name .. ".export").copy() end,
	clear = function() require(root_name .. ".comments").clear_all() end,
	pr = function() require(root_name .. ".integrations.octo").send() end,
	["pr-submit"] = function() require(root_name .. ".integrations.octo").submit() end,
}

local order = { "toggle", "open", "close", "base", "pin", "unpin", "toggleCheck", "refresh", "comments", "copy", "clear", "pr", "pr-submit" }

function M.setup(opts)
	config.setup(opts)
	require(root_name .. ".diffview").setup_highlights()
	vim.api.nvim_create_autocmd("ColorScheme", {
		group = vim.api.nvim_create_augroup(config.name .. "-colors", { clear = true }),
		callback = function()
			require(root_name .. ".diffview").setup_highlights()
		end,
	})
	vim.api.nvim_create_user_command(config.command, function(a)
		local sub = a.fargs[1] or "toggle"
		local fn = subcommands[sub]
		if not fn then
			vim.notify(("%s: 不明なサブコマンド '%s' (%s)"):format(config.command, sub, table.concat(order, " / ")), vim.log.levels.ERROR)
			return
		end
		fn()
	end, {
		nargs = "?",
		desc = "差分レビュー (引数なしで開閉)",
		complete = function(lead)
			return vim.tbl_filter(function(s)
				return vim.startswith(s, lead)
			end, order)
		end,
	})
end

return M
