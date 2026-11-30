#!/usr/bin/env bash
# macrift — file backup/copy utilities

# Create a single backup of a file before overwriting.
# `cp -n` keeps the FIRST backup intact across repeated calls — important for
# multi-step flows (install → reset) where a later run would otherwise clobber
# the original with an already-modified version.
backup_file() {
    local target="$1"
    if [[ -f "$target" ]]; then
        local backup="${target}.bak"
        if cp -n "$target" "$backup" 2>/dev/null; then
            log_info "Backed up to ${backup##*/}"
        fi
    fi
}

# Copy file to target, creating parent dirs; logs the destination
copy_config() {
    local source="$1"
    local target="$2"

    if [[ "$MACRIFT_DRY_RUN" == true ]]; then
        log_info "Dry run — would copy → $target"
        return 0
    fi

    if _recovery copy "$source" "$target" "${3:-}"; then
        log_ok "Copied → $target"
    else
        log_err "Failed to copy: $target"
        return 1
    fi
}
