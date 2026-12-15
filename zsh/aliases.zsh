alias v="nvim"
alias lg=lazygit

# Listing files
alias ls="eza -F --color=always --group-directories-first"
alias ll="eza -l -F --color=always --group-directories-first"
alias lt="eza --tree --level=2 --long --icons --git"

# Dirs
alias ..="cd .."
alias ...="cd ../.."
alias ....="cd ../../.."

function take {
	mkdir -p $1
	cd $1
}
