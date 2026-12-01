# Oh My Zsh
export ZSH="$HOME/.oh-my-zsh"
plugins=(git)
source $ZSH/oh-my-zsh.sh

[[ -f /usr/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ]] &&
  source /usr/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh

# PATH
export PATH="$HOME/.cargo/bin:$PATH"
[[ -d $HOME/.local/opt/zig-linux-x86_64-0.14.0 ]] && export PATH="$HOME/.local/opt/zig-linux-x86_64-0.14.0:$PATH"
[[ -d /opt/resolve/bin ]] && export PATH="$PATH:/opt/resolve/bin"
[[ -d $HOME/.lmstudio/bin ]] && export PATH="$PATH:$HOME/.lmstudio/bin"

# Rust: caches builds with sccache when it is installed
[[ -x $HOME/.cargo/bin/sccache ]] && export RUSTC_WRAPPER="$HOME/.cargo/bin/sccache"

# pnpm
export PNPM_HOME="$HOME/.local/share/pnpm"
case ":$PATH:" in
  *":$PNPM_HOME/bin:"*) ;;
  *) export PATH="$PNPM_HOME/bin:$PATH" ;;
esac

# Tools that are not installed on every machine
command -v fnm >/dev/null && eval "$(fnm env --use-on-cd --shell zsh)"
command -v atuin >/dev/null && eval "$(atuin init --disable-up-arrow zsh)"
command -v kache >/dev/null && kache init --shims && export PATH="$HOME/.local/lib/kache/shims:$PATH"

# omp turns images off inside herdr, but herdr forwards Kitty graphics to Ghostty.
# This forces omp to use the Kitty image protocol in herdr panes.
[[ -n $HERDR_PANE_ID ]] && export PI_FORCE_IMAGE_PROTOCOL=kitty

# Claude Code: loads the auto mode config kept outside this public repo
[[ -f ~/.config/claude/auto-mode.json ]] && alias claude='claude --settings ~/.config/claude/auto-mode.json'

# Git
alias glg='git log --oneline --graph --all --decorate'

# Rewrites every commit of the current PR so its subject ends with "(#<PR number>)".
add-pr-suffix() {
  local pr base
  pr=$(gh pr view --json number -q .number) || return
  base=$(gh pr view --json baseRefName -q .baseRefName) || return
  git fetch -q origin "$base" || return
  git rebase "$(git merge-base HEAD "origin/$base")" --exec \
    "git log -1 --format=%s | grep -qF '(#$pr)' || git log -1 --format=%B | sed '1s/\$/ (#$pr)/' | git commit -q --amend --allow-empty --no-verify -F -"
}

git-reset-to-origin() {
  local branch
  branch=$(git symbolic-ref --short HEAD) || return
  git fetch -q origin "$branch" || return
  git reset --hard "origin/$branch"
}
{{#if dotter.packages.codspeed}}

# CodSpeed
export CODSPEED_PROFILE="dev"

latest_run () {
  ls -td /tmp/profile.*.out | head -n 1
}

local_run_helper () {
  archive_name="${1:-sample.tar.gz}"
  runner_profile_dir=$(ls -td /tmp/profile.*.out | head -n 1)
  tar -czf "$archive_name" -C "$runner_profile_dir" .
}
{{/if}}

# Prompt: starship
eval "$(starship init zsh)"
