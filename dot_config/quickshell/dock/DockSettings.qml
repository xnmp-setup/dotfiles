import QtQuick
import Quickshell
import Quickshell.Io
import "DockModel.js" as DockModel

// Persisted dock state: the pin list and whether the dock is shown.
//
// Lives outside ~/.config/quickshell/dock on purpose: that directory is
// deployed by chezmoi, and writing user state into it would leave the
// deployment permanently dirty. Same convention as the status bar's
// ~/.config/quickshell-statusbar/settings.json.
Scope {
    id: root

    readonly property string directory: (Quickshell.env("XDG_CONFIG_HOME")
        || Quickshell.env("HOME") + "/.config") + "/quickshell-dock"
    // null until the user has pinned or unpinned something: the controller
    // then offers default pins instead.
    readonly property var savedPins: DockModel.sanitizePins(store.pins)
    readonly property bool shown: store.shown !== false

    function setPins(pins: var): void {
        store.pins = pins.slice();
    }

    function setShown(value: bool): void {
        store.shown = value;
    }

    FileView {
        path: root.directory + "/dock.json"
        watchChanges: true
        atomicWrites: true
        // Read before the first frame so the dock never flashes default pins
        // and then swaps in the saved ones.
        blockLoading: true
        // A missing file is the normal first-run state, not an error.
        printErrors: false

        onFileChanged: reload()
        onAdapterUpdated: writeAdapter()

        JsonAdapter {
            id: store

            property var pins: null
            property bool shown: true
        }
    }
}
