import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "DockModel.js" as DockModel

// App dock: `qs -c dock`. Toggled with Ctrl+Alt+D (hypr/hyprland.lua), which
// calls `qs -c dock ipc call dock toggle`.
//
// Pins and the shown/hidden state persist in
// ~/.config/quickshell-dock/dock.json. Pins are desktop entry ids
// (e.g. "com.mitchellh.ghostty"); the IPC calls below can script them:
//   qs -c dock ipc call dock pin obsidian
//   qs -c dock ipc call dock pins
ShellRoot {
    id: root

    DockSettings {
        id: dockSettings
    }

    ThemePalette {
        id: dockTheme
    }

    DockController {
        id: dockController

        settings: dockSettings
    }

    IpcHandler {
        target: "dock"

        function toggle(): void {
            dockSettings.setShown(!dockSettings.shown);
        }

        function show(): void {
            dockSettings.setShown(true);
        }

        function hide(): void {
            dockSettings.setShown(false);
        }

        function visible(): bool {
            return dockSettings.shown;
        }

        function pins(): string {
            return JSON.stringify(dockController.pins);
        }

        function pin(id: string): string {
            if (dockController.entryFor(id) === null)
                return "no desktop entry with id " + JSON.stringify(id);
            dockController.setPinned(id, true);
            return "ok";
        }

        function unpin(id: string): void {
            dockController.setPinned(id, false);
        }
    }

    // The dock sits on the primary display only: the monitor holding
    // workspace 1, the same rule hypr/scratchpad.lua uses for "primary".
    // Hyprland has no primary output of its own. While workspace 1 is
    // missing (outputs being reconciled) the focused monitor stands in, and
    // with neither the first screen does, so the dock is never absent.
    readonly property string dockScreenName: {
        const one = Hyprland.workspaces.values.find(ws => ws.id === 1);
        const focused = Hyprland.focusedMonitor;
        return DockModel.dockScreen(Quickshell.screens.map(s => s.name), [
            one && one.monitor ? one.monitor.name : "",
            focused ? focused.name : ""
        ]);
    }

    Variants {
        model: Quickshell.screens.filter(s => s.name === root.dockScreenName)

        Dock {
            required property var modelData

            screen: modelData
            controller: dockController
            theme: dockTheme
            shown: dockSettings.shown
        }
    }
}
