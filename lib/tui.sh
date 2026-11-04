#!/usr/bin/env bash
# macrift — shared UI helpers (rendering, spinners, breadcrumbs)

# Join crumbs with " › " — "${arr[*]}" would join with the first IFS char only
_crumb_join() {
    local out="" c
    for c in "$@"; do
        [[ -n "$out" ]] && out+=" › "
        out+="$c"
    done
    printf '%s' "$out"
}

# Update terminal tab/window title — show path to current menu, not the menu itself
_update_title() {
    local count=${#MACRIFT_CRUMBS[@]}
    if [[ $count -le 1 ]]; then
        printf "\033]0;%s\007" "macrift"
    else
        printf "\033]0;%s\007" "$(_crumb_join "${MACRIFT_CRUMBS[@]:0:count-1}")"
    fi
}

MACRIFT_CRUMBS=()

# Sticky menu cursor positions — read/write via shared file because show_menu
# runs in a command-substitution subshell, so in-memory dicts don't survive.
_menu_pos_get() {
    local wanted="$1" stored position found=0
    if [[ ! -f "$MENU_STATE_FILE" ]]; then
        echo 0
        return
    fi
    while IFS=$'\t' read -r stored position; do
        if [[ "$stored" == "$wanted" && "$position" =~ ^[0-9]+$ ]]; then
            found="$position"
        fi
    done < "$MENU_STATE_FILE"
    printf '%s\n' "$found"
}
_menu_pos_set() {
    local wanted="$1" position="$2" stored old_position
    [[ "$position" =~ ^[0-9]+$ ]] || return 1
    local tmp
    tmp=$(mktemp "${MENU_STATE_FILE}.XXXXXX") || return 1
    {
        if [[ -f "$MENU_STATE_FILE" ]]; then
            while IFS=$'\t' read -r stored old_position; do
                [[ "$stored" == "$wanted" ]] || printf '%s\t%s\n' "$stored" "$old_position"
            done < "$MENU_STATE_FILE"
        fi
        printf '%s\t%s\n' "$wanted" "$position"
    } > "$tmp"
    mv -f "$tmp" "$MENU_STATE_FILE"
}

crumb_push() { MACRIFT_CRUMBS+=("$1"); _update_title; }
crumb_pop() {
    local last=$(( ${#MACRIFT_CRUMBS[@]} - 1 ))
    if [[ $last -ge 0 ]]; then
        unset "MACRIFT_CRUMBS[$last]"
    fi
    _update_title
}

spinner() {
    local pid=$1 msg="${2:-}"
    local frames='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
    local frame_count=${#frames}
    local i=0
    tput civis 2>/dev/null || true
    while kill -0 "$pid" 2>/dev/null; do
        printf '\r  %b%s%b  %s' "$CYAN" "${frames:i%frame_count:1}" "$RESET" "$msg" >&2
        sleep 0.08
        i=$((i + 1))
    done
    printf '\r\033[K' >&2
    tput cnorm 2>/dev/null || true
}

run_with_spinner() {
    local msg="$1"
    shift
    local _rws_log
    _rws_log=$(mktemp)
    "$@" &>"$_rws_log" &
    spinner $! "$msg"
    wait $! 2>/dev/null
    local rc=$?
    if [[ $rc -ne 0 ]]; then
        cat "$_rws_log" >&2
    fi
    rm -f "$_rws_log"
    return $rc
}

# Progress bar — inline redraw
# Usage: show_progress 3 10 "Installing packages..."
#        show_progress 10 10 "Done"  (auto-clears on complete)
show_progress() {
    local current="$1" total="$2" msg="${3:-}"
    [[ $total -eq 0 ]] && return
    local pct=$((current * 100 / total))
    local bar_w=20  # bar width in characters
    local filled=$((pct * bar_w / 100))
    local empty=$((bar_w - filled))

    local bar=""
    local i
    for ((i=0; i<filled; i++)); do bar+="█"; done
    for ((i=0; i<empty; i++)); do bar+="░"; done

    if [[ $current -ge $total ]]; then
        printf '\r  %b%s%b %b%d/%d%b  %s\033[K\n' \
            "$GREEN" "$bar" "$RESET" "$DIM" "$current" "$total" "$RESET" "$msg" >&2
    else
        printf '\r  %b%s%b %b%d/%d%b  %s\033[K' \
            "$CYAN" "$bar" "$RESET" "$DIM" "$current" "$total" "$RESET" "$msg" >&2
    fi
}

# Viewport: adjust vp_top to keep cursor visible
# Uses items[], need_scroll, visible_count, vp_top from caller
# shellcheck disable=SC2154 # The multiselect widget owns these documented caller-local arrays and dimensions.
_adjust_viewport() {
    local cursor="$1" item_count="$2"
    if $need_scroll && [[ $cursor -lt $item_count ]]; then
        if [[ $cursor -lt $vp_top ]]; then
            vp_top=$cursor
            while [[ $vp_top -gt 0 && ( "${items[$((vp_top-1))]}" == "---" || "${items[$((vp_top-1))]}" == "## "* ) ]]; do
                vp_top=$((vp_top - 1))
            done
        fi
        local vp_bottom=$((vp_top + visible_count))
        if [[ $cursor -ge $vp_bottom ]]; then
            vp_top=$((cursor - visible_count + 1))
            [[ $vp_top -lt 0 ]] && vp_top=0
        fi
    fi
}

# Keep the public TUI entry point compatible for plugins sourcing this file.
source "${BASH_SOURCE[0]%/*}/terminal.sh"

# Hints must stay on one physical line for frame-height accounting.
_ui_hint() {
    local text="$1" width=$((${2:-80} - 2))
    [[ $width -lt 1 ]] && width=1
    [[ ${#text} -gt $width ]] && text="${text:0:width-1}…"
    printf '  %b%s%b\033[K\n' "$DIM" "$text" "$RESET" >&2
}

# Frame start — synchronized output begin + cursor reposition
_frame_start() {
    local first_draw="$1" total_lines="$2"
    printf "\033[?2026h" >&2
    if [[ "$first_draw" == true ]]; then
        : # first frame, no reposition
    else
        printf "\033[%dA\r" "$total_lines" >&2
    fi
    printf "\033[K\n" >&2
}

_frame_end() {
    printf "\033[?2026l" >&2
}

# Calculate scroll parameters
# Sets: need_scroll, visible_count, via output
_calc_scroll() {
    local item_count="$1" chrome="$2"
    local term_h
    term_h=$(tput lines 2>/dev/null || echo 24)
    if [[ $item_count -gt $((term_h - chrome)) ]]; then
        local vc=$((term_h - chrome - 3))
        [[ $vc -lt 3 ]] && vc=3
        echo "true $vc"
    else
        echo "false $item_count"
    fi
}

# Read-only information panel. Keep the public name for existing plugins.
show_info_box() {
    local title="$1"
    shift
    local terminal_width
    terminal_width=$(tput cols 2>/dev/null || echo 80)
    local text_width=$((terminal_width - 4))
    [[ $text_width -lt 1 ]] && text_width=1
    [[ ${#title} -gt $text_width ]] && title="${title:0:text_width-1}…"
    printf '\n  %b%s%b\n\n' "${BOLD}${ICE}" "$title" "$RESET" >&2
    local line
    for line in "$@"; do
        # Preserve caller-provided ANSI formatting, as the previous panel did.
        if [[ "$line" != *$'\033'* && ${#line} -gt $text_width ]]; then
            line="${line:0:text_width-1}…"
        fi
        printf '  %s\n' "$line" >&2
    done
    printf '\n' >&2
}

# Widgets share the renderer above and terminal lifecycle in terminal.sh.
source "${BASH_SOURCE[0]%/*}/menu.sh"
source "${BASH_SOURCE[0]%/*}/multiselect.sh"
