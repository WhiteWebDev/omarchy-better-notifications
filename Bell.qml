import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui
import "NotificationLogic.js" as NotificationLogic

// Notify Bell: a bar icon that lights up when there is something unread and
// stays dim/empty otherwise, plus a small dropdown listing what arrived.
//
// Deliberately keeps no archive of its own. `bin/notify-bell` reads straight
// from Omarchy's own notification directories on every call and filters
// against two tiny timestamp floors (seen, cleared). That is what makes
// "Clear" actually stay cleared: there is no separate copy for a later sync
// to refill from the source files that are still sitting there.
Panel {
  id: root

  moduleName: "whitewebdev.better-notifications"
  ipcTarget: "whitewebdev.better-notifications"

  readonly property string script:
    Qt.resolvedUrl("bin/notify-bell").toString().replace(/^file:\/\//, "")

  property int unread: 0
  property var entries: []
  property bool loaded: false

  function run(args) {
    return [root.script].concat(args)
  }

  // ------------------------------------------------------------- unread poll

  Process {
    id: unreadProc
    stdout: StdioCollector {
      onStreamFinished: {
        var n = parseInt(text, 10)
        root.unread = isNaN(n) ? 0 : n
      }
    }
  }

  function pollUnread() {
    if (unreadProc.running) return
    unreadProc.command = root.run(["unread"])
    unreadProc.running = true
  }

  Timer {
    interval: 4000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.pollUnread()
  }

  // ------------------------------------------------------------------- list

  Process {
    id: listProc
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { data = [] }
        root.entries = Array.isArray(data) ? data : []
        root.loaded = true
      }
    }
  }

  function refresh() {
    listProc.command = root.run(["list"])
    listProc.running = true
  }

  // ------------------------------------------------------------ seen/clear

  Process { id: seenProc }
  Process {
    id: clearProc
    stdout: StdioCollector {
      onStreamFinished: {
        root.entries = []
        root.unread = 0
      }
    }
  }

  function markSeen() {
    seenProc.command = root.run(["seen"])
    seenProc.running = true
    root.unread = 0
  }

  function clearAll() {
    clearProc.command = root.run(["clear"])
    clearProc.running = true
  }

  // Removed optimistically (the row disappears immediately) and persisted
  // in the background — a failed persist just means the row reappears on
  // the next poll, which is the same failure mode a reload would have had.
  function removeOne(key) {
    root.entries = root.entries.filter(function(e) { return e.key !== key })
    Quickshell.execDetached(root.run(["remove", key]))
  }

  onOpenedChanged: {
    if (opened) {
      root.refresh()
      root.markSeen()
    }
  }

  // ------------------------------------------------------------------ visuals

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    // Font Awesome bell (U+F009A) — the same glyph the shell's own
    // notification indicators use, written as a surrogate pair so the
    // source survives editors that mangle the private-use range.
    text: "󰂚"
    active: root.unread > 0
    activeColor: Color.accent
    dimmed: root.unread === 0
    tooltipText: root.unread > 0
      ? (root.unread === 1 ? "1 new notification" : root.unread + " new notifications")
      : "No new notifications"
    onPressed: function(b) { root.toggle() }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(360))
    contentHeight: panel.fittedContentHeight(column.implicitHeight, Style.space(480))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()

      Column {
        id: column
        anchors.fill: parent
        spacing: Style.space(10)

        Item {
          width: parent.width
          implicitHeight: title.implicitHeight

          Text {
            id: title
            text: "Notifications"
            color: root.bar.foreground
            font.family: root.bar.fontFamily
            font.pixelSize: Style.font.title
            font.bold: true
          }

          Item {
            visible: root.entries.length > 0
            width: clearText.implicitWidth + Style.space(12)
            height: clearText.implicitHeight + Style.space(6)
            anchors.right: parent.right
            anchors.verticalCenter: title.verticalCenter

            Text {
              id: clearText
              anchors.centerIn: parent
              text: "Clear"
              color: Qt.darker(root.bar.foreground, 1.3)
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.caption
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.clearAll()
            }
          }
        }

        PanelSeparator {
          foreground: root.bar.foreground
        }

        Text {
          visible: root.loaded && root.entries.length === 0
          text: "Nothing here"
          color: Qt.darker(root.bar.foreground, 1.5)
          font.family: root.bar.fontFamily
          font.pixelSize: Style.font.bodySmall
          width: parent.width
        }

        ListView {
          id: list
          width: parent.width
          height: Math.min(contentHeight, Style.space(400))
          spacing: Style.space(12)
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          interactive: contentHeight > height

          ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

          model: root.entries
          delegate: Item {
            id: row
            required property var modelData
            required property int index
            width: ListView.view.width
            implicitHeight: (separator.visible ? separator.implicitHeight + Style.space(10) : 0)
              + Math.max(rowColumn.implicitHeight, removeButton.height)
            height: implicitHeight

            // Plain Rectangle rather than the shared PanelSeparator: that
            // component wasn't painting inside this delegate (same story as
            // PanelActionButton below), so this draws the divider by hand.
            Rectangle {
              id: separator
              visible: row.index > 0
              anchors.top: parent.top
              anchors.left: parent.left
              anchors.right: parent.right
              implicitHeight: 1
              height: 1
              color: Qt.rgba(root.bar.foreground.r, root.bar.foreground.g, root.bar.foreground.b, 0.18)
            }

            Column {
              id: rowColumn
              anchors.left: parent.left
              anchors.right: removeButton.left
              anchors.rightMargin: Style.space(8)
              anchors.top: separator.visible ? separator.bottom : parent.top
              anchors.topMargin: separator.visible ? Style.space(10) : 0
              spacing: Style.space(2)

              Row {
                width: parent.width
                spacing: Style.space(8)

                Text {
                  text: row.modelData.app || "Notification"
                  textFormat: Text.PlainText
                  color: root.bar.foreground
                  font.family: root.bar.fontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                  elide: Text.ElideRight
                }

                Text {
                  text: row.modelData.timestamp
                    ? Qt.formatTime(new Date(row.modelData.timestamp), "HH:mm")
                    : ""
                  textFormat: Text.PlainText
                  color: Qt.darker(root.bar.foreground, 1.5)
                  font.family: root.bar.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }

              Text {
                visible: (row.modelData.summary || "") !== ""
                text: row.modelData.summary || ""
                textFormat: Text.PlainText
                color: root.bar.foreground
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.body
                wrapMode: Text.WordWrap
                width: parent.width
              }

              Text {
                // Same cleanup the toast applies, in its plain-text form: the
                // history list never interprets markup, and a page
                // notification does not carry the browser's origin line into
                // it either.
                readonly property string cleanBody: NotificationLogic.sanitizeBodyPlain(
                  row.modelData.body || "", row.modelData.app || "", "")
                visible: cleanBody !== ""
                text: cleanBody
                textFormat: Text.PlainText
                color: Qt.darker(root.bar.foreground, 1.4)
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.bodySmall
                wrapMode: Text.WordWrap
                width: parent.width
              }
            }

            // Delete this one notification. Vertically centered on the
            // row's right edge; lights up red on hover. Built from plain
            // QtQuick items rather than PanelActionButton: that component
            // wasn't painting inside this ListView delegate for reasons
            // that weren't worth chasing further — this is the same
            // Item+Text+MouseArea pattern the "Clear" button above uses,
            // and that one renders fine.
            Item {
              id: removeButton
              width: Style.space(28)
              height: Style.space(28)
              anchors.right: parent.right
              anchors.verticalCenter: rowColumn.verticalCenter

              Text {
                anchors.centerIn: parent
                text: "X"
                color: removeMouse.containsMouse ? root.bar.urgent : Qt.darker(root.bar.foreground, 1.2)
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.body
                font.bold: true
              }

              MouseArea {
                id: removeMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.removeOne(row.modelData.key)
              }
            }
          }
        }
      }
    }
  }
}
