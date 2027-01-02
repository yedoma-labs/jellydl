# Architecture plan: split the daemon out of `jellydl`

Status: proposal (planning only, no code changes yet)
Scope: daemon, CLI, TUI, MCP, web UI

## 1. Problem

Today everything lives in one Blood package (`package.blood`, entry `jellydl.main`):

| Part | Role | Talks to Jellyfin directly? |
|---|---|---|
| `cli/`, `tui/` | user interface | yes (`jellyfin/`, `download/`) |
| `mcp/` | MCP server (stdio) | yes (server tools read config/ledger, call Jellyfin) |
| `daemon/` | background daemon: Unix socket + HTTP web UI + download jobs | yes (owns the only job queue) |

Consequences:

- Two writers: the CLI can download while the daemon also downloads. The ledger
  is the only coordination point, and it is file-based.
- MCP and the web UI duplicate server access instead of delegating to one owner.
- The daemon cannot be restarted/reloaded independently of the CLI; the web UI
  and the job queue die with the process that started them.
- `jellydl daemon` is a subcommand of the CLI binary, not a service.

## 2. Target architecture

One repository, one Blood workspace, **three members**, one shared library:

```
workspace.blood            Workspace { members: ["core", "daemon", "app"] }

core/                      jellydl-core (library, no entry)
  jellyfin/ store/ download/ core/   <- pure domain logic, no UI, no daemon
  caps: [.Clock, .Fs, .Net, .Env, .Stdio]   (tightest set that still builds)

daemon/                    jellydl-daemon (binary, entry jellydl.daemon.main)
  socket + HTTP adapter + jobs + web UI (INDEX)
  <- the ONLY component that writes to Jellyfin / the ledger
  <- sole owner of session, config, watch list, pending jobs ($dir/jobs)

app/                       jellydl (binary, entry jellydl.main)
  cli/ tui/ mcp/
  <- thin clients: talk to the daemon over HTTP (default) or the Unix socket
  <- no jellyfin/ or download/ code of its own; only jellydl-core types for
     rendering (Item, JobRec) — read-only use
```

### Principles

1. **Single writer.** Only `jellydl-daemon` calls Jellyfin write paths
   (`get`, `sync`, mark/unmark, watch/unwatch) and only it writes the ledger.
   Clients enqueue jobs and poll state.
2. **HTTP is the client API; the socket is a control door.** The socket keeps
   `ping` / `status` / `shutdown` (process control, not application data).
   Everything else goes over loopback HTTP, which MCP, CLI, TUI and web all
   share. This removes the current `mcp` dependency on `jellydl.store` and
   `jellydl.jellyfin` directly.
3. **Daemon lifecycle is transparent.** `jellydl <cmd>` calls
   `ensure_daemon()`: probe `GET /api/ping`; if down, spawn `jellydl-daemon`
   detached (next to the CLI binary, same install dir) and wait for `ping`.
   `jellydl daemon` becomes a thin alias that starts the daemon binary.
4. **Persistence stays file-based and shared.** Config, ledger, watch list and
   pending jobs remain under `$HOME/.config/jellydl` (0600 files). The daemon
   owns writes; clients never write these files. This keeps upgrades and
   hot-reloads of the daemon safe: state survives, the queue resumes
   (`$dir/jobs`), partial files resume via HTTP `Range`.
5. **MCP stays read-only.** After the split, MCP tools only issue `GET`
   requests to the daemon (`/api/status`, `/api/libraries`, `/api/search`,
   `/api/item/{id}`, ...). No download, mark, watch or shutdown tools — the
   daemon simply has no MCP-visible write API, enforced by construction.
   `jellydl_config` must still never expose the token; the daemon's
   `/api/config` already returns only `signed_in`, `server`, `root`.

### Daemon API (contract, frozen before Phase 3)

Reads (existing, keep):

```
GET  /api/ping            GET  /api/status
GET  /api/config          GET  /api/downloaded  GET  /api/watched
GET  /api/libraries       GET  /api/playlists   GET  /api/search?term=
GET  /api/item/{id}       GET  /api/playlist/{id}
GET  /api/children?parent=…   GET  /api/jobs
```

Writes (existing, keep; daemon-only):

```
POST /api/download?id=…   POST /api/sync
POST /api/mark?id=…       POST /api/unmark?id=…
POST /api/watch?id=…      POST /api/unwatch?id=…
```

Rules: loopback only (`127.0.0.1`); `JELLYDL_HTTP_PORT` (default 8765);
401 when no session, 502 when Jellyfin fails, 405 on wrong method.
`POST /api/download` returns `202` with a job id; progress via `GET /api/jobs`.
No new endpoints without a client in `app/` that uses them. Version the API
only when breaking: add `/api/v2/` then, not before.

### What moves where

