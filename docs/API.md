# Lazync HTTP API

This document describes protocol version `2` as implemented by the current
server. All endpoints remain under `/api/v1/*` and preserve backward
compatibility with protocol version `1` clients; new features are advertised
explicitly through `capabilities`.

## Transport And Authentication

`GET /api/v1/health`, `POST /api/v1/auth/login`, and the device refresh/revoke
routes do not require a session Bearer header. Login accepts a Lazync account
username and password and returns an opaque session token. Device refresh and
revoke authenticate with their opaque device secret in the JSON body. Every
other `/api/v1/*` endpoint requires a session token:

```http
Authorization: Bearer SESSION_TOKEN
```

Session tokens are random, expire after the configured idle lifetime, and are
not persisted across a server restart. Device tokens are long-lived and
revocable; only their SHA-256 hashes are persisted by the server. Do not place
a password, device token, or session token in a URL, log, or configuration
file.

Use HTTPS for every non-loopback connection. A reverse proxy may terminate TLS
only when the backend server listens on loopback. API responses include
`X-Request-ID`; include this value when reporting a server error.

The server supports HTTP/1.1 persistent connections (`Keep-Alive`, up to 1,000
requests per connection with a 15-second idle timeout) across API and Web
routes unless the client sends `Connection: close` or a request framing/body
error requires closing the socket. Sync clients reuse pooled TCP/TLS
connections per worker thread to avoid repeated handshakes during multi-page
listings and chunked transfers.

The Web UI uses the same accounts through a form login and an `HttpOnly`,
`SameSite=Strict` session cookie. Set `web_secure_cookie=1` when HTTPS is
terminated by a reverse proxy, because the backend listener cannot otherwise
detect the external scheme.

## Error Format

API errors use JSON:

```json
{
  "ok": false,
  "code": "not_found",
  "message": "File not found.",
  "request_id": "a1b2c3..."
}
```

Internal errors return a generic message. Details and the same request ID are
written to the server log.

Common status codes are `400`, `401`, `403`, `404`, `405`, `409`, `412`, `413`,
`422`, `429`, and `500`.

## Health

```http
GET /api/v1/health
```

No authentication is required. Example response:

```json
{
  "status": "ok",
  "app": "Lazync",
  "version": "0.1.0-dev.20261205",
  "build_commit": "0123456789abcdef0123456789abcdef01234567",
  "build_dirty": false,
  "protocol_version": 2,
  "storage_schema_version": 2,
  "instance_id": "0123456789abcdef0123456789abcdef",
  "capabilities": [
    "conditional_file_delete",
    "conditional_file_move",
    "empty_directory_delete",
    "recursive_directory_delete",
    "change_file_metadata",
    "file_list_write_roots",
    "trash_restore",
    "tombstones",
    "upload_maintenance",
    "device_management"
  ]
}
```

`instance_id` is a stable, non-secret identity stored in the managed library.
Clients use it to recognize one server behind different LAN and WAN URLs. The
response intentionally does not expose storage paths or configuration.

`version` is the semantic product version. `build_commit` and `build_dirty`
identify the exact build; official packages must have a known commit and
`build_dirty: false`. `protocol_version` describes HTTP compatibility, while
`storage_schema_version` describes the on-disk library format. They advance
independently. `capabilities` lists server protocol features so clients can
verify support before enabling operations such as conditional file deletion
(protocol version `1` servers ignore `If-Match` on `DELETE`).

## Login

```http
POST /api/v1/auth/login
Content-Type: application/json

{"username":"alice","password":"correct horse battery staple"}
```

Successful response:

```json
{
  "ok": true,
  "session_token": "OPAQUE_RANDOM_VALUE",
  "expires_unix": 1785600000,
  "instance_id": "0123456789abcdef0123456789abcdef",
  "account_id": "fedcba9876543210fedcba9876543210",
  "username": "alice",
  "administrator": false,
  "device_id": "",
  "server_version": "0.1.0-dev.20261205",
  "protocol_version": 2,
  "capabilities": [
    "conditional_file_delete",
    "conditional_file_move",
    "empty_directory_delete",
    "recursive_directory_delete",
    "change_file_metadata",
    "file_list_write_roots",
    "trash_restore",
    "tombstones",
    "upload_maintenance",
    "device_management"
  ]
}
```

