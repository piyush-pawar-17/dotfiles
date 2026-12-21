#!/usr/bin/env bash
# Tests for git-helpers.sh and git-helpers.zsh. Run: bash tests/run.sh [test-name...]
#
# Each test runs in a subshell with errexit, in a fresh folder. fzf and gh are
# replaced by stub programs at the front of PATH.

set -o pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$ROOT/git-helpers.sh"
TMP=$(mktemp -d)
TMP=$(cd "$TMP" && pwd -P)
trap 'rm -rf "$TMP"' EXIT
export TMP

export GIT_CONFIG_GLOBAL="$TMP/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global user.name test
git config --global user.email test@example.com
git config --global init.defaultBranch main
git config --global advice.detachedHead false

# --- stubs -----------------------------------------------------------------

mkdir -p "$TMP/bin"
cat > "$TMP/bin/fzf" <<'EOF'
#!/usr/bin/env bash
# Record args and input; print input rows matching $FZF_PICK.
printf '%s\n' "$*" > "$TMP/fzf_args"
cat > "$TMP/fzf_in"
[ -n "${FZF_PICK:-}" ] || exit 130
grep -E -- "$FZF_PICK" "$TMP/fzf_in"
EOF
cat > "$TMP/bin/gh" <<'EOF'
#!/usr/bin/env bash
# Log the call. "pr create" and "pr view --web" succeed silently. Other
# "pr view" calls print $GH_VIEW if set ("none" = no PR, exit 1). Otherwise
# print $GH_OUT; fail if unset so unexpected calls show up.
printf '%s\n' "$*" >> "$TMP/gh_calls"
case "$1 $2" in
  "pr create")
    while [ $# -gt 0 ]; do
      case $1 in
        --title) printf '%s' "$2" > "$TMP/gh_title"; shift ;;
        --body) printf '%s' "$2" > "$TMP/gh_body"; shift ;;
      esac
      shift
    done
    exit 0 ;;
  "pr view")
    for a in "$@"; do [ "$a" = --web ] && exit 0; done
    if [ -n "${GH_VIEW:-}" ]; then
      [ "$GH_VIEW" = none ] && { echo "no pull requests found" >&2; exit 1; }
      printf '%s\n' "$GH_VIEW"; exit 0
    fi ;;
esac
[ -n "${GH_OUT:-}" ] || { echo "gh called unexpectedly: $*" >&2; exit 1; }
printf '%s\n' "$GH_OUT"
EOF
chmod +x "$TMP/bin/fzf" "$TMP/bin/gh"
export PATH="$TMP/bin:$PATH"

# --- origin ----------------------------------------------------------------

ORIGIN="$TMP/origin"
(
  git init -q "$ORIGIN" && cd "$ORIGIN"
  echo one > f && git add f && git commit -qm one
  git checkout -qb feature/remote && echo remote > r && git add r && git commit -qm remote
  git checkout -qb other main && echo other > o && git add o && git commit -qm other
  git checkout -qb forkwork main && echo fork > k && git add k && git commit -qm fork
  git update-ref refs/pull/7/head forkwork
  git checkout -q main && git branch -qD forkwork
) >/dev/null

origin_sha() { git -C "$ORIGIN" rev-parse "$1"; }

# --- assertions ------------------------------------------------------------

fail_msg() { echo "  assertion failed: $*" >&2; return 1; }
eq() { [[ $1 == "$2" ]] || fail_msg "expected [$2], got [$1]"; }
exists() { [[ -e $1 ]] || fail_msg "missing $1"; }
absent() { [[ ! -e $1 ]] || fail_msg "should not exist: $1"; }
has_branch() { git -C "$R" show-ref --verify --quiet "refs/heads/$1" || fail_msg "branch $1 missing"; }
no_branch() { ! git -C "$R" show-ref --verify --quiet "refs/heads/$1" || fail_msg "branch $1 should be gone"; }
sha_of() { git -C "$1" rev-parse HEAD; }
helpers() { "$BIN" "$@"; }

# Fresh layout: $R = <repo>, $R/main = default worktree.
setup_repo() {
  helpers clone "file://$ORIGIN" repo >/dev/null 2>&1 || fail_msg "clone failed"
  R="$PWD/repo"
}

# --- clone / fix -----------------------------------------------------------

