# Lazync Linux/NAS Deployment

This guide deploys the current file/version service on a personal or small-team
Linux NAS/file server. Accounts isolate directory access, but the server is not
designed as a public multi-tenant Internet service.

## Security Model

- Clients and the Web UI use server-managed user accounts. Administrators have
  full library access; regular users receive explicit read-only or read/write
  directory grants.
- User records store salted PBKDF2-HMAC-SHA256 password hashes. The
  root-managed administrator password is additionally kept in cleartext in
  the private server INI so root can reset it without editing user metadata.
  API and Web sessions expire after an idle lifetime and are held only in
  server memory. Persistent device records contain only token hashes and can
  be revoked by sign-out, password change, account disable, or deletion.
- Current files and historical versions are plaintext on the server.
- Every LAN/WAN client connection must use validated HTTPS. The bundled client
  requires TLS 1.2 or newer and also negotiates TLS 1.3.
- Plain HTTP is acceptable only on loopback between a reverse proxy and the
  Lazync process.
- Router port forwarding must expose the HTTPS endpoint, never a plain HTTP
  backend.
- The service account must be the only normal writer of `library_path`.

The server refuses a non-loopback HTTP listener unless
`allow_insecure_http=1`. That override is for isolated diagnostics only. The
Windows client still refuses to send a password over such a connection.

## Requirements And Linux Compatibility Matrix

- A Linux x86_64 host. Release packages are built on Ubuntu 22.04 LTS and
  automatically checked during packaging so that `lazync_server` carries no
  embedded `RPATH`/`RUNPATH`, links only base C runtime libraries (`libc`,
  `libpthread`, `libdl`), and requires symbol versions no newer than
  `GLIBC_2.35` (typically `GLIBC_2.34`).
- Supported x86_64 Linux distributions for the standard binary archive (with
  system `openssl` / `libssl3` installed when built-in HTTPS is enabled):
  - Ubuntu 22.04 LTS, 24.04 LTS, and newer (`glibc >= 2.35`)
  - Debian 12 (Bookworm) and newer (`glibc >= 2.36`)
  - RHEL 9, Rocky Linux 9, and AlmaLinux 9 when the packaged binary's maximum
    symbol requirement reported at package time is `<= GLIBC_2.34`, or when
    rebuilt from source on RHEL 9 (`glibc 2.34`)
  - Fedora 38+, openSUSE Leap 15.6+ / Tumbleweed, and Linux NAS appliances
    running `glibc >= 2.35` (standalone `--prefix` mode supports BusyBox
    core userlands as long as `bash`, `nohup`, and `setsid` are present)
  - Hosts with older `glibc` (for example Debian 11 or Ubuntu 20.04) must build
    from source on an equal or older `glibc` baseline.
- `systemd` for the default system installation, or Bash, `nohup`, and `setsid`
  for a directory-confined standalone installation.
- Built-in HTTPS requires the OpenSSL 3 runtime libraries (`libssl.so.3` and
  `libcrypto.so.3`). On Ubuntu 22.04, install `libssl3`. The server logs the
  loaded version at startup and refuses to start HTTPS without it. You do not
  need development symlinks or a change to the system library search order.
- A certificate whose SAN matches the exact DNS name or IP address used by the
  client.

Free Pascal, source code, and test tools are not required when installing the
binary release archive. They are required only to build a release locally.

For a public IP that changes, use a DDNS hostname and automate certificate
renewal at the reverse proxy. For LAN access, use split DNS or a router that
supports NAT loopback so clients can keep one certificate-valid hostname.

## Verify And Extract A Binary Release

```bash
sha256sum -c SHA256SUMS.txt
tar -xzf lazync-server-VERSION-linux-x86_64.tar.gz
cd lazync-server-VERSION-linux-x86_64
sha256sum -c SHA256SUMS
```

The outer checksum authenticates the downloaded archive once release signing is
configured. The checksum inside the archive detects an incomplete or damaged
extraction. `install.sh` repeats the complete inner verification before it
creates or changes an installation. Do not install a package whose checksum
fails.

