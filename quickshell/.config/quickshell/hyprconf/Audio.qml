pragma Singleton
import Quickshell
import Quickshell.Services.Pipewire
import QtQuick

// Shared PipeWire audio state for the whole shell (one PwObjectTracker and one
// node-sync timer instead of duplicating them per monitor).
Item {
    id: root

    // quickshell 0.3.x's tracker binds objects present at assignment time, so
    // rebuild it whenever PipeWire becomes ready or the node list changes.
    PwObjectTracker {
        id: tracker
        objects: []
        Component.onCompleted: objects = Pipewire.nodes.values
    }

    Connections {
        target: Pipewire
        function onReadyChanged() { root.syncNodes(); }
        function onDefaultAudioSinkChanged() { root.syncNodes(); }
        function onDefaultAudioSourceChanged() { root.syncNodes(); }
    }

    Timer {
        interval: 2000
        running: true
        repeat: true
        onTriggered: root.syncNodes()
    }

    function syncNodes() {
        const vals = Pipewire.nodes.values;
        const cur = tracker.objects;
        if (vals.length !== cur.length
                || vals.some((n, i) => n.id !== cur[i].id))
            tracker.objects = vals;
    }

    // ----- master output -----
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var audio: sink && sink.ready ? sink.audio : null
    readonly property bool muted: audio ? audio.muted : false
    readonly property int volume: audio ? Math.round(audio.volume * 100) : 0
    readonly property string sinkName: sink
        ? (sink.description || sink.nickname || sink.name || "Output")
        : "No output"

    // ----- default input (microphone) -----
    readonly property var source: Pipewire.defaultAudioSource
    readonly property var sourceAudio: source && source.ready ? source.audio : null
    readonly property bool micMuted: sourceAudio ? sourceAudio.muted : false
    readonly property int micVolume: sourceAudio ? Math.round(sourceAudio.volume * 100) : 0
    readonly property string sourceName: source
        ? (source.description || source.nickname || source.name || "Input")
        : "No input"

    // ----- device & stream lists (keyed off authoritative media.class) -----
    readonly property var sinks: Pipewire.nodes.values
        .filter(n => n.ready && n.audio
            && (n.properties["media.class"] === "Audio/Sink"
                || (n.properties["media.class"] === undefined
                    && n.isSink && !n.isStream)))

    readonly property var sources: Pipewire.nodes.values
        .filter(n => n.ready && n.audio
            && n.properties["media.class"] === "Audio/Source")

    readonly property var streams: Pipewire.nodes.values
        .filter(n => n.ready && n.audio
            && n.properties["media.class"] === "Stream/Output/Audio")

    function streamName(n) {
        const app = n.properties["application.name"];
        const media = n.properties["media.name"];
        const p = app || n.nickname || n.name || "App";
        if (media && media !== p && media.toLowerCase() !== "playback")
            return p + " — " + media;
        return p;
    }

    // merge per-app streams into one row per application, preserving first-seen order
    readonly property var appGroups: {
        const groups = Object.create(null);
        const order = [];
        for (const s of root.streams) {
            const name = root.streamName(s);
            if (!(name in groups)) {
                groups[name] = { name: name, icon: root.appIcon(s), audios: [] };
                order.push(name);
            }
            groups[name].audios.push(s.audio);
        }
        return order.map(k => groups[k]);
    }

    // ----- Nerd Font icons -----
    function volumeIcon(vol, isMuted) {
        if (isMuted) return "󰝟";
        if (vol === 0) return "󰕿";
        if (vol < 50) return "󰖀";
        return "󰕾";
    }

    function deviceIcon(node, isSource) {
        if (!node) return isSource ? "\uf130" : "\uf028";
        const hay = ((node.description || "") + " " + (node.name || "")
                     + " " + (node.properties["device.icon-name"] || "")).toLowerCase();
        if (isSource) {
            if (hay.indexOf("bluez") !== -1 || hay.indexOf("headset") !== -1) return "\uf025";
            if (hay.indexOf("webcam") !== -1 || hay.indexOf("camera") !== -1) return "\uf03d";
            return "\uf130";
        }
        if (hay.indexOf("bluez") !== -1 || hay.indexOf("bluetooth") !== -1) return "\uf293";
        if (hay.indexOf("headphone") !== -1 || hay.indexOf("headset") !== -1) return "\uf025";
        if (hay.indexOf("hdmi") !== -1 || hay.indexOf("display") !== -1) return "\uf108";
        if (hay.indexOf("usb") !== -1) return "\uf287";
        return "\uf028";
    }

    function appIcon(node) {
        const hay = ((node.properties["application.name"] || "")
                     + " " + (node.name || "")).toLowerCase();
        if (/firefox|chrom|brave|zen|vivaldi|opera|webkit/.test(hay)) return "\uf268";
        if (/spotify|music|mpv|vlc|rhythmbox|cider|youtube|goytn/.test(hay)) return "\uf001";
        if (/discord|vesktop|telegram|slack|teams|zoom|signal/.test(hay)) return "\uf086";
        if (/steam|wine|proton|lutris|game/.test(hay)) return "\uf11b";
        return "\uf028";
    }

    // ----- actions -----
    function toggleMute() {
        if (root.audio) root.audio.muted = !root.audio.muted;
    }

    function stepVolume(delta) {
        if (!root.audio) return;
        root.audio.volume = Math.max(0, Math.min(1.5, root.audio.volume + delta));
    }

    function setVolume(v) {
        if (!root.audio) return;
        root.audio.volume = Math.max(0, Math.min(1.5, v));
    }

    function setSink(s) {
        if (s) Pipewire.preferredDefaultAudioSink = s;
    }

    function toggleMicMute() {
        if (root.sourceAudio) root.sourceAudio.muted = !root.sourceAudio.muted;
    }

    function setMicVolume(v) {
        if (!root.sourceAudio) return;
        root.sourceAudio.volume = Math.max(0, Math.min(1.0, v));
    }

    function setSource(s) {
        if (s) Pipewire.preferredDefaultAudioSource = s;
    }
}