test_clone_layout() {
  local out
  out=$(helpers clone "file://$ORIGIN" repo 2>/dev/null)
  R="$PWD/repo"
  eq "$out" "$R/main"
  eq "$(git -C "$R/.git" config core.bare)" true
  eq "$(git -C "$R" config remote.origin.fetch)" '+refs/heads/*:refs/remotes/origin/*'
  eq "$(git -C "$R" symbolic-ref --short refs/remotes/origin/HEAD)" origin/main
  eq "$(git -C "$R" for-each-ref --format='%(refname:short)' refs/heads)" main
  eq "$(git -C "$R/main" rev-parse --abbrev-ref 'main@{upstream}')" origin/main
}

test_clone_default_dir() {
  local out
  cp -r "$ORIGIN" proj.git
  out=$(helpers clone "file://$PWD/proj.git" 2>/dev/null)
  eq "$out" "$PWD/proj/main"
}

test_fix() {
  git clone -q --bare "file://$ORIGIN" r2/.git 2>/dev/null
  cd r2
  helpers fix 2>/dev/null
  eq "$(git config remote.origin.fetch)" '+refs/heads/*:refs/remotes/origin/*'
  eq "$(git symbolic-ref --short refs/remotes/origin/HEAD)" origin/main
  git rev-parse --verify -q origin/other >/dev/null || fail_msg "origin/other missing"
}

# --- add -------------------------------------------------------------------

test_add_new_branch() {
  setup_repo
  cd "$R"
  local out
  out=$(helpers add feat/x 2>/dev/null)
  eq "$out" "$R/feat-x"
  eq "$(git -C "$R/feat-x" branch --show-current)" feat/x
  eq "$(sha_of "$R/feat-x")" "$(origin_sha main)"
  ! git -C "$R" rev-parse --verify -q 'feat/x@{upstream}' >/dev/null 2>&1 || fail_msg "new branch should not track"
}

test_add_remote_branch() {
  setup_repo
  cd "$R"
  helpers add feature/remote >/dev/null 2>&1
  exists "$R/feature-remote"
  eq "$(sha_of "$R/feature-remote")" "$(origin_sha feature/remote)"
  eq "$(git -C "$R" rev-parse --abbrev-ref 'feature/remote@{upstream}')" origin/feature/remote
}

test_add_local_branch_wins() {
  cp -r "$ORIGIN" origin2
  git -C origin2 branch -q loc main   # remote "loc" at main; local must win
  helpers clone "file://$PWD/origin2" repo >/dev/null 2>&1
  R="$PWD/repo"
  cd "$R"
  git branch -q -f loc origin/other
  helpers add loc >/dev/null 2>&1
  eq "$(sha_of "$R/loc")" "$(origin_sha other)"
}

test_add_base_override() {
  setup_repo
  cd "$R"
  helpers add feat/y origin/other >/dev/null 2>&1
  eq "$(sha_of "$R/feat-y")" "$(origin_sha other)"
}

test_add_bad_base() {
  setup_repo
  cd "$R"
  ! helpers add feat/z origin/nope >/dev/null 2>&1 || fail_msg "should fail"
  absent "$R/feat-z"
}

test_add_existing_path() {
  setup_repo
  cd "$R"
  mkdir "$R/feat-x"
  ! helpers add feat/x >/dev/null 2>&1 || fail_msg "should fail"
  no_branch feat/x
}

test_add_from_inside_worktree() {
  setup_repo
  cd "$R/main"
  eq "$(helpers add x 2>/dev/null)" "$R/x"
}

test_add_setup_script() {
  setup_repo
  cd "$R"
  cat > "$R/.worktree-setup" <<'EOF'
#!/bin/sh
echo "noise on stdout"
printf '%s|%s|%s\n' "$PWD" "$1" "$2" > "$PWD/setup.log"
EOF
  chmod +x "$R/.worktree-setup"
  eq "$(helpers add feat/s 2>/dev/null)" "$R/feat-s"
  eq "$(cat "$R/feat-s/setup.log")" "$R/feat-s|feat/s|$R/main"
}

test_add_setup_failure() {
  setup_repo
  cd "$R"
  printf '#!/bin/sh\nexit 3\n' > "$R/.worktree-setup"
  chmod +x "$R/.worktree-setup"
  local out rc=0
  out=$(helpers add feat/f 2>/dev/null) || rc=$?
  eq "$rc" 1
  eq "$out" "$R/feat-f"
  exists "$R/feat-f"
}

