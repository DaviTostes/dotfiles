import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import Quickshell
import Quickshell.Io

// Wi-Fi tab of the Hypr Config dropdown (replaces iwmenu).
//
// This talks to **NetworkManager** through `nmcli`, matching what the rest of
// the machine uses (NM + wpa_supplicant is the sole network manager; iwd and
// systemd-networkd are disabled). `Quickshell.Networking` would also work now
// that NM is the backend, but the CLI keeps this tab symmetric with VpnTab and
// gives us the SSID/security/signal table in one call.
//
// `nmcli -t` separates fields with `:` and escapes literal `:`/`\` inside a
// field (SSIDs can contain both), so every line goes through splitT().
// Errors land on stderr prefixed with "Error: " and a non-zero exit code.
ColumnLayout {
    id: root

    property string station: ""     // wlan0, the first wifi device from `device status`
    property string state: ""       // connected / disconnected / unavailable / …
    property string current: ""     // SSID actually in use (IN-USE row)
    property string connection: ""  // NM profile name behind the active link
    property var known: []          // NM wifi profile names (= SSIDs by default)
    property var networks: []       // [{ ssid, security, secure, level, known }]
    property string pending: ""     // SSID waiting for a passphrase
    property string status: ""
    property int selected: -1

    spacing: 10

    readonly property bool connected: root.state.indexOf("connected") === 0

    // ----- parsing -----

    // `-t` output: `:` separates fields, `\:` / `\\` are literal characters
    function splitT(line) {
        const out = [];
        let cur = "";
        for (let i = 0; i < line.length; i++) {
            const c = line[i];
            if (c === "\\" && i + 1 < line.length) {
                const n = line[i + 1];
                if (n === ":" || n === "\\") { cur += n; i++; }
                else cur += c;
            } else if (c === ":") {
                out.push(cur);
                cur = "";
            } else {
                cur += c;
            }
        }
        out.push(cur);
        return out;
    }

    function stateText(s) {
        if (s === "") return "desconhecido";
        if (s.indexOf("connected") === 0) return "conectado";
        if (s.indexOf("connecting") === 0) return "conectando";
        if (s.indexOf("disconnecting") === 0) return "desconectando";
        if (s === "disconnected") return "desconectado";
        if (s === "unavailable") return "indisponível";
        if (s === "unmanaged") return "não gerenciada";
        return s;
    }

    // `device status` → the first wifi (not wifi-p2p) device
    function parseDevice(section) {
        const lines = section.split("\n");
        let dev = "", st = "", conn = "";
        for (let i = 0; i < lines.length; i++) {
            const f = root.splitT(lines[i]);
            if (f.length < 4 || f[1] !== "wifi") continue;
            dev = f[0];
            st = f[2];
            conn = f[3];
            break;
        }
        root.station = dev;
        root.state = st;
        root.connection = st.indexOf("connected") === 0 ? conn : "";
        if (dev === "") root.status = "nenhuma interface wi-fi encontrada";
    }

    // `device wifi list` → one row per AP; collapse duplicates to the best one
    function parseNetworks(section) {
        const bySsid = Object.create(null);
        const order = [];
        let active = "";
        const lines = section.split("\n");

        for (let i = 0; i < lines.length; i++) {
            if (lines[i] === "") continue;
            const f = root.splitT(lines[i]);
            if (f.length < 4) continue;

            const inUse = f[0].trim() === "*";
            const ssid = f[1];
            const security = f[2] === "--" ? "" : f[2];
            const signal = parseInt(f[3], 10);

            if (ssid === "") continue;                       // hidden network
            if (inUse) active = ssid;

            if (bySsid[ssid] === undefined) {
                order.push(ssid);
                bySsid[ssid] = { ssid: ssid, security: security,
                                 signal: isNaN(signal) ? 0 : signal };
            } else if (!isNaN(signal) && signal > bySsid[ssid].signal) {
                bySsid[ssid].signal = signal;
                bySsid[ssid].security = security;
            }
        }

        root.current = root.connected ? (active !== "" ? active : root.connection) : "";

        const out = [];
        for (let i = 0; i < order.length; i++) {
            const n = bySsid[order[i]];
            out.push({
                ssid: n.ssid,
                security: n.security,
                secure: n.security !== "",
                level: Math.max(0, Math.min(4, Math.round(n.signal / 25))),
                known: root.known.indexOf(n.ssid) !== -1,
            });
        }

        // strongest first, known networks before unknown ones on equal signal
        out.sort((a, b) => (b.level - a.level)
                           || ((b.known ? 1 : 0) - (a.known ? 1 : 0))
                           || a.ssid.localeCompare(b.ssid));
        root.networks = out;
    }

    // `connection show` → wifi profile names (NM names them after the SSID)
    function parseKnown(section) {
        const out = [];
        const lines = section.split("\n");
        for (let i = 0; i < lines.length; i++) {
            if (lines[i] === "") continue;
            const f = root.splitT(lines[i]);
            if (f.length < 2 || f[1] !== "802-11-wireless") continue;
            out.push(f[0]);
        }
        root.known = out;
    }

    function parseProbe(raw) {
        const parts = raw.split("\n@@__QS_WIFI_SEP__@@\n");
        root.parseDevice(parts[0] || "");
        root.parseKnown(parts[2] || "");
        root.parseNetworks(parts[1] || "");
    }

    // ----- actions -----

    function probe() {
        probeProc.running = true;
    }

    function reload() {
        root.status = "";
        root.pending = "";
        probeProc.running = true;
    }

    function scan() {
        root.status = "escaneando…";
        run(["nmcli", "device", "wifi", "rescan"]);
    }

    function disconnect() {
        if (root.station === "") return;
        root.status = "desconectando…";
        run(["nmcli", "device", "disconnect", root.station]);
    }

    function pick(n) {
        if (!root.station || !n) return;
        if (root.connected && n.ssid === root.current) { root.disconnect(); return; }
        // known profiles connect straight away; open networks need no secret;
        // anything else asks for the passphrase
        if (n.known) { root.connect(n.ssid, ""); return; }
        if (!n.secure) { root.connect(n.ssid, ""); return; }
        root.pending = n.ssid;
        passEntry.text = "";
        Qt.callLater(() => passEntry.forceActiveFocus());
    }

    function connect(ssid, psk) {
        root.pending = "";
        passEntry.text = "";
        if (ssid === "" || actionProc.running) return;
        const isKnown = root.known.indexOf(ssid) !== -1;
        if (!isKnown && psk === "" && root.networks.some(n => n.ssid === ssid && n.secure)) {
            root.status = "informe a senha de «" + ssid + "»";
            return;
        }
        root.status = "conectando em " + ssid + "…";
        // a stored profile (matched by name, NM's default for SSIDs) is
        // activated by id; a new SSID is joined with the typed secret. Both
        // are argv arrays and ssid/psk never reach a shell.
        if (isKnown)
            run(["nmcli", "connection", "up", "id", ssid]);
        else if (psk !== "")
            run(["nmcli", "device", "wifi", "connect", ssid, "password", psk]);
        else
            run(["nmcli", "device", "wifi", "connect", ssid]);
    }

    function run(argv) {
        if (actionProc.running) return;
        actionProc.exited = false;
        actionProc.outDone = false;
        actionProc.errDone = false;
        actionProc.exitCode = 0;
        actionProc.outText = "";
        actionProc.errText = "";
        actionProc.command = argv;
        actionProc.running = true;
    }

    function securityText(n) {
        if (!n.secure) return "aberta";
        const s = n.security;
        if (s.indexOf("WPA3") !== -1) return "WPA3";
        if (s.indexOf("WPA2") !== -1) return "WPA2";
        if (s.indexOf("WPA") !== -1) return "WPA";
        if (s.indexOf("WEP") !== -1) return "WEP";
        if (s.indexOf("802.1X") !== -1) return "802.1X";
        return s;
    }

    // ----- processes -----

    Process {
        id: probeProc

        // one constant command, three tables split on our own separator; no
        // user text is ever interpolated into this shell line
        command: ["sh", "-c",
                  "nmcli -t -f DEVICE,TYPE,STATE,CONNECTION device status; printf '\\n@@__QS_WIFI_SEP__@@\\n'; "
                  + "nmcli -t -f IN-USE,SSID,SECURITY,SIGNAL device wifi list; printf '\\n@@__QS_WIFI_SEP__@@\\n'; "
                  + "nmcli -t -f NAME,TYPE connection show"]
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: root.parseProbe(text)
        }
    }

    Process {
        id: actionProc

        property bool exited: false
        property bool outDone: false
        property bool errDone: false
        property int exitCode: 0
        property string outText: ""
        property string errText: ""

        function maybeFinish() {
            if (!exited || !outDone || !errDone) return;
            // wipe argv so a passphrase never lingers on the Process object
            command = [];
            if (exitCode !== 0) {
                const txt = errText.trim() || outText.trim();
                let first = txt.split("\n")[0];
                if (first.indexOf("Error: ") === 0) first = first.slice(7);
                // a rescan right after another one is expected to be refused
                if (first.indexOf("Scanning not allowed") !== -1) first = "aguarde um instante e tente de novo";
                root.status = first !== "" ? "erro: " + first
                                           : "falhou (código " + exitCode + ")";
            } else {
                root.status = "";
            }
            refreshTimer.restart();
        }

        // a connect/scan can take a few seconds; settle only after both exit
        // and stdout/stderr drain so stderr error lines are never missed
        stdout: StdioCollector {
            waitForEnd: true
            onStreamFinished: { actionProc.outText = text; actionProc.outDone = true; actionProc.maybeFinish(); }
        }
        stderr: StdioCollector {
            waitForEnd: true
            onStreamFinished: { actionProc.errText = text; actionProc.errDone = true; actionProc.maybeFinish(); }
        }
        onExited: code => {
            actionProc.exitCode = code;
            actionProc.exited = true;
            actionProc.maybeFinish();
        }
    }

    Timer { id: refreshTimer; interval: 1500; onTriggered: root.probe() }

    // interface names come from nmcli, but never trust text in an argv list
    onStationChanged: if (root.station !== "" && !/^[A-Za-z0-9._-]+$/.test(root.station)) {
        root.status = "nome de interface inesperado: " + root.station;
        root.station = "";
    }

    // ----- station -----
    SectionCard {
        Layout.fillWidth: true
        title: "Wi-Fi"

        RowLayout {
            width: parent.width
            spacing: 8

            Text {
                Layout.fillWidth: true
                elide: Text.ElideRight
                text: root.station === "" ? "nenhuma interface"
                      : root.connected ? root.station + " — " + root.current
                      : root.station + " — " + root.stateText(root.state)
                color: root.connected ? Theme.live : Theme.text
                font.family: Theme.font
                font.pixelSize: 13
            }

            TextButton {
                visible: root.station !== ""
                label: "\uf021 escanear"
                tooltip: ""
                onClicked: root.scan()
            }

            TextButton {
                visible: root.connected
                label: "\uf00d desconectar"
                tooltip: ""
                onClicked: root.disconnect()
            }
        }
    }

    // ----- networks -----
    SectionCard {
        Layout.fillWidth: true
        title: "Redes (" + root.networks.length + ")"

        Text {
            visible: root.networks.length === 0
            width: parent.width
            text: root.station === "" ? "sem interface wi-fi"
                                      : "nenhuma rede — use «escanear»"
            color: Theme.muted
            font.family: Theme.font
            font.pixelSize: 12
        }

        ListView {
            id: list

            visible: root.networks.length > 0
            width: parent.width
            height: Math.min(root.networks.length, 6) * 32
            clip: true
            model: root.networks
            boundsBehavior: Flickable.StopAtBounds

            delegate: Rectangle {
                id: row

                required property var modelData
                required property int index

                width: list.width
                height: 32
                radius: 6
                color: index === root.selected || rowMa.containsMouse
                       ? Theme.hover : "transparent"
                Behavior on color { ColorAnimation { duration: 150 } }

                MouseArea {
                    id: rowMa

                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.selected = index;
                        root.pick(row.modelData);
                    }
                }

                SignalBars {
                    id: bars

                    anchors.left: parent.left
                    anchors.leftMargin: 6
                    anchors.verticalCenter: parent.verticalCenter
                    level: row.modelData.level
                }

                Text {
                    id: ssid

                    anchors.left: bars.right
                    anchors.leftMargin: 10
                    anchors.right: badge.left
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    elide: Text.ElideRight
                    text: row.modelData.ssid
                    color: row.modelData.ssid === root.current ? Theme.accent : Theme.text
                    font.family: Theme.font
                    font.pixelSize: 12
                }

                Row {
                    id: badge

                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 6

                    Text {
                        text: row.modelData.ssid === root.current ? "conectada" : ""
                        visible: text !== ""
                        color: Theme.live
                        font.family: Theme.font
                        font.pixelSize: 11
                    }

                    Text {
                        text: root.securityText(row.modelData)
                        color: Theme.muted
                        font.family: Theme.font
                        font.pixelSize: 11
                    }
                }
            }
        }

        // ----- passphrase prompt (unknown network) -----
        RowLayout {
            width: parent.width
            spacing: 8
            visible: root.pending !== ""

            Text {
                Layout.fillWidth: true
                elide: Text.ElideRight
                text: "senha de «" + root.pending + "»"
                color: Theme.accent2
                font.family: Theme.font
                font.pixelSize: 12
            }

            TextEntry {
                id: passEntry

                password: true
                Layout.preferredWidth: 220
                placeholderText: "senha"
                onAccepted: root.connect(root.pending, passEntry.text)
            }

            TextButton {
                label: "conectar"
                accent: true
                tooltip: ""
                onClicked: root.connect(root.pending, passEntry.text)
            }

            TextButton {
                label: "cancelar"
                tooltip: ""
                onClicked: { passEntry.text = ""; root.pending = ""; }
            }
        }
    }

    Item { Layout.fillHeight: true }

    RowLayout {
        Layout.fillWidth: true
        spacing: 12

        StatusLine {
            Layout.fillWidth: true
            text: root.status
            busy: actionProc.running
            labelWidth: Math.max(80, width - 20)
        }
    }

    // four ascending bars, `level` of them lit
    component SignalBars: Row {
        id: bars

        property int level: 0

        spacing: 2

        Repeater {
            model: 4

            Item {
                required property int index

                width: 3
                height: 12

                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    height: 4 + index * 2
                    radius: 1
                    color: index < bars.level ? Theme.accent : Theme.border
                    Behavior on color { ColorAnimation { duration: 150 } }
                }
            }
        }
    }
}
