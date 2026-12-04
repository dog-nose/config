-- 左右分割の差分表示。背景ハイライトを消し、符号列に +/- を出す。
local root_name = (...):match("^[^.]+")
local cfg = require(root_name .. ".config")
local state = require(root_name .. ".state")
local git = require(root_name .. ".git")

local M = {}
local ns = vim.api.nvim_create_namespace("diff-review-signs")

function M.setup_highlights()
	local c = cfg.get().colors
	local function hl(name, def)
		def = vim.deepcopy(def)
		def.default = nil
		vim.api.nvim_set_hl(0, name, def)
	end
	hl("DiffReviewSignAdd", c.sign_add)
	hl("DiffReviewSignDelete", c.sign_delete)
	hl("DiffReviewTextLeft", c.text_left)
	hl("DiffReviewTextRight", c.text_right)
	hl("DiffReviewComment", c.comment)
	hl("DiffReviewChecked", c.checked)

	-- 差分ウィンドウだけ DiffAdd/Delete/Change の背景を消し、DiffText を左右で色分けする。
	-- winhighlight はフロートなど新規ウィンドウに引き継がれて他プラグイン (noice 等) を壊すため、
	-- ウィンドウ単位の highlight namespace を使う。
	local none = { fg = "NONE", bg = "NONE" }
	for side, text in pairs({ left = c.text_left, right = c.text_right }) do
		local ns_id = vim.api.nvim_create_namespace(cfg.name .. "-hl-" .. side)
		vim.api.nvim_set_hl(ns_id, "DiffAdd", none)
		vim.api.nvim_set_hl(ns_id, "DiffDelete", none)
		vim.api.nvim_set_hl(ns_id, "DiffChange", none)
		vim.api.nvim_set_hl(ns_id, "DiffText", vim.tbl_extend("force", { fg = "NONE" }, text))
	end
end

local function scratch()
	local buf = vim.api.nvim_create_buf(false, true)
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].buftype = "nofile"
	vim.bo[buf].swapfile = false
	return buf
end

--- ツリー / 左 / 右の 3 ウィンドウを新しいタブに作る。
function M.create_layout()
	local S = state.get()
	M.setup_highlights()
	vim.cmd("tabnew")
	S.tab = vim.api.nvim_get_current_tabpage()
	local initial = vim.api.nvim_get_current_buf()
	S.tree_win = vim.api.nvim_get_current_win()
	vim.cmd("rightbelow vsplit")
	S.left_win = vim.api.nvim_get_current_win()
	vim.cmd("rightbelow vsplit")
	S.right_win = vim.api.nvim_get_current_win()

	S.tree_buf, S.left_buf, S.right_buf = scratch(), scratch(), scratch()
	vim.api.nvim_win_set_buf(S.tree_win, S.tree_buf)
	vim.api.nvim_win_set_buf(S.left_win, S.left_buf)
	vim.api.nvim_win_set_buf(S.right_win, S.right_buf)
	if vim.api.nvim_buf_is_valid(initial) then
		pcall(vim.api.nvim_buf_delete, initial, { force = true })
	end
	-- タブ名に出るバッファ名 (コマンド名にそろえる。同名は使えないので左右は括弧付き)
	local label = cfg.command
	pcall(vim.api.nvim_buf_set_name, S.tree_buf, label)
	pcall(vim.api.nvim_buf_set_name, S.left_buf, label .. " (base)")
	pcall(vim.api.nvim_buf_set_name, S.right_buf, label .. " (worktree)")
	vim.bo[S.tree_buf].filetype = "diff-review-tree"
	vim.bo[S.left_buf].modifiable = false
	vim.bo[S.right_buf].modifiable = false

	local tw = S.tree_win
	vim.wo[tw].number = false
	vim.wo[tw].relativenumber = false
	vim.wo[tw].signcolumn = "no"
	vim.wo[tw].list = false
	vim.wo[tw].wrap = false
	vim.wo[tw].cursorline = true
	vim.wo[tw].winfixwidth = true
	vim.api.nvim_win_set_width(tw, cfg.get().tree_width)
	-- ツリー幅は固定し、残りを左右の差分で均等に分ける
	vim.cmd("wincmd =")

	for _, w in ipairs({ S.left_win, S.right_win }) do
		vim.wo[w].number = true
		vim.wo[w].relativenumber = false
		vim.wo[w].signcolumn = "yes:1"
		vim.wo[w].wrap = false
		vim.wo[w].foldenable = true
	end
	vim.api.nvim_win_set_hl_ns(S.left_win, vim.api.nvim_create_namespace(cfg.name .. "-hl-left"))
	vim.api.nvim_win_set_hl_ns(S.right_win, vim.api.nvim_create_namespace(cfg.name .. "-hl-right"))

	local comments = require(root_name .. ".comments")
	for _, b in ipairs({ S.left_buf, S.right_buf }) do
		comments.attach_keys(b)
	end
	require(root_name .. ".tree").attach_keys(S.tree_buf)
	vim.api.nvim_set_current_win(S.tree_win)
	M.guard_floats(S)
end

