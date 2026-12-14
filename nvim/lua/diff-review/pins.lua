-- プロジェクトごとに固定した base (ブランチ名 or "HEAD") の保存。
-- キーは git の共通ディレクトリ (worktree が違っても同じリポジトリなら共有)。
-- 保存先: stdpath("state")/<プラグイン名>/bases.json
local root_name = (...):match("^[^.]+")
local cfg = require(root_name .. ".config")
local git = require(root_name .. ".git")

local M = {}

local function file()
	return vim.fn.stdpath("state") .. "/" .. cfg.name .. "/bases.json"
end

local function load()
	local f = io.open(file(), "r")
	if not f then
		return {}
	end
	local text = f:read("*a")
	f:close()
	local ok, data = pcall(vim.json.decode, text)
	return (ok and type(data) == "table") and data or {}
end

local function save(data)
	vim.fn.mkdir(vim.fn.fnamemodify(file(), ":h"), "p")
	local f, err = io.open(file(), "w")
	if not f then
		return false, err
	end
	f:write(vim.json.encode(data))
	f:close()
	return true
end

--- リポジトリの識別子 (共通 .git ディレクトリの絶対パス)。
local keys = {} -- root -> key (ツリー描画のたびに git を呼ばないよう覚えておく)
local function key(root)
	if not keys[root] then
		local out = git.run({ "rev-parse", "--path-format=absolute", "--git-common-dir" }, root)
		keys[root] = out and vim.trim(out) or root
	end
	return keys[root]
end

--- 固定された base。無ければ nil。
---@return string|nil
function M.get(root)
	return load()[key(root)]
end

---@param ref string|nil ブランチ名 or "HEAD"。nil で解除
function M.set(root, ref)
	local data = load()
	data[key(root)] = ref
	return save(data)
end

return M
