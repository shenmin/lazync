#!/usr/bin/env bash

set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LAZYNC_RELEASE_ROOT="$root"
source "$root/scripts/lib/release_common.sh"
fpc_bin="${FPC:-fpc}"
build_root="$root/build/linux"
build_server="$build_root/server"
build_units="$build_server/units"
build_generated="$build_root/generated"

command -v "$fpc_bin" >/dev/null 2>&1 || {
    echo "FPC compiler not found: $fpc_bin" >&2
    exit 1
}

# Version metadata comes from VERSION and the Git commit, as in official
# releases; scripts/package_linux.sh checks it before packaging.
lazync_read_release_info 0
lazync_write_pascal_version_include "$build_generated/nc_build_version.inc"
lazync_write_build_info "$build_generated/BUILD-INFO" "linux-x86_64"

mkdir -p "$build_units"

"$fpc_bin" -B -O2 -Xs -dNC_RELEASE_BUILD "-Fi$build_generated" \
    "-Fu$root/shared/src" "-Fu$root/server/src" \
    "-FU$build_units" "-FE$build_server" \
    "$root/server/lazync_server.lpr"

echo "Linux server build completed: $build_server/lazync_server"
echo "Version: $LAZYNC_RELEASE_VERSION ($LAZYNC_RELEASE_SHORT_COMMIT)"
