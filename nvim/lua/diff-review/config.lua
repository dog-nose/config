-- 既定値とユーザー設定のマージ。
-- プラグイン名は「このフォルダ名」から導出する (改名はフォルダ名の変更だけで済む)。
local M = {}

M.name = (...):match("^[^.]+")
M.command = "DiffReview"

M.defaults = {
	tree_width = 36,
	signs = { add = "+", delete = "-" },
	colors = {
		sign_add = { fg = "#7ee787", bold = true },
		sign_delete = { fg = "#ff7b72", bold = true },
		text_left = { bg = "#7a2e36" },
		text_right = { bg = "#2e7a3d" },
		comment = { fg = "#e3b341", italic = true },
		checked = { link = "Comment" },
	},
	keys = {
		tree = {
			toggle = "<Space>",
			open = "<CR>",
			base = "b",
			refresh = "r",
			comments = "C",
			copy = "Y",
			close = "q",
		},
		diff = {
			comment = "<CR>",
			close = "q",
			tree = "<C-S-e>", -- ツリーへ戻る (要 kitty keyboard protocol 対応ターミナル。ghostty は対応)
		},
		input = {
			submit = "<CR>",
			newline = "<S-CR>",
			cancel = "<Esc>",
		},
		list = {
			edit = "<CR>",
			delete = "d",
			jump = "o",
			copy = "Y",
			close = "q",
		},
	},
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
	M.options = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
end

function M.get()
	return M.options
end

return M
