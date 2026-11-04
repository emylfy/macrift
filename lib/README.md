# Reading the UI code

Start with `common.sh` for application initialization and module loading.
`lib/tui.sh` remains the public entry point for plugins; it loads the input and
widget modules and defines shared rendering and navigation helpers.

| File | Responsibility |
| --- | --- |
| `terminal.sh` | Decode input, batch wheel events, manage terminal state and resize notifications |
| `tui.sh` | Breadcrumbs, cursor persistence, frame rendering, scroll calculations and information boxes |
| `menu.sh` | One-choice menus; print an action number, with 0 for Back/Exit |
| `multiselect.sh` | Multiple-choice lists and installed-package view; print confirmed original items |

## Input and output

Widgets write terminal drawing to stderr. Stdout is reserved for their return
values, because callers use `choice=$(show_menu ...)` and capture selections.

Within a widget, call `_read_key key` directly. It sets `key` and
`MACRIFT_SCROLL_STEPS`; capturing it in a subshell would lose queued input state.
EOF returns nonzero. Resize produces a `resize` event, which recomputes geometry
without replacing the cursor or selection.

`_ui_start` and `_ui_end` own the terminal descriptor, saved stty settings, mouse
reporting and WINCH handler. Process cleanup uses the same restoration function.

## Widget state

The single-choice menu keeps its data in an associative `menu_state` array and
passes arrays explicitly by name. `_menu_handle_key` changes selection state,
`_menu_viewport` and `_menu_measure` update layout, and `_menu_render` only reads
state. `show_menu` connects these steps with terminal input and cursor persistence.

The multiselect widget still owns cursor, viewport and selections as individual
local variables. Its drawing helpers use Bash dynamic scope; they must only be
called while that widget is running. It has not been migrated to the menu model.
Geometry helpers take explicit inputs and do not modify selection state.

Optional caller settings remain compatible: `MENU_ID`, `MENU_DESCRIPTIONS`,
`MULTISELECT_OPTIONAL`, `MULTISELECT_INSTALLED`, and `MULTISELECT_HINT`.
Original item strings are preserved when returning selections to installers.

Built-in menus with selective help use `_menu_with_descriptions <title>
<description-array-name> <items…>`. It scopes `MENU_DESCRIPTIONS` to that one call,
so a parent menu cannot accidentally label actions in its child menus. Empty
entries mean no explanation is needed; their reserved detail row stays outside
the list, keeping frame height stable.