test_add_pr_same_repo() {
  setup_repo
  cd "$R"
  eq "$(GH_OUT=$'feature/remote\tfalse\tme\t3' helpers add '#3' 2>/dev/null)" "$R/feature-remote"
  eq "$(git -C "$R" rev-parse --abbrev-ref 'feature/remote@{upstream}')" origin/feature/remote
}

test_add_pr_fork() {
  setup_repo
  cd "$R"
  eq "$(GH_OUT=$'main\ttrue\talice\t7' helpers add https://github.com/o/r/pull/7 2>/dev/null)" "$R/alice-main"
  eq "$(git -C "$R/alice-main" branch --show-current)" alice/main
  eq "$(sha_of "$R/alice-main")" "$(origin_sha refs/pull/7/head)"
}

# A normal (non-bare) clone: <repo> is the main checkout, so gwa needs a path.
normal_clone() {
  git clone -q "file://$ORIGIN" n
  git -C n remote set-head origin -a >/dev/null
  R="$PWD/n"
}

test_add_normal_clone_needs_path() {
  normal_clone
  cd "$R"
  local rc=0 msg
  msg=$(helpers add feature/remote 2>&1 >/dev/null) || rc=$?
  eq "$rc" 2
  [[ $msg == *'-p'* ]] || fail_msg "error names -p: $msg"
  absent "$R/feature-remote"
}

test_add_normal_clone_into_folder() {
  normal_clone
  cd "$R"
  local out
  out=$(GH_OUT=$'feature/remote\tfalse\tme\t3' helpers add '#3' -p ../ 2>/dev/null)
  eq "$out" "$(cd .. && pwd -P)/feature-remote"
  eq "$(git -C "$out" branch --show-current)" feature/remote
  eq "$(git -C "$R" rev-parse --abbrev-ref 'feature/remote@{upstream}')" origin/feature/remote
  eq "$(git -C "$R" status --porcelain)" ""
}

test_add_normal_clone_exact_path() {
  normal_clone
  cd "$R"
  local out
  out=$(helpers add --path=../wt-n feat/n origin/other 2>/dev/null)
  eq "$out" "$(cd .. && pwd -P)/wt-n"
  eq "$(sha_of "$out")" "$(origin_sha other)"
}

test_add_path_flag_in_bare_repo() {
  setup_repo
  cd "$R"
  mkdir elsewhere
  eq "$(helpers add feat/p --path elsewhere 2>/dev/null)" "$R/elsewhere/feat-p"
  eq "$(helpers add -p"$PWD/../exact" feat/q 2>/dev/null)" "$(cd .. && pwd -P)/exact"
}

test_add_bad_options() {
  setup_repo
  cd "$R"
  local rc=0
  helpers add -x feat/o >/dev/null 2>&1 || rc=$?
  eq "$rc" 2
  rc=0
  helpers add feat/o -p >/dev/null 2>&1 || rc=$?
  eq "$rc" 2
  no_branch feat/o
}

test_add_bare_number_is_branch() {
  setup_repo
  cd "$R"
  eq "$(helpers add 123 2>/dev/null)" "$R/123"
  has_branch 123
}

test_is_pr() {
  helpers _is-pr '#12' || fail_msg "#12"
  helpers _is-pr https://github.com/o/r/pull/12 || fail_msg url
  helpers _is-pr https://github.com/o/r/pull/12/files || fail_msg url/files
  ! helpers _is-pr 12 || fail_msg "bare number"
  ! helpers _is-pr feat/x || fail_msg branch
  ! helpers _is-pr https://github.com/o/r/pull/abc || fail_msg "non-numeric"
}

# --- co --------------------------------------------------------------------

test_co_arg() {
  setup_repo
  cd "$R/main"
  helpers co other >/dev/null 2>&1
  eq "$(git branch --show-current)" other
}

test_co_pr_fork() {
  setup_repo
  cd "$R/main"
  GH_OUT=$'main\ttrue\talice\t7' helpers co '#7' >/dev/null 2>&1
  eq "$(git branch --show-current)" alice/main
}

