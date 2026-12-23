import QtQuick 2.6
import Sailfish.Silica 1.0

Page {
    id: page
    property var hassClient
    readonly property string projectUrl: "https://github.com/Pauligrinder/HomeAssistant"

    SilicaFlickable {
        anchors.fill: parent
        contentHeight: column.height + Theme.paddingLarge

        VerticalScrollDecorator {}

        Column {
            id: column
            width: parent.width
            spacing: Theme.paddingMedium

            PageHeader {
                title: i18n.translation("about_helmsman")
            }

            Image {
                anchors.horizontalCenter: parent.horizontalCenter
                width: Theme.iconSizeExtraLarge
                height: width
                sourceSize.width: width
                sourceSize.height: height
                source: "/usr/share/icons/hicolor/172x172/apps/harbour-helmsman.png"
            }

            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                font.pixelSize: Theme.fontSizeLarge
                color: Theme.highlightColor
                text: i18n.translation("helmsman")
            }

            DetailItem {
                label: i18n.translation("version")
                value: page.hassClient ? page.hassClient.appVersion : ""
            }

            DetailItem {
                label: i18n.translation("author")
                value: "Pauligrinder"
            }

            Button {
                anchors.horizontalCenter: parent.horizontalCenter
                text: i18n.translation("open_on_github")
                onClicked: Qt.openUrlExternally(page.projectUrl)
            }
        }
    }
}
