#!/usr/bin/env bash
# macrift — multiple-choice widget and installed-package view
# Multiselect

# Inputs: selectable list size and installed-list size.
# Output: terminal width, label width, scrolling flag, visible rows, whether
# either view needs indicators, and frame height. Selection is never modified.
_multiselect_geometry() {
    local item_count="$1" installed_count="$2"
    local terminal_width label_width scroll_info scrolling visible indicators frame_height
    terminal_width=$(tput cols 2>/dev/null || echo 80)
    label_width=$((terminal_width - 10))
    [[ $label_width -gt 64 ]] && label_width=64
    [[ $label_width -lt 8 ]] && label_width=8
    scroll_info=$(_calc_scroll "$item_count" 7)
    scrolling=${scroll_info%% *}
    visible=${scroll_info##* }
    indicators=$scrolling
    [[ $installed_count -gt $visible ]] && indicators=true
    frame_height=$((visible + 7))
    $indicators && frame_height=$((frame_height + 1))
    printf '%s %s %s %s %s %s\n' \
        "$terminal_width" "$label_width" "$scrolling" "$visible" "$indicators" "$frame_height"
}

# Public widget: print the original strings for confirmed selections, one per
# line; print nothing on cancel. MULTISELECT_OPTIONAL contains original indices.
# Drawing helpers share local geometry and view state through Bash dynamic scope.
show_multiselect() {
    local title="$1"
    shift
    local items=("$@")
    local count=${#items[@]}
    local cursor=0
    declare -a selected
    local i
    # MULTISELECT_OPTIONAL — caller sets to space-padded indices (" 3 5 7 ")
    # that should be unchecked by default. Reset after show_multiselect returns.
    local opt_set=" ${MULTISELECT_OPTIONAL:-} "
    for ((i=0; i<count; i++)); do
        if [[ "${items[$i]}" == "---" || "${items[$i]}" == "## "* ]]; then
            selected[i]="-"
        elif [[ "$opt_set" == *" $i "* ]]; then
            selected[i]="0"
        else
            selected[i]="1"
        fi
    done
    MULTISELECT_OPTIONAL=""
    # Drop decorative gaps after interpreting original optional-item indices.
    # Keep headings: combined bundle lists still need category context.
    local -a compact_items=() compact_selected=()
    for ((i=0; i<count; i++)); do
        [[ "${items[$i]}" == "---" ]] && continue
        compact_items+=("${items[$i]}")
        compact_selected+=("${selected[$i]}")
    done
    items=("${compact_items[@]}")
    selected=("${compact_selected[@]}")
    count=${#items[@]}
    (( count > 0 )) || return 0

    while [[ $cursor -lt $count && ( "${items[$cursor]}" == "---" || "${items[$cursor]}" == "## "* ) ]]; do
        cursor=$((cursor + 1))
    done

    # View mode: when MULTISELECT_INSTALLED is set, right arrow toggles a
    # read-only list of already-installed packages in the same window
    local view_raw="${MULTISELECT_INSTALLED:-}"
    MULTISELECT_INSTALLED=""
    local view_items=()
    if [[ -n "$view_raw" ]]; then
        while IFS= read -r vl; do
            [[ -z "$vl" ]] && continue
            view_items+=("$vl")
        done <<< "$view_raw"
    fi
    local view_count=${#view_items[@]}
    local view_available=false
    [[ $view_count -gt 0 ]] && view_available=true
    local view_mode=false
    local view_cursor=0
    local view_vp_top=0

    local term_w text_width need_scroll visible_count any_scroll redraw_lines
    local R="${RESET}" BAR="${BOLD}${CYAN}▌${RESET}"
    _ms_blank() {
        printf '\033[K\n' >&2
    }
    _ms_text() {
        local text="$1"
        [[ ${#text} -gt $text_width ]] && text="${text:0:text_width-1}…"
        printf '      %b%s%b\033[K\n' "$DIM" "$text" "$R" >&2
    }
    _ms_heading() {
        local text="$title"
        $view_mode && text="Installed · $view_count"
        [[ ${#text} -gt $text_width ]] && text="${text:0:text_width-1}…"
        printf '  %b%s%b\033[K\n' "${BOLD}${ICE}" "$text" "$R" >&2
    }
    _ms_row() {
        local text="$1" marker="$2" tone="$3" active="$4" lead="    "
        [[ "$active" == true ]] && lead=" $BAR  "
        [[ ${#text} -gt $text_width ]] && text="${text:0:text_width-1}…"
        printf '%b%b%s%b %s\033[K\n' "$lead" "$tone" "$marker" "$R" "$text" >&2
    }

    # Both views use the same geometry so switching views keeps frame height stable.
    read -r term_w text_width need_scroll visible_count any_scroll redraw_lines \
        < <(_multiselect_geometry "$count" "$view_count")
    local vp_top=0

    local first_draw=true
    _ui_start

    while true; do
        if $view_mode; then
            # ── View mode: read-only list of already-installed packages ──
            # Reuse picker's visible_count budget so total height stays constant
            local v_show=$view_count
            local v_scroll=false
            if [[ $view_count -gt $visible_count ]]; then
                v_show=$visible_count
                v_scroll=true
            fi
            if $v_scroll; then
                if [[ $view_cursor -lt $view_vp_top ]]; then
                    view_vp_top=$view_cursor
                fi
                local vbot=$((view_vp_top + v_show))
                if [[ $view_cursor -ge $vbot ]]; then
                    view_vp_top=$((view_cursor - v_show + 1))
                    [[ $view_vp_top -lt 0 ]] && view_vp_top=0
                fi
            fi

            _frame_start "$first_draw" "$redraw_lines"
            first_draw=false

            _ms_heading
            $any_scroll || _ms_blank

            # Reserve indicator slot if either mode needs scrolling
            if $any_scroll; then
                if $v_scroll && [[ $view_vp_top -gt 0 ]]; then
                    _ms_text "▲ ···"
                else
                    _ms_blank
                fi
            fi

            local rendered=0
            for ((i=0; i<view_count; i++)); do
                if $v_scroll && [[ $i -lt $view_vp_top || $rendered -ge $v_show ]]; then
                    continue
                fi
                local active=false
                [[ $i -eq $view_cursor ]] && active=true
                _ms_row "${view_items[$i]%%~*}" "✓" "$GREEN" "$active"
                rendered=$((rendered + 1))
            done
            # Pad to picker's visible_count
            while [[ $rendered -lt $visible_count ]]; do
                _ms_blank
                rendered=$((rendered + 1))
            done

            if $any_scroll; then
                if $v_scroll && [[ $((view_vp_top + v_show)) -lt $view_count ]]; then
                    _ms_text "▼ ···"
                else
                    _ms_blank
                fi
            fi

            # Mirror picker's bottom chrome height — keep it empty since
            # navigation is conveyed by the hint line below
            _ms_blank
            _ms_blank

            _ui_hint "↑↓ scroll  ← back" "$term_w"
            printf '\033[K\n' >&2
            _frame_end

            local key
            if ! _read_key key; then
                _ui_end
                return 1
            fi
            case "$key" in
                resize)
                    read -r term_w text_width need_scroll visible_count any_scroll redraw_lines \
                        < <(_multiselect_geometry "$count" "$view_count")
                    vp_top=0
                    view_vp_top=0
                    first_draw=true
                    clear >&2
                    ;;
                up|k)
                    [[ $view_cursor -gt 0 ]] && view_cursor=$((view_cursor - ${MACRIFT_SCROLL_STEPS:-1}))
                    [[ $view_cursor -lt 0 ]] && view_cursor=0
                    ;;
                down|j)
                    [[ $view_cursor -lt $((view_count - 1)) ]] && view_cursor=$((view_cursor + ${MACRIFT_SCROLL_STEPS:-1}))
                    [[ $view_cursor -ge $view_count ]] && view_cursor=$((view_count - 1))
                    ;;
                left|esc|i|I|enter)
                    # Return from the read-only installed view to package selection.
                    view_mode=false
                    ;;
            esac
            continue
        fi

        _adjust_viewport "$cursor" "$count"

        _frame_start "$first_draw" "$redraw_lines"
        first_draw=false

        _ms_heading
        # The scroll-up slot below doubles as the top gap when scrolling
        $any_scroll || _ms_blank

        # Scroll-up
        if $any_scroll; then
            if $need_scroll && [[ $vp_top -gt 0 ]]; then
                _ms_text "▲ ···"
            else
                _ms_blank
            fi
        fi

        # Items
        local rendered=0
        for ((i=0; i<count; i++)); do
            if $need_scroll && [[ $i -lt $vp_top || $rendered -ge $visible_count ]]; then
                continue
            fi
            if [[ "${items[$i]}" == "---" ]]; then
                _ms_blank
                rendered=$((rendered + 1))
                continue
            fi

            if [[ "${items[$i]}" == "## "* ]]; then
                # Section heading: dim, flush with its items (mirrors show_menu)
                _ms_text "${items[$i]#\#\# }"
                rendered=$((rendered + 1))
                continue
            fi

            local mlabel="${items[$i]%%~*}" mnote=""
            [[ "${items[$i]}" == *'~'* ]] && mnote="${items[$i]#*~}"
            local marker="○" tone="$DIM" active=false
            [[ "${selected[i]}" == 1 ]] && { marker="●"; tone="$CYAN"; }
            [[ $i -eq $cursor ]] && active=true
            _ms_row "$mlabel" "$marker" "$tone" "$active"
            # One reserved detail row follows the cursor, keeping frame height fixed.
            $active && _ms_text "$mnote"
            rendered=$((rendered + 1))
        done

        # Scroll-down
        if $any_scroll; then
            if $need_scroll && [[ $((vp_top + visible_count)) -lt $count ]]; then
                _ms_text "▼ ···"
            else
                _ms_blank
            fi
        fi

        # The inline detail row replaces the old bottom border.
        _ms_blank

        if [[ -n "${MULTISELECT_HINT:-}" ]]; then
            # Backwards-compat: caller-supplied hint stays single-line, blank pad
            _ui_hint "$MULTISELECT_HINT" "$term_w"
            printf '\033[K\n' >&2
        else
            _ui_hint "↑↓ move  space toggle  a all" "$term_w"
            local selected_count=0
            for i in "${selected[@]}"; do
                if [[ "$i" == 1 ]]; then
                    selected_count=$((selected_count + 1))
                fi
            done
            local hint2="Selected: $selected_count · ← cancel · ↵ review"
            $view_available && hint2+=" · i installed ($view_count)"
            _ui_hint "$hint2" "$term_w"
        fi
        _frame_end

        # Input
        local key
        if ! _read_key key; then
            _ui_end
            return 1
        fi
        case "$key" in
            resize)
                read -r term_w text_width need_scroll visible_count any_scroll redraw_lines \
                    < <(_multiselect_geometry "$count" "$view_count")
                vp_top=0
                view_vp_top=0
                first_draw=true
                clear >&2
                ;;
            up|k)
                if [[ $cursor -gt 0 ]]; then
                    cursor=$((cursor - ${MACRIFT_SCROLL_STEPS:-1}))
                    [[ $cursor -lt 0 ]] && cursor=0
                    while [[ $cursor -gt 0 && ( "${items[$cursor]}" == "---" || "${items[$cursor]}" == "## "* ) ]]; do
                        cursor=$((cursor - 1))
                    done
                    # bounce off a leading header/separator onto the first selectable
                    while [[ $cursor -lt $count && ( "${items[$cursor]}" == "---" || "${items[$cursor]}" == "## "* ) ]]; do
                        cursor=$((cursor + 1))
                    done
                fi
                ;;
            down|j)
                if [[ $cursor -lt $((count - 1)) ]]; then
                    cursor=$((cursor + ${MACRIFT_SCROLL_STEPS:-1}))
                    [[ $cursor -ge $count ]] && cursor=$((count - 1))
                    while [[ $cursor -lt $count && ( "${items[$cursor]}" == "---" || "${items[$cursor]}" == "## "* ) ]]; do
                        cursor=$((cursor + 1))
                    done
                    # ran off the end (trailing headers) — walk back to a selectable
                    if [[ $cursor -ge $count ]]; then
                        cursor=$((count - 1))
                        while [[ $cursor -gt 0 && ( "${items[$cursor]}" == "---" || "${items[$cursor]}" == "## "* ) ]]; do
                            cursor=$((cursor - 1))
                        done
                    fi
                fi
                ;;
            left|esc)
                _ui_end
                return 0
                ;;
            space|right)
                # → toggles too — matches the "right = act on this row" habit
                # from show_menu instead of silently doing nothing
                if [[ $cursor -lt $count ]]; then
                    if [[ "${selected[cursor]}" == "1" ]]; then
                        selected[cursor]="0"
                    else
                        selected[cursor]="1"
                    fi
                fi
                ;;
            i|I)
                if $view_available; then
                    view_mode=true
                    view_cursor=0
                fi
                ;;
            a|A)
                local all_on=true
                for ((i=0; i<count; i++)); do
                    [[ "${items[$i]}" == "---" || "${items[$i]}" == "## "* ]] && continue
                    [[ "${selected[$i]}" == "0" ]] && { all_on=false; break; }
                done
                local val="1"
                $all_on && val="0"
                for ((i=0; i<count; i++)); do
                    [[ "${items[$i]}" == "---" || "${items[$i]}" == "## "* ]] && continue
                    selected[i]="$val"
                done ;;
            enter)
                break ;;
        esac
    done

    _ui_end

    for ((i=0; i<count; i++)); do
        [[ "${items[$i]}" == "---" || "${items[$i]}" == "## "* ]] && continue
        if [[ "${selected[i]}" == "1" ]]; then
            echo "${items[$i]}"
        fi
    done
}
