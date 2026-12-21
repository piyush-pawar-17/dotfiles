# git-helpers — spec

A bash executable (`git-helpers.sh`) with subcommands, plus a thin zsh wrapper file that
gives it short command names, for a bare-repo + flat-worktree layout. Plain
`git` is never wrapped or changed.

## Goals

The pain points this addresses:

1. Creating a worktree needs the whole command, base branch included.
2. Worktrees must be flat: bare repo at `<repo>/.git`, worktrees at `<repo>/<flat-branch>`.
3. Fuzzy picker for checking out branches.
4. Removing a worktree also deletes its local branch, with an option to keep it.
5. Run setup commands on a new worktree.
6. Fuzzy multi-select branch delete.
7. A GitHub PR (`#123` or URL) works wherever a branch is accepted.
8. Creating a worktree reuses a same-name remote branch instead of making a new one.

## Form

- `git-helpers.sh`: a bash executable holding all the logic, with subcommands
  `add`, `rm`, `co`, `bd`, `st`, `clone`, `fix`, `root`. Written for bash 3.2 (stock
  macOS): no associative arrays, no `mapfile`. No build step. Not put on
  `PATH`: the wrapper calls the `git-helpers.sh` next to it by path.
- `git-helpers.zsh`: sourced from `.zshrc` after `compinit`. Defines the short
  commands as functions (`gwa`=`add`, `gwr`=`rm`, `gco`=`co`, `gbd`=`bd`,
  `gb`=`b`, `gss`=`st`, `gpr`=`pr`, `gclone`=`clone`, `gfix`=`fix`), the
  pull/push/log commands, `ghelp`, and completion. Each short command takes
  `-h`/`--help` as its first argument to print its usage, flags and examples;
  `ghelp` lists them all, both from one table in the file.
  `GIT_HELPERS_BIN` overrides the script path.
- No bash wrapper for now; `git-helpers.sh` itself does not depend on the user's shell.
- Same files on the personal and work machines. Nothing machine-specific;
  per-repo behavior comes from per-repo files only.
- Dependencies: `git`, `fzf`, `gh` (only for PR input).
- Short commands, not a `git` wrapper.

## Terms

- **`<repo>`**: the parent folder of the bare repo, i.e.
  `dirname "$(git rev-parse --path-format=absolute --git-common-dir)"`.
  Every command works from anywhere inside `<repo>`.
- **Default branch**: what `origin/HEAD` points to.
- **Flat name**: the branch name with every `/` replaced by `-`.
- **PR input**: `#<number>` or a GitHub PR URL (`…/pull/<number>`, optionally
  followed by `/files`, `?…` or `#…`). A bare number (`123`) is a branch name,
  never a PR.

## Output convention

Commands that create a worktree (`gwa`, `gclone`) print **only the worktree path**
to stdout. Everything else (git output, fetch output, setup script output,
warnings) goes to stderr, so `cd "$(gwa feat/x)"` works. No command `cd`s the
user's shell, except the `gwr` wrapper as noted below.

## Commands

### `gwa [-p <path>] <branch | PR> [base]` — add a worktree

`-p <path>` / `--path <path>` / `--path=<path>` may come anywhere; see step 4.

1. `git fetch origin` (to stderr). If it fails, warn and continue with local refs.
2. Resolve the input:
   - PR input → `gh pr view <input> --json headRefName,isCrossRepository,headRepositoryOwner,number`.
     - Same-repo PR → branch = `headRefName`; continue with the normal rules.
     - Fork PR → branch = `<owner>/<headRefName>` (e.g. `alice/main`); fetch
       `pull/<number>/head` into that local branch if it does not exist.
3. Pick the branch, in this order:
   1. A local branch `<branch>` exists → use it.
   2. `origin/<branch>` exists → create a local branch that tracks it.
   3. Otherwise → create `<branch>` from `[base]` (default `origin/HEAD`), with
      no upstream (`--no-track`), so it doesn't track the default branch.
      An unknown base is an error; a missing `origin/HEAD` says to run `gfix`.
