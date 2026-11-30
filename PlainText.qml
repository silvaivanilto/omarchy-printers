import QtQuick
import qs.Commons
import qs.Commons as Commons

// Text that never renders markup. Every label in the plugin uses it.
Text {
  property bool muted: false

  textFormat: Text.PlainText
  color: muted ? Qt.darker(Commons.Color.foreground, 1.48) : Commons.Color.foreground
  font.family: Style.font.family
  font.pixelSize: Style.font.bodySmall
  elide: Text.ElideRight
}
