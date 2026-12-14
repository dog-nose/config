-- 既定値とユーザー設定のマージ。
-- プラグイン名は「このフォルダ名」から導出する (改名はフォルダ名の変更だけで済む)。
local M = {}

M.name = (...):match("^[^.]+")
M.command = "DiffReview"

M.defaults = {
	tree_width = 36,
	-- 差分の並び。"base_work" = ツリー | 変更前 (-) | 変更後 (+)、"work_base" = ツリー | 変更後 (+) | 変更前 (-)
	diff_order = "base_work",
	signs = { add = "+", delete = "-" },
	-- ツリーのチェック記号 (Nerd Font。1 列で表示される)
	checkbox = { on = "󰄵", off = "󰄱" },
	-- 変更のない範囲の折りたたみの記号 (ファイルツリーのディレクトリと同じ)
	fold = { open = "▼", close = "▶" },
	colors = {
		sign_add = { fg = "#7ee787", bg = "#1d3a26", bold = true },
		sign_delete = { fg = "#ff7b72", bg = "#42222a", bold = true },
		-- 差分のある行全体 (符号列・行番号・本文) の背景。変更箇所そのものは text_left / text_right で強調
		line_add = { bg = "#1d3a26" },
		line_delete = { bg = "#42222a" },
		number_add = { fg = "#7ee787", bg = "#1d3a26", bold = true },
		number_delete = { fg = "#ff7b72", bg = "#42222a", bold = true },
		text_left = { bg = "#7a2e36" },
		text_right = { bg = "#2e7a3d" },
		comment = { fg = "#e3b341", italic = true },
		comment_count = { fg = "#ff9e3b", bold = true }, -- ツリーに出すファイルごとのコメント件数
		filler = { fg = "#2c3038" }, -- 片側にしかない行の埋め (---)。目立たないよう背景に近い濃いグレー
		checked = { link = "Comment" },
		-- ツリーのチェック記号 (変更の種類)
		file_add = { fg = "#7ee787" },
		file_change = { fg = "#f0a35a" },
		file_delete = { fg = "#ff7b72" },
	},
	keys = {
		tree = {
			toggle = "<Space>",
			open = "<CR>",
			next_file = "<C-n>",
			prev_file = "<C-p>",
			base = "b",
			refresh = "r",
			comments = "C",
			copy = "Y",
			clear = "D",
			close = "q",
		},
		diff = {
			comment = "<CR>",
			next_file = "<C-n>",
			prev_file = "<C-p>",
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
			clear = "D",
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
