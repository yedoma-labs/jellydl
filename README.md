# jellydl

Downloads movies, series and music from a Jellyfin server. Downloads can be stopped and resumed later, and every file is downloaded only once.

![Demo of the browser: marking three movies and downloading them](docs/demo.gif)

## Download

Binaries for macOS (Apple Silicon and Intel), Linux (x86-64 and arm64) and Windows (x86-64) are on the [releases page](https://github.com/yedoma-labs/jellydl/releases). Each release has a `SHA256SUMS` file to check the downloads against.

This project uses the SignPath Foundation for code signing: the Windows program will be signed with a certificate from the SignPath Foundation, free code signing for open source projects, certificate by SignPath Foundation, as soon as the application is approved. Signing is provided through [SignPath.io](https://signpath.io).

Homebrew (macOS and Linux): `brew install yedoma-labs/tap/jellydl` (once the formula is published).

## Usage

```sh
jellydl login https://jellyfin.example.com user   # password from JELLYDL_PASSWORD or stdin
jellydl                                          # browser: mark items and download them
jellydl search nimbus                              # search on the command line
jellydl sync                                     # download new files of queued containers (e.g. from cron)
```

Run `jellydl` with an unknown command to see all commands.

## Daemons and interfaces

There is one daemon process, `jellydl daemon`, with two doors. It runs in the foreground; start it in a terminal you keep open, or in the background:

```sh
jellydl daemon                              # foreground
jellydl daemon &                            # background in the current shell
nohup jellydl daemon >/tmp/jellydl-daemon.log 2>&1 &   # background, surviving the terminal
```

The daemon is read-only over its network doors: downloads, `mark`/`unmark`, login and shutdown stay on the CLI and the Unix socket. The socket door also owns stopping it.

### Unix socket (owner only)

`$HOME/.config/jellydl/daemon.sock`, file mode `0600`, so only your user can open it. Talk to it with `jellydl ask <command>`:

```sh
jellydl ask ping       # pong
jellydl ask status     # running version=… pid=…
jellydl ask shutdown   # stops the daemon and removes the socket file
```

If a daemon is already running, starting a second one fails with "cannot open its socket"; check with `jellydl ask status` first.

### HTTP web interface and JSON API

The same daemon also listens on loopback only, `http://127.0.0.1:8765` (change with `JELLYDL_HTTP_PORT=9000 jellydl daemon`; an invalid value falls back to 8765). If the HTTP port is taken, the daemon keeps serving on the socket. Open the web interface in a browser, or use the read-only JSON API:

```sh
curl http://127.0.0.1:8765/api/ping
curl http://127.0.0.1:8765/api/status
curl http://127.0.0.1:8765/api/config        # server, root, signed in — never the token
curl http://127.0.0.1:8765/api/downloaded    # how many items are recorded as downloaded
curl http://127.0.0.1:8765/api/watched       # container ids queued for sync
curl http://127.0.0.1:8765/api/libraries
curl http://127.0.0.1:8765/api/playlists
curl 'http://127.0.0.1:8765/api/search?term=nimbus'
curl http://127.0.0.1:8765/api/item/<jellyfin-id>
curl http://127.0.0.1:8765/api/playlist/<jellyfin-id>
```

The web interface at `/` covers the same surface in a browser: browsing libraries and series, search, playlists, the watch queue, sorting and filtering, marking/unmarking, and starting downloads. Downloads run as daemon jobs and are listed (with progress) under `Downloads`; a file is marked in the ledger only once it is complete.

Writes go to `POST` endpoints (parameters in the query string, no body). `POST /api/download?id=…` enqueues a file, a container (series, album, library) or a whole playlist and answers `202` with the job id; `POST /api/sync` enqueues everything on the watch list; `POST /api/mark` and `POST /api/unmark` change the ledger; `POST /api/watch` and `POST /api/unwatch` change the watch list. `GET /api/jobs` lists queued, running and finished jobs, and `GET /api/children?parent=…` lists one level of a library or series. Reads other than `ping`/`status` answer `401` when no session is stored (run `jellydl login` first) and `502` when Jellyfin cannot be reached. There is no HTTP endpoint to shut the daemon down.

### MCP server

`jellydl mcp` is a separate process speaking the Model Context Protocol (protocol version `2025-06-18`) over stdin/stdout. Configure your MCP client to start it as a command:

```json
{ "mcpServers": { "jellydl": { "command": "jellydl", "args": ["mcp"] } } }
```

Its tools are read-only and delegate to the running daemon where they can (`jellydl_status`, `jellydl_ping`), reading local config, ledger and watch list otherwise (`jellydl_config`, `jellydl_downloaded`, `jellydl_watched`) and querying Jellyfin through the stored session (`jellydl_libraries`, `jellydl_playlists`, `jellydl_search`, `jellydl_item`, `jellydl_playlist`). Start `jellydl daemon` first if you want the status/ping tools to answer; without a daemon they report an error instead of failing the server.

## Layout

```
Movies/Title (Year)/Title (Year).mkv
Series/Show/Season 01/Show - S01E02 - Title.mkv
Music/Artist/Album/01 - Title.flac
```

The root folder is set by `root=` in `~/.config/jellydl/config`.

## Files

- `~/.config/jellydl/config`: server, user ID, token (mode 0600), root folder. The password is never stored.
- `~/.config/jellydl/ledger`: downloaded items, per server.
- Unfinished files are kept as `<file>.part` next to the target and are resumed on the next run.

## Demo

`docs/demo.gif` is recorded with [VHS](https://github.com/charmbracelet/vhs) from `demo/demo.tape`. It runs against a small mock server (`demo/mock_jellyfin.py`, standard library only). To regenerate it after a change:

```sh
brew install vhs   # or see the VHS README for other systems
demo/record.sh     # needs blood and python3 on PATH
```

## Development

Built with [Blood](https://github.com/anomalyco/blood). Dependencies are pinned to a fixed commit in `package.blood`.

```sh
blood check && blood test
blood build jellydl.main -o jellydl
blood build jellydl.daemon.main -o jellydl-daemon
```

### Hot-reload development

Blood has no `--watch`, so `scripts/dev-supervisor.sh` provides it: it watches the
workspace sources, rebuilds `jellydl-daemon` on change, asks the running daemon to
shut down and starts the new binary. Pending jobs are persisted and partial files
resume, so a reload mid-download loses nothing.

```sh
scripts/dev-supervisor.sh --port 8765
```

### Running the daemon as a service

`scripts/systemd/jellydl-daemon.service` (Linux) and
`scripts/launchd/com.yedoma-labs.jellydl-daemon.plist` (macOS) start `jellydl-daemon`
automatically and restart it on failure. Adjust the binary path and
`JELLYDL_HTTP_PORT` to your setup.

## License

MIT, see `LICENSE`.
