#!/bin/sh
# Print the name of every ~/codspeed worktree, i.e. every folder holding a VS Code workspace.
for workspace in "$HOME"/codspeed/*/*.code-workspace; do
    [ -e "$workspace" ] && basename "$(dirname "$workspace")"
done | sort -u
