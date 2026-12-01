#!/bin/sh
# Print every agent of every running herdr session as one JSON array.
herdr session list 2>/dev/null | awk 'NR>1 && $2=="running" {print $1}' | while read -r session; do
    herdr --session "$session" agent list 2>/dev/null | jq -c --arg session "$session" '
        .result.agents[]? | {
            session: $session,
            pane: .pane_id,
            agent: .agent,
            title: (.terminal_title_stripped // .agent),
            cwd: .cwd,
            status: .agent_status
        }'
done | jq -sc .
