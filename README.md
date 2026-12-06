# Lazync

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/logo/lazync-logo-dark.svg">
    <img src="assets/logo/lazync-logo.svg" alt="Lazync" width="420">
  </picture>
</p>

<p align="center">
  <a href="https://github.com/shenmin/lazync/actions/workflows/build.yml"><img alt="Build" src="https://github.com/shenmin/lazync/actions/workflows/build.yml/badge.svg"></a>
  <a href="LICENSE"><img alt="License: GPL-3.0-only" src="https://img.shields.io/badge/license-GPL--3.0--only-blue.svg"></a>
  <img alt="Free Pascal" src="https://img.shields.io/badge/Free%20Pascal-3.2.2%2B-2c5aa0.svg">
  <img alt="Linux server" src="https://img.shields.io/badge/server-Linux-555.svg">
  <img alt="Windows client" src="https://img.shields.io/badge/client-Windows-0078d4.svg">
  <img alt="Status: alpha" src="https://img.shields.io/badge/status-alpha-orange.svg">
</p>

<p align="center">
  <a href="README.CN.md">简体中文</a> ·
  <a href="https://www.lazync.org">Website</a> ·
  <a href="DEPLOYMENT.md">Deployment</a> ·
  <a href="docs/API.md">API</a>
</p>

Lazync is a self-hosted file library and directory synchronization system for
personal NAS devices and Linux file servers. The server is written in Free
Pascal, and the Windows desktop client uses Lazarus LCL.

The project keeps current server files as ordinary files in a Lazync-owned
library, preserves version history, and synchronizes a bound Windows folder in
the background. It is intended for operators who want to control both their
storage and synchronization service.

