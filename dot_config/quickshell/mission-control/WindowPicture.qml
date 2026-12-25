import QtQuick
import QtQuick.Effects
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Widgets
import "Protocol.js" as Protocol

// A live picture of one window, part way between its real place and its place
// in the spread.
Item {
    id: picture

    required property var win
    required property int order
    required property real progress
    required property real originX
    required property real originY
    required property bool selected
    required property bool settled
    required property color accent
    required property color surface
    required property color text

    signal arrived
    signal hovered
    signal chosen

    readonly property var toplevel: Hyprland.toplevels.values.find(
        candidate => "0x" + candidate.address.replace(/^0x/, "") === picture.win.address) || null
    readonly property real shrink: width / win.from.w
    property bool counted: false

    x: Protocol.lerp(win.from.x, win.to.x, progress) - originX
    y: Protocol.lerp(win.from.y, win.to.y, progress) - originY
    width: Protocol.lerp(win.from.w, win.to.w, progress)
    height: Protocol.lerp(win.from.h, win.to.h, progress)
    // The chosen window lands on top, where it will really be.
    z: selected ? 1000000 : order
    // Background tabs and hidden windows have no place on screen to come from.
    opacity: win.visible || (selected && !settled) ? 1 : progress

    // Hyprland fails a capture when the window is changing size, and the view
    // then stays empty without a signal. Clearing the source for a tick and
    // setting it again starts afresh.
    Timer {
        id: retry
        property bool pausing: false
        property int left: 20
        interval: pausing ? 1 : 80
        repeat: true
        running: !view.hasContent && left > 0
        onTriggered: {
            pausing = !pausing;
            if (!pausing)
                left--;
        }
        onRunningChanged: if (!running) pausing = false
    }

    RectangularShadow {
        anchors.fill: clip
        radius: clip.radius
        blur: 30
        offset.y: 8
        color: Qt.rgba(0, 0, 0, 0.45)
        opacity: picture.progress
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: -4
        radius: clip.radius + 4
        color: "transparent"
        border.width: 4
        border.color: picture.accent
        visible: picture.selected && picture.settled
    }

    ClippingRectangle {
        id: clip
        anchors.fill: parent
        // Hyprland's decoration.rounding (hypr/hyprland.lua), to scale.
        radius: 10 * picture.shrink
        // What shows if the window yields no picture.
        color: view.hasContent ? "transparent" : picture.surface

        ScreencopyView {
            id: view
            anchors.fill: parent
            captureSource: picture.toplevel && !retry.pausing ? picture.toplevel.wayland : null
            // Moving pictures keep their first frame: capturing every window
            // again on every frame is what would make the movement stutter.
            live: picture.settled && picture.progress === 1
            onHasContentChanged: {
                if (hasContent && !picture.counted) {
                    picture.counted = true;
                    picture.arrived();
                }
            }
        }
    }

    // The title of the window under the pointer.
    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 14
        width: Math.min(title.implicitWidth + 24, picture.width - 16)
        height: title.implicitHeight + 12
        radius: height / 2
        color: Qt.alpha(picture.surface, 0.92)
        visible: picture.selected && picture.settled && title.text !== ""
        opacity: picture.progress

        Text {
            id: title
            anchors.centerIn: parent
            width: Math.min(implicitWidth, parent.width - 24)
            text: picture.toplevel ? picture.toplevel.title : ""
            textFormat: Text.PlainText
            color: picture.text
            font.pixelSize: 14
            elide: Text.ElideRight
        }
    }

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        enabled: picture.settled
        cursorShape: Qt.PointingHandCursor
        // Not on the way: windows gliding under the pointer would light up in turn.
        readonly property bool pointed: containsMouse && picture.progress === 1
        onPointedChanged: if (pointed) picture.hovered()
        onClicked: picture.chosen()
    }
}
