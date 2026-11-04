#!/usr/bin/env bash
# macrift — customize menu

customize_menu() {
    crumb_push "Appearance & Terminal"

    # Apple removed Launchpad.app in macOS 26 (Tahoe) — hide the menu item there
    local is_tahoe=false
    [[ "$(sw_vers -productVersion 2>/dev/null | cut -d. -f1)" -ge 26 ]] && is_tahoe=true

    while true; do
        clear

        # Claude Code lives in the claudemac plugin now (it used to be an entry
        # in this submenu):
        #   macrift plugin add github.com/emylfy/claudemac
        local -a items=(
            "Terminal Emulator ›"
            "Shell ›"
            "fastfetch"
            "Code Editor ›"
            "Dock Layout ›"
            "AeroSpace ›"
            "tmux ›"
            "television ›"
        )
        $is_tahoe || items+=("Launchpad ›")
        local -a descriptions=(
            ""
            "Zsh plugins, prompt, themes and shell configuration."
            "System information displayed in your terminal."
            ""
            ""
            "Tiling window manager with keyboard-driven layouts."
            "Persistent terminal sessions with windows and panes."
            "Fuzzy finder for files and command-line data."
        )
        $is_tahoe || descriptions+=("")

        # Plugins targeting menu.parent=customize append below the built-ins.
        local _nb; _nb=$(_menu_selectable_count items)
        local -a _pf=()
        _plugin_attach_builtin customize items _pf
        items+=("Back")

        local choice
        choice=$(_menu_with_descriptions "Appearance & Terminal" descriptions "${items[@]}")

        if (( choice > _nb )); then
            "${_pf[$((choice - _nb - 1))]}" || true
            continue
        fi
        case "$choice" in
            1) source "$MACRIFT_DIR/customize/terminal.sh"    && terminal_menu ;;
            2) source "$MACRIFT_DIR/customize/terminal.sh"    && shell_menu ;;
            3) source "$MACRIFT_DIR/customize/terminal.sh"    && setup_fastfetch ;;
            4) source "$MACRIFT_DIR/customize/editor.sh"      && editor_menu ;;
            5) source "$MACRIFT_DIR/customize/dock_layout.sh" && dock_layout_menu ;;
            6) source "$MACRIFT_DIR/customize/aerospace.sh"   && aerospace_menu ;;
            7) source "$MACRIFT_DIR/customize/tmux.sh"        && tmux_menu ;;
            8) source "$MACRIFT_DIR/customize/television.sh"  && television_menu ;;
            9) # Launchpad — only present on non-Tahoe (Apple removed Launchpad.app in macOS 26)
               source "$MACRIFT_DIR/customize/launchpad.sh"   && launchpad_menu ;;
            0) break ;;
            *) ;;
        esac
    done
    crumb_pop
}
