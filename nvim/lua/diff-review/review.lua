-- レビューセッションのライフサイクル (開く・閉じる・再計算・base 選択)。
local root_name = (...):match("^[^.]+")
local state = require(root_name .. ".state")
local git = require(root_name .. ".git")

local M = {}

local function tree() return require(root_name .. ".tree") end
local function pins() return require(root_name .. ".pins") end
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
	diffview().ensure_panes()
	S.entries = git.changed_files(S.root, S.base.ref)
	tree().render()
	diffview().reload()
	require(root_name .. ".comments").revalidate_all()
end

--- ref ("HEAD" or ブランチ名) から base を作る。ブランチは HEAD との merge-base を基準にする。
---@return table|nil base, string|nil err
local function resolve_base(root, ref)
	if ref == "HEAD" then
		return { kind = "head", ref = "HEAD", label = "HEAD" }
	end
	local mb = git.merge_base(root, ref, "HEAD")
	if not mb then
		return nil, ref .. " との merge-base が見つかりません"
	end
	return { kind = "branch", ref = mb, label = ref }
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
		diffview().ensure_panes()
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
	-- プロジェクトで固定した base があれば最優先 (自動探索はしない)
	local pinned = pins().get(root)
	if pinned then
		local base, err = resolve_base(root, pinned)
		if base then
			S.base, S.base_manual = base, true
		else
			pinned = nil
			notify(("固定した base「%s」を使えません (%s)。自動で決めます"):format(pins().get(root), err), vim.log.levels.WARN)
		end
	end
	M.refresh()
	if not pinned and not git.is_dirty(root) then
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

--- base を設定して再計算する。ref が "HEAD" なら未コミットの変更、それ以外はそのブランチとの merge-base。
--- pin が true ならプロジェクトの固定 base としても保存する。
local function apply_base(S, ref, pin)
	if state.get() ~= S or not M.is_open() then
		return
	end
	local base, err = resolve_base(S.root, ref)
	if not base then
		return notify(err, vim.log.levels.ERROR)
	end
	if pin then
		local ok, perr = pins().set(S.root, ref)
		if not ok then
			return notify("base を固定できません: " .. tostring(perr), vim.log.levels.ERROR)
		end
		notify(("base「%s」をこのプロジェクトに固定しました"):format(ref))
	end
	S.base_manual = true
	S.token = S.token + 1 -- 実行中の自動探索を無効化
	S.searching = false
	S.base = base
	M.refresh()
end

local HEAD_LABEL = "HEAD (未コミットの変更)"

--- fzf-lua でブランチを選ぶ。各行は "ref<TAB>説明" で、ref 列だけを検索対象にする。
local function pick_with_fzf(fzf, S, branches)
	local esc = function(code, s)
		return ("\27[%sm%s\27[0m"):format(code, s)
	end
	local current = git.current_branch(S.root)
	local pinned = pins().get(S.root)
	local pin_mark = esc("35", "[固定]")
	local lines = {
		"HEAD\t"
			.. esc("90", "未コミットの変更のみ")
			.. (S.base.kind == "head" and esc("33", "  ← 現在の base") or "")
			.. (pinned == "HEAD" and "  " .. pin_mark or ""),
	}
	for _, b in ipairs(branches) do
		local marks = {}
		if b.ref == pinned then
			marks[#marks + 1] = pin_mark
		end
		if b.ref == current then
			marks[#marks + 1] = esc("32", "(checkout 中)")
		end
		if S.base.kind == "branch" and S.base.label == b.ref then
			marks[#marks + 1] = esc("33", "← 現在の base")
		end
		lines[#lines + 1] = ("%s\t%s  %s %s"):format(
			b.remote and esc("36", b.ref) or b.ref,
			esc("90", b.date),
			b.subject,
			table.concat(marks, " ")
		)
	end

	-- プレビュー: その base で差分に含まれるコミットと、変更ファイルの統計
	local root = vim.fn.shellescape(S.root)
	local preview = table.concat({
		"if [ {1} = HEAD ]; then",
		("git -C %s status --short;"):format(root),
		"else",
		("echo 'commits ({1}..HEAD):'; git -C %s log --oneline --graph --color=always {1}..HEAD;"):format(root),
		("echo; echo 'files:'; git -C %s diff --stat --color=always \"$(git -C %s merge-base {1} HEAD)\";"):format(root, root),
		"fi",
	}, " ")

	local function choose(selected, pin)
		local line = selected and selected[1]
		if not line then
			return
		end
		local ref = line:gsub("\27%[[%d;]*m", ""):match("^[^\t]+")
		-- fzf のウィンドウが閉じてフォーカスが戻ってから差分を描き直す
		vim.schedule(function()
			apply_base(S, ref, pin)
		end)
	end

	fzf.fzf_exec(lines, {
		prompt = "base> ",
		winopts = { title = " DiffReview: base を選択 ", height = 0.6, width = 0.8 },
		fzf_opts = {
			["--ansi"] = true,
			["--delimiter"] = "\t",
			["--nth"] = "1",
			["--no-multi"] = true,
			["--header"] = "Enter: 選択 / Ctrl-S: 選択してこのプロジェクトに固定 / Ctrl-X: 固定を解除\n(ブランチは merge-base からの差分になる)",
		},
		preview = preview,
		actions = {
			["default"] = function(selected)
				choose(selected, false)
			end,
			["ctrl-s"] = function(selected)
				choose(selected, true)
			end,
			["ctrl-x"] = function()
				vim.schedule(M.unpin)
			end,
		},
	})
end

--- base をブランチ (ローカル / リモート) から選び直す (merge-base を基準にする)。
--- fzf-lua が無ければ vim.ui.select にフォールバックする。
function M.select_base()
	local S = state.get()
	if not S or not M.is_open() then
		return notify("レビューが開かれていません", vim.log.levels.WARN)
	end
	local branches = git.branch_candidates(S.root)
	local ok, fzf = pcall(require, "fzf-lua")
	if ok then
		return pick_with_fzf(fzf, S, branches)
	end
	local items = { HEAD_LABEL }
	for _, b in ipairs(branches) do
		items[#items + 1] = b.ref
	end
	vim.ui.select(items, { prompt = "base を選択" }, function(choice)
		if choice then
			apply_base(S, choice == HEAD_LABEL and "HEAD" or choice)
		end
	end)
end

--- 現在の base をこのプロジェクトに固定する (以後開いたときに最初からこの base)。
function M.pin()
	local S = state.get()
	if not S or not M.is_open() then
		return notify("レビューが開かれていません", vim.log.levels.WARN)
	end
	apply_base(S, S.base.label, true)
end

--- このプロジェクトの固定 base を解除する (以後は自動で決める)。
function M.unpin()
	local root = (state.get() or {}).root or git.root(vim.fn.getcwd())
	if not root then
		return notify("git リポジトリではありません", vim.log.levels.ERROR)
	end
	local cur = pins().get(root)
	if not cur then
		return notify("固定された base はありません")
	end
	pins().set(root, nil)
	notify(("base「%s」の固定を解除しました"):format(cur))
	if M.is_open() then
		tree().render()
	end
end

return M
