import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import "Protocol.js" as Protocol

// One screen of Mission Control: the wallpaper, and a picture of each window
// travelling between where the window is and its place in the spread.
//
// It covers the screen except for panels' reserved space, so the dock and bar
// stay in view as on macOS. Hyprland's layer rule for this namespace
// (hypr/hyprland.lua) turns its own map animation off.
PanelWindow {
    id: overlay

    required property var modelData
    required property var shell
    required property var wallpaper
    required property color background
    required property color surface
    required property color text
    required property color accent

    // By modelData, not `screen`: showing the surface re-announces its screen.
    readonly property var monitorView: shell.view ? shell.view.monitors[modelData.name] || null : null
    readonly property var windows: monitorView ? monitorView.windows : []
    readonly property bool focusedScreen: Hyprland.focusedMonitor !== null && Hyprland.focusedMonitor.name === modelData.name
    // Global position of the surface's top left corner.
    readonly property real originX: monitorView ? monitorView.x + monitorView.left : 0
    readonly property real originY: monitorView ? monitorView.y + monitorView.top : 0

    // Nothing is drawn until the pictures have arrived, so the swap from the
    // real windows to the pictures cannot be seen.
    property int pending: 0
    property bool ready: false
    // 0: pictures on top of their windows. 1: spread out.
    property real progress: 0

    screen: modelData
    // Always mapped: creating the surface on demand more than doubles the wait
    // before anything moves. While closed it draws nothing and the empty mask lets
    // all input through.
    visible: true
    mask: monitorView ? null : nowhere
    Region { id: nowhere }

    // The panels' space as last seen, kept while closed so that opening again
    // does not have to resize the surface.
    property var reserved: ({ left: 0, top: 0, right: 0, bottom: 0 })

    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    anchors { left: true; top: true; right: true; bottom: true }
    margins {
        left: overlay.reserved.left
        top: overlay.reserved.top
        right: overlay.reserved.right
        bottom: overlay.reserved.bottom
    }

    WlrLayershell.namespace: "quickshell-mission-control"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: shell.spread && focusedScreen
        ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    function start(): void {
        if (overlay.ready || !overlay.monitorView)
            return;
        overlay.ready = true;
        catchUp.restart();
        if (overlay.shell.spread)
            overlay.aim();
        else
            overlay.shell.view = null;
    }

    // Head for wherever the windows should be now. Under a swipe that is exactly
    // where the fingers are: easing towards them would trail behind.
    function aim(): void {
        travel.stop();
        if (overlay.shell.spread && overlay.shell.follow >= 0) {
            overlay.progress = overlay.shell.follow * overlay.caughtUp;
            return;
        }
        travel.to = overlay.shell.spread ? 1 : 0;
        travel.duration = overlay.shell.spread ? 180 : 150;
        travel.start();
    }

    // The fingers have moved on by the time the pictures arrive; this closes the
    // distance over a few frames instead of jumping it.
    property real caughtUp: 0
    onCaughtUpChanged: if (overlay.ready && overlay.shell.follow >= 0) overlay.aim()

    NumberAnimation {
        id: catchUp
        target: overlay
        property: "caughtUp"
        from: 0
        to: 1
        duration: 70
    }

    onMonitorViewChanged: {
        travel.stop();
        catchUp.stop();
        overlay.caughtUp = 0;
        overlay.progress = 0;
        overlay.ready = false;
        // Not overlay.windows: that binding has yet to follow monitorView here.
        overlay.pending = overlay.monitorView ? overlay.monitorView.windows.length : 0;
        if (overlay.monitorView) {
            overlay.reserved = overlay.monitorView;
            // Also covers a window that never yields a picture.
            patience.restart();
            if (overlay.pending === 0)
                overlay.start();
        } else {
            patience.stop();
        }
    }

    Connections {
        target: overlay.shell

        function onSpreadChanged(): void {
            if (!overlay.shell.spread && overlay.monitorView && overlay.ready)
                overlay.aim();
        }

        function onFollowChanged(): void {
            if (overlay.shell.spread && overlay.monitorView && overlay.ready)
                overlay.aim();
        }
    }

    Timer {
        id: patience
        interval: 150
        onTriggered: overlay.start()
    }

    NumberAnimation {
        id: travel
        target: overlay
        property: "progress"
        easing.type: Easing.OutCubic
        onFinished: {
            if (!overlay.shell.spread)
                overlay.shell.view = null;
        }
    }

    Item {
        id: scene
        anchors.fill: parent
        opacity: overlay.ready ? 1 : 0
        focus: true

        Keys.onPressed: event => {
            const windows = overlay.windows;
            const from = overlay.shell.selected;
            const move = (dx, dy) => overlay.shell.selected = Protocol.neighbour(windows, from, dx, dy);
            switch (event.key) {
            case Qt.Key_Escape: overlay.shell.choose(""); break;
            case Qt.Key_Return:
            case Qt.Key_Enter:
            case Qt.Key_Space: overlay.shell.choose(from); break;
            case Qt.Key_Left: move(-1, 0); break;
            case Qt.Key_Right: move(1, 0); break;
            case Qt.Key_Up: move(0, -1); break;
            case Qt.Key_Down: move(0, 1); break;
            case Qt.Key_Tab: overlay.shell.selected = Protocol.cycle(windows, from, 1); break;
            case Qt.Key_Backtab: overlay.shell.selected = Protocol.cycle(windows, from, -1); break;
            default: return;
            }
            event.accepted = true;
        }

        Rectangle {
            anchors.fill: parent
            color: overlay.background
        }

        Image {
            // Placed as hyprpaper places it, so it lines up with the real one.
            x: -overlay.margins.left
            y: -overlay.margins.top
            width: overlay.modelData.width
            height: overlay.modelData.height
            source: overlay.wallpaper.path
                ? "file://" + encodeURI(overlay.wallpaper.path).replace(/#/g, "%23").replace(/\?/g, "%3F") : ""
            sourceSize: Qt.size(width * overlay.modelData.devicePixelRatio, height * overlay.modelData.devicePixelRatio)
            fillMode: overlay.wallpaper.fit === "contain" ? Image.PreserveAspectFit
                : overlay.wallpaper.fit === "tile" ? Image.Tile
                : overlay.wallpaper.fit === "fill" ? Image.Stretch : Image.PreserveAspectCrop
            asynchronous: true
        }

        Rectangle {
            anchors.fill: parent
            color: "black"
            opacity: 0.25 * overlay.progress
        }

        // The desktop between the windows: puts everything back.
        MouseArea {
            anchors.fill: parent
            onClicked: overlay.shell.choose("")
        }

        Repeater {
            model: overlay.windows

            WindowPicture {
                required property var modelData
                required property int index

                win: modelData
                order: index
                progress: overlay.progress
                originX: overlay.originX
                originY: overlay.originY
                selected: overlay.shell.selected === modelData.address
                settled: overlay.shell.spread && overlay.ready
                accent: overlay.accent
                surface: overlay.surface
                text: overlay.text

                onArrived: {
                    overlay.pending--;
                    if (overlay.pending <= 0)
                        overlay.start();
                }
                onHovered: overlay.shell.selected = modelData.address
                onChosen: overlay.shell.choose(modelData.address)
            }
        }
    }
}
