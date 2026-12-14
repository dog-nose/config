-- 変更ファイルのツリー (描画・チェック状態)。
local root_name = (...):match("^[^.]+")
local cfg = require(root_name .. ".config")
local state = require(root_name .. ".state")

local M = {}
local ns = vim.api.nvim_create_namespace("diff-review-tree")

-- 変更の種類はチェック記号の色で表す (追加 = 緑、変更 / 名前変更 = オレンジ、削除 = 赤)
local STATUS_HL = {
	A = "DiffReviewFileAdd",
	U = "DiffReviewFileAdd",
	M = "DiffReviewFileChange",
	R = "DiffReviewFileChange",
	D = "DiffReviewFileDelete",
}

-- ファイル行の「件数(2) + 空白 + チェック記号(1) + 空白」とディレクトリ行の頭をそろえる
local PAD = string.rep(" ", 5)

local function build(entries)
	local top = { dirs = {}, files = {} }
	for _, e in ipairs(entries) do
		local node = top
		local parts = vim.split(e.path, "/", { plain = true })
		for i = 1, #parts - 1 do
			node.dirs[parts[i]] = node.dirs[parts[i]] or { dirs = {}, files = {} }
			node = node.dirs[parts[i]]
		end
		node.files[#node.files + 1] = { name = parts[#parts], entry = e }
	end
	return top
end

local function sorted_keys(t)
	local keys = vim.tbl_keys(t)
	table.sort(keys)
	return keys
end

--- ツリーバッファを描き直す。
function M.render()
	local S = state.get()
	if not S or not S.tree_buf or not vim.api.nvim_buf_is_valid(S.tree_buf) then
		return
	end
	local lines, marks = {}, {}
	S.line_map = {}
	local cb = cfg.get().checkbox
	-- ファイルごとのコメント件数 (base 側のコメントは変更前のパスで数える)
	local counts = {}
	for _, c in ipairs(S.comments) do
		counts[c.path] = (counts[c.path] or 0) + 1
	end

	local total, done = #S.entries, 0
	for _, e in ipairs(S.entries) do
		if S.checked[e.path] then
			done = done + 1
		end
	end
	local base_label = S.base.label
	if S.base.kind == "branch" then
		base_label = ("%s (merge-base %s)"):format(S.base.label, S.base.ref:sub(1, 7))
	end
	if require(root_name .. ".pins").get(S.root) == S.base.label then
		base_label = base_label .. " [固定]"
	end
	lines[1] = ("Base: %s%s  [%d/%d]"):format(base_label, S.searching and "  (親ブランチ探索中…)" or "", done, total)
	lines[2] = ""
	marks[#marks + 1] = { 0, 0, { end_col = 5, hl_group = "Title" } }

	local function walk(node, depth)
		local indent = string.rep("  ", depth)
		for _, name in ipairs(sorted_keys(node.dirs)) do
			lines[#lines + 1] = PAD .. indent .. "▾ " .. name .. "/"
			marks[#marks + 1] = { #lines - 1, 0, { end_row = #lines, end_col = 0, hl_group = "Directory" } }
			walk(node.dirs[name], depth + 1)
		end
		table.sort(node.files, function(a, b)
			return a.name < b.name
		end)
		for _, f in ipairs(node.files) do
			local e = f.entry
			local checked = S.checked[e.path]
			local count = counts[e.path] or 0
			if e.old_path then
				count = count + (counts[e.old_path] or 0)
			end
			-- 件数は 2 桁まで右寄せ (100 件以上は 99+ の代わりに「9+」)
			local num = count == 0 and "  " or count > 99 and "9+" or ("%2d"):format(count)
			local box = checked and cb.on or cb.off
			local prefix = num .. " " .. box .. " "
			local line = prefix .. indent .. f.name
			lines[#lines + 1] = line
			S.line_map[#lines] = e
			local lnum = #lines - 1
			local box_col = #num + 1
			marks[#marks + 1] = { lnum, box_col, { end_col = box_col + #box, hl_group = STATUS_HL[e.status] or "Normal" } }
			-- ファイル名は通常の色。チェック済みだけグレーにする
			if checked then
				local col = #prefix + #indent
				marks[#marks + 1] = { lnum, col, { end_col = #line, hl_group = "DiffReviewChecked" } }
			end
			if count > 0 then
				marks[#marks + 1] = { lnum, 0, { end_col = #num, hl_group = "DiffReviewCommentCount", priority = 200 } }
			end
		end
	end
	walk(build(S.entries), 0)
	if total == 0 then
		lines[#lines + 1] = "(変更なし)"
	end

	vim.bo[S.tree_buf].modifiable = true
	vim.api.nvim_buf_set_lines(S.tree_buf, 0, -1, false, lines)
	vim.bo[S.tree_buf].modifiable = false
	vim.api.nvim_buf_clear_namespace(S.tree_buf, ns, 0, -1)
	for _, m in ipairs(marks) do
		pcall(vim.api.nvim_buf_set_extmark, S.tree_buf, ns, m[1], m[2], m[3])
	end
end

local function entry_at_cursor()
	local S = state.get()
	if not S or not vim.api.nvim_win_is_valid(S.tree_win) then
		return nil
	end
	return S.line_map[vim.api.nvim_win_get_cursor(S.tree_win)[1]]
end

local function toggle(e)
	local S = state.get()
	S.checked[e.path] = (not S.checked[e.path]) or nil
	local pos = vim.api.nvim_win_get_cursor(S.tree_win)
	M.render()
	pcall(vim.api.nvim_win_set_cursor, S.tree_win, pos)
end

--- ツリーのカーソル位置のファイルのチェックを切り替える。
function M.toggle_check()
	local e = entry_at_cursor()
	if e then
		toggle(e)
	end
end

--- チェックを切り替える (:DiffReview toggleCheck)。
--- ツリーにいればカーソル位置のファイル、それ以外では表示中のファイルが対象。
function M.toggle_check_current()
	local S = state.get()
	if not S or not require(root_name .. ".review").is_open() then
		return vim.notify("diff-review: レビューが開かれていません", vim.log.levels.WARN)
	end
	if vim.api.nvim_get_current_win() == S.tree_win then
		return M.toggle_check()
	end
	if not S.current then
		return vim.notify("diff-review: 表示中のファイルがありません", vim.log.levels.WARN)
	end
	toggle(S.current)
end

function M.open_entry()
	local e = entry_at_cursor()
	if e then
		require(root_name .. ".diffview").show(e)
	end
end

--- ツリーバッファのキーマップを設定する。
--- ツリーの並び順で delta (1: 次 / -1: 前) 個隣の変更ファイルを開く。端では止まる。
function M.jump(delta)
	local S = state.get()
	if not S or not require(root_name .. ".review").is_open() then
		return
	end
	local rows = vim.tbl_keys(S.line_map)
	table.sort(rows)
	if #rows == 0 then
		return vim.notify("diff-review: 変更ファイルがありません")
	end
	-- 基準: 表示中のファイル。無ければツリーのカーソル位置
	local idx
	for i, row in ipairs(rows) do
		if S.current and S.line_map[row].path == S.current.path then
			idx = i
		end
	end
	if not idx then
		local cur = vim.api.nvim_win_get_cursor(S.tree_win)[1]
		idx = delta > 0 and 0 or #rows + 1
		for i, row in ipairs(rows) do
			if (delta > 0 and row < cur) or (delta < 0 and row <= cur) then
				idx = delta > 0 and i or i + 1
			end
		end
	end
	local next_idx = idx + delta
	if next_idx < 1 or next_idx > #rows then
		return vim.notify(("diff-review: %sのファイルです"):format(delta > 0 and "最後" or "最初"))
	end
	local row = rows[next_idx]
	vim.api.nvim_win_set_cursor(S.tree_win, { row, 0 })
	require(root_name .. ".diffview").show(S.line_map[row])
end

function M.attach_keys(buf)
	local k = cfg.get().keys.tree
	local review = function()
		return require(root_name .. ".review")
	end
	local function map(lhs, fn, desc)
		if lhs and lhs ~= "" then
			vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, silent = true, desc = "diff-review: " .. desc })
		end
	end
	map(k.toggle, M.toggle_check, "チェック切替")
	map(k.next_file, function()
		M.jump(1)
	end, "次のファイル")
	map(k.prev_file, function()
		M.jump(-1)
	end, "前のファイル")
	map(k.open, M.open_entry, "差分を開く")
	map(k.base, function()
		review().select_base()
	end, "base を選び直す")
	map(k.refresh, function()
		review().refresh()
	end, "再読み込み")
	map(k.comments, function()
		require(root_name .. ".comments").open_list()
	end, "コメント一覧")
	map(k.copy, function()
		require(root_name .. ".export").copy()
	end, "コメントをコピー")
	map(k.clear, function()
		require(root_name .. ".comments").clear_all()
	end, "コメントを全削除")
	map(k.close, function()
		review().close()
	end, "閉じる")
end

return M
