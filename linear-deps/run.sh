#!/usr/bin/env sh
# Start linear-deps with the Linear API key from the repo's .env (LINEAR_TOKEN=...).
# Extra arguments go to server.py, e.g. ./run.sh --port 8000 --no-browser
set -eu
here=$(cd "$(dirname "$0")" && pwd)
env_file="$here/../.env"
if [ -z "${LINEAR_API_KEY:-}" ] && [ -f "$env_file" ]; then
  LINEAR_API_KEY=$(sed -nE 's/^[[:space:]]*(export[[:space:]]+)?LINEAR_TOKEN[[:space:]]*=[[:space:]]*//p' "$env_file" | tr -d "\"' \t\r\n")
  export LINEAR_API_KEY
fi
exec python3 "$here/server.py" "$@"