Invalid credentials return `401` with the same message for unknown users and
wrong passwords. Five failures for one normalized username and source address,
or 30 failures from one source address across all usernames, within five
minutes return `429 rate_limited` and `Retry-After: 300`. The server also
answers `429` while four password checks are already running, so password
hashing cannot be used to exhaust the CPU. Device refresh and revocation return
`429` after 30 failed attempts from one source address within five minutes;
clients keep their device credential and retry later.

Behind a reverse proxy, the source address is the proxy unless the proxy is
listed in `trusted_proxies`. For a listed proxy, Lazync reads
`X-Forwarded-For` from the right and uses the first address that is not itself
a trusted proxy; entries further left are client supplied and ignored.

Passwords created or changed in the Web UI must contain at least 8 valid UTF-8
characters and no more than 512 UTF-8 bytes. An 8-character ASCII password
meets the minimum.

## Session

```http
GET /api/v1/session
Authorization: Bearer SESSION_TOKEN
```

Validates and refreshes the idle session and returns its account context:

```json
{
  "ok": true,
  "server_version": "0.1.0-dev.20261205",
  "protocol_version": 2,
  "https": true,
  "instance_id": "0123456789abcdef0123456789abcdef",
  "account_id": "fedcba9876543210fedcba9876543210",
  "username": "alice",
  "administrator": false,
  "device_id": "11111111111111111111111111111111",
  "expires_unix": 1785600000,
  "capabilities": [
    "conditional_file_delete",
    "conditional_file_move",
    "empty_directory_delete",
    "recursive_directory_delete",
    "change_file_metadata",
    "file_list_write_roots",
    "trash_restore",
    "tombstones",
    "upload_maintenance",
    "device_management"
  ]
}
```

`https` describes the server's own listener. It is `false` when TLS terminates
at a reverse proxy.

End a session explicitly with:

```http
POST /api/v1/auth/logout
Authorization: Bearer SESSION_TOKEN
```

Sessions and device credentials are invalidated when an administrator changes
the account password, disables the account, or deletes it. Permission changes
apply to existing sessions on their next request.

## Device Credentials

Create a persistent device credential after password login:

```http
POST /api/v1/auth/device
Authorization: Bearer SESSION_TOKEN
Content-Type: application/json

{"device_name":"WORKSTATION-01"}
```

The optional UTF-8 device name is limited to 128 bytes. A user may have up to
32 devices; issuing another removes the least recently used device and any
short-lived sessions issued from it. Successful
creation returns HTTP `201`:

```json
{
  "ok": true,
  "instance_id": "0123456789abcdef0123456789abcdef",
  "account_id": "fedcba9876543210fedcba9876543210",
  "device_id": "11111111111111111111111111111111",
  "device_token": "OPAQUE_LONG_LIVED_SECRET"
}
```

The token is returned only once. A client stores it in the operating system's
credential store, never in its INI file.

Obtain a new memory-only session after a client or server restart:

```http
POST /api/v1/auth/device/refresh
Content-Type: application/json

{"device_id":"11111111111111111111111111111111","device_token":"OPAQUE_LONG_LIVED_SECRET"}
```

The response contains the same session and identity fields as password login,
with `device_id` populated with the refreshed device's identifier (`""` for a
password-created session).
An unknown, invalid, disabled, or revoked device returns `401`.

Explicit sign-out revokes the device credential:

```http
POST /api/v1/auth/device/revoke
Authorization: Bearer SESSION_TOKEN
Content-Type: application/json

{"device_id":"11111111111111111111111111111111","device_token":"OPAQUE_LONG_LIVED_SECRET"}
```

The Bearer header is optional; when present, that session is also removed.
A matching device ID with the wrong token returns `401`; an already absent
device is treated as successfully revoked. Successful revocation also removes
short-lived sessions previously issued from that device credential. Clients
must delete their local credential only after the server responds, then retain
local files while marking the folder unbound.

### Authenticated Device Inventory, Rename, And Remote Revocation

Servers advertising `device_management` allow an authenticated user to inspect,
rename, and remotely revoke any device credential belonging to their account
without possessing the target device's secret token (for example, when a laptop
is lost or retired).

