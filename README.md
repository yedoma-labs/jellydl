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

The daemon is a separate `jellydl-daemon` binary, the only process that talks to
Jellyfin and writes the stored files (`config`, `ledger`, `watch`, pending
`jobs`). The CLI, the TUI and the MCP server are thin clients: every command
except the explicit probes auto-starts a daemon of the current version when none
answers, so most of the time you never start it by hand. You can also run it
yourself — in the foreground, in the background, or as a service (see
`scripts/systemd` and `scripts/launchd`):

```sh
jellydl daemon                              # start a daemon (or restart a stale one)
nohup jellydl-daemon >/tmp/jellydl-daemon.log 2>&1 &   # background, surviving the terminal
```

On startup the daemon prints the socket path and the web-interface URL.

### Unix socket (owner only)

`$HOME/.config/jellydl/daemon.sock`, file mode `0600`, so only your user can open it. Talk to it with `jellydl ask <command>`:

```sh
jellydl ask ping       # pong
jellydl ask status     # running version=… pid=…
jellydl ask shutdown   # stops the daemon and removes the socket file
```

Starting a second daemon fails with "cannot open its socket"; check with
`jellydl ask status` first. Login and logout travel over this door, never over
HTTP: the CLI signs in, hands the session to the daemon, and the daemon writes
the config itself.

### HTTP web interface and JSON API

The daemon also listens on loopback only, `http://127.0.0.1:8765` (change with
`JELLYDL_HTTP_PORT=9000 jellydl daemon`; an invalid value falls back to 8765).
If the HTTP port is taken, the daemon keeps serving on the socket. Open the web
interface in a browser, or use the JSON API:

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

The web interface at `/` covers the same surface in a browser: browsing libraries and series, search, playlists, the watch queue, sorting and filtering, marking/unmarking, and starting downloads. Downloads run as daemon jobs and are listed (with progress) under `Downloads`; a file is marked in the ledger only once it is complete, and a job can be cancelled between files. The interface is available in German, English, Russian, Spanish, Chinese and Sakha; pick a language and a light/dark theme in Settings, or leave the language on "Automatic" to follow the browser/system language.

Writes go to `POST` endpoints (parameters in the query string, no body). `POST /api/download?id=…` enqueues a file, a container (series, album, library) or a whole playlist and answers `202` with the job id; add `&force=1` to re-download files that are already recorded. `POST /api/sync` enqueues everything on the watch list; `POST /api/mark` and `POST /api/unmark` change the ledger; `POST /api/watch` and `POST /api/unwatch` change the watch list; `POST /api/cancel?id=…` cancels a queued or running job. `GET /api/jobs` lists queued, running and finished jobs, and `GET /api/children?parent=…` lists one level of a library or series. Reads other than `ping`/`status` answer `401` when no session is stored (run `jellydl login` first) and `502` when Jellyfin cannot be reached. There is no HTTP endpoint to shut the daemon down.

### MCP server

`jellydl mcp` is a separate process speaking the Model Context Protocol (protocol version `2025-06-18`) over stdin/stdout. Configure your MCP client to start it as a command:

```json
{ "mcpServers": { "jellydl": { "command": "jellydl", "args": ["mcp"] } } }
```

Its tools are read-only and delegate to the daemon: `jellydl_status` and `jellydl_ping` go over the Unix socket, everything else (`jellydl_config`, `jellydl_downloaded`, `jellydl_watched`, `jellydl_libraries`, `jellydl_playlists`, `jellydl_search`, `jellydl_item`, `jellydl_playlist`) over the HTTP API. There is no download, mark/unmark or shutdown tool by design. Without a daemon the tools report an error instead of failing the server.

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
- `~/.config/jellydl/watch`: container ids queued for `jellydl sync`.
- `~/.config/jellydl/jobs`: pending daemon download jobs, restored after a restart.
- `~/.config/jellydl/queue`: pending downloads saved by versions before the daemon split. The daemon expands them into a job on first start (already-downloaded files are skipped via the ledger) and removes the file; ids that cannot be expanded stay until the next start.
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
