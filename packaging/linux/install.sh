#!/usr/bin/env bash

set -euo pipefail
umask 077

package_root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mode="auto"
prefix=""
no_start=0
rollback=0
service_name="lazync-server.service"
service_user="lazync"
service_group="lazync"
system_prefix="/opt/lazync"
system_config="/etc/lazync/lazync-server.ini"
system_library="/srv/lazync/default"
system_log="/var/log/lazync/lazync-server.log"
system_home="/var/lib/lazync"

usage()
{
    cat <<'EOF'
Usage: ./install.sh [options]

Options:
  --mode systemd|standalone  Select the installation mode (default: auto)
  --prefix PATH              Standalone installation root
  --no-start                 Install or switch versions without starting
  --rollback                 Switch current and previous installed versions
  --help                     Show this help

Running as root on a systemd host defaults to systemd mode. Other invocations
default to a standalone installation under ~/.local/share/lazync-server.
EOF
}

fail()
{
    echo "Lazync installation failed: $*" >&2
    exit 1
}

read_build_value()
{
    local key="$1"
    local value

    value="$(sed -n "s/^${key}=//p" "$package_root/BUILD-INFO" | head -n 1)"
    [[ -n "$value" ]] || fail "BUILD-INFO does not contain $key."
    printf '%s\n' "$value"
}

verify_package_payload()
{
    command -v sha256sum >/dev/null 2>&1 || fail "sha256sum is required."
    [[ -f "$package_root/SHA256SUMS" ]] ||
        fail "The package checksum manifest is missing."

    if ! (cd "$package_root" && sha256sum -c SHA256SUMS >/dev/null); then
        fail "The package payload checksum verification failed."
    fi
}

