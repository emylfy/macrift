#!/usr/bin/env bash
# macrift — single-choice menu widget
# Menu

# Inputs: widest label, minimum title width, item count, non-item row count.
# Output: terminal width, menu width, label width, detail width, scrolling flag,
# visible item count, total frame height. No cursor or selection state is changed.
_menu_geometry() {
    local label_width="$1" title_width="$2" item_count="$3" chrome="$4"
    local terminal_width max_inner menu_width scroll_info scrolling visible frame_height
    terminal_width=$(tput cols 2>/dev/null || echo 80)
    max_inner=$((terminal_width - 4))
    [[ $max_inner -gt 68 ]] && max_inner=68
    [[ $max_inner -lt 8 ]] && max_inner=8
    menu_width=$((label_width + 4))
    [[ $title_width -gt $menu_width ]] && menu_width=$title_width
    [[ $menu_width -gt $max_inner ]] && menu_width=$max_inner
    scroll_info=$(_calc_scroll "$item_count" "$chrome")
    scrolling=${scroll_info%% *}
    visible=${scroll_info##* }
    frame_height=$((visible + chrome))
    $scrolling && frame_height=$((frame_height + 1))
    printf '%s %s %s %s %s %s %s\n' \
        "$terminal_width" "$menu_width" "$((menu_width - 4))" \
        "$((max_inner - 4))" "$scrolling" "$visible" "$frame_height"
}

# All helpers receive their state/arrays by name (Bash 4.3 namerefs).
# Only layout and event handlers write state. Rendering reads it without changes.
_menu_measure() {
    local -n layout_state="$1"
    read -r 'layout_state[terminal_width]' 'layout_state[menu_width]' \
        'layout_state[label_width]' 'layout_state[detail_width]' 'layout_state[scrolling]' \
        'layout_state[visible_rows]' 'layout_state[frame_height]' \
        < <(_menu_geometry "${layout_state[widest_label]}" \
            "${layout_state[title_width]}" "${layout_state[last_row]}" "${layout_state[chrome]}")
}

# Keep the active action visible; headings and gaps use rows but are not actions.
_menu_viewport() {
    local -n viewport_state="$1" viewport_items="$2" viewport_rows="$3"
    [[ "${viewport_state[scrolling]}" == true ]] || return 0
    local row="${viewport_rows[${viewport_state[cursor]}]}"
    (( row < viewport_state[last_row] )) || return 0
    local top="${viewport_state[top]}" visible="${viewport_state[visible_rows]}"
    if (( row < top )); then
        top=$row
        while (( top > 0 )); do
            case "${viewport_items[top-1]}" in
                '---'|'## '*) top=$((top - 1)) ;;
                *) break ;;
            esac
        done
    fi
    if (( row >= top + visible )); then
        top=$((row - visible + 1))
    fi
    viewport_state[top]=$top
}

# Pure event transition: no drawing, terminal reads, persistence or subprocesses.
# The caller handles resize and saves the cursor when done.
_menu_handle_key() {
    local -n event_state="$1" event_actions="$2"
    local key="$3" steps="${4:-1}" index
    local cursor="${event_state[cursor]}" last=$((${#event_actions[@]} - 1))
    case "$key" in
        up|k)
            cursor=$((cursor - steps))
            (( cursor < 0 )) && cursor=0
            ;;
        down|j)
            cursor=$((cursor + steps))
            (( cursor > last )) && cursor=$last
            ;;
        right|enter)
            event_state['result']="${event_actions[cursor]}"
            event_state['done']=true
            ;;
        left|esc)
            if [[ "${event_state[depth]}" -gt 1 ]]; then
                event_state['result']=0
                event_state['done']=true
            fi
            ;;
        [1-9])
            for ((index=0; index<=last; index++)); do
                if [[ "${event_actions[index]}" == "$key" ]]; then
                    cursor=$index
                    event_state['result']="$key"
                    event_state['done']=true
                    break
                fi
            done
            ;;
    esac
    event_state[cursor]=$cursor
}

_menu_blank() {
    printf '\033[K\n' >&2
}

