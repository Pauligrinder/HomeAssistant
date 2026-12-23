import QtQuick 2.6
import Sailfish.Silica 1.0

// Slider that follows Home Assistant's value until it is dragged, and reports
// the new value once on release.
Slider {
    id: slider
    property real remoteValue: NaN
    property string suffix: "%"
    signal committed(real newValue)

    width: parent ? parent.width : Screen.width
    minimumValue: 0
    maximumValue: 100
    stepSize: 1
    valueText: Math.round(value) + slider.suffix

    Binding {
        target: slider
        property: "value"
        when: !slider.down
        value: isFinite(slider.remoteValue)
               ? Math.max(slider.minimumValue, Math.min(slider.maximumValue, slider.remoteValue))
               : slider.minimumValue
    }

    onReleased: slider.committed(slider.value)
}
