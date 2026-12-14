import QtQuick
import org.kde.plasma.plasmoid

WallpaperItem {
    id: root

    readonly property bool inverted: root.configuration.Inverted
    readonly property bool reverse: root.configuration.Reverse
    readonly property bool drone: root.configuration.Style !== "classic"
    readonly property int secs: Math.max(1, cfgNum(root.configuration.RotationSeconds, 5))
    readonly property int turns: Math.max(2, cfgNum(root.configuration.Turns, 8))
    // Fall back to defaults if a setting is missing (e.g. saved by an older version)
    function cfgNum(v, d) { const n = Number(v); return (v === undefined || v === "" || isNaN(n)) ? d : n }
    readonly property real wobble: Math.max(0, cfgNum(root.configuration.Wobble, 100)) / 100

    onReverseChanged: spin.restart()
    onSecsChanged: spin.restart()

    // Drawn entirely on the GPU; see contents/shaders/spiral.frag
    ShaderEffect {
        anchors.fill: parent
        property size res: Qt.size(width, height)
        property real angle: 0
        property real drone: root.drone ? 1 : 0
        property real turns: root.turns
        property real inverted: root.inverted ? 1 : 0
        property real wobble: root.wobble
        fragmentShader: Qt.resolvedUrl("../shaders/spiral.frag.qsb")

        NumberAnimation on angle {
            id: spin
            from: 0
            to: root.reverse ? -2 * Math.PI : 2 * Math.PI
            duration: root.secs * 1000
            loops: Animation.Infinite
            running: true
        }
    }
}