# Render a bounded line. Color palette is shared; all content/layout is explicit.
_menu_text() {
    local text="$1" width="$2" indent="${3:-4}" tone="${4:-$DIM}"
    [[ ${#text} -gt $width ]] && text="${text:0:width-1}…"
    printf '%*s%b%s%b\033[K\n' "$indent" '' "$tone" "$text" "$RESET" >&2
}

_menu_row() {
    local text="$1" active="$2" width="$3" glyph='' dim=false
    if [[ "$text" == *$'\x1f' ]]; then
        dim=true
        text="${text%$'\x1f'}"
    fi
    case "$text" in
        *' ›') glyph='›'; text="${text% ›}" ;;
        *' ↗') glyph='↗'; text="${text% ↗}" ;;
    esac
    local limit=$width
    [[ -n "$glyph" ]] && limit=$((limit - 1))
    [[ ${#text} -gt $limit ]] && text="${text:0:limit-1}…"
    local lead='  ' tone=''
    if [[ "$active" == true ]]; then
        lead=" ${BOLD}${CYAN}▌${RESET}"
        tone="$BOLD"
    elif $dim; then
        tone="$DIM"
    fi
    local end_tone=''
    [[ -n "$tone" ]] && end_tone="$RESET"
    printf '  %b %b%s%b' "$lead" "$tone" "$text" "$end_tone" >&2
    if [[ -n "$glyph" ]]; then
        local gap=$((width - ${#text}))
        [[ $gap -lt 1 ]] && gap=1
        printf '%*s%b%s%b' "$gap" '' "$DIM" "$glyph" "$RESET" >&2
    fi
    printf '\033[K\n' >&2
}

# Read-only renderer: draw one complete frame from state and source arrays.
_menu_render() {
    local -n frame_state="$1" frame_items="$2" frame_notes="$3"
    local width="${frame_state[detail_width]}" scrolling="${frame_state[scrolling]}"
    local row action=0 rendered=0 active description detail_drawn=false
    _frame_start "${frame_state[first_draw]}" "${frame_state[frame_height]}"
    _menu_text "${frame_state[heading]}" "$width" 4 "${BOLD}${ICE}"
    if [[ -n "${frame_state[subtitle]}" ]]; then
        _menu_text "${frame_state[subtitle]}" "$width"
    fi
    if $scrolling && (( frame_state[top] > 0 )); then
        _menu_text '▲ ···' "$width"
    else
        _menu_blank
    fi

    for ((row=0; row<frame_state[last_row]; row++)); do
        local item="${frame_items[row]}"
        active=false
        [[ "$action" == "${frame_state[cursor]}" ]] && active=true
        case "$item" in '---'|'## '*) ;; *) action=$((action + 1)) ;; esac
        if $scrolling; then
            (( row < frame_state[top] || rendered >= frame_state[visible_rows] )) && continue
        fi
        case "$item" in
            '---') _menu_blank ;;
            '## '*) _menu_text "${item#\#\# }" "${frame_state[label_width]}" ;;
            *)
                _menu_row "$item" "$active" "${frame_state[label_width]}"
                if $active && [[ "${frame_state[detail]}" == true ]]; then
                    description="${frame_notes[${frame_state[cursor]}]:-}"
                    if [[ -n "$description" ]]; then
                        _menu_text "$description" "$width" 7
                        detail_drawn=true
                    fi
                fi
                ;;
        esac
        rendered=$((rendered + 1))
    done

    if $scrolling; then
        if (( frame_state[top] + frame_state[visible_rows] < frame_state[last_row] )); then
            _menu_text '▼ ···' "$width"
        else
            _menu_blank
        fi
    fi
    _menu_blank
    if [[ "${frame_state[hide_back]}" == false ]]; then
        active=false
        [[ "$action" == "${frame_state[cursor]}" ]] && active=true
        _menu_row "${frame_items[${frame_state[last_row]}]}" "$active" "${frame_state[label_width]}"
        if $active && [[ "${frame_state[detail]}" == true ]]; then
            description="${frame_notes[${frame_state[cursor]}]:-}"
            if [[ -n "$description" ]]; then
                _menu_text "$description" "$width" 7
                detail_drawn=true
            fi
        fi
        _menu_blank
    fi
    # Keep the frame height stable without inserting a blank under obvious items.
    if [[ "${frame_state[detail]}" == true && "$detail_drawn" == false ]]; then
        _menu_blank
    fi
    _ui_hint "${frame_state[hint]}" "${frame_state[terminal_width]}"
    _frame_end
}

# Bind descriptions to one call, so they cannot leak into a nested menu.
_menu_with_descriptions() {
    local described_title="$1"
    local -n described_notes="$2"
    local -a MENU_DESCRIPTIONS=("${described_notes[@]}")
    shift 2
    show_menu "$described_title" "$@"
}

# Public API: stdout is an action number (0 = Back/Exit); drawing goes to stderr.
# MENU_ID and MENU_DESCRIPTIONS are copied at entry, not read by the renderer.
show_menu() {
    local -a menu_items=("${@:2}") menu_rows=() menu_actions=()
    local -a menu_notes=("${MENU_DESCRIPTIONS[@]:-}")
    local -A menu_state=(
        [title]="$1" [subtitle]='' [depth]="${#MACRIFT_CRUMBS[@]}"
        [cursor]=0 [top]=0 [done]=false [result]=0 [first_draw]=true
        [hide_back]=false [detail]=false [widest_label]=0 [chrome]=5
    )
    local count=${#menu_items[@]} row label action=0 key menu_id
    if (( count == 0 )); then
        echo 0
        return
    fi
    if [[ "${menu_state[title]}" == *$'\x1f'* ]]; then
        menu_state[subtitle]="${menu_state[title]#*$'\x1f'}"
        menu_state[title]="${menu_state[title]%%$'\x1f'*}"
    fi
    menu_id="${MENU_ID:-$(_crumb_join "${MACRIFT_CRUMBS[@]}" "${menu_state[title]}")}"
    menu_state[last_row]=$((count - 1))
    [[ "${menu_items[count-1]}" == Back ]] && menu_state[hide_back]=true
    for ((row=0; row<count; row++)); do
        label="${menu_items[row]}"
        [[ "$label" == '---' ]] && continue
        label="${label#\#\# }"
        label="${label%$'\x1f'}"
        if (( ${#label} > menu_state[widest_label] )); then
            menu_state[widest_label]=${#label}
        fi
        [[ "${menu_items[row]}" == '## '* ]] && continue
        if (( row == count - 1 )); then
            [[ "${menu_state[hide_back]}" == true ]] && continue
            menu_actions+=(0)
        else
            action=$((action + 1))
            menu_actions+=("$action")
        fi
        menu_rows+=("$row")
    done
    if (( ${#menu_actions[@]} == 0 )); then
        echo 0
        return
    fi
    menu_state[heading]="${menu_state[title]}"
    menu_state[hint]='↑↓ move · →/↵ select'
    if (( menu_state[depth] > 1 )); then
        menu_state[heading]="${MACRIFT_CRUMBS[0]} / ${menu_state[title]}"
        menu_state[hint]+=' · ← back'
        [[ -n "${MENU_DESCRIPTIONS[*]:-}" ]] && menu_state[detail]=true
    elif [[ "$MACRIFT_VERSION" != "$MACRIFT_VERSION_SHORT" ]]; then
        menu_state[hint]+=" · v$MACRIFT_VERSION"
    fi
    [[ "$MACRIFT_DRY_RUN" == true ]] && menu_state[hint]+=' [dry-run]'
    [[ "$MACRIFT_NO_CONFIRM" == true ]] && menu_state[hint]+=' [auto]'
    [[ -n "$MACRIFT_LOG" ]] && menu_state[hint]+=' [log]'
    [[ -n "${menu_state[subtitle]}" ]] && menu_state[chrome]=$((menu_state[chrome] + 1))
    [[ "${menu_state[detail]}" == true ]] && menu_state[chrome]=$((menu_state[chrome] + 1))
    [[ "${menu_state[hide_back]}" == false ]] && menu_state[chrome]=$((menu_state[chrome] + 2))
    menu_state[title_width]=$((${#menu_state[title]} + 5))
    menu_state[cursor]=$(_menu_pos_get "$menu_id")
    if (( menu_state[cursor] < 0 || menu_state[cursor] >= ${#menu_actions[@]} - 1 )); then
        menu_state[cursor]=0
    fi
    _menu_measure menu_state
    _ui_start
    while [[ "${menu_state[done]}" == false ]]; do
        _menu_viewport menu_state menu_items menu_rows
        _menu_render menu_state menu_items menu_notes
        menu_state[first_draw]=false
        if ! _read_key key; then
            _ui_end
            return 1
        fi
        if [[ "$key" == resize ]]; then
            _menu_measure menu_state
            menu_state[top]=0
            menu_state[first_draw]=true
            clear >&2
        else
            _menu_handle_key menu_state menu_actions "$key" "${MACRIFT_SCROLL_STEPS:-1}"
        fi
    done
    # Do not remember Exit, otherwise the next visit could immediately exit.
    if [[ "${menu_state[hide_back]}" == true ]] || (( menu_state[cursor] < ${#menu_actions[@]} - 1 )); then
        _menu_pos_set "$menu_id" "${menu_state[cursor]}"
    fi
    _ui_end
    printf '%s\n' "${menu_state[result]}"
}
