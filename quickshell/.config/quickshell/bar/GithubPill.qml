import Quickshell
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import "../hyprconf"

// GitHub status pill for the top bar, right of the tray. Reads the shared
// Github singleton (one poller for every monitor) and opens a tabbed dropdown
// with Overview, PRs, Inbox (unread + review requests), and Actions.
Pill {
  id: root

  property bool panelOpen: false
  property int tab: 0     // 0: Overview · 1: PRs · 2: Inbox · 3: Actions
  signal toggleRequested()

  pillOpen: panelOpen
  implicitWidth: icoText.implicitWidth + 14

  readonly property string ico: "\uf09b"   // Font Awesome github

  Text {
    id: icoText
    anchors.centerIn: parent
    text: root.ico
    font.family: Theme.font
    font.pixelSize: 14
    color: Github.error !== "" ? Theme.err
        : (root.panelOpen || click.containsMouse ? Theme.text
        : Github.unreadCount > 0 ? Theme.accent : Theme.text)
    scale: click.pressed ? 0.92 : (click.containsMouse ? 1.07 : 1)
    Behavior on color { ColorAnimation { duration: 180 } }
    Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

    SequentialAnimation on opacity {
      loops: Animation.Infinite
      alwaysRunToEnd: true
      running: Github.loading
      NumberAnimation { to: 0.45; duration: 550; easing.type: Easing.InOutSine }
      NumberAnimation { to: 1.0; duration: 550; easing.type: Easing.InOutSine }
    }
  }

  // unread notification bubble
  Rectangle {
    visible: Github.unreadCount > 0
    anchors.right: parent.right
    anchors.rightMargin: 2
    anchors.top: parent.top
    anchors.topMargin: 2
    width: Math.max(11, unreadText.implicitWidth + 4)
    height: 11
    radius: 5.5
    color: Theme.err

    Text {
      id: unreadText
      anchors.centerIn: parent
      text: Github.unreadCount > 9 ? "9+" : Github.unreadCount
      font.family: Theme.font
      font.bold: true
      font.pixelSize: 7
      color: Theme.deep
    }
  }

  // active Actions indicator (green when in_progress, subtle accent2 when queued)
  Rectangle {
    visible: Github.runningCount > 0
    anchors.right: parent.right
    anchors.rightMargin: 3
    anchors.bottom: parent.bottom
    anchors.bottomMargin: 3
    width: 5
    height: 5
    radius: 2.5
    color: Github.activeRunningCount > 0 ? Theme.live : Theme.accent2

    SequentialAnimation on opacity {
      loops: Animation.Infinite
      alwaysRunToEnd: true
      running: Github.activeRunningCount > 0
      NumberAnimation { to: 0.3; duration: 700; easing.type: Easing.InOutSine }
      NumberAnimation { to: 1.0; duration: 700; easing.type: Easing.InOutSine }
    }
  }

  MouseArea {
    id: click
    anchors.fill: parent
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    cursorShape: Qt.PointingHandCursor
    onClicked: mouse => {
      if (mouse.button === Qt.RightButton) {
        Github.forceRefresh();
        return;
      }
      root.toggleRequested();
    }
  }

  Tip {
    target: root
    shown: click.containsMouse && !root.panelOpen
    text: Github.login !== "" ? "GitHub · @" + Github.login : "GitHub"
    subtitle: {
      if (Github.error !== "") return "error · r-click to retry";
      const parts = [];
      parts.push(Github.prCount + " PR" + (Github.prCount === 1 ? "" : "s"));
      if (Github.reviewCount > 0) parts.push(Github.reviewCount + " review");
      if (Github.unreadCount > 0) parts.push(Github.unreadCount + " unread");
      if (Github.activeRunningCount > 0) parts.push(Github.activeRunningCount + " running");
      else if (Github.runningCount > 0) parts.push(Github.runningCount + " queued");
      return parts.join(" · ") + " · r-click: refresh";
    }
  }

  onPanelOpenChanged: {
    if (root.panelOpen) {
      hideTimer.stop();
      Github.panelsOpen++;
      Github.refresh();
    } else {
      hideTimer.restart();
      Github.panelsOpen = Math.max(0, Github.panelsOpen - 1);
    }
  }

  Component.onDestruction: {
    if (root.panelOpen) Github.panelsOpen = Math.max(0, Github.panelsOpen - 1);
  }

  // click-outside close, pinned to this bar's monitor
  Catcher {
    screen: root.QsWindow.window ? root.QsWindow.window.screen : null
    active: root.panelOpen
    onClicked: root.panelOpen = false
  }

  Timer { id: hideTimer; interval: 210 }

  // =========================================================================
  //  dropdown popup (dedicated PopupWindow — fixed frame, Esc support, fast)
  // =========================================================================
  PopupWindow {
    id: popup

    visible: root.panelOpen || hideTimer.running
    color: "transparent"

    readonly property var barWin: root.QsWindow.window
    readonly property int screenW: barWin && barWin.screen ? barWin.screen.width : 1920
    readonly property int screenH: barWin && barWin.screen ? barWin.screen.height : 1080
    readonly property int barH: barWin && barWin.height > 0 ? barWin.height : 28

    implicitWidth: Math.min(480, Math.max(360, popup.screenW - 44))
    implicitHeight: Math.min(560, Math.max(320, popup.screenH - popup.barH - 24))

    onVisibleChanged: if (visible) anchor.updateAnchor()

    anchor {
      window: popup.barWin
      edges: Edges.Top
      gravity: Edges.Bottom
      onAnchoring: {
        const ww = popup.barWin && popup.barWin.width > 0
            ? popup.barWin.width : popup.screenW;
        const p = root.mapToItem(null, 0, 0);
        // right-align with the GitHub pill, clamped cleanly inside the screen
        const desiredX = p.x + root.width - popup.implicitWidth;
        anchor.rect.x = Math.max(8, Math.min(desiredX, ww - popup.implicitWidth - 36));
        anchor.rect.y = popup.barH + 8;
        anchor.rect.width = popup.implicitWidth;
        anchor.rect.height = 1;
      }
    }

    // lazy-loaded body so closed monitors hold zero delegates or timers
    Loader {
      anchors.fill: parent
      active: popup.visible
      sourceComponent: panelBody
    }
  }

  Component {
    id: panelBody

    Rectangle {
      id: frame

      radius: 10
      color: Theme.bg
      border.color: Theme.border
      border.width: 1
      opacity: root.panelOpen ? 1 : 0
      scale: root.panelOpen ? 1.0 : 0.985
      Behavior on opacity { NumberAnimation { duration: 190; easing.type: Easing.OutCubic } }
      Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
      transform: Translate {
        y: root.panelOpen ? 0 : -8
        Behavior on y { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
      }

      property double nowMs: Date.now()

      Timer {
        interval: 10000
        running: root.panelOpen
        repeat: true
        onTriggered: frame.nowMs = Date.now()
      }

      Connections {
        target: Github
        function onLastUpdatedChanged() { frame.nowMs = Date.now(); }
      }

      readonly property var tabItems: [
        { label: "All",     count: 0,                  warn: false, live: false },
        { label: "PRs",     count: Github.prCount,     warn: false, live: false },
        { label: "Inbox",   count: Github.inboxCount,  warn: Github.unreadCount > 0, live: false },
        { label: "Actions", count: Github.runningCount, warn: false, live: Github.activeRunningCount > 0 }
      ]

      function ago(ms) {
        if (!ms || ms <= 0) return "not yet";
        const s = Math.max(0, Math.floor((frame.nowMs - ms) / 1000));
        if (s < 10) return "just now";
        if (s < 60) return s + "s ago";
        const m = Math.floor(s / 60);
        if (m < 60) return m + "m ago";
        const h = Math.floor(m / 60);
        if (h < 24) return h + "h ago";
        return Math.floor(h / 24) + "d ago";
      }

      function age(iso) {
        const t = Date.parse(iso);
        return isNaN(t) ? "" : frame.ago(t);
      }

      function shortRepo(r) {
        const i = (r || "").indexOf("/");
        return i >= 0 ? r.slice(i + 1) : (r || "");
      }

      function notifBadge(type) {
        if (type === "PullRequest") return "PR";
        if (type === "CheckSuite") return "CI";
        if (type === "Issue") return "ISS";
        if (type === "Release") return "REL";
        if (type === "Discussion") return "DISC";
        return "GH";
      }

      function checkColor(state) {
        if (state === "failed") return Theme.err;
        if (state === "running") return Theme.accent;
        if (state === "passed") return Theme.live;
        return Theme.idleText;
      }

      function checkIcon(state) {
        if (state === "failed") return "\uf00d";
        if (state === "running") return "\uf110";
        if (state === "passed") return "\uf00c";
        return "\uf111";
      }

      function runColor(r) {
        if (r.status === "in_progress") return Theme.live;
        if (r.status !== "completed") return Theme.accent2;
        if (r.conclusion === "success") return Theme.live;
        if (r.conclusion === "failure" || r.conclusion === "timed_out") return Theme.err;
        return Theme.muted;
      }

      function runIcon(r) {
        if (r.status === "in_progress") return "\uf110";
        if (r.status !== "completed") return "\uf017";
        if (r.conclusion === "success") return "\uf00c";
        if (r.conclusion === "failure" || r.conclusion === "timed_out") return "\uf00d";
        return "\uf05e";
      }

      function runStatusText(r) {
        if (r.status === "in_progress") return "running";
        if (r.status === "completed") return r.conclusion || "done";
        return r.status;
      }

      function reviewLabel(m) {
        if (m.reviewDecision === "APPROVED") return "approved";
        if (m.reviewDecision === "CHANGES_REQUESTED") return "changes";
        if (m.reviewDecision === "REVIEW_REQUIRED") return "review";
        return "";
      }

      function reviewColor(m) {
        if (m.reviewDecision === "APPROVED") return Theme.live;
        if (m.reviewDecision === "CHANGES_REQUESTED") return Theme.err;
        return Theme.accent2;
      }

      function openUrl(url) {
        if (/^https:\/\//.test(url || ""))
          Quickshell.execDetached(["xdg-open", url]);
        root.panelOpen = false;
      }

      ColumnLayout {
        anchors.fill: parent
        anchors.margins: 12
        spacing: 10

        // ----- header (fixed 32px height) -----
        RowLayout {
          Layout.fillWidth: true
          Layout.minimumHeight: 32
          Layout.preferredHeight: 32
          Layout.maximumHeight: 32
          spacing: 10

          Rectangle {
            Layout.preferredWidth: 30
            Layout.preferredHeight: 30
            Layout.alignment: Qt.AlignVCenter
            radius: 8
            color: Theme.surface
            border.width: 1
            border.color: Theme.border

            Text {
              anchors.centerIn: parent
              text: root.ico
              color: Theme.accent
              font.family: Theme.font
              font.pixelSize: 16
            }
          }

          ColumnLayout {
            Layout.fillWidth: true
            spacing: 1

            Text {
              text: Github.login !== "" ? "@" + Github.login : "GitHub"
              textFormat: Text.PlainText
              color: profileMa.containsMouse ? Theme.accent : Theme.text
              font.family: Theme.font
              font.bold: true
              font.pixelSize: 13
              Behavior on color { ColorAnimation { duration: 150 } }

              MouseArea {
                id: profileMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Github.login !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: if (Github.login !== "")
                  frame.openUrl("https://github.com/" + Github.login)
              }
            }

            Text {
              text: Github.loading
                  ? "syncing with GitHub…"
                  : "updated " + frame.ago(Github.lastUpdated)
              color: Github.loading ? Theme.accent2 : Theme.muted
              font.family: Theme.font
              font.pixelSize: 10
            }
          }

          // always-clickable force-refresh button with spinner while syncing
          Rectangle {
            Layout.preferredWidth: 28
            Layout.preferredHeight: 26
            Layout.alignment: Qt.AlignVCenter
            radius: 6
            color: refreshMa.containsMouse ? Theme.hover : Theme.surface
            border.width: 1
            border.color: Theme.border
            scale: refreshMa.pressed ? 0.92 : (refreshMa.containsMouse ? 1.04 : 1)
            Behavior on color { ColorAnimation { duration: 150 } }
            Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

            Text {
              anchors.centerIn: parent
              text: "\uf021"
              font.family: Theme.font
              font.pixelSize: 11
              color: Github.loading ? Theme.accent : Theme.text

              RotationAnimation on rotation {
                running: Github.loading
                alwaysRunToEnd: true
                loops: Animation.Infinite
                from: 0
                to: 360
                duration: 900
              }
            }

            MouseArea {
              id: refreshMa
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: Github.forceRefresh()
            }
          }

          // close button
          Rectangle {
            Layout.preferredWidth: 28
            Layout.preferredHeight: 26
            Layout.alignment: Qt.AlignVCenter
            radius: 6
            color: closeMa.containsMouse ? Theme.hover : Theme.surface
            border.width: 1
            border.color: Theme.border
            scale: closeMa.pressed ? 0.92 : (closeMa.containsMouse ? 1.04 : 1)
            Behavior on color { ColorAnimation { duration: 150 } }
            Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

            Text {
              anchors.centerIn: parent
              text: "\uf00d"
              font.family: Theme.font
              font.pixelSize: 11
              color: Theme.text
            }

            MouseArea {
              id: closeMa
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.panelOpen = false
            }
          }
        }

        // ----- segmented filter bar (fixed 32px height) -----
        Rectangle {
          Layout.fillWidth: true
          Layout.minimumHeight: 32
          Layout.preferredHeight: 32
          Layout.maximumHeight: 32
          radius: 8
          color: Theme.surface
          border.width: 1
          border.color: Theme.border

          RowLayout {
            anchors.fill: parent
            anchors.margins: 3
            spacing: 4

            Repeater {
              model: frame.tabItems

              Rectangle {
                id: tabBtn
                required property var modelData
                required property int index
                readonly property bool active: root.tab === index

                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 6
                color: active ? Theme.accent
                     : (tabMa.containsMouse ? Theme.hover : "transparent")
                Behavior on color { ColorAnimation { duration: 160 } }

                Row {
                  anchors.centerIn: parent
                  spacing: 5

                  Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: tabBtn.modelData.label
                    font.family: Theme.font
                    font.bold: tabBtn.active
                    font.pixelSize: 11
                    color: tabBtn.active ? Theme.deep
                         : (tabMa.containsMouse ? Theme.text : Theme.muted)
                    Behavior on color { ColorAnimation { duration: 160 } }
                  }

                  Rectangle {
                    visible: tabBtn.modelData.count > 0
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(15, tabBadgeTxt.implicitWidth + 6)
                    height: 14
                    radius: 7
                    color: tabBtn.active
                        ? Qt.alpha(Theme.deep, 0.16)
                        : tabBtn.modelData.warn ? Qt.alpha(Theme.err, 0.22)
                        : tabBtn.modelData.live ? Qt.alpha(Theme.live, 0.22)
                        : Theme.bg

                    Text {
                      id: tabBadgeTxt
                      anchors.centerIn: parent
                      text: tabBtn.modelData.count > 99 ? "99+" : tabBtn.modelData.count
                      font.family: Theme.font
                      font.bold: true
                      font.pixelSize: 9
                      color: tabBtn.active ? Theme.deep
                           : tabBtn.modelData.warn ? Theme.err
                           : tabBtn.modelData.live ? Theme.live
                           : Theme.muted
                    }
                  }
                }

                MouseArea {
                  id: tabMa
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.tab = tabBtn.index
                }
              }
            }
          }
        }

        // ----- error banner -----
        Rectangle {
          visible: Github.error !== ""
          Layout.fillWidth: true
          implicitHeight: errRow.implicitHeight + 12
          radius: 7
          color: Qt.alpha(Theme.err, 0.14)
          border.width: 1
          border.color: Qt.alpha(Theme.err, 0.45)

          RowLayout {
            id: errRow
            anchors.fill: parent
            anchors.margins: 6
            spacing: 8

            Text {
              Layout.fillWidth: true
              text: Github.error
              textFormat: Text.PlainText
              wrapMode: Text.Wrap
              maximumLineCount: 2
              elide: Text.ElideRight
              font.family: Theme.font
              font.pixelSize: 10
              color: Theme.err
            }

            Rectangle {
              Layout.alignment: Qt.AlignVCenter
              implicitWidth: retryLbl.implicitWidth + 12
              implicitHeight: 20
              radius: 5
              color: retryMa.containsMouse ? Qt.alpha(Theme.err, 0.3) : Qt.alpha(Theme.err, 0.18)

              Text {
                id: retryLbl
                anchors.centerIn: parent
                text: "retry"
                font.family: Theme.font
                font.bold: true
                font.pixelSize: 9
                color: Theme.err
              }

              MouseArea {
                id: retryMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Github.forceRefresh()
              }
            }
          }
        }

        // ----- scrollable content -----
        ScrollView {
          id: scroll
          Layout.fillWidth: true
          Layout.fillHeight: true
          clip: true
          contentWidth: availableWidth
          ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
          ScrollBar.vertical: ScrollBar {
            id: vbar
            policy: ScrollBar.AsNeeded
            width: 5
            contentItem: Rectangle {
              implicitWidth: 5
              radius: 2.5
              color: vbar.pressed ? Theme.accent2 : Theme.border
              opacity: vbar.active ? 0.9 : 0.45
              Behavior on color { ColorAnimation { duration: 150 } }
            }
            background: Item { }
          }

          ColumnLayout {
            width: scroll.availableWidth
            spacing: 10

            // ===============================================================
            //  UNREAD NOTIFICATIONS (All & Inbox)
            // ===============================================================
            ColumnLayout {
              visible: root.tab === 2 || (root.tab === 0 && Github.unreadCount > 0)
              Layout.fillWidth: true
              spacing: 5

              RowLayout {
                Layout.fillWidth: true

                Text {
                  Layout.fillWidth: true
                  text: "UNREAD NOTIFICATIONS · " + Github.unreadCount
                  font.family: Theme.font
                  font.bold: true
                  font.pixelSize: 10
                  font.letterSpacing: 0.6
                  color: Theme.accent2
                }

                Rectangle {
                  visible: Github.unreadCount > 0
                  implicitWidth: markAllLbl.implicitWidth + 12
                  implicitHeight: 18
                  radius: 5
                  color: markAllMa.containsMouse ? Theme.hover : Theme.surface
                  border.width: 1
                  border.color: Theme.border
                  Behavior on color { ColorAnimation { duration: 150 } }

                  Text {
                    id: markAllLbl
                    anchors.centerIn: parent
                    text: "\uf00c mark all read"
                    font.family: Theme.font
                    font.pixelSize: 9
                    color: markAllMa.containsMouse ? Theme.text : Theme.muted
                  }

                  MouseArea {
                    id: markAllMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Github.markAllRead()
                  }
                }
              }

              Text {
                visible: Github.unreadCount === 0
                Layout.fillWidth: true
                leftPadding: 4
                text: "inbox zero — no unread notifications"
                font.family: Theme.font
                font.pixelSize: 11
                color: Theme.idleText
              }

              Repeater {
                model: Github.notifications

                Rectangle {
                  id: notifCard
                  required property var modelData
                  Layout.fillWidth: true
                  implicitHeight: 46
                  radius: 7
                  color: notifMa.containsMouse ? Theme.hover : Theme.surface
                  border.width: 1
                  border.color: notifMa.containsMouse ? Theme.accent2 : Theme.border
                  Behavior on color { ColorAnimation { duration: 150 } }
                  Behavior on border.color { ColorAnimation { duration: 150 } }

                  MouseArea {
                    id: notifMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: frame.openUrl(notifCard.modelData.url)
                  }

                  RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 9
                    anchors.rightMargin: 8
                    spacing: 8

                    Rectangle {
                      Layout.preferredWidth: 28
                      Layout.preferredHeight: 20
                      Layout.alignment: Qt.AlignVCenter
                      radius: 5
                      color: Theme.bg
                      border.width: 1
                      border.color: Theme.border

                      Text {
                        anchors.centerIn: parent
                        text: frame.notifBadge(notifCard.modelData.type)
                        font.family: Theme.font
                        font.bold: true
                        font.pixelSize: 9
                        color: Theme.accent
                      }
                    }

                    ColumnLayout {
                      Layout.fillWidth: true
                      Layout.alignment: Qt.AlignVCenter
                      spacing: 2

                      RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                          Layout.fillWidth: true
                          elide: Text.ElideRight
                          textFormat: Text.PlainText
                          text: notifCard.modelData.repo
                              + (notifCard.modelData.reason !== ""
                                 ? " · " + notifCard.modelData.reason : "")
                          font.family: Theme.font
                          font.pixelSize: 9
                          color: Theme.muted
                        }

                        Text {
                          text: frame.age(notifCard.modelData.updatedAt)
                          font.family: Theme.font
                          font.pixelSize: 9
                          color: Theme.idleText
                        }
                      }

                      Text {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: notifCard.modelData.title
                        font.family: Theme.font
                        font.pixelSize: 11
                        color: Theme.text
                      }
                    }

                    // mark single notification read
                    Rectangle {
                      Layout.preferredWidth: 22
                      Layout.preferredHeight: 22
                      Layout.alignment: Qt.AlignVCenter
                      radius: 5
                      color: doneMa.containsMouse ? Theme.accent : Theme.bg
                      border.width: 1
                      border.color: doneMa.containsMouse ? Theme.accent : Theme.border
                      Behavior on color { ColorAnimation { duration: 150 } }

                      Text {
                        anchors.centerIn: parent
                        text: "\uf00c"
                        font.family: Theme.font
                        font.pixelSize: 9
                        color: doneMa.containsMouse ? Theme.deep : Theme.muted
                      }

                      MouseArea {
                        id: doneMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Github.markRead(notifCard.modelData.id)
                      }
                    }
                  }
                }
              }
            }

            // ===============================================================
            //  REVIEW REQUESTS (All & Inbox)
            // ===============================================================
            ColumnLayout {
              visible: root.tab === 2 || (root.tab === 0 && Github.reviewCount > 0)
              Layout.fillWidth: true
              spacing: 5

              Text {
                Layout.fillWidth: true
                text: "REVIEW REQUESTS · " + Github.reviewCount
                font.family: Theme.font
                font.bold: true
                font.pixelSize: 10
                font.letterSpacing: 0.6
                color: Theme.accent2
              }

              Text {
                visible: Github.reviewCount === 0
                Layout.fillWidth: true
                leftPadding: 4
                text: "no pull requests waiting for your review"
                font.family: Theme.font
                font.pixelSize: 11
                color: Theme.idleText
              }

              Repeater {
                model: Github.reviewRequests

                Rectangle {
                  id: revCard
                  required property var modelData
                  Layout.fillWidth: true
                  implicitHeight: 46
                  radius: 7
                  color: revMa.containsMouse ? Theme.hover : Theme.surface
                  border.width: 1
                  border.color: revMa.containsMouse ? Theme.accent2 : Theme.border
                  Behavior on color { ColorAnimation { duration: 150 } }
                  Behavior on border.color { ColorAnimation { duration: 150 } }

                  MouseArea {
                    id: revMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: frame.openUrl(revCard.modelData.url)
                  }

                  RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 8

                    ColumnLayout {
                      Layout.fillWidth: true
                      Layout.alignment: Qt.AlignVCenter
                      spacing: 2

                      RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                          Layout.fillWidth: true
                          elide: Text.ElideRight
                          textFormat: Text.PlainText
                          text: revCard.modelData.repo + "#" + revCard.modelData.number
                              + (revCard.modelData.author !== ""
                                 ? " · @" + revCard.modelData.author : "")
                          font.family: Theme.font
                          font.pixelSize: 9
                          color: Theme.muted
                        }

                        Text {
                          text: frame.age(revCard.modelData.updatedAt)
                          font.family: Theme.font
                          font.pixelSize: 9
                          color: Theme.idleText
                        }
                      }

                      Text {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: revCard.modelData.title
                        font.family: Theme.font
                        font.pixelSize: 11
                        color: Theme.text
                      }
                    }

                    Rectangle {
                      Layout.alignment: Qt.AlignVCenter
                      width: 7
                      height: 7
                      radius: 3.5
                      color: frame.checkColor(revCard.modelData.checksState)
                    }
                  }
                }
              }
            }

            // ===============================================================
            //  ACTIVE ACTIONS (All & Actions)
            // ===============================================================
            ColumnLayout {
              visible: root.tab === 3 || (root.tab === 0 && Github.runningCount > 0)
              Layout.fillWidth: true
              spacing: 5

              Text {
                Layout.fillWidth: true
                text: "ACTIVE WORKFLOWS · " + Github.runningCount
                font.family: Theme.font
                font.bold: true
                font.pixelSize: 10
                font.letterSpacing: 0.6
                color: Theme.accent2
              }

              Text {
                visible: Github.runningCount === 0
                Layout.fillWidth: true
                leftPadding: 4
                text: "no workflows currently running or queued"
                font.family: Theme.font
                font.pixelSize: 11
                color: Theme.idleText
              }

              Repeater {
                model: Github.runs

                Rectangle {
                  id: runCard
                  required property var modelData
                  Layout.fillWidth: true
                  implicitHeight: 44
                  radius: 7
                  color: runMa.containsMouse ? Theme.hover : Theme.surface
                  border.width: 1
                  border.color: runCard.modelData.status === "in_progress"
                      ? Qt.alpha(Theme.live, 0.45)
                      : (runMa.containsMouse ? Theme.accent2 : Theme.border)
                  Behavior on color { ColorAnimation { duration: 150 } }
                  Behavior on border.color { ColorAnimation { duration: 150 } }

                  MouseArea {
                    id: runMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: frame.openUrl(runCard.modelData.url)
                  }

                  RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 9

                    Text {
                      Layout.alignment: Qt.AlignVCenter
                      text: frame.runIcon(runCard.modelData)
                      font.family: Theme.font
                      font.pixelSize: 12
                      color: frame.runColor(runCard.modelData)

                      RotationAnimation on rotation {
                        running: runCard.modelData.status === "in_progress"
                        loops: Animation.Infinite
                        from: 0
                        to: 360
                        duration: 1200
                      }
                    }

                    ColumnLayout {
                      Layout.fillWidth: true
                      Layout.alignment: Qt.AlignVCenter
                      spacing: 2

                      RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                          Layout.fillWidth: true
                          elide: Text.ElideRight
                          textFormat: Text.PlainText
                          text: runCard.modelData.name
                          font.family: Theme.font
                          font.bold: true
                          font.pixelSize: 11
                          color: Theme.text
                        }

                        Text {
                          text: frame.age(runCard.modelData.updatedAt)
                          font.family: Theme.font
                          font.pixelSize: 9
                          color: Theme.idleText
                        }
                      }

                      Text {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: runCard.modelData.repo + " · " + runCard.modelData.branch
                            + " · " + frame.runStatusText(runCard.modelData)
                        font.family: Theme.font
                        font.pixelSize: 9
                        color: Theme.muted
                      }
                    }
                  }
                }
              }
            }

            // ===============================================================
            //  RECENT COMPLETED ACTIONS (Actions tab)
            // ===============================================================
            ColumnLayout {
              visible: root.tab === 3
              Layout.fillWidth: true
              spacing: 5

              Text {
                Layout.fillWidth: true
                text: "RECENT RUNS · " + Github.recentRuns.length
                font.family: Theme.font
                font.bold: true
                font.pixelSize: 10
                font.letterSpacing: 0.6
                color: Theme.accent2
              }

              Text {
                visible: Github.recentRuns.length === 0
                Layout.fillWidth: true
                leftPadding: 4
                text: "no recent completed runs"
                font.family: Theme.font
                font.pixelSize: 11
                color: Theme.idleText
              }

              Repeater {
                model: Github.recentRuns

                Rectangle {
                  id: recentCard
                  required property var modelData
                  Layout.fillWidth: true
                  implicitHeight: 42
                  radius: 7
                  color: recentMa.containsMouse ? Theme.hover : Theme.surface
                  border.width: 1
                  border.color: recentMa.containsMouse ? Theme.accent2 : Theme.border
                  Behavior on color { ColorAnimation { duration: 150 } }
                  Behavior on border.color { ColorAnimation { duration: 150 } }

                  MouseArea {
                    id: recentMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: frame.openUrl(recentCard.modelData.url)
                  }

                  RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 9

                    Text {
                      Layout.alignment: Qt.AlignVCenter
                      text: frame.runIcon(recentCard.modelData)
                      font.family: Theme.font
                      font.pixelSize: 11
                      color: frame.runColor(recentCard.modelData)
                    }

                    ColumnLayout {
                      Layout.fillWidth: true
                      Layout.alignment: Qt.AlignVCenter
                      spacing: 1

                      RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                          Layout.fillWidth: true
                          elide: Text.ElideRight
                          textFormat: Text.PlainText
                          text: recentCard.modelData.name
                          font.family: Theme.font
                          font.pixelSize: 11
                          color: Theme.text
                        }

                        Text {
                          text: frame.age(recentCard.modelData.updatedAt)
                          font.family: Theme.font
                          font.pixelSize: 9
                          color: Theme.idleText
                        }
                      }

                      Text {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: recentCard.modelData.repo + " · " + recentCard.modelData.branch
                            + " · " + frame.runStatusText(recentCard.modelData)
                        font.family: Theme.font
                        font.pixelSize: 9
                        color: Theme.muted
                      }
                    }
                  }
                }
              }
            }

            // ===============================================================
            //  OPEN PULL REQUESTS (All & PRs)
            // ===============================================================
            ColumnLayout {
              visible: root.tab === 0 || root.tab === 1
              Layout.fillWidth: true
              spacing: 5

              Text {
                Layout.fillWidth: true
                text: "OPEN PULL REQUESTS · " + Github.prCount
                font.family: Theme.font
                font.bold: true
                font.pixelSize: 10
                font.letterSpacing: 0.6
                color: Theme.accent2
              }

              Text {
                visible: Github.prCount === 0
                Layout.fillWidth: true
                leftPadding: 4
                text: "no open pull requests"
                font.family: Theme.font
                font.pixelSize: 11
                color: Theme.idleText
              }

              Repeater {
                model: Github.prs

                Rectangle {
                  id: prCard
                  required property var modelData
                  Layout.fillWidth: true
                  implicitHeight: 50
                  radius: 7
                  color: prMa.containsMouse ? Theme.hover : Theme.surface
                  border.width: 1
                  border.color: prMa.containsMouse ? Theme.accent2 : Theme.border
                  Behavior on color { ColorAnimation { duration: 150 } }
                  Behavior on border.color { ColorAnimation { duration: 150 } }

                  MouseArea {
                    id: prMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: frame.openUrl(prCard.modelData.url)
                  }

                  RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 8

                    ColumnLayout {
                      Layout.fillWidth: true
                      Layout.alignment: Qt.AlignVCenter
                      spacing: 2

                      RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Text {
                          Layout.fillWidth: true
                          elide: Text.ElideRight
                          textFormat: Text.PlainText
                          text: prCard.modelData.repo + "#" + prCard.modelData.number
                          font.family: Theme.font
                          font.pixelSize: 9
                          color: Theme.muted
                        }

                        Rectangle {
                          visible: prCard.modelData.isDraft
                          implicitWidth: draftLbl.implicitWidth + 8
                          implicitHeight: 14
                          radius: 4
                          color: Theme.bg
                          border.width: 1
                          border.color: Theme.border

                          Text {
                            id: draftLbl
                            anchors.centerIn: parent
                            text: "draft"
                            font.family: Theme.font
                            font.pixelSize: 8
                            color: Theme.idleText
                          }
                        }

                        Rectangle {
                          visible: frame.reviewLabel(prCard.modelData) !== ""
                          implicitWidth: revLbl.implicitWidth + 8
                          implicitHeight: 14
                          radius: 4
                          color: Qt.alpha(frame.reviewColor(prCard.modelData), 0.16)

                          Text {
                            id: revLbl
                            anchors.centerIn: parent
                            text: frame.reviewLabel(prCard.modelData)
                            font.family: Theme.font
                            font.bold: true
                            font.pixelSize: 8
                            color: frame.reviewColor(prCard.modelData)
                          }
                        }

                        Text {
                          text: frame.age(prCard.modelData.updatedAt)
                          font.family: Theme.font
                          font.pixelSize: 9
                          color: Theme.idleText
                        }
                      }

                      Text {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: prCard.modelData.title
                        font.family: Theme.font
                        font.pixelSize: 11
                        color: Theme.text
                      }
                    }

                    // CI checks status pill
                    Rectangle {
                      visible: prCard.modelData.checksState !== "none"
                      Layout.preferredWidth: 22
                      Layout.preferredHeight: 22
                      Layout.alignment: Qt.AlignVCenter
                      radius: 6
                      color: Qt.alpha(frame.checkColor(prCard.modelData.checksState), 0.14)
                      border.width: 1
                      border.color: Qt.alpha(frame.checkColor(prCard.modelData.checksState), 0.4)

                      Text {
                        anchors.centerIn: parent
                        text: frame.checkIcon(prCard.modelData.checksState)
                        font.family: Theme.font
                        font.pixelSize: 9
                        color: frame.checkColor(prCard.modelData.checksState)

                        RotationAnimation on rotation {
                          running: prCard.modelData.checksState === "running"
                          loops: Animation.Infinite
                          from: 0
                          to: 360
                          duration: 1100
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

      Shortcut {
        sequence: "Escape"
        context: Qt.ApplicationShortcut
        enabled: root.panelOpen
        onActivated: root.panelOpen = false
      }
    }
  }
}
