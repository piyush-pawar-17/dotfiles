# gwt

Git helpers for a bare repo at `<repo>/.git` with flat worktrees at
`<repo>/<branch with / replaced by ->`.

- `gwt.sh`: bash executable with all the logic (bash 3.2+, so stock macOS works).
- `gwt.zsh`: short commands and completion for zsh.

Needs `git`, `fzf`, and `gh` (for PR input).

## Install

Already wired up: `zsh/.zshrc` sources it after `compinit`:

```zsh
source ${ZDOTDIR}/git-helpers/gwt.zsh
```

## Commands

| Short | Full | What it does |
| --- | --- | --- |
| `gclone <url> [dir]` | `gwt clone` | Bare clone into `<dir>/.git`, add the default branch's worktree |
| `gfix` | `gwt fix` | Make an existing bare clone fetch `origin/*` and set `origin/HEAD` |
| `gwa <branch \| #PR \| PR-URL> [base]` | `gwt add` | Add a worktree; prints its path |
| `gwr [-k] [-f] [worktree...]` | `gwt rm` | Remove worktrees (picker if none given) and their branches |
| `gco [branch \| #PR \| PR-URL]` | `gwt co` | Checkout, or pick a branch |
| `gbd` | `gwt bd` | Pick branches to delete; `[gone]` ones preselected |
| `gss` | `gwt st` | Short status split into staged / unstaged / untracked, with `+added -removed` lines |
| `gl`, `glc`, `gpc` | | Pull / pull current / push current (`-u`) |

`gwa` uses a local branch if one exists, else tracks `origin/<branch>`, else
branches from `[base]` (default `origin/HEAD`). `cd "$(gwa feat/x)"` to jump in.

If `<repo>/.worktree-setup` is executable, `gwa` runs it in the new worktree
with arguments `<branch> <main-worktree-path>`.

A bare number (`123`) is a branch name; use `#123` for a PR. If zsh has
`interactive_comments` set, quote it: `gco '#123'`.

See `SPEC.md` for the full behavior.

## Tests

```sh
bash tests/run.sh             # all
bash tests/run.sh test_bd     # one
```
