# diff-review (仮名)

Neovim 用の差分レビューツール。変更ファイルをツリーで一覧し、チェックしながら左右分割の差分を見て、
コメントを溜めてクリップボードまたは PR に出す。ドットファイル内の `lua/diff-review/` に置き、
将来は独立プラグインとして切り出す。プラグイン名はこのフォルダ名 (`config.lua` が導出)、コマンド名は `config.lua` の `command`。

## コマンド

`:DiffReview [sub]` (引数なしで開閉)。グローバルのキー割り当ては持たないので、ユーザーが `keys` などで割り当てる。

| sub | 内容 |
|---|---|
| `toggle` / `open` / `close` | 開閉 (コメントが残っていれば閉じる前に確認) |
| `base` | base をローカルブランチから選び直す (`vim.ui.select`) |
| `refresh` | 変更一覧と差分を再計算 |
| `comments` | コメント一覧バッファ |
| `copy` | コメントを Markdown でクリップボードへ |
| `pr` | octo.nvim の保留中レビューへ追加 (base がブランチ分岐点のときのみ) |
| `pr-submit` | `octo.reviews.submit_review()` を呼ぶ (= `:Octo review submit`) |

## base

- 未コミットの変更あり: HEAD との差分。
- 変更なし: 最も近い親ローカルブランチとの merge-base から現在まで (非同期探索。結果が出るまで HEAD)。
  「最も近い」= merge-base から HEAD までのコミット数が最小 (0 は除外)。同点は main / master 優先。
- `b` / `:DiffReview base` で手動選択 (選ぶと自動探索の結果では上書きしない)。

## キー (既定。`setup({ keys = ... })` で上書き可)

- ツリー: `<Space>` チェック、`<CR>` 開く、`b` base、`r` 再読込、`C` コメント一覧、`Y` コピー、`q` 閉じる
- 差分: `<CR>` (n / x) コメント、`<C-S-e>` ツリーへ戻る、`q` 閉じる
- コメント入力: `<CR>` 確定、`<S-CR>` 改行、`<Esc>` 取消
- 一覧: `<CR>` 編集、`d` 削除、`o` 該当箇所へ、`Y` コピー、`q` 閉じる

## 設定

`setup(opts)` の `tree_width` / `signs` / `colors` / `keys` を参照 (`config.lua` の `defaults`)。

## 追加したい機能

- octo.nvim への依存をやめ、`gh` コマンドで GitHub API を直接呼んで保留中レビューにコメントを追加する
- コメントの自動一時保存 / ブランチ探索の高速化 / CLI エージェントへの直接送信
