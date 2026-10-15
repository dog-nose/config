# oh-my-zshの初期化
export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME="bira"
plugins=(git zsh-completions zsh-syntax-highlighting)
source $ZSH/oh-my-zsh.sh
source $(brew --prefix)/share/zsh-abbr/zsh-abbr.zsh

GHQ_ROOT=$(ghq root | sed -e "s:^$HOME:~:")

# Resolve GHQ_ROOT to its absolute path
my_ghq_root=$(eval echo "$GHQ_ROOT")

# Function to get the current directory, with ghq root adjusted
function _get_prompt_pwd() {
    local current=$(pwd | sed -e "s:^$HOME:~:")
    local github_root="${GHQ_ROOT}/github.com"
    if [[ "$current" =~ ^$github_root ]]; then
        echo $current | perl -pe "s:^$github_root.*?\/: :"
        return
    fi
    if [[ "$current" =~ ^$GHQ_ROOT ]]; then
        echo $current | perl -pe "s:^$GHQ_ROOT\/:󰊢 :"
        return
    fi
    # ~/Documents/project-XXX/XXX-worker → ⚙️XXX-worker
    if [[ "$current" =~ ^~/Documents/project-[^/]+/[^/]+-worker ]]; then
        echo $current | perl -pe 's:^~/Documents/project-[^/]+/([^/]+-worker):⚙️$1:'
        return
    fi
    # ~/Documents → 📄
    if [[ "$current" =~ ^~/Documents ]]; then
        echo $current | perl -pe 's:^~/Documents:📄:'
        return
    fi
    # ~/Downloads → DL
    if [[ "$current" =~ ^~/Downloads ]]; then
        echo $current | perl -pe 's:^~/Downloads:DL:'
        return
    fi
    echo $current | sed -e "s:^~::"
    # if [ "$current" = "~" ]; then
    #     echo $current
    #     return
    # fi

    # local dirname=`dirname $current | sed -e "s:\(\/.\)[^\/]*:\1:g"`
    # local basename=`basename $current`
    # echo "$dirname/$basename"
}

function _get_prompt_user() {
    if git rev-parse --git-dir &>/dev/null; then
        local name=$(git config user.name 2>/dev/null)
        local email=$(git config user.email 2>/dev/null)
        local mail
        if [[ "$email" == "yamawaki@wonderpla.net" ]]; then
            mail="✉️yamawaki"
        else
            mail="✉️${email:0:4}"
        fi
        echo "%B%{$fg[yellow]%} ${name}(${mail})%{$reset_color%} "
    else
        echo "%B%(!.%{$fg[red]%}.%{$fg[green]%}) %n%{$reset_color%} "
    fi
}

## ZSH_THEME="bira"のプロンプト調整
##  biraテーマが読み込まれた後でないと設定が戻ってしまうため、
##  source $ZSH/oh-my-zsh.shの後に設定すること
# submoduleの変更（チェックアウト先コミットの差分含む）をdirty判定から除外する
GIT_STATUS_IGNORE_SUBMODULES=all
local date="%{$reset_color%}%D{%y/%m/%d} %* "
local user='`_get_prompt_user`'
local current_dir=$'%{$fg[blue]%}`_get_prompt_pwd`%{$reset_color%} '
ZSH_THEME_GIT_PROMPT_PREFIX="%{$fg[green]%}"
ZSH_THEME_GIT_PROMPT_SUFFIX="%{$reset_color%} "
ZSH_THEME_GIT_PROMPT_DIRTY="%{$fg[red]%}%{$fg[green]%}"
ZSH_THEME_GIT_PROMPT_CLEAN="%{$fg[green]%}"
# local user_symbol='%(!.#.)'
#╭─2025/07/15 11:40:01  yamawaki ~/Repositories/src/github.com.private/dog-nose/dog-nose/config/zsh fix_other_pc
#╰─$
#
#  owner/repo
#   owner/repo
# 󰊢 github.com/
PROMPT="╭─${conda_prompt}${date}${user}${current_dir}${rvm_ruby}${vcs_branch}${venv_prompt}${kube_prompt}
╰─%B${user_symbol}%b "
# 正常終了は緑の :) 、異常終了は赤の「終了コード ;(」を右プロンプトに表示
RPROMPT="%(?.%{$fg[green]%}:)%{$reset_color%}.%{$fg[red]%}%? ;(%{$reset_color%})"

# Mac固有の設定
if [ "$(uname)" = "Darwin" ]; then
    # tacコマンドをalias
    alias tac="tail -r"
    # homebrewの自動アップデートを無効
    export HOMEBREW_NO_AUTO_UPDATE=1
fi

export FZF_DEFAULT_OPTS='--height 40% --layout=reverse --border'

HISTFILE=${HOME}/.local/state/zsh/history
HISTSIZE=100000
SAVEHIST=1000000
setopt hist_ignore_all_dups
setopt hist_ignore_dups
setopt inc_append_history
setopt share_history
setopt EXTENDED_HISTORY
setopt hist_ignore_space

