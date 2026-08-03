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

## Requirements

- Linux with a systemd-based service manager for the supplied unit.
- Free Pascal 3.2.2 or a compatible release to build from source.
- OpenSSL 3 libraries when using built-in TLS. Free Pascal 3.2.2 resolves the
  unversioned `libssl.so` and `libcrypto.so` loader names; on Debian/Ubuntu,
  install `libssl-dev` as well as `openssl`/`libssl3` so those names exist.
- A certificate whose SAN matches the exact DNS name or IP address used by the
  client.

For a public IP that changes, use a DDNS hostname and automate certificate
renewal at the reverse proxy. For LAN access, use split DNS or a router that
supports NAT loopback so clients can keep one certificate-valid hostname.

## Build From Source

```bash
git clone https://github.com/shenmin/lazync.git /tmp/lazync-src
cd /tmp/lazync-src
bash ./scripts/build_linux.sh
```

The script compiles the server from the public source tree. The resulting binary is:

```text
build/linux/server/lazync_server
```

## Filesystem Layout

Recommended layout:

```text
/opt/lazync/lazync_server
/etc/lazync/lazync-server.ini
/etc/lazync/tls/cert.pem
/etc/lazync/tls/key.pem
/srv/lazync/default/
/var/log/lazync/lazync-server.log
```

Create the service account and directories:

```bash
sudo useradd --system --home /var/lib/lazync --shell /usr/sbin/nologin lazync
sudo install -d -o root -g root -m 0755 /opt/lazync
sudo install -d -o root -g lazync -m 0750 /etc/lazync
sudo install -d -o lazync -g lazync -m 0700 /srv/lazync/default
sudo install -d -o lazync -g lazync -m 0750 /var/log/lazync
sudo install -o root -g root -m 0755 \
  build/linux/server/lazync_server /opt/lazync/lazync_server
```

## Generate Configuration

Generate the configuration as root, then make it read-only to the service
account:

```bash
sudo /opt/lazync/lazync_server \
  --write-example-config /etc/lazync/lazync-server.ini
sudo chown root:lazync /etc/lazync/lazync-server.ini
sudo chmod 0640 /etc/lazync/lazync-server.ini
```

The command generates a random persistent `admin_password`. It remains in the
INI and is synchronized to the account database on every service start. Do not
reuse the checked-in example with an empty password.

### Recommended: HTTPS Reverse Proxy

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
the first resource-control layer for a WAN-facing deployment.
Configure HSTS at the proxy after HTTPS is verified; the backend cannot add it
when it sees only loopback HTTP.

Start Lazync and sign in at `https://sync.example.net/web/login` with the
configured administrator. Create the required accounts and directory grants
under **Users**. Do not remove `admin_password`: it is the root-managed recovery
and password-reset source for that account. Lazync stores a corresponding hash
in `<library_path>/.lazync/users.json` for normal login verification.

Account passwords require at least 8 valid UTF-8 characters and at most 512
UTF-8 bytes. Eight ASCII characters meet the minimum.

### Alternative: Built-In HTTPS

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
sudo -u lazync /opt/lazync/lazync_server \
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
sudo -u lazync /opt/lazync/lazync_server \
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

## systemd

Install the hardened unit:

```bash
sudo install -o root -g root -m 0644 \
  packaging/systemd/lazync-server.service \
  /etc/systemd/system/lazync-server.service
sudo systemctl daemon-reload
sudo systemctl enable --now lazync-server
```

If storage or log paths differ from the recommended layout, update both the
configuration and `ReadWritePaths` in the unit.

Inspect startup and requests:

```bash
systemctl status lazync-server
journalctl -u lazync-server -f
```

The application also writes rotating files at configured `log_file` (10 MiB,
five backups).

## Directory-Confined NAS Deployment

If the NAS does not allow changes under `/etc` or systemd, keep the complete
runtime under one private prefix:

```text
PREFIX/
  lazyncctl
  bin/lazync_server
  config/lazync-server.ini
  home/
  library/
  logs/
  pki/
  run/
  tmp/
```

Copy `packaging/standalone/lazyncctl` to `PREFIX/lazyncctl`, make it executable,
and place the binary and configuration at the paths shown above. The controller
keeps all application-generated files under `PREFIX` and detaches the server
from the SSH session:

```bash
chmod 0755 PREFIX/lazyncctl
PREFIX/lazyncctl start
PREFIX/lazyncctl status
PREFIX/lazyncctl restart
PREFIX/lazyncctl stop
```

This layout does not provide automatic startup after a NAS reboot. Use the NAS
task scheduler to run `PREFIX/lazyncctl start` if its scheduler can execute a
script without moving Lazync files outside the prefix.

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
ownership marker, per-binding binary sync state, resumable download partials,
and process lock. Windows marks this internal directory as hidden and repairs
the attribute when an existing binding starts. Do not edit or copy that
directory between unrelated managed roots.
The managed-folder field is read-only after binding; use **Open folder** to
open it. Configured file,
directory, Glob, and extension filters are applied in both directions.

Local file/directory creates and file modifications, plus remote file/directory
creates, file-content updates, and confirmed remote deletions are propagated in
this milestone. A remote file is removed locally only when its content still
matches the last synchronized SHA-256 and the path remains in the current
account's read scope; otherwise the client keeps it and reports a conflict or
permission error. A remotely deleted synchronized directory is removed only
while empty. Local deletion and rename propagation are not active.

After password login, the server issues a revocable device token. The client
stores it as a generic credential owned by the current Windows user and writes
only a random credential ID plus non-secret account/binding metadata to the
INI. Passwords, device tokens, and session tokens are not written to the INI.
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
success indicators. A crashed publisher expires after its heartbeat stops.
Badges are informational and do not affect upload decisions.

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

## Backup And Restore

Back up in one consistent snapshot:

```text
/srv/lazync/default/files
/srv/lazync/default/.lazync
/etc/lazync/lazync-server.ini
/etc/lazync/tls (when built-in TLS is used)
```

For a normal file-copy backup:

```bash
sudo systemctl stop lazync-server
# snapshot or copy the complete library and configuration
sudo systemctl start lazync-server
```

Do not back up `files/` and `.lazync/` at unrelated times. See
[STORAGE.md](docs/STORAGE.md) for the consistency boundary.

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
