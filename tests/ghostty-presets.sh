#!/usr/bin/env bash
if [[ "${BASH_VERSION%%.*}" -lt 4 ]]; then
    for candidate in /opt/homebrew/bin/bash /usr/local/bin/bash; do
        [[ -x "$candidate" ]] && exec "$candidate" "$0" "$@"
    done
    exit 1
fi
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
workspace=$(mktemp -d)
trap 'rm -rf "$workspace"' EXIT
export MACRIFT_NO_INIT=1 MACRIFT_STATE_DIR="$workspace/state" MACRIFT_SESSION=ghostty-test MACRIFT_OS_VER=15.0 MACRIFT_DRY_RUN=false
source "$ROOT/common.sh"
source "$ROOT/customize/terminal.sh"
confirm() { return 0; }
# Fail if graphite unexpectedly attempts any download/install path.
_ghostty_install_themes() { return 99; }
account="$workspace/account"
xdg="$account/.config"
target="$xdg/ghostty/config"
mkdir -p "$(dirname "$target")"
printf 'original preferences\n' > "$target"
[[ "$(_ghostty_config_path "$account" "$xdg")" == "$target" ]] || exit 1
printf 'modern' > "$xdg/ghostty/config.ghostty"
[[ "$(_ghostty_config_path "$account" "$xdg")" == "$xdg/ghostty/config.ghostty" ]] || exit 1
native="$account/Library/Application Support/com.mitchellh.ghostty/config.ghostty"
mkdir -p "$(dirname "$native")"
touch "$native"
[[ "$(_ghostty_config_path "$account" "$xdg")" == "$xdg/ghostty/config.ghostty" ]] || exit 1
printf 'native config' > "$native"
[[ "$(_ghostty_config_path "$account" "$xdg")" == "$native" ]] || exit 1
MACRIFT_DRY_RUN=true _ghostty_apply_preset smoke "$target" >/dev/null
[[ "$(cat "$target")" == 'original preferences' && ! -f "$MACRIFT_JOURNAL" ]] || exit 1
_ghostty_apply_preset smoke "$target" >/dev/null || exit 1
cmp "$target" "$ROOT/config/ghostty/graphite-smoke.conf" || exit 1
MACRIFT_SESSION=matte-test _ghostty_apply_preset matte "$target" >/dev/null || exit 1
cmp "$target" "$ROOT/config/ghostty/graphite-matte.conf" || exit 1
journal_undo_cli matte-test >/dev/null
cmp "$target" "$ROOT/config/ghostty/graphite-smoke.conf" || exit 1
journal_undo_cli ghostty-test >/dev/null
[[ "$(cat "$target")" == 'original preferences' ]] || exit 1
MACRIFT_SESSION=conflict _ghostty_apply_preset smoke "$target" >/dev/null || exit 1
printf 'manual edit' > "$target"
journal_undo_cli conflict >/dev/null
[[ "$(cat "$target")" == 'manual edit' ]] || exit 1
printf 'Ghostty presets: path precedence, dry-run, Smoke/Matte, Undo and conflicts passed.\n'