## Systemd Installation

Run the packaged installer as root:

```bash
sudo ./install.sh
```

It creates the `lazync` service account, generates a private configuration with
a random administrator password, installs the hardened unit, enables the
service, and waits until the server reports that its HTTP listener is ready.
The fixed layout is:

```text
/opt/lazync/releases/VERSION/lazync_server
/opt/lazync/current -> releases/VERSION
/opt/lazync/previous -> releases/PREVIOUS_VERSION
/etc/lazync/lazync-server.ini
/srv/lazync/default/
/var/log/lazync/lazync-server.log
/var/lib/lazync/
```

The generated configuration uses loopback HTTP for an HTTPS reverse proxy. Read
`admin_password` directly from `/etc/lazync/lazync-server.ini`; the installer
does not print it. Check the service with:

```bash
sudo systemctl status lazync-server
sudo journalctl -u lazync-server -f
```

Use `--no-start` to install and validate files without enabling or starting the
service. Start it after the reverse proxy is ready.

## Directory-Confined NAS Installation

When the NAS must not modify `/opt`, `/etc`, `/srv`, or systemd, choose an
absolute private prefix:

```text
PREFIX/
  current -> releases/VERSION
  previous -> releases/PREVIOUS_VERSION
  releases/
  config/lazync-server.ini
  library/
  logs/
  home/
  run/
  tmp/
  lazyncctl
  install.sh
  uninstall.sh
```

Install and start entirely below that prefix:

```bash
./install.sh --mode standalone --prefix /volume1/apps/lazync
/volume1/apps/lazync/lazyncctl status
```

For startup after a NAS reboot, schedule this exact command in the NAS task
scheduler:

```bash
/volume1/apps/lazync/lazyncctl start
```

## Upgrade, Rollback, And Uninstall

Extract a newer archive outside the installation root and run its `install.sh`
with the same mode and prefix. Configuration, TLS material, account metadata,
current files, and history are not replaced. The installer validates the new
binary and configuration, stops the old process gracefully, switches `current`,
and waits for native readiness. If startup fails, it restores the prior target
and starts it again.

Explicit rollback swaps `current` and `previous`:

```bash
sudo /opt/lazync/install.sh --mode systemd --rollback
/volume1/apps/lazync/install.sh --mode standalone \
  --prefix /volume1/apps/lazync --rollback
```

Default uninstall removes programs and service registration but preserves all
configuration, logs, files, history, and account metadata:

```bash
sudo /opt/lazync/uninstall.sh --mode systemd
/volume1/apps/lazync/uninstall.sh --mode standalone \
  --prefix /volume1/apps/lazync
```

Permanent data removal additionally requires both `--purge-data` and
`--confirm-purge DELETE-LAZYNC-DATA`. Back up and verify the library before
using those arguments.

## Build From Source

```bash
git clone https://github.com/shenmin/lazync.git /tmp/lazync-src
cd /tmp/lazync-src
bash ./scripts/build_linux.sh
bash ./scripts/package_linux.sh
```

`package_linux.sh` requires a clean Git worktree by default and produces the
binary archive and `SHA256SUMS.txt` under `build/release/linux`. Use
`--allow-dirty` only for local development artifacts.

## Recommended: HTTPS Reverse Proxy

Keep Lazync on loopback:

```ini
[server]
address=127.0.0.1
port=8080
use_https=0
certificate_file=
private_key_file=

[storage]
library_path=/srv/lazync/default
default_version_count=8
upload_session_retention_days=7
tombstone_retention_days=30

[logging]
log_file=/var/log/lazync/lazync-server.log

[web]
language=zh

[security]
admin_username=lazync
admin_password=GENERATED_SECRET
allow_insecure_http=0
password_iterations=600000
session_lifetime_minutes=1440
web_secure_cookie=1
trusted_proxies=127.0.0.1

[limits]
max_connections=16
max_upload_bytes=268435456
max_file_bytes=2000000000000
max_chunk_bytes=8388608
max_list_entries=500000
```

