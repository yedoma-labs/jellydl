# Architecture plan: split the daemon out of `jellydl`

Status: implemented. Phases 0–5 landed in PRs #13 (API freeze + `jellydl-core`
extraction), #14 (separate `jellydl-daemon` binary + `ensure_daemon`), #15
(CLI/TUI as thin HTTP clients), #16 (MCP delegates to the daemon), #17
(hot-reload supervisor + service units), plus #18 (web UI polish, job cancel)
and #19 (architect review fixes). The root package is the "app" member of the
workspace (`members: [".", "core", "daemon"]`); namespaces stayed `jellydl.*`.
The plan below is kept as the record of the design decisions; corrections from
the review are marked **[review]**. Scope: daemon, CLI, TUI, MCP, web UI

## 1. Problem

Today everything lives in one Blood package (`package.blood`, entry
`jellydl.main`), with all namespaces under `jellydl.*`:

| Part | Role | Talks to Jellyfin directly? |
|---|---|---|
| `cli/commands.blood`, `cli/live.blood` | commands + live download loop | yes (`jellyfin/`, `download/`, `store/`) |
| `tui/` | terminal UI rendering | no network — only `jellydl.jellyfin.Item` types; data comes via `cli/live.blood` **[review]** |
| `mcp/` | MCP server (stdio) | yes: server tools read config/ledger/watch and call Jellyfin; only `jellydl_status`/`jellydl_ping` use the socket (`jellydl.daemon.ask`) |
| `daemon/` | background daemon: Unix socket + HTTP web UI + download jobs | yes (owns the only job queue) |

Consequences:

- Two writers: the CLI downloads while the daemon also downloads. The ledger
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
  caps: [.Clock, .Fs, .Net, .Env, .Stdio]  (verify in Phase 1 spike)

daemon/                    jellydl-daemon (binary, entry jellydl.daemon.main)
  socket + HTTP adapter + jobs + web UI (INDEX)
  <- the ONLY component that writes to Jellyfin / the ledger
  <- sole owner of session, config, watch list, pending jobs ($dir/jobs)

app/                       jellydl (binary, entry jellydl.main)
  cli/ tui/ mcp/ + daemon_client/ (new: HTTP client for the daemon API)
  <- thin clients; no Jellyfin/download network code of their own
  <- jellydl-core used only for data types (Item, JobRec) when rendering
