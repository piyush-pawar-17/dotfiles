# git-helpers

Git helpers for a bare repo at `<repo>/.git` with flat worktrees at
`<repo>/<branch>`, with each `/` in the branch name replaced by `-`
(`feat/login` → `feat-login`).

- `git-helpers.sh`: bash executable with all the logic (bash 3.2+, so stock macOS works).
- `git-helpers.zsh`: short commands and completion for zsh.

Needs `git`, `fzf`, and `gh` (for PR input).

## Install

Already wired up: `zsh/.zshrc` sources it after `compinit`:

```zsh
source ${ZDOTDIR}/git-helpers/git-helpers.zsh
```

## Commands

| Command | What it does |
| --- | --- |
| `gclone <url> [dir]` | Bare clone into `<dir>/.git`, add the default branch's worktree |
| `gfix` | Make an existing bare clone fetch `origin/*` and set `origin/HEAD` |
| `gwa [-p path] <branch \| #PR \| PR-URL> [base]` | Add a worktree; prints its path |
| `gwr [-k] [-f] [worktree...]` | Remove worktrees (picker if none given) and their branches |
| `gco [branch \| #PR \| PR-URL]` | Checkout, or pick a branch |
| `gbd` | Pick branches to delete; `[gone]` ones preselected |
| `gb [-o [branch]]` | Local branches with lines vs the default branch, uncommitted lines, ahead/behind and PR, under titled columns; `-o` opens a PR |
| `gpr [gh pr create flags]` | Open the branch's PR, or create one from a prefilled title and body |
| `gss` | Short status split into staged / unstaged / untracked, with `+added -removed` lines |
| `gl`, `glc`, `gpc` | Pull / pull current / push current (`-u`) |
| `glo` | One-line log with refs, author and age |
| `ghelp` | List these commands; `<cmd> -h` / `--help` shows one command's flags and examples |

`gwa` uses a local branch if one exists, else tracks `origin/<branch>`, else
branches from `[base]` (default `origin/HEAD`). `cd "$(gwa feat/x)"` to jump in.

`-p`/`--path` picks where the worktree goes: an existing folder gets it inside
(`gwa -p ../ '#12'` → `../<flat-name>`); any other path is used as is. In a
normal (non-bare) clone `-p` is required, since the clone's own folder is a
checkout.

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