> **Project status: alpha.** The current release provides multi-device
> bidirectional file and folder synchronization (including identity-preserving
> moves, sibling conflict copies, tombstone-backed offline reconciliation, and
> Web Trash recovery). Review the [known limitations](#known-limitations) before
> using Lazync as the only copy of important data.

## Highlights

### Self-Hosted Server

- Ordinary-file storage with immutable file identities, historical versions,
  two-level hex-sharded metadata (Storage Schema v2 with automatic v1-to-v2
  startup migration), and a persistent sharded SHA-256 hash cache.
- Resumable 8 MiB chunk uploads, conditional byte-range downloads, HTTP/1.1
  Keep-Alive connection reuse, and configurable idle upload-session cleanup
  (`upload_session_retention_days`, `/api/v1/uploads/maintenance`; Web Trash is
  never auto-purged).
- Indexed incremental change journal with persistent cursors and
  full-reconciliation fallback when a cursor expires.
- Atomic replacement, recovery records for interrupted operations, and a
  single-writer library lock.
- User accounts, revocable device credentials, expiring sessions, login rate
  limiting, and per-directory read-only or read/write grants.
- Bilingual Web file manager with upload, download, folder creation, conditional
  file and opt-in recursive folder deletion to Web Trash, sharded deletion
  tombstones (`tombstone_retention_days`, `/api/v1/tombstones`),
  identity-preserving trash restore, version history, version restore,
  authorized-device inventory and remote revocation (`/web/devices`), and
  administrator-managed users.
- Built-in HTTPS or deployment behind a TLS reverse proxy.

### Windows Client

- English and Simplified Chinese desktop UI with a persistent system tray mode.
- One account and one managed-folder binding in the current UI, backed by a
  forward-compatible bindings model.
- Recursive `ReadDirectoryChangesW` monitoring plus periodic reconciliation for
  missed events, offline changes, and watcher overflow.
- Separate FIFO upload and download workers: one transfer in each direction may
  run concurrently.
- Persistent binary sync baseline and explicit work queue, pooled HTTP/1.1
  Keep-Alive TLS connections, SHA-256 verification, ETag concurrency protection,
  and atomic installation of downloaded files.
- Split **Activity** view pairing a live **Work Queue** (byte/percent progress
  plus a per-item **Details...** diagnostic inspector and **Retry now**,
  **Cancel**, and **Ignore** controls that persist across restarts until a file
  version changes) with an event log.
- Guarded local and remote deletion propagation: local deletions wait ~3 seconds
  for safe-save replacements, verify the managed-root binding marker, pause for
  confirmation on large batches (> 1,000 files or > 20% of baseline), move
  unchanged server files to Web Trash via conditional `If-Match` `DELETE`, and
  re-download newer server revisions on `412`.
- Identity-preserving file and directory rename/move pairing by `(size, sha256)`
  via conditional `/api/v1/files/move` (with local staging on peer clients so
  remote moves avoid re-downloading bytes), plus non-destructive sibling
  conflict copies (`<stem> (conflict ...)<ext>`) on simultaneous edits.
- Empty-directory synchronization and file, directory, glob, and extension
  filters.
- Optional Explorer status overlays (bounded to 131,072 entries, prioritizing
  errors and active transfers) and a Lazync icon on the managed root.
- Device tokens stored in Windows Credential Manager with customizable device
  naming and a native **Manage devices...** dialog for remote per-device
  revocation; passwords and tokens are not written to the client INI file.
- Automatic use of Windows trusted roots. Untrusted private certificates require
  explicit SHA-256 fingerprint review and are pinned to the account binding.

## Architecture

```text
Windows managed folder
        |
        | filesystem notifications + reconciliation
        v
Lazync Windows client  <==== HTTPS ====>  Lazync server
        |                                      |
        | Credential Manager                   | user grants / version history
        v                                      v
local binding state                    Lazync-owned file library
```

The server is the authority for account permissions, file identities, version
history, and the remote change journal. The client owns only its configured
managed directory and the hidden `.lazync-client` metadata directory inside it.

## Quick Start

### Build The Linux Server

Requirements: Free Pascal 3.2.2 or newer. OpenSSL 3 development/runtime
libraries are required when using the built-in HTTPS listener.

```bash
git clone https://github.com/shenmin/lazync.git
cd lazync
bash ./scripts/build_linux.sh
```

The server binary is written to `build/linux/server/lazync_server`.

Generate a private configuration, review its storage and TLS paths, and validate
it before starting:

```bash
./build/linux/server/lazync_server \
  --write-example-config ./lazync-server.ini
./build/linux/server/lazync_server \
  --config ./lazync-server.ini --check-config
./build/linux/server/lazync_server \
  --config ./lazync-server.ini
```

Do not expose a plain HTTP listener through router port forwarding. See the
[Linux/NAS deployment guide](DEPLOYMENT.md) for systemd, directory-confined
NAS deployment, reverse proxies, private CAs, and certificate renewal.

### Build The Windows Client

Requirements:

- Lazarus with a Win64 Free Pascal compiler;
- a trusted Win64 OpenSSL 3 runtime containing `libssl-3-x64.dll` and
  `libcrypto-3-x64.dll`.

Set `LAZARUS_DIR` and optionally `OPENSSL_BIN_DIR`, or pass them explicitly:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\build_windows.ps1 `
  -LazarusDir D:\lazarus `
  -OpenSslBinDir "C:\Program Files\Git\mingw64\bin"
```

To build the installer and portable package as well, install Inno Setup 6
and run `scripts/package_windows.ps1`; see
[`packaging/windows/README.md`](packaging/windows/README.md).

The portable client is written to `build/windows/client`. Run
`lazync_client.exe`, enter the HTTPS server URL, account credentials, and an
empty or reusable Lazync-managed folder. Explorer overlays are optional; their
registration instructions are in
[`packaging/windows/README.md`](packaging/windows/README.md).

## Security Model

- Use HTTPS for every connection outside the local process boundary.
- Server files and historical versions are plaintext. Use NAS volume encryption
  if encryption at rest is required.
- Keep the server INI private: it contains the root-managed administrator
  password by design.
- Do not let other applications write directly into the server library.
- Back up both live files and the `.lazync` metadata tree in one consistent
  snapshot.
- Compare a manually accepted certificate fingerprint through an independent
  channel before trusting it.

Read [SECURITY.md](SECURITY.md) before an Internet-facing deployment.

## Known Limitations

The following are not implemented yet:

- multiple active accounts or managed folders in the desktop UI;
- binary delta transfer and automatic updates.

Deletion, rename, and conflict behavior:

- Against a protocol-v2 server (`conditional_file_delete` and `trash_restore`),
  local file and folder deletions propagate to the server after safety
  guardrails pass; deleted server files move to Web Trash (`/web/trash`) where
  they can be restored with their historical versions intact. Against an older
  protocol-v1 server without those capabilities, local deletions are not sent
  and missing items are re-downloaded instead.
- Against a server advertising `conditional_file_move`, local file and folder
  renames/moves pair by `(size, sha256)` via conditional `/api/v1/files/move`,
  retaining immutable file identities and historical versions without passing
  through Web Trash.
- Simultaneous file edits or add/add collisions keep both versions by saving the
  local file as `<stem> (conflict ...)<ext>` alongside the downloaded server
  revision and uploading the conflict copy when writable.
- Case-only local renames keep synchronizing to the existing server path
  spelling without propagating a rename or deletion.

Changed files are transferred in full, although interrupted uploads and
downloads resume. The desktop protocol allows a single file up to 2 TB and a
binding up to 500,000 files, but practical limits depend on the NAS, filesystem,
network, version retention, and path structure. See [capacity and transfer
limits](docs/LIMITS.md).

## Repository Layout

```text
assets/       Logo and application artwork
client/       Lazarus LCL client and Explorer extension source
server/       Free Pascal server and managed file-library source
shared/       Units shared by client and server
docs/         API, storage, and limits documentation
packaging/    systemd, standalone NAS, and Windows packaging resources
scripts/      Public build and artwork-generation entry points
third_party/  Vendored dependencies and their license information
```

Generated output is written below `build/` and is not versioned.

## Documentation

- [Linux/NAS deployment](DEPLOYMENT.md)
- [HTTP API reference](docs/API.md)
- [Storage model](docs/STORAGE.md)
- [Capacity and transfer limits](docs/LIMITS.md)
- [Windows packaging](packaging/windows/README.md)
- [Security policy](SECURITY.md)

## License

Lazync is licensed under the
[GNU General Public License version 3](LICENSE) (`GPL-3.0-only`). Vendored
dependencies retain their own compatible licenses; see
[`third_party/synapse/README.md`](third_party/synapse/README.md) and source-file
headers in that directory.

Lazync combines “Lazarus” and “sync”. It is not affiliated with Dropbox,
Synology, Microsoft, or any other storage vendor.
