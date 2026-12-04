-- 差分レビュー (lua/diff-review)。独立プラグインとして切り出すときは
-- `dir = ...` を `"<owner>/<repo>"` に変えるだけでよい。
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
		},
		opts = {},
	},
}
