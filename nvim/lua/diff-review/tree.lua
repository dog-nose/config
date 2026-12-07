-- 変更ファイルのツリー (描画・チェック状態)。
local root_name = (...):match("^[^.]+")
local cfg = require(root_name .. ".config")
local state = require(root_name .. ".state")

local M = {}
local ns = vim.api.nvim_create_namespace("diff-review-tree")

local STATUS_HL = { A = "Added", U = "Added", M = "Changed", D = "Removed", R = "Changed" }
local STATUS_CHAR = { A = "A", U = "?", M = "M", D = "D", R = "R" }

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
	lines[1] = ("Base: %s%s  [%d/%d]"):format(base_label, S.searching and "  (親ブランチ探索中…)" or "", done, total)
	lines[2] = ""
	marks[#marks + 1] = { 0, 0, { end_col = 5, hl_group = "Title" } }

	local function walk(node, depth)
		local indent = string.rep("  ", depth)
		for _, name in ipairs(sorted_keys(node.dirs)) do
			lines[#lines + 1] = "    " .. indent .. "▾ " .. name .. "/"
			marks[#marks + 1] = { #lines - 1, 0, { end_row = #lines, end_col = 0, hl_group = "Directory" } }
			walk(node.dirs[name], depth + 1)
		end
		table.sort(node.files, function(a, b)
			return a.name < b.name
		end)
		for _, f in ipairs(node.files) do
			local e = f.entry
			local checked = S.checked[e.path]
			local box = checked and "[x]" or "[ ]"
			local st = STATUS_CHAR[e.status] or e.status
			local line = ("%s %s%s %s"):format(box, indent, st, f.name)
			lines[#lines + 1] = line
			S.line_map[#lines] = e
			local lnum = #lines - 1
			if checked then
				marks[#marks + 1] = { lnum, 0, { end_col = #line, hl_group = "DiffReviewChecked" } }
			else
				local col = #box + 1 + #indent
				marks[#marks + 1] = { lnum, col, { end_col = col + #st, hl_group = STATUS_HL[e.status] or "Normal" } }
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

function M.toggle_check()
	local S = state.get()
	local e = entry_at_cursor()
	if not e then
		return
	end
	S.checked[e.path] = (not S.checked[e.path]) or nil
	local pos = vim.api.nvim_win_get_cursor(S.tree_win)
	M.render()
	vim.api.nvim_win_set_cursor(S.tree_win, pos)
end

function M.open_entry()
	local e = entry_at_cursor()
	if e then
		require(root_name .. ".diffview").show(e)
	end
end

--- ツリーバッファのキーマップを設定する。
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
	map(k.close, function()
		review().close()
	end, "閉じる")
end

return M
