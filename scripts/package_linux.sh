#!/usr/bin/env bash

set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LAZYNC_RELEASE_ROOT="$root"
source "$root/scripts/lib/release_common.sh"
allow_dirty=0
skip_build=0

usage()
{
    cat <<'EOF'
Usage: bash ./scripts/package_linux.sh [--allow-dirty] [--skip-build]

By default the script requires a clean Git working tree, runs the Linux build,
and produces an x86_64 binary archive.
EOF
}

fail()
{
    echo "Linux packaging failed: $*" >&2
    exit 1
}

assert_build_info_value()
{
    local actual
    local count
    local expected="$2"
    local key="$1"
    local path="$3"

    count="$(grep -c "^${key}=" "$path" || true)"
    [[ "$count" = "1" ]] ||
        fail "BUILD-INFO must contain exactly one $key entry: $path"
    actual="$(sed -n "s/^${key}=//p" "$path")"
    [[ "$actual" = "$expected" ]] ||
        fail "BUILD-INFO $key mismatch: expected $expected, got $actual"
}

reset_release_directory()
{
    local path="$1"
    local allowed_root="$2"

    case "$path" in
        "$allowed_root"/*)
            ;;
        *)
            fail "Refusing to reset a directory outside $allowed_root: $path"
            ;;
    esac

    rm -rf -- "$path"
    mkdir -p -- "$path"
}

verify_elf_abi_compatibility()
{
    local bin_path="$1"
    local dynamic_section
    local highest_glibc="none"
    local max_glibc="${LAZYNC_MAX_GLIBC_VERSION:-2.35}"
    local needed_lib
    local sym_ver

    command -v readelf >/dev/null 2>&1 || return 0
    dynamic_section="$(LC_ALL=C readelf -d "$bin_path")"

    if grep -E '\((RPATH|RUNPATH)\)' <<<"$dynamic_section" >/dev/null; then
        printf '%s\n' "$dynamic_section" >&2
        fail "The server binary contains an embedded RPATH or RUNPATH."
    fi

    while IFS= read -r needed_lib; do
        [[ -n "$needed_lib" ]] || continue
        case "$needed_lib" in
            libc.so.6|libpthread.so.0|libdl.so.2|librt.so.1|libm.so.6|ld-linux-x86-64.so.2)
                ;;
            *)
                fail "Unexpected shared library dependency in server binary: $needed_lib"
                ;;
        esac
    done < <(sed -n 's/.*(NEEDED).*\[\(.*\)\].*/\1/p' <<<"$dynamic_section")

    while IFS= read -r sym_ver; do
        [[ -n "$sym_ver" ]] || continue
        if [[ "$highest_glibc" = "none" ]] ||
            [[ "$(printf '%s\n%s\n' "$highest_glibc" "$sym_ver" | sort -V | tail -n 1)" = "$sym_ver" ]]; then
            highest_glibc="$sym_ver"
        fi
    done < <(LC_ALL=C readelf --version-info "$bin_path" 2>/dev/null |
        grep -oE 'GLIBC_[0-9]+(\.[0-9]+)+' |
        sed 's/^GLIBC_//' |
        sort -u)

    if [[ "$highest_glibc" != "none" ]] &&
        [[ "$(printf '%s\n%s\n' "$max_glibc" "$highest_glibc" | sort -V | tail -n 1)" != "$max_glibc" ]]; then
        fail "Server binary requires GLIBC_$highest_glibc, exceeding baseline GLIBC_$max_glibc."
    fi

    echo "ELF ABI compatibility check OK (max GLIBC requirement: $highest_glibc, ceiling: $max_glibc)"
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --allow-dirty)
            allow_dirty=1
            shift
            ;;
        --skip-build)
            skip_build=1
            shift
            ;;
        --help|-h)
            usage
            exit 0
            ;;
        *)
            fail "Unknown option: $1"
            ;;
    esac
done

case "$(uname -m)" in
    x86_64|amd64)
        ;;
    *)
        fail "The current release target is Linux x86_64."
        ;;
esac

for command_name in sha256sum tar gzip ldd; do
    command -v "$command_name" >/dev/null 2>&1 ||
        fail "$command_name is required."
done

server_bin="$root/build/linux/server/lazync_server"
build_info="$root/build/linux/generated/BUILD-INFO"

