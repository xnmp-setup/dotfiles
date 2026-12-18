import QtQuick
import QtQuick.Effects
import QtQuick.Window
import QtQml.Models
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import "DockModel.js" as DockModel

// The dock on one screen: frosted glass bar at the bottom centre, icons lift
// on hover (no magnification), pinned apps first, running unpinned apps after
// a divider. Drag an icon to reorder or pin it, drag a pinned icon up and away
// to unpin it, right-click for windows and "Keep in Dock".
//
// The layer surface spans the screen width and leaves room above the bar for
// the tooltip, the lift and the context menu; `mask` limits input to the bar
// (and the menu while open) so the transparent rest never blocks clicks.
// Hyprland blurs what is behind it via the "quickshell-dock" layer rule in
// hypr/hyprland.lua; without that rule the glass is simply unblurred.
PanelWindow {
    id: dock

    required property var controller
    required property var theme
    required property bool shown

    readonly property var colors: theme.colors
    // How much to scale each icon so its artwork fills the box like the rest.
    readonly property IconFit iconFit: iconFitItem

    // Geometry, in px.
    readonly property int iconSize: 40
    readonly property int spacing: 6
    readonly property int padX: 8
    readonly property int padTop: 6
    readonly property int padBottom: 5
    readonly property int liftDistance: 5
    readonly property int bottomMargin: 8
    readonly property int barHeight: padTop + iconSize + 8 + padBottom
    readonly property int headroom: 340
    readonly property int slot: iconSize + spacing
    readonly property real minWidthFraction: 1 / 3

    // Interaction state.
    property Item hoveredIcon: null
    property string menuKey: ""
    property real menuAnchorX: 0
    property string dragKey: ""
    property point dragPoint: Qt.point(0, 0)
    property real dragRowLeft: 0
    property bool dragWasPinned: false
    property bool dragPinnable: false
    property bool mapped: shown
    property var describeCache: ({})

    readonly property bool dragging: dragKey !== ""
    readonly property bool dragRemoving: dragging && dragWasPinned && dragPoint.y < bar.y - 70
    // While dragging, the dock shows where the icon would land.
    readonly property var previewPins: {
        if (!dock.dragging)
            return null;
        const pins = dock.controller.visiblePins;
        const base = DockModel.unpin(pins, dock.dragKey);
        // Keep the icon in the model while it is held outside the dock (it
        // collapses to zero width instead): removing it would destroy the
        // delegate whose MouseArea owns the drag. endDrag() does the unpin.
        if (dock.dragRemoving)
            return pins;
        if (!dock.dragPinnable)
            return pins;
        const x = dock.dragPoint.x - dock.dragRowLeft;
        const slots = base.length + 1;
        if (!dock.dragWasPinned && x > slots * dock.slot + dock.spacing)
            return pins;
        return DockModel.pin(base, dock.dragKey, DockModel.insertionIndex(x, 0, dock.slot, slots));
    }
    readonly property var items: DockModel.buildItems(
        previewPins !== null ? previewPins : controller.visiblePins, controller.windowKeys)
    readonly property var itemByKey: {
        const map = {};
        dock.items.forEach(item => {
            if (item.kind === "app")
                map[item.key] = Object.assign({}, dock.describe(item.key), item);
        });
        return map;
    }
    readonly property var menuInfo: menuKey !== "" ? (itemByKey[menuKey] || describe(menuKey)) : null
    readonly property var menuWindows: menuKey !== "" ? controller.windowsOf(menuKey) : []

    function describe(key: string): var {
        if (!dock.describeCache[key])
            dock.describeCache[key] = dock.controller.describe(key);
        return dock.describeCache[key];
    }

    function hoverChanged(icon: Item, hovered: bool): void {
        if (hovered) {
            hoverClear.stop();
            dock.hoveredIcon = icon;
        } else if (dock.hoveredIcon === icon) {
            hoverClear.restart();
        }
    }

    function activate(key: string, icon: Item): void {
        dock.closeMenu();
        if (dock.controller.activateApp(key) === "launch")
            icon.bounce();
    }

    function launch(key: string, icon: Item): void {
        dock.closeMenu();
        if (!dock.describe(key).pinnable)
            return;
        dock.controller.launch(key);
        if (icon && icon.windowCount === 0)
            icon.bounce();
    }

    function openMenu(key: string, icon: Item): void {
        dock.menuAnchorX = icon.mapToItem(dock.contentItem, icon.width / 2, 0).x;
        dock.menuKey = key;
        menuBox.forceActiveFocus();
    }

    function closeMenu(): void {
        dock.menuKey = "";
    }

    function beginDrag(key: string): void {
        dock.closeMenu();
        dock.dragWasPinned = dock.controller.visiblePins.indexOf(key) !== -1;
        dock.dragPinnable = dock.describe(key).pinnable;
        dock.dragRowLeft = row.mapToItem(dock.contentItem, 0, 0).x;
        dock.dragKey = key;
    }

    function updateDrag(point: point): void {
        dock.dragPoint = point;
    }

    // Called after the release handler has returned (DockIcon defers it), so
    // the unpin may remove the dragged icon's delegate safely.
    function endDrag(): void {
        if (!dock.dragging)
            return;
        const pins = dock.controller.visiblePins;
        const next = dock.dragRemoving ? DockModel.unpin(pins, dock.dragKey) : dock.previewPins;
        // Save first: the preview then equals the saved order, so clearing the
        // drag changes nothing on screen.
        if (next !== null && JSON.stringify(next) !== JSON.stringify(pins))
            dock.controller.setVisibleOrder(next);
        dock.dragKey = "";
    }

    function cancelDrag(): void {
        dock.dragKey = "";
    }

    // Applies the difference between the model and `items` in place, so
    // delegates move (and animate) instead of being recreated.
    function syncModel(): void {
        const current = [];
        for (let i = 0; i < slots.count; i++)
            current.push(slots.get(i).key);
        const kinds = {};
        dock.items.forEach(item => kinds[item.key] = item.kind);
        DockModel.diffKeys(current, dock.items.map(item => item.key)).forEach(op => {
            if (op.op === "remove")
                slots.remove(op.at, 1);
            else if (op.op === "move")
                slots.move(op.from, op.to, 1);
            else
                slots.insert(op.at, { key: op.key, kind: kinds[op.key] });
        });
    }

    onItemsChanged: syncModel()
    Component.onCompleted: syncModel()
    onShownChanged: {
        if (shown) {
            mapped = true;
            return;
        }
        // An unmapped surface gets no hover-exit or release, so settle
        // anything pointer-driven now rather than on the next show.
        closeMenu();
        cancelDrag();
        hoverClear.stop();
        hoveredIcon = null;
    }

    Connections {
        target: dock.controller

        function onApplicationsChanged(): void {
            dock.describeCache = {};
        }
    }

    anchors {
        left: true
        right: true
        bottom: true
    }
    implicitHeight: headroom + barHeight + bottomMargin
    exclusiveZone: shown ? barHeight + bottomMargin : 0
    color: "transparent"
    visible: mapped
    WlrLayershell.namespace: "quickshell-dock"
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.keyboardFocus: menuKey !== "" ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    mask: Region {
        item: bar

        Region {
            item: dock.menuKey !== "" ? menuBox : null
        }
    }

    HyprlandFocusGrab {
        windows: [dock]
        active: dock.menuKey !== ""
        onCleared: dock.closeMenu()
    }

    Timer {
        id: hoverClear

        interval: 90
        onTriggered: dock.hoveredIcon = null
    }

    ListModel {
        id: slots
    }

    // Slides the bar below the screen edge when hidden.
    property real hideOffset: shown ? 0 : barHeight + bottomMargin + 40

    Behavior on hideOffset {
        NumberAnimation {
            duration: dock.shown ? 160 : 120
            easing.type: dock.shown ? Easing.OutBack : Easing.InCubic
            easing.overshoot: 0.8
            onRunningChanged: if (!running && !dock.shown) dock.mapped = false
        }
    }

    RectangularShadow {
        anchors.fill: bar
        offset.y: 5
        radius: bar.radius
        blur: 22
        spread: -2
        color: Qt.alpha("#000000", 0.2)
    }

    Rectangle {
        id: bar

        x: Math.round((dock.width - width) / 2)
        y: dock.headroom + dock.hideOffset
        // At least a third of the screen, so a few pinned apps still sit on
        // a substantial shelf; the icons stay centred within it.
        width: Math.max(row.implicitWidth + 2 * dock.padX, Math.round(dock.width * dock.minWidthFraction))
        height: dock.barHeight
        radius: 24
        color: Qt.alpha(Qt.tint(dock.colors.background, Qt.alpha(dock.colors.surface, 0.5)),
            dock.theme.light ? 0.14 : 0.16)
        border.width: 1
        border.color: dock.theme.light ? Qt.alpha("#000000", 0.08) : Qt.alpha("#ffffff", 0.11)
        visible: slots.count > 0

        Behavior on width { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }

        // A click on the bar outside any icon dismisses an open menu (it is
        // inside the focus grab, so the grab alone would not).
        MouseArea {
            anchors.fill: parent
            enabled: dock.menuKey !== ""
            onClicked: dock.closeMenu()
        }

        // Top-edge highlight that sells the glass.
        Rectangle {
            x: bar.radius * 0.7
            y: 1
            width: bar.width - 2 * x
            height: 1
            color: Qt.alpha("#ffffff", dock.theme.light ? 0.22 : 0.10)
        }

        Row {
            id: row

            anchors.horizontalCenter: parent.horizontalCenter
            y: dock.padTop
            spacing: dock.spacing

            move: Transition {
                NumberAnimation { properties: "x"; duration: 220; easing.type: Easing.OutCubic }
            }
            add: Transition {
                NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 200 }
                NumberAnimation { property: "scale"; from: 0.6; to: 1; duration: 260; easing.type: Easing.OutBack }
            }

            Repeater {
                model: slots

                delegate: DelegateChooser {
                    role: "kind"

                    DelegateChoice {
                        roleValue: "app"

                        DockIcon {
                            info: dock.itemByKey[key] || null
                            colors: dock.colors
                            host: dock
                            iconSize: dock.iconSize
                            liftDistance: dock.liftDistance
                        }
                    }

                    DelegateChoice {
                        roleValue: "separator"

                        Item {
                            width: 9
                            height: dock.iconSize + 8

                            Rectangle {
                                anchors.horizontalCenter: parent.horizontalCenter
                                y: 5
                                width: 1
                                height: dock.iconSize - 8
                                color: dock.theme.light ? Qt.alpha("#000000", 0.14) : Qt.alpha("#ffffff", 0.16)
                            }
                        }
                    }
                }
            }
        }
    }

    // ---- tooltip ------------------------------------------------------

    Rectangle {
        id: tooltip

        readonly property var info: dock.hoveredIcon ? dock.itemByKey[dock.hoveredIcon.key] : null
        readonly property bool wanted: info !== null && info !== undefined && !dock.dragging && dock.menuKey === ""
        property real targetX: 0

        x: Math.round(targetX - width / 2)
        y: bar.y - dock.liftDistance - 14 - height
        width: label.implicitWidth + 22
        height: 26
        radius: 8
        color: Qt.alpha(dock.colors.background, 0.92)
        border.width: 1
        border.color: Qt.alpha("#ffffff", 0.10)
        opacity: wanted ? 1 : 0
        visible: opacity > 0

        Behavior on opacity { NumberAnimation { duration: 120 } }
        Behavior on targetX {
            enabled: tooltip.opacity > 0.5
            NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
        }

        Connections {
            target: dock

            function onHoveredIconChanged(): void {
                if (dock.hoveredIcon)
                    tooltip.targetX = dock.hoveredIcon.mapToItem(dock.contentItem, dock.hoveredIcon.width / 2, 0).x;
            }
        }

        Text {
            id: label

            anchors.centerIn: parent
            text: tooltip.info ? DockModel.tooltipLabel(tooltip.info.name, tooltip.info.windowCount) : ""
            color: dock.colors.text
            font.family: "Inter"
            font.pixelSize: 12
            font.weight: Font.Medium
        }
    }

    // ---- drag ghost ---------------------------------------------------

    Item {
        id: ghost

        readonly property var info: dock.dragging ? dock.describe(dock.dragKey) : null

        visible: dock.dragging
        x: dock.dragPoint.x - dock.iconSize / 2
        y: dock.dragPoint.y - dock.iconSize / 2
        width: dock.iconSize
        height: dock.iconSize
        opacity: dock.dragRemoving ? 0.55 : 1
        scale: dock.dragRemoving ? 0.9 : 1.06

        Behavior on opacity { NumberAnimation { duration: 140 } }
        Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

        Image {
            anchors.centerIn: parent
            readonly property var fitOffset: dock.iconFit.offsetFor(String(source), width)
            anchors.horizontalCenterOffset: fitOffset.x
            anchors.verticalCenterOffset: fitOffset.y
            width: DockModel.iconPixels(dock.iconSize, dock.iconFit.scaleFor(String(source)) * (ghost.info ? ghost.info.iconAdjust : 1))
            height: width
            source: ghost.info ? ghost.info.icon : ""
            sourceSize: Qt.size(DockModel.decodePixels(width, Screen.devicePixelRatio),
                                DockModel.decodePixels(width, Screen.devicePixelRatio))
            smooth: true
            mipmap: true
            layer.enabled: true
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowOpacity: 0.5
                shadowBlur: 1
                shadowVerticalOffset: 12
            }
        }

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.top
            anchors.bottomMargin: 10
            visible: dock.dragRemoving
            width: removeLabel.implicitWidth + 20
            height: 26
            radius: 8
            color: Qt.alpha(dock.colors.background, 0.92)
            border.width: 1
            border.color: Qt.alpha(dock.colors.accent, 0.35)

            Text {
                id: removeLabel

                anchors.centerIn: parent
                text: "Remove from Dock"
                color: dock.colors.text
                font.family: "Inter"
                font.pixelSize: 12
                font.weight: Font.Medium
            }
        }
    }

    // ---- context menu -------------------------------------------------

    Rectangle {
        id: menuBox

        visible: dock.menuKey !== ""
        focus: visible
        width: 260
        height: menuColumn.implicitHeight + 12
        x: Math.round(Math.max(8, Math.min(dock.width - width - 8, dock.menuAnchorX - width / 2)))
        y: bar.y - dock.liftDistance - 12 - height
        radius: 13
        color: Qt.alpha(dock.colors.background, 0.9)
        border.width: 1
        border.color: dock.theme.light ? Qt.alpha("#000000", 0.12) : Qt.alpha("#ffffff", 0.12)

        Keys.onEscapePressed: dock.closeMenu()

        Column {
            id: menuColumn

            x: 6
            y: 6
            width: parent.width - 12
            spacing: 1

            Text {
                visible: dock.menuWindows.length > 0
                leftPadding: 10
                topPadding: 6
                bottomPadding: 4
                text: "WINDOWS"
                color: dock.colors.text_dim
                font.family: "Inter"
                font.pixelSize: 11
                font.weight: Font.DemiBold
                font.letterSpacing: 0.6
            }

            Repeater {
                model: dock.menuWindows.slice(0, 12)

                MenuRow {
                    required property var modelData

                    width: menuColumn.width
                    colors: dock.colors
                    lead: modelData.focused ? "dot-active" : "dot"
                    text: modelData.toplevel.title || (dock.menuInfo ? dock.menuInfo.name : "")
                    onTriggered: {
                        dock.closeMenu();
                        modelData.toplevel.activate();
                    }
                }
            }

            MenuSeparator {
                visible: dock.menuWindows.length > 0 && dock.menuInfo !== null && dock.menuInfo.pinnable
            }

            MenuRow {
                visible: dock.menuInfo !== null && dock.menuInfo.pinnable
                width: menuColumn.width
                colors: dock.colors
                text: "New Window"
                onTriggered: dock.launch(dock.menuKey, null)
            }

            MenuRow {
                visible: dock.menuInfo !== null && dock.menuInfo.pinnable
                width: menuColumn.width
                colors: dock.colors
                lead: dock.controller.pins.indexOf(dock.menuKey) !== -1 ? "check" : ""
                text: "Keep in Dock"
                onTriggered: {
                    const key = dock.menuKey;
                    dock.closeMenu();
                    dock.controller.setPinned(key, dock.controller.pins.indexOf(key) === -1);
                }
            }

            MenuSeparator {
                visible: dock.menuWindows.length > 0
            }

            MenuRow {
                visible: dock.menuWindows.length > 0
                width: menuColumn.width
                colors: dock.colors
                text: dock.menuWindows.length > 1 ? "Close " + dock.menuWindows.length + " Windows" : "Close Window"
                onTriggered: {
                    const key = dock.menuKey;
                    dock.closeMenu();
                    dock.controller.closeAll(key);
                }
            }
        }
    }

    component MenuSeparator: Item {
        width: menuColumn.width
        height: 11

        Rectangle {
            anchors.centerIn: parent
            width: parent.width - 16
            height: 1
            color: dock.theme.light ? Qt.alpha("#000000", 0.08) : Qt.alpha("#ffffff", 0.09)
        }
    }

    IconFit {
        id: iconFitItem
    }
}
