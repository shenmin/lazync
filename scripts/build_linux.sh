#!/usr/bin/env bash

set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fpc_bin="${FPC:-fpc}"
build_server="$root/build/linux/server"
build_units="$build_server/units"

command -v "$fpc_bin" >/dev/null 2>&1 || {
    echo "FPC compiler not found: $fpc_bin" >&2
    exit 1
}

mkdir -p "$build_units"

"$fpc_bin" -B \
    "-Fu$root/shared/src" "-Fu$root/server/src" \
    "-FU$build_units" "-FE$build_server" \
    "$root/server/lazync_server.lpr"

echo "Linux server build completed: $build_server/lazync_server"
