# Lazync Storage Model

## Ownership Boundary

`library_path` is one directory owned and managed exclusively by Lazync. Do
not point it at an existing shared tree and do not edit files below it while
the server is running. External NAS snapshots and backups are supported;
external writers are not.

Lazync does not scan or manage arbitrary directories elsewhere on the server.

## Layout

```text
library_path/
  files/
    ... current user-visible files ...
  .lazync/
    storage.json
    instance.meta
    users.json
    hashes/
      <2-hex-shard>.idx
    index/
      <h1>/
        <h2>/
          <canonical-path-hash>.meta
    versions/
      <id1>/
        <id2>/
          <immutable-file-id>/
            <version-id>
    trash/
      <s1>/
        <s2>/
          <trash-id>.data
          <trash-id>.meta
    tombstones/
      state.json
      <2-hex-shard>.tmb
    changes/
      epoch
      journal.bin
    uploads/
      <upload-id>.json
      <upload-id>.part
    tmp/
      <unique-id>.tmp
    locks/
      library.lock
      <unique-id>.txn
```

All directories must reside on one filesystem so rename-based commits remain
atomic.

`storage.json` records the explicit storage schema (`storage_schema: 2`) and
the version/commit that created or migrated it. In Schema `2`, `index/`,
`versions/`, and `trash/` are sharded across two lowercase hexadecimal levels
(`aa/bb/...`, 65,536 leaf buckets; for `trash/`, `<s1>/<s2>` are derived from
the random suffix of `<timestamp>-<32-hex>` so deletions in the same second
still fan out evenly), `.lazync/hashes/<2-hex-shard>.idx` stores 256
persistent SHA-256 cache shards, and `.lazync/tombstones/<2-hex-shard>.tmb`
stores 256 persistent path-deletion tombstone shards alongside `state.json`. When opening a Schema `1` library, the server
acquires `library.lock`, recovers any pending `.txn` move/delete journals
against the flat layout, idempotently relocates flat `index/`, `versions/`, and
`trash/` entries into their two-level shards, and atomically stamps
`storage_schema: 2` (recording `migrated_from_schema: 1`) only after every
entry has been migrated. A server refuses to open a library with a newer schema
(`> 2`) or an unrecognized schema. Back up this file with all other `.lazync`
metadata; never edit or remove it to bypass compatibility checks.

`instance.meta` contains the stable 32-hex `instance_id` used to recognize this
library through different certificate-valid LAN and WAN URLs. It is part of
the server identity and must be restored with the rest of `.lazync`.

`users.json` contains stable account IDs, usernames, salted password hashes,
account flags, directory grants, and device records. Device records contain a
device ID, display name, timestamps, and a SHA-256 token hash; they never
contain the plaintext device token. Cleartext passwords, device tokens, and
active session tokens are not stored there. Sessions are process-memory state
and are intentionally lost on server restart. Treat `users.json` as private
server metadata and do not edit it while the service is running.

The server INI is a separate administrative trust boundary. It contains the
root-managed administrator password in cleartext so an operator can recover or
change that account without editing `users.json`. Keep the INI root-managed and
readable only by root and the service. On startup its credential is hashed into
`users.json`; changing the INI password and restarting replaces that hash.

## Current Files

A logical path such as:

```text
Documents/readme.txt
```

is stored directly as:

```text
library_path/files/Documents/readme.txt
```

This ordinary-file layout is intentional: NAS tools can inspect and snapshot
current data without understanding an object store. The `.lazync` directory is
not user content and must never be synchronized as part of `files/`.

Empty user-visible directories also exist directly below `files/`. They have no
sidecar identity or server metadata in protocol version 1. The authenticated
directory-list API recursively enumerates these physical directories so a
client can reproduce an empty branch without waiting for a file to appear.
Directory creation is idempotent and requires an existing parent. File and
directory mutations append path-level events to the persistent change journal.
A remotely deleted empty directory can therefore be removed safely by a client
without inferring deletion from an incomplete listing, and a client connected to
a protocol-v2 server can delete synchronized files into `trash/` (preserving
immutable identity for `/web/trash` restore), remove emptied directories
bottom-up, pair local file and folder renames/moves through conditional
`/api/v1/files/move` without passing through `trash/`, and preserve simultaneous
edits as sibling conflict copies.

## File Identity Index

The index filename is the SHA-256 of a lowercase canonical relative path. Its
sidecar stores:

```ini
id=<32-hex immutable file id>
path=<normalized display path>
```

The path hash is an index key, not the permanent identity. Moving a file writes
the same immutable ID at the destination, moves the current content, and then
removes the old mapping. Therefore historical versions follow the file across
renames.

A path recreated after deletion receives a new identity. A mapping whose
stored path differs after case normalization is treated as a collision and is
rejected rather than silently merged.

Older path-hash version directories are recognized when encountered so an
existing early-development library can acquire a sidecar identity without
losing its versions.

