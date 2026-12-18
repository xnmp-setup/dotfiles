import QtQuick
import QtQuick.Effects
import QtQuick.Window
import "DockModel.js" as DockModel

// One app in the dock: the icon, its running indicator, hover lift, launch
// bounce, and the pointer handling that turns into a click or a drag.
// It only reports intent to the dock (`dock.*`); the dock owns drag state,
// the tooltip and the menu.
Item {
    id: icon

    required property string key
    required property var info       // { name, icon, iconAdjust, pinnable, windowCount, focused, pinned }
    required property var colors
    required property var host
    required property int iconSize
    required property int liftDistance

    readonly property bool hovered: mouse.containsMouse && !host.dragging
    readonly property bool dragged: host.dragKey === key
    readonly property bool menuOpen: host.menuKey === key
    readonly property bool raised: (hovered || menuOpen) && !dragged
    readonly property int windowCount: info ? info.windowCount : 0

    // Collapses while being dragged off the dock to unpin, so the gap closes
    // without the delegate (and its pointer grab) being destroyed.
    implicitWidth: dragged && host.dragRemoving ? 0 : iconSize
    clip: implicitWidth < iconSize

    Behavior on implicitWidth { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
    implicitHeight: iconSize + 8

    function bounce(): void {
        bounceAnim.restart();
    }

    // Stop bouncing as soon as the launched app opens its first window.
    // Safety net: if the delegate goes away mid-drag (app uninstalled, model
    // reset), the release never arrives here, so drop the drag rather than
    // leave the dock stuck in drag mode.
    Component.onDestruction: if (mouse.dragStarted) host.cancelDrag()

    onWindowCountChanged: if (windowCount > 0 && bounceAnim.running) bounceAnim.stop()
    onHoveredChanged: icon.host.hoverChanged(icon, hovered)

    Item {
        id: tile

        width: icon.iconSize
        height: icon.iconSize
        // The lift is a translation, not a size change: neighbours never move.
        y: icon.raised ? -icon.liftDistance : 0
        scale: mouse.pressed && !icon.host.dragging ? 0.93 : 1
        opacity: icon.dragged ? 0 : 1

        Behavior on y {
            enabled: !bounceAnim.running
            NumberAnimation { duration: 220; easing.type: Easing.OutBack; easing.overshoot: 1.6 }
        }
        Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 120 } }

        Image {
            id: image

            anchors.centerIn: parent
            readonly property var fitOffset: icon.host.iconFit.offsetFor(String(source), width)
            anchors.horizontalCenterOffset: fitOffset.x
            anchors.verticalCenterOffset: fitOffset.y
            width: DockModel.iconPixels(icon.iconSize, icon.host.iconFit.scaleFor(String(source)) * (icon.info ? icon.info.iconAdjust : 1))
            height: width
            visible: status === Image.Ready
            source: icon.info ? icon.info.icon : ""
            readonly property int decodePixels: DockModel.decodePixels(width, Screen.devicePixelRatio)

            sourceSize: Qt.size(decodePixels, decodePixels)
            fillMode: Image.PreserveAspectFit
            smooth: true
            mipmap: true
            asynchronous: true
            onStatusChanged: if (status === Image.Ready) icon.host.iconFit.measure(String(source))
            layer.enabled: true
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: "#000000"
                shadowOpacity: icon.raised ? 0.5 : 0.38
                shadowBlur: icon.raised ? 0.9 : 0.55
                shadowVerticalOffset: icon.raised ? 10 : 4
                brightness: icon.raised ? 0.06 : 0
                autoPaddingEnabled: true

                Behavior on shadowOpacity { NumberAnimation { duration: 180 } }
                Behavior on shadowBlur { NumberAnimation { duration: 180 } }
                Behavior on shadowVerticalOffset { NumberAnimation { duration: 180 } }
                Behavior on brightness { NumberAnimation { duration: 180 } }
            }
        }

        // No icon anywhere in the theme: a lettered tile, never a blank gap.
        Rectangle {
            anchors.fill: parent
            anchors.margins: 4
            visible: image.status !== Image.Ready
            radius: 11
            color: Qt.tint(icon.colors.surface, Qt.alpha(icon.colors.accent, 0.25))
            border.width: 1
            border.color: Qt.alpha(icon.colors.text, 0.12)

            Text {
                anchors.centerIn: parent
                text: icon.info && icon.info.name ? icon.info.name.charAt(0).toUpperCase() : "?"
                color: icon.colors.text
                font.family: "Inter"
                font.pixelSize: icon.iconSize * 0.42
                font.weight: Font.DemiBold
            }
        }
    }

    // Running indicator: a pill per running app, widening into a glowing accent
    // pill for the focused one. The bar is translucent glass over whatever
    // wallpaper sits behind it, so the inactive pill uses a bright fill with a
    // dark contrast shadow instead of `colors.text` (which vanishes on dark
    // wallpapers under light themes).
    Rectangle {
        id: indicator

        readonly property bool focused: Boolean(icon.info && icon.info.focused)

        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        height: 4
        radius: 2
        width: focused ? 14 : (icon.windowCount > 0 ? 6 : 0)
        opacity: width > 0 ? 1 : 0
        color: focused ? icon.colors.accent : Qt.alpha("#ffffff", 0.92)

        Behavior on width { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 200 } }
        Behavior on color { ColorAnimation { duration: 200 } }
    }

    RectangularShadow {
        anchors.fill: indicator
        z: -1
        visible: indicator.width > 0 && indicator.opacity > 0
        opacity: indicator.opacity
        radius: indicator.radius
        blur: indicator.focused ? 8 : 4
        spread: indicator.focused ? 0 : 1
        color: indicator.focused
            ? Qt.alpha(icon.colors.accent, 0.75)
            : Qt.alpha("#000000", 0.6)

        Behavior on blur { NumberAnimation { duration: 200 } }
        Behavior on spread { NumberAnimation { duration: 200 } }
        Behavior on color { ColorAnimation { duration: 200 } }
    }

    SequentialAnimation {
        id: bounceAnim

        loops: 3
        NumberAnimation { target: tile; property: "y"; to: -icon.liftDistance * 2; duration: 260; easing.type: Easing.OutQuad }
        NumberAnimation { target: tile; property: "y"; to: 0; duration: 260; easing.type: Easing.InQuad }
        onStopped: tile.y = Qt.binding(() => icon.raised ? -icon.liftDistance : 0)
    }

    MouseArea {
        id: mouse

        property point pressPoint
        property bool dragStarted: false
        // A release that ends a drag still produces a click; swallow it.
        property bool suppressClick: false

        anchors.fill: parent
        // Hover extends over the lifted tile too, so the icon does not drop
        // back the moment the pointer follows it up.
        anchors.topMargin: -icon.liftDistance
        hoverEnabled: true
        preventStealing: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor

        onPressed: event => {
            pressPoint = Qt.point(event.x, event.y);
            dragStarted = false;
            suppressClick = false;
        }
        onPositionChanged: event => {
            if (!(event.buttons & Qt.LeftButton))
                return;
            const moved = Math.hypot(event.x - pressPoint.x, event.y - pressPoint.y);
            if (!dragStarted && moved > 6) {
                dragStarted = true;
                icon.host.beginDrag(icon.key);
            }
            if (dragStarted)
                icon.host.updateDrag(mapToItem(icon.host.contentItem, event.x, event.y));
        }
        onReleased: event => {
            if (dragStarted) {
                dragStarted = false;
                suppressClick = true;
                // Deferred: ending the drag may unpin this icon and remove its
                // delegate, which must not happen inside its own handler.
                Qt.callLater(icon.host.endDrag);
            }
        }
        onCanceled: {
            if (dragStarted) {
                dragStarted = false;
                icon.host.cancelDrag();
            }
        }
        onClicked: event => {
            if (suppressClick) {
                suppressClick = false;
                return;
            }
            if (event.button === Qt.RightButton)
                icon.host.openMenu(icon.key, icon);
            else if (event.button === Qt.MiddleButton)
                icon.host.launch(icon.key, icon);
            else
                icon.host.activate(icon.key, icon);
        }
    }
}
