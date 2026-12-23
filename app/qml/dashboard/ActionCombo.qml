import QtQuick 2.6
import Sailfish.Silica 1.0

// Dropdown for an entity option such as a light effect or an HVAC mode. It
// always shows what Home Assistant reports, not what was tapped last.
ComboBox {
    id: box
    property var options: []
    property string current: ""
    // Turns "heat_cool" into "Heat cool". Leave off for names given by the device.
    property bool prettify: true
    // Long lists open on their own page, which keeps references to the menu
    // items. The model is therefore only replaced when the options really change.
    property var stableOptions: []
    signal picked(string option)

    width: parent ? parent.width : Screen.width
    visible: stableOptions.length > 0
    automaticSelection: false
    value: box.current.length ? box.optionLabel(box.current) : "—"

    function optionLabel(option) {
        var text = String(option)
        if (!box.prettify)
            return text
        text = text.replace(/_/g, " ")
        return text.charAt(0).toUpperCase() + text.slice(1)
    }

    function sync() {
        var next = []
        var source = box.options
        if (source && typeof source !== "string" && source.length) {
            for (var i = 0; i < source.length; ++i)
                next.push(String(source[i]))
        }
        if (JSON.stringify(next) !== JSON.stringify(box.stableOptions))
            box.stableOptions = next
        box.currentIndex = box.stableOptions.indexOf(box.current)
    }

    onOptionsChanged: box.sync()
    onCurrentChanged: box.sync()
    Component.onCompleted: box.sync()

    menu: ContextMenu {
        Repeater {
            model: box.stableOptions
            MenuItem {
                text: box.optionLabel(modelData)
                onClicked: box.picked(String(modelData))
            }
        }
    }
}
