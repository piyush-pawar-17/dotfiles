# Dotfiles

Personal configuration for Linux, WSL, Windows, and macOS. On Linux and WSL,
configuration is linked into `~/.config`.

## Setup Guides

- [Arch Linux (Omarchy)](docs/arch.md): Terminal tools, shell, editor, and
  monitor settings on top of Omarchy
- [Ubuntu WSL](docs/ubuntu-wsl.md): Terminal, editor, shell, and tmux setup
- [Windows](docs/windows.md): GlazeWM tiling and Zebar status bar setup

## Repository Layout

- `zsh/`, `tmux/`, `nvim/`: Shell, terminal multiplexer, and Neovim configuration
- `zsh/git-helpers/`: Git worktree, branch and status helpers (`gwa`, `gwr`, `gco`, `gbd`, `gb`, `gss`) for
  a bare repo with flat worktrees
- `starship.toml`, `tmux-sessionizer`, `.gitconfig`: Prompt, tmux project
  switcher, and Git configuration with delta
- `ghostty/`, `alacritty/`: Terminal configuration
- `bat/`, `fastfetch/`, `hunk/`: CLI tool settings
- `hypr/`: Omarchy Hyprland overrides (monitors, input, bindings, look and feel)
- `omarchy/plugins/`: Omarchy shell plugins, such as the bar workspace widget
  that highlights the focused monitor
- `windows/`: GlazeWM and Zebar configuration
- `mac/`: AeroSpace configuration
- `fonts/`: Helix Mono patched with ligatures and Nerd Font icons

Each guide explains which files need machine-specific changes before use.