Configure Caddy, Nginx, Traefik, or the NAS reverse-proxy UI to terminate HTTPS
and forward to `http://127.0.0.1:8080`. Preserve request bodies. Desktop uploads
send requests no larger than `max_chunk_bytes`; compatibility whole-file and Web
uploads are bounded by `max_upload_bytes`, including multipart framing. Set the
proxy request-body limit at or above the larger enabled request size, and use a
finite per-request timeout compatible with the client's 120-second transfer
timeout. Also bound concurrent connections, headers, and idle time; the proxy is
the first resource-control layer for a WAN-facing deployment. `upload_session_retention_days` (`1..365`, default `7`) sets how long idle
resumable upload sessions remain on disk before automatic cleanup, and
`tombstone_retention_days` (`1..3650`, default `30`) sets how long file and
directory deletion tombstones are kept for offline client reconciliation; Web
Trash items are never purged automatically. Upgrading an existing Schema `1` library
automatically shards `.lazync/index`, `.lazync/versions`, and `.lazync/trash`
to Schema `2` on startup.
Configure HSTS at the proxy after HTTPS is verified; the backend cannot add it
when it sees only loopback HTTP.

The proxy must append the client address to `X-Forwarded-For` (Nginx:
`proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;`; Caddy does this
by default). `trusted_proxies` lists the IPv4 addresses whose forwarded header
Lazync believes; the generated reverse-proxy configuration lists `127.0.0.1`.
Without it, every request appears to come from the proxy, and repeated failed
sign-ins from anyone would temporarily block that account for everyone. Do not
list an address that untrusted clients can connect from directly.

Start Lazync and sign in at `https://sync.example.net/web/login` with the
configured administrator. Create the required accounts and directory grants
under **Users**. Do not remove `admin_password`: it is the root-managed recovery
and password-reset source for that account. Lazync stores a corresponding hash
in `<library_path>/.lazync/users.json` for normal login verification.

Account passwords require at least 8 valid UTF-8 characters and at most 512
UTF-8 bytes. Eight ASCII characters meet the minimum.

## Alternative: Built-In HTTPS

Built-in HTTPS is appropriate for a trusted LAN or VPN. For a port exposed to
the public Internet, use the reverse-proxy layout above so malformed headers,
slow clients, and connection bursts are rejected before they reach FCL-Web.

```ini
[server]
address=0.0.0.0
port=8443
use_https=1
certificate_file=/etc/lazync/tls/cert.pem
private_key_file=/etc/lazync/tls/key.pem
```

Store the private key with mode `0600` and ownership `lazync:lazync`. Certificate
renewal requires replacing the files and restarting the service.

Validate before every restart:

```bash
sudo -u lazync /opt/lazync/current/lazync_server \
  --config /etc/lazync/lazync-server.ini --check-config
```

## TLS Certificates For Private NAS Deployments

Use a publicly trusted certificate whenever the NAS has a stable DDNS or domain
name. A reverse proxy can obtain and renew a Let's Encrypt certificate while
Lazync remains on loopback HTTP. This gives the least client administration and
allows certificate renewal without a trust prompt.

For a LAN, VPN, IP-address endpoint, or isolated network, prefer a private CA
over a directly self-signed server certificate. The private CA certificate is
self-signed once; it signs replaceable server certificates. Keep the CA private
key offline and install only the server certificate and server private key on
the NAS.

### Create A Private CA And Server Certificate

Run the following in a private staging directory on an administrator machine.
Replace every example DNS name and IP address before use. Every address that a
client enters must appear in `subjectAltName`; the certificate common name is
not a substitute for SAN.

