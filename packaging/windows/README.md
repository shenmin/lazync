# Windows Client Packaging

## Build

```powershell
.\scripts\build_windows.ps1 -LazarusDir D:\lazarus
```

The build discovers OpenSSL 3 from `OPENSSL_BIN_DIR`, Git for Windows, or the
default OpenSSL-Win64 installation. An explicit directory can be selected with
`-OpenSslBinDir`. The build fails if the matching Win64 DLL pair cannot be found.

Output:

```text
build/windows/client/lazync_client.exe
build/windows/client/lazync-client-logo.png
build/windows/client/lazync-folder.ico
build/windows/client/lazync_overlay.dll
build/windows/client/lazync-overlay-synced.ico
build/windows/client/lazync-overlay-uploading.ico
build/windows/client/lazync-overlay-error.ico
build/windows/client/register_shell_overlays.ps1
build/windows/client/unregister_shell_overlays.ps1
```

## Release Packages

Install Inno Setup 6, then run:

```powershell
.\scripts\package_windows.ps1 -LazarusDir D:\lazarus
```

The command requires a clean Git worktree, runs the Windows build in an isolated
release directory, verifies embedded EXE/DLL version
metadata, copies the exact OpenSSL runtime and license, and produces:

```text
build/release/windows/lazync-client-VERSION-windows-x64-portable.zip
build/release/windows/installer/lazync-client-VERSION-windows-x64-setup.exe
build/release/windows/SHA256SUMS.txt
```

Use `-AllowDirty` only for local development artifacts. `-SkipBuild` reuses the
existing isolated `build/release/windows/work/client` tree and is intended for
packaging-script development, not release publication.

Both packages contain:

```text
lazync_client.exe
lazync-client-logo.png
lazync-folder.ico
libssl-3-x64.dll
libcrypto-3-x64.dll
lazync_overlay.dll
lazync-overlay-synced.ico
lazync-overlay-uploading.ico
lazync-overlay-error.ico
register_shell_overlays.ps1
unregister_shell_overlays.ps1
BUILD-INFO
README.md
README.CN.md
LICENSE
THIRD_PARTY-NOTICES.txt
licenses/OpenSSL.txt
licenses/Synapse.txt
```

The build copies the two OpenSSL DLLs beside `lazync_client.exe`. They must come
from the same trusted OpenSSL 3 Win64 build and must be tested on a clean Windows
machine. Do not rely on DLLs found elsewhere in a developer `PATH`. If they are
absent, HTTPS requests fail with the explicit `tls_runtime_missing` client
error.

The client validates certificate chains and host names. By default it exports
the allowed Windows current-user and local-machine roots to a private OpenSSL
bundle. `cacert.pem` is an optional maintained packaging override. Private
deployments may install their issuing CA in the Windows trusted-root store; if
normal verification still fails, the client uses an explicit certificate
details/fingerprint review and per-binding leaf pin instead of a CA field on
the Login page.

## Settings And Secrets

- Non-secret settings are stored below the platform application-config
  directory in `lazync-client.ini`.
- `lazync_client.exe --config PATH` selects a portable or test configuration.
- `lazync_client.exe --minimized` starts directly in the system tray.
- The password is used for initial sign-in or explicit reauthentication. The
  resulting revocable device token is stored as a per-user generic credential
  in Windows Credential Manager, keyed by a random local credential ID.
  Passwords, device tokens, and session tokens are not written to the INI, and
  a portable/custom INI does not make the credential portable.
- A proxy URL is persisted, but embedded proxy credentials are rejected.
- The optional Windows startup entry always includes `--minimized` and retains
  a custom `--config` path when one is in use.
- A saved device credential enables startup-time session restoration. A
  revoked device requests password reauthentication; permission failures keep
  the binding, and temporary connection failures retry in the background.
- The client is single-instance. Closing the main window hides it; the tray
  **Exit Lazync** command terminates the process but preserves its binding.
  **Sign out and unlink** revokes the device and removes the binding without
  deleting local files.
- Binding state, sync state, download temporary files, and the single-client
  directory lock are stored below the managed directory's `.lazync-client`
  folder. An inactive marker prevents accidental reuse by another identity.

## Explorer Status Badges

An active binding copies `lazync-folder.ico` to a content-versioned internal
name and references it through a hidden/system `desktop.ini`. This prevents
stale Explorer icon-cache entries while showing a Windows folder carrying the
Lazync L. It customizes the base folder artwork and does not consume another
overlay slot. The client removes its owned artwork on unlink while retaining
local files and binding metadata.

Lazync supplies three optional 64-bit Explorer icon-overlay handlers:

- **Synced**: green check; the current local size and modification time match a
  version whose content hash was confirmed by the server.
