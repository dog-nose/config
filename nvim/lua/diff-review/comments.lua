-- コメントの蓄積・入力フロート・一覧バッファ。
local root_name = (...):match("^[^.]+")
local cfg = require(root_name .. ".config")
local state = require(root_name .. ".state")

local M = {}
local ns = vim.api.nvim_create_namespace("diff-review-comments")

---@class DiffReviewComment
---@field id integer
---@field path string
---@field side "base"|"work"   変更前(左) / 作業ツリー(右)
---@field start_line integer
---@field end_line integer
---@field code string
---@field body string

local function first_line(s)
	return (s:match("[^\n]*"))
end

local function side_of(buf)
	local S = state.get()
	return buf == S.left_buf and "base" or "work"
end

local function path_of(S, side)
	local e = S.current
	if side == "base" then
		return e.old_path or e.path
	end
	return e.path
end

--- 入力フロートを開く。確定時に on_submit(body) を呼ぶ。
function M.input(opts)
	local k = cfg.get().keys.input
	local buf = vim.api.nvim_create_buf(false, true)
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].buftype = "nofile"
	local init = opts.text and vim.split(opts.text, "\n", { plain = true }) or { "" }
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, init)
	local width = math.min(70, math.max(30, vim.o.columns - 10))
	local win = vim.api.nvim_open_win(buf, true, {
		relative = "cursor",
		row = 1,
		col = 0,
		width = width,
		height = 6,
		style = "minimal",
		border = "rounded",
		title = " " .. (opts.title or "コメント") .. string.format(" (%s 確定 / %s 改行 / %s 取消) ", k.submit, k.newline, k.cancel),
		title_pos = "left",
	})
	-- フロートは開いた元の差分ウィンドウのオプションを引き継ぐので、差分関連を明示的に切る
	local wo = vim.wo[win]
	wo.diff = false
	wo.scrollbind = false
	wo.cursorbind = false
	wo.foldenable = false
	wo.winhighlight = ""
	wo.winbar = ""
	wo.list = false
	wo.number = false
	wo.relativenumber = false
	wo.signcolumn = "no"
	wo.wrap = true
	local closed = false
	local function close()
		if closed then
			return
		end
		closed = true
		vim.cmd("stopinsert")
		if vim.api.nvim_win_is_valid(win) then
			vim.api.nvim_win_close(win, true)
		end
	end
	local function submit()
		local body = vim.trim(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n"))
		close()
		if body ~= "" then
			opts.on_submit(body)
		end
	end
	local function map(mode, lhs, fn)
		if lhs and lhs ~= "" then
			vim.keymap.set(mode, lhs, fn, { buffer = buf, nowait = true })
		end
	end
	map({ "n", "i" }, k.submit, submit)
	map({ "n", "i" }, k.cancel, close)
	map("i", k.newline, "<C-j>")
	vim.api.nvim_create_autocmd("WinLeave", { buffer = buf, once = true, callback = close })
	vim.cmd("startinsert!")
end

local function add(S, c)
	c.id = S.next_id
	S.next_id = S.next_id + 1
	S.comments[#S.comments + 1] = c
end

--- 差分の再計算後でもコメントが元のコードを指すよう、位置を検証・補正する。
--- 同じ範囲にコードが無ければ同一内容の箇所を探し、見つからなければ stale にする。
local function revalidate(c, lines)
	local block = vim.split(c.code, "\n", { plain = true })
	local function matches_at(start)
		for i, l in ipairs(block) do
			if lines[start + i - 1] ~= l then
				return false
			end
		end
		return true
	end
	if matches_at(c.start_line) then
		c.stale = false
		return
	end
	local found
	for start = 1, #lines - #block + 1 do
		if matches_at(start) then
			if found then
				found = nil -- 複数候補は曖昧なので補正しない
				break
			end
			found = start
		end
	end
	if found then
		c.start_line, c.end_line, c.stale = found, found + #block - 1, false
	else
		c.stale = true
	end
end

--- 全コメントを現在の base / 作業ツリーの内容で検証する (表示していないファイルも含む)。
function M.revalidate_all()
	local S = state.get()
	if not S then
		return
	end
	local git = require(root_name .. ".git")
	local cache = {}
	for _, c in ipairs(S.comments) do
		local key = c.side .. "\0" .. c.path
		if not cache[key] then
			local buf = c.side == "base" and S.left_buf or S.right_buf
			if S.current and c.path == path_of(S, c.side) and buf and vim.api.nvim_buf_is_valid(buf) then
				cache[key] = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
			elseif c.side == "base" then
				cache[key] = git.file_at(S.root, S.base.ref, c.path)
			else
				cache[key] = git.worktree_file(S.root, c.path)
			end
		end
		revalidate(c, cache[key])
	end
end

function M.render_marks()
	local S = state.get()
	if not S then
		return
	end
	require(root_name .. ".tree").render() -- ツリーのコメント件数を更新
	M.revalidate_all()
	for _, b in ipairs({ S.left_buf, S.right_buf }) do
		if b and vim.api.nvim_buf_is_valid(b) then
			vim.api.nvim_buf_clear_namespace(b, ns, 0, -1)
		end
	end
	if not S.current then
		return
	end
	for _, c in ipairs(S.comments) do
		local buf = c.side == "base" and S.left_buf or S.right_buf
		if c.path == path_of(S, c.side) and not c.stale and vim.api.nvim_buf_is_valid(buf) then
			local row = math.min(c.end_line, vim.api.nvim_buf_line_count(buf)) - 1
			pcall(vim.api.nvim_buf_set_extmark, buf, ns, row, 0, {
				virt_text = { { "  ● " .. first_line(c.body), "DiffReviewComment" } },
				virt_text_pos = "eol",
			})
		end
	end
	M.refresh_list()
end

--- 範囲 [l1, l2] に対するコメントを入力して追加する。
local function comment_range(buf, l1, l2)
	local S = state.get()
	if not S or not S.current then
		return
	end
	if l1 > l2 then
		l1, l2 = l2, l1
	end
	local side = side_of(buf)
	local code = table.concat(vim.api.nvim_buf_get_lines(buf, l1 - 1, l2, false), "\n")
	local path = path_of(S, side)
	M.input({
		title = ("%s:%d-%d"):format(path, l1, l2),
		on_submit = function(body)
			add(S, { path = path, side = side, start_line = l1, end_line = l2, code = code, body = body })
			M.render_marks()
		end,
	})
end

function M.comment_cursor()
	local buf = vim.api.nvim_get_current_buf()
	local l = vim.api.nvim_win_get_cursor(0)[1]
	comment_range(buf, l, l)
end

function M.comment_visual()
	local buf = vim.api.nvim_get_current_buf()
	local a, b = vim.fn.line("v"), vim.fn.line(".")
	vim.cmd("normal! \27")
	comment_range(buf, a, b)
end

function M.attach_keys(buf)
	local k = cfg.get().keys.diff
	if k.comment and k.comment ~= "" then
		vim.keymap.set("n", k.comment, M.comment_cursor, { buffer = buf, desc = "diff-review: コメント" })
		vim.keymap.set("x", k.comment, M.comment_visual, { buffer = buf, desc = "diff-review: 範囲コメント" })
	end
	if k.close and k.close ~= "" then
		vim.keymap.set("n", k.close, function()
			require(root_name .. ".review").close()
		end, { buffer = buf, nowait = true, desc = "diff-review: 閉じる" })
	end
	for lhs, delta in pairs({ [k.next_file or ""] = 1, [k.prev_file or ""] = -1 }) do
		if lhs ~= "" then
			vim.keymap.set("n", lhs, function()
				require(root_name .. ".tree").jump(delta)
			end, { buffer = buf, nowait = true, desc = ("diff-review: %sのファイル"):format(delta > 0 and "次" or "前") })
		end
	end
	if k.tree and k.tree ~= "" then
		vim.keymap.set("n", k.tree, function()
			local S = state.get()
			if S and S.tree_win and vim.api.nvim_win_is_valid(S.tree_win) then
				vim.api.nvim_set_current_win(S.tree_win)
			end
		end, { buffer = buf, nowait = true, desc = "diff-review: ツリーへ戻る" })
	end
end

-- 一覧バッファ ---------------------------------------------------------------

local function list_line(c)
	return ("%s:%d-%d [%s]%s %s"):format(
		c.path,
		c.start_line,
		c.end_line,
		c.side == "base" and "前" or "後",
		c.stale and " (位置ずれ)" or "",
		first_line(c.body)
	)
end

function M.refresh_list()
	local S = state.get()
	if not S or not S.list_buf or not vim.api.nvim_buf_is_valid(S.list_buf) then
		return
	end
	local lines = {}
	for _, c in ipairs(S.comments) do
		lines[#lines + 1] = list_line(c)
	end
	if #lines == 0 then
		lines = { "(コメントなし)" }
	end
	vim.bo[S.list_buf].modifiable = true
	vim.api.nvim_buf_set_lines(S.list_buf, 0, -1, false, lines)
	vim.bo[S.list_buf].modifiable = false
end

local function comment_at_cursor()
	local S = state.get()
	return S.comments[vim.api.nvim_win_get_cursor(0)[1]]
end

function M.edit_at_cursor()
	local c = comment_at_cursor()
	if not c then
		return
	end
	M.input({
		title = ("%s:%d-%d"):format(c.path, c.start_line, c.end_line),
		text = c.body,
		on_submit = function(body)
			c.body = body
			M.render_marks()
		end,
	})
end

function M.delete_at_cursor()
	local S = state.get()
	local idx = vim.api.nvim_win_get_cursor(0)[1]
	if S.comments[idx] then
		table.remove(S.comments, idx)
		M.render_marks()
	end
end

--- コメントを全件削除する (確認あり)。セッションが無ければ退避中のコメントを消す。
function M.clear_all()
	local S = state.get()
	local list = S and S.comments or state.orphans
	if #list == 0 then
		return vim.notify("diff-review: 削除するコメントはありません")
	end
	local n = #list
	if vim.fn.confirm(("コメント %d 件をすべて削除しますか?"):format(n), "&Yes\n&No", 2) ~= 1 then
		return
	end
	if S then
		S.comments = {}
		S.next_id = 1
		M.render_marks()
		M.refresh_list() -- 差分を開いていないと render_marks は一覧を更新しない
	else
		state.orphans = {}
	end
	vim.notify(("diff-review: コメント %d 件を削除しました"):format(n))
end

function M.jump_at_cursor()
	local S = state.get()
	local c = comment_at_cursor()
	if not c then
		return
	end
	if c.stale then
		return vim.notify("diff-review: このコメントは差分の変更で位置を特定できません", vim.log.levels.WARN)
	end
	for _, e in ipairs(S.entries) do
		if e.path == c.path or e.old_path == c.path then
			require(root_name .. ".diffview").show(e)
			local win = c.side == "base" and S.left_win or S.right_win
			if vim.api.nvim_win_is_valid(win) then
				vim.api.nvim_set_current_win(win)
				pcall(vim.api.nvim_win_set_cursor, win, { c.start_line, 0 })
			end
			return
		end
	end
end

--- コメント一覧を開く (レビュータブ下部)。
function M.open_list()
	local S = state.get()
	if not S or not require(root_name .. ".review").is_open() then
		vim.notify("レビューが開かれていません", vim.log.levels.WARN)
		return
	end
	if S.list_buf and vim.api.nvim_buf_is_valid(S.list_buf) then
		local win = vim.fn.bufwinid(S.list_buf)
		if win ~= -1 then
			vim.api.nvim_set_current_win(win)
			return
		end
	end
	vim.api.nvim_set_current_win(S.right_win)
	vim.cmd("botright 10split")
	vim.wo.winfixbuf = false -- 差分ウィンドウから引き継いだ winfixbuf を外す
	local buf = vim.api.nvim_create_buf(false, true)
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].buftype = "nofile"
	vim.bo[buf].filetype = "diff-review-comments"
	vim.api.nvim_win_set_buf(0, buf)
	-- split 元 (差分ウィンドウ) のウィンドウオプションを引き継がない
	vim.wo.diff = false
	vim.wo.scrollbind = false
	vim.wo.cursorbind = false
	vim.wo.foldenable = false
	vim.wo.winhighlight = ""
	vim.wo.winbar = ""
	vim.wo.number = false
	vim.wo.relativenumber = false
	vim.wo.signcolumn = "no"
	vim.wo.winfixheight = true
	S.list_buf = buf
	local k = cfg.get().keys.list
	local function map(lhs, fn, desc)
		if lhs and lhs ~= "" then
			vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, silent = true, desc = "diff-review: " .. desc })
		end
	end
	map(k.edit, M.edit_at_cursor, "コメント編集")
	map(k.delete, M.delete_at_cursor, "コメント削除")
	map(k.clear, M.clear_all, "コメントを全削除")
	map(k.jump, M.jump_at_cursor, "該当箇所へ")
	map(k.copy, function()
		require(root_name .. ".export").copy()
	end, "コピー")
	map(k.close, function()
		vim.cmd("close")
	end, "一覧を閉じる")
	M.refresh_list()
end

return M