test_co_picker() {
  setup_repo
  cd "$R/main"
  git branch -q loc origin/main
  FZF_PICK=$'^feature/remote\t' helpers co >/dev/null 2>&1
  eq "$(git branch --show-current)" feature/remote
  eq "$(cut -f1 "$TMP/fzf_in" | head -2 | tr '\n' ' ')" "loc main "
  grep -q $'^other\torigin/other\t.*(origin)' "$TMP/fzf_in" || fail_msg "remote row"
  ! grep -q $'^HEAD\t' "$TMP/fzf_in" || fail_msg "origin/HEAD listed"
  grep -q -- '--layout=reverse --no-sort' "$TMP/fzf_args" || fail_msg "locals on top while filtering"
}

# --- b ---------------------------------------------------------------------

# Branches for gb: feature/remote (worktree, 1 commit ahead, dirty), loc (no
# changes), main (current), old (upstream gone).
setup_b() {
  cp -r "$ORIGIN" origin2
  helpers clone "file://$PWD/origin2" repo >/dev/null 2>&1
  R="$PWD/repo"
  cd "$R/main"
  helpers add feature/remote >/dev/null 2>&1
  (cd "$R/feature-remote" && printf 'a\nb\n' > x && git add x && git commit -qm x &&
    echo more >> r && printf '1\n2\n' > u)
  git branch -q loc origin/main
  git branch -q old origin/other
  git -C ../../origin2 branch -qD other
  git fetch -q --prune origin
  # gh api graphql rows (after -q): number state isDraft isCrossRepository owner head.
  # feature/remote has an older closed PR listed first; its open one wins.
  GH_OUT=$'2\tCLOSED\tfalse\tfalse\tme\tfeature/remote\n5\tOPEN\tfalse\tfalse\tme\tfeature/remote\n9\tMERGED\tfalse\tfalse\tme\told\n7\tOPEN\ttrue\ttrue\talice\tmain'
  export GH_OUT
}

test_b_table() {
  setup_b
  local out
  out=$(helpers b)
  [[ $out != *$'\e'* ]] || fail_msg "colors when piped"
  eq "$(sed -n 1p <<<"$out")" "  branch          vs main  uncommitted  upstream  PR"
  eq "$(printf '%s\n' "$out" | sed -n 3,4p)" "  loc
* main"
  # Glob: arrow padding depends on the locale's character counting.
  [[ $(sed -n 2p <<<"$out") == '  feature/remote  +3/-0    +3/-0        ↑1  '*' #5 open' ]] || fail_msg "feature row: $out"
  [[ $(sed -n 5p <<<"$out") == '  old             +1/-0                 gone  '*'#9 merged' ]] || fail_msg "old row: $out"
}

test_b_pr_query() {
  setup_b
  : > "$TMP/gh_calls"
  helpers b >/dev/null
  # One call, with each local branch, and the part after "<owner>/".
  eq "$(grep -c '^api graphql' "$TMP/gh_calls")" 1
  local h
  for h in feature/remote remote loc main old; do
    grep -Eq " -f h[0-9]+=$h( |\$)" "$TMP/gh_calls" || fail_msg "no query for $h"
  done
  : > "$TMP/gh_calls"
  GH_VIEW=https://x/pull/5 helpers b -o feature/remote >/dev/null 2>&1
  ! grep -Eq ' -f h[0-9]+=loc( |$)' "$TMP/gh_calls" || fail_msg "gb -o <branch> asks for one branch"
}

test_b_no_gh() {
  setup_b
  unset GH_OUT
  local out
  out=$(helpers b 2>&1)
  [[ $out != *'#'* && $out != *'unexpectedly'* ]] || fail_msg "PR column without gh: $out"
  eq "$(sed -n 1p <<<"$out")" "  branch          vs main  uncommitted  upstream"
  [[ $(sed -n 2p <<<"$out") == '  feature/remote  +3/-0    +3/-0        ↑1' ]] || fail_msg "row: $out"
}

test_b_open() {
  setup_b
  : > "$TMP/gh_calls"
  GH_VIEW=https://x/pull/5 helpers b -o feature/remote >out 2>/dev/null
  eq "$(cat out)" https://x/pull/5
  grep -qx 'pr view 5 --web' "$TMP/gh_calls" || fail_msg "opened #5"
  ! helpers b -o loc 2>err || fail_msg "no PR should fail"
  grep -q 'no PR found for loc' err || fail_msg "error text"
  ! helpers b loc 2>/dev/null || fail_msg "branch without -o"
}