- `jellyfin/`, `store/`, `download/`, `core/` -> `core/` (unchanged code,
  namespaces become `jellydl.core.*` / `jellydl.jellyfin.*` etc. — check what
  the workspace member naming implies before renaming).
- `daemon/` -> `daemon/` (binary). `serve_http`/`jobs`/`http` unchanged in
  behavior; `main` is a new tiny entry.
- `cli/`, `tui/`, `mcp/` -> `app/`. `cli/live.blood`'s local `queue` file
  logic is deleted: pending work is the daemon's `$dir/jobs`.
- `main.blood` dispatch stays, but `daemon` delegates to spawning the daemon
  binary; `ask` stays socket-based.

## 3. Migration phases (one PR each, green `blood check/test/lint` per phase)

### Phase 0 — Freeze the API (no code)
- This document. Add API contract tests to `daemon/http_tests.blood` for the
  endpoints listed above (status codes, 401/502/405 behavior) so later
  refactors are safe.

### Phase 1 — `core` library
- Create `workspace.blood` + `core/package.blood` (library, deps = current
  external deps used by `jellyfin/store/download/core`).
- Move the four directories; fix namespaces/imports. `app` and `daemon`
  depend on `jellydl-core` via `Dep { name: "jellydl-core", path: "../core" }`
  (or name lookup, per `blood guide packages`).
- No behavior change. Acceptance: all 46+ tests pass, single `jellydl`
  binary still builds and behaves identically.

### Phase 2 — `jellydl-daemon` binary
- New `daemon/package.blood`, entry `jellydl.daemon.main` (spawns `serve`).
- `jellydl daemon` becomes a launcher (spawn + follow), not the server.
- `ensure_daemon()` in `app`: ping probe, detached spawn, bounded wait.
- Acceptance: `jellydl status` works with no daemon running (spawns one);
  `jellydl ask shutdown` stops it; web UI identical.

### Phase 3 — CLI/TUI become clients
- `cli/commands.blood`: `get`/`sync` -> `POST /api/download` / `POST /api/sync`
  + poll `GET /api/jobs` with progress rendering; `mark`/`unmark`/`watch`/
  `unwatch` -> POSTs; reads -> GETs. Delete `load_ctx` and direct
  `jellyfin`/`download` imports from `app/`.
- TUI same treatment (it already has a live view; it polls `/api/jobs`).
- Acceptance: no `jellyfin.*` or `download.*` import in `app/`; two CLIs
  running concurrently share one job queue.

### Phase 4 — MCP delegates
- `mcp/mcp.blood` issues HTTP GETs to `127.0.0.1:$JELLYDL_HTTP_PORT` only
  (via a small `daemon_client` in `app/`). Drop the `dir`/socket parameters;
  failures (daemon down, not signed in) stay `isError: true` responses.
- Acceptance: MCP tools work only when the daemon is up (auto-started by
  `ensure_daemon`); still exactly the read-only tool set.

### Phase 5 — Hardening (optional, after the split)
- launchd/systemd service units (`scripts/`) for the daemon.
- Daemon hot-reload: supervisor script that rebuilds and restarts
  `jellydl-daemon` on `*.blood` changes; queue + ledger survive by design.
- SSE/WebSocket for job progress instead of 2s polling (only if needed).

## 4. Risks and open questions

- **Blood workspace mechanics**: member `caps`/`grants` for the `http` git
  dep need to be re-declared per member; expect a `blood pkg lock` round-trip.
  Verify with a spike in Phase 1 before moving everything.
- **Two binaries to install**: `scripts/install-blood.sh` pattern exists;
  packaging must ship both binaries side by side. Mitigation: single
  tarball, `jellydl daemon` launcher.
- **Latency**: every CLI command becomes an HTTP round-trip to loopback —
  negligible locally, but `ensure_daemon` spawn on first use adds ~hundreds
  of ms once per session. Acceptable; cache "daemon up" in-process.
- **Daemon down / port conflict**: `ensure_daemon` must fail with a clear
  message (not a stack trace) when the port is taken by a stale daemon;
  `jellydl ask status` / `jellydl daemon --restart` covers recovery.
- **Session handling**: login/logout move to the daemon (`POST /api/login`,
  `POST /api/logout` — new endpoints, decided in Phase 3, not in this plan).
  Until then, login stays a CLI-side config write; document the transition.
- **Open**: should `jellydl mcp` auto-start the daemon, or fail fast? Plan
  says auto-start via `ensure_daemon` (consistent with CLI), revisit if MCP
  hosts dislike side effects.

## 5. Non-goals

- No remote daemon (no auth/TLS beyond loopback). A network-exposed daemon
  needs authentication first — separate project.
- No API versioning, no GraphQL, no separate web process.
- No change to on-disk formats (`config`, `ledger`, `watch`, `jobs`).