```bash
umask 077
mkdir -p lazync-pki
cd lazync-pki

openssl genpkey -algorithm RSA \
  -pkeyopt rsa_keygen_bits:3072 \
  -aes-256-cbc -out ca.key

openssl req -x509 -new -sha256 -days 3650 \
  -key ca.key -out ca.crt \
  -subj '/CN=Lazync Private Deployment CA' \
  -addext 'basicConstraints=critical,CA:TRUE,pathlen:0' \
  -addext 'keyUsage=critical,keyCertSign,cRLSign' \
  -addext 'subjectKeyIdentifier=hash'

openssl genpkey -algorithm RSA \
  -pkeyopt rsa_keygen_bits:3072 -out server.key

openssl req -new -sha256 -key server.key -out server.csr \
  -subj '/CN=sync.example.net'

cat >server.ext <<'EOF'
authorityKeyIdentifier=keyid,issuer
subjectKeyIdentifier=hash
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=DNS:sync.example.net,DNS:sync.lan,IP:192.168.1.10
EOF

openssl x509 -req -sha256 -days 825 \
  -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
  -extfile server.ext -out server.crt

openssl verify -CAfile ca.crt server.crt
openssl x509 -in server.crt -noout \
  -subject -issuer -dates -fingerprint -sha256 -ext subjectAltName
```

Protect and back up `ca.key` and its passphrase separately. Do not copy
`ca.key`, `server.csr`, or `server.ext` into the Lazync runtime. Copy only
`server.crt` and `server.key` to the TLS terminator. `ca.crt` is public trust
material and may be distributed to clients.

For built-in HTTPS:

```bash
sudo install -d -o root -g lazync -m 0750 /etc/lazync/tls
sudo install -o root -g root -m 0644 server.crt \
  /etc/lazync/tls/cert.pem
sudo install -o lazync -g lazync -m 0600 server.key \
  /etc/lazync/tls/key.pem
sudo -u lazync /opt/lazync/current/lazync_server \
  --config /etc/lazync/lazync-server.ini --check-config
sudo systemctl restart lazync-server
```

For Caddy, Nginx, a NAS reverse proxy, or another TLS terminator, install the
same certificate and key there instead. A publicly issued certificate file must
include the intermediate chain required by clients. Never expose the loopback
HTTP backend through router port forwarding.

### Directly Self-Signed Server Certificate

A directly self-signed leaf certificate is supported for a small test or
single-server private deployment, but every renewal changes the pinned leaf
certificate and therefore requires explicit client confirmation. A private CA
is easier to operate once more than one client is involved.

```bash
openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 365 \
  -keyout server.key -out server.crt \
  -subj '/CN=192.168.1.10' \
  -addext 'basicConstraints=critical,CA:FALSE' \
  -addext 'keyUsage=critical,digitalSignature,keyEncipherment' \
  -addext 'extendedKeyUsage=serverAuth' \
  -addext 'subjectAltName=IP:192.168.1.10,DNS:sync.lan'
```

Install it using the same server steps above. Record its SHA-256 fingerprint on
a channel independent of the client connection:

```bash
openssl x509 -in server.crt -noout -fingerprint -sha256
```

### Windows Client Trust

Normal Lazync users do not select a CA file. The client automatically exports
the current user's and local machine's allowed Windows trusted roots into its
private OpenSSL trust bundle. Public CAs, enterprise policy roots, and a private
CA installed in Windows therefore work without per-application configuration.

To deploy a private CA for the current Windows user:

```powershell
Import-Certificate -FilePath .\ca.crt `
  -CertStoreLocation Cert:\CurrentUser\Root
