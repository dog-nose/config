-- diff-review: 差分レビューツール (本体は lua/diff-review/)。
-- 本体はこの設定ディレクトリの中にあるので、dir に設定ディレクトリを指定して lazy.nvim に読ませる。
return {
	{
		name = "diff-review",
		dir = vim.fn.stdpath("config"),
		main = "diff-review",
		cmd = "DiffReview",
		keys = {
			{ "<leader>dr", "<Cmd>DiffReview<CR>", desc = "DiffReview: 開閉" },
			{ "<leader>db", "<Cmd>DiffReview base<CR>", desc = "DiffReview: base 選択" },
			{ "<leader>dc", "<Cmd>DiffReview copy<CR>", desc = "DiffReview: コメントをコピー" },
			{ "<leader>dx", "<Cmd>DiffReview toggleCheck<CR>", desc = "DiffReview: 表示中のファイルのチェック切替" },
			{ "<leader>dD", "<Cmd>DiffReview clear<CR>", desc = "DiffReview: コメントを全削除" },
		},
		opts = {
			diff_order = "work_base", -- ツリー | 変更後 (+) | 変更前 (-)
		},
	},
}
