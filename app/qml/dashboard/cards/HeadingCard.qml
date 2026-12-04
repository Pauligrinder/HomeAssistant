import QtQuick 2.6
import Sailfish.Silica 1.0
import ".."

CardChrome {
    id: root
    showBackground: false
    tapEnabled: true
    // Sit lower, on the section the title belongs to, instead of floating in the gap.
    contentTopMargin: Theme.paddingLarge
    contentBottomMargin: Theme.paddingSmall

    Row {
        width: parent.width
        spacing: Theme.paddingMedium

        MdiIcon {
            id: headingIcon
            visible: !!(card && card.icon && String(card.icon).length > 0)
            anchors.verticalCenter: parent.verticalCenter
            mdiIcons: root.mdiIcons
            name: card && card.icon ? card.icon : ""
            iconColor: Theme.highlightColor
            width: Theme.iconSizeMedium
        }

        Label {
            width: parent.width - (headingIcon.visible
                                   ? Theme.iconSizeMedium + Theme.paddingMedium : 0)
            anchors.verticalCenter: parent.verticalCenter
            text: (card && (card.heading || card.title)) ? (card.heading || card.title) : ""
            color: Theme.highlightColor
            font.pixelSize: (card && card.heading_style === "subtitle")
                            ? Theme.fontSizeSmall : Theme.fontSizeMedium
            font.bold: true
            wrapMode: Text.Wrap
        }
    }
}
