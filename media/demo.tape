# README overview: main menu, Mac Settings, Homebrew, Security & Privacy, Plugins.
# Run from the repository root: vhs media/demo.tape
# Keep the original launch pacing. All navigation between sections is hidden.
# No scrolling within screens; no settings are applied or packages installed.

Output media/demo.gif
Set Shell "zsh"
Set FontFamily "FiraCode Nerd Font"
Set FontSize 40
Set Theme {"background":"#22272e","foreground":"#adbac7","cursor":"#539bf5","selection":"#2e3c51","black":"#545d68","red":"#f47067","green":"#57ab5a","yellow":"#c69026","blue":"#539bf5","magenta":"#b083f0","cyan":"#39c5cf","white":"#909dab","brightBlack":"#636e7b","brightRed":"#ff938a","brightGreen":"#6bc46d","brightYellow":"#daaa3f","brightBlue":"#6cb6ff","brightMagenta":"#dcbdfb","brightCyan":"#56d4dd","brightWhite":"#cdd9e5"}
Set Width 980
Set Height 1160
Set Padding 40
Set TypingSpeed 55ms

Hide
Type "export MACRIFT_NO_UPDATE=true MACRIFT_THEME=dark; export MACRIFT_STATE_DIR=$(mktemp -d); export MACRIFT_PLUGINS_DIR=$MACRIFT_STATE_DIR/plugins"
Enter
Type 'alias macrift="$PWD/macrift.sh"'
Enter
Type "clear"
Enter
Show

# Launch timing matches the original recording.
Sleep 700ms
Type "macrift"
Sleep 400ms
Enter
Wait+Screen /Mac Settings/
Sleep 2700ms

Hide
Enter
Wait+Screen /Dock, Finder & Input/
Show
Sleep 1900ms

# Skip the intermediate Apps & Packages screen.
Hide
Left
Wait+Screen /Import \/ Export Setup/
Down
Enter
Wait+Screen /App Store/
Enter
Wait+Screen /Browse all packages/
Show
Sleep 1900ms

Hide
Left
Wait+Screen /App Store/
Left
Wait+Screen /Import \/ Export Setup/
Down 2
Enter
Wait+Screen /Security Status/
Show
Sleep 1900ms

Hide
Left
Wait+Screen /Import \/ Export Setup/
Down 2
Enter
Wait+Screen /Add plugin/
Show
Sleep 2100ms

Hide
Left
Down 4
Enter
Sleep 400ms
Type 'rmdir "$MACRIFT_STATE_DIR"'
Enter
