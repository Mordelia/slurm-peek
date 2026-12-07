// Standalone slurm-peek panel, styled with Caelestia's palette and font.
// Launch with:
//   SLURM_PEEK_HOST=mycluster qs -p /path/to/slurm-peek/qml
// Toggle from Hyprland:
//   qs -p /path/to/slurm-peek/qml ipc call slurm-peek toggle

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

ShellRoot {
    id: root

    property bool open: false
    property var jobs: []
    property var resources: []
    property var palette: ({})
    property string error: ""
    property string fetched: ""
    property string copied: ""
    property bool loading: false

    readonly property var fallbackPalette: ({
        surfaceContainer: "#171a1f",
        surfaceContainerHigh: "#1d2026",
        surfaceContainerHighest: "#22262d",
        onSurface: "#e3e5ef",
        onSurfaceVariant: "#a8abb5",
        outline: "#72757e",
        outlineVariant: "#444850",
        primary: "#b4c7ed",
        secondary: "#c6c6dd",
        tertiary: "#eaddff",
        error: "#fa746f",
        errorContainer: "#93000a",
        onErrorContainer: "#ffdad6"
    })

    readonly property string bin: Quickshell.env("SLURM_PEEK_BIN")
        || Quickshell.shellPath("../slurm-peek")
    readonly property var command: {
        const args = [bin, "--json"];
        const config = Quickshell.env("SLURM_PEEK_CONFIG");
        if (config)
            args.push("--config", config);
        const host = Quickshell.env("SLURM_PEEK_HOST");
        if (host)
            args.push("--host", host);
        return args;
    }

    function col(name: string): color {
        const value = palette[name] || fallbackPalette[name];
        if (!value)
            return "#ff00ff";
        return value.startsWith("#") ? value : "#" + value;
    }

    function stateColor(state: string): color {
        if (state === "RUNNING")
            return col("primary");
        if (state === "PENDING")
            return col("tertiary");
        if (state.startsWith("COMPLET"))
            return col("secondary");
        return col("error");
    }

    readonly property string gpuHeader: {
        const models = ({});
        for (const r of resources) {
            if (r.gpu_model)
                models[r.gpu_model.toUpperCase()] = true;
        }
        const keys = Object.keys(models);
        return keys.length === 1 ? keys[0] : "GPU";
    }

    function duration(seconds: var): string {
        if (seconds === null || seconds === undefined)
            return "—";
        const days = Math.floor(seconds / 86400);
        const hours = Math.floor((seconds % 86400) / 3600);
        const minutes = Math.floor((seconds % 3600) / 60);
        if (days > 0)
            return days + "d " + hours + "h";
        return hours + ":" + String(minutes).padStart(2, "0");
    }

    function refresh(): void {
        if (proc.running)
            return;
        root.loading = true;
        proc.running = true;
    }

    onOpenChanged: {
        if (!open) {
            proc.running = false;
            root.loading = false;
        }
    }

    FontLoader {
        id: caelestiaFont
        source: Quickshell.env("SLURM_PEEK_FONT")
            || "file:///etc/xdg/quickshell/caelestia/assets/google-sans-flex/GoogleSansFlex-VariableFont_GRAD,ROND,opsz,slnt,wdth,wght.ttf"
    }

    FileView {
        id: schemeFile
        path: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state"))
            + "/caelestia/scheme.json"
        watchChanges: true
        printErrors: false
        onLoaded: {
            try {
                const data = JSON.parse(text());
                if (data.colours)
                    root.palette = data.colours;
            } catch (e) {
                root.palette = ({});
            }
        }
        onFileChanged: reload()
    }

    IpcHandler {
        target: "slurm-peek"

        function toggle(): void {
            root.open = !root.open;
        }

        function showPanel(): void {
            root.open = true;
        }

        function hide(): void {
            root.open = false;
        }

        function isOpen(): string {
            return root.open ? "1" : "0";
        }
    }

    Timer {
        interval: 10000
        repeat: true
        running: root.open
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    Timer {
        id: copiedTimer
        interval: 1500
        onTriggered: root.copied = ""
    }

    // Safety net if the process never starts (bad binary path).
    Timer {
        interval: 20000
        running: root.loading
        onTriggered: {
            root.loading = false;
            root.error = "no response from slurm-peek";
        }
    }

    Process {
        id: proc

        command: root.command

        stdout: StdioCollector {
            onStreamFinished: {
                if (!root.open)
                    return;
                try {
                    const data = JSON.parse(text);
                    root.error = data.error || "";
                    if (Array.isArray(data.jobs))
                        root.jobs = data.jobs;
                    if (Array.isArray(data.resources))
                        root.resources = data.resources;
                    if (data.fetched_at)
                        root.fetched = data.fetched_at;
                } catch (e) {
                    root.error = "invalid response from slurm-peek";
                }
            }
        }

        onExited: root.loading = false
    }

    PanelWindow {
        id: panel

        visible: root.open
        screen: Hyprland.focusedMonitor?.screen ?? Quickshell.screens[0]

        anchors.top: true
        anchors.right: true
        margins.top: 8
        margins.right: 8

        implicitWidth: 460
        implicitHeight: Math.min(body.implicitHeight + 32, 640)
        color: "transparent"

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "slurm-peek"
        WlrLayershell.exclusionMode: ExclusionMode.Ignore

        Rectangle {
            anchors.fill: parent
            radius: 28
            color: root.col("surfaceContainer")
            clip: true

            Column {
                id: body

                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.margins: 16
                spacing: 12

                // Header
                RowLayout {
                    width: parent.width
                    spacing: 8

                    Text {
                        text: "dns"
                        font.family: "Material Symbols Rounded"
                        font.pointSize: 15
                        color: root.col("onSurface")
                    }

                    Text {
                        text: "Slurm"
                        font.family: caelestiaFont.name || "sans-serif"
                        font.pointSize: 16
                        font.weight: 500
                        color: root.col("onSurface")
                    }

                    Text {
                        text: root.loading ? "refreshing" : (root.error ? "disconnected" : "live")
                        font.family: caelestiaFont.name || "sans-serif"
                        font.pointSize: 11
                        color: root.error ? root.col("error") : root.col("onSurfaceVariant")
                    }

                    Item {
                        Layout.fillWidth: true
                    }

                    Text {
                        text: "refresh"
                        font.family: "Material Symbols Rounded"
                        font.pointSize: 16
                        color: root.loading ? root.col("outline") : root.col("onSurfaceVariant")

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.refresh()
                        }
                    }

                    Text {
                        text: "close"
                        font.family: "Material Symbols Rounded"
                        font.pointSize: 16
                        color: root.col("onSurfaceVariant")

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.open = false
                        }
                    }
                }

                Rectangle {
                    visible: root.error !== ""
                    width: parent.width
                    implicitHeight: errorText.implicitHeight + 16
                    radius: 16
                    color: root.col("errorContainer")

                    Text {
                        id: errorText
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.margins: 8
                        text: root.error
                        font.family: caelestiaFont.name || "sans-serif"
                        font.pointSize: 11
                        color: root.col("onErrorContainer")
                        wrapMode: Text.Wrap
                    }
                }

                Text {
                    visible: root.jobs.length === 0
                    text: root.error ? "No data" : "No active jobs"
                    font.family: caelestiaFont.name || "sans-serif"
                    font.pointSize: 12
                    color: root.col("onSurfaceVariant")
                }

                // Jobs
                Column {
                    id: jobsColumn
                    width: parent.width
                    spacing: 8

                    Repeater {
                        model: root.jobs

                        delegate: Rectangle {
                            id: jobCard

                            required property var modelData

                            width: jobsColumn.width
                            height: jobLayout.implicitHeight + 24
                            radius: 16
                            color: root.col("surfaceContainerHigh")

                            Rectangle {
                                anchors.fill: parent
                                radius: parent.radius
                                color: root.col("onSurface")
                                opacity: jobMouse.containsMouse ? 0.08 : 0
                                Behavior on opacity {
                                    NumberAnimation { duration: 120 }
                                }
                            }

                            RowLayout {
                                id: jobLayout

                                anchors.top: parent.top
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.margins: 12
                                spacing: 12

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2

                                    Text {
                                        text: jobCard.modelData.name
                                        font.family: caelestiaFont.name || "sans-serif"
                                        font.pointSize: 14
                                        color: root.col("onSurface")
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }

                                    Text {
                                        text: "#" + jobCard.modelData.id + " · " + jobCard.modelData.partition
                                            + (jobCard.modelData.reason ? " · " + jobCard.modelData.reason : "")
                                        font.family: caelestiaFont.name || "sans-serif"
                                        font.pointSize: 11
                                        color: root.col("onSurfaceVariant")
                                        elide: Text.ElideRight
                                        Layout.fillWidth: true
                                    }
                                }

                                ColumnLayout {
                                    spacing: 2

                                    Text {
                                        text: jobCard.modelData.state
                                        font.family: caelestiaFont.name || "sans-serif"
                                        font.pointSize: 12
                                        font.weight: 500
                                        color: root.stateColor(jobCard.modelData.state)
                                        horizontalAlignment: Text.AlignRight
                                        Layout.fillWidth: true
                                    }

                                    Text {
                                        text: root.duration(jobCard.modelData.elapsed) + " / "
                                            + (jobCard.modelData.time_limit === null
                                                ? "∞"
                                                : root.duration(jobCard.modelData.time_limit))
                                        font.family: caelestiaFont.name || "sans-serif"
                                        font.pointSize: 11
                                        color: root.col("onSurfaceVariant")
                                        horizontalAlignment: Text.AlignRight
                                        Layout.fillWidth: true
                                    }
                                }
                            }

                            MouseArea {
                                id: jobMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    Quickshell.clipboardText = jobCard.modelData.id;
                                    root.copied = jobCard.modelData.id;
                                    copiedTimer.restart();
                                }
                            }
                        }
                    }
                }

                // Availability: both node families, per partition
                Column {
                    visible: root.resources.length > 0
                    width: parent.width
                    spacing: 6

                    Text {
                        text: "Availability"
                        font.family: caelestiaFont.name || "sans-serif"
                        font.pointSize: 11
                        font.weight: 500
                        color: root.col("onSurfaceVariant")
                    }

                    RowLayout {
                        width: parent.width
                        spacing: 8

                        Text {
                            Layout.preferredWidth: 66
                            text: "partition"
                            font.family: caelestiaFont.name || "sans-serif"
                            font.pointSize: 10
                            color: root.col("outline")
                        }

                        Text {
                            Layout.preferredWidth: 62
                            text: "features"
                            font.family: caelestiaFont.name || "sans-serif"
                            font.pointSize: 10
                            color: root.col("outline")
                        }

                        Text {
                            Layout.fillWidth: true
                            text: root.gpuHeader
                            font.family: caelestiaFont.name || "sans-serif"
                            font.pointSize: 10
                            color: root.col("outline")
                            horizontalAlignment: Text.AlignRight
                        }

                        Text {
                            Layout.preferredWidth: 62
                            text: "CPU"
                            font.family: caelestiaFont.name || "sans-serif"
                            font.pointSize: 10
                            color: root.col("outline")
                            horizontalAlignment: Text.AlignRight
                        }

                        Text {
                            Layout.preferredWidth: 52
                            text: "nodes"
                            font.family: caelestiaFont.name || "sans-serif"
                            font.pointSize: 10
                            color: root.col("outline")
                            horizontalAlignment: Text.AlignRight
                        }
                    }

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: root.col("outlineVariant")
                        opacity: 0.6
                    }

                    Repeater {
                        model: root.resources

                        delegate: RowLayout {
                            required property var modelData
                            required property int index

                            width: parent.width
                            spacing: 8

                            Text {
                                Layout.preferredWidth: 66
                                text: (index === 0
                                    || root.resources[index - 1].partition !== modelData.partition)
                                    ? modelData.partition : ""
                                font.family: caelestiaFont.name || "sans-serif"
                                font.pointSize: 11
                                color: root.col("onSurface")
                                elide: Text.ElideRight
                            }

                            Text {
                                Layout.preferredWidth: 62
                                text: modelData.features || "—"
                                font.family: caelestiaFont.name || "sans-serif"
                                font.pointSize: 11
                                color: root.col("onSurfaceVariant")
                                elide: Text.ElideRight
                            }

                            Text {
                                Layout.fillWidth: true
                                text: modelData.gpus > 0 ? modelData.gpus_free : "—"
                                font.family: caelestiaFont.name || "sans-serif"
                                font.pointSize: 12
                                font.weight: 500
                                color: modelData.gpus > 0 && modelData.gpus_free > 0
                                    ? root.col("primary") : root.col("outline")
                                horizontalAlignment: Text.AlignRight
                            }

                            Text {
                                Layout.preferredWidth: 62
                                text: modelData.cpus_free
                                font.family: caelestiaFont.name || "sans-serif"
                                font.pointSize: 12
                                font.weight: 500
                                color: modelData.cpus_free > 0
                                    ? root.col("onSurface") : root.col("outline")
                                horizontalAlignment: Text.AlignRight
                            }

                            Text {
                                Layout.preferredWidth: 52
                                text: modelData.nodes_free + "/" + modelData.nodes
                                font.family: caelestiaFont.name || "sans-serif"
                                font.pointSize: 11
                                color: root.col("onSurfaceVariant")
                                horizontalAlignment: Text.AlignRight
                            }
                        }
                    }
                }

                // Footer
                Text {
                    text: root.copied
                        ? "copied #" + root.copied
                        : (root.fetched
                            ? "fetched " + root.fetched.slice(11, 19) + " UTC · click a job to copy its id"
                            : "click a job to copy its id")
                    font.family: caelestiaFont.name || "sans-serif"
                    font.pointSize: 11
                    color: root.col("outline")
                }
            }
        }
    }
}
