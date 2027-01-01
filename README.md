# jellydl

Downloads movies, series and music from a Jellyfin server. Downloads can be stopped and resumed later, and every file is downloaded only once.

![Demo of the browser: marking three movies and downloading them](docs/demo.gif)

## Usage

```sh
jellydl login https://jellyfin.example.com user   # password from JELLYDL_PASSWORD or stdin
jellydl                                          # browser: mark items and download them
jellydl search nimbus                              # search on the command line
jellydl sync                                     # download new files of queued containers (e.g. from cron)
```

Run `jellydl` with an unknown command to see all commands.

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
```

## License

MIT, see `LICENSE`.
