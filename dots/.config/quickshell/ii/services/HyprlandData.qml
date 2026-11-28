pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

/**
 * Provides access to some Hyprland data not available in Quickshell.Hyprland.
 */
Singleton {
    id: root
    property var windowList: []
    property var addresses: []
    property var windowByAddress: ({})
    property var workspaces: []
    property var workspaceIds: []
    property var workspaceById: ({})
    property var activeWorkspace: null
    property var monitors: []
    property var layers: ({})

    // Convenient stuff

    function toplevelsForWorkspace(workspace) {
        return ToplevelManager.toplevels.values.filter(toplevel => {
            const address = `0x${toplevel.HyprlandToplevel?.address}`;
            var win = HyprlandData.windowByAddress[address];
            return win?.workspace?.id === workspace;
        })
    }

    function hyprlandClientsForWorkspace(workspace) {
        return root.windowList.filter(win => win.workspace.id === workspace);
    }

    function clientForToplevel(toplevel) {
        if (!toplevel || !toplevel.HyprlandToplevel) {
            return null;
        }
        const address = `0x${toplevel?.HyprlandToplevel?.address}`;
        return root.windowByAddress[address];
    }

    // Internals

    function scheduleProc(proc) {
        if (proc.running) {
            proc.pendingRerun = true;
        } else {
            proc.running = true;
        }
    }

    function finishProc(proc) {
        if (proc.pendingRerun) {
            proc.pendingRerun = false;
            proc.running = true;
        }
    }

    function parseJsonSafely(raw) {
        const trimmed = (raw ?? "").trim();
        if (!trimmed)
            return null;
        try {
            return JSON.parse(trimmed);
        } catch (e) {
            return null;
        }
    }

    function updateWindowList() {
        scheduleProc(getClients);
    }

    function updateLayers() {
        scheduleProc(getLayers);
    }

    function updateMonitors() {
        scheduleProc(getMonitors);
    }

    function updateWorkspaces() {
        scheduleProc(getWorkspaces);
        scheduleProc(getActiveWorkspace);
    }

    function updateAll() {
        updateWindowList();
        updateMonitors();
        updateLayers();
        updateWorkspaces();
    }

    function biggestWindowForWorkspace(workspaceId) {
        const windowsInThisWorkspace = HyprlandData.windowList.filter(w => w.workspace?.id == workspaceId);
        return windowsInThisWorkspace.reduce((maxWin, win) => {
            const maxArea = (maxWin?.size?.[0] ?? 0) * (maxWin?.size?.[1] ?? 0);
            const winArea = (win?.size?.[0] ?? 0) * (win?.size?.[1] ?? 0);
            return winArea > maxArea ? win : maxWin;
        }, null);
    }

    Timer {
        id: updateDebounce
        interval: 50
        repeat: false
        onTriggered: root.updateAll()
    }

    Component.onCompleted: {
        updateAll();
    }

    Connections {
        target: Hyprland

        function onRawEvent(event) {
            // console.log("Hyprland raw event:", event.name);
            if (["openlayer", "closelayer", "screencast"].includes(event.name)) return;
            updateDebounce.restart();
        }
    }

    Process {
        id: getClients
        property bool pendingRerun: false
        command: ["hyprctl", "clients", "-j"]
        onExited: root.finishProc(getClients)
        stdout: StdioCollector {
            id: clientsCollector
            onStreamFinished: {
                const parsed = root.parseJsonSafely(clientsCollector.text);
                if (!Array.isArray(parsed))
                    return;
                root.windowList = parsed;
                let tempWinByAddress = {};
                for (var i = 0; i < root.windowList.length; ++i) {
                    var win = root.windowList[i];
                    tempWinByAddress[win.address] = win;
                }
                root.windowByAddress = tempWinByAddress;
                root.addresses = root.windowList.map(win => win.address);
            }
        }
    }

    Process {
        id: getMonitors
        property bool pendingRerun: false
        command: ["hyprctl", "monitors", "-j"]
        onExited: root.finishProc(getMonitors)
        stdout: StdioCollector {
            id: monitorsCollector
            onStreamFinished: {
                const parsed = root.parseJsonSafely(monitorsCollector.text);
                if (Array.isArray(parsed))
                    root.monitors = parsed;
            }
        }
    }

    Process {
        id: getLayers
        property bool pendingRerun: false
        command: ["hyprctl", "layers", "-j"]
        onExited: root.finishProc(getLayers)
        stdout: StdioCollector {
            id: layersCollector
            onStreamFinished: {
                const parsed = root.parseJsonSafely(layersCollector.text);
                if (parsed !== null)
                    root.layers = parsed;
            }
        }
    }

    Process {
        id: getWorkspaces
        property bool pendingRerun: false
        command: ["hyprctl", "workspaces", "-j"]
        onExited: root.finishProc(getWorkspaces)
        stdout: StdioCollector {
            id: workspacesCollector
            onStreamFinished: {
                const rawWorkspaces = root.parseJsonSafely(workspacesCollector.text);
                if (!Array.isArray(rawWorkspaces))
                    return;
                // Filter out invalid workspace ids (e.g. lock-screen temp workspace 2147483647 - N)
                root.workspaces = rawWorkspaces.filter(ws => ws.id >= 1 && ws.id <= 100);
                let tempWorkspaceById = {};
                for (var i = 0; i < root.workspaces.length; ++i) {
                    var ws = root.workspaces[i];
                    tempWorkspaceById[ws.id] = ws;
                }
                root.workspaceById = tempWorkspaceById;
                root.workspaceIds = root.workspaces.map(ws => ws.id);
            }
        }
    }

    Process {
        id: getActiveWorkspace
        property bool pendingRerun: false
        command: ["hyprctl", "activeworkspace", "-j"]
        onExited: root.finishProc(getActiveWorkspace)
        stdout: StdioCollector {
            id: activeWorkspaceCollector
            onStreamFinished: {
                const parsed = root.parseJsonSafely(activeWorkspaceCollector.text);
                if (parsed !== null)
                    root.activeWorkspace = parsed;
            }
        }
    }
}
