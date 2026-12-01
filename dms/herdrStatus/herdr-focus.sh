#!/bin/sh
# Focus a herdr agent, then focus the niri window whose terminal hosts that session's client.
session="$1"
pane="$2"

herdr --session "$session" agent focus "$pane" >/dev/null

if [ "$session" = "default" ]; then
    client_pattern='^herdr$'
else
    client_pattern="^herdr --session $session\$"
fi

windows=$(niri msg -j windows) || exit 0
for pid in $(pgrep -f "$client_pattern"); do
    while [ "$pid" -gt 1 ]; do
        window=$(printf '%s' "$windows" | jq -r --argjson pid "$pid" 'first(.[] | select(.pid == $pid) | .id) // empty')
        if [ -n "$window" ]; then
            exec niri msg action focus-window --id "$window"
        fi
        pid=$(ps -o ppid= -p "$pid" | tr -d ' ')
        [ -n "$pid" ] || break
    done
done