test_b_open_picker() {
  setup_b
  : > "$TMP/gh_calls"
  FZF_PICK='^old'$'\t' GH_VIEW=https://x/pull/9 helpers b -o >/dev/null 2>&1
  # The header row, then rows with a PR.
  eq "$(cut -f1,2 "$TMP/fzf_in" | tr '\t\n' ': ')" ": feature/remote:5 old:9 "
  grep -q -- '--header-lines=1' "$TMP/fzf_args" || fail_msg "header line"
  grep -qx 'pr view 9 --web' "$TMP/gh_calls" || fail_msg "opened #9"
  grep -q -- '--with-nth=3' "$TMP/fzf_args" || fail_msg "hidden fields"
}

# --- rm --------------------------------------------------------------------

test_rm_deletes_branch() {
  setup_repo
  cd "$R"
  helpers add feat/x >/dev/null 2>&1
  helpers rm feat-x 2>/dev/null
  absent "$R/feat-x"
  no_branch feat/x
}

test_rm_keep() {
  setup_repo
  cd "$R"
  helpers add feat/x >/dev/null 2>&1
  helpers rm -k feat-x 2>/dev/null
  absent "$R/feat-x"
  has_branch feat/x
}

dirty_pair() {
  setup_repo
  cd "$R"
  helpers add feat/d >/dev/null 2>&1
  helpers add feat/c >/dev/null 2>&1
  echo junk > "$R/feat-d/junk"
}

test_rm_dirty_declined() {
  dirty_pair
  echo n | helpers rm feat-d feat-c 2>/dev/null || true
  exists "$R/feat-d"
  has_branch feat/d
  absent "$R/feat-c"
  no_branch feat/c
}

test_rm_dirty_accepted() {
  dirty_pair
  echo y | helpers rm feat-d feat-c 2>/dev/null
  absent "$R/feat-d"
  absent "$R/feat-c"
  no_branch feat/d
}

test_rm_dirty_prompt_text() {
  dirty_pair
  echo junk > "$R/feat-c/junk"
  local msg
  msg=$(echo n | helpers rm feat-d feat-c 2>&1 >/dev/null) || true
  [[ $msg == *"2 dirty worktrees (feat-d, feat-c). Force remove all? [y/N]"* ]] || fail_msg "prompt: $msg"
}

test_rm_force() {
  dirty_pair
  helpers rm -f feat-d feat-c 2>/dev/null </dev/null
  absent "$R/feat-d"
  absent "$R/feat-c"
}

test_rm_default_branch_kept() {
  setup_repo
  cd "$R"
  helpers rm main 2>/dev/null
  absent "$R/main"
  has_branch main
}

test_rm_by_path_from_inside() {
  setup_repo
  cd "$R"
  helpers add feat/x >/dev/null 2>&1
  cd "$R/feat-x"
  helpers rm . 2>/dev/null
  absent "$R/feat-x"
}

test_rm_picker() {
  setup_repo
  cd "$R"
  helpers add feat/x >/dev/null 2>&1
  helpers add feat/y >/dev/null 2>&1
  FZF_PICK='/feat-(x|y)'$'\t' helpers rm 2>/dev/null
  absent "$R/feat-x"
  absent "$R/feat-y"
  exists "$R/main"
  grep -q 'feat-x.*(.*feat/x' "$TMP/fzf_in" || fail_msg "row shows folder (branch)"
  grep -q -- '--preview' "$TMP/fzf_args" || fail_msg "no preview"
}

# --- bd --------------------------------------------------------------------

test_bd() {
  cp -r "$ORIGIN" origin2
  helpers clone "file://$PWD/origin2" repo >/dev/null 2>&1
  R="$PWD/repo"
  cd "$R"
  helpers add wtb >/dev/null 2>&1
  git branch -q free origin/main
  git branch -q gonebr origin/other
  git branch -q -u origin/other gonebr >/dev/null
  git -C ../origin2 branch -qD other
  cd "$R/main"
  # The list opens from local refs, before any fetch: nothing is [gone] yet.
  FZF_PICK=$'^gonebr\t' helpers bd >/dev/null 2>&1
  no_branch gonebr
  has_branch free
  eq "$(cut -f1 "$TMP/fzf_in" | tr '\n' ' ')" "free gonebr "
  ! grep -q '\[gone\]' "$TMP/fzf_in" || fail_msg "[gone] before fetch"
  grep -q 'load:transform:.*_bd-load' "$TMP/fzf_args" || fail_msg "load bind"
  grep -q -- '--id-nth=1' "$TMP/fzf_args" || fail_msg "id-nth"
}

