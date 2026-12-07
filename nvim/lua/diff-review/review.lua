-- レビューセッションのライフサイクル (開く・閉じる・再計算・base 選択)。
local root_name = (...):match("^[^.]+")
local state = require(root_name .. ".state")
local git = require(root_name .. ".git")

local M = {}

local function tree() return require(root_name .. ".tree") end
local function diffview() return require(root_name .. ".diffview") end

local function notify(msg, level)
	vim.notify("diff-review: " .. msg, level or vim.log.levels.INFO)
end

local function valid(S)
	return S ~= nil and S.tab ~= nil and vim.api.nvim_tabpage_is_valid(S.tab)
end

local function layout_ok(S)
	for _, w in ipairs({ S.tree_win, S.left_win, S.right_win }) do
		if not (w and vim.api.nvim_win_is_valid(w)) then
			return false
		end
	end
	return true
end

--- セッションを終了する。:tabclose など確認を挟めない経路でコメントが残った場合は退避して知らせる。
local function end_session(S, close_tab)
	if state.get() ~= S then
		return
	end
	if #S.comments > 0 then
		state.orphans = vim.deepcopy(S.comments)
		notify(("コメント %d 件を保持しています (:DiffReview copy でコピー可)"):format(#S.comments), vim.log.levels.WARN)
	end
	if close_tab and valid(S) then
		if #vim.api.nvim_list_tabpages() == 1 then
			vim.cmd("tabnew")
		end
		pcall(vim.cmd, vim.api.nvim_tabpage_get_number(S.tab) .. "tabclose")
	end
	state.reset()
end

--- 開いているセッションがあれば true。ウィンドウが失われていたら終了扱いにする。
function M.is_open()
	local S = state.get()
	if not S then
		return false
	end
	if not valid(S) then
		end_session(S, false)
		return false
	end
	if not layout_ok(S) then
		notify("レイアウトが崩れたためレビューを終了しました", vim.log.levels.WARN)
		end_session(S, true)
		return false
	end
	return true
end

--- 変更ファイル一覧と差分を base に合わせて再計算する。
function M.refresh()
	if not M.is_open() then
		return
	end
	local S = state.get()
	S.entries = git.changed_files(S.root, S.base.ref)
	tree().render()
	diffview().reload()
	require(root_name .. ".comments").revalidate_all()
end

local function search_parent(S)
	S.token = S.token + 1
	local token = S.token
	S.searching = true
	tree().render()
	git.find_parent(S.root, function(res)
		if state.get() ~= S or S.token ~= token then
			return
		end
		S.searching = false
		-- 探索中にユーザーが base を選んだ / 変更が発生した場合は上書きしない
		if res and not S.base_manual and not git.is_dirty(S.root) then
			S.base = { kind = "branch", ref = res.merge_base, label = res.branch }
			M.refresh()
		else
			tree().render()
		end
	end)
end

function M.open()
	if M.is_open() then
		vim.api.nvim_set_current_tabpage(state.get().tab)
		return
	end
	local root = git.root(vim.fn.getcwd())
	if not root then
		return notify("git リポジトリではありません", vim.log.levels.ERROR)
	end
	local S = state.new(root)
	diffview().create_layout()
	if #state.orphans > 0 then
		-- 確認なしに閉じられたときの退避分を復元 (位置は再検証される)
		S.comments = state.orphans
		S.next_id = #S.comments + 1
		for i, c in ipairs(S.comments) do
			c.id = i
		end
		state.orphans = {}
		notify(("前回のコメント %d 件を復元しました"):format(#S.comments))
	end
	M.refresh()
	if not git.is_dirty(root) then
		-- 未コミットの変更がなければ最も近い親ブランチを非同期に探す (結果が出るまでは HEAD)
		search_parent(S)
	end
	local aug = vim.api.nvim_create_augroup(require(root_name .. ".config").name .. "-session", { clear = true })
	vim.api.nvim_create_autocmd("TabClosed", {
		group = aug,
		callback = function()
			if state.get() == S and not vim.api.nvim_tabpage_is_valid(S.tab) then
				end_session(S, false)
			end
		end,
	})
	-- :q / :qall でも、コメントが残っていれば確認する (拒否時はエラーで中断)。
	-- ペインを 1 つ閉じるとレイアウトが崩れてセッション終了になるため、ペイン数に関わらず確認する
	vim.api.nvim_create_autocmd("QuitPre", {
		group = aug,
		callback = function()
			if state.get() ~= S or vim.api.nvim_get_current_tabpage() ~= S.tab then
				return
			end
			if #S.comments > 0 then
				local ok = vim.fn.confirm(("コメントが %d 件あります。破棄して閉じますか?"):format(#S.comments), "&Yes\n&No", 2)
				if ok ~= 1 then
					error("diff-review: コメントが残っているため中断しました", 0)
				end
				S.comments = {}
			end
		end,
	})
end

--- セッションを閉じる。コメントが残っていれば確認する。
function M.close()
	local S = state.get()
	if not S then
		return true
	end
	if valid(S) and #S.comments > 0 then
		local n = #S.comments
		local ok = vim.fn.confirm(("コメントが %d 件あります。破棄して閉じますか?"):format(n), "&Yes\n&No", 2)
		if ok ~= 1 then
			return false
		end
	end
	S.comments = {} -- 破棄を確認済み
	end_session(S, true)
	return true
end

function M.toggle()
	if M.is_open() then
		M.close()
	else
		M.open()
	end
end

--- base をローカルブランチから選び直す (merge-base を基準にする)。
function M.select_base()
	local S = state.get()
	if not S or not M.is_open() then
		return notify("レビューが開かれていません", vim.log.levels.WARN)
	end
	local items = { { label = "HEAD (未コミットの変更)", kind = "head" } }
	for _, b in ipairs(git.local_branches(S.root)) do
		items[#items + 1] = { label = b, kind = "branch", branch = b }
	end
	vim.ui.select(items, {
		prompt = "base を選択",
		format_item = function(it)
			return it.label
		end,
	}, function(choice)
		if not choice or state.get() ~= S then
			return
		end
		S.base_manual = true
		S.token = S.token + 1 -- 実行中の自動探索を無効化
		S.searching = false
		if choice.kind == "head" then
			S.base = { kind = "head", ref = "HEAD", label = "HEAD" }
		else
			local mb = git.merge_base(S.root, choice.branch, "HEAD")
			if not mb then
				return notify(choice.branch .. " との merge-base が見つかりません", vim.log.levels.ERROR)
			end
			S.base = { kind = "branch", ref = mb, label = choice.branch }
		end
		M.refresh()
	end)
end

return M
