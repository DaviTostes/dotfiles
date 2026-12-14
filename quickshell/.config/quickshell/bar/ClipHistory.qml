import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import "../hyprconf"

// Super+Alt+Space clipboard history (cliphist + wl-copy).
// Two-column Raycast-style overlay: searchable history list on the left with
// per-item delete & 2-click wipe, live image/full-text preview on the right.
PanelWindow {
  id: root

  property bool open: false

  // cliphist entries, newest first: { id, preview, previewL, isImage, meta }
  property var items: []
  property var results: []
  property int selected: 0

  // preview state for currently selected entry
  property string previewId: ""
  property bool previewIsImage: false
  property string previewText: ""
  property string previewImageUrl: ""
  property string previewMeta: ""
  property bool previewLoading: false

  // 2-click wipe confirmation
  property bool wipeArmed: false
  Timer { id: wipeArmTimer; interval: 3000; onTriggered: root.wipeArmed = false }

  readonly property int rowHeight: 34
  readonly property int maxResults: 80
  readonly property string previewDir:
      (Quickshell.env("XDG_RUNTIME_DIR") || ("/tmp/qs-" + (Quickshell.env("USER") || "user"))) + "/qs-clip-preview"

  // stays mapped briefly while closing so the fades can play
  visible: root.open || hideTimer.running
  Timer { id: hideTimer; interval: 190 }

  color: "transparent"
  anchors { top: true; bottom: true; left: true; right: true }
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

  // ---------------------------------------------------------------
  // cliphist parsing & filtering
  // ---------------------------------------------------------------

  function wordStart(t, i) {
    return i === 0 || t[i - 1] === " " || t[i - 1] === "\t"
        || t[i - 1] === "-" || t[i - 1] === "/";
  }

  function score(q, t) {
    let qi = 0, sc = 0, streak = 0, last = -2;
    for (let ti = 0; ti < t.length && qi < q.length; ti++) {
      if (t[ti] !== q[qi]) continue;
      streak = (ti === last + 1) ? streak + 1 : 1;
      sc += 10 + (wordStart(t, ti) ? 8 : 0) + streak * 2
            - Math.min(ti, 20) * 0.1;
      last = ti;
      qi++;
    }
    return qi === q.length ? sc : 0;
  }

  function parseList(raw) {
    const out = [];
    const lines = raw.split("\n");
    const imgRe = /^\[\[\s*binary data\s+([^\]]*\b(?:png|jpe?g|webp|bmp|gif|avif|tiff)\b[^\]]*)\]\]$/i;

    for (let i = 0; i < lines.length; i++) {
      const line = lines[i];
      if (line === "") continue;
      const tab = line.indexOf("\t");
      if (tab <= 0) continue;
      const id = line.slice(0, tab);
      if (!/^\d+$/.test(id)) continue;

      const preview = line.slice(tab + 1);
      const m = imgRe.exec(preview.trim());
      out.push({
        id: id,
        preview: m ? ("Image · " + m[1].trim()) : preview,
        previewL: preview.toLowerCase(),
        isImage: m !== null,
        meta: m ? m[1].trim() : "",
      });
    }

    root.items = out;
    root.update();
  }

  function refresh() {
    root.selected = 0;
    if (!listProc.running) listProc.running = true;
  }

  function setResults(out) {
    const old = root.results;
    let same = old.length === out.length;
    for (let i = 0; same && i < out.length; i++) same = old[i] === out[i];
    if (!same) root.results = out;
    if (root.selected >= out.length) root.selected = Math.max(0, out.length - 1);
    root.schedulePreview();
  }

  function update() {
    const q = field.text.trim();
    if (q === "") {
      root.setResults(root.items.slice(0, root.maxResults));
      return;
    }

    const ql = q.toLowerCase();
    const hits = [];
    for (let i = 0; i < root.items.length; i++) {
      const it = root.items[i];
      const s = root.score(ql, it.previewL);
      if (s > 0) hits.push({ s: s, i: i, it: it });
    }
    hits.sort((a, b) => (b.s - a.s) || (a.i - b.i));

    const out = [];
    for (let i = 0; i < hits.length && i < root.maxResults; i++) out.push(hits[i].it);
    root.setResults(out);
  }

  function move(delta) {
    const n = root.results.length;
    if (n === 0) return;
    root.selected = ((root.selected + delta) % n + n) % n;
    list.positionViewAtIndex(root.selected, ListView.Contain);
    root.schedulePreview();
  }

  function activate() {
    const entry = root.results[root.selected];
    if (!entry) return;
    root.close();
    Quickshell.execDetached(["sh", "-c", 'cliphist decode "$1" | wl-copy', "sh", entry.id]);
  }

  function deleteEntry(entry) {
    if (!entry || !/^\d+$/.test(entry.id)) return;
    // remove optimistically from items so UI reacts instantaneously
    const next = [];
    for (let i = 0; i < root.items.length; i++)
      if (root.items[i].id !== entry.id) next.push(root.items[i]);
    root.items = next;
    if (root.previewId === entry.id) root.clearPreview();
    root.update();
    Quickshell.execDetached(["sh", "-c", 'printf "%s\\t" "$1" | cliphist delete', "sh", entry.id]);
  }

  function deleteSelected() {
    const entry = root.results[root.selected];
    if (entry) root.deleteEntry(entry);
  }

  function triggerWipe() {
    if (!root.wipeArmed) {
      root.wipeArmed = true;
      wipeArmTimer.restart();
      return;
    }
    wipeArmTimer.stop();
    root.wipeArmed = false;
    root.items = [];
    root.results = [];
    root.selected = 0;
    root.clearPreview();
    Quickshell.execDetached(["cliphist", "wipe"]);
  }

  // ---------------------------------------------------------------
  // live preview loader (debounced 80ms)
  // ---------------------------------------------------------------

  function clearPreview() {
    previewDebounce.stop();
    root.previewId = "";
    root.previewIsImage = false;
    root.previewText = "";
    root.previewImageUrl = "";
    root.previewMeta = "";
    root.previewLoading = false;
  }

  function schedulePreview() {
    if (!root.open) return;
    const entry = root.results[root.selected];
    if (!entry) { root.clearPreview(); return; }
    if (entry.id === root.previewId) return;
    previewDebounce.restart();
  }

  Timer {
    id: previewDebounce
    interval: 80
    onTriggered: root.loadPreview()
  }

  function loadPreview() {
    if (!root.open) return;
    const entry = root.results[root.selected];
    if (!entry) { root.clearPreview(); return; }
    root.previewId = entry.id;
    root.previewIsImage = entry.isImage;
    root.previewMeta = entry.meta;
    root.previewLoading = true;
    if (entry.isImage) {
      root.previewText = "";
      root.previewImageUrl = "";
      imgPreviewProc.running = false;
      imgPreviewProc.targetId = entry.id;
      imgPreviewProc.command = ["sh", "-c",
        'mkdir -m 0700 -p "$1"; out="$1/item-$2.img"; ' +
        'cliphist decode "$2" > "$out" 2>/dev/null && printf "%s\\t%s" "$out" "$2"',
        "sh", root.previewDir, entry.id];
      imgPreviewKick.restart();
    } else {
      root.previewImageUrl = "";
      textPreviewProc.running = false;
      textPreviewProc.targetId = entry.id;
      textPreviewProc.command = ["sh", "-c",
        'cliphist decode "$1" 2>/dev/null | head -c 16384',
        "sh", entry.id];
      textPreviewKick.restart();
    }
  }

  Timer { id: imgPreviewKick; interval: 10; onTriggered: imgPreviewProc.running = true }
  Timer { id: textPreviewKick; interval: 10; onTriggered: textPreviewProc.running = true }

  Process {
    id: imgPreviewProc
    property string targetId: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        const t = text.trim();
        const i = t.lastIndexOf("\t");
        if (i < 0) { root.previewLoading = false; return; }
        const id = t.slice(i + 1);
        if (id !== root.previewId) return;
        root.previewImageUrl = "file://" + t.slice(0, i);
        root.previewLoading = false;
      }
    }
  }

  Process {
    id: textPreviewProc
    property string targetId: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (textPreviewProc.targetId !== root.previewId) return;
        root.previewText = text;
        root.previewLoading = false;
      }
    }
  }

  Process {
    id: listProc
    command: ["cliphist", "list"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.parseList(text)
    }
  }

  Component.onCompleted: root.refresh()

  // ---------------------------------------------------------------
  // open / close
  // ---------------------------------------------------------------

  function openFocused() {
    const m = Hyprland.focusedMonitor;
    if (m) {
      for (let i = 0; i < Quickshell.screens.length; i++) {
        const s = Quickshell.screens[i];
        const sm = Hyprland.monitorFor(s);
        if (sm && sm.name === m.name) { root.screen = s; break; }
      }
    }

    hideTimer.stop();
    root.wipeArmed = false;
    field.text = "";
    root.refresh();
    root.open = true;
    root.schedulePreview();
    Qt.callLater(() => field.forceActiveFocus());
  }

  function toggle() {
    if (root.open) root.close();
    else root.openFocused();
  }

  function close() {
    if (!root.open) return;
    root.open = false;
    root.wipeArmed = false;
    wipeArmTimer.stop();
    previewDebounce.stop();
    hideTimer.restart();
    // clean up decoded temporary preview images
    Quickshell.execDetached(["rm", "-rf", root.previewDir]);
  }

  // ---------------------------------------------------------------
  // visuals
  // ---------------------------------------------------------------

  Rectangle {
    anchors.fill: parent
    color: Theme.deep
    opacity: root.open ? 0.55 : 0
    Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }

    MouseArea {
      anchors.fill: parent
      onClicked: root.close()
    }
  }

  Rectangle {
    id: card

    anchors.centerIn: parent
    width: Math.min(800, Math.max(520, (root.screen ? root.screen.width : 1920) - 80))
    height: 452
    radius: 10
    color: Theme.bg
    border.color: Theme.border
    border.width: 1
    clip: true

    opacity: root.open ? 1 : 0
    scale: root.open ? 1 : 0.97
    Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
    transform: Translate {
      y: root.open ? 0 : -10
      Behavior on y { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
    }

    MouseArea { anchors.fill: parent }

    Shortcut {
      sequence: "Escape"
      context: Qt.ApplicationShortcut
      enabled: root.open
      onActivated: root.close()
    }

    Shortcut {
      sequence: "Shift+Delete"
      context: Qt.ApplicationShortcut
      enabled: root.open
      onActivated: root.deleteSelected()
    }

    ColumnLayout {
      anchors.fill: parent
      anchors.margins: 12
      spacing: 10

      // ----- top search + count + wipe bar -----
      Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 40
        radius: 8
        color: Theme.surface
        border.color: field.activeFocus ? Theme.accent2 : Theme.border
        border.width: 1
        Behavior on border.color { ColorAnimation { duration: 150 } }

        RowLayout {
          anchors.fill: parent
          anchors.leftMargin: 12
          anchors.rightMargin: 8
          spacing: 10

          Text {
            text: "\uf0c5"
            font.family: Theme.font
            font.pixelSize: 13
            color: Theme.accent2
          }

          TextField {
            id: field
            Layout.fillWidth: true
            background: null
            focus: root.open
            placeholderText: "Search clipboard history…"
            placeholderTextColor: Theme.idleText
            color: Theme.text
            font.family: Theme.font
            font.pixelSize: 13
            selectionColor: Theme.hover
            selectedTextColor: Theme.accent
            onTextChanged: root.update()
            Keys.onDownPressed: root.move(1)
            Keys.onUpPressed: root.move(-1)
            Keys.onReturnPressed: root.activate()
            Keys.onEnterPressed: root.activate()
            Keys.onEscapePressed: root.close()
            Keys.onDeletePressed: event => {
              if (field.text === "" || (event.modifiers & Qt.ShiftModifier)) {
                root.deleteSelected();
                event.accepted = true;
              } else {
                event.accepted = false;
              }
            }
          }

          Text {
            visible: root.results.length > 0
            text: root.results.length + " item" + (root.results.length === 1 ? "" : "s")
            font.family: Theme.font
            font.pixelSize: 10
            color: Theme.muted
          }

          Rectangle {
            visible: root.items.length > 0
            implicitWidth: wipeLbl.implicitWidth + 14
            implicitHeight: 24
            radius: 6
            color: root.wipeArmed
                ? Theme.err
                : (wipeMa.containsMouse ? Qt.alpha(Theme.err, 0.2) : Theme.bg)
            border.width: 1
            border.color: root.wipeArmed || wipeMa.containsMouse ? Theme.err : Theme.border
            Behavior on color { ColorAnimation { duration: 150 } }
            Behavior on border.color { ColorAnimation { duration: 150 } }

            Text {
              id: wipeLbl
              anchors.centerIn: parent
              text: root.wipeArmed ? "confirm wipe?" : "\uf1f8 clear"
              font.family: Theme.font
              font.bold: root.wipeArmed
              font.pixelSize: 10
              color: root.wipeArmed ? Theme.deep : (wipeMa.containsMouse ? Theme.err : Theme.muted)
            }

            MouseArea {
              id: wipeMa
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.triggerWipe()
            }
          }
        }
      }

      // ----- two-column split: list (left) + live preview (right) -----
      RowLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        spacing: 10

        // left: entries list
        Item {
          Layout.preferredWidth: Math.round(card.width * 0.48)
          Layout.fillHeight: true

          Text {
            anchors.centerIn: parent
            visible: root.results.length === 0 && !listProc.running
            text: root.items.length === 0 ? "clipboard vazio" : "nada encontrado"
            color: Theme.muted
            font.family: Theme.font
            font.pixelSize: 12
          }

          ListView {
            id: list
            anchors.fill: parent
            clip: true
            model: root.results
            currentIndex: root.selected
            boundsBehavior: Flickable.StopAtBounds
            highlightFollowsCurrentItem: true
            highlightMoveDuration: 130
            highlight: Rectangle {
              radius: 7
              color: Theme.hover
              border.width: 1
              border.color: Qt.alpha(Theme.accent, 0.25)
            }

            ScrollBar.vertical: ScrollBar {
              id: lbar
              policy: ScrollBar.AsNeeded
              width: 4
              contentItem: Rectangle {
                implicitWidth: 4
                radius: 2
                color: lbar.pressed ? Theme.accent2 : Theme.border
                opacity: lbar.active ? 0.9 : 0.45
              }
              background: Item { }
            }

            delegate: Item {
              id: del
              required property var modelData
              required property int index

              width: list.width - (lbar.visible ? 8 : 0)
              height: root.rowHeight

              Rectangle {
                anchors.fill: parent
                radius: 7
                color: del.index !== root.selected && rowMouse.containsMouse
                     ? Theme.surface : "transparent"
                Behavior on color { ColorAnimation { duration: 120 } }
              }

              MouseArea {
                id: rowMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onEntered: {
                  if (root.selected !== del.index) {
                    root.selected = del.index;
                    root.schedulePreview();
                  }
                }
                onClicked: {
                  root.selected = del.index;
                  root.activate();
                }
              }

              RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 8
                spacing: 8

                Text {
                  Layout.preferredWidth: 14
                  horizontalAlignment: Text.AlignHCenter
                  text: del.modelData.isImage ? "\uf03e" : "\uf0f6"
                  font.family: Theme.font
                  font.pixelSize: 11
                  color: del.modelData.isImage ? Theme.live
                       : (del.index === root.selected ? Theme.accent : Theme.muted)
                }

                Text {
                  Layout.fillWidth: true
                  textFormat: Text.PlainText
                  text: del.modelData.preview
                  color: del.index === root.selected ? Theme.text : Theme.muted
                  font.family: Theme.font
                  font.pixelSize: 12
                  elide: Text.ElideRight
                  Behavior on color { ColorAnimation { duration: 120 } }
                }

                // delete single entry button
                Rectangle {
                  Layout.preferredWidth: 20
                  Layout.preferredHeight: 20
                  radius: 5
                  opacity: del.index === root.selected || rowMouse.containsMouse || delBtnMa.containsMouse ? 1 : 0
                  Behavior on opacity { NumberAnimation { duration: 120 } }
                  color: delBtnMa.containsMouse ? Qt.alpha(Theme.err, 0.22) : "transparent"
                  Behavior on color { ColorAnimation { duration: 130 } }

                  Text {
                    anchors.centerIn: parent
                    text: "\uf00d"
                    font.family: Theme.font
                    font.pixelSize: 10
                    color: delBtnMa.containsMouse ? Theme.err : Theme.muted
                  }

                  MouseArea {
                    id: delBtnMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.deleteEntry(del.modelData)
                  }
                }
              }
            }
          }
        }

        // right: live preview card
        Rectangle {
          Layout.fillWidth: true
          Layout.fillHeight: true
          radius: 8
          color: Theme.surface
          border.width: 1
          border.color: Theme.border
          clip: true

          ColumnLayout {
            anchors.fill: parent
            anchors.margins: 10
            spacing: 8

            RowLayout {
              Layout.fillWidth: true

              Text {
                Layout.fillWidth: true
                text: root.previewId === "" ? "PREVIEW"
                    : root.previewIsImage ? "IMAGE PREVIEW"
                    : "TEXT PREVIEW"
                font.family: Theme.font
                font.bold: true
                font.pixelSize: 9
                font.letterSpacing: 0.7
                color: Theme.accent2
              }

              Text {
                visible: root.previewId !== "" && !root.previewLoading
                textFormat: Text.PlainText
                text: root.previewIsImage
                    ? root.previewMeta
                    : (root.previewText.length + " chars · " + root.previewText.split("\n").length + " lines")
                font.family: Theme.font
                font.pixelSize: 9
                color: Theme.muted
              }
            }

            Rectangle {
              Layout.fillWidth: true
              Layout.preferredHeight: 1
              color: Theme.border
            }

            // preview body
            Item {
              Layout.fillWidth: true
              Layout.fillHeight: true

              // empty / loading state
              Text {
                anchors.centerIn: parent
                visible: root.previewId === "" || root.previewLoading
                text: root.previewLoading ? "loading preview…" : "select an item to preview"
                font.family: Theme.font
                font.pixelSize: 11
                color: Theme.idleText
              }

              // image preview
              Image {
                id: previewImg
                anchors.fill: parent
                visible: root.previewIsImage && root.previewImageUrl !== ""
                source: root.previewIsImage ? root.previewImageUrl : ""
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                cache: false
                opacity: status === Image.Ready ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
              }

              // scrollable text preview
              ScrollView {
                id: textScroll
                anchors.fill: parent
                visible: !root.previewIsImage && root.previewId !== "" && !root.previewLoading
                clip: true
                contentWidth: availableWidth
                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                ScrollBar.vertical: ScrollBar {
                  policy: ScrollBar.AsNeeded
                  width: 4
                  contentItem: Rectangle {
                    implicitWidth: 4
                    radius: 2
                    color: Theme.border
                  }
                  background: Item { }
                }

                Text {
                  width: textScroll.availableWidth - 6
                  textFormat: Text.PlainText
                  wrapMode: Text.WrapAnywhere
                  text: root.previewText
                  font.family: Theme.font
                  font.pixelSize: 11
                  color: Theme.text
                }
              }
            }

            // keyboard hint footer
            Text {
              Layout.fillWidth: true
              horizontalAlignment: Text.AlignRight
              text: "Enter copy · Shift+Del remove · Esc close"
              font.family: Theme.font
              font.pixelSize: 9
              color: Theme.idleText
            }
          }
        }
      }
    }
  }
}
