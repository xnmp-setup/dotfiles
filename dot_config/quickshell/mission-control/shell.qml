import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "Protocol.js" as Protocol

// Mission Control: `qs -c mission-control`, started with the session. F1 is
// handled by hypr/mission_overlay.lua, which picks the windows and their places
// and sends them as custom Hyprland events; this draws live pictures of them
// gliding there and reports which one was chosen. The real windows never move.
//
// Lua falls back to spreading the real windows (hypr/expose.lua) when this is
// not running, so it is optional on every machine.
ShellRoot {
    id: root

    property var receiving: null
    // The view on screen: see Protocol.collect. Null while closed.
    property var view: null
    // False once closing: pictures glide back, then the view is dropped.
    property bool spread: false
    // How far a swipe has spread the windows, 0 to 1; -1 when none is driving.
    property real follow: -1
    property string selected: ""

    readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config"

    // Runs a method of the Lua side. A no-op where that is not loaded.
    function call(method: string, argument: string): void {
        Hyprland.dispatch("_G.mission_overlay and mission_overlay." + method + "(" + argument + ") or hl.dsp.no_op()");
    }

    function begin(view: var, following: bool): void {
        root.follow = following ? 0 : -1;
        root.selected = "";
        // Before the view: a screen with no windows starts as soon as it is set.
        root.spread = true;
        root.view = view;
        root.call("shown", String(view.generation));
    }

    // `address` is the window to finish on, "" to put everything back.
    function finish(address: string): void {
        if (!root.view || !root.spread)
            return;
        root.selected = address;
        root.follow = -1;
        root.spread = false;
    }

    function choose(address: string): void {
        if (!root.spread)
            return;
        const generation = root.view.generation;
        root.finish(address);
        // finish() has released the keyboard, so the window can take it.
        if (address)
            root.call("choose", "'" + address + "', " + generation);
        else
            root.call("cancel", String(generation));
    }

    Connections {
        target: Hyprland

        function onRawEvent(event: var): void {
            if (event.name !== "custom")
                return;
            const message = Protocol.parse(event.data);
            if (!message)
                return;
            if (message.kind === "close") {
                root.finish(message.address);
            } else if (message.kind === "show") {
                if (root.receiving && root.receiving.generation === message.generation)
                    root.begin(root.receiving, message.following);
                root.receiving = null;
            } else if (message.kind === "follow") {
                if (root.spread)
                    root.follow = message.amount;
            } else if (message.kind === "settle") {
                root.follow = -1;
            } else {
                root.receiving = Protocol.collect(root.receiving, message);
            }
        }
    }

    // Loaded ahead of time so the first F1 does not wait for the wallpaper to
    // decode. scripts/set-theme.sh rewrites both files on a theme switch.
    FileView {
        id: wallpaperFile
        path: root.configHome + "/hypr/hyprpaper.conf"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
    }

    FileView {
        id: themeFile
        path: root.configHome + "/hypr/theme-colors.lua"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
    }

    Variants {
        model: Quickshell.screens

        Overlay {
            shell: root
            wallpaper: Protocol.wallpaper(wallpaperFile.text())
            background: Protocol.themeColor(themeFile.text(), "background", "#1d1d24")
            surface: Protocol.themeColor(themeFile.text(), "surface", "#2a2a33")
            text: Protocol.themeColor(themeFile.text(), "text", "#eeeeee")
            accent: Protocol.themeColor(themeFile.text(), "focus", "#8a7cf0")
        }
    }

    Component.onCompleted: root.call("ready", "")
}
