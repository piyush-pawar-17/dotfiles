# gwt.zsh — short commands for gwt. Source from .zshrc, after compinit.
#
# Uses the gwt.sh next to this file; set GWT_BIN to use another one.

typeset -g _GWT_BIN=${GWT_BIN:-${${(%):-%x}:A:h}/gwt.sh}

function gwa { $_GWT_BIN add "$@" }
function gco { $_GWT_BIN co "$@" }
function gbd { $_GWT_BIN bd "$@" }
function gss { $_GWT_BIN st "$@" }
function gclone { $_GWT_BIN clone "$@" }
function gfix { $_GWT_BIN fix "$@" }

# gwr: if the current folder was removed, move to <repo>.
function gwr {
  local root rc
  root=$($_GWT_BIN root 2>/dev/null)
  $_GWT_BIN rm "$@"
  rc=$?
  if [[ -n $root && ! -d $PWD ]]; then cd $root || true; fi
  return rc
}

alias gl='git pull origin'
alias glc='git pull origin $(git branch --show-current)'
alias gpc='git push -u origin $(git branch --show-current)'

# --- completion ------------------------------------------------------------

_gwt_compadd() {
  local -a items
  items=(${(f)"$($_GWT_BIN _complete $1 2>/dev/null)"})
  compadd -a items
}
_gwt_comp_gwa() { _arguments '1:branch:{_gwt_compadd branches}' '2:base:{_gwt_compadd refs}' }
_gwt_comp_gco() { _arguments '1:branch:{_gwt_compadd branches}' }
_gwt_comp_gwr() { _arguments '-k[keep branches]' '-f[force remove dirty worktrees]' '*:worktree:{_gwt_compadd worktrees}' }

if (( $+functions[compdef] )); then
  compdef _gwt_comp_gwa gwa
  compdef _gwt_comp_gco gco
  compdef _gwt_comp_gwr gwr
fi
