# ============================================================================
#  .zshrc — Git/GitHub Integration & Useful Aliases
# ============================================================================

# ---------------------------------------------------------------------------
#  PATH & Environment
# ---------------------------------------------------------------------------
# Dedupe path/fpath — nested shells re-run this file and would otherwise
# accumulate duplicate entries (nvm bin, ~/.local/bin, ...).
typeset -gU path fpath

# Reuse brew shellenv from a login profile or parent shell when available.
# This configuration targets Apple Silicon Macs with Homebrew in /opt/homebrew.
if [[ -z $HOMEBREW_PREFIX && -x /opt/homebrew/bin/brew ]]; then
  eval "$(/opt/homebrew/bin/brew shellenv zsh)"
fi
export EDITOR="code --wait"
export VISUAL="$EDITOR"
export PAGER="less"
# $LESS is read by the `less` binary on EVERY invocation (git, man, etc.), so
# these options apply everywhere — not just when you type `less` interactively.
#   -R  pass through color escape codes
#   -F  quit immediately if output fits one screen (git's default behavior)
#   --mouse --wheel-lines=1  smooth one-line-per-notch mouse-wheel scrolling
# Note: git defaults to LESS=FRX; we drop X (--no-init) because it conflicts
# with mouse tracking.
export LESS="-R -F --mouse --wheel-lines=1"
export LANG="en_US.UTF-8"

# ---------------------------------------------------------------------------
#  History
# ---------------------------------------------------------------------------
HISTFILE=~/.zsh_history
HISTSIZE=50000
SAVEHIST=50000
setopt HIST_IGNORE_ALL_DUPS   # no duplicate entries
setopt HIST_REDUCE_BLANKS     # trim superfluous blanks
setopt SHARE_HISTORY          # share across sessions; implies incremental
                              # write + import (APPEND/INC_APPEND not needed)

