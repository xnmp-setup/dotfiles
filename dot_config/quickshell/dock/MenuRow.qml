import QtQuick
import QtQuick.Shapes

// One row of the dock's context menu.
Item {
    id: row

    required property var colors
    property string text: ""
    property string trailing: ""
    // "", "dot", "dot-active", "check"
    property string lead: ""
    property bool highlighted: area.containsMouse

    signal triggered

    implicitWidth: 248
    implicitHeight: 32

    Rectangle {
        anchors.fill: parent
        radius: 8
        color: row.highlighted ? Qt.alpha(row.colors.accent, 0.16) : "transparent"

        Behavior on color { ColorAnimation { duration: 90 } }
    }

    Item {
        id: leadSlot

        anchors.left: parent.left
        anchors.leftMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        width: row.lead === "" ? 0 : 16
        height: 16

        Rectangle {
            anchors.centerIn: parent
            visible: row.lead === "dot" || row.lead === "dot-active"
            width: 6
            height: 6
            radius: 3
            color: row.lead === "dot-active" ? row.colors.accent : Qt.alpha(row.colors.text, 0.55)
        }

        Shape {
            anchors.fill: parent
            visible: row.lead === "check"
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                strokeColor: row.colors.accent
                strokeWidth: 2
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin
                startX: 3; startY: 8.5
                PathLine { x: 6.5; y: 12 }
                PathLine { x: 13; y: 4.5 }
            }
        }
    }

    Text {
        anchors.left: leadSlot.right
        anchors.leftMargin: row.lead === "" ? 0 : 8
        anchors.right: trailingText.left
        anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        text: row.text
        elide: Text.ElideRight
        color: row.colors.text
        font.family: "Inter"
        font.pixelSize: 13
    }

    Text {
        id: trailingText

        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        text: row.trailing
        color: row.colors.text_dim
        font.family: "Inter"
        font.pixelSize: 12
    }

    MouseArea {
        id: area

        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: row.triggered()
    }
}