List authorized devices for the current account:

```http
GET /api/v1/auth/devices
Authorization: Bearer SESSION_TOKEN
```

Response:

```json
{
  "ok": true,
  "account_id": "fedcba9876543210fedcba9876543210",
  "username": "alice",
  "session_device_id": "11111111111111111111111111111111",
  "devices": [
    {
      "device_id": "11111111111111111111111111111111",
      "device_name": "WORKSTATION-01",
      "created_unix": 1785500000,
      "last_used_unix": 1785599000,
      "current_session": true
    }
  ]
}
```

Neither `device_token` nor `token_hash` is ever returned. Devices are ordered
with `current_session: true` first, followed by most recent `last_used_unix`.

Rename an authorized device owned by the current account (1..128 UTF-8 bytes, no
control characters):

```http
POST /api/v1/auth/devices/rename
Authorization: Bearer SESSION_TOKEN
Content-Type: application/json

{"device_id":"11111111111111111111111111111111","device_name":"Office Desktop"}
```

Remotely revoke an authorized device owned by the current account (administrators
may optionally include `"username":"bob"` to revoke a device belonging to
another non-server-config user):

```http
POST /api/v1/auth/devices/revoke
Authorization: Bearer SESSION_TOKEN
Content-Type: application/json

{"device_id":"22222222222222222222222222222222"}
```

Revocation atomically removes the credential from `.lazync/users.json` and
immediately invalidates all active in-memory sessions that were refreshed by
that `device_id`. When the revoked client next contacts the server, it receives
`401`, clears only its stored device token, preserves all local files and its
folder binding, and prompts the user to sign in again if needed. Unknown
`device_id` values return `404`.

## Directory Permissions

Administrators have read/write access to the whole library. A regular account
has zero or more directory grants. A grant applies to the named relative
directory and all descendants; `*` denotes the whole library. Read-only grants
allow listing, download, path validation, and version history. Read/write
grants additionally allow upload, move, delete, and version restore.

File and directory lists are filtered before pagination, so they contain only
accessible paths and report an accessible `total`. Directory listings also
include existing ancestors needed to reach a granted subtree. Direct access
outside the account's grants returns `403 forbidden`. A move requires write
access to both source and destination.

## Path Validation

```http
GET /api/v1/path/validate?path=Documents%2Freadme.txt
Authorization: Bearer SESSION_TOKEN
```

Path rules:

- Relative paths only; normalized separator is `/`.
- No absolute paths or parent (`..`) segments.
- No control characters or Windows-incompatible characters/endings.
- No Windows reserved device names.
- Maximum relative path: 2048 UTF-8 bytes.
- Maximum segment: 240 UTF-8 bytes.
- Maximum depth: 64 segments.
- Maximum resolved physical path: 3800 bytes.

Invalid paths receive HTTP `400` and a stable path error code.

## List Files

```http
GET /api/v1/files/list?offset=0&limit=200&include_hash=0
Authorization: Bearer SESSION_TOKEN
```

Parameters:

| Name | Default | Limit | Meaning |
| --- | ---: | ---: | --- |
| `after` | absent | normalized relative path or empty | Key-based paging: return paths that sort after this one |
| `offset` | `0` | non-negative integer | Sorted result offset; ignored when `after` is present |
| `limit` | `200` | `1..1000` | Page size |
| `include_hash` | `0` | `0`, `1`, `true` | Include SHA-256; served from the persistent hash index when the file is unchanged |

Example:

```json
{
  "ok": true,
  "offset": 0,
  "limit": 200,
  "total": 1,
  "sync_scope_version": 1,
  "read_roots": ["*"],
  "write_roots": ["*"],
  "files": [
    {
      "path": "Documents/readme.txt",
      "size": 125,
      "modified_unix": 1784304000
    }
  ]
}
```

The server aborts the listing if the configured `max_list_entries` or scan
safety limit is exceeded.

The first page after a server start or library mutation rebuilds a shared,
sorted file/directory path cache with one tree walk. Subsequent pages use index
slices, and permission-filtered pages use merged path ranges.

