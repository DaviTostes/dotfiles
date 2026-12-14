pragma Singleton
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Notifications
import QtQuick

// Native notification daemon (replaces swaync). Owns the
// org.freedesktop.Notifications bus name. Live notifications are rendered as
// toasts by each bar's Toasts window; every notification is also kept in a
// capped history that the clock pill's panel lists.
//
// Lifecycle model: a notification stays tracked for its whole life so its
// actions remain invocable from the history even after its toast is hidden.
// Clicking a notification (toast or history) invokes the app's default
// action and, when the app doesn't bring its own window forward (Chromium
// web notifications usually don't), focuses that app's window through
// Hyprland. Only "clear all" closes the notifications for real.
Item {
  id: root

  // suppress toasts while on; notifications still reach the history
  property bool dnd: false
  onDndChanged: if (dnd) root.hideAllToasts()

  // cap on simultaneously visible toasts: when a burst arrives, the oldest
  // excess toast is hidden instead of stacking (0 = no cap)
  property int maxToasts: 5

  // ids whose toast is hidden — they remain tracked (and actionable)
  // hiddenTick re-evaluates toastList when the (plain) object is mutated
  readonly property var hiddenIds: ({})
  property int hiddenTick: 0

  // centralized per-notification remaining toast lifetime (ms) and
  // cross-monitor hover refcount, so hovering a toast on one monitor pauses
  // expiry on all monitors and burst Repeater rebuilds never reset timers
  readonly property var toastRemaining: ({})
  readonly property var toastHoverCount: ({})
  property real lastTickMs: 0

  function toastDuration(n) {
    const critical = n.urgency === NotificationUrgency.Critical;
    const low = n.urgency === NotificationUrgency.Low;
    // baseline per urgency (8s normal / 4s low / 12s critical), honoring
    // longer app hints up to 20s
    const base = critical ? 12000 : (low ? 4000 : 8000);
    return n.expireTimeout > 0
        ? Math.max(base, Math.min(20000, n.expireTimeout))
        : base;
  }

  function setToastHovered(nid, hovered) {
    const cur = root.toastHoverCount[nid] || 0;
    const next = Math.max(0, cur + (hovered ? 1 : -1));
    if (next > 0) root.toastHoverCount[nid] = next;
    else delete root.toastHoverCount[nid];
  }

  Timer {
    id: expiryTicker
    interval: 250
    repeat: true
    running: root.pending > 0
    onRunningChanged: if (running) root.lastTickMs = Date.now()
    onTriggered: {
      const now = Date.now();
      const dt = Math.max(0, Math.min(1000, now - (root.lastTickMs || now)));
      root.lastTickMs = now;
      const liveIds = {};
      let changed = false;
      for (const n of server.trackedNotifications.values) {
        liveIds[n.id] = true;
        if (root.hiddenIds[n.id]) continue;
        if ((root.toastHoverCount[n.id] || 0) > 0) continue;
        const cur = root.toastRemaining[n.id] !== undefined
            ? root.toastRemaining[n.id] : root.toastDuration(n);
        const rem = cur - dt;
        if (rem <= 0) {
          root.hiddenIds[n.id] = true;
          delete root.toastRemaining[n.id];
          changed = true;
        } else {
          root.toastRemaining[n.id] = rem;
        }
      }
      // prune entries for notifications closed externally by their app
      for (const id in root.hiddenIds) if (!liveIds[id]) delete root.hiddenIds[id];
      for (const id in root.toastRemaining) if (!liveIds[id]) delete root.toastRemaining[id];
      for (const id in root.toastHoverCount) if (!liveIds[id]) delete root.toastHoverCount[id];
      if (changed) root.hiddenTick++;
    }
  }

  readonly property var toastList: {
    root.hiddenTick;
    return server.trackedNotifications.values.filter(n => !root.hiddenIds[n.id]);
  }
  readonly property int pending: toastList.length

  readonly property alias historyModel: history
  readonly property int historyCount: history.count

  NotificationServer {
    id: server

    // advertise only what we actually use/render
    bodySupported: true
    bodyMarkupSupported: false
    actionsSupported: true
    imageSupported: true
    persistenceSupported: true

    // do not re-emit on reload: history would duplicate and the toast stack
    // is rebuilt by the (reloaded) bars anyway
    keepOnReload: false

    onNotification: n => {
      // tracking must happen before anything else: an untracked notification
      // is discarded by the server and its actions become unreachable
      n.tracked = true;
      root.recordHistory(n);
      if (root.dnd) root.hideToast(n); else root.showToast(n);
      root.enforceToastLimit();
    }
  }

  ListModel { id: history }

  // ---------- history ----------
  function recordHistory(n) {
    // apps that keep updating one notification (progress bars, volume,
    // now-playing…) reuse the same id: update in place instead of adding a
    // row per change
    for (let i = 0; i < history.count; i++) {
      if (history.get(i).nid === n.id) {
        history.setProperty(i, "app", n.appName);
        history.setProperty(i, "summary", n.summary);
        history.setProperty(i, "body", n.body);
        history.setProperty(i, "critical",
            n.urgency === NotificationUrgency.Critical);
        if (i > 0) history.move(i, 0, 1);
        return;
      }
    }
    history.insert(0, {
      nid: n.id,
      app: n.appName,
      summary: n.summary,
      body: n.body,
      critical: n.urgency === NotificationUrgency.Critical,
    });
    if (history.count > 50) {
      const old = history.get(history.count - 1).nid;
      history.remove(history.count - 1);
      root.close(old);
    }
  }

  // ---------- toast visibility ----------
  function showToast(n) {
    delete root.hiddenIds[n.id];
    root.toastRemaining[n.id] = root.toastDuration(n);
    root.lastTickMs = Date.now();
    root.hiddenTick++;
  }

  function hideToast(n) {
    root.hiddenIds[n.id] = true;
    delete root.toastRemaining[n.id];
    delete root.toastHoverCount[n.id];
    root.hiddenTick++;
  }

  function hideAllToasts() {
    let changed = false;
    for (const n of server.trackedNotifications.values) {
      if (!root.hiddenIds[n.id]) {
        root.hiddenIds[n.id] = true;
        delete root.toastRemaining[n.id];
        delete root.toastHoverCount[n.id];
        changed = true;
      }
    }
    if (changed) root.hiddenTick++;
  }

  // Keep at most maxToasts on screen by hiding the oldest excess ones. Order
  // is read off the history ListModel (newest first), so this does not depend
  // on the order the server hands out trackedNotifications.
  function enforceToastLimit() {
    if (root.maxToasts <= 0) return;
    const visible = server.trackedNotifications.values.filter(
        n => !root.hiddenIds[n.id]);
    if (visible.length <= root.maxToasts) return;
    const rank = {};
    for (let i = 0; i < history.count; i++)
      rank[history.get(i).nid] = i;
    visible.sort((a, b) => {
      const ra = rank[a.id] === undefined ? -1 : rank[a.id];
      const rb = rank[b.id] === undefined ? -1 : rank[b.id];
      return rb - ra; // larger history index = older, so oldest comes first
    });
    const drop = visible.length - root.maxToasts;
    for (let i = 0; i < drop; i++) root.hiddenIds[visible[i].id] = true;
    root.hiddenTick++;
  }

  // ---------- lifetime ----------
  function find(nid) {
    for (const n of server.trackedNotifications.values)
      if (n.id === nid) return n;
    return null;
  }

  // untracking discards the notification and notifies the client; calling
  // dismiss()/expire() afterwards would touch a destroyed object
  function close(nid) {
    delete root.hiddenIds[nid];
    delete root.toastRemaining[nid];
    delete root.toastHoverCount[nid];
    const n = root.find(nid);
    if (n) n.tracked = false;
  }

  // remove a single entry from both the history list and live server tracking
  function removeHistory(nid) {
    for (let i = 0; i < history.count; i++) {
      if (history.get(i).nid === nid) {
        history.remove(i);
        break;
      }
    }
    root.close(nid);
    root.hiddenTick++;
  }

  function clearAll() {
    const snap = server.trackedNotifications.values.slice();
    for (const n of snap) {
      delete root.hiddenIds[n.id];
      delete root.toastRemaining[n.id];
      delete root.toastHoverCount[n.id];
      n.tracked = false;
    }
    history.clear();
    root.hiddenTick++;
  }

  // ---------- click-to-open ----------
  // Capture every field we need BEFORE invoking: invoke() closes the
  // notification, which destroys the object synchronously.
  function open(nid) {
    const n = root.find(nid);
    if (n) {
      const app = n.appName || "";
      const acts = n.actions || [];
      let act = acts.length ? acts[0] : null;
      for (let i = 0; i < acts.length; i++) {
        if (acts[i].text === "Activate") { act = acts[i]; break; }
      }
      root.hideToast(n);
      if (act) act.invoke();
      root.focusAfterAction(app);
      return;
    }
    // the live object is gone (the app closed its notification): still take
    // the user to the app, using the name stored in the history entry
    for (let i = 0; i < history.count; i++) {
      if (history.get(i).nid === nid) {
        root.focusApp(history.get(i).app);
        return;
      }
    }
  }

  // Give the app a moment to react to the action, then check whether one of
  // its windows is now active. If not, focus it ourselves — this avoids
  // overriding the exact window/tab the app may have focused.
  function focusAfterAction(name) {
    const q = (name || "").trim().toLowerCase();
    if (q === "") return;
    postAction.want = q;
    postAction.restart();
  }

  Timer {
    id: postAction
    interval: 400
    property string want: ""
    onTriggered: {
      activeProc.want = want;
      activeProc.running = true;
    }
  }

  Process {
    id: activeProc
    command: ["hyprctl", "-j", "activewindow"]
    property string want: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        let w = null;
        try { w = JSON.parse(text); } catch (e) { w = null; }
        const cls = ((w && w.class) || "").toLowerCase();
        const title = ((w && w.title) || "").toLowerCase();
        if (cls.indexOf(activeProc.want) === -1
            && title.indexOf(activeProc.want) === -1)
          root.focusApp(activeProc.want);
      }
    }
  }

  // Focus the first window whose class or title matches the app name
  // (case-insensitive).
  function focusApp(name) {
    const q = (name || "").trim().toLowerCase();
    if (q === "") return;
    clientsProc.want = q;
    clientsProc.running = true;
  }

  Process {
    id: clientsProc
    command: ["hyprctl", "-j", "clients"]
    property string want: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        let clients = [];
        try { clients = JSON.parse(text); } catch (e) { clients = []; }
        let classHit = null, titleHit = null;
        for (const c of clients) {
          const cls = (c.class || "").toLowerCase();
          if (!classHit && cls.indexOf(clientsProc.want) !== -1) classHit = c;
          const title = (c.title || "").toLowerCase();
          if (!titleHit && title.indexOf(clientsProc.want) !== -1) titleHit = c;
        }
        const target = classHit || titleHit;
        if (!target) return;
        // this Hyprland is configured in Lua: hyprctl dispatch evaluates its
        // argument as Lua, so the legacy "focuswindow address:..." syntax does
        // not exist — the Lua dispatcher form is focus({ window = ... })
        Hyprland.dispatch(
            'hl.dsp.focus({ window = hl.get_window("address:' + target.address + '") })');
      }
    }
  }
}