```

Administrators may deploy it machine-wide through Group Policy, MDM, or
`Cert:\LocalMachine\Root`. Restart Lazync after changing Windows root stores so
the process rebuilds its trust bundle.

If Windows cannot validate a certificate, Lazync opens a review dialog showing
the endpoint, subject, issuer, full certificate details, and SHA-256
fingerprint. The probe performs only a TLS handshake: it sends no HTTP request,
password, session token, or device token. Continue only after comparing the
fingerprint with the NAS administrator. Confirmation pins that exact leaf
certificate to the account binding. A different certificate is blocked before
any HTTP bytes or credentials are sent and must be reviewed again. There is no
generic "disable certificate verification" option.

### Renewal And Root Rollover

- With a public CA or a private CA installed in Windows, renew the server leaf
  under the same trusted chain, atomically replace the certificate/key, then
  reload the proxy or restart Lazync. Clients validate the new leaf normally.
- A client that manually pinned a leaf certificate must confirm the new
  SHA-256 fingerprint after every leaf renewal, even when the issuer is the
  same.
- Before replacing a private root CA, distribute the new root alongside the old
  root, restart clients, issue the new server leaf, and switch the server only
  after distribution is complete. Remove the old root after all clients and
  server certificates have migrated.
- Keep certificate expiry monitoring outside Lazync and renew before expiry.
  Validate the configured files with `--check-config` before every restart.

## Service Operation

The systemd unit applies filesystem and kernel hardening, waits up to 30 seconds
for graceful SIGTERM shutdown, and restarts after unexpected failure. The
application also writes rotating files at configured `log_file` (10 MiB, five
backups). Do not run a second controller or service against the same library;
the library lock rejects it, but duplicate process management remains an
operator error.

## Router And Firewall

For WAN access:

1. Reserve a stable LAN address for the NAS.
2. Forward one external TLS port to the reverse proxy or built-in HTTPS port.
3. Allow that port in the host firewall; do not expose port `8080` in the
   reverse-proxy layout.
4. Configure the client with the certificate-valid public URL, including a
   mapped non-default port when needed.
5. Verify from an external network, not only from inside the LAN.

Prefer a VPN when possible. Password login is rate limited, but exposing fewer
services remains the smaller attack surface.

## Windows Client TLS Material

The Windows client uses OpenSSL for TLS but automatically supplies it with the
allowed roots from the Windows current-user and local-machine trust stores.
There is no CA field on the Login page. A maintained `cacert.pem` beside the
executable and `SSL_CERT_FILE` remain supported for controlled packaging, and
old bindings that already imported a CA bundle remain compatible.

When normal chain and host-name verification fails, the client offers only the
explicit fingerprint review and per-binding leaf pin described above. It never
silently accepts an untrusted certificate.

## Windows Client Automatic Sync

Enter the server URL, account, and local folder on the unbound sign-in page. The
folder must be empty or an inactive Lazync folder owned by the same stable
server/account identity. Confirmation verifies the password and creates the one
account/folder binding as a transaction.

On Windows, `ReadDirectoryChangesW` recursively reports local path changes;
overflow, offline edits, and missed notifications are covered by an immediate
fallback or a 15-minute full reconciliation. Changed files must be stable before
they enter the FIFO upload queue. One upload worker and one download worker run
concurrently, but each direction processes only one file at a time. Remote
creates, updates, and deletions arrive through the persistent change cursor;
full remote lists are reserved for startup/recovery and low-frequency
reconciliation. Empty directories are synchronized in both directions. Uploads
and server-side directory creation require a read/write grant; a read-only grant
can download its covered paths.

Desktop uploads use sequential 8 MiB chunks and resume from the server's flushed
offset after connection, client, or server interruption. Downloads append a
single conditional HTTP byte range to a content-hash-specific partial file and
verify final size and SHA-256 before atomic installation. The configured desktop
single-file limit is 2 TB; compatibility whole-file and Web uploads remain
subject to `max_upload_bytes`. A changed remote content hash discards older
partials for that path, and startup removes partials untouched for seven days.

The client creates `.lazync-client` inside the managed directory for its
ownership marker, per-binding binary sync state, persistent work-queue
snapshot, resumable download partials, and process lock. Windows marks this
internal directory as hidden and repairs the attribute when an existing binding
starts. Do not edit or copy that directory between unrelated managed roots.
The managed-folder field is read-only after binding; use **Open folder** to
open it. Configured file, directory, Glob, and extension filters are applied in
both directions. The **Activity** tab splits into an upper **Work Queue** table
with live byte/percent progress and **Details...** (or double-click), **Retry
now**, **Cancel**, and **Ignore** controls, and a lower event log; the item
details dialog displays the full path, remote SHA-256, complete error text, and
contextual resolution guidance, while cancelled and ignored items stay
suppressed across restarts until the local or remote file version changes.

Local file/directory creates and file modifications, remote file/directory
creates, file-content updates, identity-preserving renames/moves, sibling
conflict copies, and guarded bidirectional deletions are
propagated when connected to a protocol-v2 server (`conditional_file_delete`
and `trash_restore`). A remote file is removed locally only when its content
still matches the last synchronized SHA-256 and the path remains in the current
account's read scope; otherwise the client keeps it and reports a conflict or
permission error. A remotely deleted synchronized directory is removed bottom-up
after moving server files to Web Trash (using sharded tombstones for offline
convergence while preserving any unsynced local drafts). Local deletions wait
roughly 3 seconds to avoid false deletions
during safe-save replacements, verify the managed-root binding marker, pause
for confirmation on large batches (> 1,000 files or > 20% of the synchronized
baseline with at least 10 files), and move unchanged server files to Web Trash
(`/web/trash`) via conditional `DELETE` (`If-Match`). Against an older
protocol-v1 server without those capabilities, local deletions are not sent.
Local file and directory renames/moves pair by `(size, sha256)` via conditional
`POST /api/v1/files/move`, keeping immutable file identities and version history
intact without passing through Web Trash, while simultaneous file edits save a
sibling `<stem> (conflict ...)<ext>` copy so neither revision is lost.

After password login, the server issues a revocable device token. The client
stores it as a generic credential owned by the current Windows user and writes
only a random credential ID, a customizable `device_name`, plus non-secret
account/binding metadata to the
INI. Passwords, device tokens, and session tokens are not written to the INI.
Users can rename their computer or remotely revoke lost/retired devices from
**Settings -> Manage devices...** in the Windows client or `/web/devices` in the
Web UI, and administrators can audit or revoke user devices under **Users**.
A process running as the same Windows user can request the device token, so
Windows account security remains part of the trust boundary.

Legacy bindings with a custom CA bundle still verify with that file and migrate
an available external bundle into the `certificates` directory beside the
user's client INI. New bindings use Windows trust or explicit certificate
review instead. The project `build/` directory is disposable and must not be
used as persistent client configuration storage.

The client restores a short-lived session from this device credential after
launch, session expiry, or a server restart, and retries temporary connection
failures in the background. Closing the main window hides it; explicitly
exiting the process also preserves the binding. Use **Sign out and unlink** to
stop sync, revoke the server device, delete the Windows credential, and mark
the folder inactive. User files are never deleted by unlinking. The same
server/account can safely reactivate the folder later; another identity is
rejected. If server revocation cannot be confirmed, the client reports the
failure and retains the existing local binding instead of partially switching
to an unbound state.

Before binding, the client exposes only the sign-in page. Once bound, the
server URL, username, and managed-folder fields remain selectable for copying
but are read-only. A bound launch opens the **Files** page immediately
while device-session restoration continues in the background. Changing any of
these values requires **Sign out
and unlink** followed by a new sign-in and binding transaction. A password
field is exposed temporarily only when the saved device must be reauthenticated.

The **Start Lazync when Windows starts** option registers the client with
`--minimized`; a custom `--config` path is retained. Only one client instance
runs per Windows user session, and a second launch opens the existing window.

## Windows Explorer Status Badges

The Windows package includes an optional 64-bit Explorer extension. Install it
from the directory containing the built or packaged client:

```powershell
powershell -ExecutionPolicy Bypass -File .\register_shell_overlays.ps1
```

The UAC prompt is expected. Windows requires icon-overlay identifiers to be
registered machine-wide. The script first copies the DLL and three icons to a
hash-versioned directory below `%ProgramFiles%\Lazync\ShellExtension`; Explorer
never loads the extension from a user-writable portable directory. The client
itself does not require administrator privileges.

The badges mean:

- Green check: the current local file metadata matches content previously
  confirmed by the server.
- Blue arrows: the file is waiting for stability checking or is being
  hashed/uploaded.
- Red indicator: the latest upload failed or conflicted.

Changing a synced file removes its green state on the next scan. Stopping or
pausing the sync engine clears all published states rather than leaving stale
success indicators. A crashed publisher expires after its heartbeat stops. The
shared-memory status table publishes up to `131,072` entries, prioritizing error
and active-transfer items before synchronized files on larger trees so memory
stays bounded. Badges are informational and do not affect upload decisions.

Explorer may require sign-out/sign-in after installation or update. Windows
has only 15 overlay slots, including system-reserved slots, so other sync and
source-control products can prevent one or more Lazync handlers from loading.

Unregister the extension before permanently removing Lazync:

```powershell
powershell -ExecutionPolicy Bypass -File .\unregister_shell_overlays.ps1
```

## Health And Authentication Checks

```bash
base=https://sync.example.net