```

### Principles

1. **Single writer.** Only `jellydl-daemon` calls Jellyfin write paths
   (`get`, `sync`, mark/unmark, watch/unwatch) and only it writes the ledger.
   Clients enqueue jobs and poll state.
2. **HTTP is the client API; the socket is a control door.** The socket keeps
   `ping` / `status` / `shutdown` plus the new `login` / `logout` lines
   (see §2.1). Everything else goes over loopback HTTP, which MCP, CLI, TUI
   and web all share. This removes the current `mcp` dependency on
   `jellydl.store` and `jellydl.jellyfin` directly.
3. **Daemon lifecycle is transparent.** `jellydl <cmd>` calls
   `ensure_daemon()`: probe `GET /api/ping`; if down, spawn `jellydl-daemon`
   detached (sibling of the CLI binary) and wait for `ping`.
   `jellydl daemon` becomes a thin launcher that starts the daemon binary.
   **[review]** No process-spawning code exists yet; `std.sys.command` +
   `SpawnOptions.detached` and `std.sys.Process.self_path()` (for locating
   the sibling binary) are available in the std — Phase 2 must spike this.
4. **Persistence stays file-based and shared.** Config, ledger, watch list and
   pending jobs remain under `$HOME/.config/jellydl` (0600 files). The daemon
   owns writes; clients never write these files. This keeps upgrades and
   hot-reloads of the daemon safe: state survives, the queue resumes
   (`$dir/jobs`), partial files resume via HTTP `Range`.
5. **MCP stays read-only.** After the split, MCP tools only issue `GET`
   requests to the daemon. No download, mark, watch or shutdown tools — the
   daemon simply has no MCP-visible write API, enforced by construction.
   `jellydl_config` must still never expose the token; the daemon's
   `/api/config` already returns only `signed_in`, `server`, `root`.

### 2.1 Login/logout over the socket, not HTTP **[review]**

`cli/commands.blood` `login`/`logout` currently call `jellyfin.login` and
write the config file directly. The HTTP adapter has **no request-body
parsing** (params travel in the query string), so a password must never go
over HTTP. Decision: extend the socket line protocol with `login` and
`logout` (socket is 0600, local only), handled by the daemon which performs
the Jellyfin call and persists the config. `JELLYDL_PASSWORD`/stdin stays
client-side. This also deletes `load_ctx`'s direct config writes from `app/`.

### Daemon API (contract, frozen before Phase 3)

All endpoints below exist today (verified in `daemon/http.blood`); Phase 0
locks their behavior with tests, Phase 3 must not change them.

Reads:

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

- `jellyfin/`, `store/`, `download/`, `core/` -> `core/` (unchanged code).
  **[review]** Namespaces stay `jellydl.*` in Phase 1 — renaming them is a
  separate, mechanical change with no architectural benefit. Whether a
  workspace member named `jellydl-core` may host `jellydl.*` namespaces must
  be proven in the Phase 1 spike (see §3).
- `daemon/` -> `daemon/` (binary). `serve_http`/`jobs`/`http` unchanged in
  behavior; `main` is a new tiny entry calling `jellydl.daemon.serve`.
- `cli/`, `tui/`, `mcp/` -> `app/`. `cli/live.blood`'s local `queue` file
  logic is deleted: pending work is the daemon's `$dir/jobs`, and
  `store.load_queue`/`save_queue` become dead code (remove in Phase 3).
  **[review]** The TUI itself needs only a data-source swap in
  `cli/live.blood`; its rendering (`tui/app.blood`, `tui/screen.blood`)
  already works on plain `Item` values.
- `main.blood` dispatch stays, but `daemon` delegates to spawning the daemon
  binary; `ask` stays socket-based.

## 3. Migration phases (one PR each, green `blood check/test/lint` per phase)

### Phase 0 — Freeze the API (no code)
- This document. Add contract tests for the endpoints above. **[review]**
  Only `route_reply` is pure and unit-testable today; `api_reply` needs
  `std.sys.Fs` + `http.Client` services, so contract tests cover the pure
  layer plus `serve_http_one`-level behavior with a `TempDir` and a stubbed
  client where feasible — network-backed cases stay manual/smoke tests.

### Phase 1 — `core` library, spike first
- **Gate (spike PR or commit):** create `workspace.blood` + an empty
  `core/package.blood`, move exactly one file (e.g. `core/paths.blood`),
  prove: `jellydl.*` namespaces under a `jellydl-core` member, `caps` for
  the `http` git dep, and `grants` (root package currently declares none;
  workspace-level grants may be needed for `tls` via `http`). If namespaces
  must match the member name, stop and re-plan the namespace scheme before
  moving anything else.
- Then move `jellyfin/`, `store/`, `download/`, `core/`; fix imports.
  `app` and `daemon` depend on the core member via
  `Dep { name: "jellydl-core", path: "../core" }` (name lookup per
  `blood guide packages`).
- No behavior change. Acceptance: all tests pass, single `jellydl` binary
  still builds and behaves identically.

### Phase 2 — `jellydl-daemon` binary
- New `daemon/package.blood`, entry `jellydl.daemon.main`.
- `ensure_daemon()` in `app`: ping probe; detached spawn via
  `std.sys.command` + `SpawnOptions.detached`; sibling lookup via
  `std.sys.Process.self_path()`; bounded wait for `ping`.
  Add `.Process` to `app`'s caps (no package currently declares it).
- `jellydl daemon` becomes a launcher (spawn + follow output), not the server.
- **[review] Version handshake:** `daemon.VERSION` exists and
  `daemon.blood` comments that "a client with another version restarts it",
  but no such code exists. `ensure_daemon` must compare `/api/status`
  version against the expected one and restart a stale daemon
  (socket `shutdown`, then respawn) instead of talking to it.
- **CI/release:** `.github/workflows/ci.yml` and `release.yml` build only
  `jellydl.main` as a single asset. Both must build two binaries
  (`jellydl.main`, `jellydl.daemon.main`) and ship both side by side;
  there is no jellydl installer script to update (only
  `scripts/install-blood.sh`, the compiler).
- Acceptance: `jellydl status` works with no daemon running (spawns one);
  `jellydl ask shutdown` stops it; web UI identical.

### Phase 3 — CLI becomes a client
- `cli/commands.blood`: `get`/`sync` -> `POST /api/download` / `POST /api/sync`
  + poll `GET /api/jobs` with progress rendering; `mark`/`unmark`/`watch`/
  `unwatch` -> POSTs; reads -> GETs. Delete `load_ctx` and direct
  `jellyfin`/`download` imports from `app/`.
- `login`/`logout` -> socket lines (see §2.1); daemon handles Jellyfin call
  and config write.
- `cli/live.blood` rewritten to fetch via `daemon_client` and poll jobs;
  `tui/` untouched except its data source.
- Acceptance: no `jellyfin.*` or `download.*` network import in `app/`;
  two CLIs running concurrently share one job queue; `store/queue` gone.

### Phase 4 — MCP delegates
- `mcp/mcp.blood` issues HTTP GETs to `127.0.0.1:$JELLYDL_HTTP_PORT` only
  (via the shared `daemon_client` in `app/`). Drop the `dir`/socket
  parameters from `handle`/`serve`/`run_tool`; `jellydl_status`/`jellydl_ping`
  become `GET /api/status` / `GET /api/ping` instead of socket `ask`.
  Failures (daemon down, not signed in) stay `isError: true` responses.
- Acceptance: MCP tools work only when the daemon is up (auto-started by
  `ensure_daemon`); still exactly the read-only tool set.

### Phase 5 — Hardening (optional, after the split)
- launchd/systemd service units (`scripts/`) for the daemon.
- Daemon hot-reload: supervisor script that rebuilds and restarts
  `jellydl-daemon` on `*.blood` changes; queue + ledger survive by design.
- SSE/WebSocket for job progress instead of 2s polling (only if needed).

## 4. Risks and open questions

- **Blood workspace mechanics** (Phase 1 gate): member `caps`/`grants` for
  the `http` git dep must be re-declared per member; expect a
  `blood pkg lock` round-trip. The namespace-vs-member-name question is the
  single biggest unknown — resolved by the spike, not by assumption.
- **Two binaries to install**: release artifacts must ship both side by side
  (Phase 2 CI change). Mitigation: `jellydl daemon` launcher + single
  tarball.
- **Latency**: every CLI command becomes an HTTP round-trip to loopback —
  negligible locally, but `ensure_daemon` spawn on first use adds ~hundreds
  of ms once per session. Acceptable; cache "daemon up" in-process.
- **Daemon down / port conflict**: `ensure_daemon` must fail with a clear
  message (not a stack trace) when the port is taken by a stale daemon;
  the version handshake (Phase 2) plus `jellydl ask status` /
  `jellydl daemon` cover recovery.
- **Session handling**: resolved in §2.1 (socket `login`/`logout`, daemon
  writes config). No HTTP password handling, ever.
- **Open**: should `jellydl mcp` auto-start the daemon, or fail fast? Plan
  says auto-start via `ensure_daemon` (consistent with CLI), revisit if MCP
  hosts dislike side effects.
- **Open**: should `/api/config` ever expose `device_id`? Not needed by any
  current client; keep it out.

## 5. Non-goals

- No remote daemon (no auth/TLS beyond loopback). A network-exposed daemon
  needs authentication first — separate project.
- No API versioning, no GraphQL, no separate web process.
- No change to on-disk formats (`config`, `ledger`, `watch`, `jobs`).
- No namespace renaming (Phase 1 keeps `jellydl.*` unless the spike forces it).
