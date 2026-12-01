import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Widgets
import qs.Modules.Plugins

PluginComponent {
    id: root

    property int refreshInterval: pluginData.refreshInterval || 3

    // [{session, pane, agent, title, cwd, status}]
    property var agents: []
    readonly property int blockedCount: agents.filter(a => a.status === "blocked").length
    readonly property int doneCount: agents.filter(a => a.status === "done").length
    readonly property int workingCount: agents.filter(a => a.status === "working").length

    readonly property bool needsAttention: blockedCount > 0 || doneCount > 0
    readonly property color attentionColor: blockedCount > 0 ? Theme.error : Theme.primary

    readonly property var statusOrder: ({ blocked: 0, done: 1, working: 2, idle: 3, unknown: 4 })

    function statusIcon(status) {
        switch (status) {
        case "blocked": return "front_hand"
        case "done": return "check_circle"
        case "working": return "autorenew"
        case "idle": return "pause_circle"
        default: return "help"
        }
    }

    function statusColor(status) {
        switch (status) {
        case "blocked": return Theme.error
        case "done": return Theme.primary
        case "working": return Theme.surfaceText
        default: return Theme.surfaceVariantText
        }
    }

    function focusAgent(agent) {
        // Also marks a "done" agent as seen, turning it back to "idle", and jumps to its niri window
        Quickshell.execDetached(["sh", Qt.resolvedUrl("herdr-focus.sh").toString().replace("file://", ""), agent.session, agent.pane])
        statusProcess.running = true
    }

    Process {
        id: statusProcess
        command: ["sh", Qt.resolvedUrl("herdr-status.sh").toString().replace("file://", "")]
        running: true

        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const list = JSON.parse(text)
                    list.sort((a, b) => (root.statusOrder[a.status] ?? 9) - (root.statusOrder[b.status] ?? 9))
                    root.agents = list
                } catch (e) {
                    root.agents = []
                }
            }
        }
    }

    Timer {
        interval: root.refreshInterval * 1000
        repeat: true
        running: true
        onTriggered: {
            if (!statusProcess.running)
                statusProcess.running = true
        }
    }

    component AgentIcon: DankIcon {
        name: "smart_toy"
        size: root.iconSize
        color: root.needsAttention ? root.attentionColor : (root.agents.length > 0 ? Theme.surfaceText : Theme.surfaceVariantText)
        opacity: 1

        SequentialAnimation on opacity {
            running: root.needsAttention
            loops: Animation.Infinite
            alwaysRunToEnd: true
            NumberAnimation { to: 0.2; duration: 600; easing.type: Easing.InOutQuad }
            NumberAnimation { to: 1; duration: 600; easing.type: Easing.InOutQuad }
        }
    }

    component Counter: Row {
        property string status
        property int count
        spacing: 2
        visible: count > 0

        DankIcon {
            name: root.statusIcon(parent.status)
            size: root.iconSize - 4
            color: root.statusColor(parent.status)
            anchors.verticalCenter: parent.verticalCenter
        }
        StyledText {
            text: parent.count
            font.pixelSize: Theme.fontSizeSmall
            font.weight: Font.Medium
            color: root.statusColor(parent.status)
            anchors.verticalCenter: parent.verticalCenter
        }
    }

    horizontalBarPill: Component {
        Row {
            spacing: Theme.spacingS

            AgentIcon { anchors.verticalCenter: parent.verticalCenter }
            Counter { status: "blocked"; count: root.blockedCount; anchors.verticalCenter: parent.verticalCenter }
            Counter { status: "done"; count: root.doneCount; anchors.verticalCenter: parent.verticalCenter }
            Counter { status: "working"; count: root.workingCount; anchors.verticalCenter: parent.verticalCenter }
        }
    }

    verticalBarPill: Component {
        Column {
            spacing: Theme.spacingXS

            AgentIcon { anchors.horizontalCenter: parent.horizontalCenter }
            Counter { status: "blocked"; count: root.blockedCount; anchors.horizontalCenter: parent.horizontalCenter }
            Counter { status: "done"; count: root.doneCount; anchors.horizontalCenter: parent.horizontalCenter }
            Counter { status: "working"; count: root.workingCount; anchors.horizontalCenter: parent.horizontalCenter }
        }
    }

    popoutContent: Component {
        PopoutComponent {
            headerText: "Herdr Agents"
            detailsText: root.agents.length === 0 ? "No agent running in any herdr session" : "Click an agent to focus it in herdr"
            showCloseButton: true

            Column {
                width: parent.width
                spacing: Theme.spacingS

                Repeater {
                    model: root.agents

                    delegate: StyledRect {
                        required property var modelData

                        width: parent.width
                        height: agentRow.implicitHeight + Theme.spacingM * 2
                        radius: Theme.cornerRadius
                        color: agentMouse.containsMouse ? Theme.surfaceContainerHighest : Theme.surfaceContainerHigh
                        border.width: modelData.status === "blocked" ? 2 : 0
                        border.color: Theme.error

                        RowLayout {
                            id: agentRow
                            anchors.fill: parent
                            anchors.margins: Theme.spacingM
                            spacing: Theme.spacingM

                            DankIcon {
                                name: root.statusIcon(modelData.status)
                                size: Theme.iconSize
                                color: root.statusColor(modelData.status)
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
                                    text: modelData.status + " · " + modelData.session + " · " + modelData.cwd.replace(/^.*\//, "")
                                    font.pixelSize: Theme.fontSizeSmall
                                    color: Theme.surfaceVariantText
                                    elide: Text.ElideRight
                                    width: parent.width
                                }
                            }
                        }

                        MouseArea {
                            id: agentMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.focusAgent(modelData)
                        }
                    }
                }
            }
        }
    }

    popoutWidth: 420
}