Offsets shift when files are created or deleted between pages. Clients that
read the whole list should page by key instead: send `after=` (empty) for the
first page, then `after=<next_after>` until `has_more` is `false`. Paths are
ordered by byte-wise comparison of their UTF-8 form. A key-based response
replaces `offset` with the request's `after`, the next cursor and `has_more`:

```json
{
  "ok": true,
  "after": "",
  "next_after": "Documents/readme.txt",
  "has_more": true,
  "limit": 1000,
  "total": 5210,
  "sync_scope_version": 1,
  "read_roots": ["*"],
  "write_roots": ["*"],
  "files": [ ... ]
}
```

Entries that exist for the whole listing are returned exactly once. A file
created or deleted while the list is read may or may not appear; sync clients
take a change-log cursor before the listing and apply those changes from the
change log. `total` is informational and can change between pages. A page may
hold fewer entries than `limit`, or none, while `has_more` is `true`, when files
are deleted while the page is read.

`sync_scope_version: 1` declares that the paginated result is complete for the
listed `read_roots`. A regular account receives its normalized readable grant
roots in `read_roots` and its writable grant roots in `write_roots`; an
administrator receives `*` in both. Sync clients use `read_roots` to distinguish
a deleted file from a file that merely became invisible after a permission
change, and `write_roots` to know which subtrees permit mutations. They still
confirm a missing path through the metadata endpoint before deleting local
content.

## Browse Directory

```http
GET /api/v1/directories/entries?path=Documents
Authorization: Bearer SESSION_TOKEN
```

`path` is optional; omit it to browse the file-library root. The response
contains only the immediate children of that directory, sorted with folders
before files. Empty folders therefore appear without requiring a placeholder
file.

```json
{
  "ok": true,
  "path": "Documents",
  "total": 2,
  "entries": [
    {
      "path": "Documents/Empty folder",
      "name": "Empty folder",
      "type": "directory",
      "size": 0,
      "modified_unix": 1784303900
    },
    {
      "path": "Documents/readme.txt",
      "name": "readme.txt",
      "type": "file",
      "size": 125,
      "modified_unix": 1784304000
    }
  ]
}
```

The requested directory and every returned entry are permission-filtered. A
directory needed as an ancestor of a granted path is visible, but files outside
the account's read grants and unrelated sibling directories are not. Browsing
an inaccessible directory returns HTTP `403`; a missing directory returns
HTTP `404`. The configured `max_list_entries` applies to each directory.

## List Directories

```http
GET /api/v1/directories/list?offset=0&limit=200
Authorization: Bearer SESSION_TOKEN
```

`after`, `offset` and `limit` work as in the file list, including the
key-based `next_after`/`has_more` response. Results contain all live
directories, including empty directories, in sorted relative-path order:

```json
{
  "ok": true,
  "offset": 0,
  "limit": 200,
  "total": 2,
  "directories": [
    {"path": "Documents"},
    {"path": "Documents/Empty folder"}
  ]
}
```

Permission filtering happens before pagination. A regular account receives its
granted directories, their descendants, and existing ancestors needed to
construct the visible tree; sibling and unrelated directories are omitted.

## Incremental Change Feed

```http
GET /api/v1/changes?cursor=EPOCH%3ASEQUENCE&limit=500
Authorization: Bearer SESSION_TOKEN
```

`limit` defaults to `500` and accepts `1..1000`. A cursor is opaque to clients
even though the current representation is `<32-hex epoch>:<sequence>`.

```json
{
  "ok": true,
  "cursor": "0123456789abcdef0123456789abcdef:42",
  "has_more": false,
  "reset_required": false,
  "journal_healthy": true,
  "changes": [
    {
      "sequence": 42,
      "path": "Documents/readme.txt",
      "entry_type": "file",
      "action": "upsert",
      "size": 125,
      "sha256": "LOWERCASE_SHA256",
      "file_id": "0123456789abcdef0123456789abcdef"
    }
  ]
}
```

