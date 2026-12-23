import QtQuick 2.6
import Sailfish.Silica 1.0

// Round minus and plus buttons with the value they change between them.
Column {
    id: stepper
    property var mdiIcons
    property string valueText: ""
    property string caption: ""
    signal step(int direction)

    width: parent ? parent.width : Screen.width

    Row {
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: Theme.paddingLarge

        RoundIconButton {
            anchors.verticalCenter: parent.verticalCenter
            mdiIcons: stepper.mdiIcons
            iconName: "mdi:minus"
            onClicked: stepper.step(-1)
        }
        Label {
            anchors.verticalCenter: parent.verticalCenter
            // Fixed minimum, so the buttons stay put while the digits change.
            width: Math.max(implicitWidth, Theme.itemSizeHuge * 1.4)
            horizontalAlignment: Text.AlignHCenter
            font.pixelSize: Theme.fontSizeHuge
            text: stepper.valueText
        }
        RoundIconButton {
            anchors.verticalCenter: parent.verticalCenter
            mdiIcons: stepper.mdiIcons
            iconName: "mdi:plus"
            onClicked: stepper.step(1)
        }
    }

    Label {
        x: Theme.horizontalPageMargin
        width: parent.width - 2 * x
        visible: text.length > 0
        horizontalAlignment: Text.AlignHCenter
        font.pixelSize: Theme.fontSizeSmall
        color: Theme.secondaryColor
        truncationMode: TruncationMode.Fade
        text: stepper.caption
    }
}
