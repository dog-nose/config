-- 1 回のレビューセッションの状態 (メモリ上のみ。閉じたら破棄)。
local M = { session = nil, orphans = {} }

function M.new(root)
	M.session = {
		root = root,
		tab = nil,
		tree_buf = nil,
		tree_win = nil,
		left_buf = nil,
		left_win = nil,
		right_buf = nil,
		right_win = nil,
		list_buf = nil,
		base = { kind = "head", ref = "HEAD", label = "HEAD" },
		base_manual = false, -- ユーザーが base を選んだら自動探索の結果で上書きしない
		searching = false,
		token = 0, -- 非同期結果の世代管理
		entries = {},
		line_map = {},
		checked = {}, -- [path] = true
		current = nil, -- 表示中の entry
		comments = {},
		next_id = 1,
	}
	return M.session
end

function M.get()
	return M.session
end

function M.reset()
	M.session = nil
end

return M
