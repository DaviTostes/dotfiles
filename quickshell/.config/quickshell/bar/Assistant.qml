pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Live voice assistant controller backed by bar/assistant-daemon.py
// (Gemini 4 Live over v1beta WebSocket + PipeWire audio + direct PC tools).
//
// Opened by SUPER+A (`qs ipc call assistant toggle`) or the top-bar pill next
// to Clock. Zero background processes run while closed.
Item {
  id: root

  property bool open: false
  property bool minimized: false
  // "idle" | "connecting" | "listening" | "thinking" | "speaking" | "error"
  property string state: "idle"
  property bool needKey: false
  property bool keySaving: false
  property string errorMsg: ""
  property bool micMuted: false

  property string voice: "Aoede"
  readonly property var voices: ["Aoede", "Kore", "Puck", "Charon"]
  // Default assistant voice output volume (0..150%), persisted across sessions
  property int volume: 100
  property int preMuteVolume: 100

  property real micLevel: 0
  property real aiLevel: 0
  property var bars: [0.06, 0.06, 0.06, 0.06, 0.06, 0.06, 0.06, 0.06, 0.06]

  property string userText: ""
  property string aiText: ""
  // Dynamic action cards for the current turn:
  // [{ id, name, label, detail, running, ok, summary, preview, image, url }]
  property var actions: []
  // [{ title, url }]
  property var sources: []

  property bool playbackActive: false
  property bool turnDone: false
  property bool copied: false
  // True briefly while daemon captures screen or injects mouse/keyboard input
  // so Catcher drops immediately and HUD becomes click-through.
  property bool uiControlling: false

  signal pointerFx(var fx)

  property int sessionGen: 0
  property int procGen: 0
  property string pendingKey: ""
  property string stderrBuf: ""

  readonly property string prefsPath: Quickshell.stateDir + "/assistant-prefs.json"

  FileView {
    id: prefsFile
    path: root.prefsPath
    blockAllReads: true
    preload: true
    printErrors: false
    watchChanges: false
  }

  function loadPrefs() {
    const raw = prefsFile.text();
    if (!raw) return;
    try {
      const parsed = JSON.parse(raw);
      if (parsed && typeof parsed.voice === "string" && root.voices.indexOf(parsed.voice) >= 0)
        root.voice = parsed.voice;
      if (parsed && typeof parsed.volume === "number" && !isNaN(parsed.volume))
        root.volume = Math.max(0, Math.min(150, Math.round(parsed.volume)));
    } catch (e) {}
  }

  function savePrefs() {
    prefsFile.setText(JSON.stringify({ voice: root.voice, volume: root.volume }));
  }

  Timer {
    id: savePrefsTimer
    interval: 220
    onTriggered: root.savePrefs()
  }

  Component.onCompleted: root.loadPrefs()

  function resetBars() {
    root.micLevel = 0;
    root.aiLevel = 0;
    root.bars = [0.06, 0.06, 0.06, 0.06, 0.06, 0.06, 0.06, 0.06, 0.06];
  }

  function openSession() {
    stopFallback.stop();
    root.minimized = true;
    root.open = true;
    root.needKey = false;
    root.errorMsg = "";
    root.micMuted = false;
    root.userText = "";
    root.aiText = "";
    root.actions = [];
    root.sources = [];
    root.playbackActive = false;
    root.turnDone = false;
    root.copied = false;
    root.uiControlling = false;
    root.resetBars();
    root.startDaemon();
  }

  function startDaemon() {
    root.sessionGen++;
    root.state = "connecting";
    root.needKey = false;
    root.errorMsg = "";
    root.stderrBuf = "";
    root.turnDone = false;
    root.playbackActive = false;

    if (daemonProc.running) {
      daemonProc.write('{"cmd":"stop"}\n');
      daemonProc.running = false;
    }
    const gen = root.sessionGen;
    Qt.callLater(() => {
      if (!root.open || root.sessionGen !== gen) return;
      root.procGen = gen;
      daemonProc.command = [
        "python3",
        Quickshell.shellPath("bar/assistant-daemon.py"),
        root.voice,
        (root.volume / 100.0).toFixed(2)
      ];
      daemonProc.running = true;
    });
  }

  function closeSession() {
    if (!root.open && !daemonProc.running) return;
    root.sessionGen++;
    root.open = false;
    root.state = "idle";
    root.turnDone = false;
    root.playbackActive = false;
    root.uiControlling = false;
    root.resetBars();

    if (daemonProc.running) {
      daemonProc.write('{"cmd":"stop"}\n');
      stopFallback.restart();
    }
  }

  function minimize() {
    if (root.open) root.minimized = true;
  }

  function restore() {
    if (root.open) root.minimized = false;
  }

  function toggle() {
    if (!root.open) root.openSession();
    else root.closeSession();
  }

  function setVolume(pct) {
    const clamped = Math.max(0, Math.min(150, Math.round(pct)));
    if (clamped === root.volume) return;
    root.volume = clamped;
    if (clamped > 0) root.preMuteVolume = clamped;
    root.sendCmd({ cmd: "volume", value: clamped / 100.0 });
    savePrefsTimer.restart();
  }

  function stepVolume(delta) {
    root.setVolume(root.volume + delta);
  }

  function toggleOutputMute() {
    if (root.volume > 0) {
      root.preMuteVolume = root.volume;
      root.setVolume(0);
    } else {
      root.setVolume(root.preMuteVolume > 0 ? root.preMuteVolume : 100);
    }
  }

  function sendCmd(obj) {
    if (!daemonProc.running) return;
    daemonProc.write(JSON.stringify(obj) + "\n");
  }

  function toggleMicMute() {
    if (!root.open) return;
    root.micMuted = !root.micMuted;
    root.sendCmd({ cmd: "mute_mic", muted: root.micMuted });
    if (root.micMuted) root.micLevel = 0;
  }

  function interrupt() {
    if (!root.open) return;
    root.sendCmd({ cmd: "interrupt" });
    root.playbackActive = false;
    if (root.state === "speaking") root.state = "listening";
  }

  function sendText(txt) {
    const clean = (txt || "").trim();
    if (!clean || !root.open || !daemonProc.running) return;
    root.aiText = "";
    root.sources = [];
    root.actions = [];
    root.turnDone = false;
    root.sendCmd({ cmd: "text", text: clean });
  }

  function setVoice(v) {
    if (root.voices.indexOf(v) < 0 || v === root.voice) return;
    root.voice = v;
    root.savePrefs();
    if (root.open && !root.needKey)
      root.startDaemon();
  }

  function cycleVoice() {
    const idx = root.voices.indexOf(root.voice);
    const next = root.voices[(idx + 1) % root.voices.length];
    root.setVoice(next);
  }

  function copyAiText() {
    root.copyText(root.aiText);
  }

  function copyText(txt) {
    const clean = (txt || "").trim();
    if (!clean) return;
    Quickshell.execDetached(["wl-copy", "--", clean]);
    root.copied = true;
    copiedReset.restart();
  }

  function saveApiKey(rawKey) {
    const k = (rawKey || "").trim();
    if (!k || root.keySaving) return;
    root.keySaving = true;
    root.errorMsg = "";
    root.pendingKey = k;
    keySaveProc.command = [
      "sh", "-c",
      'umask 077; mkdir -p "$HOME/.local/state/quickshell" && IFS= read -r k && printf "%s\\n" "$k" > "$HOME/.local/state/quickshell/gemini.key" && chmod 600 "$HOME/.local/state/quickshell/gemini.key"'
    ];
    keySaveProc.running = true;
  }

  function handleMessage(line) {
    if (!line || !root.open) return;
    let msg = null;
    try { msg = JSON.parse(line); } catch (e) { return; }
    if (!msg || typeof msg !== "object") return;

    const t = msg.type;
    if (t === "state") {
      const s = String(msg.state || "");
      if (s) root.state = s;
    } else if (t === "levels") {
      root.micLevel = Number(msg.mic) || 0;
      root.aiLevel = Number(msg.ai) || 0;
      if (Array.isArray(msg.bars) && msg.bars.length === 9)
        root.bars = msg.bars;
    } else if (t === "user_text") {
      const txt = String(msg.text || "");
      if (!msg.append) {
        root.userText = txt;
        root.aiText = "";
        root.sources = [];
        root.actions = [];
        root.turnDone = false;
      } else {
        root.userText += txt;
      }
    } else if (t === "ai_text") {
      const txt = String(msg.text || "");
      root.turnDone = false;
      if (!msg.append) root.aiText = txt;
      else root.aiText += txt;
    } else if (t === "tool_start") {
      root.turnDone = false;
      const item = {
        id: String(msg.id || ("act-" + Date.now())),
        name: String(msg.name || "tool"),
        label: String(msg.label || msg.name || "Ação"),
        detail: String(msg.detail || ""),
        running: true,
        ok: true,
        summary: "",
        preview: "",
        image: "",
        url: String(msg.url || "")
      };
      const next = root.actions.slice(-4);
      next.push(item);
      root.actions = next;
    } else if (t === "tool_done") {
      const cid = String(msg.id || "");
      const cname = String(msg.name || "");
      const next = [];
      let matched = false;
      for (let i = 0; i < root.actions.length; i++) {
        const a = root.actions[i];
        if (!matched && ((cid && a.id === cid) || (!cid && a.name === cname && a.running))) {
          matched = true;
          next.push({
            id: a.id,
            name: a.name,
            label: a.label,
            detail: a.detail,
            running: false,
            ok: Boolean(msg.ok),
            summary: String(msg.summary || ""),
            preview: String(msg.preview || ""),
            image: String(msg.image || ""),
            url: String(msg.url || a.url || "")
          });
        } else {
          next.push(a);
        }
      }
      if (!matched) {
        next.push({
          id: cid || ("act-" + Date.now()),
          name: cname || "tool",
          label: cname || "Ação",
          detail: "",
          running: false,
          ok: Boolean(msg.ok),
          summary: String(msg.summary || ""),
          preview: String(msg.preview || ""),
          image: String(msg.image || ""),
          url: String(msg.url || "")
        });
      }
      root.actions = next;
    } else if (t === "search_queries") {
      const qs = Array.isArray(msg.queries) ? msg.queries : [];
      if (qs.length > 0) {
        const qText = qs.join(" · ");
        const next = [];
        let updated = false;
        for (let i = 0; i < root.actions.length; i++) {
          const a = root.actions[i];
          if (a.name === "google_search") {
            updated = true;
            next.push({
              id: a.id,
              name: "google_search",
              label: "Busca Google",
              detail: qText,
              running: false,
              ok: true,
              summary: qs.length > 1 ? (qs.length + " buscas") : "",
              preview: "",
              image: "",
              url: ""
            });
          } else {
            next.push(a);
          }
        }
        if (!updated) {
          next.push({
            id: "search-" + Date.now(),
            name: "google_search",
            label: "Busca Google",
            detail: qText,
            running: false,
            ok: true,
            summary: "",
            preview: "",
            image: "",
            url: ""
          });
        }
        root.actions = next.slice(-5);
      }
    } else if (t === "sources") {
      if (Array.isArray(msg.items) && msg.items.length > 0) {
        root.sources = msg.items;
      }
    } else if (t === "ui_control") {
      root.uiControlling = Boolean(msg.active);
    } else if (t === "pointer_fx") {
      root.pointerFx(msg);
    } else if (t === "playback") {
      root.playbackActive = Boolean(msg.active);
      if (root.playbackActive) {
        root.state = "speaking";
      } else if (root.turnDone && root.open) {
        root.state = "listening";
      }
    } else if (t === "turn_complete") {
      root.turnDone = true;
      if (!root.playbackActive && root.open) {
        root.state = "listening";
      }
    } else if (t === "interrupted") {
      root.playbackActive = false;
      root.turnDone = false;
      if (root.open) root.state = "listening";
    } else if (t === "error") {
      const code = String(msg.code || "");
      const m = String(msg.message || "Erro desconhecido");
      if (code === "need_key") {
        root.needKey = true;
        root.errorMsg = "";
        root.state = "idle";
        root.minimized = false;
      } else {
        root.errorMsg = m;
        root.state = "error";
        if (code === "auth") {
          root.needKey = true;
          root.minimized = false;
        }
      }
    }
  }

  Process {
    id: daemonProc
    stdinEnabled: true
    stdout: SplitParser {
      onRead: data => root.handleMessage(data)
    }
    stderr: StdioCollector {
      onStreamFinished: root.stderrBuf = text
    }
    onExited: (exitCode, exitStatus) => {
      if (root.procGen !== root.sessionGen) return;
      root.uiControlling = false;
      if (!root.open) return;
      if (!root.needKey && root.errorMsg === "" && exitCode !== 0) {
        const tail = (root.stderrBuf || "").trim().split("\n").pop() || "";
        root.errorMsg = tail !== "" ? tail.slice(0, 180)
            : ("Assistente encerrado (código " + exitCode + ")");
        root.state = "error";
      }
    }
  }

  Process {
    id: keySaveProc
    stdinEnabled: true
    onStarted: {
      keySaveProc.write(root.pendingKey + "\n");
      root.pendingKey = "";
    }
    onExited: (exitCode, exitStatus) => {
      root.keySaving = false;
      if (exitCode === 0) {
        root.needKey = false;
        root.errorMsg = "";
        if (root.open) root.startDaemon();
      } else {
        root.errorMsg = "Falha ao salvar ~/.local/state/quickshell/gemini.key";
        root.state = "error";
      }
    }
  }

  Timer {
    id: stopFallback
    interval: 350
    onTriggered: {
      if (daemonProc.running) daemonProc.running = false;
    }
  }

  Timer {
    id: copiedReset
    interval: 1500
    onTriggered: root.copied = false
  }
}
