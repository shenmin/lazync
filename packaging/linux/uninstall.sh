#!/usr/bin/env bash

set -euo pipefail

script_root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mode="auto"
prefix=""
purge_data=0
purge_confirmation=""
service_name="lazync-server.service"
service_user="lazync"
service_group="lazync"
system_prefix="/opt/lazync"
system_config_root="/etc/lazync"
system_library_root="/srv/lazync"
system_log_root="/var/log/lazync"
system_home="/var/lib/lazync"
required_confirmation="DELETE-LAZYNC-DATA"

usage()
{
    cat <<'EOF'
Usage: ./uninstall.sh [options]

Options:
  --mode systemd|standalone  Select the installed mode (default: auto)
  --prefix PATH              Standalone installation root
  --purge-data               Also remove configuration, logs, and library data
  --confirm-purge TEXT       Must be DELETE-LAZYNC-DATA with --purge-data
  --help                     Show this help

Without --purge-data, user files, history, account metadata, configuration,
and logs are preserved.
EOF
}

fail()
{
    echo "Lazync uninstallation failed: $*" >&2
    exit 1
}

normalize_existing_prefix()
{
    local requested="$1"

    [[ "$requested" = /* ]] || fail "The installation prefix must be absolute: $requested"
    [[ -d "$requested" ]] || fail "The installation root does not exist: $requested"
    requested="$(cd "$requested" && pwd -P)"
    [[ "$requested" != "/" ]] || fail "The filesystem root cannot be uninstalled."
    printf '%s\n' "$requested"
}

detect_installation()
{
    local marker_mode

    if [[ -z "$prefix" && -f "$script_root/.lazync-install" ]]; then
        prefix="$script_root"
    fi

    if [[ "$mode" = "auto" && -n "$prefix" &&
        -f "$prefix/.lazync-install" ]]; then
        mode="$(sed -n 's/^mode=//p' "$prefix/.lazync-install" | head -n 1)"
    elif [[ "$mode" = "auto" && "$EUID" -eq 0 &&
        -f "$system_prefix/.lazync-install" ]]; then
        mode="systemd"
        prefix="$system_prefix"
    elif [[ "$mode" = "auto" ]]; then
        mode="standalone"

        if [[ -z "$prefix" ]]; then
            prefix="${HOME:?}/.local/share/lazync-server"
        fi
    fi

    case "$mode" in
        systemd)
            [[ "$EUID" -eq 0 ]] || fail "Systemd uninstallation must run as root."

            if [[ -n "$prefix" && "$prefix" != "$system_prefix" ]]; then
                fail "Systemd mode uses the fixed installation root $system_prefix."
            fi

            prefix="$system_prefix"
            ;;
        standalone)
            [[ -n "$prefix" ]] ||
                prefix="${HOME:?}/.local/share/lazync-server"
            prefix="$(normalize_existing_prefix "$prefix")"
            ;;
        *)
            fail "Unknown installation mode: $mode"
            ;;
    esac

    [[ -f "$prefix/.lazync-install" ]] ||
        fail "No Lazync installation marker exists at $prefix."
    marker_mode="$(sed -n 's/^mode=//p' "$prefix/.lazync-install" | head -n 1)"
    [[ "$marker_mode" = "$mode" ]] ||
        fail "The installation marker reports mode $marker_mode, not $mode."
}

remove_runtime_tree()
{
    [[ "$prefix" != "/" && -f "$prefix/.lazync-install" ]] ||
        fail "Runtime removal safety check failed for $prefix."

    rm -rf -- "$prefix/releases" "$prefix/home" "$prefix/run" "$prefix/tmp"
    rm -f -- "$prefix/current" "$prefix/previous" "$prefix/lazyncctl" \
        "$prefix/install.sh" "$prefix/uninstall.sh" \
        "$prefix/.lazync-install"
}

uninstall_systemd()
{
    command -v systemctl >/dev/null 2>&1 || fail "systemctl is required."
    systemctl disable --now "$service_name" >/dev/null 2>&1 || true
    rm -f -- "/etc/systemd/system/$service_name"
    systemctl daemon-reload
    systemctl reset-failed "$service_name" >/dev/null 2>&1 || true
    remove_runtime_tree
    rmdir -- "$prefix" 2>/dev/null || true

    if [[ "$purge_data" = "1" ]]; then
        [[ "$prefix" = "$system_prefix" ]] ||
            fail "System installation root safety check failed."
        rm -rf -- "$system_config_root" "$system_library_root" \
            "$system_log_root" "$system_home" "$system_prefix"

        if getent passwd "$service_user" >/dev/null 2>&1; then
            userdel "$service_user" || true
        fi

        if getent group "$service_group" >/dev/null 2>&1; then
            groupdel "$service_group" 2>/dev/null || true
        fi
    fi
}

uninstall_standalone()
{
    if [[ -x "$prefix/lazyncctl" ]]; then
        "$prefix/lazyncctl" stop
    fi

    if [[ "$purge_data" = "1" ]]; then
        [[ -f "$prefix/.lazync-install" && "$prefix" != "/" ]] ||
            fail "Standalone purge safety check failed for $prefix."
        rm -rf -- "$prefix"
    else
        remove_runtime_tree
        rmdir -- "$prefix" 2>/dev/null || true
    fi
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --mode)
            [[ $# -ge 2 ]] || fail "--mode requires a value."
            mode="$2"
            shift 2
            ;;
        --prefix)
            [[ $# -ge 2 ]] || fail "--prefix requires a value."
            prefix="$2"
            shift 2
            ;;
        --purge-data)
            purge_data=1
            shift
            ;;
        --confirm-purge)
            [[ $# -ge 2 ]] || fail "--confirm-purge requires a value."
            purge_confirmation="$2"
            shift 2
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

if [[ "$purge_data" = "1" &&
    "$purge_confirmation" != "$required_confirmation" ]]; then
    fail "Data purge requires --confirm-purge $required_confirmation."
fi

if [[ "$purge_data" = "0" && -n "$purge_confirmation" ]]; then
    fail "--confirm-purge is valid only with --purge-data."
fi

detect_installation

if [[ "$mode" = "systemd" ]]; then
    uninstall_systemd
else
    uninstall_standalone
fi

echo "Lazync program files were removed."

if [[ "$purge_data" = "1" ]]; then
    echo "Lazync configuration, logs, and library data were purged."
elif [[ "$mode" = "systemd" ]]; then
    echo "Preserved: $system_config_root, $system_library_root, $system_log_root"
else
    echo "Preserved below $prefix: config, library, and logs"
fi
