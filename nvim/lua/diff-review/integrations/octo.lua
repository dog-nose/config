-- octo.nvim 連携 (他プラグインへの依存はここに閉じ込める)。
-- 保留中レビューにコメントを追加し、提出は octo 側 (:Octo review submit) に任せる。
local root_name = (...):match("^[^.]+")
local state = require(root_name .. ".state")

local M = {}

local function err(msg)
	vim.notify("diff-review: " .. msg, vim.log.levels.ERROR)
end

--- PR コメントに送れる状態か。(ok, 理由)
function M.available()
	local S = state.get()
	if not S then
		return false, "レビューが開かれていません"
	end
	if S.base.kind ~= "branch" then
		return false, "base がブランチ分岐点のときだけ PR に送れます (HEAD 差分はクリップボードのみ)"
	end
	if not pcall(require, "octo") then
		return false, "octo.nvim が見つかりません"
	end
	return true
end

local function current_review()
	local ok, reviews = pcall(require, "octo.reviews")
	if not ok then
		return nil
	end
	local review = reviews.get_current_review()
	if review and review.id and review.id ~= -1 then
		return review
	end
	return nil
end

--- 溜めたコメントを保留中レビューへ追加する。
function M.send()
	local ok, why = M.available()
	if not ok then
		return err(why)
	end
	local S = state.get()
	if #S.comments == 0 then
		return err("コメントがありません")
	end
	local review = current_review()
	if not review then
		-- レビューが未開始なら octo に開始させ、準備ができたら再実行してもらう
		vim.cmd("Octo review start")
		vim.notify("diff-review: octo のレビュー開始後、もう一度 PR 送信を実行してください")
		return
	end
	local gh = require("octo.gh")
	local mutations = require("octo.gh.mutations")
	local total, sent, failed = #S.comments, 0, 0
	local function finish()
		if sent + failed < total then
			return
		end
		local msg = ("PR の保留中レビューに %d/%d 件追加しました"):format(sent, total)
		if sent > 0 then
			msg = msg .. " (提出は :Octo review submit)"
		end
		vim.notify(msg, failed > 0 and vim.log.levels.WARN or vim.log.levels.INFO)
	end
	for _, c in ipairs(S.comments) do
		local input = {
			pullRequestReviewId = review.id,
			body = c.body,
			path = c.path,
			side = c.side == "base" and "LEFT" or "RIGHT",
			line = c.end_line,
		}
		if c.start_line ~= c.end_line then
			input.startLine = c.start_line
			input.startSide = input.side
		end
		gh.api.graphql({
			query = mutations.add_pull_request_review_thread,
			F = { input = input },
			opts = {
				cb = gh.create_callback({
					failure = function(e)
						failed = failed + 1
						vim.notify("diff-review: " .. tostring(e), vim.log.levels.ERROR)
						finish()
					end,
					success = function()
						sent = sent + 1
						finish()
					end,
				}),
			},
		})
	end
end

function M.submit()
	if not current_review() then
		return err("octo のレビューが開始されていません")
	end
	require("octo.reviews").submit_review()
end

return M
