import QtQuick
import Quickshell
import Quickshell.Io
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

    Variants {
        model: Quickshell.screens

        Dock {
            required property var modelData

            screen: modelData
            controller: dockController
            theme: dockTheme
            shown: dockSettings.shown
        }
    }
}
