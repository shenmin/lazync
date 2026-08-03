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

## Portable Package

The current deliverable is a portable zip, not an installer. A tested Win64
HTTPS package must contain:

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
cacert.pem                 optional managed root bundle override
README or release notes
LICENSE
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
