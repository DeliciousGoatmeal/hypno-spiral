import QtQuick
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami

Kirigami.FormLayout {
    id: page

    property string cfg_Style
    property alias cfg_Inverted: invertBox.checked
    property alias cfg_Reverse: reverseBox.checked
    property alias cfg_RotationSeconds: secsBox.value
    property alias cfg_Turns: turnsBox.value
    property alias cfg_Wobble: wobbleBox.value

    QQC2.ComboBox {
        id: styleBox
        Kirigami.FormData.label: "Style:"
        textRole: "text"
        valueRole: "value"
        model: [
            { text: "Drone (wide bow-tie)", value: "drone" },
            { text: "Classic (round)", value: "classic" }
        ]
        Component.onCompleted: currentIndex = Math.max(0, indexOfValue(page.cfg_Style))
        onActivated: page.cfg_Style = currentValue
    }
    QQC2.CheckBox {
        id: invertBox
        Kirigami.FormData.label: "Colors:"
        text: "Inverted (white spiral on black)"
    }
    QQC2.CheckBox {
        id: reverseBox
        Kirigami.FormData.label: "Direction:"
        text: "Reverse spin"
    }
    QQC2.SpinBox {
        id: secsBox
        Kirigami.FormData.label: "Seconds per rotation:"
        from: 1
        to: 120
    }
    QQC2.SpinBox {
        id: turnsBox
        Kirigami.FormData.label: "Spiral turns:"
        from: 2
        to: 30
    }
    QQC2.SpinBox {
        id: wobbleBox
        Kirigami.FormData.label: "Wobble (%):"
        from: 0
        to: 200
        stepSize: 10
    }
}
