# linear-deps

A local web app that shows the issues of a Linear project as a graph of "blocks" dependencies, and lets you edit them.

- Pick a project from the list, or paste its Linear URL.
- Cards are colored by milestone and show their open pull requests.
- Drag a card's ● onto another card to add a dependency. Click a link to remove it. Then click **Save to Linear** (or **Discard**).
- The app flags redundant dependencies: links that another chain of dependencies already implies.
- Press `/` to filter issues and `F` to fit the graph to the screen. Double-click a card to open it in Linear.

## Files

- `server.py`: serves `index.html` and calls the Linear GraphQL API. It uses only the Python standard library.
- `index.html`: the whole UI, in one file.
- `run.sh`: starts `server.py` with the API key from the dotfiles' `.env`.
- `linear-deps.service`: a systemd user service that runs the app in the background.

## API key

The server needs a Linear personal API key (create one at <https://linear.app/settings/account/security>). It looks for it in this order:

1. the `LINEAR_API_KEY` environment variable
2. `LINEAR_TOKEN=...` in `~/.dotfiles/.env` (only when started with `run.sh`)
3. the file `~/.config/linear-deps/api-key`

## Run it

```sh
./run.sh                 # serves http://127.0.0.1:7878/ and opens a browser
./run.sh --port 8000 --no-browser
```

`--allow-host HOST` makes the server also answer requests for `HOST`, for example behind a reverse proxy.

## Run it as a service

The service runs the app on port 7878, and Caddy (see `../caddy/Caddyfile`) serves it on <http://localhost/linear-deps/>.

```sh
systemctl --user link ~/.dotfiles/linear-deps/linear-deps.service
systemctl --user enable --now linear-deps.service
```

## Security

The server holds your API key, so it listens only on `127.0.0.1`. It answers only requests whose `Host` header it knows, which blocks DNS rebinding. It accepts writes only as JSON requests from its own origin.
