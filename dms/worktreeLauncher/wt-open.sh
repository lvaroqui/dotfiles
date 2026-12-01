#!/bin/sh
# Open a ~/codspeed worktree: focus (or start) its VS Code workspace, then put its herdr session
# in a terminal right next to it.
name="$1"
dir="$HOME/codspeed/$name"
workspace=$(ls "$dir"/*.code-workspace 2>/dev/null | head -n 1)
[ -n "$workspace" ] || exit 1

# The worktree name in the VS Code title is what lets us find its window again.
# Rewrite a wrong title too: a workspace file copied from another worktree keeps that worktree's name.
title='${dirty}${activeEditorShort}${separator}'"$name"'${separator}${profileName}${separator}${appName}'
if ! grep -qF "\"window.title\": \"$title\"" "$workspace"; then
    if grep -q '"window.title"' "$workspace"; then
        sed -i "s|\"window.title\": \"[^\"]*\"|\"window.title\": \"$title\"|" "$workspace"
    else
        sed -i "0,/\"settings\": {/s//\"settings\": {\n    \"window.title\": \"$title\",/" "$workspace"
    fi
fi

# With no editor open, VS Code drops the leading separator, so the title starts with the name
find_vscode_window() {
    niri msg -j windows | jq -r --arg title " - $name - " \
        'first(.[] | select(.app_id == "com.microsoft.VSCode" and ((" - " + .title) | contains($title))) | .id) // empty'
}

# Walk up from the herdr client to the terminal window hosting it
find_herdr_window() {
    windows=$(niri msg -j windows)
    for pid in $(pgrep -f "^herdr --session $name\$"); do
        while [ -n "$pid" ] && [ "$pid" -gt 1 ]; do
            window=$(printf '%s' "$windows" | jq -r --argjson pid "$pid" 'first(.[] | select(.pid == $pid) | .id) // empty')
            if [ -n "$window" ]; then
                echo "$window"
                return
            fi
            pid=$(ps -o ppid= -p "$pid" | tr -d ' ')
        done
    done
}

workspace_of() {
    niri msg -j windows | jq -r --argjson id "$1" '.[] | select(.id == $id) | .workspace_id'
}

vscode_window=$(find_vscode_window)
if [ -z "$vscode_window" ]; then
    code "$workspace"
    for _ in $(seq 150); do
        sleep 0.2
        vscode_window=$(find_vscode_window)
        [ -n "$vscode_window" ] && break
    done
fi
[ -n "$vscode_window" ] && niri msg action focus-window --id "$vscode_window"

herdr_window=$(find_herdr_window)
if [ -z "$herdr_window" ]; then
    # niri opens the new column right of the focused VS Code window
    setsid -f ghostty --working-directory="$dir" -e herdr --session "$name" >/dev/null 2>&1
    exit 0
fi

if [ -n "$vscode_window" ]; then
    vscode_workspace=$(workspace_of "$vscode_window")
    if [ "$(workspace_of "$herdr_window")" != "$vscode_workspace" ]; then
        index=$(niri msg -j workspaces | jq -r --argjson id "$vscode_workspace" '.[] | select(.id == $id) | .idx')
        niri msg action move-window-to-workspace --window-id "$herdr_window" --focus false "$index"
    fi
fi
niri msg action focus-window --id "$herdr_window"