## Historical Versions

Versions are stored under the immutable file ID. Version IDs contain a UTC
timestamp and a random 32-hex suffix:

```text
20260718153045123-0123456789abcdef0123456789abcdef
```

A version is created before:

- overwriting a current file;
- deleting a current file;
- restoring a historical version over a current file.

The default retention is 8 versions per identity. `default_version_count` may
be configured from 1 to 1000. Purging removes the oldest sorted version IDs.

## Upload And Restore Commit

Resumable uploads have an atomic JSON manifest and an adjacent `.part` file
under `.lazync/uploads`. Each sequential chunk is SHA-256 checked and flushed;
only then is `received_bytes` advanced and the manifest atomically replaced.
The session survives process restart. Sessions idle for more than configured
`upload_session_retention_days` (`7` days by default, `1..365`), invalid
manifests, and orphan part files are swept by the upload manager at startup,
hourly during operation, and on administrator `POST /api/v1/uploads/maintenance`
requests. Deleted files in `.lazync/trash` are never automatically purged.

At commit, the complete part is streamed through a unique file under
`.lazync/tmp`, flushed, and checked against the declared SHA-256. The existing
current file is versioned, then the temporary file atomically replaces the
current path. The upload manifest and part are removed only after success.
Compatibility whole-file uploads and version restores enter the same temporary
commit path.

If validation or a concurrency precondition fails, current content remains
unchanged and the temporary file is removed. A failed create does not reserve
a file identity. Repeating an upload after a lost commit response recognizes a
live file with the declared size and SHA-256 and completes without sending its
content again.

## Incremental Change Journal

`.lazync/changes/epoch` identifies one cursor namespace. `journal.bin` is a
flushed append-only binary sequence of file and directory upsert/delete events.
Startup builds an in-memory sequence-to-offset index (and compaction rebuilds
it atomically) so `GET /api/v1/changes` seeks directly to the requested cursor
instead of scanning from the start of the file. An interrupted final record is
truncated to its last complete boundary during startup. Invalid interior records
fail startup rather than being skipped.

After 1,000,000 events, an atomic compaction retains the newest 500,000 while
preserving their sequence numbers and epoch. A client cursor older than the
retained tail requires a complete permission-filtered reconciliation. The
journal is metadata, not a backup of file content, and must be snapshotted with
the rest of the library.

## Move And Delete Recovery

Move and delete span current content and metadata sidecars. Before either
operation, Lazync writes and flushes a `.txn` recovery journal under
`.lazync/locks`.

On server startup, journals are validated and recovered before requests are
accepted:

- A completed content move is finalized by repairing the destination mapping.
- A move that did not move content is rolled back to the source mapping.
- A completed delete receives/repairs trash metadata and loses its live path
  mapping.
- A delete that did not move content restores the live mapping and removes
  incomplete trash metadata.
- A completed trash restore repairs the live path mapping and removes residual
  trash metadata.
- A trash restore that did not move content restores the trash metadata and
  removes any provisional live path mapping.

After journal recovery, orphan regular files under `.lazync/tmp` are removed.
Unexpected links or directories in temporary storage fail startup instead of
being traversed or deleted recursively.

Ambiguous states, malformed IDs, invalid paths, or unknown operations fail
startup. The server does not guess when both source and destination exist or
when both are missing.

## Trash

Delete-to-trash creates a final historical version, then moves the current
content to an opaque `.data` object. The adjacent `.meta` file records the
former logical path, immutable file ID, size, and deletion timestamp.

The Web UI exposes permission-filtered trash listing and CSRF-protected restore
(`/web/trash` and `/web/trash/restore`), advertised by the `trash_restore`
server capability. Restoring a trashed item moves the `.data` file back to its
original relative path and restores the saved immutable file ID mapping so all
historical versions remain attached. Backups must include trash if deleted-file
recovery is required.

## Tombstones

File moves, file deletions to trash, empty-directory deletions, and explicit
recursive directory deletions record path-level tombstones across 256 shards in
`.lazync/tombstones/<2-hex>.tmb` (`LAZYNC-TOMBSTONE-1`). Creating, restoring,
or moving a live item clears any tombstone at that path as well as any ancestor
directory tombstones.

Tombstones are retained for configured `tombstone_retention_days` (`30` days by
default, `1..3650`) and swept at startup and hourly while updating
`purged_before_unix` in `.lazync/tombstones/state.json`. Sweeping expired
tombstones never removes items from `.lazync/trash`. Offline clients use
`/api/v1/tombstones` (falling back to per-path `404` checks if offline longer
than the tombstone retention window) to reconcile deleted directory trees
without deleting unsynced local drafts.

## Locking And Concurrency

- An OS-backed exclusive lock on `library.lock` prevents two server processes
  from opening the same library.
- Process-wide critical sections serialize file-library commits, change-journal
  appends, and upload-session mutation inside one server.
