# git-helpers.zsh — short git commands. Source from .zshrc, after compinit.
#
# Uses the git-helpers.sh next to this file; set GIT_HELPERS_BIN to use
# another one.

typeset -g _GIT_HELPERS_BIN=${GIT_HELPERS_BIN:-${${(%):-%x}:A:h}/git-helpers.sh}

function gwa { $_GIT_HELPERS_BIN add "$@" }
function gco { $_GIT_HELPERS_BIN co "$@" }
function gbd { $_GIT_HELPERS_BIN bd "$@" }
function gb { $_GIT_HELPERS_BIN b "$@" }
function gss { $_GIT_HELPERS_BIN st "$@" }
function gpr { $_GIT_HELPERS_BIN pr "$@" }
function gclone { $_GIT_HELPERS_BIN clone "$@" }
function gfix { $_GIT_HELPERS_BIN fix "$@" }

# gwr: if the current folder was removed, move to <repo>.
function gwr {
  local root rc
  root=$($_GIT_HELPERS_BIN root 2>/dev/null)
  $_GIT_HELPERS_BIN rm "$@"
  rc=$?
  if [[ -n $root && ! -d $PWD ]]; then cd $root || true; fi
  return rc
}

alias gl='git pull origin'
alias glc='git pull origin $(git branch --show-current)'
alias gpc='git push -u origin $(git branch --show-current)'

# One-line log: hash, refs, subject, author, age.
alias glo="git log --oneline --pretty=format:'%C(bold yellow)%h%C(reset)%C(reset)%C(auto)%d%C(reset) - %C(white)%s%C(reset) %C(dim white)- %an (%ar)'"

# --- completion ------------------------------------------------------------

_git_helpers_compadd() {
  local -a items
  items=(${(f)"$($_GIT_HELPERS_BIN _complete $1 2>/dev/null)"})
  compadd -a items
}
_git_helpers_comp_gwa() {
  _arguments '(-p --path)'{-p+,--path=}'[worktree folder or path]:path:_files -/' \
    '1:branch:{_git_helpers_compadd branches}' '2:base:{_git_helpers_compadd refs}'
}
_git_helpers_comp_gco() { _arguments '1:branch:{_git_helpers_compadd branches}' }
_git_helpers_comp_gb() { _arguments '(-o --open)'{-o,--open}'[open a PR (picker if no branch)]' '1:branch:{_git_helpers_compadd locals}' }
_git_helpers_comp_gwr() { _arguments '-k[keep branches]' '-f[force remove dirty worktrees]' '*:worktree:{_git_helpers_compadd worktrees}' }

if (( $+functions[compdef] )); then
  compdef _git_helpers_comp_gwa gwa
  compdef _git_helpers_comp_gco gco
  compdef _git_helpers_comp_gwr gwr
  compdef _git_helpers_comp_gb gb
fi