`entry_type` is `file` or `directory`; `action` is `upsert` or `delete`. File
events written by protocol version `2` servers include `size`, `sha256`, and
the 32-hex immutable `file_id`, allowing clients to reconcile their own upload
echoes or schedule downloads without an extra metadata request (legacy journal
records written before an upgrade omit those three fields, and clients fall back
to `GET /api/v1/files/metadata`). A file move is represented by a delete for the
old path followed by an upsert for the new path, both carrying the same
`file_id`; when the caller also has read access to the old path, the upsert
includes `"source_path"` so peer clients can stage their verified local copy at
the new destination without re-downloading file bytes. Events outside the
account's visible read scope are omitted, while the returned cursor still
advances past them.

An absent, malformed, foreign, future, or expired cursor returns HTTP `200`
with `reset_required: true`, an empty change list, and the current cursor. The
client must take a complete permission-filtered file and directory snapshot,
then continue from that cursor. Permission changes are also reconciled through
that periodic snapshot because they do not create file-change events.

The append-only journal compacts after 1,000,000 records and retains the newest
500,000. If a journal write fails, the partial record is removed and the
journal reports `journal_healthy: false`; every poll then answers
`reset_required: true`. About 30 seconds later the next change restarts the
journal under a new epoch, which invalidates all earlier cursors because
events were lost in between. Clients must answer `reset_required` with a
complete snapshot but rate-limit it (the Lazync client takes at most one such
snapshot per minute) rather than repeatedly requesting full lists.

## Create Directory

```http
POST /api/v1/directories/create?path=Documents%2FEmpty%20folder
Authorization: Bearer SESSION_TOKEN
Content-Type: application/json

{}
```

The caller needs write access to `path`, and its parent directory must already
exist. Creation is idempotent: a new directory returns `201` with
`"created": true`; an existing directory returns `200` with `"created": false`.
A file or unsupported filesystem entry at the same path returns `409`.

```json
{
  "ok": true,
  "path": "Documents/Empty folder",
  "created": true
}
```

## Delete Directory

```http
DELETE /api/v1/directories?path=Documents%2FEmpty%20folder&recursive=0
Authorization: Bearer SESSION_TOKEN
```

By default (`recursive` omitted, `0`, or `false`), the caller needs write access
to `path` and the directory must be empty; a non-empty directory returns `409`.
Deleting the library root is rejected with `400`, and a missing directory
returns `404`.

When `recursive=1` (or `true`, `recursive_directory_delete` capability) is
passed explicitly, the server first verifies write access across `path` and
every descendant directory and file (`403` aborts before any item is modified),
moves every live file into Web Trash (preserving immutable identities and
version history), removes all directories bottom-up, records tombstones, and
returns `deleted_files` and `deleted_directories` counts alongside `"deleted": true`:

```json
{
  "ok": true,
  "path": "Documents/Empty folder",
  "deleted": true
}
```

Deleting directories appends directory-delete events (and file-delete events for
recursive deletes) to the change journal. The Windows client removes a remotely
deleted directory only after synchronized child items are gone and the local
directory is empty, preserving any unsynced offline files inside it.

## List Tombstones

```http
GET /api/v1/tombstones?after=&limit=500&since_unix=0
Authorization: Bearer SESSION_TOKEN
```

Returns keyset-paginated file and directory deletion tombstones retained within
the configured `tombstone_retention_days` window (`30` days by default,
`tombstones` capability), filtered to the caller's readable directory grants
before slicing:

```json
{
  "ok": true,
  "after": "",
  "next_after": "Documents/old.txt",
  "has_more": false,
  "limit": 500,
  "purged_before_unix": 1783008000,
  "tombstones": [
    {
      "path": "Documents/old.txt",
      "entry_type": "file",
      "deleted_unix": 1785600000,
      "size": 125,
      "sha256": "LOWERCASE_SHA256",
      "file_id": "0123456789abcdef0123456789abcdef",
      "moved_to": "Documents/new.txt"
    }
  ]
}
```

`moved_to` is included on move tombstones only when the caller also has read
access to the destination path. Paths that become live again clear their own
tombstone and any ancestor directory tombstones.

## Get File Metadata

```http
GET /api/v1/files/metadata?path=Documents%2Freadme.txt
Authorization: Bearer SESSION_TOKEN
```

Returns metadata without returning file content:

```json
{
  "ok": true,
  "path": "Documents/readme.txt",
  "size": 125,
  "sha256": "LOWERCASE_SHA256"
}
```

