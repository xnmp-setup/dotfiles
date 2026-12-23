import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "DockModel.js" as DockModel

// The dock's link to the desktop: which apps are installed, which windows are
// open, and the actions a dock icon can take. All decisions are delegated to
// DockModel; this file only gathers inputs and carries out results.
//
// Windows come from the wlr-foreign-toplevel protocol (ToplevelManager), apps
// from the XDG desktop entries. An app is keyed by its desktop entry id so a
// pin survives the app being closed; a window whose app has no desktop entry
// is keyed "app:<appId>" and can be shown and focused but not pinned (there is
// nothing to launch it with).
Scope {
    id: root

    required property var settings

    // [{ key, focused, toplevel }] in compositor order.
    property var windows: []
    // Toplevels, most recently focused first, for picking which window to
    // raise when an app in the background is clicked.
    property var recency: []
    // appId -> key; cleared whenever the installed applications change.
    property var keyCache: ({})

    readonly property var applications: DesktopEntries.applications.values
    readonly property var pins: {
        root.applications; // re-evaluate once desktop entries have loaded
        const saved = root.settings.savedPins;
        return saved !== null ? saved : DockModel.defaultPins(id => root.entryFor(id) !== null);
    }
    // Pins whose app is no longer installed stay saved (it may come back)
    // but are not drawn.
    readonly property var visiblePins: {
        root.applications;
        return root.pins.filter(id => root.entryFor(id) !== null);
    }
    readonly property var windowKeys: root.windows.map(win => ({ key: win.key, focused: win.focused }))

    function entryFor(key: string): var {
        if (!key || key.startsWith("app:"))
            return null;
        return DesktopEntries.byId(key);
    }

    function keyFor(appId: string): string {
        if (!appId)
            return "";
        const cached = root.keyCache[appId];
        if (cached !== undefined)
            return cached;
        const entry = DesktopEntries.heuristicLookup(appId);
        const key = entry ? entry.id : "app:" + appId;
        root.keyCache[appId] = key;
        return key;
    }

    function overrideFor(entry: var, appId: string): string {
        return DockModel.iconOverride([entry ? entry.id : "", entry ? entry.icon : "", appId]);
    }

    function iconFor(entry: var, appId: string): string {
        const override = root.overrideFor(entry, appId);
        if (override)
            return Qt.resolvedUrl("icons/" + override);
        const candidates = [entry ? entry.icon : "", appId, appId.toLowerCase()];
        for (const name of candidates) {
            if (!name)
                continue;
            if (name.startsWith("/"))
                return "file://" + name;
            const path = Quickshell.iconPath(name, true);
            if (path)
                return path;
        }
        return "";
    }

    // What an icon draws for `key`: its display name, icon path ("" draws a
    // lettered tile), any optical correction on top of its measured size, and
    // whether it can be pinned.
    function describe(key: string): var {
        const entry = root.entryFor(key);
        const appId = key.startsWith("app:") ? key.slice(4) : key;
        return {
            name: entry && entry.name ? entry.name : appId,
            icon: root.iconFor(entry, appId),
            iconAdjust: DockModel.overrideAdjust(root.overrideFor(entry, appId)),
            pinnable: entry !== null
        };
    }

    function windowsOf(key: string): var {
        return root.windows.filter(win => win.key === key);
    }

    function launch(key: string): void {
        const entry = root.entryFor(key);
        if (entry)
            entry.execute();
    }

    // Hiding a window is Hyprland config, not Quickshell: the Lua global
    // `hide_active_window` (dot_config/hypr/hyprland.lua.tmpl) does what
    // Super+H does. Without Hyprland a click on the focused app cycles its
    // windows instead.
    readonly property bool canHide: Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") !== null

    Process {
        id: hideProcess
        command: ["hyprctl", "eval", "if hide_active_window then hide_active_window() end"]
    }

    // Primary click. Returns the action taken so the icon can animate a launch.
    function activateApp(key: string): string {
        const wins = root.windowsOf(key);
        const action = DockModel.clickAction(wins.length, wins.some(win => win.focused), root.canHide);
        if (action === "launch") {
            root.launch(key);
            return action;
        }
        if (action === "hide") {
            hideProcess.running = true;
            return action;
        }
        const toplevels = wins.map(win => win.toplevel);
        const index = DockModel.pickWindow(toplevels, wins.findIndex(win => win.focused), root.recency);
        if (index >= 0)
            toplevels[index].activate();
        return action;
    }

    function setPinned(key: string, pinned: bool): void {
        if (pinned && root.entryFor(key) === null)
            return;
        root.settings.setPins(pinned ? DockModel.pin(root.pins, key) : DockModel.unpin(root.pins, key));
    }

    // Saves a reordered list of the visible pins, keeping any hidden
    // (uninstalled) pins after them.
    function setVisibleOrder(order: var): void {
        const hidden = root.pins.filter(id => root.visiblePins.indexOf(id) === -1);
        root.settings.setPins(order.concat(hidden));
    }

    function closeAll(key: string): void {
        root.windowsOf(key).forEach(win => win.toplevel.close());
    }

    function refresh(): void {
        const live = ToplevelManager.toplevels.values;
        if (root.recency.some(toplevel => live.indexOf(toplevel) === -1))
            root.recency = root.recency.filter(toplevel => live.indexOf(toplevel) !== -1);
        root.windows = live
            .map(toplevel => ({ key: root.keyFor(toplevel.appId), focused: toplevel.activated, toplevel: toplevel }))
            .filter(win => win.key !== "");
    }

    function scheduleRefresh(): void {
        Qt.callLater(root.refresh);
    }

    onApplicationsChanged: {
        root.keyCache = {};
        root.scheduleRefresh();
    }

    Connections {
        target: ToplevelManager

        function onActiveToplevelChanged(): void {
            if (ToplevelManager.activeToplevel)
                root.recency = DockModel.touchRecency(root.recency, ToplevelManager.activeToplevel);
        }
    }

    // One watcher per window, so a title-less window that later sets its
    // appId, or a change of focus, re-derives the list.
    Instantiator {
        model: ToplevelManager.toplevels

        delegate: QtObject {
            required property var modelData
            readonly property string appId: modelData.appId
            readonly property bool activated: modelData.activated

            onAppIdChanged: root.scheduleRefresh()
            onActivatedChanged: root.scheduleRefresh()
        }

        onObjectAdded: root.scheduleRefresh()
        onObjectRemoved: root.scheduleRefresh()
    }

    Component.onCompleted: refresh()
}