- **Uploading**: blue sync arrows; the file is new, changed, waiting for its
  stability scan, or being transferred.
- **Error**: red indicator; the latest transfer failed or conflicted and is
  waiting for retry or user attention.

From the built client directory, run:

```powershell
powershell -ExecutionPolicy Bypass -File .\register_shell_overlays.ps1
```

The script requests administrator approval, copies the extension and icons to
a hash-versioned directory below `%ProgramFiles%\Lazync\ShellExtension`, and
performs 64-bit machine-wide COM registration. Keeping the registered DLL in a
protected location prevents an unprivileged process from replacing code that
Explorer loads in-process. Versioned directories also allow an update to be
installed while Explorer still has the previous DLL open.

Machine-wide registration follows Microsoft's
[icon-overlay registration contract](https://learn.microsoft.com/en-us/windows/win32/shell/how-to-register-icon-overlay-handlers).

Remove the registration with:

```powershell
powershell -ExecutionPolicy Bypass -File .\unregister_shell_overlays.ps1
```

Explorer can cache handler registration and icon images. Sign out and back in
after first installation, update, or removal if the visible state does not
change immediately. Do not terminate Explorer automatically from an installer.

Windows supports only 15 icon-overlay slots in total, with some reserved by the
system. OneDrive, source-control clients, and other sync products compete for
the remaining slots, so Windows may decline to load one or more Lazync badges.
Badge availability is presentation only and never controls synchronization.
This limit is part of the documented
[`IShellIconOverlay` behavior](https://learn.microsoft.com/en-us/windows/win32/api/shlobj_core/nn-shlobj_core-ishelliconoverlay).

The extension reads a bounded, read-only snapshot from a session-local shared
memory mapping. It performs no network, JSON, configuration, or database work
inside `explorer.exe`. Status is removed when the sync engine stops and expires
after a crashed client stops updating its heartbeat.

## Installer Lifecycle

The Inno installer is a 64-bit, all-users installation because Explorer overlay
handlers require protected machine-wide COM registration. Explorer integration
is selected by default; a desktop shortcut is optional. The installer waits for
the running client to complete an orderly shutdown before replacing files and
does not terminate Explorer.

To upgrade, run the new installer while the client is running. It asks the
client to exit, replaces the files, and starts the new client again in the
notification area, also in silent mode (`/SILENT`, `/VERYSILENT`). If the
upgrade is cancelled or fails after the client exited, the installer starts the
previous version again. A client that was not running is offered on the
Finished page as before.

Start the installer normally, not from an elevated prompt: it elevates itself
and starts the client as the user who started it. Started elevated, it can only
start an elevated client, which Explorer cannot reach for status icons. The
next upgrade still stops such a client and starts the new one normally.

Upgrade uses a stable `AppId` and preserves the user's application configuration,
managed-folder binding, Windows Credential Manager device token, and local files.
Uninstall removes the Windows startup entry, managed-root artwork, application
files, and Explorer registration. It deliberately preserves account binding and
credentials so reinstall is non-destructive; sign out and unlink before uninstall
when the device credential should also be revoked.

The client registers with the Windows Application Restart API for ordinary OS
restart scenarios. The installer uses internal `--shutdown` and
`--prepare-uninstall` maintenance commands and cancels an upgrade or uninstall
if the active client cannot finish an orderly shutdown; these commands are not
interactive user workflows.

Explorer keeps the overlay DLL loaded until the user signs out, so files under
`%ProgramFiles%\Lazync\ShellExtension` that are still in use are removed at
the next restart. An uninstaller running in a different Windows session than
the client, for example another administrator's Remote Desktop session, cannot
ask that client to exit; the user should exit Lazync before uninstalling.

## Code Signing

Unsigned packages are allowed only as development artifacts and emit an explicit
warning. A signed release supplies all three values:

```powershell
.\scripts\package_windows.ps1 `
  -SignToolPath 'C:\Program Files (x86)\Windows Kits\10\bin\...\signtool.exe' `
  -CertificateThumbprint 'CERTIFICATE_SHA1_THUMBPRINT' `
  -TimestampUrl 'https://YOUR_RFC3161_TIMESTAMP_SERVER'
```

The client and Shell DLL are signed before packaging. The same command is passed
to Inno Setup so both the installer and generated uninstaller are signed, then
PowerShell verifies every resulting Authenticode signature. The signing key must
come from a protected certificate store or hardware-backed provider; never place
a PFX password in the repository or command history.

Automatic updates remain outside the current milestone. Before a public beta,
test clean install, same-version reinstall, upgrade, uninstall, Chinese/English
UI, high DPI, Explorer restart/sign-out behavior, and certificate failure paths
on clean Windows 10 and Windows 11 virtual machines.
