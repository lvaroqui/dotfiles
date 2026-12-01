#!/bin/sh
# Runs the vm script of the qemu-vm Claude skill with the given arguments.
# "shell <name>" opens an interactive shell in that VM in a new Ghostty window.
vm="$HOME/.claude/skills/qemu-vm/scripts/vm"

if [ "$1" = "shell" ]; then
    exec ghostty -e "$vm" -n "$2" exec
fi
exec "$vm" "$@"
