#!/usr/bin/env bash
# macrift — terminal input and lifecycle (no initialization on source)
# State ownership:
# - _read_event sets MACRIFT_EVENT and MACRIFT_WHEEL for one terminal report.
# - _read_key sets MACRIFT_SCROLL_STEPS and keeps at most one pending key.
# - _ui_start/_ui_end own the descriptor, saved stty state and WINCH handler.
# Call _read_key directly (not in $()) to retain pending input between frames.

# Only wheel presses navigate; clicks and releases are consumed and ignored.
_mouse_wheel_key() {
    local wheel_result=""
    case "$1" in
        '64;'*M) wheel_result=up ;;
        '65;'*M) wheel_result=down ;;
    esac
    if [[ -n "${2:-}" ]]; then
        printf -v "$2" '%s' "$wheel_result"
    else
        printf '%s\n' "$wheel_result"
    fi
}

# Read via one terminal descriptor; tests can supply a pipe/file descriptor.
_ui_read() {
    if [[ -n "${MACRIFT_INPUT_FD:-}" ]]; then
        IFS= read -r -u "$MACRIFT_INPUT_FD" "$@"
    else
        IFS= read -r "$@" < /dev/tty
    fi
}

# Decode one report. Return nonzero on EOF/read failure; timeout options pass
# through to the first read so the wheel batch can poll without blocking.
_read_event() {
    local first="" seq="" report="" byte="" n
    MACRIFT_EVENT=""
    MACRIFT_WHEEL=false
    _ui_read -n1 "${@}" first || return 1
    if [[ "$first" == $'\x1b' ]]; then
        _ui_read -n2 -t 0.05 seq || true
        case "$seq" in
            '[<')
                for ((n=0; n<48; n++)); do
                    _ui_read -n1 -t 0.05 byte || break
                    report+="$byte"
                    [[ "$byte" == M || "$byte" == m ]] && break
                done
                _mouse_wheel_key "$report" MACRIFT_EVENT
                [[ -n "$MACRIFT_EVENT" ]] && MACRIFT_WHEEL=true ;;
            '[A') MACRIFT_EVENT=up ;;
            '[B') MACRIFT_EVENT=down ;;
            '[C') MACRIFT_EVENT=right ;;
            '[D') MACRIFT_EVENT=left ;;
            '') MACRIFT_EVENT=esc ;;
        esac
    elif [[ -z "$first" ]]; then
        MACRIFT_EVENT=enter
    elif [[ "$first" == ' ' ]]; then
        MACRIFT_EVENT=space
    else
        MACRIFT_EVENT="$first"
    fi
    return 0
}

# Coalesce queued wheel events before drawing the next frame. Preserve the next
# keyboard event, so scrolling cannot swallow Enter/Space/Esc. A reversal takes
# precedence over earlier motion in the same burst instead of feeling delayed.
# Optional $1 names the output variable; otherwise print the key for legacy callers.
_read_key() {
    local result="" direction="" n
    MACRIFT_SCROLL_STEPS=1
    if [[ "${MACRIFT_RESIZED:-false}" == true ]]; then
        MACRIFT_RESIZED=false
        if [[ -n "${1:-}" ]]; then
            printf -v "$1" '%s' resize
        else
            echo resize
        fi
        return 0
    fi
    if [[ "${MACRIFT_PENDING_EVENT_READY:-false}" == true ]]; then
        result="$MACRIFT_PENDING_EVENT"
        MACRIFT_PENDING_EVENT_READY=false
    else
        if ! _read_event; then
            if [[ "${MACRIFT_RESIZED:-false}" == true ]]; then
                result=resize
                MACRIFT_RESIZED=false
            else
                return 1
            fi
        else
            result="$MACRIFT_EVENT"
        fi
        if [[ "$MACRIFT_WHEEL" == true ]]; then
            direction="$result"
            for ((n=0; n<63; n++)); do
                _read_event -t 0.001 || break
                if [[ "$MACRIFT_WHEEL" == true ]]; then
                    if [[ "$direction" == "$MACRIFT_EVENT" ]]; then
                        MACRIFT_SCROLL_STEPS=$((MACRIFT_SCROLL_STEPS + 1))
                    else
                        direction="$MACRIFT_EVENT"
                        MACRIFT_SCROLL_STEPS=1
                    fi
                elif [[ -n "$MACRIFT_EVENT" ]]; then
                    MACRIFT_PENDING_EVENT="$MACRIFT_EVENT"
                    MACRIFT_PENDING_EVENT_READY=true
                    break
                fi
            done
            result="$direction"
        fi
    fi
    if [[ -n "${1:-}" ]]; then
        printf -v "$1" '%s' "$result"
    else
        printf '%s\n' "$result"
    fi
}

# Terminal lifecycle is shared by normal UI exits and process cleanup.
_terminal_restore() {
    local saved="${1:-${MACRIFT_UI_STTY:-}}"
    if [[ -n "$saved" ]]; then
        stty "$saved" </dev/tty 2>/dev/null || true
    fi
    printf '\033[?2026l\033[?1000l\033[?1006l\033[?25h\033[0m' >&2
}

_ui_start() {
    [[ -n "${MACRIFT_INPUT_FD:-}" ]] || exec {MACRIFT_INPUT_FD}</dev/tty
    MACRIFT_UI_STTY=$(stty -g < /dev/tty 2>/dev/null) || MACRIFT_UI_STTY=""
    MACRIFT_PREVIOUS_WINCH=$(trap -p WINCH)
    trap 'MACRIFT_RESIZED=true' WINCH
    MACRIFT_RESIZED=false
    stty -echo < /dev/tty 2>/dev/null || true
    printf '\033[?25l\033[?1000h\033[?1006h' >&2
}

_ui_end() {
    _terminal_restore
    if [[ -n "${MACRIFT_INPUT_FD:-}" ]]; then
        exec {MACRIFT_INPUT_FD}<&-
        unset MACRIFT_INPUT_FD
    fi
    trap - WINCH
    [[ -z "${MACRIFT_PREVIOUS_WINCH:-}" ]] || eval "$MACRIFT_PREVIOUS_WINCH"
    MACRIFT_PENDING_EVENT_READY=false
    MACRIFT_RESIZED=false
}