normalize_prefix()
{
    local requested="$1"

    local existing
    local remainder=""

    [[ "$requested" = /* ]] || fail "The installation prefix must be absolute: $requested"
    [[ "/$requested/" != *"/./"* && "/$requested/" != *"/../"* ]] ||
        fail "The installation prefix must not contain . or .. components: $requested"

    # Resolve links in the existing part of the path the same way lazyncctl
    # and uninstall.sh do (pwd -P), without GNU realpath, which BusyBox-based
    # NAS firmware may lack. The missing tail is created later.
    existing="$requested"

    while [[ ! -d "$existing" ]]; do
        remainder="/$(basename -- "$existing")$remainder"
        existing="$(dirname -- "$existing")"
    done

    existing="$(cd -P -- "$existing" && pwd -P)" ||
        fail "Unable to resolve the installation prefix: $requested"
    requested="${existing%/}$remainder"
    [[ -n "$requested" && "$requested" != "/" ]] ||
        fail "The filesystem root cannot be an installation prefix."
    printf '%s\n' "$requested"
}

detect_mode()
{
    if [[ "$mode" != "auto" ]]; then
        return
    fi

    if [[ -n "$prefix" && -f "$prefix/.lazync-install" ]]; then
        mode="$(sed -n 's/^mode=//p' "$prefix/.lazync-install" | head -n 1)"
    elif [[ "$EUID" -eq 0 ]] && command -v systemctl >/dev/null 2>&1 &&
        [[ -d /run/systemd/system ]]; then
        mode="systemd"
    else
        mode="standalone"
    fi
}

validate_mode()
{
    case "$mode" in
        systemd)
            [[ "$EUID" -eq 0 ]] || fail "Systemd installation must run as root."
            command -v systemctl >/dev/null 2>&1 || fail "systemctl is required."

            if [[ -n "$prefix" && "$prefix" != "$system_prefix" ]]; then
                fail "Systemd mode uses the fixed installation root $system_prefix."
            fi

            prefix="$system_prefix"
            ;;
        standalone)
            if [[ -z "$prefix" ]]; then
                prefix="${HOME:?}/.local/share/lazync-server"
            fi

            prefix="$(normalize_prefix "$prefix")"
            ;;
        *)
            fail "Unknown installation mode: $mode"
            ;;
    esac
}

assert_existing_installation()
{
    local installed_mode
    local marker="$prefix/.lazync-install"

    [[ -f "$marker" ]] || fail "No Lazync installation marker exists at $prefix."
    installed_mode="$(sed -n 's/^mode=//p' "$marker" | head -n 1)"
    [[ "$installed_mode" = "$mode" ]] ||
        fail "The existing installation uses mode $installed_mode, not $mode."
}

write_installation_marker()
{
    local marker="$prefix/.lazync-install"
    local marker_temp="$marker.tmp.$$"

    printf 'format=1\nmode=%s\n' "$mode" > "$marker_temp"
    chmod 0644 "$marker_temp"
    mv -f -- "$marker_temp" "$marker"
}

ensure_service_account()
{
    local nologin_shell

    if ! getent group "$service_group" >/dev/null 2>&1; then
        groupadd --system "$service_group"
    fi

    if ! getent passwd "$service_user" >/dev/null 2>&1; then
        if [[ -x /usr/sbin/nologin ]]; then
            nologin_shell="/usr/sbin/nologin"
        elif [[ -x /sbin/nologin ]]; then
            nologin_shell="/sbin/nologin"
        else
            nologin_shell="/bin/false"
        fi

        useradd --system --gid "$service_group" --home-dir "$system_home" \
            --shell "$nologin_shell" "$service_user"
    fi
}

prepare_system_directories()
{
    ensure_service_account
    install -d -o root -g root -m 0755 "$prefix" "$prefix/releases"
    install -d -o root -g "$service_group" -m 0750 \
        "$(dirname "$system_config")"
    # Under umask 077, install -d on /srv/lazync/default would otherwise create
    # the intermediate /srv/lazync parent as 0700 root:root, blocking the
    # unprivileged service account from traversing into its library directory.
    install -d -o "$service_user" -g "$service_group" -m 0750 \
        "$(dirname "$system_library")"
    install -d -o "$service_user" -g "$service_group" -m 0700 \
        "$system_library" "$system_home"
    install -d -o "$service_user" -g "$service_group" -m 0750 \
        "$(dirname "$system_log")"
}

prepare_standalone_directories()
{
    mkdir -p -- "$prefix" "$prefix/releases" "$prefix/config" \
        "$prefix/home" "$prefix/library" "$prefix/logs" "$prefix/run" \
        "$prefix/tmp"
    chmod 0700 "$prefix/config" "$prefix/home" "$prefix/library" \
        "$prefix/run" "$prefix/tmp"
}

install_release_payload()
{
    local existing_hash
    local file_name
    local package_hash
    local package_file
    local release_dir="$1"
    local release_parent="$prefix/releases"
    local release_temp

    [[ ! -L "$release_dir" ]] ||
        fail "Refusing to use a symlink as a release directory: $release_dir"

    if [[ -d "$release_dir" ]]; then
        for file_name in lazync_server BUILD-INFO LICENSE; do
            [[ -f "$release_dir/$file_name" ]] ||
                fail "The existing release is incomplete: $release_dir"

            if [[ "$file_name" = "lazync_server" ]]; then
                package_file="$package_root/bin/$file_name"
            else
                package_file="$package_root/$file_name"
            fi

            existing_hash="$(sha256sum "$release_dir/$file_name" | awk '{print $1}')"
            package_hash="$(sha256sum "$package_file" | awk '{print $1}')"
            [[ "$existing_hash" = "$package_hash" ]] ||
                fail "Version $version is already installed with different content."
        done

        # Releases staged by older installers were left at mode 0700, which
        # the unprivileged service account cannot enter.
        chmod 0755 -- "$release_dir"
        return
    fi

    release_temp="$(mktemp -d "$release_parent/.install.XXXXXX")"

    if ! install -m 0755 "$package_root/bin/lazync_server" \
        "$release_temp/lazync_server" ||
        ! install -m 0644 "$package_root/BUILD-INFO" \
        "$release_temp/BUILD-INFO" ||
        ! install -m 0644 "$package_root/LICENSE" \
        "$release_temp/LICENSE"; then
        rm -rf -- "$release_temp"
        fail "Could not stage the server release."
    fi

    # mktemp -d creates 0700 directories; the service account must be able
    # to enter the release through the current symlink.
    chmod 0755 -- "$release_temp"
    mv -- "$release_temp" "$release_dir"
}

generate_or_validate_config()
{
    local config_file="$1"
    local library_path="$2"
    local log_file="$3"
    local server_bin="$4"

    if [[ ! -f "$config_file" ]]; then
        "$server_bin" --write-example-config "$config_file" \
            --library-path "$library_path" --log-file "$log_file" \
            --reverse-proxy
    fi

    "$server_bin" --config "$config_file" --check-config
}

install_runtime_files()
{
    if [[ "$mode" = "systemd" ]]; then
        install -m 0755 "$package_root/install.sh" "$prefix/install.sh"
        install -m 0755 "$package_root/uninstall.sh" "$prefix/uninstall.sh"
        install -m 0644 "$package_root/systemd/lazync-server.service" \
            "/etc/systemd/system/$service_name"
        chown root:root "$prefix/install.sh" "$prefix/uninstall.sh" \
            "/etc/systemd/system/$service_name"
    else
        install -m 0755 "$package_root/install.sh" "$prefix/install.sh"
        install -m 0755 "$package_root/uninstall.sh" "$prefix/uninstall.sh"
        install -m 0755 "$package_root/lazyncctl" "$prefix/lazyncctl"
    fi
}

stop_server()
{
    if [[ "$mode" = "systemd" ]]; then
        systemctl stop "$service_name"
    elif [[ -x "$prefix/lazyncctl" ]]; then
        "$prefix/lazyncctl" stop
    fi
}

start_server()
{
    local attempt

    if [[ "$mode" = "systemd" ]]; then
        systemctl daemon-reload
        systemctl enable "$service_name" >/dev/null

        if systemctl --quiet is-active "$service_name"; then
            return 0
        fi

        rm -f -- /run/lazync-server/ready
        systemctl start "$service_name"

        for attempt in {1..240}; do
            if [[ -f /run/lazync-server/ready ]]; then
                rm -f -- /run/lazync-server/ready
                return 0
            fi

            if ! systemctl --quiet is-active "$service_name"; then
                systemctl stop "$service_name" >/dev/null 2>&1 || true
                return 1
            fi

            sleep 0.25
        done

        systemctl stop "$service_name" >/dev/null 2>&1 || true
        rm -f -- /run/lazync-server/ready
        return 1
    else
        "$prefix/lazyncctl" start
        "$prefix/lazyncctl" status >/dev/null
    fi
}

set_link()
{
    local link_path="$1"
    local target="$2"

    if [[ -e "$link_path" && ! -L "$link_path" ]]; then
        fail "Refusing to replace a non-symlink path: $link_path"
    fi

    ln -sfn -- "$target" "$link_path"
}

switch_release()
{
    local new_target="$1"
    local old_target=""

    if [[ -L "$prefix/current" ]]; then
        old_target="$(readlink "$prefix/current")"
    fi

    if [[ "$old_target" = "$new_target" ]]; then
        if [[ "$no_start" = "0" ]]; then
            start_server
        fi
        return
    fi

    if [[ "$no_start" = "0" && -n "$old_target" ]]; then
        stop_server
    fi

    if [[ -n "$old_target" ]]; then
        set_link "$prefix/previous" "$old_target"
    fi

    set_link "$prefix/current" "$new_target"

    if [[ "$no_start" = "1" ]]; then
        return
    fi

    if start_server; then
        return
    fi

    if [[ -n "$old_target" ]]; then
        echo "New release failed to start; restoring $old_target." >&2
        set_link "$prefix/current" "$old_target"
        start_server ||
            echo "The previous release also failed to restart; inspect its logs." >&2
    fi

    fail "The new release did not start successfully."
}

rollback_release()
{
    local current_target
    local previous_target

    assert_existing_installation
    [[ -L "$prefix/current" ]] || fail "The current release link is missing."
    [[ -L "$prefix/previous" ]] || fail "No previous release is available."
    current_target="$(readlink "$prefix/current")"
    previous_target="$(readlink "$prefix/previous")"
    [[ -x "$prefix/$previous_target/lazync_server" ]] ||
        fail "The previous release is incomplete: $previous_target"

    if [[ "$no_start" = "0" ]]; then
        stop_server
    fi

    set_link "$prefix/current" "$previous_target"
    set_link "$prefix/previous" "$current_target"

    if [[ "$no_start" = "0" ]] && ! start_server; then
        set_link "$prefix/current" "$current_target"
        set_link "$prefix/previous" "$previous_target"
        start_server || true
        fail "The previous release did not start; the original version was restored."
    fi

    echo "Lazync rolled back to $previous_target."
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
        --no-start)
            no_start=1
            shift
            ;;
        --rollback)
            rollback=1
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

detect_mode
validate_mode

if [[ "$rollback" = "1" ]]; then
    rollback_release
    exit 0
fi

verify_package_payload
[[ -x "$package_root/bin/lazync_server" ]] ||
    fail "The package server binary is missing."
[[ -f "$package_root/BUILD-INFO" ]] || fail "BUILD-INFO is missing."
[[ -f "$package_root/LICENSE" ]] || fail "LICENSE is missing."
version="$(read_build_value version)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$ ]] ||
    fail "Invalid package version: $version"
"$package_root/bin/lazync_server" --version | grep -F -- "$version" \
    >/dev/null || fail "The package binary does not report version $version."

if [[ "$mode" = "systemd" ]]; then
    prepare_system_directories
else
    prepare_standalone_directories
fi

if [[ -f "$prefix/.lazync-install" ]]; then
    assert_existing_installation
fi

release_dir="$prefix/releases/$version"
install_release_payload "$release_dir"

if [[ "$mode" = "systemd" ]]; then
    generate_or_validate_config "$system_config" "$system_library" \
        "$system_log" "$release_dir/lazync_server"
    chown root:"$service_group" "$system_config"
    chmod 0640 "$system_config"
else
    standalone_config="$prefix/config/lazync-server.ini"
    generate_or_validate_config "$standalone_config" "$prefix/library" \
        "$prefix/logs/lazync-server.log" "$release_dir/lazync_server"
    chmod 0600 "$standalone_config"
fi

install_runtime_files
write_installation_marker

if [[ "$mode" = "systemd" ]]; then
    systemctl daemon-reload
fi

switch_release "releases/$version"

echo "Lazync $version is installed in $prefix."

if [[ "$mode" = "systemd" ]]; then
    echo "Configuration: $system_config"
    echo "Library: $system_library"
    echo "Service: systemctl status $service_name"
else
    echo "Configuration: $prefix/config/lazync-server.ini"
    echo "Library: $prefix/library"
    echo "Control: $prefix/lazyncctl {start|stop|restart|status}"
    echo "For boot startup, schedule: $prefix/lazyncctl start"
fi
