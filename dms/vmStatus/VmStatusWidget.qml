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

    readonly property string ctl: Qt.resolvedUrl("vm-ctl.sh").toString().replace("file://", "")

    // [{name, running, pid, port, rssKb, diskKb, uptime, config: {mem, cpus, offline}}]
    property var vms: []
    // Names of the VMs that are shutting down, to show it until the next refresh
    property var stopping: ({})
    // Name of the VM whose stop button waits for a second click. It lives here and not in the
    // delegate, because each refresh rebuilds the delegates and would reset it.
    property string armedName: ""
    readonly property int runningCount: vms.filter(vm => vm.running).length

    function fmt(kb) {
        const gb = kb / 1024 / 1024
        return gb >= 10 ? gb.toFixed(0) + "G" : gb >= 1 ? gb.toFixed(1) + "G" : Math.round(kb / 1024) + "M"
    }

    function fmtUptime(seconds) {
        if (seconds < 3600)
            return Math.max(1, Math.round(seconds / 60)) + "m"
        if (seconds < 86400)
            return Math.floor(seconds / 3600) + "h" + String(Math.floor(seconds % 3600 / 60)).padStart(2, "0")
        return Math.floor(seconds / 86400) + "d"
    }

    function details(vm) {
        const parts = []
        if (vm.running) {
            parts.push(fmt(vm.rssKb) + " RAM")
            if (vm.config.cpus)
                parts.push(vm.config.cpus + " CPUs")
            parts.push("up " + fmtUptime(vm.uptime))
            if (vm.config.offline)
                parts.push("offline")
        } else {
            parts.push("stopped")
        }
        parts.push(fmt(vm.diskKb) + " disk")
        return parts.join(" · ")
    }

    function refresh() {
        if (!listProcess.running)
            listProcess.running = true
    }

    function openShell(vm) {
        Quickshell.execDetached(["sh", ctl, "shell", vm.name])
    }

    function stop(vm) {
        const next = Object.assign({}, stopping)
        next[vm.name] = true
        stopping = next
        Quickshell.execDetached(["sh", ctl, "-n", vm.name, "down"])
    }

    Process {
        id: listProcess
        command: ["sh", root.ctl, "list", "--json"]
        running: true

        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const list = JSON.parse(text)
                    list.sort((a, b) => (b.running - a.running) || a.name.localeCompare(b.name))
                    root.vms = list
                    const next = {}
                    for (const vm of list)
                        if (vm.running && root.stopping[vm.name])
                            next[vm.name] = true
                    root.stopping = next
                } catch (e) {
                    root.vms = []
                }
            }
        }
    }

    Timer {
        interval: root.refreshInterval * 1000
        repeat: true
        running: true
        onTriggered: root.refresh()
    }

    function arm(name) {
        armedName = name
        armTimer.restart()
    }

    Timer {
        id: armTimer
        interval: 3000
        onTriggered: root.armedName = ""
    }

    component VmIcon: DankIcon {
        name: "computer"
        size: root.iconSize
        color: root.runningCount > 0 ? Theme.primary : Theme.surfaceVariantText
    }

    component CountText: StyledText {
        visible: root.runningCount > 0
        text: root.runningCount
        font.pixelSize: Theme.fontSizeSmall
        font.weight: Font.Medium
        color: Theme.primary
    }

    horizontalBarPill: Component {
        Row {
            spacing: Theme.spacingXS

            VmIcon { anchors.verticalCenter: parent.verticalCenter }
            CountText { anchors.verticalCenter: parent.verticalCenter }
        }
    }

    verticalBarPill: Component {
        Column {
            spacing: 2

            VmIcon { anchors.horizontalCenter: parent.horizontalCenter }
            CountText { anchors.horizontalCenter: parent.horizontalCenter }
        }
    }

    component ActionButton: StyledRect {
        property string icon
        property color hoverColor: Theme.primary
        property color hoverBackground: Theme.primaryHover
        signal clicked

        implicitWidth: 32
        implicitHeight: 32
        radius: 16
        color: actionMouse.containsMouse ? hoverBackground : "transparent"

        DankIcon {
            anchors.centerIn: parent
            name: parent.icon
            size: Theme.iconSize - 4
            color: actionMouse.containsMouse ? parent.hoverColor : Theme.surfaceVariantText
        }

        MouseArea {
            id: actionMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: parent.clicked()
        }
    }

    popoutContent: Component {
        PopoutComponent {
            id: popout

            headerText: "Claude VMs"
            detailsText: root.vms.length === 0 ? "No VM created yet. Claude creates them with the qemu-vm skill." : "Open a shell in a VM, or stop it. Stopped VMs keep their disk."
            showCloseButton: true

            readonly property bool open: parentPopout?.shouldBeVisible ?? false
            onOpenChanged: if (open) root.refresh()

            Timer {
                interval: 2000
                repeat: true
                running: popout.open
                onTriggered: root.refresh()
            }

            Column {
                width: parent.width
                spacing: Theme.spacingS

                Repeater {
                    model: root.vms

                    delegate: StyledRect {
                        id: card
                        required property var modelData
                        readonly property bool isStopping: root.stopping[modelData.name] === true
                        readonly property bool confirming: root.armedName === modelData.name

                        width: parent.width
                        height: vmRow.implicitHeight + Theme.spacingM * 2
                        radius: Theme.cornerRadius
                        color: Theme.surfaceContainerHigh
                        opacity: modelData.running ? 1 : 0.6

                        RowLayout {
                            id: vmRow
                            anchors.fill: parent
                            anchors.margins: Theme.spacingM
                            spacing: Theme.spacingM

                            DankIcon {
                                name: card.isStopping ? "hourglass_top" : modelData.running ? "computer" : "power_settings_new"
                                size: Theme.iconSize
                                color: modelData.running ? Theme.primary : Theme.surfaceVariantText
                                Layout.alignment: Qt.AlignVCenter
                            }

                            Column {
                                spacing: 2
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignVCenter

                                StyledText {
                                    text: modelData.name
                                    font.pixelSize: Theme.fontSizeMedium
                                    font.weight: Font.Medium
                                    color: Theme.surfaceText
                                    elide: Text.ElideRight
                                    width: parent.width
                                }
                                StyledText {
                                    text: card.isStopping ? "shutting down…" : root.details(modelData)
                                    font.pixelSize: Theme.fontSizeSmall
                                    color: Theme.surfaceVariantText
                                    elide: Text.ElideRight
                                    width: parent.width
                                }
                            }

                            ActionButton {
                                visible: modelData.running && !card.isStopping && !card.confirming
                                Layout.alignment: Qt.AlignVCenter
                                icon: "terminal"
                                onClicked: root.openShell(card.modelData)
                            }

                            // First click arms, second click within 3s shuts the VM down
                            StyledRect {
                                visible: modelData.running && !card.isStopping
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
                                            root.armedName = ""
                                            root.stop(card.modelData)
                                        } else {
                                            root.arm(card.modelData.name)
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

    popoutWidth: 420
}
