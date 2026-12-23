import QtQuick 2.6
import Sailfish.Silica 1.0

// Text buttons for a list of { id, label } actions, two on each row.
Flow {
    id: buttons
    property var actions: []
    // Replaced only when the list changes, so a state update cannot destroy a
    // button that is being pressed.
    property var stableActions: []
    signal triggered(string action)

    x: Theme.horizontalPageMargin
    width: (parent ? parent.width : Screen.width) - 2 * x
    spacing: Theme.paddingMedium
    visible: stableActions.length > 0

    function sync() {
        var next = buttons.actions || []
        if (JSON.stringify(next) !== JSON.stringify(buttons.stableActions))
            buttons.stableActions = next
    }

    onActionsChanged: buttons.sync()
    Component.onCompleted: buttons.sync()

    Repeater {
        model: buttons.stableActions
        Button {
            readonly property bool wide: buttons.stableActions.length % 2 === 1
                                         && index === buttons.stableActions.length - 1
            width: wide ? buttons.width
                        : Math.floor((buttons.width - buttons.spacing) / 2)
            text: modelData.label
            onClicked: buttons.triggered(modelData.id)
        }
    }
}