4. Path:
   - `-p <path>` given: an existing folder → `<path>/<flat name>` inside it
     (so `gwa -p ../ '#12'` puts it next to the checkout); otherwise `<path>`
     is the worktree path.
   - No `-p`, bare repo (`core.bare` is true, the `gclone` layout) →
     `<repo>/<flat name>`.
   - No `-p`, normal clone → error (exit 2, before any fetch): `<repo>` is the
     main checkout, so the worktree would land inside it.
   - If the path exists → error, nothing created.
5. Create the worktree.
6. If `<repo>/.worktree-setup` exists and is executable, run it with cwd = the
   new worktree and arguments `<branch> <main-worktree-path>`
   (main worktree = the default branch's worktree, empty if none). Output goes
   to stderr.
   - If it exits non-zero: keep the worktree, warn on stderr, still print the
     path, return non-zero.
7. Print the path.

### `gwr [-k] [-f] [worktree...]` — remove worktrees

- Arguments: a folder name under `<repo>` (`feat-x`) or a path (`.`, `../feat-x`).
- No arguments → fzf multi-select picker of worktrees (bare entry excluded).
  - Row: `<folder>  (<branch>)`, folder padded so branch names line up;
    detached → `(detached)`. Folder and branch names are colored.
  - Preview: colored `git status -s` and the last 10 commits.
- Clean worktrees are removed without prompting.
- Dirty worktrees (any `git status --porcelain` output), without `-f`: one
  prompt for all of them:
  `2 dirty worktrees (feat-x, fix-y). Force remove all? [y/N]`.
  No → only the dirty ones are skipped. With `-f` → no prompt, force remove.
- `git-helpers.sh rm` works from `<repo>`. If the shell's current folder was removed, the
  `gwr` wrapper `cd`s it to `<repo>` afterwards (an executable can't change its
  caller's folder).
- After removing, delete each worktree's branch with `git branch -D`, unless `-k`.
- The default branch is never deleted, even without `-k` (its worktree folder
  can still be removed).

### `gco [branch | PR]` — checkout

- With an argument → `git checkout <args>` (PR input fetches origin and is
  resolved to its branch as in `gwa`, fork naming included). Errors are git's
  own; e.g. if the branch is checked out in another worktree, git's error is
  shown as is.
- No argument → fzf picker:
  - Local branches first (current one marked `*` in green), then remote-only
    branches (dimmed, tagged `(origin)`). The list reads top-down and keeps
    this order while filtering (no score sort), so local matches stay on top. `origin/HEAD` is not listed. Picking
    a remote-only branch creates a tracking branch (git's checkout DWIM).
  - Preview (colored): ahead/behind vs `origin/HEAD` and the worktree path if the
    branch has one (on top, so a long log can't push them out of view), then
    `git log --graph` of the branch's recent commits.

### `gbd` — delete branches

1. fzf multi-select of local branches, built from local refs so it opens at
   once. Excluded: the current branch, the default branch, and any branch
   checked out in a worktree.
2. Branches whose upstream is gone are listed first with a red `[gone]` tag and
   preselected.
3. While the list is open, `git fetch --prune origin` runs (header:
   `fetching origin…`). When it finishes, the list is reloaded in the same
   order, so no row moves: selections are kept by branch name, and branches the
   fetch turned `[gone]` get the tag and are selected where they are (only while
   no query is typed, since rows are selected by position). If the
   fetch fails, the header says so and the local list stays.
4. Same preview as `gco`.
5. Delete the selected branches with `git branch -D`.

### `gb [-o [branch]]` — local branches with changes and PRs

```
  branch          vs main  uncommitted  upstream  PR
  feature/remote  +3/-0    +3/-0        ↑1        #5 open
  loc
* main
  old             +1/-0                 gone      #9 merged
```

- A bold header row titles the columns (both counts are plain numbers), then
  one row per local branch (`for-each-ref` order); current one marked `*` in
  green. Columns, each left out (with its title) when no row has a value:
  - `vs <default>`: `+added/-removed` (added green, removed red, `/` plain) of the branch's commits vs `origin/HEAD`
    (`git diff origin/HEAD...<branch>`, what a PR shows). Blank for the default
    branch and branches with no changes.
  - `uncommitted`: `+added/-removed`, added in yellow, in the branch's worktree
    (staged + unstaged vs `HEAD`, untracked files counted as added, as in
    `gss`). Blank without a worktree or when clean.
  - `upstream`: `↑ahead ↓behind` vs the upstream (local refs, no fetch), or red `gone`.
  - `PR`: `#N <state>` from one `gh api graphql` call that asks for the PRs
    of each local branch by head name (`<owner>/<head>` also asks for
    `<head>`), so the repo's PR count does not matter.
    States: `open` (green), `draft` (dim), `merged` (magenta), `closed` (red).
    Fork PRs match `<owner>/<head>`, as `gwa` names them. A branch with several
    PRs shows its open one, else the newest. No `gh`, or a failing one: no PR
    column.
- The PR call and the branches' counts run at the same time (up to one branch
  per CPU at once); rows keep `for-each-ref` order.
- Colors only when stdout is a terminal.
- `gb -o <branch>`: open that branch's PR in the browser (`gh pr view <N>
  --web`) and print its URL; error if it has none.
- `gb -o`: fzf picker of the rows that have a PR, the header row kept on top
  (same preview as `gco`);
  Enter opens the PR as above.

### `gpr [gh pr create flags]` — open or create the branch's PR

1. Refuse on a detached HEAD or the default branch.
2. If `gh pr view <branch>` finds a PR (open, merged or closed): print its URL,
   open it with `gh pr view --web`, and note on stderr if it isn't open or if
   flags were given (they're ignored).
3. Otherwise, unless the flags set the text (`--title`, `--body`,
   `--body-file`, `--fill*`, `--editor`, `--web`, `--template`), prefill it
   and open git's editor (`git var GIT_EDITOR`, on the terminal even when
   stdout is captured). Commits are `origin/<default>..HEAD`:
   - one commit → title = its subject, body = its body;
   - several → title = the oldest subject, body = `- <subject>` per commit;
   - a PR template (`.github/`, root or `docs/`, `pull_request_template.md`
     in either case) goes after the body.

   The first line is the title, the rest the body. An empty title or a failed
   editor cancels before anything is pushed.
4. Push first unless the upstream is already `origin/<branch>` and
   `HEAD` isn't ahead of it: `git push -u origin <branch>`. Pushing here means
   `gh` never asks where to push. A failed push (e.g. diverged) stops here.
5. `gh pr create --head <branch> --title … --body … [flags]` (or just
   `[flags]` when they set the text).

### `gss` — short status with line counts

Replaces the old `gss` alias (`git status -s`). Works from anywhere in a
worktree and always shows the whole worktree, with paths relative to its root.

```
Staged
  M  README.md            +2 -0

Unstaged
  M  zsh/.zshrc           +3 -0
  M  zsh/aliases.zsh      +1 -5

Untracked
  ?  zsh/git-helpers/  +1295
```

- Sections, in order: Staged (`git diff --cached -M`), Unstaged (`git diff`),
  Unmerged, Untracked. Empty sections are left out; a clean worktree prints
  nothing.
- Each row: one status letter (`M`, `A`, `D`, `R`, `C`, `T`; `U` for unmerged;
  `?` for untracked), the path, then `+added -removed` lines.
  - A file that is both staged and unstaged shows in both sections, each with
    its own counts.
  - Renames (staged only, as in git status) show as `old -> new`.
  - Binary files show `binary` instead of counts.
  - Conflicted files show only under Unmerged, with no counts. Instead the row
    names the conflict in git status's words, from the porcelain XY code:
    `both modified` (UU), `both added` (AA), `both deleted` (DD),
    `added by us` (AU), `added by them` (UA), `deleted by us` (DU),
    `deleted by them` (UD). Example: `U  g  both modified`.
  - Untracked rows show `+lines`. An untracked folder is one row (as in
    `git status`), with the lines of all files under it. Binary files count 0.
- Paths and counts are aligned in columns across all sections.
- Colors only when stdout is a terminal: bold section titles, green letters in
  Staged, red letters elsewhere, green `+`, red `-`, dim `binary`, red conflict
  kind.

### `gclone <url> [dir]` — bare clone in the flat layout

1. `git clone --bare <url> <dir>/.git` (`dir` defaults to the repo name from the
   URL, without `.git`). An existing `dir` is an error.
2. `git config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'`.
3. `git fetch origin`.
4. `git remote set-head origin -a`.
5. Delete the local branches the bare clone copied (all but the default branch;
   they have no upstream and would shadow `origin/*` in `gwa`'s rule 1), and set
   the default branch to track `origin/<default>`.
6. Create the default branch's worktree via `gwa` and print its path.

### `gfix` — fix an existing bare clone

Runs `gclone` steps 2–4 on the current repo. Fixes the missing `origin/*` refs
(the likely cause of pain 8). It does not delete existing local branches, since
some may hold work.

### Plain git commands

The user's other git shortcuts live here too, so all of them are in one
place. Once aliases; now functions so `-h` works, with git's completion
(`compdef _git gl=git-pull ...`). Extra arguments pass through to git:

- `gl [branch]`: `git pull origin [branch]`.
- `glc`: `git pull origin <current branch>`.
- `gpc`: `git push -u origin <current branch>` (sets the upstream).
- `glo [git log args]`: one-line log with hash, refs, subject, author and age.

## Completion

zsh `compdef`: branches for `gwa` and `gco`; local branches and `-o` for
`gb`; refs for `gwa`'s base, and
folders for its `-p`/`--path`; worktree
folders and the `-k`/`-f` flags for `gwr`. Data comes from
`git-helpers.sh _complete <branches|refs|worktrees>`.

## Hidden subcommands

Used by fzf previews, completion and tests; not for daily use:
`_preview-branch <ref> [name]`, `_preview-worktree <path>`, `_complete <kind>`,
`_is-pr <input>`.

## Tests

`tests/run.sh`: a plain bash script (no framework), passing on bash 3.2
and 5. Each test runs in its own folder with a throwaway local "origin". `fzf` and
`gh` are replaced with stub programs at the front of `PATH`. Covers:

- `gwa`: the three branch rules, the flat path, existing-path error, base
  override, bad base, running from inside a worktree, setup script (success and
  failure), stdout is only the path; `-p`: required in a normal clone, an
  existing folder gets `<path>/<flat name>`, an exact path, all three spellings,
  bad options.
- PR input: same-repo and fork naming; bare numbers treated as branches; URL
  forms.
- `gco`: argument, fork PR, picker rows and order.
- `gwr`: deletes the branch, `-k` keeps it, the dirty prompt text and yes / no,
  `-f`, default branch never deleted, removal by `.` from inside, picker rows.
- `gpr`: prefill for one commit and for several plus a template, edited
  title used, empty title cancels without pushing; pushes then creates with
  flags passed through, no push when up to
  date, opens an existing PR (state and ignored-flags notes), refuses the
  default branch.
- `gss`: sections and counts, a file both staged and unstaged, renames, binary
  files, deletions, untracked files and folders, clean worktree, running from a
  subfolder, a repo with no commits, conflicts and their kinds, no colors when
  piped.
- `gbd`: protected branches excluded, list built before any fetch, `[gone]`
  branches listed first and preselected, branches the fetch turns `[gone]`
  selected in place after it (the reload keeps the order), fetch failure
  shown in the header.
- `gb`: header, columns and alignment, open PR preferred over an older one, merged
  and `gone` rows, no colors when piped, no PR column without `gh`; `-o
  <branch>` opens and prints the URL, errors without a PR, a branch without
  `-o` is refused; `-o` picker lists only rows with PRs.
- `gclone` / `gfix`: layout, refspec, `origin/HEAD`, default directory name.
- Previews and completion data.
- Wrapper: zsh `gwr` moves out of a removed worktree; the short commands are
  functions.

## Out of scope

- Wrapping or changing plain `git` commands.
- A worktree switcher (the user has their own workflow).
- `cd`-ing into worktrees from `gwa`, `gco` or `gclone`.
- A bash wrapper file (for now).