- HTTP conditional writes prevent stale clients from silently overwriting a
  newer current file.
- Full synchronization listings share one sorted in-memory file/directory path
  cache. Writes, moves, restores, and deletes invalidate it while holding the
  file-library lock; the next listing rebuilds both views in one tree walk.

The coarse locks favor correctness for the current NAS workload. Upload chunks
are bounded, but concurrent multi-client throughput will eventually require
finer per-identity locking and measured scheduling changes.

## Path And Link Rules

Logical paths are preserved rather than encoded into shorter server-only
names. To keep a deterministic cross-platform namespace, every path must meet
all limits:

| Rule | Limit |
| --- | ---: |
| Relative UTF-8 path | 2048 bytes |
| Directory depth | 64 segments |
| One UTF-8 segment | 240 bytes |
| Resolved physical path | 3800 bytes |

Absolute paths, parent references, control characters, Windows-incompatible
characters/endings, Windows device names, symbolic links, reparse points, and
case collisions are rejected.

If a client has a deeper or longer local path, it must report that item as
unsyncable. Lazync does not truncate or hash visible names because doing so
would create different client/server trees.

## Backup And Restore

A complete backup contains:

```text
library_path/files/
library_path/.lazync/
server configuration and TLS material
```

For a portable consistent backup, stop the service or take one filesystem/NAS
snapshot of the entire library. Copying `files/` and `.lazync/` at different
times can split a content commit from its identity/version metadata.

Restore the entire library to one filesystem, preserve ownership, and start a
single server. Startup transaction recovery will process valid journals left
by an interrupted snapshot; resumable upload manifests and the incremental
change journal remain part of that same consistency boundary.

## Windows Client Binding State

The client INI format 2 separates one account from a `bindings[]` collection.
The current V1 UI activates one binding, while the persisted shape leaves room
for multiple sync tasks later. Each binding contains a stable binding ID,
account ID, local root, remote root, and filters. The account contains the
stable server/account IDs, username, current endpoint, proxy settings, an
optional non-secret SHA-256 leaf-certificate pin, device ID, and a random local
credential ID. A legacy imported CA path may remain on upgraded bindings but
is not part of the new-binding UI.

Passwords, device tokens, and session tokens are not written to the INI. The
long-lived device token is a Windows Credential Manager generic credential
keyed by the random credential ID; short-lived sessions remain in process
memory. Device revocation, password changes, account disable/delete, and
least-recently-used device eviction also invalidate affected in-memory
sessions.

The managed folder contains `.lazync-client/root.meta` with its server
`instance_id`, `account_id`, `binding_id`, and active flag. Explicit sign-out
sets the marker inactive and clears Explorer status, but keeps this marker,
sync state, and all user files. The same server account may reactivate it. A
different server or account is rejected so a nonempty tree cannot be uploaded
to the wrong identity by mistake.

On Windows, an active binding also stores a content-versioned
`.lazync-client/lazync-folder-<hash>.ico` and an owned, hidden/system
`desktop.ini` in the root. The content-derived name prevents Explorer from
reusing stale artwork after a client upgrade. Explorer shows the normal folder
artwork with a Lazync L while leaving the lower-left corner available for status
overlays. Both files are internal sync exclusions. Unlink removes only
Lazync-owned folder artwork and restores the ordinary folder appearance; it
does not remove user content or the inactive `root.meta`.
The Windows client registers the icon through
`SHGetSetFolderCustomSettings` and synchronously notifies Explorer, so a cached
ordinary-folder icon is repaired without restarting Explorer.

The active binding stores `state-<binding-id>.state`, a streaming binary
`LZCST003` snapshot keyed by `instance_id`, `account_id`, and `binding_id`, not
the current server URL. It contains synchronized file size/timestamp/SHA-256
records, synchronized directories, and the remote change cursor. Writes are
flushed and atomically replaced, are debounced during activity, and are forced
at clean shutdown.

On first upgraded startup, either legacy binding-keyed JSON state or older
URL-keyed JSON state is validated, rewritten atomically in the binary format,
and removed only after success. Changing between LAN and WAN endpoints
therefore keeps the same sync baseline. The binary store supports at most
500,000 files and 500,000 directories; 300,000 files is the recommended
operating range documented in [LIMITS.md](LIMITS.md).

Alongside `state-<binding-id>.state`, the client persists
`queue-<binding-id>.state` (`LAZYNC-QUEUE-1`), an atomically replaced binary
snapshot of explicit work-queue items keyed by a deterministic 16-hex item ID
(`kind` plus canonical relative path). It preserves `queued`, `backoff`,
`conflict`, `cancelled`, and `ignored` items and their diagnostic messages
across client restarts until the underlying local or remote file version
changes. Any item interrupted in `transferring` returns to `queued` on startup,
while resume byte offsets still come exclusively from server `received_bytes`
(for uploads) and validated local ETag-bound `.part` files (for downloads).
