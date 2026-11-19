import QtQuick
import qs.Commons

// A section header in the mango popup with a dim line of sub info under it.
Column {
  id: section

  required property QtObject bar
  property string title
  property string subtitle

  width: parent ? parent.width : 0

  Text {
    width: parent.width
    text: section.title
    color: section.bar.foreground
    font.family: section.bar.fontFamily
    font.pixelSize: Style.font.title
    elide: Text.ElideRight
  }

  Text {
    visible: section.subtitle !== ""
    width: parent.width
    text: section.subtitle
    color: Qt.darker(section.bar.foreground, 1.4)
    font.family: section.bar.fontFamily
    font.pixelSize: Style.font.caption
    elide: Text.ElideRight
  }
}
