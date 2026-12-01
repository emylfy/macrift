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
export MACRIFT_NO_INIT=1 MACRIFT_STATE_DIR="$workspace/state" MACRIFT_SESSION=profile-test MACRIFT_OS_VER=15.0
export MACRIFT_DRY_RUN=false
source "$ROOT/common.sh"
source "$ROOT/customize/profile.sh"
confirm() { return 0; }
wait_enter() { :; }
# Only native reads are stubbed. This scenario never exercises sudo/xargs paths.
# shellcheck disable=SC2032
defaults() { return 1; }
# shellcheck disable=SC2032
nvram() { return 1; }
# shellcheck disable=SC2032
stat() { printf 'nohidden\n'; }
_capture_brew_list() { :; }
_raycast_find_config() { :; }
source_home="$workspace/source"
target_home="$workspace/target"
mkdir -p "$source_home/.config/ghostty" "$target_home/.config/ghostty"
printf 'source zsh\n' > "$source_home/.zshrc"
printf 'source theme\n' > "$source_home/.config/ghostty/config"
printf 'target zsh\n' > "$target_home/.zshrc"
printf 'target theme\n' > "$target_home/.config/ghostty/config"
# Detection must report the actual files, not infer all configs from .zshrc.
detected=$(_profile_detect "$source_home")
[[ "$detected" == *'Dotfiles (.zshrc, Ghostty)'* ]] || exit 1
[[ "$detected" == *'Editor settings (none found)'* ]] || exit 1
mv "$source_home/.zshrc" "$workspace/saved-zshrc"
detected=$(_profile_detect "$source_home")
[[ "$detected" == *'Dotfiles (Ghostty)'* ]] || exit 1
mv "$workspace/saved-zshrc" "$source_home/.zshrc"
mkdir -p "$source_home/Library/Application Support/Cursor/User"
printf '{}' > "$source_home/Library/Application Support/Cursor/User/settings.json"
detected=$(_profile_detect "$source_home")
[[ "$detected" == *'Editor settings (Cursor)'* ]] || exit 1
rm "$source_home/Library/Application Support/Cursor/User/settings.json"
[[ -z "$(_profile_raycast_hint "$workspace")" ]] || exit 1
_profile_export "$workspace/bundle" "$source_home" >/dev/null
python3 - "$workspace/bundle/macrift.json" "$target_home" <<'PY'
import json,sys
from pathlib import Path
p=Path(sys.argv[1]);d=json.loads(p.read_text())
assert len(d['dotfile'])==2
for x in d['dotfile']:
    assert x['dest'].startswith('~/')
    x['dest']=sys.argv[2]+x['dest'][1:]
p.write_text(json.dumps(d))
PY
show_multiselect() { printf 'Dotfiles & app configs\n'; }
MACRIFT_DRY_RUN=true _profile_import "$workspace/bundle" >/dev/null
[[ "$(cat "$target_home/.zshrc")" == 'target zsh' ]] || exit 1
[[ ! -f "$MACRIFT_JOURNAL" ]] || exit 1
_profile_import "$workspace/bundle" >/dev/null
cmp "$source_home/.zshrc" "$target_home/.zshrc" || exit 1
cmp "$source_home/.config/ghostty/config" "$target_home/.config/ghostty/config" || exit 1
journal_undo_cli profile-test >/dev/null
[[ "$(cat "$target_home/.zshrc")" == 'target zsh' ]] || exit 1
[[ "$(cat "$target_home/.config/ghostty/config")" == 'target theme' ]] || exit 1
touch "$workspace/bundle/raycast.rayconfig"
import_output=$(MACRIFT_SESSION=second _profile_import "$workspace/bundle")
[[ "$import_output" == *'Raycast: import raycast.rayconfig manually from this profile.'* ]] || exit 1
printf 'manual' > "$target_home/.zshrc"
journal_undo_cli second >/dev/null
[[ "$(cat "$target_home/.zshrc")" == manual ]] || exit 1
[[ "$(cat "$target_home/.config/ghostty/config")" == 'target theme' ]] || exit 1
printf 'Profile detection, Raycast hint, export/import/dry-run/Undo/conflict round trip passed.\n'