# The load handler: first load preselects [gone] rows and starts the fetch;
# the second selects rows the fetch turned [gone] in place (the reload keeps
# the first list's order) and keeps the cursor.
test_bd_load() {
  cp -r "$ORIGIN" origin2
  helpers clone "file://$PWD/origin2" repo >/dev/null 2>&1
  R="$PWD/repo"
  cd "$R/main"
  git branch -q free origin/main
  git branch -q old origin/feature/remote
  git branch -q -u origin/feature/remote old >/dev/null
  git branch -q gonebr origin/other
  git branch -q -u origin/other gonebr >/dev/null
  git -C ../../origin2 branch -qD feature/remote
  git fetch -q --prune origin
  git -C ../../origin2 branch -qD other
  local state="$TMP/bd_state" out
  : > "$state"
  out=$(helpers _bd-load "$state")
  [[ $out == 'toggle+down+first+reload-sync:'*'_bd-rows fetch '* ]] || fail_msg "first load: $out"
  grep -qx 'gone old' "$state" || fail_msg "state records old"
  out=$(helpers _bd-rows fetch "$state" | cut -f1 | tr '\n' ' ')
  eq "$out" "old free gonebr "
  eq "$(FZF_POS=2 helpers _bd-load "$state")" "pos(3)+select+pos(2)+change-header()"
  eq "$(FZF_QUERY=x helpers _bd-load "$state")" "change-header()"
  git remote set-url origin "file://$PWD/nope"
  helpers _bd-rows fetch "$state" >/dev/null
  eq "$(FZF_QUERY=x helpers _bd-load "$state")" "change-header(fetch failed; using local refs)"
}

# --- pr --------------------------------------------------------------------

test_pr_creates_after_push() {
  setup_repo
  cd "$R"
  cd "$(helpers add feat/pr 2>/dev/null)"
  git commit -q --allow-empty -m work
  : > "$TMP/gh_calls"
  GH_VIEW=none helpers pr --draft --fill >/dev/null 2>&1
  eq "$(git rev-parse origin/feat/pr)" "$(git rev-parse HEAD)"
  eq "$(git rev-parse --abbrev-ref '@{upstream}')" origin/feat/pr
  grep -qx 'pr create --head feat/pr --draft --fill' "$TMP/gh_calls" || fail_msg "create call: $(cat "$TMP/gh_calls")"
}

# An editor that saves what it was given, then applies $EDIT_SCRIPT (sed).
pr_editor() {
  cat > "$TMP/editor" <<'EOF'
#!/bin/sh
cp "$1" "$TMP/draft"
[ -n "${EDIT_SCRIPT:-}" ] && sed -i.bak "$EDIT_SCRIPT" "$1"
exit 0
EOF
  chmod +x "$TMP/editor"
  export GIT_EDITOR="$TMP/editor"
}

test_pr_prefill_one_commit() {
  setup_repo
  cd "$R"
  cd "$(helpers add feat/one 2>/dev/null)"
  git commit -q --allow-empty -m 'feat: the title' -m 'Body line.'
  pr_editor
  rm -f "$TMP/gh_title" "$TMP/gh_body"
  GH_VIEW=none helpers pr --draft >/dev/null 2>&1
  eq "$(cat "$TMP/draft")" $'feat: the title\n\nBody line.'
  eq "$(cat "$TMP/gh_title")" 'feat: the title'
  eq "$(cat "$TMP/gh_body")" 'Body line.'
  grep -q -- '--draft' "$TMP/gh_calls" || fail_msg "flags kept"
}

test_pr_prefill_many_commits_and_template() {
  setup_repo
  cd "$R"
  cd "$(helpers add feat/many 2>/dev/null)"
  mkdir .github && printf '## Testing\n' > .github/pull_request_template.md
  git add .github && git commit -qm 'first change'
  git commit -q --allow-empty -m 'second change'
  pr_editor
  EDIT_SCRIPT='1s/.*/Edited title/' GH_VIEW=none helpers pr >/dev/null 2>&1
  eq "$(cat "$TMP/draft")" $'first change\n\n- first change\n- second change\n\n## Testing'
  eq "$(cat "$TMP/gh_title")" 'Edited title'
  eq "$(cat "$TMP/gh_body")" $'- first change\n- second change\n\n## Testing'
}