# ---------------------------------------------------------------------------
#  Completion
# ---------------------------------------------------------------------------
# A successful compinit audit can reuse the dump without touching its mtime.
# Track the audit separately so an unchanged dump stays fast after day one.
autoload -Uz compinit
_zdump=${ZDOTDIR:-$HOME}/.zcompdump
_zaudit=("${_zdump}.audit"(Nmh-24))
if [[ -s $_zdump ]] && (( $#_zaudit )); then
  compinit -C -d "$_zdump"
elif compinit -d "$_zdump" && [[ -s $_zdump ]]; then
  : >| "${_zdump}.audit"
fi
unset _zdump _zaudit
zstyle ':completion:*' matcher-list 'm:{a-z}={A-Z}'  # case-insensitive
zstyle ':completion:*' menu select                     # arrow-key menu

# ---------------------------------------------------------------------------
#  _evalcache — cache slow `eval "$(tool init)"` output to disk
# ---------------------------------------------------------------------------
# Sources a cached copy of a tool's init script instead of spawning the tool
# on every startup. The cache is regenerated only when the tool's binary is
# newer than the cache (e.g. after a brew upgrade).
#   usage: _evalcache <name> <command> [args...]
_ZSH_EVALCACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/zsh-evalcache"
_evalcache() {
  local name=$1; shift
  local cache="$_ZSH_EVALCACHE_DIR/${name}.zsh"
  local bin=${commands[$1]} tmp
  if [[ ! -s $cache || -z $bin || $bin -nt $cache ]]; then
    # Generate alongside the cache so other shells always see a complete file.
    # Keep the previous script if generation fails or produces invalid Zsh.
    if command mkdir -p "$_ZSH_EVALCACHE_DIR" && tmp=$(command mktemp "$cache.XXXXXXXX"); then
      {
        if "$@" >| "$tmp" 2>/dev/null && [[ -s $tmp ]] && command zsh -fn "$tmp"; then
          command mv -f "$tmp" "$cache"
        fi
      } always {
        [[ ! -e $tmp ]] || command rm -f "$tmp"
      }
    fi
  fi
  [[ -s $cache ]] && source "$cache"
}

# ---------------------------------------------------------------------------
#  Zoxide — `z <partial>` jumps to frecent dirs, `zi` for fuzzy picker
# ---------------------------------------------------------------------------
if command -v zoxide &>/dev/null; then
  _evalcache zoxide zoxide init zsh
fi

# ---------------------------------------------------------------------------
#  Prompt — Git-aware, context-rich (lightweight, no plugins needed)
# ---------------------------------------------------------------------------
autoload -Uz vcs_info add-zsh-hook
zmodload zsh/datetime
zmodload -F zsh/stat b:zstat   # zstat builtin — mtime checks without spawning `stat`

# Keep vcs_info's detached-HEAD names, operation labels and patch counts.
# Its hook reuses the marks computed by _vcs_prompt.
zstyle ':vcs_info:*' enable git
zstyle ':vcs_info:git:*' check-for-changes false
zstyle ':vcs_info:git:*' formats       ' %F{cyan}(%b%m)%f'
zstyle ':vcs_info:git:*' actionformats ' %F{yellow}(%b|%a%m)%f'
zstyle ':vcs_info:git*+set-message:*' hooks git-prompt
+vi-git-prompt() {
  hook_com[branch]=${hook_com[branch]//\%/%%}
  hook_com[misc]="${_git_changes}${hook_com[misc]}${_git_extra}"
}

_vcs_prompt() {
  # Porcelain doesn't report operations. Find their markers without an extra
  # git process, including when a linked worktree has a relative gitdir file.
  local root=${PWD:A} gitdir=$GIT_DIR
  if [[ -z $gitdir ]]; then
    while [[ ! -e $root/.git ]]; do
      if [[ -f $root/HEAD && -d $root/objects && -d $root/refs ]]; then
        vcs_info
        print -rn -- "$vcs_info_msg_0_"
        return
      fi
      [[ $root == / ]] && return 0
      root=${root:h}
    done
    gitdir=$root/.git
  fi
  if [[ -f $gitdir ]]; then
    local target
    IFS= read -r target < "$gitdir" || [[ -n $target ]] || return 0
    target=${target#gitdir: }
    [[ $target == /* ]] && gitdir=$target || gitdir=${gitdir:h}/$target
  fi

  # Reduce even very large status streams to six fields. Git quotes unusual
  # paths in this format, so only the record type and XY columns matter.
  local branch staged unstaged untracked ahead behind
  command git --no-optional-locks status --porcelain=v2 --branch --ahead-behind \
      --ignore-submodules=dirty 2>/dev/null |
    LC_ALL=C awk '
      $1 == "#" && $2 == "branch.head" { head = $3 }
      $1 == "#" && $2 == "branch.ab" { ahead = $3; behind = -$4 }
      $1 ~ /^[12u]$/ {
        if (substr($2,1,1) != ".") staged = 1
        if (substr($2,2,1) != ".") unstaged = 1
      }
      $1 == "?" { untracked = 1 }
      END { if (head != "") print head, staged+0, unstaged+0, untracked+0, ahead+0, behind+0 }
    ' | read -r branch staged unstaged untracked ahead behind || return 0

  local _git_changes='' _git_extra=''
  (( staged ))    && _git_changes+='%F{green}●%f'
  (( unstaged ))  && _git_changes+='%F{yellow}✚%f'
  (( untracked )) && _git_extra+='%F{red}…%f'
  (( ahead ))     && _git_extra+=" %F{green}↑${ahead}%f"
  (( behind ))    && _git_extra+=" %F{red}↓${behind}%f"

  if [[ $branch == '(detached)' || -f $gitdir/MERGE_HEAD || -f $gitdir/CHERRY_PICK_HEAD ||
        -f $gitdir/BISECT_LOG || -d $gitdir/sequencer || -d $gitdir/rebase-merge ||
        -d $gitdir/rebase-apply || -d $gitdir/patches ]]; then
    vcs_info
    print -rn -- "$vcs_info_msg_0_"
  else
    # A literal % in a branch must survive zsh prompt expansion.
    print -rn -- " %F{cyan}(${branch//\%/%%}${_git_changes}${_git_extra})%f"
  fi
}

# Command duration — exposes $_cmd_duration when last command took ≥2s
_cmd_timer_start() { _cmd_timer=$EPOCHREALTIME }
_cmd_timer_stop() {
  if [[ -n $_cmd_timer ]]; then
    local elapsed=$(( EPOCHREALTIME - _cmd_timer ))
    unset _cmd_timer
    if (( elapsed >= 60 )); then
      _cmd_duration=$(printf '%dm%ds' $(( elapsed / 60 )) $(( elapsed % 60 )))
    elif (( elapsed >= 2 )); then
      _cmd_duration=$(printf '%.1fs' $elapsed)
    else
      _cmd_duration=''
    fi
  else
    _cmd_duration=''
  fi
}
add-zsh-hook preexec _cmd_timer_start
add-zsh-hook precmd  _cmd_timer_stop

# Context segments — computed once per command in precmd, exposed as plain
# variables. Embedding these as $(...) in PROMPT would fork a subshell per
# segment on EVERY redraw (including the async reset-prompt, so everything
# twice), and a forked segment can't cache anything because its variables
# die with the subshell. Each setter leaves its variable empty when the
# segment isn't relevant.

# ssh-ness can't change mid-session — compute once at startup
typeset -g _ssh_seg=''
[[ -n $SSH_CONNECTION || -n $SSH_TTY ]] && _ssh_seg='%F{red}[ssh]%f '

_venv_segment() {
  _venv_seg=''
  [[ -n $VIRTUAL_ENV ]] && _venv_seg="%F{yellow}(${VIRTUAL_ENV:t})%f "
}

# `node --version` costs ~20ms, so cache it per binary path — the version
# only changes when PATH swaps in a different node (e.g. nvm use)
_node_segment() {
  _node_seg=''
  local dir=$PWD
  while [[ $dir != / && -n $dir ]]; do
    if [[ -f $dir/package.json ]]; then
      local bin=${commands[node]}
      [[ -n $bin ]] || return
      if [[ $bin != $_node_seg_bin ]]; then
        typeset -g _node_seg_bin=$bin
        typeset -g _node_seg_ver=$("$bin" --version 2>/dev/null)
      fi
      [[ -n $_node_seg_ver ]] && _node_seg="%F{green}⬢ ${_node_seg_ver}%f "
      return
    fi
    dir=${dir:h}
  done
}

# kubectl re-reads and merges kubeconfigs on every call, so cache the context
# and re-query only when a kubeconfig file's mtime changes
_kube_segment() {
  _kube_seg=''
  [[ -d k8s || -d kubernetes || -f Chart.yaml || -f skaffold.yaml || -f kustomization.yaml ]] || return
  command -v kubectl &>/dev/null || return
  local f sig=''
  local -a mt
  for f in ${(s.:.)${KUBECONFIG:-$HOME/.kube/config}}; do
    zstat -A mt +mtime -- "$f" 2>/dev/null && sig+="$f:${mt[1]};"
  done
  if [[ $sig != $_kube_cfg_sig ]]; then
    typeset -g _kube_cfg_sig=$sig
    typeset -g _kube_ctx=$(kubectl config current-context 2>/dev/null)
  fi
  [[ -n $_kube_ctx ]] && _kube_seg="%F{magenta}⎈ ${_kube_ctx}%f "
}

_aws_segment() {
  _aws_seg=''
  local tfs=( *.tf(N) )
  if (( ${#tfs} )) || [[ -d .terraform ]]; then
    [[ -n $AWS_PROFILE ]] && _aws_seg="%F{yellow}☁ ${AWS_PROFILE}%f "
  fi
}

# Keep at most one Git worker running. Rapid commands request one fresh
# calculation when the old result arrives. Keep the watcher across reloads.
typeset -gi _vcs_async_fd _vcs_async_pending

_vcs_async_start() {
  if (( _vcs_async_fd )); then
    _vcs_async_pending=1
    return
  fi

  exec {_vcs_async_fd}< <(_vcs_prompt) || return
  if ! zle -F "$_vcs_async_fd" _vcs_async_done; then
    exec {_vcs_async_fd}<&-
    _vcs_async_fd=0
  fi
}

_vcs_async_done() {
  local fd=$1 resp
  zle -F "$fd"                          # unregister this watcher
  IFS= read -r -d '' -u "$fd" resp || : # read through EOF
  exec {fd}<&-                          # close our end of the pipe
  _vcs_async_fd=0
  if (( _vcs_async_pending )); then
    _vcs_async_pending=0
    _vcs_async_start
  elif [[ $resp != $vcs_info_msg_0_ ]]; then
    vcs_info_msg_0_=$resp
    zle reset-prompt
  fi
}

# A new directory may be a different repo — blank the git segment instead of
# showing the previous repo's branch while the async worker catches up.
_vcs_chpwd() { vcs_info_msg_0_='' }
add-zsh-hook chpwd _vcs_chpwd

# Refresh the context segments, kick off the async git refresh, and insert a
# blank line before each prompt.
_prompt_precmd() {
  _venv_segment
  _node_segment
  _kube_segment
  _aws_segment
  _vcs_async_start
  print ''
}
add-zsh-hook precmd _prompt_precmd

setopt PROMPT_SUBST

# Two-line prompt
#   line 1: [ssh] ✗exit ⚙jobs (venv) ⬢node ⎈kube ☁aws  user:path (git ●✚…↑↓)
#   line 2: ❯
PROMPT='${_ssh_seg}%(?..%F{red}✗ %?%f )%(1j.%F{yellow}⚙ %j%f .)${_venv_seg}${_node_seg}${_kube_seg}${_aws_seg}%(!.%F{red}.%F{green})%n%f:%F{blue}%~%f${vcs_info_msg_0_}
%F{magenta}❯%f '

# Right prompt — last command duration + clock
RPROMPT='%F{8}${_cmd_duration:+${_cmd_duration} }[%*]%f'

# ---------------------------------------------------------------------------
#  Git Aliases — everyday shortcuts
# ---------------------------------------------------------------------------
alias g="git"
alias gs="git status -sb"
alias ga="git add"
alias gaa="git add --all"
alias gc="git commit -m"
alias gca="git commit --amend --no-edit"
alias gcam="git commit --amend"
alias gco="git checkout"
alias gsw="git switch"
alias gsc="git switch -c"
alias gb="git branch"
alias gba="git branch --all"
alias gbv="git branch -vv"
alias gbd="git branch -d"
alias gbD="git branch -D"
alias gbm="git branch -m"
alias gp="git push"
alias gpf="git push --force-with-lease"
alias gpu="git push -u origin HEAD"
alias gpl="git pull --rebase"
alias gf="git fetch --all --prune"
alias gl="git log --oneline --graph --decorate -20"
alias gla="git log --oneline --graph --decorate --all"
alias glp="git log --pretty=format:'%C(yellow)%h%Creset %C(cyan)%ad%Creset %s %C(green)(%an)%Creset' --date=short"
alias gd="git diff"
alias gds="git diff --staged"
alias gst="git stash"
alias gstp="git stash pop"
alias gstl="git stash list"
alias grb="git rebase"
alias grbi="git rebase -i"
alias grbc="git rebase --continue"
alias grba="git rebase --abort"
alias gm="git merge"
alias gcp="git cherry-pick"
alias gbl="git blame"
alias gt="git tag"
alias grh="git reset HEAD"
alias grhh="git reset --hard HEAD"
alias gclean="git clean -fd"

# ---------------------------------------------------------------------------
#  GitHub CLI (gh) Aliases
# ---------------------------------------------------------------------------
alias ghpr="gh pr create --fill"
alias ghprl="gh pr list"
alias ghprv="gh pr view --web"
alias ghprc="gh pr checkout"
alias ghprm="gh pr merge --squash --delete-branch"
alias ghprs="gh pr status"
alias ghprd="gh pr diff | delta"
alias ghprr="gh pr review"

alias ghi="gh issue create"
alias ghil="gh issue list"
alias ghiv="gh issue view --web"
alias ghis="gh issue status"
alias ghic="gh issue close"

alias ghr="gh repo view --web"
alias ghrc="gh repo clone"
alias ghrf="gh repo fork --clone"
alias ghrn="gh repo create"

alias ghrl="gh release list"
alias ghrelc="gh release create"

alias ghgist="gh gist create"
alias ghgistl="gh gist list"

alias ghw="gh workflow list"
alias ghwr="gh workflow run"
alias ghwv="gh run list"
alias ghwl="gh run view --log"
alias ghwa="gh run watch"

alias ghcs="gh copilot suggest"
alias ghce="gh copilot explain"

# ---------------------------------------------------------------------------
#  Git Functions — compound operations
# ---------------------------------------------------------------------------

# Quick commit: gac "message"
gac() {
  git add --all && git commit -m "$*"
}

# Quick commit & push: gacp "message"
gacp() {
  git add --all && git commit -m "$*" && git push
}

# Create branch, switch, push upstream
gnew() {
  git switch -c "$1" && git push -u origin "$1"
}

# Only delete the remote branch if Git accepted the local deletion.
gdel() {
  if (( $# != 1 )) || [[ -z $1 ]]; then
    print -u2 'Usage: gdel <branch>'
    return 2
  fi
  git branch -d -- "$1" &&
    git push origin --delete "refs/heads/$1" &&
    print -r -- "Deleted branch: $1"
}

# Delete local branches whose upstream is gone (e.g. squash-merged PRs, which
# `git branch -d` can't detect as merged). Asks before deleting.
gbclean() {
  git fetch --prune || return
  local -a gone
  gone=(${(f)"$(git for-each-ref --format='%(refname:short) %(upstream:track)' refs/heads \
    | awk '$2 == "[gone]" {print $1}')"})
  if (( ${#gone} == 0 )); then
    echo "No stale branches."
    return 0
  fi
  printf '%s\n' $gone
  printf 'Delete these %d branch(es)? [y/N] ' ${#gone}
  read -r reply
  [[ $reply == [yY]* ]] && git branch -D $gone
}

# Interactive rebase last N commits: greb 5
greb() {
  git rebase -i "HEAD~${1:-5}"
}

# Show what changed between current branch and main
gdiff-main() {
  local main_branch=$(git symbolic-ref refs/remotes/origin/HEAD 2>/dev/null | sed 's@^refs/remotes/origin/@@')
  : "${main_branch:=main}"
  git diff "${main_branch}...HEAD"
}

# Open PR for current branch in browser
ghpro() {
  gh pr view --web 2>/dev/null || gh pr create --fill --web
}

# Clone and cd into repo: ghclone user/repo
ghclone() {
  gh repo clone "$1" && cd "$(basename "$1" .git)"
}

# List recent branches sorted by last commit
gbr() {
  git for-each-ref --sort=-committerdate refs/heads/ \
    --format='%(color:yellow)%(refname:short)%(color:reset) %(color:green)(%(committerdate:relative))%(color:reset) %(subject)' \
    --count="${1:-10}"
}

# Undo last commit but keep changes staged
gundo() {
  git reset --soft HEAD~1
  echo "Last commit undone. Changes are staged."
}

# Sync current branch with main (rebase)
gsync() {
  local main_branch=$(git symbolic-ref refs/remotes/origin/HEAD 2>/dev/null | sed 's@^refs/remotes/origin/@@')
  : "${main_branch:=main}"
  git fetch origin && git rebase "origin/${main_branch}"
}

# ---------------------------------------------------------------------------
#  General Aliases
# ---------------------------------------------------------------------------
alias ..="cd .."
alias ...="cd ../.."
alias ....="cd ../../.."
# Prefer eza when available (git status, icons, tree), else cross-platform ls
if command -v eza &>/dev/null; then
  alias ll="eza -lah --git --group-directories-first --icons=auto"
  alias la="eza -a --group-directories-first --icons=auto"
  alias l="eza --icons=auto"
  alias lt="eza --tree --level=2 --git-ignore --icons=auto"
elif ls --color=auto / &>/dev/null; then
  alias ll="ls -lAhF --color=auto"
  alias la="ls -A --color=auto"
  alias l="ls -CF --color=auto"
else
  alias ll="ls -lAhFG"
  alias la="ls -AG"
  alias l="ls -CFG"
fi
alias cls="clear"
alias mkdir="mkdir -pv"
alias cp="cp -iv"
alias mv="mv -iv"
alias rm="rm -iv"
alias df="df -h"
alias du="du -sh"
alias grep="grep --color=auto"
# less options (mouse-wheel scroll + color) are set globally via $LESS in the
# PATH & Environment block above, so they apply to git, man, and every pager.
alias ports="lsof -i -P -n | grep LISTEN"
alias myip="curl -s ifconfig.me"
alias weather="curl -s wttr.in/?format=3"
alias path='echo $PATH | tr ":" "\n" | nl'
alias reload="source ~/.zshrc && echo '✓ .zshrc reloaded'"

# ---------------------------------------------------------------------------
#  Directory Bookmarks
# ---------------------------------------------------------------------------
alias projects="cd ~/Projects"
alias repos="cd ~/Repos"
if [[ -d ~/Repositories ]]; then
  [[ -d ~/Projects ]] || alias projects="cd ~/Repositories"
  [[ -d ~/Repos ]] || alias repos="cd ~/Repositories"
fi
alias desk="cd ~/Desktop"
alias dl="cd ~/Downloads"

# ---------------------------------------------------------------------------
#  Dev Shortcuts
# ---------------------------------------------------------------------------
alias py="python3"
# Keep pip tied to the selected interpreter, including an activated venv.
alias pip="python3 -m pip"
alias serve="python3 -m http.server 8000"
alias json="python3 -m json.tool"
alias k="kubectl"
alias tf="terraform"
alias nr="npm run"
alias ni="npm install"

# ---------------------------------------------------------------------------
#  Colima & Docker
# ---------------------------------------------------------------------------
# Colima — lightweight container runtime for macOS
alias col="colima"
alias cols="colima start"
alias colst="colima stop"
alias colk="colima stop"
alias colr="colima start --force"
alias colls="colima list"
alias colssh="colima ssh"
alias colds="colima delete"
alias colstat="colima status"

# Docker — container management
alias d="docker"
alias dps="docker ps"
alias dpsa="docker ps -a"
alias di="docker images"
alias drm="docker rm"
alias drmi="docker rmi"
alias dex="docker exec -it"
alias drun="docker run --rm -it"
alias dlogs="docker logs -f"
alias dstop="docker stop"
alias dstart="docker start"
alias dinsp="docker inspect"
alias dprune="docker system prune -f"
alias dprunea="docker system prune -af"
alias dvol="docker volume ls"
alias dnet="docker network ls"
alias dpull="docker pull"
alias dbuild="docker build -t"

# Docker Compose
alias dc="docker compose"
alias dcu="docker compose up -d"
alias dcd="docker compose down"
alias dcr="docker compose restart"
alias dcl="docker compose logs -f"
alias dcps="docker compose ps"
alias dcb="docker compose build"
alias dcpull="docker compose pull"
alias dcexec="docker compose exec"

# ---------------------------------------------------------------------------
#  Extraction helper
# ---------------------------------------------------------------------------
extract() {
  if [ -f "$1" ]; then
    case "$1" in
      *.tar.bz2)  tar xjf "$1"   ;;
      *.tar.gz)   tar xzf "$1"   ;;
      *.tar.xz)   tar xJf "$1"   ;;
      *.bz2)      bunzip2 "$1"   ;;
      *.gz)       gunzip "$1"    ;;
      *.tar)      tar xf "$1"    ;;
      *.tbz2)     tar xjf "$1"   ;;
      *.tgz)      tar xzf "$1"   ;;
      *.zip)      unzip "$1"     ;;
      *.7z)       7z x "$1"      ;;
      *.rar)      unrar x "$1"   ;;
      *)          echo "'$1' cannot be extracted" ;;
    esac
  else
    echo "'$1' is not a valid file"
  fi
}

# ---------------------------------------------------------------------------
#  GitHub CLI Completion (if gh is installed)
# ---------------------------------------------------------------------------
if command -v gh &>/dev/null; then
  _evalcache gh gh completion -s zsh
fi

# ---------------------------------------------------------------------------
#  Theme — the terminal profile's own ANSI colors
# ---------------------------------------------------------------------------
# Every tool here runs on the 16 ANSI colors the terminal profile defines, so
# switching Terminal.app profiles restyles them with it. Two settings sit
# outside that: nvim's `background` and delta's `light` are pinned to light in
# nvim/lua/config/options.lua and setup.sh, so a dark profile would leave those
# wrong. The profile also has to keep ANSI 0 dark and 7/15 light, since every
# surface here picks slot 0 for text and 7/15 for backgrounds, and an inverted
# palette would render pgcli's popup and 17 nvim groups (Pmenu, PmenuSel,
# Visual, TabLine, ...) the wrong way round.
#
# rg and pgcli are absent: rg has no default config file and its built-in colors
# are ANSI-named already (bold red match, magenta path, green line), and pgcli
# reads ~/.config/pgcli/config, the ANSI file setup.sh links.

# fzf's own dark/light presets hardcode 256-color indices that ignore the
# profile. --color=16 keeps it on the ANSI 16.
export FZF_DEFAULT_OPTS="--color=16"
# delta takes this as the default for --syntax-theme, so it also colors the code
# inside a diff. delta's own light defaults own the minus/plus backgrounds, which
# the profile does not reach.
export BAT_THEME="ansi"

# ---------------------------------------------------------------------------
#  FZF Integration (if installed) — supercharges git workflows
# ---------------------------------------------------------------------------
if command -v fzf &>/dev/null; then
  # Ctrl-R history, Ctrl-T file picker, Alt-C dir jump, plus completion
  _evalcache fzf fzf --zsh

  # Use fd for file/dir listing if available — respects .gitignore, faster than find
  if command -v fd &>/dev/null; then
    export FZF_DEFAULT_COMMAND='fd --type f --hidden --follow --exclude .git'
    export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"
    export FZF_ALT_C_COMMAND='fd --type d --hidden --follow --exclude .git'
  fi

  # Fuzzy checkout branch
  fbr() {
    local branch
    branch=$(git branch --all --sort=-committerdate | fzf --height 40% --reverse | sed 's/^[* ]*//' | sed 's|remotes/origin/||')
    [ -n "$branch" ] && git checkout "$branch"
  }

  # Fuzzy delete local branches (Tab to multi-select; current branch excluded)
  fbd() {
    local branches
    branches=$(git branch --sort=-committerdate | grep -v '^\*' | sed 's/^ *//' | fzf -m --height 40% --reverse)
    [ -n "$branches" ] && echo "$branches" | xargs git branch -D
  }

  # Fuzzy git log browser
  flog() {
    git log --oneline --graph --color=always | fzf --ansi --reverse --preview 'git show --color=always {2}'
  }

  # Keep the short status display, but pass literal, NUL-delimited paths to Git.
  fadd() {
    local root record files
    root=$(git rev-parse --show-toplevel) || return
    files=$(
      # Show each side of an unstaged move. Skip index-only changes, including
      # old paths from a staged rename, which Git can no longer add.
      git --no-optional-locks status --porcelain=v1 -z --untracked-files=all --no-renames |
        while IFS= read -r -d '' record; do
          if [[ ${record[2]} != ' ' ]]; then print -rN -- "$record"; fi
        done |
        fzf -m --height 40% --reverse --read0 --print0
    ) || return
    [[ -n $files ]] || return
    print -rn -- "$files" |
      while IFS= read -r -d '' record; do print -rN -- "${record[4,-1]}"; done |
      git -C "$root" --literal-pathspecs add --pathspec-from-file=- --pathspec-file-nul &&
      git status -sb
  }
fi

# ---------------------------------------------------------------------------
#  Ripgrep — search text & find files
# ---------------------------------------------------------------------------
if command -v rg &>/dev/null; then
  # --- Text search ---
  alias rg="rg --smart-case"            # case-insensitive unless uppercase used
  alias rgi="rg --ignore-case"           # always case-insensitive
  alias rgc="rg --case-sensitive"        # always case-sensitive
  alias rgh="rg --hidden"                # include hidden files/dirs
  alias rgu="rg --no-ignore"             # include gitignored files
  alias rga="rg --hidden --no-ignore"    # search everything
  alias rgw="rg --word-regexp"           # match whole words only
  alias rgf="rg --fixed-strings"         # literal string (no regex)
  alias rgl="rg -l"                      # list matching filenames only
  alias rgc0="rg -c"                     # show match count per file
  alias rgt="rg -t"                      # filter by type: rgt py "pattern"

  # --- Find files by name ---
  alias rgfind="rg --files | rg"         # find files by name
  alias rgfh="rg --files --hidden | rg"  # find files by name, incl hidden
  alias rgfa="rg --files --hidden --no-ignore | rg"  # find all files by name

  # --- Functions ---
  # (`command rg` everywhere: zsh expands aliases at function-definition time,
  # so a bare `rg` here would pick up the alias and double the --smart-case)

  # Search in a specific file type: rgin py "pattern"
  rgin() {
    command rg --smart-case -t "$1" -- "${@:2}"
  }

  # Search and replace (preview): rgsub "pattern" "replacement" [path]
  rgsub() {
    command rg --smart-case -l --null -- "$1" "${3:-.}" | xargs -0 sed -n "s/$1/$2/gp"
  }

  # Search with context: rgctx 3 "pattern" (shows N lines around matches)
  rgctx() {
    command rg --smart-case -C "$1" -- "${@:2}"
  }

  # FZF-powered interactive ripgrep (if fzf available)
  if command -v fzf &>/dev/null; then
    # rgfzf [path] searches as you type. --fuzzy [path] loads all lines once.
    rgfzf() {
      local search='rg --smart-case --color=always --line-number --with-filename -- {q} "$RGFZF_PATH"'
      local -a mode
      if [[ $1 == --fuzzy ]]; then
        shift
        mode=(--bind "start:reload:$search")
      else
        mode=(--disabled --bind "change:reload:test -n {q} && sleep 0.1 && $search || true")
      fi
      # Parse the file and line only for the preview. Transforming every row
      # with --with-nth would make fzf retain a second copy of the input.
      RGFZF_PATH="${1:-.}" fzf "${mode[@]}" --ansi --with-shell 'zsh -f -c' \
        --preview-window 'up,60%' --preview '
          entry={}
          file=${entry%%:<->:*}
          # A timestamp in a filename can also contain :number:.
          while [[ $file != "$entry" && ! -f $file ]]; do
            rest=${entry#"$file":}
            file+=:${rest%%:<->:*}
          done
          line=${${entry#"$file":}%%:*}
          [[ $line == <-> ]] || exit 0
          context=$((FZF_PREVIEW_LINES < 20 ? FZF_PREVIEW_LINES / 3 : 10))
          first=$((line > context ? line - context : 1))
          last=$((first + 99))
          bat --color=always --highlight-line "$line" --line-range "$first:$last" -- "$file" 2>/dev/null ||
            sed -n "${first},${last}p;${last}q" < "$file"' </dev/null
    }

    # Live file finder with preview
    rgff() {
      command rg --files --null -- "${1:-.}" |
        fzf --read0 --preview 'bat --color=always --line-range=:100 -- {} 2>/dev/null || head -n 100 < {}'
    }
  fi
fi

# ---------------------------------------------------------------------------
#  Zsh plugins — autosuggestions then syntax highlighting (highlighting MUST be last)
# ---------------------------------------------------------------------------
if [ -f /opt/homebrew/share/zsh-autosuggestions/zsh-autosuggestions.zsh ]; then
  # All widgets are registered before the first prompt. Bind them just once.
  ZSH_AUTOSUGGEST_MANUAL_REBIND=1
  source /opt/homebrew/share/zsh-autosuggestions/zsh-autosuggestions.zsh
fi
if [ -f /opt/homebrew/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ]; then
  source /opt/homebrew/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
fi

# ---------------------------------------------------------------------------
#  Node / nvm — lazy loaded (was ~500ms, the bulk of startup time)
# ---------------------------------------------------------------------------
# Sourcing nvm.sh eagerly audits/auto-switches the active node version on every
# shell. Instead we:
#   1. Put the default node version's bin on PATH directly, so node/npm/npx/
#      yarn/etc. (and the prompt's node segment) work instantly with no nvm.
#   2. Defer the heavy nvm machinery until the first time you actually run `nvm`.
export NVM_DIR="$HOME/.nvm"

if [[ -d $NVM_DIR/versions/node ]]; then
  _nvm_default=""
  [[ -r $NVM_DIR/alias/default ]] && _nvm_default=$(<"$NVM_DIR/alias/default")
  _nvm_installed=($NVM_DIR/versions/node/*(/Nn))
  _nvm_ver=""
  case "$_nvm_default" in
    v[0-9]*|[0-9]*)                       # exact or abbreviated: 22, 22.14, v22.14.0
      _nvm_prefix=${_nvm_default#v}
      for _nvm_path in $_nvm_installed; do
        _nvm_candidate=${_nvm_path:t}
        if [[ $_nvm_candidate == v$_nvm_prefix || $_nvm_candidate == v$_nvm_prefix.* ]]; then
          _nvm_ver=$_nvm_candidate        # numeric sort leaves the newest match last
        fi
      done
      ;;
    *)                                    # "node"/"lts/*"/"stable"/unset -> newest
      _nvm_ver=${_nvm_installed[-1]:t} ;;
  esac
  [[ -n $_nvm_ver && -d $NVM_DIR/versions/node/$_nvm_ver/bin ]] && \
    path=("$NVM_DIR/versions/node/$_nvm_ver/bin" $path)
  unset _nvm_default _nvm_installed _nvm_ver _nvm_prefix _nvm_path _nvm_candidate
fi

# First `nvm` call swaps this stub for the real thing, then runs your command.
nvm() {
  unset -f nvm
  [ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"
  [ -s "$NVM_DIR/bash_completion" ] && \. "$NVM_DIR/bash_completion"
  nvm "$@"
}

# Array form, not `export PATH="...:$PATH"` — typeset -U only dedupes
# assignments to the path array, not ones through the tied PATH scalar.
path=("$HOME/.local/bin" $path)

# Homebrew puts unversioned python/pip commands here. Append this fallback so
# an activated virtual environment or version manager keeps precedence.
# Use the stable opt link. Only ask brew if the link is missing.
_python_prefix="${HOMEBREW_PREFIX:-/opt/homebrew}/opt/python"
if [[ ! -d $_python_prefix/libexec/bin ]] && command -v brew &>/dev/null; then
  _python_prefix=$(brew --prefix python 2>/dev/null)
fi
if [[ -n $_python_prefix && -d $_python_prefix/libexec/bin ]]; then
  path+=("$_python_prefix/libexec/bin")
fi
unset _python_prefix

# brew's rustup formula ships the cargo/rustc/rustfmt shims in its own keg and
# no longer installs rustup-init, so ~/.cargo/bin is never created.
path=("$HOMEBREW_PREFIX/opt/rustup/bin" $path)

# opencode installs its launcher here and never touches the shell profile.
path=("$HOME/.opencode/bin" $path)

# pnpm
export PNPM_HOME="$HOME/Library/pnpm"
path=("$PNPM_HOME/bin" $path)
# pnpm end