zle -N my-source-file-selection
zle -N my-history-selection
bindkey '^r' history-incremental-search-backward
bindkey '\e[91;5u' my-source-file-selection
bindkey '^R' my-history-selection

function my-history-selection() {
    BUFFER=$(history -n 1 | sed '1!G;h;$!d' | awk '!a[$0]++' | fzf --no-sort --color 'border:#A3BE8C')
    CURSOR=$#BUFFER
    zle reset-prompt
}

function my-source-file-selection() {
    local selected_dir=$(ghq list -p | fzf --color 'border:#D08770')
    if [ -n "$selected_dir" ]; then
        BUFFER="cd ${selected_dir}"
        zle accept-line
    else
        zle clear-screen
    fi
}

function wcd() {
    local dir
    dir=$(git worktree list |
        fzf --height 40% --reverse --prompt='worktree> ' \
            --preview 'git -C {1} log --oneline -10 --color=always' |
        awk '{print $1}')
    [[ -n "$dir" ]] && cd "$dir"
}

alias Tmux='if tmux has-session -t 0 2>/dev/null; then tmux attach -t 0; else tmux new -s 0; fi'

function remote-list() {
    ssh_host=$(grep -iEh "^Host[[:space:]]" ~/.ssh/config | sed -e 's/Host[[:space:]]\(.*\)/\1/i' | tr ' ' '\n' | grep -v -e '[*?]' -e '^[[:space:]]*$' | fzf --prompt="Host\\> " --query="${*}" --select-1 | xargs -n 1)
    if [ ! -z "$ssh_host" ]; then
        echo "Connect " "$ssh_host"
        ssh "$ssh_host"
    fi
}

# 個人用Claude Code(CLAUDE_CONFIG_DIR=~/.claude-personal)は work 配下で起動させない
# 会社支給の claude(設定は ~/.claude)は対象外。シンボリックリンクも解決して判定
# cmux が最初のプロンプト直前に claude 関数を上書きするため、実行直前(preexec)に包み直す
_claude_work_guard() {
    local work_dir="$HOME/Documents/work"
    if [[ "${CLAUDE_CONFIG_DIR:A}" == "${HOME:A}/.claude-personal" && "${PWD:A}/" == "${work_dir:A}/"* ]]; then
        print -u2 "claude: 個人用アカウントは $work_dir 配下では起動できません"
        return 1
    fi
}
_claude_install_guard() {
    [[ "${functions[claude]}" == *_claude_work_guard* ]] && return 0
    if (( $+functions[claude] )); then
        functions[_claude_orig]="${functions[claude]}"
    else
        _claude_orig() { command claude "$@"; }
    fi
    claude() { _claude_work_guard || return 1; _claude_orig "$@"; }
}
autoload -Uz add-zsh-hook
add-zsh-hook preexec _claude_install_guard
_claude_install_guard

abbr -S cl='VISUAL="nvim" claude'
abbr -S cl-o='VISUAL="nvim" claude --model opus'
abbr -S cl-s='VISUAL="nvim" claude --model sonnet'
alias vim='nvim'
alias :q='exit'
abbr -S lvim='NVIM_APPNAME=nvim-lazy nvim'
abbr -S lg='lazygit'
abbr -S tig='lazygit'
abbr -S lt1='tree -L 1'
abbr -S lt2='tree -L 2'
alias ghqp='GHQ_ROOT=$HOME/Documents/personal/repositories/src ghq get'

# ghq get を owner で振り分ける
#   Wonderplanet / YHiroyuki → work root (github.com)
#   それ以外                 → personal root (SSH Host別名 github.com.private)
# get 以外のサブコマンドや github 以外のホストはそのまま ghq に渡す
function ghq() {
    if [[ "$1" != "get" ]]; then
        command ghq "$@"
        return
    fi
    local -a flags
    local target arg
    for arg in "${@:2}"; do
        if [[ "$arg" == -* ]]; then flags+=("$arg"); else target="$arg"; fi
    done
    # owner/repo の形か github.com(.private) の URL 以外は対象外
    local rest="${target#ssh://}"
    rest="${rest#https://}"; rest="${rest#http://}"; rest="${rest#git@}"
    if [[ "$rest" =~ '^github\.com(\.private)?[:/]' ]]; then
        rest="${rest#*[:/]}"
    elif [[ ! "$rest" =~ '^[^/:@.]+/[^/:@]+$' ]]; then
        command ghq "$@"
        return
    fi
    local owner="${rest%%/*}" repo="${rest#*/}"
    repo="${repo%.git}"; repo="${repo%%/*}"
    case "${owner:l}" in
        wonderplanet|yhiroyuki)
            command ghq get "${flags[@]}" "git@github.com:${owner}/${repo}.git" ;;
        *)
            GHQ_ROOT="$HOME/Documents/personal/repositories/src" \
                command ghq get "${flags[@]}" "git@github.com.private:${owner}/${repo}.git" ;;
    esac
}
if [[ -n ${EDITOR} ]]; then
    alias vim=${EDITOR}
    alias nvim=${EDITOR}
fi

if [ -e '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh' ]; then
    . '/nix/var/nix/profiles/default/etc/profile.d/nix-daemon.sh'
fi