The caller needs read access. An inaccessible path returns `403`; a missing
live file returns `404`. The sync client uses this distinction to confirm a
server-side deletion after a path disappears from a complete scoped listing.

## Download File

```http
GET /api/v1/files/content?path=Documents%2Freadme.txt
Authorization: Bearer SESSION_TOKEN
```

The response body is `application/octet-stream`. The `ETag` is the quoted
lowercase SHA-256 hash of the returned content and `Accept-Ranges` is `bytes`.

Conditional download:

```http
If-None-Match: "CURRENT_SHA256"
```

Returns `304` if unchanged.

Resumable download uses one explicit byte range and pins the source version:

```http
Range: bytes=8388608-
If-Match: "EXPECTED_SHA256"
```

The server returns `206`, `Content-Range`, the same `ETag`, and the requested
suffix. Multiple ranges and suffix-only ranges are not supported; malformed or
unsatisfiable ranges return `416`. A changed `If-Match` version returns `412`.
The client appends only a valid `206` response whose range start and ETag match
its local partial file, then verifies final size and SHA-256 before atomic
installation.

## Resumable Upload

Start or recover an upload session:

```http
POST /api/v1/uploads/start
Authorization: Bearer SESSION_TOKEN
Content-Type: application/json

{
  "path": "Documents/archive.bin",
  "size": 12582912,
  "sha256": "LOWERCASE_SHA256",
  "expected_current_hash": "!absent"
}
```

`expected_current_hash` may be empty for an unconditional write, `!absent` for
create-only behavior, or the current lowercase SHA-256 for an overwrite. A new
session returns `201`; repeating the same account/path/size/hash/precondition
returns the existing session with `200`:

```json
{
  "ok": true,
  "created": true,
  "upload_id": "11111111111111111111111111111111",
  "path": "Documents/archive.bin",
  "size": 12582912,
  "sha256": "LOWERCASE_SHA256",
  "chunk_size": 8388608,
  "received_bytes": 0,
  "created_unix": 1785600000,
  "updated_unix": 1785600000
}
```

Send sequential chunks at the acknowledged offset:

```http
PUT /api/v1/uploads/chunk?id=UPLOAD_ID&offset=0&hash=CHUNK_SHA256
Authorization: Bearer SESSION_TOKEN
Content-Type: application/octet-stream

...one chunk...
```

The `hash` is required. A hash mismatch returns `422`; an offset other than
`received_bytes` returns `409`; a chunk above configured `max_chunk_bytes` or
beyond the declared file size returns `413`. Each accepted chunk and manifest
is flushed before its new offset is acknowledged.

Inspect, commit, or cancel the account-owned session:

```http
GET  /api/v1/uploads/status?id=UPLOAD_ID
POST /api/v1/uploads/commit?id=UPLOAD_ID
POST /api/v1/uploads/cancel?id=UPLOAD_ID
```

Status returns the same fields as start. Commit requires all declared bytes,
verifies the complete SHA-256 and optimistic precondition, then uses the normal
versioned atomic file commit. It returns file metadata with `201` for a create
or `200` for an overwrite. Cancel deletes the manifest and partial content.

Sessions and partial bytes survive a server restart. Idle sessions expire after
configured `upload_session_retention_days` (`7` days by default, `1..365`), and
the server sweeps expired sessions, corrupt manifests, and orphan `.part` files
at startup and hourly while admitting at most 1,024 active sessions. Deleted
files in Web Trash (`/web/trash`) are never purged by upload-session
maintenance. If a commit succeeded but its response was lost, a repeated start
recognizes the matching live size and SHA-256, reports all bytes received, and
allows a no-op commit without retransmitting the file.

### Upload Session Maintenance

Inspect upload-session retention counters or trigger an immediate cleanup sweep
with an administrator session (`upload_maintenance` capability):

```http
GET  /api/v1/uploads/maintenance
POST /api/v1/uploads/maintenance
Authorization: Bearer ADMIN_SESSION_TOKEN
```

Non-administrator sessions receive `403 forbidden`; methods other than `GET`
and `POST` receive `405`. `GET` returns the configured retention window and
cumulative counters since server startup:

```json
{
  "ok": true,
  "retention_days": 7,
  "retention_seconds": 604800,
  "active_sessions": 1,
  "active_received_bytes": 8388608,
  "expired_cleaned_total": 0,
  "corrupt_cleaned_total": 0,
  "cancelled_total": 2,
  "orphan_parts_cleaned_total": 0,
  "reclaimed_bytes_total": 16777216,
  "last_cleanup_unix": 1785600000
}
```

`POST` runs an immediate expired-session and orphan-part sweep before returning
the same fields plus the single-sweep deltas `swept_expired`,
`swept_orphan_parts`, and `swept_reclaimed_bytes`. Active, unexpired upload
sessions and Web Trash items remain untouched.

## Compatibility Whole-File Upload

```http
PUT /api/v1/files/content?path=Documents%2Freadme.txt&hash=NEW_SHA256
Authorization: Bearer SESSION_TOKEN
Content-Type: application/octet-stream

...whole file body...
```

- `PUT` is the only accepted method on this compatibility endpoint.
- `hash` is optional. If supplied and the body differs, the server returns
  `422 hash_mismatch` without changing the current file.
- A successful create returns `201`; an overwrite returns `200`.
- The response and `ETag` contain the committed SHA-256.
- The request body must not exceed configured `max_upload_bytes`.
- The listener rejects connections above configured `max_connections`.

Optimistic concurrency options:

```http
If-Match: "EXPECTED_CURRENT_SHA256"
```

Writes only if the current content has that hash. `If-Match: *` requires the
file to exist. The value must be one quoted or unquoted hexadecimal SHA-256 (or
`*`); empty, malformed, or multi-value conditions return `400`.

```http
If-None-Match: *
```

Creates only if the path is absent. A failed precondition returns `409` and
does not change the file. Upload requests must not combine `If-Match` and
`If-None-Match`; malformed combinations return `400` before content is
committed.

## Move File

```http
POST /api/v1/files/move
Authorization: Bearer SESSION_TOKEN
If-Match: "EXPECTED_SOURCE_SHA256"
Content-Type: application/x-www-form-urlencoded

source_path=Documents%2Fold.txt&target_path=Documents%2Fnew.txt
```

The parameters (`source_path`, `target_path`, and optional
`expected_source_hash` when `If-Match` is not used) may also be passed in the
query string. The caller needs write access to both paths and the target must be
absent (`409` if occupied). When `If-Match` (or `expected_source_hash`) is
supplied (`conditional_file_move` capability), a mismatched live source SHA-256
returns `412` without moving the file; repeating a concrete `If-Match` move
after a lost response succeeds idempotently with `200` if the source tombstone
and live target still match the moved `(target_path, sha256, file_id)`. A move
preserves the immutable file identity and all version history and returns
`size`, `sha256`, and `file_id`.

## Delete File

```http
DELETE /api/v1/files/content?path=Documents%2Freadme.txt
Authorization: Bearer SESSION_TOKEN
If-Match: "EXPECTED_CURRENT_SHA256"
```

The server creates a historical version, moves the live content into internal
trash, and returns an opaque `trash_id`.

`If-Match` is optional. When omitted, an existing file is deleted
unconditionally. When present, the header must contain `*` or one strong quoted
or unquoted hexadecimal SHA-256; empty, weak (`W/`), or malformed values return
`400`, and `If-None-Match` is rejected with `400`. If the live file's current
SHA-256 differs from `If-Match`, the server returns `412` without modifying or
deleting the file. Missing files return `404`. Because protocol version `1`
servers ignored `If-Match` on `DELETE`, sync clients must verify the
`conditional_file_delete` capability before propagating local deletions.

## List Versions

```http
GET /api/v1/files/versions?path=Documents%2Freadme.txt
Authorization: Bearer SESSION_TOKEN
```

Returns sorted opaque version IDs for the file's immutable identity.

## Restore Version

```http
POST /api/v1/files/versions/restore
Authorization: Bearer SESSION_TOKEN
Content-Type: application/x-www-form-urlencoded

path=Documents%2Freadme.txt&version_id=VERSION_ID
```

Parameters may also be in the query string. If a current file exists, it is
versioned before the selected historical content becomes current. The response
contains the restored SHA-256.

