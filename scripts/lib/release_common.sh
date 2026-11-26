#!/usr/bin/env bash

set -euo pipefail

# A pre-release VERSION such as 0.1.0-dev builds as 0.1.0-dev.YYYYMMDD with
# the UTC build date, so development builds can be told apart; a release
# version is used unchanged. LAZYNC_BUILD_DATE, set by the packaging script,
# keeps one date for a whole package.
lazync_read_release_info()
{
    local build_metadata
    local prerelease
    local require_clean="${1:-0}"
    local status
    local version_file="$LAZYNC_RELEASE_ROOT/VERSION"

    [[ -f "$version_file" ]] || {
        echo "Release version file is missing: $version_file" >&2
        return 1
    }

    IFS= read -r LAZYNC_RELEASE_BASE_VERSION < "$version_file"
    LAZYNC_RELEASE_BASE_VERSION="${LAZYNC_RELEASE_BASE_VERSION%$'\r'}"

    if [[ ! "$LAZYNC_RELEASE_BASE_VERSION" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-([0-9A-Za-z.-]+))?(\+([0-9A-Za-z.-]+))?$ ]]; then
        echo "VERSION is not a supported semantic version: $LAZYNC_RELEASE_BASE_VERSION" >&2
        return 1
    fi

    LAZYNC_RELEASE_MAJOR="${BASH_REMATCH[1]}"
    LAZYNC_RELEASE_MINOR="${BASH_REMATCH[2]}"
    LAZYNC_RELEASE_PATCH="${BASH_REMATCH[3]}"
    prerelease="${BASH_REMATCH[5]}"
    build_metadata="${BASH_REMATCH[7]}"
    LAZYNC_RELEASE_BUILD_DATE="${LAZYNC_BUILD_DATE:-$(date -u +%Y%m%d)}"

    if [[ ! "$LAZYNC_RELEASE_BUILD_DATE" =~ ^[0-9]{8}$ ]] ||
        ! date -u -d "$LAZYNC_RELEASE_BUILD_DATE" >/dev/null 2>&1; then
        echo "The build date must be a valid YYYYMMDD date: $LAZYNC_RELEASE_BUILD_DATE" >&2
        return 1
    fi

    LAZYNC_RELEASE_VERSION="$LAZYNC_RELEASE_BASE_VERSION"

    if [[ -n "$prerelease" ]]; then
        LAZYNC_RELEASE_VERSION="$LAZYNC_RELEASE_MAJOR.$LAZYNC_RELEASE_MINOR.$LAZYNC_RELEASE_PATCH-$prerelease.$LAZYNC_RELEASE_BUILD_DATE"

        if [[ -n "$build_metadata" ]]; then
            LAZYNC_RELEASE_VERSION="$LAZYNC_RELEASE_VERSION+$build_metadata"
        fi
    fi

    LAZYNC_RELEASE_NUMERIC_VERSION="$LAZYNC_RELEASE_MAJOR.$LAZYNC_RELEASE_MINOR.$LAZYNC_RELEASE_PATCH.0"

    if [[ "$(git -C "$LAZYNC_RELEASE_ROOT" rev-parse --is-inside-work-tree 2>/dev/null || true)" == "true" ]]; then
        LAZYNC_RELEASE_HAS_WORK_TREE=1
    else
        LAZYNC_RELEASE_HAS_WORK_TREE=0
    fi

    if [[ "$LAZYNC_RELEASE_HAS_WORK_TREE" == "1" ]] &&
        LAZYNC_RELEASE_COMMIT="$(git -C "$LAZYNC_RELEASE_ROOT" rev-parse --verify HEAD 2>/dev/null)" &&
        [[ "$LAZYNC_RELEASE_COMMIT" =~ ^[0-9a-fA-F]{40}$ ]]; then
        LAZYNC_RELEASE_COMMIT="${LAZYNC_RELEASE_COMMIT,,}"
        LAZYNC_RELEASE_SHORT_COMMIT="${LAZYNC_RELEASE_COMMIT:0:12}"
    else
        LAZYNC_RELEASE_COMMIT="unknown"
        LAZYNC_RELEASE_SHORT_COMMIT="unknown"
    fi

    if [[ "$LAZYNC_RELEASE_HAS_WORK_TREE" == "1" ]]; then
        status="$(git -C "$LAZYNC_RELEASE_ROOT" status --porcelain --untracked-files=normal)"

        if [[ -n "$status" ]]; then
            LAZYNC_RELEASE_DIRTY=1
        else
            LAZYNC_RELEASE_DIRTY=0
        fi
    else
        LAZYNC_RELEASE_DIRTY=0
    fi

    if [[ "$require_clean" == "1" &&
        ("$LAZYNC_RELEASE_HAS_WORK_TREE" != "1" || "$LAZYNC_RELEASE_DIRTY" == "1") ]]; then
        echo "A release package requires a clean Git working tree with a verifiable commit." >&2
        return 1
    fi
}

lazync_write_pascal_version_include()
{
    local dirty_text="false"
    local output_path="$1"
    local temp_path="$output_path.tmp.$$"

    if [[ "$LAZYNC_RELEASE_DIRTY" == "1" ]]; then
        dirty_text="true"
    fi

    mkdir -p -- "$(dirname "$output_path")"
    printf "    nc_version_text = '%s';\n" "$LAZYNC_RELEASE_VERSION" > "$temp_path"
    printf "    nc_build_commit = '%s';\n" "$LAZYNC_RELEASE_COMMIT" >> "$temp_path"
    printf "    nc_build_dirty = %s;\n" "$dirty_text" >> "$temp_path"
    mv -f -- "$temp_path" "$output_path"
}

lazync_write_build_info()
{
    local output_path="$1"
    local platform="$2"
    local dirty_text="false"
    local temp_path="$output_path.tmp.$$"

    if [[ "$LAZYNC_RELEASE_DIRTY" == "1" ]]; then
        dirty_text="true"
    fi

    mkdir -p -- "$(dirname "$output_path")"
    printf 'version=%s\n' "$LAZYNC_RELEASE_VERSION" > "$temp_path"
    printf 'build_date=%s\n' "$LAZYNC_RELEASE_BUILD_DATE" >> "$temp_path"
    printf 'commit=%s\n' "$LAZYNC_RELEASE_COMMIT" >> "$temp_path"
    printf 'dirty=%s\n' "$dirty_text" >> "$temp_path"
    printf 'platform=%s\n' "$platform" >> "$temp_path"
    mv -f -- "$temp_path" "$output_path"
}
