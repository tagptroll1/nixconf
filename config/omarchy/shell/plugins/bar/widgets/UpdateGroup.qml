import QtQuick
import qs.Ui
import qs.Commons

// One titled list of "name  old → new" rows for the updates section of the
// mango popup, each with an update button unless the group cannot update rows
// one at a time.
Column {
  id: group

  required property QtObject bar
  property string title
  property var rows: []
  property bool updatable: true
  // Names with an update-only job queued or running.
  property var busyNames: []
  signal updateRequested(var row)
  signal updateOnlyRequested(var row)

  visible: rows.length > 0
  width: parent ? parent.width : 0
  spacing: Style.space(2)

  PanelSectionHeader {
    topPadding: Style.space(6)
    text: group.title
    foreground: group.bar.foreground
    fontFamily: group.bar.fontFamily
  }

  Repeater {
    model: group.rows

    delegate: Item {
      id: entry
      required property var modelData
      // "2026-11-09 → 2026-11-12 · 2 releases behind", with whatever the check found.
      readonly property string detail: {
        var d = modelData
        var parts = []
        if (d.oldDate || d.newDate) parts.push((d.oldDate || "?") + " → " + (d.newDate || "?"))
        if (typeof d.behind === "number")
          parts.push(d.behind + " " + d.unit + (d.behind === 1 ? "" : "s") + " behind")
        return parts.join(" · ")
      }
      width: group.width
      implicitHeight: Math.max(entryText.implicitHeight + Style.space(8),
        updateButton.visible ? Math.max(updateButton.height, updateOnlyButton.height) : 0)

      Column {
        id: entryText
        anchors.left: parent.left
        anchors.right: updateOnlyButton.visible ? updateOnlyButton.left : parent.right
        anchors.leftMargin: Style.space(6)
        anchors.rightMargin: Style.space(6)
        anchors.verticalCenter: parent.verticalCenter

        Text {
          width: parent.width
          text: entry.modelData.name + "   " + entry.modelData.old + " → " + entry.modelData["new"]
          color: group.bar.foreground
          font.family: group.bar.fontFamily
          font.pixelSize: Style.font.body
          elide: Text.ElideRight
        }

        Text {
          visible: entry.detail !== ""
          width: parent.width
          text: entry.detail
          color: Qt.darker(group.bar.foreground, 1.4)
          font.family: group.bar.fontFamily
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
        }
      }

      PanelActionButton {
        id: updateOnlyButton
        visible: group.updatable
        anchors.right: updateButton.left
        anchors.rightMargin: Style.space(4)
        anchors.verticalCenter: parent.verticalCenter
        iconText: "󰇚"
        tooltipText: "Update only (no rebuild)"
        foreground: group.bar.foreground
        fontFamily: group.bar.fontFamily
        // Queued or running: a second click would only queue it again.
        enabled: group.busyNames.indexOf(entry.modelData.name) < 0
        opacity: enabled ? 1 : 0.4
        onClicked: group.updateOnlyRequested(entry.modelData)
      }

      PanelActionButton {
        id: updateButton
        visible: group.updatable
        anchors.right: parent.right
        anchors.rightMargin: Style.space(4)
        anchors.verticalCenter: parent.verticalCenter
        iconText: "󰚰"
        tooltipText: "Update and rebuild"
        foreground: group.bar.foreground
        fontFamily: group.bar.fontFamily
        onClicked: group.updateRequested(entry.modelData)
      }
    }
  }
}