test_pr_empty_title_cancels() {
  setup_repo
  cd "$R"
  cd "$(helpers add feat/cancel 2>/dev/null)"
  git commit -q --allow-empty -m work
  pr_editor
  : > "$TMP/gh_calls"
  ! EDIT_SCRIPT='1s/.*//' GH_VIEW=none helpers pr >/dev/null 2>&1 || fail_msg "should fail"
  ! git rev-parse -q --verify origin/feat/cancel >/dev/null || fail_msg "should not push"
  ! grep -q 'pr create' "$TMP/gh_calls" || fail_msg "should not create"
}

test_pr_skips_push_when_up_to_date() {
  setup_repo
  cd "$R"
  cd "$(helpers add feature/remote 2>/dev/null)"
  git config remote.origin.pushurl /nonexistent   # any push would fail
  GH_VIEW=none helpers pr --fill >/dev/null 2>&1 || fail_msg "should not push"
}

test_pr_opens_existing() {
  setup_repo
  cd "$R"
  cd "$(helpers add feature/remote 2>/dev/null)"
  : > "$TMP/gh_calls"
  local out err
  out=$(GH_VIEW=$'5\tMERGED\thttps://x/pull/5' helpers pr --draft 2>"$TMP/err")
  eq "$out" https://x/pull/5
  grep -q 'PR #5 is merged' "$TMP/err" || fail_msg "state note"
  grep -q 'ignoring: --draft' "$TMP/err" || fail_msg "ignored flags note"
  grep -qx 'pr view feature/remote --web' "$TMP/gh_calls" || fail_msg "web call"
  ! grep -q 'pr create' "$TMP/gh_calls" || fail_msg "should not create"
}

test_pr_refuses_default_branch() {
  setup_repo
  cd "$R/main"
  ! GH_VIEW=none helpers pr >/dev/null 2>&1 || fail_msg "should fail on main"
}

# --- st --------------------------------------------------------------------

# A plain repo with one commit: f (2 lines), g (1 line).
st_repo() {
  git init -q s && cd s
  printf 'a\nb\n' > f && echo g > g && git add f g && git commit -qm one
}

test_st_sections_and_counts() {
  st_repo
  printf 'a\nB\nc\n' > f && git add f        # staged: +2 -1
  echo more >> g                             # unstaged: +1 -0
  printf '1\n2\n3\n' > new                   # untracked file: 3 lines
  mkdir dir && echo x > dir/a && printf 'y\nz\n' > dir/b   # untracked dir: 3 lines
  local out
  out=$(helpers st)
  eq "$out" "Staged
  M  f     +2 -1

Unstaged
  M  g     +1 -0

Untracked
  ?  dir/  +3
  ?  new   +3"
}

test_st_same_file_staged_and_unstaged() {
  st_repo
  echo x >> f && git add f && echo y >> f
  local out
  out=$(helpers st)
  [[ $out == "Staged"*"M  f  +1 -0"*"Unstaged"*"M  f  +1 -0" ]] || fail_msg "$out"
}

test_st_rename_and_binary() {
  st_repo
  git mv f h
  printf '\0\1x' > bin && git add bin
  local out
  out=$(helpers st)
  [[ $out == *"R  f -> h  +0 -0"* ]] || fail_msg "rename: $out"
  [[ $out == *"A  bin     binary"* ]] || fail_msg "binary: $out"
}

test_st_deleted() {
  st_repo
  git rm -q g
  rm f
  local out
  out=$(helpers st)
  [[ $out == "Staged"*"D  g  +0 -1"*"Unstaged"*"D  f  +0 -2" ]] || fail_msg "$out"
}

test_st_clean_prints_nothing() {
  st_repo
  eq "$(helpers st)" ""
}

test_st_from_subdir_shows_whole_repo() {
  st_repo
  mkdir sub && echo x > sub/x && echo y > top
  cd sub
  local out
  out=$(helpers st)
  [[ $out == *"sub/"* && $out == *"top"* ]] || fail_msg "$out"
}

test_st_unborn() {
  git init -q s && cd s
  echo x > f && git add f
  eq "$(helpers st)" "Staged
  A  f  +1 -0"
}

test_st_unmerged() {
  st_repo
  git checkout -qb side && echo side > g && git commit -qam side
  git checkout -q main && echo main > g && git commit -qam main
  git merge -q side >/dev/null 2>&1 || true
  echo x >> f
  eq "$(helpers st)" "Unstaged
  M  f  +1 -0

Unmerged
  U  g  both modified"
}

