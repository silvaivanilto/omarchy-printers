import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Ui

// A labelled on/off switch.
RowLayout {
  id: row

  property string label: ""
  property bool checked: false
  property bool busy: false
  signal toggled()

  spacing: Style.space(8)

  PlainText {
    Layout.fillWidth: true
    text: row.label
  }

  ToggleSwitch {
    checked: row.checked
    busy: row.busy
    onToggled: row.toggled()
  }
}
