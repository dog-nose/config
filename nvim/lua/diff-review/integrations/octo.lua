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
	if require(root_name .. ".git").is_dirty(S.root) then
		return false, "未コミットの変更があるため、PR の行番号と一致しません (コミット・push 後に実行してください)"
	end
	if not pcall(require, "octo") then
		return false, "octo.nvim が見つかりません"
	end
	return true
end

local function origin_repo(root)
	local url = require(root_name .. ".git").run({ "remote", "get-url", "origin" }, root)
	url = url and vim.trim(url):gsub("%.git$", "")
	return url and url:match("[:/]([^:/]+/[^:/]+)$")
end

--- 現在のブランチ・リポジトリの PR に対して開始済み (保留中) の octo レビューを探す。
--- octo のレビューはタブごとに管理されるため、diff-review のタブとは別タブにあることが多い。
--- 戻り値: review, tabpage。候補が 0 または複数のときは nil, 理由。
local function current_review()
	local ok, reviews = pcall(require, "octo.reviews")
	if not ok then
		return nil, "octo.nvim が見つかりません"
	end
	local S = state.get()
	local branch = require(root_name .. ".git").current_branch(S.root)
	local repo = origin_repo(S.root)
	local found, tab = nil, nil
	for t, review in pairs(reviews.reviews or {}) do
		local pr = review.pull_request
		if review.id and review.id ~= -1 and pr and pr.head_ref_name == branch then
			local same_repo = not repo or not pr.repo or pr.repo:lower() == repo:lower()
			if same_repo then
				if found then
					return nil, "対象の octo レビューが複数あります。不要なレビュータブを閉じてください"
				end
				found, tab = review, tonumber(t)
			end
		end
	end
	return found, tab
end

--- PR のコミットとローカルが一致しているか。(ok, 理由)
local function verify_commits(review)
	local S = state.get()
	local pr = review.pull_request
	local head = require(root_name .. ".git").run({ "rev-parse", "HEAD" }, S.root)
	head = head and vim.trim(head)
	if pr.right and pr.right.commit and head ~= pr.right.commit then
		return false, "ローカルの HEAD が PR の最新コミットと一致しません (push / 同期後に実行してください)"
	end
	if pr.left and pr.left.commit and S.base.ref ~= pr.left.commit then
		return false,
			("base「%s」の分岐点 (%s) が PR の分岐点 (%s) と一致しません。:DiffReview base で PR の base ブランチを選んでください"):format(
				S.base.label,
				S.base.ref:sub(1, 7),
				pr.left.commit:sub(1, 7)
			)
	end
	return true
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
	local review, why2 = current_review()
	if not review then
		if why2 and type(why2) == "string" then
			return err(why2)
		end
		-- octo は現在のタブをレビュー用に作り替えるため、diff-review のタブでは開始しない
		return err("このブランチの PR の保留中レビューがありません。別タブで :Octo review start してから再実行してください")
	end
	local commits_ok, why3 = verify_commits(review)
	if not commits_ok then
		return err(why3)
	end
	require(root_name .. ".comments").revalidate_all()
	local targets, stale = {}, 0
	for _, c in ipairs(S.comments) do
		if c.stale then
			stale = stale + 1
		else
			targets[#targets + 1] = c
		end
	end
	if stale > 0 then
		vim.notify(("diff-review: 位置ずれのコメント %d 件は PR に送りません"):format(stale), vim.log.levels.WARN)
	end
	if #targets == 0 then
		return err("送信できるコメントがありません")
	end
	local gh = require("octo.gh")
	local mutations = require("octo.gh.mutations")
	local total, sent, failed = #targets, 0, 0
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
	for _, c in ipairs(targets) do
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
	if not state.get() then
		return err("レビューが開かれていません")
	end
	local review, tab = current_review()
	if not review then
		return err(type(tab) == "string" and tab or "このブランチの PR に対する octo のレビューが開始されていません")
	end
	-- octo はタブごとにレビューを持つので、そのタブへ移ってから提出する
	vim.api.nvim_set_current_tabpage(tab)
	require("octo.reviews").submit_review()
end

return M
