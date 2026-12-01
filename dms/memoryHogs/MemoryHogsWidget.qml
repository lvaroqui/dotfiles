import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Widgets
import qs.Modules.Plugins

PluginComponent {
    id: root

    property int refreshInterval: pluginData.refreshInterval || 5

    readonly property string script: Qt.resolvedUrl("mem-hogs.py").toString().replace("file://", "")

    // kB, from /proc/meminfo
    property real memTotal: 0
    property real memUsed: 0
    property real swapTotal: 0
    property real swapUsed: 0
    // [{kind: dev|lsp|vm|app, title, detail, kb, swapKb, count, pids, stop}]
    property var groups: []

    readonly property real memRatio: memTotal > 0 ? memUsed / memTotal : 0
    readonly property bool showSwap: swapUsed > 1024 * 1024
    readonly property color pillColor: memRatio >= 0.9 ? Theme.error : (memRatio >= 0.75 || showSwap ? Theme.warning : Theme.surfaceText)

    function fmt(kb) {
        const gb = kb / 1024 / 1024
        return gb >= 10 ? gb.toFixed(0) + "G" : gb >= 1 ? gb.toFixed(1) + "G" : Math.round(kb / 1024) + "M"
    }

    function kindIcon(kind) {
        switch (kind) {
        case "dev": return "terminal"
        case "lsp": return "code"
        case "vm": return "computer"
        default: return "apps"
        }
    }

    function apply(text, withGroups) {
        try {
            const data = JSON.parse(text)
            memTotal = data.memTotal
            memUsed = data.memUsed
            swapTotal = data.swapTotal
            swapUsed = data.swapUsed
            if (withGroups)
                groups = data.groups
        } catch (e) {
            console.warn("memoryHogs:", e)
        }
    }

    function refreshGroups() {
        if (!groupsProcess.running)
            groupsProcess.running = true
    }

    // Key of the group whose stop button waits for a second click. It lives here and not in the
    // delegate, because each refresh rebuilds the delegates and would reset it.
    property string armedKey: ""

    function groupKey(group) {
        return group.kind + "|" + group.title + "|" + (group.pids.length > 0 ? group.pids[0] : (group.stop ?? []).join(" "))
    }

    function arm(group) {
        armedKey = groupKey(group)
        armTimer.restart()
    }

    Timer {
        id: armTimer
        interval: 3000
        onTriggered: root.armedKey = ""
    }

    function canStop(group) {
        return group.pids.length > 0 || (group.stop?.length ?? 0) > 0
    }

    // Runs the group's own stop command when it has one (a clean VM shutdown), else sends SIGTERM
    function kill(group) {
        if (group.stop?.length > 0) {
            Quickshell.execDetached(group.stop)
            vmRefreshTimer.start()
        } else {
            Quickshell.execDetached(["kill", "-TERM"].concat(group.pids.map(String)))
        }
        refreshTimer.start()
    }

    Process {
        id: summaryProcess
        command: ["python3", root.script, "summary"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: root.apply(text, false)
        }
    }

    Process {
        id: groupsProcess
        command: ["python3", root.script]
        stdout: StdioCollector {
            onStreamFinished: root.apply(text, true)
        }
    }

    Timer {
        interval: root.refreshInterval * 1000
        repeat: true
        running: true
        onTriggered: {
            if (!summaryProcess.running)
                summaryProcess.running = true
        }
    }

    // Re-scan shortly after a kill so the list reflects it
    Timer {
        id: refreshTimer
        interval: 800
        onTriggered: root.refreshGroups()
    }

    // A VM takes a few seconds to shut down, so re-scan again later
    Timer {
        id: vmRefreshTimer
        interval: 8000
        onTriggered: root.refreshGroups()
    }

    component Pill: Row {
        spacing: Theme.spacingXS

        DankIcon {
            name: "memory"
            size: root.iconSize
            color: root.pillColor
            anchors.verticalCenter: parent.verticalCenter
        }
        StyledText {
            text: Math.round(root.memRatio * 100) + "%"
            font.pixelSize: Theme.fontSizeSmall
            font.weight: Font.Medium
            color: root.pillColor
            anchors.verticalCenter: parent.verticalCenter
        }
        StyledText {
            visible: root.showSwap
            text: "+" + root.fmt(root.swapUsed)
            font.pixelSize: Theme.fontSizeSmall
            color: Theme.warning
            anchors.verticalCenter: parent.verticalCenter
        }
    }

    horizontalBarPill: Component {
        Pill {}
    }

    verticalBarPill: Component {
        Column {
            spacing: 2

            DankIcon {
                name: "memory"
                size: root.iconSize
                color: root.pillColor
                anchors.horizontalCenter: parent.horizontalCenter
            }
            StyledText {
                text: Math.round(root.memRatio * 100) + "%"
                font.pixelSize: Theme.fontSizeSmall
                color: root.pillColor
                anchors.horizontalCenter: parent.horizontalCenter
            }
        }
    }

    component UsageBar: Column {
        property string label
        property real used
        property real total
        property color barColor

        width: parent.width
        spacing: 4

        RowLayout {
            width: parent.width
            StyledText {
                text: parent.parent.label
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceVariantText
                Layout.fillWidth: true
            }
            StyledText {
                text: root.fmt(parent.parent.used) + " / " + root.fmt(parent.parent.total)
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Font.Medium
                color: Theme.surfaceText
            }
        }
        Rectangle {
            width: parent.width
            height: 6
            radius: 3
            color: Theme.surfaceContainerHighest
            Rectangle {
                width: parent.width * (parent.parent.total > 0 ? Math.min(1, parent.parent.used / parent.parent.total) : 0)
                height: parent.height
                radius: parent.radius
                color: parent.parent.barColor
            }
        }
    }

    popoutContent: Component {
        PopoutComponent {
            id: popout

            headerText: "Memory"
            detailsText: "RAM + swap held by each group. Dev envs, rust-analyzers and Claude VMs can be stopped here."
            showCloseButton: true

            readonly property bool open: parentPopout?.shouldBeVisible ?? false
            onOpenChanged: if (open) root.refreshGroups()
            Component.onCompleted: root.refreshGroups()

            Timer {
                interval: 3000
                repeat: true
                running: popout.open
                onTriggered: root.refreshGroups()
            }

            Column {
                width: parent.width
                spacing: Theme.spacingS

                UsageBar {
                    label: "RAM"
                    used: root.memUsed
                    total: root.memTotal
                    barColor: root.memRatio >= 0.9 ? Theme.error : root.memRatio >= 0.75 ? Theme.warning : Theme.primary
                }
                UsageBar {
                    label: "Swap"
                    used: root.swapUsed
                    total: root.swapTotal
                    barColor: Theme.warning
                    visible: root.swapTotal > 0
                }

                Item { width: 1; height: Theme.spacingXS }

                Repeater {
                    model: root.groups

                    delegate: StyledRect {
                        id: card
                        required property var modelData
                        readonly property bool confirming: root.armedKey === root.groupKey(modelData)

                        width: parent.width
                        height: groupRow.implicitHeight + Theme.spacingM * 2
                        radius: Theme.cornerRadius
                        color: Theme.surfaceContainerHigh
                        border.width: modelData.kind === "dev" ? 1 : 0
                        border.color: Theme.primary

                        RowLayout {
                            id: groupRow
                            anchors.fill: parent
                            anchors.margins: Theme.spacingM
                            spacing: Theme.spacingM

                            DankIcon {
                                name: root.kindIcon(modelData.kind)
                                size: Theme.iconSize
                                color: modelData.kind === "app" ? Theme.surfaceVariantText : Theme.primary
                                Layout.alignment: Qt.AlignVCenter
                            }

                            Column {
                                spacing: 2
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignVCenter

                                StyledText {
                                    text: modelData.title
                                    font.pixelSize: Theme.fontSizeMedium
                                    font.weight: Font.Medium
                                    color: Theme.surfaceText
                                    elide: Text.ElideRight
                                    width: parent.width
                                }
                                StyledText {
                                    visible: text.length > 0
                                    text: modelData.detail
                                    font.pixelSize: Theme.fontSizeSmall
                                    color: Theme.surfaceVariantText
                                    elide: Text.ElideMiddle
                                    width: parent.width
                                }
                            }

                            Column {
                                Layout.alignment: Qt.AlignVCenter
                                StyledText {
                                    text: root.fmt(modelData.kb)
                                    font.pixelSize: Theme.fontSizeMedium
                                    font.weight: Font.Bold
                                    color: Theme.surfaceText
                                    anchors.right: parent.right
                                }
                                StyledText {
                                    visible: modelData.swapKb > 100 * 1024
                                    text: root.fmt(modelData.swapKb) + " swap"
                                    font.pixelSize: Theme.fontSizeSmall
                                    color: Theme.warning
                                    anchors.right: parent.right
                                }
                            }

                            // First click arms, second click within 3s sends SIGTERM to the whole tree
                            StyledRect {
                                visible: root.canStop(modelData)
                                Layout.alignment: Qt.AlignVCenter
                                implicitWidth: card.confirming ? stopLabel.implicitWidth + Theme.spacingM * 2 : 32
                                implicitHeight: 32
                                radius: 16
                                color: card.confirming ? Theme.error : (stopMouse.containsMouse ? Theme.errorHover : "transparent")

                                DankIcon {
                                    visible: !card.confirming
                                    anchors.centerIn: parent
                                    name: "stop_circle"
                                    size: Theme.iconSize - 4
                                    color: stopMouse.containsMouse ? Theme.error : Theme.surfaceVariantText
                                }
                                StyledText {
                                    id: stopLabel
                                    visible: card.confirming
                                    anchors.centerIn: parent
                                    text: "Stop?"
                                    font.pixelSize: Theme.fontSizeSmall
                                    font.weight: Font.Bold
                                    color: Theme.surface
                                }

                                MouseArea {
                                    id: stopMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (card.confirming) {
                                            root.armedKey = ""
                                            root.kill(card.modelData)
                                        } else {
                                            root.arm(card.modelData)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    popoutWidth: 460
}
