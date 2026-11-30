import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Ui

// A bordered list row that follows the keyboard cursor and the pointer.
CursorSurface {
  id: surface

  default property alias content: box.data
  property bool clickable: false
  readonly property bool hovered: pointer.containsMouse
  signal pointerEntered()
  signal clicked()

  bordered: true
  implicitHeight: box.implicitHeight + Style.space(14)

  MouseArea {
    id: pointer
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: surface.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
    onEntered: surface.pointerEntered()
    onClicked: surface.clicked()
  }

  ColumnLayout {
    id: box
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.verticalCenter: parent.verticalCenter
    anchors.leftMargin: Style.space(10)
    anchors.rightMargin: Style.space(8)
    spacing: Style.space(6)
  }
}
