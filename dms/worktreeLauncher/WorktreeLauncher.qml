import QtQuick
import Quickshell
import Quickshell.Io
import qs.Services

QtObject {
    id: root

    property var pluginService: null
    property string pluginId: "worktreeLauncher"
    property string trigger: "w "

    property var worktrees: []

    signal itemsChanged

    function scriptPath(name) {
        return Qt.resolvedUrl(name).toString().replace("file://", "")
    }

    property Process listProcess: Process {
        command: ["sh", root.scriptPath("wt-list.sh")]
        running: true

        stdout: StdioCollector {
            onStreamFinished: {
                const list = text.split("\n").filter(line => line.length > 0)
                if (JSON.stringify(list) === JSON.stringify(root.worktrees))
                    return
                root.worktrees = list
                if (root.pluginService)
                    root.pluginService.requestLauncherUpdate(root.pluginId)
            }
        }
    }

    Component.onCompleted: {
        if (pluginService)
            trigger = pluginService.loadPluginData(pluginId, "trigger", "w ")
    }

    function getItems(query) {
        // Pick up worktrees added since the last search
        if (!listProcess.running)
            listProcess.running = true

        const search = (query || "").trim().toLowerCase()
        return worktrees.filter(name => name.toLowerCase().includes(search)).map(name => ({
            name: name,
            icon: "material:folder_code",
            comment: "~/codspeed/" + name + " · VS Code + herdr",
            action: "open:" + name,
            categories: ["Worktrees"]
        }))
    }

    function executeItem(item) {
        if (!item?.action?.startsWith("open:"))
            return
        Quickshell.execDetached(["sh", scriptPath("wt-open.sh"), item.action.substring("open:".length)])
    }
}
