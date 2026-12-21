#!/usr/bin/env bash
# git-helpers — git helpers for a bare-repo + flat-worktree layout.
#
#   <repo>/.git          bare repo
#   <repo>/<flat-name>   one worktree per branch ("/" in the branch name -> "-")
#
# Usage: git-helpers.sh <add|rm|co|bd|st|clone|fix|root> [args]. See SPEC.md.
# Short shell commands (gwa, gwr, ...) live in git-helpers.zsh, which calls this file
# by its path (it is not on PATH).
#
# Works with bash 3.2 (macOS): no associative arrays, no mapfile.

set -o pipefail

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"

RESET=$'\e[0m' DIM=$'\e[2m' RED=$'\e[31m' GREEN=$'\e[32m' YELLOW=$'\e[33m' BLUE=$'\e[34m'
NL=$'\n' TAB=$'\t'

usage() {
  cat <<'EOF'
usage: git-helpers.sh <command> [args]

  add [-p <path>] <branch | #PR | PR-URL> [base]
                                       add a worktree; prints its path. -p/--path: an
                                       existing folder gets <path>/<flat-name>, else the
                                       exact path; required in a non-bare repo
  rm [-k] [-f] [worktree...]           remove worktrees and their branches
  co [branch | #PR | PR-URL]           checkout, or pick a branch
  bd                                   pick branches to delete
  st                                   short status with line counts
  pr [gh pr create flags]              open the branch's PR, or push and create one
  clone <url> [dir]                    bare clone into <dir>/.git + default worktree
  fix                                  make a bare clone fetch origin/* and set origin/HEAD
  root                                 print <repo>
EOF
}

err() { printf 'git-helpers: %s\n' "$*" >&2; }

# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

# <repo>: the parent folder of the bare repo (the common git dir).
repo_root() {
  local common
  common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || {
    err "not inside a git repository"
    return 1
  }
  dirname "$common"
}

# The default branch name (what origin/HEAD points to), without "origin/".
default_branch() {
  local ref
  ref=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null) || {
    err "origin/HEAD is not set; run gfix"
    return 1
  }
  printf '%s\n' "${ref#origin/}"
}

# Non-bare worktrees, one per line: "<path>\t<branch>" (branch empty if detached).
worktrees() {
  git worktree list --porcelain | awk '
    BEGIN { RS = ""; FS = "\n" }
    {
      p = ""; b = ""; bare = 0
      for (i = 1; i <= NF; i++) {
        if ($i ~ /^worktree /) p = substr($i, 10)
        else if ($i ~ /^branch /) b = substr($i, 8)
        else if ($i == "bare") bare = 1
      }
      if (!bare) { sub(/^refs\/heads\//, "", b); print p "\t" b }
    }'
}

# Path of the worktree that has <branch> checked out, if any.
worktree_of() {
  local p b
  while IFS=$TAB read -r p b; do
    if [[ $b == "$1" ]]; then printf '%s\n' "$p"; return 0; fi
  done < <(worktrees)
  return 1
}

has_local() { git show-ref --verify --quiet "refs/heads/$1"; }
has_remote() { git show-ref --verify --quiet "refs/remotes/origin/$1"; }

# PR input: "#<number>" or a GitHub PR URL. A bare number is a branch name.
is_pr() {
  local re_num='^#[0-9]+$' re_url='^https?://[^[:space:]]+/pull/[0-9]+([/?#].*)?$'
  [[ $1 =~ $re_num || $1 =~ $re_url ]]
}

# Resolve PR input to a branch name (stdout).
# Fork PRs become "<owner>/<head>" and are fetched from pull/<n>/head.
pr_branch() {
  local arg=${1#\#} info head cross owner num
  info=$(gh pr view "$arg" --json headRefName,isCrossRepository,headRepositoryOwner,number \
    -q '[.headRefName, (.isCrossRepository|tostring), .headRepositoryOwner.login, (.number|tostring)] | @tsv') || {
    err "could not resolve PR $1"
    return 1
  }
  IFS=$TAB read -r head cross owner num <<<"$info"
  if [[ -z $head ]]; then err "could not resolve PR $1"; return 1; fi
  if [[ $cross == true ]]; then
    local b="$owner/$head"
    if ! has_local "$b"; then
      git fetch origin "pull/$num/head:refs/heads/$b" >&2 || return 1
    fi
    printf '%s\n' "$b"
  else
    printf '%s\n' "$head"
  fi
}

# fzf inline below the prompt (not fullscreen), as tall as half the terminal.
picker() { fzf --height=50% --min-height=15 "$@"; }

# fzf --preview command calling a hidden subcommand of this script.
preview_cmd() {
  printf '%q %s' "$SELF" "$*"
}

# ---------------------------------------------------------------------------
# previews
# ---------------------------------------------------------------------------

# Branch row: ahead/behind vs origin/HEAD, worktree, then the log.
cmd_preview_branch() {
  local ref=$1 name=${2:-$1} counts wt
  counts=$(git rev-list --left-right --count "origin/HEAD...$ref" 2>/dev/null)
  if [[ -n $counts ]]; then
    printf '%s↑%s%s %s↓%s%s vs origin/HEAD\n' \
      "$GREEN" "${counts##*$TAB}" "$RESET" "$RED" "${counts%%$TAB*}" "$RESET"
  fi
  if wt=$(worktree_of "$name"); then printf '%sworktree:%s %s\n' "$BLUE" "$RESET" "$wt"; fi
  echo
  git log --graph --color=always --oneline --decorate -40 "$ref" --
}

# Worktree row: status, then the last commits.
cmd_preview_worktree() {
  git -C "$1" -c color.status=always status -s
  echo
  git -C "$1" log --color=always --oneline --decorate -10
}

# ---------------------------------------------------------------------------
# add <branch | #PR | PR-URL> [base]
# ---------------------------------------------------------------------------

# True if the repo is bare (the gclone layout). A worktree of a bare repo
# reads core.bare from the shared config, so this works from inside one.
is_bare() { [[ $(git config --bool core.bare 2>/dev/null) == true ]]; }

# abs_path <path>: <path> made absolute, with its parent folder resolved when
# that folder exists.
abs_path() {
  local dir base
  dir=$(dirname "$1") base=$(basename "$1")
  if [[ -d $dir ]]; then
    dir=$(cd "$dir" && pwd -P) || return 1
    if [[ $dir == / ]]; then printf '/%s\n' "$base"; else printf '%s/%s\n' "$dir" "$base"; fi
  elif [[ $1 == /* ]]; then
    printf '%s\n' "$1"
  else
    printf '%s/%s\n' "$PWD" "$1"
  fi
}

cmd_add() {
  local usage="usage: gwa [-p <path>] <branch | #PR | PR-URL> [base]"
  local dest="" have_dest=0 a
  local -a args=()
  while [[ $# -gt 0 ]]; do
    a=$1
    case $a in
      -p | --path)
        if [[ $# -lt 2 ]]; then echo "$usage" >&2; return 2; fi
        dest=$2 have_dest=1
        shift
        ;;
      --path=*) dest=${a#--path=} have_dest=1 ;;
      -p?*) dest=${a#-p} have_dest=1 ;;
      --) shift; args+=("$@"); break ;;
      -?*) err "unknown option: $a"; echo "$usage" >&2; return 2 ;;
      *) args+=("$a") ;;
    esac
    shift
  done
  if [[ ${#args[@]} -lt 1 || ${#args[@]} -gt 2 || ($have_dest -eq 1 && -z $dest) ]]; then
    echo "$usage" >&2
    return 2
  fi
  local input=${args[0]} base=${args[1]:-} repo branch wt
  repo=$(repo_root) || return 1
  # A normal clone: <repo> is the main checkout, so new worktrees need a place
  # outside it.
  if [[ $have_dest -eq 0 ]] && ! is_bare; then
    err "not a bare repo: give a path with -p (e.g. gwa -p ../ $input)"
    return 2
  fi

  git fetch origin >&2 || err "fetch failed; using local refs"

  if is_pr "$input"; then
    branch=$(pr_branch "$input") || return 1
  else
    branch=$input
  fi

  if [[ $have_dest -eq 0 ]]; then
    wt="$repo/${branch//\//-}"
  elif [[ -d $dest ]]; then
    # An existing folder holds the worktree, named like in the bare layout.
    wt="$(cd "$dest" && pwd -P)/${branch//\//-}"
  else
    wt=$(abs_path "$dest") || return 1
  fi
  if [[ -e $wt ]]; then
    err "$wt already exists"
    return 1
  fi

  if has_local "$branch"; then
    git worktree add "$wt" "$branch" >&2 || return 1
  elif has_remote "$branch"; then
    git worktree add --track -b "$branch" "$wt" "origin/$branch" >&2 || return 1
  else
    base=${base:-origin/HEAD}
    if ! git rev-parse --verify --quiet "$base^{commit}" >/dev/null; then
      if [[ $base == origin/HEAD ]]; then
        err "origin/HEAD is not set; run gfix"
      else
        err "base '$base' not found"
      fi
      return 1
    fi
    git worktree add --no-track -b "$branch" "$wt" "$base" >&2 || return 1
  fi

  local rc=0 setup="$repo/.worktree-setup"
  if [[ -x $setup ]]; then
    local default main=""
    if default=$(default_branch 2>/dev/null); then main=$(worktree_of "$default"); fi
    if ! (cd "$wt" && "$setup" "$branch" "$main") >&2; then
      err "setup script failed in $wt"
      rc=1
    fi
  fi

  printf '%s\n' "$wt"
  return $rc
}

# ---------------------------------------------------------------------------
# rm [-k] [-f] [worktree...]
# ---------------------------------------------------------------------------

cmd_rm() {
  local keep=0 force=0 opt OPTIND=1
  while getopts kf opt; do
    case $opt in
      k) keep=1 ;;
      f) force=1 ;;
      *) echo "usage: gwr [-k] [-f] [worktree...]" >&2; return 2 ;;
    esac
  done
  shift $((OPTIND - 1))

  local repo default p b i
  repo=$(repo_root) || return 1
  default=$(default_branch 2>/dev/null)

  local -a wt_paths=() wt_branches=()
  while IFS=$TAB read -r p b; do
    wt_paths+=("$p")
    wt_branches+=("$b")
  done < <(worktrees)

  # index_of <path>: echo the index in wt_paths, or fail.
  index_of() {
    local j
    for ((j = 0; j < ${#wt_paths[@]}; j++)); do
      if [[ ${wt_paths[j]} == "$1" ]]; then echo "$j"; return 0; fi
    done
    return 1
  }

  local -a targets=()
  if [[ $# -gt 0 ]]; then
    local arg t
    for arg in "$@"; do
      if [[ $arg != */* && $arg != . && $arg != .. && -d $repo/$arg ]]; then
        t="$repo/$arg"
      else
        t=$(cd "$arg" 2>/dev/null && pwd -P) || t=$arg
      fi
      if index_of "$t" >/dev/null; then
        targets+=("$t")
      else
        err "not a worktree: $arg"
      fi
    done
  else
    if [[ ${#wt_paths[@]} -eq 0 ]]; then err "no worktrees"; return 1; fi
    local width=0 name rows="" shown picked line
    for p in "${wt_paths[@]}"; do
      name=${p##*/}
      if [[ ${#name} -gt $width ]]; then width=${#name}; fi
    done
    for ((i = 0; i < ${#wt_paths[@]}; i++)); do
      p=${wt_paths[i]}
      b=${wt_branches[i]}
      if [[ -n $b ]]; then shown="$GREEN$b$RESET"; else shown="${YELLOW}detached$RESET"; fi
      rows+=$(printf '%s\t%s%-*s%s  (%s)' "$p" "$BLUE" "$width" "${p##*/}" "$RESET" "$shown")$NL
    done
    picked=$(printf '%s' "$rows" | picker -m --ansi --delimiter="$TAB" --with-nth=2.. \
      --prompt='remove> ' --preview="$(preview_cmd _preview-worktree '{1}')") || return 1
    while IFS= read -r line; do
      [[ -n $line ]] && targets+=("${line%%$TAB*}")
    done <<<"$picked"
  fi
  if [[ ${#targets[@]} -eq 0 ]]; then return 1; fi

  # Split into clean and dirty.
  local -a remove=() dirty=()
  for p in "${targets[@]}"; do
    if [[ -n $(git -C "$p" status --porcelain 2>/dev/null) ]]; then dirty+=("$p"); else remove+=("$p"); fi
  done

  local forced=0
  if [[ ${#dirty[@]} -gt 0 ]]; then
    local names="" word=worktree ans=""
    for p in "${dirty[@]}"; do names+="${names:+, }${p##*/}"; done
    if [[ $force -eq 1 ]]; then
      forced=1
    else
      [[ ${#dirty[@]} -gt 1 ]] && word=worktrees
      printf '%s dirty %s (%s). Force remove all? [y/N] ' "${#dirty[@]}" "$word" "$names" >&2
      read -r -n1 ans
      [[ -n $ans ]] && echo >&2
      if [[ $ans == [yY] ]]; then forced=1; else err "skipped: $names"; fi
    fi
    if [[ $forced -eq 1 ]]; then remove+=("${dirty[@]}"); fi
  fi

  # Work from <repo>: the current folder may be one of the removed worktrees.
  cd "$repo" || return 1

  local rc=0 is_dirty
  for p in "${remove[@]}"; do
    is_dirty=0
    for t in "${dirty[@]}"; do [[ $t == "$p" ]] && is_dirty=1; done
    if [[ $is_dirty -eq 1 ]]; then
      git worktree remove --force "$p" >&2 || { rc=1; continue; }
    else
      git worktree remove "$p" >&2 || { rc=1; continue; }
    fi
    printf 'removed %s\n' "${p##*/}" >&2
    i=$(index_of "$p")
    b=${wt_branches[i]}
    if [[ $keep -eq 0 && -n $b && $b != "$default" ]]; then
      git branch -D "$b" >&2 || rc=1
    fi
  done
  return $rc
}

# ---------------------------------------------------------------------------
# co [branch | #PR | PR-URL]
# ---------------------------------------------------------------------------

cmd_co() {
  if [[ $# -gt 0 ]]; then
    if is_pr "$1"; then
      git fetch origin >&2
      local branch
      branch=$(pr_branch "$1") || return 1
      shift
      git checkout "$branch" "$@"
    else
      git checkout "$@"
    fi
    return
  fi

  local current locals name sym rows=""
  current=$(git branch --show-current 2>/dev/null)
  locals=$(git for-each-ref --format='%(refname:short)' refs/heads)
  while IFS= read -r name; do
    [[ -z $name ]] && continue
    if [[ $name == "$current" ]]; then
      rows+="$name$TAB$name$TAB$GREEN* $name$RESET$NL"
    else
      rows+="$name$TAB$name$TAB  $name$NL"
    fi
  done <<<"$locals"
  while IFS=$TAB read -r name sym; do
    [[ -n $sym ]] && continue
    [[ $NL$locals$NL == *"$NL$name$NL"* ]] && continue
    rows+="$name${TAB}origin/$name$TAB$DIM  $name  (origin)$RESET$NL"
  done < <(git for-each-ref --format='%(refname:lstrip=3)%09%(symref)' refs/remotes/origin)

  if [[ -z $rows ]]; then err "no branches"; return 1; fi
  local picked
  # Top-down and unsorted, so local branches stay above origin ones, also
  # while filtering.
  picked=$(printf '%s' "$rows" | picker --ansi --layout=reverse --no-sort --delimiter="$TAB" --with-nth=3 \
    --prompt='checkout> ' --preview="$(preview_cmd _preview-branch '{2}' '{1}')") || return 1
  git checkout "${picked%%$TAB*}"
}

# ---------------------------------------------------------------------------
# bd — pick branches to delete; [gone] ones listed first and preselected
# ---------------------------------------------------------------------------
#
# The list opens at once from local refs. On its first load fzf preselects the
# [gone] rows and starts `git fetch --prune` (_bd-rows fetch) through
# reload-sync, which swaps the list in only when the fetch is done. Selections
# carry over by branch name (--id-nth=1). The reloaded list keeps the first
# list's order, so rows don't jump under the cursor; the second load selects,
# in place, branches that the fetch turned [gone]. A state file tells the two
# loads apart.

# bd_rows [state]: one "<name>\t<shown>" row per deletable branch, [gone] ones
# first. With <state>, "first" means the rows recorded [gone] on the first
# load, so the order matches the list fzf opened with.
bd_rows() {
  local state=${1:-} current default p b name track first in_wt=$NL gone="" rest=""
  current=$(git branch --show-current 2>/dev/null)
  default=$(default_branch 2>/dev/null)
  while IFS=$TAB read -r p b; do [[ -n $b ]] && in_wt+="$b$NL"; done < <(worktrees)
  while IFS=$TAB read -r name track; do
    [[ $name == "$current" || $name == "$default" || $in_wt == *"$NL$name$NL"* ]] && continue
    if [[ -n $state ]]; then
      grep -qxF "gone $name" "$state" && first=1 || first=""
    else
      [[ $track == '[gone]' ]] && first=1 || first=""
    fi
    [[ $track == '[gone]' ]] && track=" $RED[gone]$RESET" || track=""
    if [[ -n $first ]]; then
      gone+="$name$TAB$name$track$NL"
    else
      rest+="$name$TAB$name$track$NL"
    fi
  done < <(git for-each-ref --format='%(refname:short)%09%(upstream:track)' refs/heads)
  printf '%s' "$gone$rest"
}

# _bd-rows [fetch <state>]: the rows, after a prune fetch if asked. A failed
# fetch is noted in <state> for the load handler.
cmd_bd_rows() {
  if [[ ${1:-} == fetch ]]; then
    git fetch --prune --quiet origin >/dev/null 2>&1 || echo fetch-failed >>"$2"
    bd_rows "$2"
    return
  fi
  bd_rows
}

# _bd-load <state>: fzf actions for a load event (see above).
cmd_bd_load() {
  local state=$1 rows line name i=0 acts=""
  if [[ ! -s $state ]]; then
    rows=$(bd_rows)
    # First load: preselect [gone] rows, record them, then fetch.
    printf 'loaded\n' >"$state"
    while IFS= read -r line; do
      [[ $line == *'[gone]'* ]] || break
      acts+="toggle+down+"
      printf 'gone %s\n' "${line%%$TAB*}" >>"$state"
    done <<<"$rows"
    printf '%sfirst+reload-sync:%s' "$acts" "$(preview_cmd _bd-rows fetch "$(printf '%q' "$state")")"
    return
  fi
  # After the fetch: select rows that became [gone], in place, by position,
  # only while the list is unfiltered (positions are list positions). Keep the
  # cursor.
  rows=$(bd_rows "$state")
  if [[ -z ${FZF_QUERY:-} ]]; then
    while IFS= read -r line; do
      i=$((i + 1))
      [[ $line == *'[gone]'* ]] || continue
      name=${line%%$TAB*}
      grep -qxF "gone $name" "$state" || acts+="pos($i)+select+"
    done <<<"$rows"
    [[ -n $acts ]] && acts+="pos(${FZF_POS:-1})+"
  fi
  if grep -qx fetch-failed "$state"; then
    printf '%schange-header(fetch failed; using local refs)' "$acts"
  else
    printf '%schange-header()' "$acts"
  fi
}

cmd_bd() {
  local rows state picked line rc
  rows=$(bd_rows)
  if [[ -z $rows ]]; then err "no branches to delete"; return 1; fi

  state=$(mktemp "${TMPDIR:-/tmp}/git-helpers-bd.XXXXXX") || return 1
  : >"$state"
  picked=$(printf '%s\n' "$rows" | picker -m --ansi --layout=reverse --delimiter="$TAB" --with-nth=2 \
    --id-nth=1 --prompt='delete> ' --header='fetching origin…' \
    --bind "load:transform:$(preview_cmd _bd-load "$(printf '%q' "$state")")" \
    --preview="$(preview_cmd _preview-branch '{1}')")
  rc=$?
  rm -f "$state"
  [[ $rc -eq 0 ]] || return 1

  local -a names=()
  while IFS= read -r line; do
    [[ -n $line ]] && names+=("${line%%$TAB*}")
  done <<<"$picked"
  if [[ ${#names[@]} -eq 0 ]]; then return 1; fi
  git branch -D "${names[@]}"
}

# ---------------------------------------------------------------------------
# pr [gh pr create flags] — open the current branch's PR, or create one
# ---------------------------------------------------------------------------

# pr_template: the repo's PR template, if any (GitHub's single-file locations).
pr_template() {
  local top f
  top=$(git rev-parse --show-toplevel 2>/dev/null) || return 1
  for f in .github/pull_request_template.md .github/PULL_REQUEST_TEMPLATE.md \
    pull_request_template.md PULL_REQUEST_TEMPLATE.md \
    docs/pull_request_template.md docs/PULL_REQUEST_TEMPLATE.md; do
    if [[ -f $top/$f ]]; then cat "$top/$f"; return 0; fi
  done
  return 1
}

# pr_draft <base>: prefilled PR text for the commits in <base>..HEAD. First
# line is the title, then a blank line and the body. One commit: its subject
# and body. Several: the oldest subject, and a list of all subjects. The PR
# template, if any, goes after.
pr_draft() {
  local base=$1 count title body tmpl
  count=$(git rev-list --count "$base..HEAD" 2>/dev/null) || count=0
  if [[ $count -eq 1 ]]; then
    title=$(git log -1 --format=%s)
    body=$(git log -1 --format=%b)
  elif [[ $count -gt 1 ]]; then
    title=$(git log --reverse --format=%s "$base..HEAD" | head -n 1)
    body=$(git log --reverse --format='- %s' "$base..HEAD")
  fi
  if tmpl=$(pr_template); then body+="${body:+$NL$NL}$tmpl"; fi
  printf '%s\n\n%s\n' "$title" "$body"
}

# True if gh pr create flags already say what the title and body are.
pr_text_given() {
  local a
  for a in "$@"; do
    case $a in
      -t | --title* | -b | --body* | -F | -f | --fill* | -e | --editor* | -w | --web* | -T | --template*) return 0 ;;
      -t?* | -b?* | -F?* | -T?*) return 0 ;;
    esac
  done
  return 1
}

cmd_pr() {
  local branch default info num state url upstream
  branch=$(git branch --show-current 2>/dev/null)
  if [[ -z $branch ]]; then err "not on a branch"; return 1; fi
  default=$(default_branch 2>/dev/null)
  if [[ $branch == "$default" ]]; then err "on the default branch ($branch)"; return 1; fi

  # An existing PR for this branch (open, merged or closed): open it.
  if info=$(gh pr view "$branch" --json number,state,url \
    -q '[(.number|tostring), .state, .url] | @tsv' 2>/dev/null) && [[ -n $info ]]; then
    IFS=$TAB read -r num state url <<<"$info"
    if [[ $state != OPEN ]]; then
      err "PR #$num is $(printf '%s' "$state" | tr '[:upper:]' '[:lower:]')"
    fi
    if [[ $# -gt 0 ]]; then err "PR #$num already exists; ignoring: $*"; fi
    printf '%s\n' "$url"
    gh pr view "$branch" --web >&2
    return
  fi

  # No PR. Unless the flags give the text, prefill it and let the user edit
  # it in git's editor, before pushing, so cancelling leaves nothing behind.
  local -a text=()
  if ! pr_text_given "$@"; then
    local file editor title body
    file=$(mktemp "${TMPDIR:-/tmp}/git-helpers-pr.XXXXXX") || return 1
    pr_draft "origin/${default:-HEAD}" >"$file"
    editor=$(git var GIT_EDITOR) || { rm -f "$file"; return 1; }
    # Run it on the terminal even if stdout is captured (url=$(gpr)).
    local ok=0
    if { : </dev/tty >/dev/tty; } 2>/dev/null; then
      sh -c "$editor \"\$1\"" sh "$file" </dev/tty >/dev/tty || ok=1
    else
      sh -c "$editor \"\$1\"" sh "$file" || ok=1
    fi
    if [[ $ok -ne 0 ]]; then
      rm -f "$file"
      err "editor failed; no PR created"
      return 1
    fi
    title=$(sed -n '1p' "$file")
    body=$(sed '1d' "$file" | sed '/./,$!d')   # drop blank lines before the body
    rm -f "$file"
    if [[ -z ${title//[[:space:]]/} ]]; then err "empty title; no PR created"; return 1; fi
    text=(--title "$title" --body "$body")
  fi

  # Push to origin/<branch> first, so gh doesn't ask where to push. Skipped
  # when it is already there and up to date.
  upstream=$(git rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null)
  if [[ $upstream != "origin/$branch" || -n $(git rev-list "origin/$branch..HEAD" 2>/dev/null) ]]; then
    git push -u origin "$branch" >&2 || return 1
  fi
  gh pr create --head "$branch" "${text[@]}" "$@"
}

# ---------------------------------------------------------------------------
# clone <url> [dir], fix
# ---------------------------------------------------------------------------

fix_remote() {
  git config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*' &&
    git fetch origin >&2 &&
    git remote set-head origin -a >&2
}

cmd_clone() {
  if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo "usage: gclone <url> [dir]" >&2
    return 2
  fi
  local url=$1 dir=${2:-}
  if [[ -z $dir ]]; then dir=${url%/}; dir=${dir##*/}; dir=${dir##*:}; dir=${dir%.git}; fi
  if [[ -e $dir ]]; then err "$dir already exists"; return 1; fi

  git clone --bare "$url" "$dir/.git" >&2 || return 1
  cd "$dir" || return 1
  fix_remote || return 1
  local default name
  default=$(default_branch) || return 1
  # A bare clone copies every remote branch as a local branch with no
  # upstream. Drop them so add's remote-branch rule applies.
  while IFS= read -r name; do
    [[ -n $name && $name != "$default" ]] && git branch -D -q "$name"
  done < <(git for-each-ref --format='%(refname:short)' refs/heads)
  git branch -q --set-upstream-to="origin/$default" "$default" >&2
  cmd_add "$default"
}

cmd_fix() {
  repo_root >/dev/null || return 1
  fix_remote
}

# ---------------------------------------------------------------------------
# st — short status with line counts, split into sections
# ---------------------------------------------------------------------------

# quiet_diff <git diff options ...>: git diff without the warning that it skipped
# exhaustive rename detection on too many files. git status skips it silently.
quiet_diff() {
  { git diff "$@" 2>&1 >&3 | grep -v -e 'exhaustive rename detection' -e 'diff.renameLimit' >&2; } 3>&1
  return 0
}

# diff_rows <git diff options...>: one "letter\tpath\tadded\tremoved" line per
# file. --name-status and --numstat list files in the same order, so they are
# read side by side. Renames show as "old -> new".
diff_rows() {
  local -a letters=() paths=() adds=() dels=()
  local s p old line i
  while IFS= read -r -d '' s; do
    IFS= read -r -d '' p
    case $s in
      R* | C*)
        old=$p
        IFS= read -r -d '' p
        p="$old -> $p"
        s=${s:0:1}
        ;;
    esac
    letters+=("$s")
    paths+=("$p")
  done < <(quiet_diff "$@" --name-status -z)
  while IFS= read -r -d '' line; do
    adds+=("${line%%$TAB*}")
    line=${line#*$TAB}
    dels+=("${line%%$TAB*}")
    # A rename's numstat entry has an empty path, then old and new.
    if [[ -z ${line#*$TAB} ]]; then IFS= read -r -d '' p; IFS= read -r -d '' p; fi
  done < <(quiet_diff "$@" --numstat -z)
  for ((i = 0; i < ${#letters[@]}; i++)); do
    printf '%s\t%s\t%s\t%s\n' "${letters[i]}" "${paths[i]}" "${adds[i]}" "${dels[i]}"
  done
}

# without_paths <newline-wrapped path list>: drop rows whose path is listed.
without_paths() {
  local l p rest
  while IFS=$TAB read -r l p rest; do
    [[ $1 == *"$NL$p$NL"* ]] && continue
    printf '%s\t%s\t%s\n' "$l" "$p" "$rest"
  done
}

# Lines in an untracked file, or in all files under an untracked folder.
# Binary files count as 0.
untracked_lines() {
  if [[ $1 == */ ]]; then
    git ls-files --others --exclude-standard -z -- "$1" |
      xargs -0 grep -Ihc '' -- 2>/dev/null | awk '{ n += $1 } END { print n + 0 }'
  else
    local n
    n=$(grep -Ic '' -- "$1" 2>/dev/null)
    printf '%s\n' "${n:-0}"
  fi
}

cmd_st() {
  local top
  top=$(git rev-parse --show-toplevel 2>/dev/null) || {
    err "not inside a worktree"
    return 1
  }
  cd "$top" || return 1

  local staged unstaged unmerged="" conflicted=$NL untracked="" p entry kind
  # Conflicts, with git status's wording for each XY code.
  while IFS= read -r -d '' entry; do
    p=${entry:3}
    case ${entry:0:2} in
      UU) kind="both modified" ;;
      AA) kind="both added" ;;
      DD) kind="both deleted" ;;
      AU) kind="added by us" ;;
      UA) kind="added by them" ;;
      DU) kind="deleted by us" ;;
      UD) kind="deleted by them" ;;
      R? | C?) IFS= read -r -d '' _; continue ;; # skip the original path
      *) continue ;;
    esac
    unmerged+="U$TAB$p$TAB$kind$TAB$NL"
    conflicted+="$p$NL"
  done < <(git status --porcelain=v1 -z --untracked-files=no)
  # Conflicted files show only under Unmerged, as in git status.
  staged=$(diff_rows --cached -M --diff-filter=ACDMRT | without_paths "$conflicted")
  unstaged=$(diff_rows --diff-filter=ACDMRT | without_paths "$conflicted")
  while IFS= read -r -d '' p; do
    untracked+="?$TAB$p$TAB$(untracked_lines "$p")$TAB$NL"
  done < <(git ls-files --others --exclude-standard --directory --no-empty-directory -z)

  local all="$staged$NL$unstaged$NL$unmerged$untracked"
  [[ -z $staged$unstaged$unmerged$untracked ]] && return 0

  # Colors only on a terminal.
  local c_head="" c_add="" c_del="" c_stage="" c_work="" c_dim="" c_off=""
  if [[ -t 1 ]]; then
    c_head=$'\e[1m' c_add=$GREEN c_del=$RED c_stage=$GREEN c_work=$RED c_dim=$DIM c_off=$RESET
  fi

  # Column widths across all sections.
  local w_path=0 w_add=0 w_del=0 l path a d
  while IFS=$TAB read -r l path a d; do
    [[ -z $l ]] && continue
    ((${#path} > w_path)) && w_path=${#path}
    [[ $l == U ]] && continue # conflict wording, not a count
    ((${#a} + 1 > w_add)) && w_add=$((${#a} + 1))
    ((${#d} + 1 > w_del)) && w_del=$((${#d} + 1))
  done <<<"$all"

  # section <title> <letter color> <rows>
  local first=1
  section() {
    [[ -z $3 ]] && return
    [[ $first -eq 1 ]] || echo
    first=0
    printf '%s%s%s\n' "$c_head" "$1" "$c_off"
    while IFS=$TAB read -r l path a d; do
      [[ -z $l ]] && continue
      printf '  %s%s%s  %-*s' "$2" "$l" "$c_off" "$w_path" "$path"
      if [[ $l == U ]]; then
        printf '  %s%s%s' "$c_work" "$a" "$c_off"
      elif [[ $a == - ]]; then
        printf '  %sbinary%s' "$c_dim" "$c_off"
      elif [[ -n $a ]]; then
        printf '  %s%*s%s' "$c_add" "$w_add" "+$a" "$c_off"
        [[ -n $d ]] && printf ' %s%*s%s' "$c_del" "$w_del" "-$d" "$c_off"
      fi
      echo
    done <<<"$3"
  }

  section Staged "$c_stage" "$staged"
  section Unstaged "$c_work" "$unstaged"
  section Unmerged "$c_work" "$unmerged"
  section Untracked "$c_work" "$untracked"
}

# ---------------------------------------------------------------------------
# completion data
# ---------------------------------------------------------------------------

cmd_complete() {
  case ${1:-} in
    branches)
      { git for-each-ref --format='%(refname:short)' refs/heads
        git for-each-ref --format='%(refname:lstrip=3)' refs/remotes/origin
      } 2>/dev/null | grep -vx HEAD | sort -u ;;
    refs) git for-each-ref --format='%(refname:short)' refs/heads refs/remotes 2>/dev/null ;;
    worktrees) worktrees 2>/dev/null | cut -f1 | sed 's|.*/||' ;;
  esac
}

# ---------------------------------------------------------------------------

main() {
  local cmd=${1:-}
  [[ $# -gt 0 ]] && shift
  case $cmd in
    add) cmd_add "$@" ;;
    rm) cmd_rm "$@" ;;
    co) cmd_co "$@" ;;
    bd) cmd_bd "$@" ;;
    st) cmd_st "$@" ;;
    pr) cmd_pr "$@" ;;
    clone) cmd_clone "$@" ;;
    fix) cmd_fix "$@" ;;
    root) repo_root ;;
    _preview-branch) cmd_preview_branch "$@" ;;
    _preview-worktree) cmd_preview_worktree "$@" ;;
    _bd-rows) cmd_bd_rows "$@" ;;
    _bd-load) cmd_bd_load "$@" ;;
    _complete) cmd_complete "$@" ;;
    _is-pr) is_pr "$@" ;;
    ''|-h|--help|help) usage ;;
    *) err "unknown command: $cmd"; usage >&2; return 2 ;;
  esac
}

main "$@"
