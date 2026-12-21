# git-helpers.zsh — short git commands. Source from .zshrc, after compinit.
#
# Uses the git-helpers.sh next to this file; set GIT_HELPERS_BIN to use
# another one.

typeset -g _GIT_HELPERS_BIN=${GIT_HELPERS_BIN:-${${(%):-%x}:A:h}/git-helpers.sh}

# --- help ------------------------------------------------------------------
# One entry per short command: usage, summary, flags (one "flag<TAB>text"
# per line), examples (one per line). ghelp and every `<cmd> -h` print from
# here, so a new command only needs an entry.

typeset -ga _GH_CMDS
typeset -gA _GH_USAGE _GH_SUMMARY _GH_FLAGS _GH_EXAMPLES

# _gh_doc <name> <usage> <summary> <flags> <examples>
_gh_doc() {
  _GH_CMDS+=($1)
  _GH_USAGE[$1]=$2 _GH_SUMMARY[$1]=$3 _GH_FLAGS[$1]=$4 _GH_EXAMPLES[$1]=$5
}

_gh_doc gwa 'gwa [-p path] <branch|#PR|url> [base]' 'add a worktree, print its path' \
  $'-p, --path\twhere to put the worktree: inside an existing folder, else\n\texactly that path (required in a non-bare clone)' \
  $'cd "$(gwa feat/login)"\ngwa \'#42\''
_gh_doc gwr 'gwr [-k] [-f] [worktree...]' 'remove worktrees and their branches' \
  $'-k\tkeep the branches\n-f\tremove dirty worktrees too' \
  $'gwr feat-login\ngwr          # pick from a list'
_gh_doc gco 'gco [branch|#PR|url]' 'checkout, or pick a branch' '' \
  $'gco main\ngco \'#42\''
_gh_doc gb 'gb [-o [branch]]' 'branches with line counts and PRs' \
  $'-o, --open\topen the branch\'s PR (picker if no branch)' \
  $'gb\ngb -o feat/login'
_gh_doc gbd 'gbd' 'pick branches to delete' '' 'gbd'
_gh_doc gss 'gss' 'short status with line counts' '' 'gss'
_gh_doc gpr 'gpr [gh pr create flags]' "open the branch's PR, or create one" '' \
  $'gpr\ngpr --draft'
_gh_doc gclone 'gclone <url> [dir]' 'bare clone + default worktree' '' \
  'gclone git@github.com:owner/repo.git'
_gh_doc gfix 'gfix' "fix a bare clone's fetch setup" '' 'gfix'
_gh_doc gl 'gl [branch]' 'git pull origin' '' 'gl main'
_gh_doc glc 'glc' 'pull the current branch' '' 'glc'
_gh_doc gpc 'gpc' 'push -u the current branch' '' 'gpc'
_gh_doc glo 'glo [git log args]' 'one-line log with refs, author, age' '' \
  $'glo -10\nglo main..HEAD'
_gh_doc ghelp 'ghelp' 'this list; <cmd> -h for one command' '' $'ghelp\ngwa -h'

# _gh_help <name> [args...]: print <name>'s help if the first arg is -h or
# --help; fails otherwise, so wrappers can run `_gh_help name "$@" && return`.
_gh_help() {
  [[ $2 == (-h|--help) ]] || return 1
  local name=$1 line flag text
  print -r -- "usage: $_GH_USAGE[$name]"
  print
  print -r -- "${(C)_GH_SUMMARY[$name][1]}${_GH_SUMMARY[$name][2,-1]}."
  if [[ -n $_GH_FLAGS[$name] ]]; then
    print
    for line in "${(@f)_GH_FLAGS[$name]}"; do
      flag=${line%%$'\t'*} text=${line#*$'\t'}
      printf '  %-12s%s\n' "$flag" "$text"
    done
  fi
  print
  local -a examples=("${(@f)_GH_EXAMPLES[$name]}")
  (( $#examples > 1 )) && print examples: || print example:
  for line in $examples; do print -r -- "  $line"; done
}

function ghelp {
  _gh_help ghelp "$@" && return
  local name w=0
  for name in $_GH_CMDS; do (( ${#_GH_USAGE[$name]} > w )) && w=${#_GH_USAGE[$name]}; done
  print 'git helpers (bare repo + flat worktrees)'
  print
  for name in $_GH_CMDS; do
    printf "  %-$((w + 3))s%s\n" "$_GH_USAGE[$name]" "$_GH_SUMMARY[$name]"
  done
}

# --- commands --------------------------------------------------------------

function gwa { _gh_help gwa "$@" && return; $_GIT_HELPERS_BIN add "$@" }
function gco { _gh_help gco "$@" && return; $_GIT_HELPERS_BIN co "$@" }
function gbd { _gh_help gbd "$@" && return; $_GIT_HELPERS_BIN bd "$@" }
function gb { _gh_help gb "$@" && return; $_GIT_HELPERS_BIN b "$@" }
function gss { _gh_help gss "$@" && return; $_GIT_HELPERS_BIN st "$@" }
function gpr { _gh_help gpr "$@" && return; $_GIT_HELPERS_BIN pr "$@" }
function gclone { _gh_help gclone "$@" && return; $_GIT_HELPERS_BIN clone "$@" }
function gfix { _gh_help gfix "$@" && return; $_GIT_HELPERS_BIN fix "$@" }

# gwr: if the current folder was removed, move to <repo>.
function gwr {
  _gh_help gwr "$@" && return
  local root rc
  root=$($_GIT_HELPERS_BIN root 2>/dev/null)
  $_GIT_HELPERS_BIN rm "$@"
  rc=$?
  if [[ -n $root && ! -d $PWD ]]; then cd $root || true; fi
  return rc
}

# Functions, not aliases, so -h works; completion comes from git's below.
function gl { _gh_help gl "$@" && return; git pull origin "$@" }
function glc { _gh_help glc "$@" && return; git pull origin "$(git branch --show-current)" "$@" }
function gpc { _gh_help gpc "$@" && return; git push -u origin "$(git branch --show-current)" "$@" }
function glo {
  _gh_help glo "$@" && return
  git log --oneline --pretty=format:'%C(bold yellow)%h%C(reset)%C(reset)%C(auto)%d%C(reset) - %C(white)%s%C(reset) %C(dim white)- %an (%ar)' "$@"
}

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
  compdef _git gl=git-pull glc=git-pull gpc=git-push glo=git-log
fi
