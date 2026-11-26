# Linux Server Packaging

`scripts/package_linux.sh` builds the x86_64 server archive. The archive is a
binary deliverable: target hosts do not need Lazarus, Free Pascal, source code,
or test programs.

The package provides two installation modes:

- `sudo ./install.sh` installs the fixed hardened systemd layout.
- `./install.sh --mode standalone --prefix /absolute/path` confines every
  application-owned path to one NAS directory.

Both modes keep immutable version directories behind `current` and `previous`
links, verify every packaged payload before changing the host, wait for the
server's native readiness marker, preserve configuration and library data on
normal uninstall, and require the literal
`DELETE-LAZYNC-DATA` confirmation for a purge.

CI release candidates use Ubuntu 22.04 as their glibc baseline. Build on an
older compatible distribution when targeting NAS firmware with glibc older
than 2.35.

Release archives are tested before publication for install, readiness, health
metadata, graceful stop, uninstall/reinstall, rollback, purge, and the systemd
installation mode.

See `DEPLOYMENT.md` for operator commands and TLS configuration.
