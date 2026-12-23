import QtQuick 2.6
import Sailfish.Silica 1.0

// Icon in a shaded circle, for actions such as up, stop, play and mute.
MouseArea {
    id: button
    property var mdiIcons
    property string iconName: ""
    // Tints the button, for modes that are switched on.
    property bool active: false
    property real size: Theme.itemSizeSmall

    width: size
    height: size
    opacity: !enabled ? 0.35 : (pressed ? 0.6 : 1.0)

    Rectangle {
        anchors.fill: parent
        radius: width / 2
        color: Theme.rgba(button.active ? Theme.highlightColor : Theme.primaryColor,
                          button.active ? 0.35 : 0.15)
    }

    MdiIcon {
        anchors.centerIn: parent
        mdiIcons: button.mdiIcons
        name: button.iconName
        width: Math.round(button.size * 0.55)
        iconColor: button.active ? Theme.highlightColor : Theme.primaryColor
    }
}
