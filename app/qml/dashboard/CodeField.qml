import QtQuick 2.6
import Sailfish.Silica 1.0

// Code entry for locks and alarm panels. Hidden when no code is needed.
TextField {
    id: field
    // Home Assistant's code_format: "number", "text", a pattern, or empty.
    property string format: ""

    width: parent ? parent.width : Screen.width
    visible: field.format.length > 0
    label: i18n.translation("code")
    placeholderText: label
    echoMode: TextInput.Password
    inputMethodHints: (field.format === "number" || field.format.indexOf("\\d") >= 0)
                      ? Qt.ImhDigitsOnly | Qt.ImhNoPredictiveText
                      : Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase
    EnterKey.iconSource: "image://theme/icon-m-enter-close"
    EnterKey.onClicked: field.focus = false

    // Service data for the entered code. The code is cleared once used.
    function takeCode() {
        var data = {}
        if (field.visible && field.text.length)
            data.code = field.text
        field.text = ""
        field.focus = false
        return data
    }
}