## Web Routes

```text
GET  /web/login?lang=en|zh
POST /web/login?lang=en|zh
GET  /web/lazync.js
POST /web/logout?lang=en|zh
GET  /web/files?dir=...&lang=en|zh
GET  /web/files/download?path=...&lang=en|zh
POST /web/files/upload?lang=en|zh
POST /web/files/create-directory?lang=en|zh
POST /web/files/delete?lang=en|zh
GET  /web/files/history?path=...&lang=en|zh
POST /web/files/restore-version?lang=en|zh
GET  /web/trash?lang=en|zh
POST /web/trash/restore?lang=en|zh
GET  /web/admin/users?lang=en|zh
POST /web/admin/users/create?lang=en|zh
GET  /web/admin/users/edit?username=...&lang=en|zh
POST /web/admin/users/update?lang=en|zh
POST /web/admin/users/delete?lang=en|zh
```

All routes except the login page and its static script require a valid session
cookie. Administrator user-management routes require an administrator account.
Every authenticated POST contains a
per-session CSRF token; login has a separate process-local CSRF token.
The account named by `security.admin_username` is root-managed: its edit,
update, and delete routes return `409`, and its controls are omitted from the
user list. Change that account in the server INI and restart instead.

The file page browses one directory at a time; an omitted `dir` denotes the
library root. Directory ancestors needed to reach an account's grants are
visible without granting access to siblings. Upload uses
`multipart/form-data` fields `upload_file`, `directory`, `csrf_token`, and an
optional `overwrite=1`. Existing files are rejected unless overwrite is
explicit; replacement creates a historical version. Directory creation uses
`name` and `directory`. Deletion uses `path`, `directory`, and
`kind=file|directory`; files follow the normal version/trash path and a
directory must be empty unless `recursive=1` is explicitly checked to move all
contained files to Web Trash and delete the subtree.

The trash page (`/web/trash`) lists deleted files within the signed-in
account's readable directory grants in reverse chronological order. Accounts
with write access to an item's original path may restore it via
`POST /web/trash/restore` (`trash_id` and `csrf_token`), which recreates any
missing parent directories, restores the file's immutable identity and version
history, and appends normal change-journal events. If a live file or directory
already exists at the original path, restore returns `409`.

## Current Protocol Limits

- Desktop resumable transfers accept files through configured
  `max_file_bytes`, which defaults to 2,000,000,000,000 bytes. Each upload
  request is bounded by `max_chunk_bytes`, default 8 MiB.
- Compatibility whole-file API and Web multipart requests are buffered in
  memory and separately bounded by `max_upload_bytes`, default 256 MiB.
  Multipart framing counts toward that request-body limit.
- The request line and each header line are limited to 8 KiB, a request to 64
  headers and 64 KiB of header data, and the headers must arrive within 30
  seconds (`431` or `408` otherwise). `Content-Length` must be a plain decimal
  number; `Transfer-Encoding`, folded headers, and conflicting duplicate
  lengths return `400`. Bodies are read only after authentication succeeds:
  public endpoints accept 64 KiB, other authenticated requests 1 MiB, chunk
  uploads `max_chunk_bytes`, and whole-file or Web uploads `max_upload_bytes`.
  After 60 seconds, a body arriving slower than 1 KiB/s returns `408`. While
  the server is stopping, requests receive `503`.
- Management-client text responses are capped at 8 MiB.
- Short sessions are server-memory state, but bound clients obtain a new one
  from their persistent revocable device credential after a server restart.
  There is not yet a device/session inventory or selective revocation UI.
- The change feed has path-level tombstones but no batch mutation API. The
  client periodically reconciles full scoped lists to cover permission changes,
  expired cursors, watcher overflow, and offline edits. Local file and empty
  directory deletions propagate conditionally when the server advertises the
  protocol-v2 deletion and trash-restore capabilities; local renames and folder
  moves pair by `(size, sha256)` via conditional `/api/v1/files/move` when
  `conditional_file_move` is advertised; simultaneous file edits preserve both
  revisions using a sibling conflict copy; and remote deletions are applied only
  when the local item still matches synchronized state.
- The server is intended to be the exclusive writer of its managed library.
