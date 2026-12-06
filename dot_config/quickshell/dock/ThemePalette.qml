import QtQuick
import Quickshell
import Quickshell.Io
import "DockModel.js" as DockModel

// The desktop palette, read from the file scripts/set-theme.sh generates for
// Hyprland (~/.config/hypr/theme-colors.lua). Watching it means a theme switch
// recolours the dock live. When the file is absent (fresh machine, a theme
// with no stylesheet) every colour falls back to DockModel.DEFAULT_PALETTE.
Scope {
    id: root

    // `revision` makes the binding re-read the text after every reload.
    readonly property var colors: DockModel.parsePalette(file.revision > 0 && file.present ? file.text() : "")
    readonly property bool light: colors.mode === "light"

    FileView {
        id: file

        property int revision: 0
        property bool present: false

        path: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config")
            + "/hypr/theme-colors.lua"
        watchChanges: true
        blockLoading: true
        printErrors: false

        onLoaded: { present = true; revision++; }
        onLoadFailed: { present = false; revision++; }
        onFileChanged: reload()
    }
}