test_st_conflict_kinds() {
  st_repo
  echo base > m && echo base > d && git add m d && git commit -qm base
  git checkout -qb side
  echo side > m && git rm -q d && echo side > new && git add m new && git commit -qm side
  git checkout -q main
  echo main > m && echo main > d && echo main > new && git add new && git commit -qam main
  git merge -q side >/dev/null 2>&1 || true
  local out
  out=$(helpers st)
  [[ $out == *"U  d    deleted by them"* ]] || fail_msg "deleted by them: $out"
  [[ $out == *"U  m    both modified"* ]] || fail_msg "both modified: $out"
  [[ $out == *"U  new  both added"* ]] || fail_msg "both added: $out"
}

test_st_no_color_when_piped() {
  st_repo
  echo x >> f
  [[ $(helpers st) != *$'\e'* ]] || fail_msg "colors in piped output"
}

# --- previews / completion -------------------------------------------------

test_preview_branch() {
  setup_repo
  cd "$R"
  local out
  out=$(helpers _preview-branch origin/other other)
  [[ $out == *'↑1'*'↓0'* ]] || fail_msg "ahead/behind: $out"
  out=$(helpers _preview-branch main)
  [[ $out == *"worktree:"*"$R/main"* ]] || fail_msg "worktree line: $out"
}

test_preview_cmd_runs() {
  setup_repo
  cd "$R"
  FZF_PICK=x helpers co >/dev/null 2>&1 || true
  local cmd
  cmd=$(sed -n 's/.*--preview=\(.*\)$/\1/p' "$TMP/fzf_args")
  cmd=${cmd//\{2\}/origin/other}
  cmd=${cmd//\{1\}/other}
  [[ $(eval "$cmd") == *other* ]] || fail_msg "preview command: $cmd"
}

test_complete() {
  setup_repo
  cd "$R"
  helpers add feat/x >/dev/null 2>&1
  [[ $(helpers _complete branches) == *feature/remote* ]] || fail_msg branches
  ! helpers _complete branches | grep -qx HEAD || fail_msg "HEAD listed"
  eq "$(helpers _complete worktrees | tr '\n' ' ')" "feat-x main "
}

# --- wrappers --------------------------------------------------------------

test_wrapper_zsh() {
  command -v zsh >/dev/null || return 0
  setup_repo
  cd "$R"
  zsh -fc '
    source "$1/git-helpers.zsh"
    cd "$2" && gwa feat/w >/dev/null 2>&1
    cd "$2/feat-w" && gwr feat-w 2>/dev/null
    print -rn -- "$PWD|$(whence -w gco)"' _ "$ROOT" "$R" > out
  eq "$(cat out)" "$R|gco: function"
  absent "$R/feat-w"
}

test_wrapper_help() {
  command -v zsh >/dev/null || return 0
  local name out
  for name in gwa gwr gco gb gbd gss gpr gclone gfix gl glc gpc glo ghelp; do
    out=$(zsh -fc 'source "$1/git-helpers.zsh"; '"$name"' -h && '"$name"' --help' _ "$ROOT") ||
      fail_msg "$name -h failed"
    [[ $out == "usage: $name"* && $out == *example* ]] || fail_msg "$name help: $out"
  done
  out=$(zsh -fc 'source "$1/git-helpers.zsh"; ghelp' _ "$ROOT")
  [[ $out == *"gwa [-p path]"* && $out == *"glo [git log args]"* ]] || fail_msg "ghelp: $out"
}

# --- runner ----------------------------------------------------------------

pass=0 failed=0
if [[ $# -gt 0 ]]; then
  tests=("$@")
else
  tests=($(declare -F | awk '{print $3}' | grep '^test_'))
fi

for t in "${tests[@]}"; do
  dir=$(mktemp -d "$TMP/t.XXXXXX")
  # Not inside "if": bash ignores errexit in a condition.
  (cd "$dir" && set -e && "$t") > "$TMP/log" 2>&1
  if [[ $? -eq 0 ]]; then
    pass=$((pass + 1)); echo "ok   $t"
  else
    failed=$((failed + 1)); echo "FAIL $t"; sed 's/^/     /' "$TMP/log"
  fi
done

printf '\n%s passed, %s failed\n' "$pass" "$failed"
[[ $failed -eq 0 ]]
