-- コメントの整形とクリップボードへの出力。
local root_name = (...):match("^[^.]+")
local state = require(root_name .. ".state")

local M = {}

--- ファイルごとにまとめた Markdown を返す。戻り値: text, 件数, 該当コード行数
---@param comments DiffReviewComment[]
function M.format(comments)
	local order, by_path = {}, {}
	for _, c in ipairs(comments) do
		if not by_path[c.path] then
			by_path[c.path] = {}
			order[#order + 1] = c.path
		end
		table.insert(by_path[c.path], c)
	end
	local out, lines_total = {}, 0
	for _, path in ipairs(order) do
		local list = by_path[path]
		table.sort(list, function(a, b)
			if a.side ~= b.side then
				return a.side == "base"
			end
			return a.start_line < b.start_line
		end)
		out[#out + 1] = "## " .. path
		out[#out + 1] = ""
		local lang = vim.filetype.match({ filename = path }) or ""
		for _, c in ipairs(list) do
			local range = c.start_line == c.end_line and ("L%d"):format(c.start_line)
				or ("L%d-L%d"):format(c.start_line, c.end_line)
			out[#out + 1] = ("### %s%s"):format(range, c.side == "base" and " (変更前)" or "")
			out[#out + 1] = ""
			-- コード中に ``` があっても壊れないよう、フェンスを十分長くする
			local fence = "```"
			while c.code:find(fence, 1, true) do
				fence = fence .. "`"
			end
			out[#out + 1] = fence .. lang
			out[#out + 1] = c.code
			out[#out + 1] = fence
			out[#out + 1] = ""
			out[#out + 1] = c.body
			out[#out + 1] = ""
			lines_total = lines_total + (c.end_line - c.start_line + 1)
		end
	end
	return vim.trim(table.concat(out, "\n")) .. "\n", #comments, lines_total
end

function M.copy()
	local S = state.get()
	local comments = S and S.comments or state.orphans
	if #comments == 0 then
		vim.notify("コメントがありません", vim.log.levels.WARN)
		return
	end
	local text, n, m = M.format(comments)
	vim.fn.setreg("+", text)
	vim.fn.setreg('"', text)
	vim.notify(("%d 件・%d 行をコピーしました"):format(n, m))
end

return M
