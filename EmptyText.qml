import QtQuick
import qs.Commons

// The centered, muted message a list shows when it has nothing in it.
PlainText {
  muted: true
  font.pixelSize: Style.font.body
  horizontalAlignment: Text.AlignHCenter
  wrapMode: Text.WordWrap
  topPadding: Style.space(10)
  bottomPadding: Style.space(10)
}
