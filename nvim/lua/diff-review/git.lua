-- git 操作。status / diff / merge-base / 親ブランチ探索 (非同期)。
local M = {}

local function cmd(args)
	return vim.list_extend({ "git" }, args)
end

--- 同期実行。成功時は stdout、失敗時は nil, stderr。
function M.run(args, cwd)
	local r = vim.system(cmd(args), { text = true, cwd = cwd }):wait()
	if r.code ~= 0 then
		return nil, r.stderr
	end
	return r.stdout
end

--- 非同期実行。cb(stdout|nil, stderr) はメインループ上で呼ばれる。
function M.run_async(args, cwd, cb)
	vim.system(
		cmd(args),
		{ text = true, cwd = cwd },
		vim.schedule_wrap(function(r)
			if r.code ~= 0 then
				cb(nil, r.stderr)
			else
				cb(r.stdout)
			end
		end)
	)
end

function M.root(cwd)
	local out = M.run({ "rev-parse", "--show-toplevel" }, cwd)
	if not out then
		return nil
	end
	return vim.trim(out)
end

function M.current_branch(root)
	local out = M.run({ "branch", "--show-current" }, root)
	return out and vim.trim(out) or ""
end

function M.is_dirty(root)
	local out = M.run({ "status", "--porcelain" }, root)
	return out ~= nil and out ~= ""
end

function M.local_branches(root)
	local out = M.run({ "for-each-ref", "--format=%(refname:short)", "refs/heads" }, root)
	local res = {}
	for _, b in ipairs(vim.split(out or "", "\n", { plain = true, trimempty = true })) do
		res[#res + 1] = b
	end
	return res
end

---@class DiffReviewBranch
---@field ref string      refname:short (例: main, origin/main)
---@field remote boolean
---@field date string     最終コミットの相対日時
---@field subject string  最終コミットの件名

--- base 候補のブランチ一覧。ローカル → リモートの順で、それぞれ最終コミットが新しい順。
--- リモートの HEAD シンボリック参照 (origin/HEAD) は除く。
---@return DiffReviewBranch[]
function M.branch_candidates(root)
	local out = M.run({
		"for-each-ref",
		"--sort=-committerdate",
		"--format=%(refname)%1f%(refname:short)%1f%(committerdate:relative)%1f%(subject)",
		"refs/heads",
		"refs/remotes",
	}, root)
	local locals, remotes = {}, {}
	for _, line in ipairs(vim.split(out or "", "\n", { plain = true, trimempty = true })) do
		local full, short, date, subject = unpack(vim.split(line, "\31", { plain = true }))
		if full and not full:match("/HEAD$") then
			local remote = vim.startswith(full, "refs/remotes/")
			local b = { ref = short, remote = remote, date = date or "", subject = subject or "" }
			table.insert(remote and remotes or locals, b)
		end
	end
	return vim.list_extend(locals, remotes)
end

---@class DiffReviewEntry
---@field path string       作業ツリー側のパス
---@field old_path string?  rename 元
---@field status string     A M D R U(未追跡)

--- base と作業ツリーの差分ファイル一覧 (未追跡含む)。
---@return DiffReviewEntry[]
function M.changed_files(root, ref)
	local entries, seen = {}, {}
	local out = M.run({ "diff", "--name-status", "-z", "-M", "--no-ext-diff", ref }, root) or ""
	local tok = vim.split(out, "\0", { plain = true })
	local i = 1
	while i <= #tok do
		local s = tok[i]
		if s == "" then
			break
		end
		local code = s:sub(1, 1)
		if code == "R" or code == "C" then
			local old, new = tok[i + 1], tok[i + 2]
			entries[#entries + 1] = { path = new, old_path = old, status = "R" }
			seen[new] = true
			i = i + 3
		else
			local p = tok[i + 1]
			entries[#entries + 1] = { path = p, status = code }
			seen[p] = true
			i = i + 2
		end
	end
	local untracked = M.run({ "ls-files", "--others", "--exclude-standard", "-z" }, root) or ""
	for _, p in ipairs(vim.split(untracked, "\0", { plain = true, trimempty = true })) do
		if not seen[p] then
			entries[#entries + 1] = { path = p, status = "U" }
		end
	end
	table.sort(entries, function(a, b)
		return a.path < b.path
	end)
	return entries
end

local function split_lines(text)
	if text:find("\0", 1, true) then
		return { "<binary file>" }
	end
	local lines = vim.split(text, "\n", { plain = true })
	if lines[#lines] == "" then
		lines[#lines] = nil
	end
	-- CRLF ファイルで左右の改行処理が食い違わないよう、行末の CR は両側で落とす
	for i, l in ipairs(lines) do
		lines[i] = l:gsub("\r$", "")
	end
	return lines
end

--- ref 時点のファイル内容 (行リスト)。無ければ {}。
function M.file_at(root, ref, path)
	local out = M.run({ "show", ref .. ":" .. path }, root)
	return out and split_lines(out) or {}
end

--- 作業ツリー上のファイル内容 (行リスト)。
function M.worktree_file(root, path)
	local f = io.open(root .. "/" .. path, "rb")
	if not f then
		return {}
	end
	local text = f:read("*a")
	f:close()
	return split_lines(text)
end

function M.merge_base(root, a, b)
	local out = M.run({ "merge-base", a, b }, root)
	return out and vim.trim(out) or nil
end

--- 現在のブランチから最も近い親ローカルブランチを非同期に探す。
--- 各ブランチとの merge-base から HEAD までのコミット数が最小のもの。同点は main / master 優先。
--- HEAD が既にそのブランチに含まれる (差が 0 コミット) ものは親とみなさない。
---@param cb fun(result: {branch: string, merge_base: string}|nil)
function M.find_parent(root, cb)
	local current = M.current_branch(root)
	local cands = {}
	for _, b in ipairs(M.local_branches(root)) do
		if b ~= current then
			cands[#cands + 1] = b
		end
	end
	if #cands == 0 then
		return cb(nil)
	end
	local pending, results = #cands, {}
	local function done()
		pending = pending - 1
		if pending > 0 then
			return
		end
		local best
		for _, r in ipairs(results) do
			local better = not best or r.count < best.count
			if best and r.count == best.count then
				local function pref(x)
					return (x == "main" or x == "master") and 0 or 1
				end
				better = pref(r.branch) < pref(best.branch) or (pref(r.branch) == pref(best.branch) and r.branch < best.branch)
			end
			if better then
				best = r
			end
		end
		cb(best and { branch = best.branch, merge_base = best.merge_base } or nil)
	end
	for _, b in ipairs(cands) do
		M.run_async({ "merge-base", b, "HEAD" }, root, function(mb)
			mb = mb and vim.trim(mb)
			if not mb or mb == "" then
				return done()
			end
			M.run_async({ "rev-list", "--count", mb .. "..HEAD" }, root, function(n)
				n = tonumber(n and vim.trim(n))
				if n and n > 0 then
					results[#results + 1] = { branch = b, merge_base = mb, count = n }
				end
				done()
			end)
		end)
	end
end

return M