curl --fail "$base/api/v1/health"
curl --fail -H 'Content-Type: application/json' \
  --data '{"username":"alice","password":"YOUR_PASSWORD"}' \
  "$base/api/v1/auth/login"

session_token='SESSION_TOKEN_FROM_LOGIN_RESPONSE'
curl --fail -H "Authorization: Bearer $session_token" \
  "$base/api/v1/session"
```

Open `$base/web/login` and use the same account credentials. Administrators can
open `$base/web/admin/users` to manage users and grants.

## Backup And Disaster Recovery

### Consistent Backup Procedure

Back up the complete `library_path` (both live `files/` and hidden `.lazync/`
metadata: `storage.json`, `users.json`, `index/`, `versions/`, `trash/`,
`tombstones/`, `hashes/`, and `changes/`) together with the private server INI
and TLS material in one consistent point-in-time snapshot:

```text
/srv/lazync/default/files
/srv/lazync/default/.lazync
/etc/lazync/lazync-server.ini
/etc/lazync/tls (when built-in TLS is used)
```

For a filesystem snapshot (ZFS, Btrfs, LVM) take an atomic snapshot of the
volume holding `library_path` and copy `/etc/lazync` alongside it. For a plain
file-copy (`rsync` / `tar`) backup without atomic volume snapshots, stop the
service briefly so live files and `.lazync` metadata reflect the exact same
point in time:

```bash
sudo systemctl stop lazync-server
sudo tar -C / -czf /backup/lazync-$(date -u +%Y%m%dT%H%M%SZ).tar.gz \
  srv/lazync/default etc/lazync