--- 新しく作られたフロート (cmdline ポップアップ等) は作成元ウィンドウのオプションを引き継ぐ。
--- 差分ウィンドウ由来の diff / winbar が漏れて崩れるので、他プラグインのフロートも含めて戻す。
function M.guard_floats(S)
	local aug = vim.api.nvim_create_augroup(cfg.name .. "-float-guard", { clear = true })
	local function fix()
		if state.get() ~= S then
			return
		end
		for _, w in ipairs(vim.api.nvim_tabpage_list_wins(S.tab)) do
			if w ~= S.left_win and w ~= S.right_win and w ~= S.tree_win then
				local wo = vim.wo[w]
				if wo.diff or wo.winbar:find("WORKTREE", 1, true) or wo.winbar:find("BASE ", 1, true) then
					wo.diff = false
					wo.scrollbind = false
					wo.cursorbind = false
					wo.winbar = ""
				end
			end
		end
	end
	vim.api.nvim_create_autocmd({ "WinNew", "WinEnter", "CmdlineEnter" }, {
		group = aug,
		callback = function()
			fix()
			vim.schedule(fix) -- 作成直後はオプションがまだ確定していないことがある
		end,
	})
	vim.api.nvim_create_autocmd("VimResized", {
		group = aug,
		callback = function()
			if state.get() == S and vim.api.nvim_get_current_tabpage() == S.tab then
				vim.cmd("wincmd =")
			end
		end,
	})
end

local function set_lines(buf, lines, path)
	vim.bo[buf].modifiable = true
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modifiable = false
	local ft = vim.filetype.match({ filename = path, buf = buf })
	vim.bo[buf].filetype = ft or ""
	if ft then
		pcall(vim.treesitter.start, buf)
	end
end

--- +/- を符号列に出す。左は削除側、右は追加側 (変更行は左 -、右 +)。
function M.refresh_signs()
	local S = state.get()
	if not S or not S.current then
		return
	end
	for _, b in ipairs({ S.left_buf, S.right_buf }) do
		vim.api.nvim_buf_clear_namespace(b, ns, 0, -1)
	end
	local l = vim.api.nvim_buf_get_lines(S.left_buf, 0, -1, false)
	local r = vim.api.nvim_buf_get_lines(S.right_buf, 0, -1, false)
	local function text(lines)
		-- 中身が空のファイルは 0 行として扱う (バッファ上は空行が 1 つ残るため)
		return #lines == 0 and "" or table.concat(lines, "\n") .. "\n"
	end
	if S.left_empty then
		l = {}
	end
	if S.right_empty then
		r = {}
	end
	local hunks = vim.diff(text(l), text(r), { result_type = "indices" })
	local signs = cfg.get().signs
	local function put(buf, from, count, text, hl)
		for lnum = from, from + count - 1 do
			pcall(vim.api.nvim_buf_set_extmark, buf, ns, lnum - 1, 0, {
				sign_text = text,
				sign_hl_group = hl,
				priority = 200,
			})
		end
	end
	for _, h in ipairs(hunks) do
		local sa, ca, sb, cb = h[1], h[2], h[3], h[4]
		if ca > 0 then
			put(S.left_buf, sa, ca, signs.delete, "DiffReviewSignDelete")
		end
		if cb > 0 then
			put(S.right_buf, sb, cb, signs.add, "DiffReviewSignAdd")
		end
	end
end

--- entry の差分を表示する。
function M.show(entry)
	local S = state.get()
	if not S or not require(root_name .. ".review").is_open() then
		return
	end
	S.current = entry
	local old = entry.old_path or entry.path
	local left = (entry.status == "A" or entry.status == "U") and {} or git.file_at(S.root, S.base.ref, old)
	local right = entry.status == "D" and {} or git.worktree_file(S.root, entry.path)

	for _, w in ipairs({ S.left_win, S.right_win }) do
		vim.api.nvim_win_call(w, function()
			vim.cmd("diffoff")
		end)
	end
	S.left_empty, S.right_empty = #left == 0, #right == 0
	set_lines(S.left_buf, left, old)
	set_lines(S.right_buf, right, entry.path)
	for _, w in ipairs({ S.left_win, S.right_win }) do
		vim.api.nvim_win_call(w, function()
			vim.cmd("normal! gg")
			-- diff を直接 on にするだけでは scrollbind / cursorbind が付かず追従しない
			vim.cmd("diffthis")
		end)
	end
	vim.wo[S.left_win].winbar = ("%%#Comment# BASE %s: %s"):format(S.base.label, old)
	vim.wo[S.right_win].winbar = ("%%#Comment# WORKTREE: %s"):format(entry.path)
	pcall(vim.cmd, "diffupdate")
	M.refresh_signs()
	require(root_name .. ".comments").render_marks()
	if vim.api.nvim_win_is_valid(S.right_win) then
		vim.api.nvim_set_current_win(S.right_win)
		pcall(vim.cmd, "normal! ]c")
	end
end

--- 現在表示中の差分を再計算する (base 変更後など)。
function M.reload()
	local S = state.get()
	if not S or not S.current or not require(root_name .. ".review").is_open() then
		return
	end
	for _, e in ipairs(S.entries) do
		if e.path == S.current.path then
			local cur = vim.api.nvim_get_current_win()
			M.show(e)
			if vim.api.nvim_win_is_valid(cur) then
				vim.api.nvim_set_current_win(cur)
			end
			return
		end
	end
	S.current = nil
	for _, b in ipairs({ S.left_buf, S.right_buf }) do
		vim.bo[b].modifiable = true
		vim.api.nvim_buf_set_lines(b, 0, -1, false, {})
		vim.bo[b].modifiable = false
		vim.api.nvim_buf_clear_namespace(b, ns, 0, -1)
	end
end

return M