# A reused build keeps the date it was built with, so its version still
# matches; a new build uses one date for the whole package.
if [[ "$skip_build" == "1" && -f "$build_info" ]] &&
    built_date="$(sed -n 's/^build_date=//p' "$build_info")" &&
    [[ -n "$built_date" ]]; then
    export LAZYNC_BUILD_DATE="$built_date"
fi

if [[ "$allow_dirty" == "1" ]]; then
    lazync_read_release_info 0
else
    lazync_read_release_info 1
fi

if [[ "$skip_build" == "0" ]]; then
    LAZYNC_BUILD_DATE="$LAZYNC_RELEASE_BUILD_DATE" \
        bash "$root/scripts/build_linux.sh"
fi

[[ -x "$server_bin" ]] || fail "Server binary is missing: $server_bin"
[[ -f "$build_info" ]] || fail "Build metadata is missing: $build_info"
if [[ "$LAZYNC_RELEASE_DIRTY" = "1" ]]; then
    expected_dirty="true"
else
    expected_dirty="false"
fi
assert_build_info_value version "$LAZYNC_RELEASE_VERSION" "$build_info"
assert_build_info_value build_date "$LAZYNC_RELEASE_BUILD_DATE" "$build_info"
assert_build_info_value commit "$LAZYNC_RELEASE_COMMIT" "$build_info"
assert_build_info_value dirty "$expected_dirty" "$build_info"
assert_build_info_value platform "linux-x86_64" "$build_info"
"$server_bin" --version | grep -F -- "$LAZYNC_RELEASE_VERSION" >/dev/null ||
    fail "The server binary does not report the package version."

if ldd "$server_bin" 2>&1 | grep -F 'not found' >/dev/null; then
    ldd "$server_bin" >&2
    fail "The server binary has unresolved shared libraries."
fi
verify_elf_abi_compatibility "$server_bin"

release_root="$root/build/release/linux"
work_root="$release_root/work"
package_name="lazync-server-$LAZYNC_RELEASE_VERSION-linux-x86_64"
package_root="$work_root/$package_name"
archive_path="$release_root/$package_name.tar.gz"
checksum_path="$release_root/SHA256SUMS.txt"
mkdir -p -- "$release_root"
reset_release_directory "$work_root" "$release_root"
mkdir -p -- "$package_root/bin" "$package_root/systemd"

install -m 0755 "$server_bin" "$package_root/bin/lazync_server"
install -m 0755 "$root/packaging/linux/install.sh" "$package_root/install.sh"
install -m 0755 "$root/packaging/linux/uninstall.sh" \
    "$package_root/uninstall.sh"
install -m 0755 "$root/packaging/standalone/lazyncctl" \
    "$package_root/lazyncctl"
install -m 0644 "$root/packaging/systemd/lazync-server.service" \
    "$package_root/systemd/lazync-server.service"
install -m 0644 "$build_info" "$package_root/BUILD-INFO"
install -m 0644 "$root/LICENSE" "$package_root/LICENSE"
# The public source tree keeps the deployment guide at its root.
docs_dir="$root/docs"
deployment_doc="$docs_dir/DEPLOYMENT.md"
[[ -f "$deployment_doc" ]] || deployment_doc="$root/DEPLOYMENT.md"
install -m 0644 "$deployment_doc" "$package_root/DEPLOYMENT.md"
install -m 0644 "$root/packaging/linux/README.md" "$package_root/README.md"

(
    cd "$package_root"
    find . -type f ! -name SHA256SUMS -print0 |
        sort -z |
        xargs -0 sha256sum > SHA256SUMS
)

# Dated pre-release versions give each build its own name, so remove the
# archives of earlier builds instead of letting them accumulate beside it.
rm -f -- "$release_root"/lazync-server-*-linux-x86_64.tar.gz
tar -C "$work_root" -cf - "$package_name" | gzip -n > "$archive_path"
archive_hash="$(sha256sum "$archive_path" | awk '{print $1}')"
printf '%s  %s\n' "$archive_hash" "$(basename "$archive_path")" > \
    "$checksum_path"

echo "Linux release package completed."
echo "Version: $LAZYNC_RELEASE_VERSION ($LAZYNC_RELEASE_SHORT_COMMIT)"
echo "Archive: $archive_path"
echo "Checksums: $checksum_path"

if [[ "$LAZYNC_RELEASE_DIRTY" == "1" ]]; then
    echo "WARNING: This archive was built from a dirty working tree." >&2
fi