sudo systemctl start lazync-server
```

Keep backup archives mode `0600` on encrypted or access-controlled storage
because `lazync-server.ini` contains `admin_password`. Do not back up `files/`
and `.lazync/` at unrelated times. See [STORAGE.md](docs/STORAGE.md) for the
on-disk consistency boundary.

### Disaster-Recovery Restore Runbook

1. Install the Lazync server binary on the replacement host with `--no-start`
   (for example `sudo ./install.sh --no-start` or `--mode standalone --no-start`).
2. Ensure no `lazync_server` process is running against the target library.
3. Restore `library_path` (`files/` and `.lazync/`, preserving `.lazync/storage.json`
   so `instance_id` remains identical) and `/etc/lazync/lazync-server.ini` (plus
   TLS certificates if used), restoring ownership (`lazync:lazync`) and private
   permissions (`0600` on `lazync-server.ini` and TLS private keys, `0700` on
   `library_path`).
4. Validate configuration and storage metadata before starting:
   ```bash
   sudo -u lazync /opt/lazync/current/lazync_server \
     --config /etc/lazync/lazync-server.ini --check-config
   ```
5. Start the service (`sudo systemctl start lazync-server` or `lazyncctl start`)
   and verify `GET /api/v1/health` reports the expected `instance_id` and
   `storage_schema_version: 2`.

### Client Behavior After Point-In-Time Server Restore (RPO Rollback)

- Because `.lazync/storage.json` and `.lazync/users.json` are preserved, bound
  Windows clients recognize the restored server's `instance_id` and refresh
  their existing device credentials automatically without re-entering passwords
  or unlinking folders.
- If a client had synchronized changes *after* the backup timestamp (so the
  client's saved change cursor sequence is ahead of the restored server's
  change journal), the server responds with `reset_required: true` and the
  earlier cursor sequence. The client detects this backward cursor jump, resets
  its forward-rolled baseline before full snapshot reconciliation, adopts
  unchanged files in place by SHA-256 without re-transferring bytes, re-uploads
  newer post-backup local files to the restored server instead of deleting them,
  and saves post-backup diverged edits as sibling `<stem> (conflict ...)<ext>`
  copies so neither post-backup client work nor restored backup versions are
  lost.

## Production Security Checklist

Verify each item before exposing a deployment on a LAN or WAN:

- [ ] Listener transport: Lazync binds to `127.0.0.1` behind an HTTPS reverse
      proxy (`web_secure_cookie=1`, `trusted_proxies` restricted to the proxy IP)
      or uses built-in HTTPS (`use_https=1`) with OpenSSL 3; `allow_insecure_http`
      is `0`.
- [ ] Router & firewall: Only the external TLS port is forwarded/opened; loopback
      HTTP ports are never exposed directly.
- [ ] File permissions: `lazync-server.ini` and TLS private keys are mode `0600`
      owned by the service account; `library_path` is mode `0700` and written
      exclusively by `lazync_server`.
- [ ] Account hygiene: `admin_password` is a strong random secret, `password_iterations`
      is `>= 600000` in production, regular users have least-privilege directory
      grants rather than `*`, and retired/lost client computers are revoked via
      `/web/devices` or `/web/admin/users`.
- [ ] Proxy & resource limits: Reverse proxy enforces TLS 1.2+, HSTS (once HTTPS
      is verified), `X-Forwarded-For` append, and request body/connection timeouts
      aligned with `max_chunk_bytes` and `max_upload_bytes`.
- [ ] Backups & recovery: Consistent backups include both `files/` and `.lazync/`
      plus `lazync-server.ini`, backup archives are access-restricted, and
      restore + `--check-config` has been rehearsed.

## Account And Password Administration

Use **Users** in the Web UI to create, edit, disable, or delete accounts and to
assign directory grants. `*` grants the entire library; otherwise each grant is
a normalized relative directory and includes its descendants. Read/write must
be enabled for upload, move, delete, or version restore.

The account named by `security.admin_username` is different: the Web UI marks
it as **Server config** and cannot edit, disable, demote, reset, or delete it.
Root changes `admin_username` or `admin_password` in the INI, validates the
configuration, and restarts Lazync. Startup creates the named account when
needed and forces it to be enabled with full read/write access. Changing the
configured username does not automatically delete the former account; remove
that former account through **Users** after the new login is verified.

Changing a password invalidates all current sessions and persistent device
credentials for that user. Disabling or deleting a user does the same
immediately. Lazync prevents disabling, demoting, or deleting the last enabled
administrator and prevents an administrator from deleting the account currently
in use.

Back up `.lazync/users.json` together with the rest of `.lazync`. Do not edit
the file while the service is running and never replace a password hash with a
cleartext value. The cleartext configured administrator password belongs only
in the private server INI; keep backups of that file equally restricted.

## Upgrade From Shared-Token Authentication

Existing `bootstrap_username`/`bootstrap_password` and older
`web_username`/`access_token` keys are accepted as compatibility fallbacks.
Before the next restart, rename the applicable pair to `admin_username` and
`admin_password` and keep the password present. On startup the configured
account is synchronized even when `users.json` already exists. Existing clients
migrate a saved legacy password once by enrolling a device credential, then
delete the password credential.

Never send passwords, device tokens, or session tokens in query parameters,
issue reports, screenshots, shared shell history, or proxy access logs.
